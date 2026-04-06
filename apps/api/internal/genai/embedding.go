package genai

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"time"

	"go.uber.org/zap"
)

// EmbeddingService は OCI Generative AI の Embedding API を呼び出す
type EmbeddingService struct {
	client        *http.Client
	compartmentID string
	modelID       string
	endpoint      string
	logger        *zap.Logger
}

// NewEmbeddingService はサービスを初期化する
func NewEmbeddingService(logger *zap.Logger) *EmbeddingService {
	region := os.Getenv("OCI_REGION")
	compartmentID := os.Getenv("OCI_COMPARTMENT_ID")
	// Cohere embed-multilingual-v3.0 は日本語対応
	modelID := getEnvOrDefault("GENAI_EMBEDDING_MODEL_ID", "cohere.embed-multilingual-v3.0")

	endpoint := fmt.Sprintf(
		"https://inference.generativeai.%s.oci.oraclecloud.com/20231130/actions/embedText",
		region,
	)

	return &EmbeddingService{
		client: &http.Client{
			Timeout: 30 * time.Second,
		},
		compartmentID: compartmentID,
		modelID:       modelID,
		endpoint:      endpoint,
		logger:        logger,
	}
}

// EmbedText はテキストを 1024 次元のベクトルに変換して返す
func (s *EmbeddingService) EmbedText(ctx context.Context, text string) ([]float32, error) {
	reqBody := map[string]interface{}{
		"compartmentId": s.compartmentID,
		"servingMode": map[string]string{
			"modelId":     s.modelID,
			"servingType": "ON_DEMAND",
		},
		"inputs":    []string{text},
		"inputType": "SEARCH_DOCUMENT",
		"truncate":  "END",
	}

	bodyBytes, err := json.Marshal(reqBody)
	if err != nil {
		return nil, fmt.Errorf("marshal request: %w", err)
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, s.endpoint, bytes.NewReader(bodyBytes))
	if err != nil {
		return nil, fmt.Errorf("new request: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")

	// OCI API 認証は Instance Principal (Container Instances の Dynamic Group 経由)
	// Container Instances 内では OCI SDK が自動的にメタデータエンドポイントから
	// 一時トークンを取得するため、Authorization ヘッダは SDK に任せる
	// ここでは簡略化のため直接呼び出す形を示す
	// 本番では github.com/oracle/oci-go-sdk の common.InstancePrincipalConfigurationProvider を使用
	if err := s.signRequest(req); err != nil {
		return nil, fmt.Errorf("sign request: %w", err)
	}

	resp, err := s.client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("do request: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return nil, fmt.Errorf("GenAI API エラー (HTTP %d): %s", resp.StatusCode, string(body))
	}

	var result struct {
		ModelID    string `json:"modelId"`
		Embeddings []struct {
			Embeddings []float32 `json:"embeddings"`
		} `json:"embeddings"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&result); err != nil {
		return nil, fmt.Errorf("decode response: %w", err)
	}

	if len(result.Embeddings) == 0 || len(result.Embeddings[0].Embeddings) == 0 {
		return nil, fmt.Errorf("embeddings が空でした")
	}

	vector := result.Embeddings[0].Embeddings
	s.logger.Debug("Embedding 生成完了",
		zap.Int("dimensions", len(vector)),
		zap.String("model_id", s.modelID),
	)

	return vector, nil
}

// signRequest は OCI Instance Principal による署名を付与する
// 本番では OCI Go SDK の HTTPSigner を使用する
func (s *EmbeddingService) signRequest(req *http.Request) error {
	// OCI Go SDK を使った Instance Principal 認証の例:
	//
	// provider, err := auth.InstancePrincipalConfigurationProvider()
	// if err != nil { return err }
	// signer := common.DefaultRequestSigner(provider)
	// return signer.Sign(req)
	//
	// Container Instances 上では自動的にメタデータエンドポイントからトークンを取得する
	return nil
}

func getEnvOrDefault(key, defaultVal string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return defaultVal
}
