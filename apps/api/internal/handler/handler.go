package handler

import (
	"fmt"
	"io"
	"net/http"
	"strconv"
	"time"

	"github.com/cbookshelf/api/internal/middleware"
	"github.com/cbookshelf/api/internal/model"
	"github.com/cbookshelf/api/internal/repository"
	"github.com/gin-gonic/gin"
	"github.com/stripe/stripe-go/v76"
	"github.com/stripe/stripe-go/v76/checkout/session"
	"github.com/stripe/stripe-go/v76/webhook"
	"go.uber.org/zap"
)

// ── Dependencies ─────────────────────────────────────────────

type Deps struct {
	Books      *repository.BookRepository
	Orders     *repository.OrderRepository
	Users      *repository.UserRepository
	Presets    *repository.MoodPresetRepository
	ObjectStorage ObjectStorageClient
	Logger     *zap.Logger
	StripeWebhookSecret string
}

// ObjectStorageClient はテスト時のモックを可能にするインターface
type ObjectStorageClient interface {
	// GetPresignedURL は Object Storage のオブジェクトへの Pre-signed URL を生成する
	GetPresignedURL(bucket, objectPath string, expiry time.Duration) (string, error)
	// StreamObject はオブジェクトをストリームとして返す（BFF PDF 配信用）
	StreamObject(bucket, objectPath string) (io.ReadCloser, int64, error)
	// PutObject はオブジェクトをアップロードする
	PutObject(bucket, objectPath string, body io.Reader, size int64, contentType string) error
}

// ── Health ───────────────────────────────────────────────────

func Health(c *gin.Context) {
	c.JSON(http.StatusOK, gin.H{"status": "ok", "time": time.Now().UTC()})
}

// ── Books ────────────────────────────────────────────────────

func (d *Deps) ListBooks(c *gin.Context) {
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("page_size", "20"))
	if page < 1 {
		page = 1
	}
	if pageSize < 1 || pageSize > 100 {
		pageSize = 20
	}

	books, total, err := d.Books.FindPublished(c.Request.Context(), page, pageSize)
	if err != nil {
		d.Logger.Error("ListBooks", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "書籍一覧の取得に失敗しました"})
		return
	}

	totalPages := (total + pageSize - 1) / pageSize
	c.JSON(http.StatusOK, model.PaginatedResponse{
		Data:       books,
		Total:      total,
		Page:       page,
		PageSize:   pageSize,
		TotalPages: totalPages,
	})
}

func (d *Deps) GetBook(c *gin.Context) {
	id := c.Param("id")
	book, err := d.Books.FindByID(c.Request.Context(), id)
	if err != nil {
		d.Logger.Error("GetBook", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "書籍の取得に失敗しました"})
		return
	}
	if book == nil {
		c.JSON(http.StatusNotFound, model.Response{Error: "書籍が見つかりません"})
		return
	}
	c.JSON(http.StatusOK, model.Response{Data: book})
}

// RecommendBooks は mood クエリパラメータに対応する MoodPreset のベクトルで類似書籍を返す
func (d *Deps) RecommendBooks(c *gin.Context) {
	moodID := c.Query("mood_id")
	if moodID == "" {
		c.JSON(http.StatusBadRequest, model.Response{Error: "mood_id は必須です"})
		return
	}

	vector, err := d.Presets.FindVectorByID(c.Request.Context(), moodID)
	if err != nil || vector == nil {
		c.JSON(http.StatusNotFound, model.Response{Error: "mood_id が見つかりません"})
		return
	}

	books, err := d.Books.RecommendByVector(c.Request.Context(), vector, 10)
	if err != nil {
		d.Logger.Error("RecommendBooks", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "サジェストの取得に失敗しました"})
		return
	}

	c.JSON(http.StatusOK, model.Response{Data: books})
}

// ListMoodPresets は MoodPresets 一覧を返す（フロントの mood セレクター用）
func (d *Deps) ListMoodPresets(c *gin.Context) {
	presets, err := d.Presets.FindAll(c.Request.Context())
	if err != nil {
		c.JSON(http.StatusInternalServerError, model.Response{Error: "mood プリセットの取得に失敗しました"})
		return
	}
	c.JSON(http.StatusOK, model.Response{Data: presets})
}

// ── PDF 配信（BFF 経由ストリーム）────────────────────────────

// StreamPreview は購入不要のプレビュー PDF（先頭10ページ）をストリーム配信する
func (d *Deps) StreamPreview(c *gin.Context) {
	id := c.Param("id")
	book, err := d.Books.FindByID(c.Request.Context(), id)
	if err != nil || book == nil {
		c.JSON(http.StatusNotFound, model.Response{Error: "書籍が見つかりません"})
		return
	}
	if book.PreviewObjectPath == "" {
		c.JSON(http.StatusNotFound, model.Response{Error: "プレビューはまだ準備中です"})
		return
	}

	d.streamPDF(c, "cbookshelf-preview", book.PreviewObjectPath)
}

// StreamFullPDF は購入済みユーザーにフル PDF をストリーム配信する
func (d *Deps) StreamFullPDF(c *gin.Context) {
	id := c.Param("id")

	// JWT から userID を取得
	sub, _ := c.Get(middleware.ContextKeySub)
	userID, _ := sub.(string)

	// 購入済み確認（expires_at も考慮済み）
	order, err := d.Orders.FindByUserAndBook(c.Request.Context(), userID, id)
	if err != nil {
		d.Logger.Error("StreamFullPDF: order check", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "購入状態の確認に失敗しました"})
		return
	}
	if order == nil {
		c.JSON(http.StatusForbidden, model.Response{Error: "この書籍を購入していません"})
		return
	}

	book, err := d.Books.FindByID(c.Request.Context(), id)
	if err != nil || book == nil {
		c.JSON(http.StatusNotFound, model.Response{Error: "書籍が見つかりません"})
		return
	}

	// ダウンロードカウント更新（非同期）
	go func() {
		if err := d.Books.IncrementDownloadCount(c.Request.Context(), id); err != nil {
			d.Logger.Warn("download count increment failed", zap.Error(err))
		}
	}()

	d.streamPDF(c, "cbookshelf-pdf", book.PdfObjectPath)
}

// streamPDF は Object Storage からオブジェクトをストリームして PDF ヘッダーとともに返す
func (d *Deps) streamPDF(c *gin.Context, bucket, objectPath string) {
	body, size, err := d.ObjectStorage.StreamObject(bucket, objectPath)
	if err != nil {
		d.Logger.Error("streamPDF", zap.Error(err), zap.String("path", objectPath))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "PDF の取得に失敗しました"})
		return
	}
	defer body.Close()

	c.Header("Content-Type", "application/pdf")
	c.Header("Content-Disposition", "inline")   // ダウンロード禁止
	c.Header("Cache-Control", "no-store")        // キャッシュ禁止
	c.Header("X-Content-Type-Options", "nosniff")
	if size > 0 {
		c.Header("Content-Length", fmt.Sprintf("%d", size))
	}

	c.Status(http.StatusOK)
	if _, err := io.Copy(c.Writer, body); err != nil {
		d.Logger.Warn("streamPDF: copy failed", zap.Error(err))
	}
}

// ── Stripe Checkout ──────────────────────────────────────────

type CheckoutRequest struct {
	BookID      string `json:"book_id" binding:"required"`
	SuccessURL  string `json:"success_url" binding:"required"`
	CancelURL   string `json:"cancel_url" binding:"required"`
}

func (d *Deps) CreateCheckout(c *gin.Context) {
	var req CheckoutRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, model.Response{Error: err.Error()})
		return
	}

	book, err := d.Books.FindByID(c.Request.Context(), req.BookID)
	if err != nil || book == nil {
		c.JSON(http.StatusNotFound, model.Response{Error: "書籍が見つかりません"})
		return
	}

	sub, _ := c.Get(middleware.ContextKeySub)
	userID, _ := sub.(string)

	// 既購入チェック
	existing, _ := d.Orders.FindByUserAndBook(c.Request.Context(), userID, req.BookID)
	if existing != nil {
		c.JSON(http.StatusConflict, model.Response{Error: "既に購入済みです"})
		return
	}

	// Stripe Checkout Session 作成
	amountJPY := int64(book.Price)
	params := &stripe.CheckoutSessionParams{
		PaymentMethodTypes: stripe.StringSlice([]string{"card"}),
		LineItems: []*stripe.CheckoutSessionLineItemParams{
			{
				PriceData: &stripe.CheckoutSessionLineItemPriceDataParams{
					Currency: stripe.String("jpy"),
					ProductData: &stripe.CheckoutSessionLineItemPriceDataProductDataParams{
						Name: stripe.String(book.Title),
					},
					UnitAmount: stripe.Int64(amountJPY),
				},
				Quantity: stripe.Int64(1),
			},
		},
		Mode:       stripe.String(string(stripe.CheckoutSessionModePayment)),
		SuccessURL: stripe.String(req.SuccessURL),
		CancelURL:  stripe.String(req.CancelURL),
		Metadata: map[string]string{
			"user_id": userID,
			"book_id": req.BookID,
		},
	}

	sess, err := session.New(params)
	if err != nil {
		d.Logger.Error("Stripe Checkout", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "決済セッションの作成に失敗しました"})
		return
	}

	// PENDING オーダーを事前作成（Webhook 到着前の二重購入防止）
	if err := d.Orders.CreatePending(
		c.Request.Context(), userID, req.BookID, sess.ID, float64(amountJPY),
	); err != nil {
		d.Logger.Error("CreatePending order", zap.Error(err))
		// Stripe セッションは作成済みなので続行
	}

	c.JSON(http.StatusOK, model.Response{Data: gin.H{
		"checkout_url": sess.URL,
		"session_id":   sess.ID,
	}})
}

// ── Stripe Webhook ───────────────────────────────────────────

func (d *Deps) StripeWebhook(c *gin.Context) {
	// リクエストボディを全読み込み（Stripe の署名検証に必要）
	const maxBodySize = 65536 // 64KB
	body, err := io.ReadAll(io.LimitReader(c.Request.Body, maxBodySize))
	if err != nil {
		c.JSON(http.StatusBadRequest, model.Response{Error: "リクエストの読み込みに失敗しました"})
		return
	}

	// ── 署名検証（必須）───────────────────────────────────────
	// stripe-signature ヘッダを検証し、偽リクエストを排除する
	sigHeader := c.GetHeader("Stripe-Signature")
	event, err := webhook.ConstructEvent(body, sigHeader, d.StripeWebhookSecret)
	if err != nil {
		d.Logger.Warn("Stripe 署名検証失敗",
			zap.Error(err),
			zap.String("sig_header", sigHeader),
		)
		c.JSON(http.StatusBadRequest, model.Response{Error: "署名検証に失敗しました"})
		return
	}

	// ── イベントタイプの確認 ──────────────────────────────────
	// payment_intent.succeeded のみを処理する
	if event.Type != "payment_intent.succeeded" {
		// 他のイベントは無視して 200 を返す（Stripe の再送を防ぐ）
		d.Logger.Debug("Stripe Webhook スキップ", zap.String("event_type", string(event.Type)))
		c.JSON(http.StatusOK, model.Response{Message: "ok"})
		return
	}

	// checkout.session.completed も処理（session.ID → PENDING の紐付けに使用）
	if event.Type == "checkout.session.completed" {
		var sess stripe.CheckoutSession
		if err := json.Unmarshal(event.Data.Raw, &sess); err != nil {
			c.JSON(http.StatusBadRequest, model.Response{Error: "イベントデータの解析に失敗しました"})
			return
		}

		// PENDING → COMPLETED に更新（stripe_session_id の UNIQUE 制約で冪等）
		if err := d.Orders.CompleteByStripeSession(c.Request.Context(), sess.ID); err != nil {
			d.Logger.Error("CompleteByStripeSession", zap.Error(err), zap.String("session_id", sess.ID))
			c.JSON(http.StatusInternalServerError, model.Response{Error: "注文の更新に失敗しました"})
			return
		}

		d.Logger.Info("注文完了",
			zap.String("session_id", sess.ID),
			zap.String("user_id", sess.Metadata["user_id"]),
			zap.String("book_id", sess.Metadata["book_id"]),
		)
	}

	c.JSON(http.StatusOK, model.Response{Message: "ok"})
}

// ── Admin ────────────────────────────────────────────────────

func (d *Deps) AdminListBooks(c *gin.Context) {
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	pageSize, _ := strconv.Atoi(c.DefaultQuery("page_size", "50"))

	books, total, err := d.Books.FindPublished(c.Request.Context(), page, pageSize)
	if err != nil {
		c.JSON(http.StatusInternalServerError, model.Response{Error: "書籍一覧の取得に失敗しました"})
		return
	}

	c.JSON(http.StatusOK, model.PaginatedResponse{
		Data:       books,
		Total:      total,
		Page:       page,
		PageSize:   pageSize,
		TotalPages: (total + pageSize - 1) / pageSize,
	})
}

func (d *Deps) AdminUploadBook(c *gin.Context) {
	// multipart/form-data で PDF + メタデータを受け取る
	var meta model.BookCreateRequest
	if err := c.ShouldBind(&meta); err != nil {
		c.JSON(http.StatusBadRequest, model.Response{Error: err.Error()})
		return
	}

	file, header, err := c.Request.FormFile("pdf")
	if err != nil {
		c.JSON(http.StatusBadRequest, model.Response{Error: "PDF ファイルが必要です"})
		return
	}
	defer file.Close()

	if header.Header.Get("Content-Type") != "application/pdf" {
		c.JSON(http.StatusBadRequest, model.Response{Error: "PDF ファイルのみアップロード可能です"})
		return
	}

	// Object Storage へアップロード
	pdfPath := fmt.Sprintf("books/%s.pdf", time.Now().Format("20060102150405"))
	if err := d.ObjectStorage.PutObject(
		"cbookshelf-pdf", pdfPath, file, header.Size, "application/pdf",
	); err != nil {
		d.Logger.Error("AdminUploadBook: PutObject", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "PDF のアップロードに失敗しました"})
		return
	}

	// DB に書籍レコードを作成（プレビューと Embedding は Worker が非同期で処理）
	bookID, err := d.Books.Create(
		c.Request.Context(), meta, pdfPath, "", header.Size,
	)
	if err != nil {
		d.Logger.Error("AdminUploadBook: Create", zap.Error(err))
		c.JSON(http.StatusInternalServerError, model.Response{Error: "書籍の登録に失敗しました"})
		return
	}

	d.Logger.Info("書籍アップロード完了（Worker が非同期でプレビュー抽出・Embedding を実行）",
		zap.String("book_id", bookID),
		zap.String("pdf_path", pdfPath),
	)

	c.JSON(http.StatusCreated, model.Response{
		Data:    gin.H{"book_id": bookID},
		Message: "書籍を登録しました。プレビューとEmbeddingはバックグラウンドで生成されます。",
	})
}
