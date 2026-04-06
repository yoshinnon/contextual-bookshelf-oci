# ============================================================
# main.tf — Contextual Bookshelf
# ============================================================

terraform {
  required_version = ">= 1.6.0"
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = "~> 6.0"
    }
  }

  # 本番運用では OCI Object Storage backend を使用
  # backend "s3" {
  #   bucket                      = "cbookshelf-tfstate"
  #   key                         = "prod/terraform.tfstate"
  #   region                      = "ap-tokyo-1"
  #   endpoint                    = "https://<namespace>.compat.objectstorage.ap-tokyo-1.oraclecloud.com"
  #   skip_region_validation      = true
  #   skip_credentials_validation = true
  #   skip_metadata_api_check     = true
  #   force_path_style            = true
  # }
}

provider "oci" {
  tenancy_ocid     = var.tenancy_ocid
  user_ocid        = var.user_ocid
  fingerprint      = var.fingerprint
  private_key_path = var.private_key_path
  region           = var.region
}

# ── Locals ───────────────────────────────────────────────────
locals {
  prefix = "${var.project}-${var.env}"

  common_tags = {
    Project     = var.project
    Environment = var.env
    ManagedBy   = "terraform"
  }
}

# ── Availability Domains ─────────────────────────────────────
data "oci_identity_availability_domains" "ads" {
  compartment_id = var.tenancy_ocid
}

locals {
  ad1 = data.oci_identity_availability_domains.ads.availability_domains[0].name
}
