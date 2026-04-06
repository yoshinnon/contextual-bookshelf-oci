package service

import (
	"context"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/oracle/oci-go-sdk/v65/common"
	"github.com/oracle/oci-go-sdk/v65/common/auth"
	"github.com/oracle/oci-go-sdk/v65/objectstorage"
	"go.uber.org/zap"
)

// ObjectStorageService は OCI Object Storage の操作を提供する
type ObjectStorageService struct {
	client    objectstorage.ObjectStorageClient
	namespace string
	region    string
	logger    *zap.Logger
}

// NewObjectStorageService は Instance Principal 認証で OCI Object Storage クライアントを初期化する
func NewObjectStorageService(region, namespace string, logger *zap.Logger) (*ObjectStorageService, error) {
	// Container Instances 上では Instance Principal 認証を使用する。
	// ローカル開発環境では ~/.oci/config のユーザー認証にフォールバックする。
	provider, err := instancePrincipalOrUserProvider(logger)
	if err != nil {
		return nil, fmt.Errorf("OCI 認証プロバイダーの初期化に失敗: %w", err)
	}

	client, err := objectstorage.NewObjectStorageClientWithConfigurationProvider(provider)
	if err != nil {
		return nil, fmt.Errorf("ObjectStorage クライアント初期化に失敗: %w", err)
	}

	// リージョンを明示的に設定（Instance Principal では自動取得されるが念のため）
	client.SetRegion(region)

	// Namespace を確認
	if namespace == "" {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		resp, err := client.GetNamespace(ctx, objectstorage.GetNamespaceRequest{})
		if err != nil {
			return nil, fmt.Errorf("Object Storage Namespace の取得に失敗: %w", err)
		}
		namespace = *resp.Value
	}

	logger.Info("Object Storage クライアント初期化完了",
		zap.String("region", region),
		zap.String("namespace", namespace),
	)

	return &ObjectStorageService{
		client:    client,
		namespace: namespace,
		region:    region,
		logger:    logger,
	}, nil
}

// GetPresignedURL は指定オブジェクトへの Pre-signed URL を生成する（有効期限: expiry）
func (s *ObjectStorageService) GetPresignedURL(bucket, objectPath string, expiry time.Duration) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	expiresAt := time.Now().UTC().Add(expiry)

	req := objectstorage.CreatePreauthenticatedRequestRequest{
		NamespaceName: common.String(s.namespace),
		BucketName:    common.String(bucket),
		CreatePreauthenticatedRequestDetails: objectstorage.CreatePreauthenticatedRequestDetails{
			Name:        common.String(fmt.Sprintf("par-%d", time.Now().UnixNano())),
			ObjectName:  common.String(objectPath),
			AccessType:  objectstorage.CreatePreauthenticatedRequestDetailsAccessTypeObjectread,
			TimeExpires: &common.SDKTime{Time: expiresAt},
		},
	}

	resp, err := s.client.CreatePreauthenticatedRequest(ctx, req)
	if err != nil {
		return "", fmt.Errorf("Pre-signed URL 生成失敗 [%s/%s]: %w", bucket, objectPath, err)
	}

	// フルURL を組み立てる
	fullURL := fmt.Sprintf(
		"https://objectstorage.%s.oraclecloud.com%s",
		s.region,
		*resp.AccessUri,
	)

	s.logger.Debug("Pre-signed URL 生成完了",
		zap.String("bucket", bucket),
		zap.String("object", objectPath),
		zap.Duration("expiry", expiry),
	)

	return fullURL, nil
}

// StreamObject は Object Storage からオブジェクトをストリームとして返す
// 呼び出し元が ReadCloser を必ず Close すること
func (s *ObjectStorageService) StreamObject(bucket, objectPath string) (io.ReadCloser, int64, error) {
	ctx := context.Background() // ストリームは呼び出し元のライフサイクルに依存

	req := objectstorage.GetObjectRequest{
		NamespaceName: common.String(s.namespace),
		BucketName:    common.String(bucket),
		ObjectName:    common.String(objectPath),
	}

	resp, err := s.client.GetObject(ctx, req)
	if err != nil {
		return nil, 0, fmt.Errorf("Object 取得失敗 [%s/%s]: %w", bucket, objectPath, err)
	}

	var size int64
	if resp.ContentLength != nil {
		size = *resp.ContentLength
	}

	s.logger.Debug("Object ストリーム開始",
		zap.String("bucket", bucket),
		zap.String("object", objectPath),
		zap.Int64("size_bytes", size),
	)

	return resp.Content, size, nil
}

// PutObject はオブジェクトを Object Storage にアップロードする
func (s *ObjectStorageService) PutObject(
	bucket, objectPath string,
	body io.Reader,
	size int64,
	contentType string,
) error {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute) // PDF は大きいため長め
	defer cancel()

	req := objectstorage.PutObjectRequest{
		NamespaceName: common.String(s.namespace),
		BucketName:    common.String(bucket),
		ObjectName:    common.String(objectPath),
		ContentType:   common.String(contentType),
		ContentLength: common.Int64(size),
		PutObjectBody: io.NopCloser(body),
		// SSE はバケット側で設定済みのため不要
	}

	_, err := s.client.PutObject(ctx, req)
	if err != nil {
		return fmt.Errorf("Object アップロード失敗 [%s/%s]: %w", bucket, objectPath, err)
	}

	s.logger.Info("Object アップロード完了",
		zap.String("bucket", bucket),
		zap.String("object", objectPath),
		zap.Int64("size_bytes", size),
	)

	return nil
}

// DeleteObject はオブジェクトを削除する（管理者によるコンテンツ削除用）
func (s *ObjectStorageService) DeleteObject(bucket, objectPath string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	_, err := s.client.DeleteObject(ctx, objectstorage.DeleteObjectRequest{
		NamespaceName: common.String(s.namespace),
		BucketName:    common.String(bucket),
		ObjectName:    common.String(objectPath),
	})
	if err != nil {
		return fmt.Errorf("Object 削除失敗 [%s/%s]: %w", bucket, objectPath, err)
	}

	s.logger.Info("Object 削除完了", zap.String("bucket", bucket), zap.String("object", objectPath))
	return nil
}

// ── 認証プロバイダー ─────────────────────────────────────────

// instancePrincipalOrUserProvider は実行環境に応じて認証プロバイダーを返す。
// Container Instances（本番）: Instance Principal
// ローカル開発環境: ~/.oci/config のユーザー認証
func instancePrincipalOrUserProvider(logger *zap.Logger) (common.ConfigurationProvider, error) {
	// Instance Principal を試みる
	provider, err := auth.InstancePrincipalConfigurationProvider()
	if err == nil {
		// IMDS エンドポイントへの疎通確認（169.254.169.254）
		if reachable := checkIMDS(); reachable {
			logger.Info("Instance Principal 認証を使用します")
			return provider, nil
		}
	}

	// フォールバック: ~/.oci/config
	logger.Warn("Instance Principal が利用できません。~/.oci/config を使用します（開発環境のみ）")
	userProvider := common.DefaultConfigProvider()
	return userProvider, nil
}

// checkIMDS は OCI の Instance Metadata Service (IMDS) に疎通できるか確認する
func checkIMDS() bool {
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Get("http://169.254.169.254/opc/v2/instance/")
	if err != nil {
		return false
	}
	defer resp.Body.Close()
	return resp.StatusCode == http.StatusOK
}
