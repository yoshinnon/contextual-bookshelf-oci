package main

import (
	"context"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/cbookshelf/api/internal/handler"
	"github.com/cbookshelf/api/internal/middleware"
	"github.com/cbookshelf/api/internal/model"
	"github.com/cbookshelf/api/internal/repository"
	"github.com/cbookshelf/api/internal/service"
	"github.com/cbookshelf/api/pkg/oracle"
	"github.com/gin-gonic/gin"
	"github.com/joho/godotenv"
	"github.com/stripe/stripe-go/v76"
	"go.uber.org/zap"
)

func main() {
	// ── ロガー ───────────────────────────────────────────────
	logger, _ := zap.NewProduction()
	defer logger.Sync()

	// ── 環境変数ロード（ローカル開発用）──────────────────────
	if err := godotenv.Load(); err != nil {
		logger.Info(".env ファイルが見つかりません（本番環境では正常）")
	}

	// ── Stripe 初期化 ────────────────────────────────────────
	stripe.Key = os.Getenv("STRIPE_SECRET_KEY")

	// ── DB 接続 ──────────────────────────────────────────────
	db, err := oracle.NewDB(oracle.ConfigFromEnv(), logger)
	if err != nil {
		logger.Fatal("DB 接続失敗", zap.Error(err))
	}
	defer db.Close()

	// ── リポジトリ初期化 ─────────────────────────────────────
	bookRepo    := repository.NewBookRepository(db, logger)
	orderRepo   := repository.NewOrderRepository(db, logger)
	userRepo    := repository.NewUserRepository(db, logger)
	presetRepo  := repository.NewMoodPresetRepository(db, logger)

	// ── Object Storage クライアント（OCI SDK / Instance Principal 認証）
	region    := os.Getenv("OCI_REGION")
	namespace := os.Getenv("OBJECT_STORAGE_NAMESPACE")
	objStorage, err := service.NewObjectStorageService(region, namespace, logger)
	if err != nil {
		logger.Fatal("Object Storage クライアント初期化失敗", zap.Error(err))
	}

	// ── ハンドラ依存性注入 ───────────────────────────────────
	deps := &handler.Deps{
		Books:               bookRepo,
		Orders:              orderRepo,
		Users:               userRepo,
		Presets:             presetRepo,
		ObjectStorage:       objStorage,
		Logger:              logger,
		StripeWebhookSecret: os.Getenv("STRIPE_WEBHOOK_SECRET"),
	}

	// ── JWT ミドルウェア設定 ─────────────────────────────────
	jwtCfg := middleware.JWTConfig{
		Domain:   os.Getenv("AUTH0_DOMAIN"),
		Audience: os.Getenv("AUTH0_AUDIENCE"),
		Logger:   logger,
	}
	authMW := middleware.Auth(jwtCfg)

	// ── User ローダー（JWT → DB ユーザー注入）────────────────
	userLoader := middleware.UserLoader(func(ctx context.Context, sub string) (*model.User, error) {
		return userRepo.FindByID(ctx, sub)
	})
	injectUser := middleware.InjectUserMiddleware(userLoader, logger)

	// ── Gin ルーター ─────────────────────────────────────────
	if os.Getenv("GIN_MODE") == "release" {
		gin.SetMode(gin.ReleaseMode)
	}

	r := gin.New()
	r.Use(gin.Recovery())
	r.Use(requestLogger(logger))

	// ヘルスチェック（認証不要）
	r.GET("/health", handler.Health)

	// ── Public API ───────────────────────────────────────────
	api := r.Group("/api")
	{
		api.GET("/books", deps.ListBooks)
		api.GET("/books/:id", deps.GetBook)
		api.GET("/books/:id/preview", deps.StreamPreview)
		api.GET("/books/recommend", deps.RecommendBooks)
		api.GET("/moods", deps.ListMoodPresets)
	}

	// ── Authenticated API ────────────────────────────────────
	auth := r.Group("/api")
	auth.Use(authMW, injectUser)
	{
		auth.GET("/books/:id/read", deps.StreamFullPDF)
		auth.POST("/checkout", deps.CreateCheckout)
	}

	// ── Stripe Webhook（JWT 不要・署名検証で保護）────────────
	r.POST("/api/webhooks/stripe", deps.StripeWebhook)

	// ── Admin API（ADMIN ロール必須）─────────────────────────
	admin := r.Group("/admin")
	admin.Use(authMW, injectUser, middleware.RequireRole("ADMIN"))
	{
		admin.GET("/books", deps.AdminListBooks)
		admin.POST("/books", deps.AdminUploadBook)
	}

	// ── サーバー起動（Graceful Shutdown 対応）────────────────
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	srv := &http.Server{
		Addr:         ":" + port,
		Handler:      r,
		ReadTimeout:  60 * time.Second,
		WriteTimeout: 120 * time.Second, // PDF ストリームのため長め
		IdleTimeout:  120 * time.Second,
	}

	go func() {
		logger.Info("Go API サーバー起動", zap.String("port", port))
		if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
			logger.Fatal("サーバー起動失敗", zap.Error(err))
		}
	}()

	// SIGINT / SIGTERM を受け取ったらグレースフルシャットダウン
	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit

	logger.Info("シャットダウン開始...")
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	if err := srv.Shutdown(ctx); err != nil {
		logger.Error("シャットダウンエラー", zap.Error(err))
	}
	logger.Info("サーバー停止完了")
}

// requestLogger は Gin 用のアクセスログミドルウェア
func requestLogger(logger *zap.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		start := time.Now()
		c.Next()
		logger.Info("request",
			zap.Int("status", c.Writer.Status()),
			zap.String("method", c.Request.Method),
			zap.String("path", c.Request.URL.Path),
			zap.Duration("latency", time.Since(start)),
			zap.String("ip", c.ClientIP()),
		)
	}
}
