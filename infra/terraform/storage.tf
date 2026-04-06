# ============================================================
# storage.tf — Object Storage Buckets
# ============================================================

# ── Namespace（テナンシー共通）──────────────────────────────
data "oci_objectstorage_namespace" "ns" {
  compartment_id = var.compartment_ocid
}

# ── PDF 原稿バケット（非公開・暗号化必須）───────────────────
resource "oci_objectstorage_bucket" "pdf" {
  compartment_id = var.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.ns.namespace
  name           = var.bucket_pdf_name
  access_type    = "NoPublicAccess"
  storage_tier   = "Standard"

  # サーバーサイド暗号化（Oracle Managed Key）
  # 要件が高まった場合は Customer Managed Key（OCI Vault）に移行
  freeform_tags = local.common_tags
}

# ── プレビューバケット（先頭10ページ・非公開）───────────────
resource "oci_objectstorage_bucket" "preview" {
  compartment_id = var.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.ns.namespace
  name           = var.bucket_preview_name
  access_type    = "NoPublicAccess"
  storage_tier   = "Standard"
  freeform_tags  = local.common_tags
}

# ── 書影バケット（CDN 配信のためパブリック読み取り可） ───────
resource "oci_objectstorage_bucket" "cover" {
  compartment_id = var.compartment_ocid
  namespace      = data.oci_objectstorage_namespace.ns.namespace
  name           = var.bucket_cover_name
  # 書影は公開画像のためパブリック読み取りを許可
  access_type   = "ObjectRead"
  storage_tier  = "Standard"
  freeform_tags = local.common_tags
}

# ── ライフサイクルポリシー（PDF バケット）────────────────────
# 未使用の一時アップロードオブジェクトを自動削除（7日）
resource "oci_objectstorage_object_lifecycle_policy" "pdf" {
  namespace = data.oci_objectstorage_namespace.ns.namespace
  bucket    = oci_objectstorage_bucket.pdf.name

  rules {
    name        = "delete-incomplete-multipart"
    action      = "ABORT"
    time_amount = 7
    time_unit   = "DAYS"
    is_enabled  = true

    object_name_filter {
      inclusion_prefixes = ["tmp/"]
    }
  }
}

# ── Pre-signed URL 生成ポリシー（IAM）───────────────────────
# Container Instances の Dynamic Group にバケット読み取りを許可
# （ポリシー文は iam.tf で管理）

# ── Outputs ──────────────────────────────────────────────────
output "bucket_pdf_name" {
  value = oci_objectstorage_bucket.pdf.name
}

output "bucket_preview_name" {
  value = oci_objectstorage_bucket.preview.name
}

output "bucket_cover_name" {
  value = oci_objectstorage_bucket.cover.name
}

output "object_storage_namespace" {
  value = data.oci_objectstorage_namespace.ns.namespace
}
