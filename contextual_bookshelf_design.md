# システム設計書：Contextual Bookshelf（電子書籍EC）
**バージョン:** 2.0（実装完了版）
**更新日:** 2026-04-06

---

## 1. プロジェクト概要

「読後感」で本を選ぶ、エンジニア・知的好奇心層向けの電子書籍SaaS。
多機能なConfluenceのような「重さ」を排除し、OCIのサーバーレス・AIネイティブな構成で、高速かつ運用負荷の低いシステムを目指す。

### アピールポイント

- OCI Autonomous DB 23ai の Vector Search を活用した「読後感」ベースの書籍推薦AI
- Auth0 採用による SSO（Google / GitHub）・MFA・不審ログイン検知をゼロ実装で実現
- Stripe 委託により決済情報をサーバー内に保持しない安全な決済フロー
- Kubernetes不要のサーバーレス構成による低運用コスト
- BFF パターンによる PDF URL 完全隠蔽（Pre-signed URL をフロントに露出しない）

---

## 2. システムアーキテクチャ（OCI Serverless）

インフラ管理を最小化するため、Kubernetesを排除したコンテナ・サーバーレス構成を採用。

| 構成要素 | 採用テクノロジー | 役割 |
|---|---|---|
| Frontend / BFF | OCI Container Instances（常時1台） | Next.js 14。PDF ストリーム配信の BFF 処理を担う |
| Backend API | OCI Container Instances（常時1台） | Go + Gin。ビジネスロジック全般 |
| PDF Worker | Container Instances内の非同期ジョブ（常時1台） | pdf-lib（Node.js）で先頭10ページを抽出・別保存 |
| Embedding バッチ | OCI Functions | あらすじ解析・ベクトル化。都度起動のサーバーレスが適切 |
| Database | Autonomous Database 23ai | リレーショナルデータ + AI Vector Search |
| AI（Core） | OCI Generative AI | Embedding（Cohere embed-multilingual-v3.0） |
| Storage | OCI Object Storage | PDF原稿 / プレビュー用10ページ / 書影 |
| Payment | Stripe（External） | クレジットカード・電子マネー決済の外部委託 |
| Auth | Auth0 | ユーザー認証・認可（SSO / MFA対応） |
| API Gateway | OCI API Gateway | レートリミット・JWT検証・ルーティング |

### Container Instances と OCI Functions の使い分け方針

- **Container Instances（常時稼働）:** 常時リクエストを受ける API / BFF、および処理時間が長い PDF 抽出バッチ
- **OCI Functions（イベント駆動）:** Embedding バッチなど、散発的に起動する処理

---

## 3. データベース設計（Schema）

`Autonomous Database 23ai` を活用し、ベクトル検索を統合。

### 3.1 `Books` テーブル

| カラム | 型 | 説明 |
|---|---|---|
| id | RAW(16) PK | SYS_GUID() |
| title | VARCHAR2(500) | |
| author | VARCHAR2(200) | |
| summary | CLOB | AI解析用のあらすじ |
| price | NUMBER(10,2) | |
| pdf_object_path | VARCHAR2(1000) | Object Storage上のパス（フルPDF） |
| preview_object_path | VARCHAR2(1000) | 先頭10ページ用パス（NULL=未処理 / 'PROCESSING'=処理中） |
| experience_vector | VECTOR(1024, FLOAT32) | 読後感ベクトル |
| published_at | DATE | 発売日 |
| is_published | NUMBER(1) | 0=下書き / 1=公開 |
| language | VARCHAR2(10) | デフォルト 'ja' |
| file_size_bytes | NUMBER | ユーザー表示用 |
| download_count | NUMBER DEFAULT 0 | 人気度計算用 |
| created_at | TIMESTAMP | |

### 3.2 `Users` テーブル

| カラム | 型 | 説明 |
|---|---|---|
| id | VARCHAR2(128) PK | Auth0 の `sub` クレーム（例: `auth0\|507f1f...`） |
| email | VARCHAR2(255) UNIQUE | Auth0がマスター。注文確認メール等のためDBにもキャッシュ保持。Auth0側のメール変更はWebhookで同期 |
| role | VARCHAR2(20) | ADMIN / USER |
| created_at | TIMESTAMP | |

> **Auth0採用の設計意図:** Auth0がログイン認証のマスター。メールアドレス＋パスワードログインに加え、Google / GitHubのSSO、SMS・認証アプリによるMFA、不審ログイン検知（Anomaly Detection）をAuth0に委譲することでアプリ側の認証実装コストをゼロにする。Account Linking（同一メールアドレスのソーシャルログインとパスワードログインの統合）は本番化時に設定する。

### 3.3 `Orders` テーブル（プロトタイプ設計）

| カラム | 型 | 説明 |
|---|---|---|
| id | RAW(16) PK | |
| user_id | VARCHAR2(128) FK → Users.id | |
| book_id | RAW(16) FK → Books.id | |
| stripe_session_id | VARCHAR2(200) UNIQUE | Webhookの冪等性確保に必須 |
| amount | NUMBER(10,2) | 決済時の金額 |
| status | VARCHAR2(20) | PENDING / COMPLETED / REFUNDED |
| purchased_at | TIMESTAMP | 決済完了日時 |
| expires_at | TIMESTAMP | アクセス権の有効期限（NULL=無期限） |
| created_at | TIMESTAMP | |

> **冪等性:** `stripe_session_id` にUNIQUE制約を設けることで、Webhookが重複配信された場合の二重処理を防ぐ。

### 3.4 `Favorites` テーブル

| カラム | 型 | 説明 |
|---|---|---|
| id | RAW(16) PK | |
| user_id | VARCHAR2(128) FK → Users.id ON DELETE CASCADE | |
| book_id | RAW(16) FK → Books.id ON DELETE CASCADE | |
| created_at | TIMESTAMP | |
| UNIQUE | (user_id, book_id) | |

### 3.5 `MoodPresets` テーブル

管理者がUIから感情カテゴリを追加・編集できるよう、プリセットベクトルをテーブルで管理する。

| カラム | 型 | 説明 |
|---|---|---|
| id | RAW(16) PK | |
| label | VARCHAR2(100) UNIQUE | 例: "泣ける"、"知性が磨かれる" |
| vector | VECTOR(1024, FLOAT32) | プリセット感情ベクトル |
| sort_order | NUMBER DEFAULT 0 | 表示順 |
| created_at | TIMESTAMP | |

### 3.6 インデックス

```sql
-- Vector Index（HNSW：近似最近傍検索の高速化）
CREATE VECTOR INDEX idx_books_vector
    ON Books(experience_vector)
    ORGANIZATION NEIGHBOR PARTITIONS
    WITH TARGET ACCURACY 95
    DISTANCE COSINE;

-- 通常インデックス
CREATE INDEX idx_books_published ON Books(is_published, published_at DESC);
CREATE INDEX idx_orders_user     ON Orders(user_id, status);
CREATE INDEX idx_orders_book     ON Orders(book_id);
CREATE INDEX idx_favorites_user  ON Favorites(user_id);
```

---

## 4. 機能詳細

### 4.1 独自機能：多次元サジェスト

**バックエンド処理（OCI Functions）:**

1. 管理者が本を登録すると Worker が非同期で OCI Functions の Embedding バッチを呼び出す
2. `OCI Generative AI (Cohere embed-multilingual-v3.0)` があらすじを解析
3. 読後の情緒（例：切ない、高揚感、深い洞察）を抽出し、Embedding API でベクトル化
4. `Books.experience_vector` に保存

**フロントエンド表示:**

- トップページにて、`MoodPresets` テーブルのプリセットベクトルとの Cosine Similarity を計算し、上位10件を表示
- Next.js ISR（60秒）でキャッシュし、ベクトル計算負荷を軽減

### 4.2 ユーザー機能

**お試し読書（プレビュー）:**

- PDFの先頭10ページを `/api/books/:id/preview` 経由でストリーム配信
- Worker が pdf-lib で抽出し、ウォーターマークを付与して Object Storage に別保存
- BFF が Object Storage からストリームして `Content-Disposition: inline` で返す

**PDF閲覧（購入済み）:**

- `/api/books/:id/read` エンドポイントで BFF が直接ストリーム配信
- Object Storage の Pre-signed URL（有効期限5分）を BFF 内部でのみ使用し、フロントエンドには一切露出しない
- `Orders.expires_at` でアクセス権の有効期限を管理（NULL=無期限）
- ブラウザの PDF ビューアで `#toolbar=0` パラメータを付与してダウンロードボタンを抑制

**購入フロー:**

1. 購入ボタン押下 → BFF が Go API の `/api/checkout` を呼び出し
2. Go API が Stripe Checkout Session を作成し PENDING オーダーを記録
3. Stripe Checkout ページへリダイレクト
4. 決済完了後、Stripe が Webhook を送信
5. Go API が `stripe-signature` ヘッダを検証（署名検証通過後のみ処理を継続）
6. `checkout.session.completed` イベント確認後、`Orders` テーブルを COMPLETED に更新

> **セキュリティ要件:** Stripe Webhook の更新処理は、必ず署名検証（`stripe-signature` ヘッダの検証）通過後かつ `checkout.session.completed` イベント確認後にのみ実行する。`stripe_session_id` の UNIQUE 制約で Webhook 二重配信を防ぐ。

### 4.3 管理者機能

**コンテンツ管理:**

- PDF アップロード時に、Container Instances 内の非同期 Worker（pdf-lib / Node.js）が先頭10ページを自動抽出・別保存
- Worker が `FOR UPDATE SKIP LOCKED` で並列安全にキューを処理（5秒ポーリング）
- `OCI Functions` による Embedding 生成（あらすじ → ベクトル）
- `MoodPresets` の追加・編集・並び替え UI

**ユーザー管理:**

- ユーザーの編集・削除（物理削除 / 論理削除）

---

## 5. API・ワークフロー設計

### 5.1 本の追加フロー（Admin）

```
POST /admin/books
  └─ JWT検証（ADMIN ロール必須）
  └─ PDF を Object Storage へアップロード
  └─ Books レコードを INSERT（preview_object_path = NULL）
  └─ Worker が5秒以内に検知（FOR UPDATE SKIP LOCKED）
       └─ pdf-lib で先頭10ページ抽出 → preview バケットへアップロード
       └─ OCI Functions の Embedding バッチを呼び出し
            └─ OCI GenAI で Embedding 生成
            └─ Books.experience_vector を UPDATE
```

### 5.2 サジェスト取得（User）

`GET /api/books/recommend?mood_id=<uuid>`

```sql
SELECT LOWER(RAWTOHEX(id)), title, author, price,
       VECTOR_DISTANCE(experience_vector, TO_VECTOR(:target), COSINE) AS similarity
FROM Books
WHERE is_published = 1
  AND experience_vector IS NOT NULL
ORDER BY similarity ASC
FETCH FIRST 10 ROWS ONLY;
```

### 5.3 PDF 配信（BFF パターン）

```
GET /api/books/:id/read
  └─ API Gateway: JWT 検証 + レートリミット（1 req/s/IP）
  └─ Go API: Auth0 JWT 検証
  └─ Go API: Orders テーブルで購入済み・expires_at 確認
  └─ Go API: Object Storage から StreamObject（ReadCloser）
  └─ Go API: Content-Type: application/pdf / Content-Disposition: inline でストリーム
  ※ Pre-signed URL はサーバー内でのみ使用、フロントに一切露出しない
```

### 5.4 エンドポイント一覧

| メソッド | パス | 認証 | 説明 |
|---|---|---|---|
| GET | /health | 不要 | ヘルスチェック |
| GET | /api/books | 不要 | 書籍一覧（ページネーション） |
| GET | /api/books/:id | 不要 | 書籍詳細 |
| GET | /api/books/:id/preview | 不要 | プレビュー PDF ストリーム |
| GET | /api/books/recommend | JWT | ムード別サジェスト |
| GET | /api/books/:id/read | JWT + 購入確認 | フル PDF ストリーム |
| GET | /api/moods | 不要 | MoodPresets 一覧 |
| POST | /api/checkout | JWT | Stripe Checkout Session 作成 |
| POST | /api/webhooks/stripe | 署名検証のみ | Stripe Webhook 受信 |
| GET | /admin/books | JWT + ADMIN | 管理者用書籍一覧 |
| POST | /admin/books | JWT + ADMIN | 書籍アップロード |

---

## 6. 実装構成

### ディレクトリ構成

```
cbookshelf/
├── apps/
│   ├── api/                             # Go + Gin バックエンド API
│   │   ├── cmd/server/main.go           # エントリポイント・ルーター定義
│   │   ├── internal/
│   │   │   ├── handler/handler.go      # 全エンドポイント実装
│   │   │   ├── middleware/auth.go      # Auth0 JWT 検証（keyfunc 使用）
│   │   │   ├── repository/             # DB アクセス層（VECTOR_DISTANCE / 冪等Webhook）
│   │   │   ├── service/objectstorage.go # OCI Object Storage（Instance Principal）
│   │   │   ├── genai/embedding.go      # OCI GenAI Embedding 呼び出し
│   │   │   └── model/model.go          # データモデル定義
│   │   ├── pkg/oracle/db.go            # Autonomous DB 接続プール
│   │   ├── go.mod
│   │   └── Dockerfile
│   │
│   ├── bff/                             # Next.js 14 BFF
│   │   ├── src/
│   │   │   ├── app/                    # App Router ページ
│   │   │   │   ├── page.tsx            # トップページ（ISR + ムードセレクター）
│   │   │   │   ├── books/[id]/page.tsx # 書籍詳細・プレビュー・購入ボタン
│   │   │   │   ├── books/[id]/read/    # 購入済みフル PDF 閲覧
│   │   │   │   └── api/                # Auth0 ルート・ヘルスチェック
│   │   │   ├── components/             # Header / BookGrid / PdfViewer / PurchaseButton
│   │   │   ├── lib/                    # API クライアント・ユーティリティ
│   │   │   └── types/                  # TypeScript 型定義
│   │   ├── next.config.js
│   │   ├── package.json
│   │   └── Dockerfile
│   │
│   └── worker/                          # Node.js PDF Worker
│       ├── src/
│       │   ├── index.ts                # エントリポイント・DB プール・ヘルスチェック
│       │   ├── pdf/extractor.ts        # pdf-lib による先頭10ページ抽出
│       │   ├── embedding/generator.ts  # OCI GenAI Embedding 生成
│       │   └── queue/
│       │       ├── processor.ts        # DB ポーリング（FOR UPDATE SKIP LOCKED）
│       │       └── objectstorage.ts    # Object Storage アップロード/ダウンロード
│       ├── package.json
│       └── Dockerfile
│
└── infra/
    ├── terraform/                       # OCI インフラ定義（Terraform）
    │   ├── main.tf                     # Provider / Locals / ADs
    │   ├── variables.tf                # 全変数定義
    │   ├── network.tf                  # VCN / Subnets / IGW / NAT / SGW
    │   ├── database.tf                 # Autonomous DB 23ai（ECPU / 自動スケール）
    │   ├── storage.tf                  # Object Storage 3バケット
    │   ├── container.tf                # Container Instances + Dynamic Group + IAM
    │   ├── functions.tf                # OCI Functions（Embedding バッチ）
    │   ├── api_gateway.tf              # API Gateway（ルート別レートリミット / JWT）
    │   ├── outputs.tf                  # デプロイ後確認用出力
    │   └── terraform.tfvars.example
    └── scripts/
        ├── deploy.sh                   # ビルド→OCIR プッシュ→Terraform apply→ヘルスチェック
        ├── init_db.sh                  # DB スキーマ初期化（--reset オプション付き）
        └── rotate_secrets.sh           # ADB パスワード・Stripe シークレットローテーション
```

### 主要ライブラリ

| 層 | ライブラリ | 用途 |
|---|---|---|
| Go API | `gin-gonic/gin` | HTTP フレームワーク |
| Go API | `MicahParks/keyfunc/v3` | Auth0 JWKS 取得・RSA公開鍵パース・自動更新 |
| Go API | `golang-jwt/jwt/v5` | JWT 検証 |
| Go API | `oracle/oci-go-sdk/v65` | Object Storage / Instance Principal 認証 |
| Go API | `godror/godror` | Oracle DB ドライバ（mTLS Wallet 対応） |
| Go API | `stripe/stripe-go/v76` | Stripe SDK（Webhook 署名検証含む） |
| Worker | `pdf-lib` | PDF 先頭10ページ抽出・ウォーターマーク付与 |
| Worker | `oracledb` | Oracle DB ドライバ（Node.js） |
| BFF | `next` 14 | App Router / Server Components / ISR |
| BFF | `@auth0/nextjs-auth0` | Auth0 SDK（ルートハンドラ・セッション管理） |

---

## 7. 非機能要件・制約

### パフォーマンス

- Container Instances は常時1台以上起動（コールドスタートなし）
- Next.js ISR（60秒）で書籍一覧・サジェストをキャッシュ
- HNSW Vector Index で VECTOR_DISTANCE 計算を高速化
- OCI Functions による Embedding バッチはイベント駆動で非同期実行

### セキュリティ

- PDFへの直接アクセスを禁止（BFF 経由のストリーム配信のみ）
- Pre-signed URL の有効期限は5分。フロントに URL を露出しない（BFF 内部でのみ使用）
- Stripe を使用し、決済情報はサーバー内に保持しない
- Stripe Webhook は `stripe-signature` ヘッダ検証必須
- Auth0 JWT 検証を API Gateway と Go API の二段階で実施
- Object Storage の PDF / Preview バケットは非公開（`NoPublicAccess`）
- Autonomous DB はプライベートエンドポイント + mTLS 接続のみ許可

### 運用

- 銀行振込・コンビニ払いを排除し、入金確認作業をゼロにする
- API Gateway でレートリミットを設定（`/recommend`: 1 req/s/IP、PDF配信: 1 req/s/IP）
- ADB パスワードは `rotate_secrets.sh` で定期ローテーション
- Terraform state は OCI Object Storage Backend + 暗号化バケットで管理（本番移行時）

---

## 8. デプロイ手順

### 初回セットアップ

```bash
# 1. 変数ファイルの準備
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# terraform.tfvars を編集

# 2. 機密情報を環境変数で設定
export TF_VAR_adb_admin_password='your-strong-password'
export TF_VAR_stripe_webhook_secret='whsec_xxxxx'
export OCI_TENANCY_NAMESPACE='your-namespace'
export OCI_COMPARTMENT_OCID='ocid1.compartment.oc1..xxxxx'
export OCI_REGION='ap-tokyo-1'

# 3. インフラ構築
terraform init && terraform apply

# 4. DB スキーマ初期化
./infra/scripts/init_db.sh
```

### 日常デプロイ

```bash
# 全サービスデプロイ（Git SHA タグ）
./infra/scripts/deploy.sh

# 特定サービスのみ
./infra/scripts/deploy.sh --service api

# ドライラン
./infra/scripts/deploy.sh --dry-run
```
