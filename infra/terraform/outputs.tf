# ============================================================
# outputs.tf — デプロイ後の確認用まとめ出力
# ============================================================

output "summary" {
  description = "デプロイ後に確認すべき主要エンドポイント・リソース一覧"
  value = <<-EOT
    ============================================================
    Contextual Bookshelf — ${var.env} 環境 デプロイ完了
    ============================================================

    [API Gateway]
    Public Endpoint : https://${oci_apigateway_gateway.main.hostname}

    [Container Instances]
    BFF (Next.js)   : ${oci_container_instances_container_instance.bff.vnics[0].private_ip}:3000
    API (Go)        : ${oci_container_instances_container_instance.api.vnics[0].private_ip}:8080
    Worker (PDF)    : ${oci_container_instances_container_instance.worker.vnics[0].private_ip}:9090

    [Autonomous DB]
    Private EP      : ${oci_database_autonomous_database.main.private_endpoint}
    DB Name         : ${oci_database_autonomous_database.main.db_name}

    [Object Storage]
    Namespace       : ${data.oci_objectstorage_namespace.ns.namespace}
    PDF Bucket      : ${oci_objectstorage_bucket.pdf.name}
    Preview Bucket  : ${oci_objectstorage_bucket.preview.name}
    Cover Bucket    : ${oci_objectstorage_bucket.cover.name}

    [OCI Functions]
    Embedding Fn    : ${oci_functions_function.embedding.invoke_endpoint}

    ============================================================
    次のステップ:
    1. scripts/init_db.sh を実行して DB スキーマを適用
    2. scripts/deploy.sh でコンテナイメージをプッシュ・更新
    ============================================================
  EOT
}
