# ============================================================
# variables.tf — Contextual Bookshelf
# ============================================================

# ── OCI Provider ────────────────────────────────────────────
variable "tenancy_ocid" {
  description = "OCI テナンシーの OCID"
  type        = string
}

variable "user_ocid" {
  description = "Terraform 実行ユーザーの OCID"
  type        = string
}

variable "fingerprint" {
  description = "API 署名キーのフィンガープリント"
  type        = string
}

variable "private_key_path" {
  description = "API 署名秘密鍵のローカルパス"
  type        = string
  default     = "~/.oci/oci_api_key.pem"
}

variable "region" {
  description = "OCI リージョン"
  type        = string
  default     = "ap-tokyo-1"
}

variable "compartment_ocid" {
  description = "リソースを配置するコンパートメントの OCID"
  type        = string
}

# ── Project ─────────────────────────────────────────────────
variable "project" {
  description = "プロジェクト名（リソース命名プレフィックスに使用）"
  type        = string
  default     = "cbookshelf"
}

variable "env" {
  description = "環境識別子"
  type        = string
  default     = "prod"
  validation {
    condition     = contains(["prod", "stg", "dev"], var.env)
    error_message = "env は prod / stg / dev のいずれかを指定してください。"
  }
}

# ── Network ─────────────────────────────────────────────────
variable "vcn_cidr" {
  description = "VCN の CIDR ブロック"
  type        = string
  default     = "10.0.0.0/16"
}

variable "subnet_public_cidr" {
  description = "パブリックサブネット CIDR（API Gateway / Load Balancer 用）"
  type        = string
  default     = "10.0.1.0/24"
}

variable "subnet_private_cidr" {
  description = "プライベートサブネット CIDR（Container Instances / DB 用）"
  type        = string
  default     = "10.0.2.0/24"
}

# ── Autonomous Database ──────────────────────────────────────
variable "adb_admin_password" {
  description = "Autonomous DB の ADMIN パスワード（TF_VAR_adb_admin_password で渡す）"
  type        = string
  sensitive   = true
}

variable "adb_ecpu_count" {
  description = "Autonomous DB の ECPU 数（自動スケール有効時の基準値）"
  type        = number
  default     = 2
}

variable "adb_storage_tb" {
  description = "Autonomous DB のストレージ容量 (TB)"
  type        = number
  default     = 1
}

# ── Container Instances ──────────────────────────────────────
variable "container_ocpus" {
  description = "Container Instance の OCPU 数"
  type        = number
  default     = 2
}

variable "container_memory_gb" {
  description = "Container Instance のメモリ (GB)"
  type        = number
  default     = 4
}

variable "bff_image" {
  description = "Next.js BFF コンテナイメージ URI（OCIR）"
  type        = string
}

variable "api_image" {
  description = "Go API コンテナイメージ URI（OCIR）"
  type        = string
}

variable "worker_image" {
  description = "PDF Worker コンテナイメージ URI（OCIR）"
  type        = string
}

# ── Object Storage ───────────────────────────────────────────
variable "bucket_pdf_name" {
  description = "PDF 原稿バケット名"
  type        = string
  default     = "cbookshelf-pdf"
}

variable "bucket_preview_name" {
  description = "プレビュー（先頭10ページ）バケット名"
  type        = string
  default     = "cbookshelf-preview"
}

variable "bucket_cover_name" {
  description = "書影バケット名"
  type        = string
  default     = "cbookshelf-cover"
}

# ── Secrets（OCI Vault 経由で注入） ─────────────────────────
variable "auth0_domain" {
  description = "Auth0 ドメイン（例: your-tenant.auth0.com）"
  type        = string
}

variable "auth0_audience" {
  description = "Auth0 API Audience"
  type        = string
}

variable "stripe_webhook_secret" {
  description = "Stripe Webhook 署名シークレット"
  type        = string
  sensitive   = true
}
