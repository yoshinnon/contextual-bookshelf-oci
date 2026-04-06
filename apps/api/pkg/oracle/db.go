package oracle

import (
	"context"
	"database/sql"
	"fmt"
	"os"
	"time"

	_ "github.com/godror/godror"
	"go.uber.org/zap"
)

// DB はアプリ全体で共有するコネクションプール
type DB struct {
	*sql.DB
	logger *zap.Logger
}

// Config は接続設定を保持する
type Config struct {
	// Autonomous DB の TNS alias（例: cbookshelf_high）
	ConnectString string
	Username      string
	Password      string
	// ウォレットディレクトリ（mTLS 接続用）
	WalletDir     string
	MaxOpenConns  int
	MaxIdleConns  int
	ConnMaxLifetime time.Duration
}

// ConfigFromEnv は環境変数から Config を生成する
func ConfigFromEnv() Config {
	maxOpen := 20
	maxIdle := 5

	return Config{
		ConnectString:   os.Getenv("ADB_CONNECTION_STRING"),
		Username:        os.Getenv("ADB_USERNAME"),
		Password:        os.Getenv("ADB_PASSWORD"),
		WalletDir:       os.Getenv("TNS_ADMIN"),
		MaxOpenConns:    maxOpen,
		MaxIdleConns:    maxIdle,
		ConnMaxLifetime: 30 * time.Minute,
	}
}

// NewDB は接続プールを初期化して返す
func NewDB(cfg Config, logger *zap.Logger) (*DB, error) {
	// godror の DSN 形式
	// user="ADMIN" password="xxx" connectString="cbookshelf_high"
	// walletLocation="/path/to/wallet"
	dsn := fmt.Sprintf(
		`user="%s" password="%s" connectString="%s" walletLocation="%s"`,
		cfg.Username, cfg.Password, cfg.ConnectString, cfg.WalletDir,
	)

	db, err := sql.Open("godror", dsn)
	if err != nil {
		return nil, fmt.Errorf("sql.Open: %w", err)
	}

	db.SetMaxOpenConns(cfg.MaxOpenConns)
	db.SetMaxIdleConns(cfg.MaxIdleConns)
	db.SetConnMaxLifetime(cfg.ConnMaxLifetime)

	// 接続確認
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	if err := db.PingContext(ctx); err != nil {
		return nil, fmt.Errorf("db.Ping: %w", err)
	}

	logger.Info("Autonomous DB 接続完了",
		zap.String("connect_string", cfg.ConnectString),
		zap.Int("max_open_conns", cfg.MaxOpenConns),
	)

	return &DB{DB: db, logger: logger}, nil
}

// Close はコネクションプールを閉じる
func (db *DB) Close() error {
	db.logger.Info("DB コネクションプールをクローズします")
	return db.DB.Close()
}

// HexToUUID は Oracle の RAW(16) を UUID 文字列に変換する
func HexToUUID(hex string) string {
	if len(hex) != 32 {
		return hex
	}
	return fmt.Sprintf("%s-%s-%s-%s-%s",
		hex[0:8], hex[8:12], hex[12:16], hex[16:20], hex[20:32],
	)
}

// UUIDToHex は UUID 文字列から "-" を除去して Oracle RAW(16) 形式にする
func UUIDToHex(uuid string) string {
	result := ""
	for _, c := range uuid {
		if c != '-' {
			result += string(c)
		}
	}
	return result
}
