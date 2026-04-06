package middleware

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/MicahParks/keyfunc/v3"
	"github.com/cbookshelf/api/internal/model"
	"github.com/gin-gonic/gin"
	"github.com/golang-jwt/jwt/v5"
	"go.uber.org/zap"
)

const (
	ContextKeyUser = "auth_user"
	ContextKeySub  = "auth_sub"
)

// JWTConfig は JWT ミドルウェアの設定
type JWTConfig struct {
	Domain   string // 例: your-tenant.auth0.com
	Audience string // 例: https://api.cbookshelf.example.com
	Logger   *zap.Logger
}

// jwksManager は keyfunc を使って JWKS の取得・キャッシュ・自動更新を管理する
//
// keyfunc が解決する問題（旧実装の問題点）:
//   - 旧実装では JWKS の "n"（RSA modulus）と "e"（exponent）から公開鍵を
//     手動組み立てしていたが、base64url デコード + big.Int 変換が必要で実装が複雑
//   - keyfunc は RSA / EC / OKP など全アルゴリズムに対応した公開鍵パースを内包
//   - TTL ベースのバックグラウンド自動更新で kid ローテーションにも対応
type jwksManager struct {
	jwks keyfunc.Keyfunc
	cfg  JWTConfig
}

// newJWKSManager は JWKS エンドポイントを監視する keyfunc を初期化する
func newJWKSManager(cfg JWTConfig) (*jwksManager, error) {
	jwksURL := fmt.Sprintf("https://%s/.well-known/jwks.json", cfg.Domain)

	// keyfunc.NewDefaultCtx:
	//   - 起動時に JWKS を取得してメモリキャッシュ
	//   - バックグラウンドで自動更新（デフォルト TTL: 1時間）
	//   - kid に対応する公開鍵を jwt.Parse の keyFunc として提供
	ctx := context.Background()
	k, err := keyfunc.NewDefaultCtx(ctx, []string{jwksURL})
	if err != nil {
		return nil, fmt.Errorf("JWKS 初期化失敗 [%s]: %w", jwksURL, err)
	}

	cfg.Logger.Info("JWKS マネージャー初期化完了", zap.String("url", jwksURL))
	return &jwksManager{jwks: k, cfg: cfg}, nil
}

// validate は JWT を検証して MapClaims を返す
func (m *jwksManager) validate(tokenStr string) (jwt.MapClaims, error) {
	token, err := jwt.Parse(tokenStr,
		// keyfunc.Keyfunc が token.Header["kid"] に対応する公開鍵を返す
		// RSA modulus(n) + exponent(e) の base64url デコード・big.Int 変換を内包
		m.jwks.Keyfunc,
		jwt.WithAudience(m.cfg.Audience),
		jwt.WithIssuer(fmt.Sprintf("https://%s/", m.cfg.Domain)),
		jwt.WithValidMethods([]string{"RS256"}),
		jwt.WithExpirationRequired(),
	)
	if err != nil {
		return nil, fmt.Errorf("JWT 検証失敗: %w", err)
	}
	if !token.Valid {
		return nil, fmt.Errorf("トークンが無効です")
	}

	claims, ok := token.Claims.(jwt.MapClaims)
	if !ok {
		return nil, fmt.Errorf("Claims の型変換に失敗")
	}
	return claims, nil
}

// ── Gin ミドルウェア ─────────────────────────────────────────

// Auth は Bearer JWT を検証する Gin ミドルウェアを返す。
// アプリ起動時に一度だけ呼び出す（main.go で r.Use() に渡す）。
// jwksManager はクロージャで保持され、全リクエストで共有される。
func Auth(cfg JWTConfig) gin.HandlerFunc {
	manager, err := newJWKSManager(cfg)
	if err != nil {
		cfg.Logger.Fatal("JWKS マネージャー初期化失敗", zap.Error(err))
	}

	return func(c *gin.Context) {
		tokenStr, err := extractBearerToken(c)
		if err != nil {
			c.AbortWithStatusJSON(http.StatusUnauthorized,
				model.Response{Error: "認証トークンが必要です"},
			)
			return
		}

		claims, err := manager.validate(tokenStr)
		if err != nil {
			cfg.Logger.Warn("JWT 検証失敗",
				zap.Error(err),
				zap.String("path", c.Request.URL.Path),
			)
			c.AbortWithStatusJSON(http.StatusUnauthorized,
				model.Response{Error: "トークンが無効です"},
			)
			return
		}

		sub, _ := claims.GetSubject()
		c.Set(ContextKeySub, sub)
		c.Next()
	}
}

// RequireRole は特定ロールのみを許可するミドルウェア。
// Auth + InjectUserMiddleware の後に連結して使用する。
func RequireRole(role string) gin.HandlerFunc {
	return func(c *gin.Context) {
		userVal, exists := c.Get(ContextKeyUser)
		if !exists {
			c.AbortWithStatusJSON(http.StatusForbidden,
				model.Response{Error: "アクセス権限がありません"},
			)
			return
		}
		u, ok := userVal.(*model.User)
		if !ok || u.Role != role {
			c.AbortWithStatusJSON(http.StatusForbidden,
				model.Response{Error: "管理者権限が必要です"},
			)
			return
		}
		c.Next()
	}
}

// UserLoader は sub クレームから DB の Users レコードを取得する関数型
type UserLoader func(ctx context.Context, sub string) (*model.User, error)

// InjectUserMiddleware は Auth ミドルウェアで取得した sub から
// DB のユーザーレコードを取得して Context に注入する。
// ユーザーが未登録の場合は nil のまま通過し、ハンドラ側で Upsert する。
func InjectUserMiddleware(loader UserLoader, logger *zap.Logger) gin.HandlerFunc {
	return func(c *gin.Context) {
		subVal, exists := c.Get(ContextKeySub)
		if !exists {
			c.Next()
			return
		}
		sub, ok := subVal.(string)
		if !ok || sub == "" {
			c.Next()
			return
		}

		ctx, cancel := context.WithTimeout(c.Request.Context(), 3*time.Second)
		defer cancel()

		user, err := loader(ctx, sub)
		if err != nil {
			logger.Warn("ユーザー取得失敗", zap.String("sub", sub), zap.Error(err))
			c.Next()
			return
		}
		if user != nil {
			c.Set(ContextKeyUser, user)
		}
		c.Next()
	}
}

// ── ヘルパー ─────────────────────────────────────────────────

func extractBearerToken(c *gin.Context) (string, error) {
	header := c.GetHeader("Authorization")
	if header == "" {
		return "", fmt.Errorf("Authorization ヘッダがありません")
	}
	parts := strings.SplitN(header, " ", 2)
	if len(parts) != 2 || !strings.EqualFold(parts[0], "bearer") {
		return "", fmt.Errorf("Bearer トークン形式が不正です")
	}
	if parts[1] == "" {
		return "", fmt.Errorf("トークンが空です")
	}
	return parts[1], nil
}
