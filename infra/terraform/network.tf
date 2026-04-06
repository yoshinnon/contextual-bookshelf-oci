# ============================================================
# network.tf — VCN / Subnets / Gateways / Security Lists
# ============================================================

# ── VCN ─────────────────────────────────────────────────────
resource "oci_core_vcn" "main" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-vcn"
  cidr_blocks    = [var.vcn_cidr]
  dns_label      = replace(local.prefix, "-", "")
  freeform_tags  = local.common_tags
}

# ── Internet Gateway（パブリックサブネット用） ────────────────
resource "oci_core_internet_gateway" "igw" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-igw"
  enabled        = true
  freeform_tags  = local.common_tags
}

# ── NAT Gateway（プライベートサブネット → 外部通信用） ────────
resource "oci_core_nat_gateway" "nat" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-nat"
  freeform_tags  = local.common_tags
}

# ── Service Gateway（Object Storage / Autonomous DB アクセス） 
data "oci_core_services" "all" {}

locals {
  all_services_id = [
    for s in data.oci_core_services.all.services :
    s.id if length(regexall("All .* Services In Oracle Services Network", s.name)) > 0
  ][0]
}

resource "oci_core_service_gateway" "sgw" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-sgw"
  services {
    service_id = local.all_services_id
  }
  freeform_tags = local.common_tags
}

# ── Route Tables ─────────────────────────────────────────────
resource "oci_core_route_table" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-rt-public"
  freeform_tags  = local.common_tags

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.igw.id
  }
}

resource "oci_core_route_table" "private" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-rt-private"
  freeform_tags  = local.common_tags

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_nat_gateway.nat.id
  }

  route_rules {
    destination       = "all-nrt-services-in-oracle-services-network"
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.sgw.id
  }
}

# ── Security Lists ────────────────────────────────────────────
# パブリック（API Gateway / Load Balancer）
resource "oci_core_security_list" "public" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-sl-public"
  freeform_tags  = local.common_tags

  ingress_security_rules {
    protocol    = "6" # TCP
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    tcp_options { min = 443; max = 443 }
    description = "HTTPS inbound"
  }

  ingress_security_rules {
    protocol    = "6"
    source      = "0.0.0.0/0"
    source_type = "CIDR_BLOCK"
    tcp_options { min = 80; max = 80 }
    description = "HTTP inbound (redirect to HTTPS)"
  }

  egress_security_rules {
    protocol         = "all"
    destination      = "0.0.0.0/0"
    destination_type = "CIDR_BLOCK"
    description      = "All outbound"
  }
}

# プライベート（Container Instances / DB）
resource "oci_core_security_list" "private" {
  compartment_id = var.compartment_ocid
  vcn_id         = oci_core_vcn.main.id
  display_name   = "${local.prefix}-sl-private"
  freeform_tags  = local.common_tags

  # API Gateway → BFF (3000)
  ingress_security_rules {
    protocol    = "6"
    source      = var.subnet_public_cidr
    source_type = "CIDR_BLOCK"
    tcp_options { min = 3000; max = 3000 }
    description = "API Gateway → Next.js BFF"
  }

  # API Gateway → Go API (8080)
  ingress_security_rules {
    protocol    = "6"
    source      = var.subnet_public_cidr
    source_type = "CIDR_BLOCK"
    tcp_options { min = 8080; max = 8080 }
    description = "API Gateway → Go API"
  }

  # Autonomous DB (1522 - mTLS)
  ingress_security_rules {
    protocol    = "6"
    source      = var.subnet_private_cidr
    source_type = "CIDR_BLOCK"
    tcp_options { min = 1522; max = 1522 }
    description = "Container Instances → Autonomous DB (mTLS)"
  }

  egress_security_rules {
    protocol         = "all"
    destination      = "0.0.0.0/0"
    destination_type = "CIDR_BLOCK"
    description      = "All outbound（NAT / SGW 経由）"
  }
}

# ── Subnets ──────────────────────────────────────────────────
resource "oci_core_subnet" "public" {
  compartment_id    = var.compartment_ocid
  vcn_id            = oci_core_vcn.main.id
  display_name      = "${local.prefix}-subnet-public"
  cidr_block        = var.subnet_public_cidr
  dns_label         = "public"
  route_table_id    = oci_core_route_table.public.id
  security_list_ids = [oci_core_security_list.public.id]
  freeform_tags     = local.common_tags
}

resource "oci_core_subnet" "private" {
  compartment_id             = var.compartment_ocid
  vcn_id                     = oci_core_vcn.main.id
  display_name               = "${local.prefix}-subnet-private"
  cidr_block                 = var.subnet_private_cidr
  dns_label                  = "private"
  prohibit_public_ip_on_vnic = true
  route_table_id             = oci_core_route_table.private.id
  security_list_ids          = [oci_core_security_list.private.id]
  freeform_tags              = local.common_tags
}
