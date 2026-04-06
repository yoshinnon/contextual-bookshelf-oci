# ============================================================
# functions.tf — OCI Functions (Embedding バッチ)
# ============================================================

# ── Application ──────────────────────────────────────────────
resource "oci_functions_application" "main" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-fn-app"
  subnet_ids     = [oci_core_subnet.private.id]

  # OCI Functions のログを有効化
  trace_config {
    is_enabled = true
  }

  freeform_tags = local.common_tags
}

# ── Embedding Function ───────────────────────────────────────
# あらすじテキスト → VECTOR(1024, FLOAT32) に変換し DB に保存
resource "oci_functions_function" "embedding" {
  application_id = oci_functions_application.main.id
  display_name   = "${local.prefix}-fn-embedding"

  # OCIR イメージ（Worker と同じリポジトリから別タグで管理推奨）
  image = var.worker_image

  # メモリ: Embedding 処理は軽量なので 256MB で十分
  memory_in_mbs = "256"

  # タイムアウト: OCI Gen AI の応答を待つため余裕を持って設定
  timeout_in_seconds = 120

  config = {
    OCI_REGION                  = var.region
    GENAI_COMPARTMENT_ID        = var.compartment_ocid
    # Cohere embed-multilingual-v3.0 を使用（日本語対応）
    GENAI_EMBEDDING_MODEL_ID    = "cohere.embed-multilingual-v3.0"
    ADB_CONNECTION_STRING       = "cbookshelf_high"
    OBJECT_STORAGE_NAMESPACE    = data.oci_objectstorage_namespace.ns.namespace
  }

  freeform_tags = local.common_tags
}

# ── Dynamic Group（OCI Functions → OCI サービスアクセス） ────
resource "oci_identity_dynamic_group" "functions" {
  compartment_id = var.tenancy_ocid
  name           = "${local.prefix}-dg-functions"
  description    = "OCI Functions が OCI Gen AI / ADB にアクセスするための Dynamic Group"
  matching_rule  = "ALL {resource.type = 'fnfunc', resource.compartment.id = '${var.compartment_ocid}'}"
}

resource "oci_identity_policy" "functions" {
  compartment_id = var.tenancy_ocid
  name           = "${local.prefix}-policy-functions"
  description    = "OCI Functions 用 IAM ポリシー"

  statements = [
    "Allow dynamic-group ${oci_identity_dynamic_group.functions.name} to use generative-ai-family in compartment id ${var.compartment_ocid}",
    "Allow dynamic-group ${oci_identity_dynamic_group.functions.name} to use autonomous-database-family in compartment id ${var.compartment_ocid}",
    "Allow dynamic-group ${oci_identity_dynamic_group.functions.name} to read secret-bundle in compartment id ${var.compartment_ocid}",
  ]
}

# ── Outputs ──────────────────────────────────────────────────
output "embedding_function_id" {
  description = "Embedding Function の OCID"
  value       = oci_functions_function.embedding.id
}

output "embedding_function_invoke_endpoint" {
  description = "Embedding Function の呼び出しエンドポイント"
  value       = oci_functions_function.embedding.invoke_endpoint
}
