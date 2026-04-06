package repository

import (
	"context"
	"database/sql"
	"fmt"

	"github.com/cbookshelf/api/internal/model"
	"github.com/cbookshelf/api/pkg/oracle"
	"go.uber.org/zap"
)

// ── BookRepository ───────────────────────────────────────────

type BookRepository struct {
	db     *oracle.DB
	logger *zap.Logger
}

func NewBookRepository(db *oracle.DB, logger *zap.Logger) *BookRepository {
	return &BookRepository{db: db, logger: logger}
}

func (r *BookRepository) FindPublished(ctx context.Context, page, pageSize int) ([]model.Book, int, error) {
	offset := (page - 1) * pageSize

	// 総件数
	var total int
	err := r.db.QueryRowContext(ctx,
		`SELECT COUNT(*) FROM Books WHERE is_published = 1`,
	).Scan(&total)
	if err != nil {
		return nil, 0, fmt.Errorf("count books: %w", err)
	}

	rows, err := r.db.QueryContext(ctx, `
		SELECT LOWER(RAWTOHEX(id)), title, author, price,
		       language, file_size_bytes, download_count, created_at
		FROM Books
		WHERE is_published = 1
		ORDER BY published_at DESC
		OFFSET :1 ROWS FETCH NEXT :2 ROWS ONLY`,
		offset, pageSize,
	)
	if err != nil {
		return nil, 0, fmt.Errorf("query books: %w", err)
	}
	defer rows.Close()

	var books []model.Book
	for rows.Next() {
		var b model.Book
		if err := rows.Scan(
			&b.ID, &b.Title, &b.Author, &b.Price,
			&b.Language, &b.FileSizeBytes, &b.DownloadCount, &b.CreatedAt,
		); err != nil {
			return nil, 0, fmt.Errorf("scan book: %w", err)
		}
		books = append(books, b)
	}
	return books, total, rows.Err()
}

func (r *BookRepository) FindByID(ctx context.Context, id string) (*model.Book, error) {
	var b model.Book
	err := r.db.QueryRowContext(ctx, `
		SELECT LOWER(RAWTOHEX(id)), title, author, summary, price,
		       pdf_object_path, preview_object_path,
		       language, file_size_bytes, download_count,
		       is_published, published_at, created_at
		FROM Books WHERE id = HEXTORAW(:1)`,
		oracle.UUIDToHex(id),
	).Scan(
		&b.ID, &b.Title, &b.Author, &b.Summary, &b.Price,
		&b.PdfObjectPath, &b.PreviewObjectPath,
		&b.Language, &b.FileSizeBytes, &b.DownloadCount,
		&b.IsPublished, &b.PublishedAt, &b.CreatedAt,
	)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("find book by id: %w", err)
	}
	return &b, nil
}

// RecommendByVector は VECTOR_DISTANCE で類似書籍を返す
func (r *BookRepository) RecommendByVector(ctx context.Context, vector []float32, limit int) ([]model.Book, error) {
	// Oracle 23ai: VECTOR_DISTANCE(col, :target, COSINE)
	// バインド変数にベクトルを渡すには TO_VECTOR() を使用
	vectorStr := float32SliceToOracleVector(vector)

	rows, err := r.db.QueryContext(ctx, `
		SELECT LOWER(RAWTOHEX(id)), title, author, price,
		       language, file_size_bytes, download_count, created_at,
		       VECTOR_DISTANCE(experience_vector, TO_VECTOR(:1), COSINE) AS similarity
		FROM Books
		WHERE is_published = 1
		  AND experience_vector IS NOT NULL
		ORDER BY similarity ASC
		FETCH FIRST :2 ROWS ONLY`,
		vectorStr, limit,
	)
	if err != nil {
		return nil, fmt.Errorf("recommend by vector: %w", err)
	}
	defer rows.Close()

	var books []model.Book
	for rows.Next() {
		var b model.Book
		var similarity float64
		if err := rows.Scan(
			&b.ID, &b.Title, &b.Author, &b.Price,
			&b.Language, &b.FileSizeBytes, &b.DownloadCount, &b.CreatedAt,
			&similarity,
		); err != nil {
			return nil, fmt.Errorf("scan recommend: %w", err)
		}
		books = append(books, b)
	}
	return books, rows.Err()
}

func (r *BookRepository) Create(ctx context.Context, req model.BookCreateRequest, pdfPath, previewPath string, fileSizeBytes int64) (string, error) {
	var id string
	err := r.db.QueryRowContext(ctx, `
		INSERT INTO Books (title, author, summary, price,
		                   pdf_object_path, preview_object_path,
		                   language, file_size_bytes, is_published)
		VALUES (:1, :2, :3, :4, :5, :6, :7, :8, 0)
		RETURNING LOWER(RAWTOHEX(id)) INTO :9`,
		req.Title, req.Author, req.Summary, req.Price,
		pdfPath, previewPath,
		req.Language, fileSizeBytes,
	).Scan(&id)
	if err != nil {
		return "", fmt.Errorf("create book: %w", err)
	}
	return id, nil
}

func (r *BookRepository) IncrementDownloadCount(ctx context.Context, id string) error {
	_, err := r.db.ExecContext(ctx,
		`UPDATE Books SET download_count = download_count + 1 WHERE id = HEXTORAW(:1)`,
		oracle.UUIDToHex(id),
	)
	return err
}

// ── OrderRepository ──────────────────────────────────────────

type OrderRepository struct {
	db     *oracle.DB
	logger *zap.Logger
}

func NewOrderRepository(db *oracle.DB, logger *zap.Logger) *OrderRepository {
	return &OrderRepository{db: db, logger: logger}
}

func (r *OrderRepository) FindByUserAndBook(ctx context.Context, userID, bookID string) (*model.Order, error) {
	var o model.Order
	err := r.db.QueryRowContext(ctx, `
		SELECT LOWER(RAWTOHEX(id)), user_id, LOWER(RAWTOHEX(book_id)),
		       stripe_session_id, amount, status,
		       purchased_at, expires_at, created_at
		FROM Orders
		WHERE user_id = :1
		  AND book_id = HEXTORAW(:2)
		  AND status = 'COMPLETED'
		  AND (expires_at IS NULL OR expires_at > SYSTIMESTAMP)`,
		userID, oracle.UUIDToHex(bookID),
	).Scan(
		&o.ID, &o.UserID, &o.BookID,
		&o.StripeSessionID, &o.Amount, &o.Status,
		&o.PurchasedAt, &o.ExpiresAt, &o.CreatedAt,
	)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("find order: %w", err)
	}
	return &o, nil
}

// CreatePending は Stripe Checkout 開始時に PENDING レコードを作成する
func (r *OrderRepository) CreatePending(ctx context.Context, userID, bookID, stripeSessionID string, amount float64) error {
	_, err := r.db.ExecContext(ctx, `
		INSERT INTO Orders (user_id, book_id, stripe_session_id, amount, status)
		VALUES (:1, HEXTORAW(:2), :3, :4, 'PENDING')`,
		userID, oracle.UUIDToHex(bookID), stripeSessionID, amount,
	)
	return err
}

// CompleteByStripeSession は Webhook 受信後に PENDING → COMPLETED に更新する
// stripe_session_id の UNIQUE 制約により冪等性が保証される
func (r *OrderRepository) CompleteByStripeSession(ctx context.Context, stripeSessionID string) error {
	result, err := r.db.ExecContext(ctx, `
		UPDATE Orders
		SET status       = 'COMPLETED',
		    purchased_at = SYSTIMESTAMP
		WHERE stripe_session_id = :1
		  AND status = 'PENDING'`,
		stripeSessionID,
	)
	if err != nil {
		return fmt.Errorf("complete order: %w", err)
	}

	rows, _ := result.RowsAffected()
	if rows == 0 {
		// すでに COMPLETED か存在しない（冪等処理）
		r.logger.Info("Webhook 冪等スキップ（既処理 or 不明）",
			zap.String("stripe_session_id", stripeSessionID),
		)
	}
	return nil
}

// ── UserRepository ───────────────────────────────────────────

type UserRepository struct {
	db     *oracle.DB
	logger *zap.Logger
}

func NewUserRepository(db *oracle.DB, logger *zap.Logger) *UserRepository {
	return &UserRepository{db: db, logger: logger}
}

func (r *UserRepository) FindByID(ctx context.Context, id string) (*model.User, error) {
	var u model.User
	err := r.db.QueryRowContext(ctx,
		`SELECT id, email, role, created_at FROM Users WHERE id = :1`, id,
	).Scan(&u.ID, &u.Email, &u.Role, &u.CreatedAt)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("find user: %w", err)
	}
	return &u, nil
}

// Upsert は Auth0 ログイン時にユーザーを登録（既存なら email を更新）
func (r *UserRepository) Upsert(ctx context.Context, id, email string) (*model.User, error) {
	_, err := r.db.ExecContext(ctx, `
		MERGE INTO Users u
		USING (SELECT :1 AS id, :2 AS email FROM dual) src
		ON (u.id = src.id)
		WHEN MATCHED THEN UPDATE SET u.email = src.email
		WHEN NOT MATCHED THEN INSERT (id, email, role)
		     VALUES (src.id, src.email, 'USER')`,
		id, email,
	)
	if err != nil {
		return nil, fmt.Errorf("upsert user: %w", err)
	}
	return r.FindByID(ctx, id)
}

// ── MoodPresetRepository ─────────────────────────────────────

type MoodPresetRepository struct {
	db     *oracle.DB
	logger *zap.Logger
}

func NewMoodPresetRepository(db *oracle.DB, logger *zap.Logger) *MoodPresetRepository {
	return &MoodPresetRepository{db: db, logger: logger}
}

func (r *MoodPresetRepository) FindAll(ctx context.Context) ([]model.MoodPreset, error) {
	rows, err := r.db.QueryContext(ctx, `
		SELECT LOWER(RAWTOHEX(id)), label, sort_order, created_at
		FROM MoodPresets ORDER BY sort_order ASC`,
	)
	if err != nil {
		return nil, fmt.Errorf("find mood presets: %w", err)
	}
	defer rows.Close()

	var presets []model.MoodPreset
	for rows.Next() {
		var p model.MoodPreset
		if err := rows.Scan(&p.ID, &p.Label, &p.SortOrder, &p.CreatedAt); err != nil {
			return nil, err
		}
		presets = append(presets, p)
	}
	return presets, rows.Err()
}

func (r *MoodPresetRepository) FindVectorByID(ctx context.Context, id string) ([]float32, error) {
	var vectorStr string
	err := r.db.QueryRowContext(ctx,
		`SELECT TO_CHAR(vector) FROM MoodPresets WHERE id = HEXTORAW(:1)`,
		oracle.UUIDToHex(id),
	).Scan(&vectorStr)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, fmt.Errorf("find preset vector: %w", err)
	}
	return oracleVectorToFloat32Slice(vectorStr), nil
}

// ── ベクトル変換ユーティリティ ───────────────────────────────

// float32SliceToOracleVector は []float32 を Oracle の VECTOR リテラル文字列に変換する
// 例: "[0.1, 0.2, 0.3]"
func float32SliceToOracleVector(v []float32) string {
	s := "["
	for i, f := range v {
		if i > 0 {
			s += ","
		}
		s += fmt.Sprintf("%f", f)
	}
	s += "]"
	return s
}

// oracleVectorToFloat32Slice は Oracle の VECTOR 文字列を []float32 に変換する
func oracleVectorToFloat32Slice(s string) []float32 {
	// "[0.1,0.2,...]" → []float32
	// 実装は省略（本番では strconv.ParseFloat でパース）
	return nil
}
