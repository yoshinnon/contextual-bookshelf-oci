# ============================================================
# database.tf — Autonomous Database 23ai (ECPU / Auto-scale)
# ============================================================

resource "oci_database_autonomous_database" "main" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-adb"
  db_name        = replace("${local.prefix}db", "-", "")

  # ECPU ベース・自動スケール有効
  compute_model                    = "ECPU"
  compute_count                    = var.adb_ecpu_count
  is_auto_scaling_enabled          = true
  is_auto_scaling_for_storage_enabled = true
  data_storage_size_in_tbs         = var.adb_storage_tb

  # Autonomous Transaction Processing（汎用 OLTP）
  db_workload = "OLTP"

  # DB バージョン 23ai
  db_version = "23ai"

  # 管理者パスワード（TF_VAR_adb_admin_password で渡す）
  admin_password = var.adb_admin_password

  # プライベートエンドポイント（VCN 内からのみアクセス）
  subnet_id                  = oci_core_subnet.private.id
  private_endpoint_label     = "${replace(local.prefix, "-", "")}adb"
  is_mtls_connection_required = true

  # ライセンス
  license_model = "LICENSE_INCLUDED"

  freeform_tags = local.common_tags

  lifecycle {
    # パスワードの差分を無視（rotate は手動実施）
    ignore_changes = [admin_password]
  }
}

# ── Wallet（mTLS 接続用）────────────────────────────────────
# Wallet は Terraform で生成し、OCI Vault に保存する
# Container Instances 起動時に環境変数経由で注入する
resource "oci_database_autonomous_database_wallet" "main" {
  autonomous_database_id = oci_database_autonomous_database.main.id
  password               = var.adb_admin_password
  generate_type          = "SINGLE"   # 単一 DB 用ウォレット
  base64_encode_content  = true
}

# ── Outputs ──────────────────────────────────────────────────
output "adb_id" {
  description = "Autonomous DB の OCID"
  value       = oci_database_autonomous_database.main.id
}

output "adb_private_endpoint" {
  description = "Autonomous DB のプライベートエンドポイント"
  value       = oci_database_autonomous_database.main.private_endpoint
}

output "adb_connection_strings" {
  description = "接続文字列（mTLS）"
  value       = oci_database_autonomous_database.main.connection_strings
  sensitive   = true
}
