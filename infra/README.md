# Contextual Bookshelf — インフラ構成

OCI Serverless アーキテクチャの Terraform 定義とデプロイスクリプト。

## ディレクトリ構成

```
infra/
├── terraform/
│   ├── main.tf           # Provider / Locals / ADs
│   ├── variables.tf      # 変数定義
│   ├── network.tf        # VCN / Subnets / Gateways / Security Lists
│   ├── database.tf       # Autonomous DB 23ai (ECPU / Auto-scale)
│   ├── storage.tf        # Object Storage Buckets
│   ├── container.tf      # Container Instances (BFF / API / Worker)
│   ├── functions.tf      # OCI Functions (Embedding バッチ)
│   ├── api_gateway.tf    # API Gateway (Rate Limit / JWT 検証)
│   ├── outputs.tf        # デプロイ後の確認用出力
│   └── terraform.tfvars.example  # 変数設定例
└── scripts/
    ├── deploy.sh          # メインデプロイスクリプト
    ├── init_db.sh         # DB スキーマ初期化
    └── rotate_secrets.sh  # シークレットローテーション
```

## 初回セットアップ

### 1. 前提条件

```bash
# 必要なツール
brew install terraform oci-cli docker

# OCI CLI の設定（初回のみ）
oci setup config
```

### 2. 変数ファイルの準備

```bash
cd infra/terraform
cp terraform.tfvars.example terraform.tfvars
# terraform.tfvars を編集して実際の値を設定
```

### 3. 機密情報を環境変数で設定

```bash
export TF_VAR_adb_admin_password='your-strong-password'
export TF_VAR_stripe_webhook_secret='whsec_xxxxx'
export OCI_TENANCY_NAMESPACE='your-namespace'
export OCI_COMPARTMENT_OCID='ocid1.compartment.oc1..xxxxx'
export OCI_REGION='ap-tokyo-1'
```

### 4. Terraform の初期化 & デプロイ

```bash
cd infra/terraform
terraform init
terraform plan     # 差分確認
terraform apply    # インフラ構築
```

### 5. DB スキーマの初期化

```bash
./infra/scripts/init_db.sh
# リセットして再作成する場合:
./infra/scripts/init_db.sh --reset
```

## 日常的なデプロイ

```bash
# 全サービスをデプロイ（Git SHA をタグに使用）
./infra/scripts/deploy.sh

# 特定サービスのみデプロイ
./infra/scripts/deploy.sh --service api

# カスタムタグ指定
./infra/scripts/deploy.sh --tag v1.2.3

# ドライラン（実際には変更しない）
./infra/scripts/deploy.sh --dry-run
```

## シークレットのローテーション

```bash
# ADB パスワードのローテーション
./infra/scripts/rotate_secrets.sh --target adb

# Stripe Webhook シークレットの更新手順確認
./infra/scripts/rotate_secrets.sh --target stripe
```

## セキュリティ注意事項

- `terraform.tfvars` は `.gitignore` に追加し、**絶対にコミットしない**
- 機密情報（パスワード・シークレット）は環境変数（`TF_VAR_*`）で渡す
- 本番運用では OCI Vault によるシークレット管理への移行を推奨
- Terraform state には機密情報が含まれるため、OCI Object Storage Backend + 暗号化バケットで管理する

## リソース構成

| リソース | 仕様 |
|---|---|
| OCI Region | ap-tokyo-1 |
| Container Instances | 2 OCPU / 4GB RAM（BFF / API / Worker 各1台） |
| Autonomous DB | ECPU ベース・自動スケール / 1TB |
| Object Storage | PDF / Preview / Cover バケット（各非公開 / Cover のみ公開読み取り） |
| OCI Functions | Embedding バッチ（256MB / 120秒タイムアウト） |
| API Gateway | Public エンドポイント / JWT 検証 / レートリミット |
