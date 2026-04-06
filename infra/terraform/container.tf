# ============================================================
# container.tf — Container Instances (BFF / API / Worker)
# ============================================================

# ── Dynamic Group（Container Instances → OCI サービスアクセス）
resource "oci_identity_dynamic_group" "containers" {
  compartment_id = var.tenancy_ocid
  name           = "${local.prefix}-dg-containers"
  description    = "Container Instances が OCI サービスにアクセスするための Dynamic Group"
  matching_rule  = "ALL {resource.type = 'computecontainerinstance', resource.compartment.id = '${var.compartment_ocid}'}"
}

# ── IAM Policy ───────────────────────────────────────────────
resource "oci_identity_policy" "containers" {
  compartment_id = var.tenancy_ocid
  name           = "${local.prefix}-policy-containers"
  description    = "Container Instances 用 IAM ポリシー"

  statements = [
    # Object Storage: PDF / プレビュー 読み書き
    "Allow dynamic-group ${oci_identity_dynamic_group.containers.name} to manage objects in compartment id ${var.compartment_ocid} where target.bucket.name = '${var.bucket_pdf_name}'",
    "Allow dynamic-group ${oci_identity_dynamic_group.containers.name} to manage objects in compartment id ${var.compartment_ocid} where target.bucket.name = '${var.bucket_preview_name}'",
    "Allow dynamic-group ${oci_identity_dynamic_group.containers.name} to manage objects in compartment id ${var.compartment_ocid} where target.bucket.name = '${var.bucket_cover_name}'",
    # OCI Generative AI 呼び出し
    "Allow dynamic-group ${oci_identity_dynamic_group.containers.name} to use generative-ai-family in compartment id ${var.compartment_ocid}",
    # Vault シークレット読み取り
    "Allow dynamic-group ${oci_identity_dynamic_group.containers.name} to read secret-bundle in compartment id ${var.compartment_ocid}",
  ]
}

# ── 共通環境変数 ─────────────────────────────────────────────
locals {
  common_env = [
    { name = "OCI_REGION", value = var.region },
    { name = "OBJECT_STORAGE_NAMESPACE", value = data.oci_objectstorage_namespace.ns.namespace },
    { name = "BUCKET_PDF", value = var.bucket_pdf_name },
    { name = "BUCKET_PREVIEW", value = var.bucket_preview_name },
    { name = "BUCKET_COVER", value = var.bucket_cover_name },
    { name = "ADB_CONNECTION_STRING", value = "cbookshelf_high" },
    { name = "AUTH0_DOMAIN", value = var.auth0_domain },
    { name = "AUTH0_AUDIENCE", value = var.auth0_audience },
    { name = "PRESIGNED_URL_EXPIRY_SECONDS", value = "300" }, # 5分
  ]
}

# ── Next.js BFF ──────────────────────────────────────────────
resource "oci_container_instances_container_instance" "bff" {
  compartment_id      = var.compartment_ocid
  availability_domain = local.ad1
  display_name        = "${local.prefix}-bff"

  shape = "CI.Standard.E4.Flex"
  shape_config {
    ocpus         = var.container_ocpus
    memory_in_gbs = var.container_memory_gb
  }

  vnics {
    subnet_id             = oci_core_subnet.private.id
    is_public_ip_assigned = false
    display_name          = "${local.prefix}-bff-vnic"
  }

  containers {
    display_name = "nextjs-bff"
    image_url    = var.bff_image

    environment_variables = merge(
      { for env in local.common_env : env.name => env.value },
      {
        PORT        = "3000"
        API_BASE_URL = "http://${oci_container_instances_container_instance.api.vnics[0].private_ip}:8080"
      }
    )

    # ヘルスチェック（コールドスタート対策）
    health_checks {
      health_check_type = "HTTP"
      port              = 3000
      path              = "/api/health"
      interval_in_seconds = 30
      timeout_in_seconds  = 10
      failure_action      = "KILL"
    }

    resource_config {
      memory_limit_in_gbs = var.container_memory_gb
      vcpus_limit         = var.container_ocpus
    }
  }

  freeform_tags = local.common_tags
}

# ── Go API ───────────────────────────────────────────────────
resource "oci_container_instances_container_instance" "api" {
  compartment_id      = var.compartment_ocid
  availability_domain = local.ad1
  display_name        = "${local.prefix}-api"

  shape = "CI.Standard.E4.Flex"
  shape_config {
    ocpus         = var.container_ocpus
    memory_in_gbs = var.container_memory_gb
  }

  vnics {
    subnet_id             = oci_core_subnet.private.id
    is_public_ip_assigned = false
    display_name          = "${local.prefix}-api-vnic"
  }

  containers {
    display_name = "go-api"
    image_url    = var.api_image

    environment_variables = merge(
      { for env in local.common_env : env.name => env.value },
      {
        PORT                   = "8080"
        STRIPE_WEBHOOK_SECRET  = var.stripe_webhook_secret
        GIN_MODE               = "release"
      }
    )

    health_checks {
      health_check_type   = "HTTP"
      port                = 8080
      path                = "/health"
      interval_in_seconds = 30
      timeout_in_seconds  = 10
      failure_action      = "KILL"
    }

    resource_config {
      memory_limit_in_gbs = var.container_memory_gb
      vcpus_limit         = var.container_ocpus
    }
  }

  freeform_tags = local.common_tags
}

# ── PDF Worker（非同期バッチ）────────────────────────────────
resource "oci_container_instances_container_instance" "worker" {
  compartment_id      = var.compartment_ocid
  availability_domain = local.ad1
  display_name        = "${local.prefix}-worker"

  shape = "CI.Standard.E4.Flex"
  shape_config {
    # Worker は PDF 処理がメインのため CPU 高め
    ocpus         = var.container_ocpus
    memory_in_gbs = var.container_memory_gb
  }

  vnics {
    subnet_id             = oci_core_subnet.private.id
    is_public_ip_assigned = false
    display_name          = "${local.prefix}-worker-vnic"
  }

  containers {
    display_name = "pdf-worker"
    image_url    = var.worker_image

    environment_variables = merge(
      { for env in local.common_env : env.name => env.value },
      {
        WORKER_CONCURRENCY  = "4"
        PREVIEW_PAGE_COUNT  = "10"
        # OCI Functions の Embedding エンドポイント
        EMBEDDING_FUNCTION_ENDPOINT = oci_functions_function.embedding.invoke_endpoint
      }
    )

    health_checks {
      health_check_type   = "TCP"
      port                = 9090
      interval_in_seconds = 60
      timeout_in_seconds  = 10
      failure_action      = "KILL"
    }

    resource_config {
      memory_limit_in_gbs = var.container_memory_gb
      vcpus_limit         = var.container_ocpus
    }
  }

  freeform_tags = local.common_tags
}

# ── Outputs ──────────────────────────────────────────────────
output "bff_private_ip" {
  description = "BFF のプライベート IP"
  value       = oci_container_instances_container_instance.bff.vnics[0].private_ip
}

output "api_private_ip" {
  description = "Go API のプライベート IP"
  value       = oci_container_instances_container_instance.api.vnics[0].private_ip
}
