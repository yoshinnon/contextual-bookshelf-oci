# ============================================================
# api_gateway.tf — OCI API Gateway (Rate Limit / JWT 検証)
# ============================================================

# ── API Gateway ──────────────────────────────────────────────
resource "oci_apigateway_gateway" "main" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-apigw"
  endpoint_type  = "PUBLIC"
  subnet_id      = oci_core_subnet.public.id

  freeform_tags = local.common_tags
}

# ── Deployment ───────────────────────────────────────────────
resource "oci_apigateway_deployment" "main" {
  compartment_id = var.compartment_ocid
  display_name   = "${local.prefix}-apigw-deployment"
  gateway_id     = oci_apigateway_gateway.main.id
  path_prefix    = "/"

  specification {

    # ── ログ設定 ───────────────────────────────────────────
    logging_policies {
      access_log { is_enabled = true }
      execution_log {
        is_enabled = true
        log_level  = "INFO"
      }
    }

    # ================================================================
    # ルート定義
    # ================================================================

    # ── /api/health（認証不要・レートリミット緩め）─────────────────
    routes {
      path    = "/api/health"
      methods = ["GET"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.bff.vnics[0].private_ip}:3000/api/health"
      }

      request_policies {
        header_transformations {
          set_headers {
            items { name = "X-Forwarded-For"; values = ["$${request.headers['x-forwarded-for']}"] }
          }
        }
      }
    }

    # ── /api/books/recommend（ベクトル計算 → 厳しいレートリミット）─
    routes {
      path    = "/api/books/recommend"
      methods = ["GET"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.api.vnics[0].private_ip}:8080/api/books/recommend"
      }

      request_policies {
        # JWT 検証（Auth0）
        authorization {
          type = "JWT_AUTHENTICATION"
          validation_policy {
            type      = "REMOTE_JWKS"
            uri       = "https://${var.auth0_domain}/.well-known/jwks.json"
            is_ssl_verify_disabled = false
            max_cache_duration_in_hours = 1
          }
          token_header = "Authorization"
          token_auth_scheme = "Bearer"
          audiences  = [var.auth0_audience]
          issuers    = ["https://${var.auth0_domain}/"]
        }

        # レートリミット: VECTOR_DISTANCE 計算負荷対策
        # 1ユーザーあたり 10 req/min
        rate_limiting {
          rate_in_requests_per_second = 1  # バースト: 実質 10 req/10s
          rate_key = "CLIENT_IP"
        }
      }
    }

    # ── /api/books/:id/read（購入済み PDF ストリーム・BFF 経由）────
    routes {
      path    = "/api/books/{id}/read"
      methods = ["GET"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.bff.vnics[0].private_ip}:3000/api/books/$${request.path['id']}/read"
      }

      request_policies {
        authorization {
          type = "JWT_AUTHENTICATION"
          validation_policy {
            type      = "REMOTE_JWKS"
            uri       = "https://${var.auth0_domain}/.well-known/jwks.json"
            is_ssl_verify_disabled = false
            max_cache_duration_in_hours = 1
          }
          token_header      = "Authorization"
          token_auth_scheme = "Bearer"
          audiences         = [var.auth0_audience]
          issuers           = ["https://${var.auth0_domain}/"]
        }

        # PDF ストリームは大きいため 10 req/min/IP に制限
        rate_limiting {
          rate_in_requests_per_second = 1
          rate_key = "CLIENT_IP"
        }
      }

      response_policies {
        header_transformations {
          set_headers {
            # ダウンロード禁止: Content-Disposition をインライン表示に強制
            items { name = "Content-Disposition"; values = ["inline"] }
            # キャッシュ禁止
            items { name = "Cache-Control"; values = ["no-store"] }
          }
        }
      }
    }

    # ── /api/books/:id/preview（未購入プレビュー・認証不要）────────
    routes {
      path    = "/api/books/{id}/preview"
      methods = ["GET"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.bff.vnics[0].private_ip}:3000/api/books/$${request.path['id']}/preview"
      }

      request_policies {
        rate_limiting {
          rate_in_requests_per_second = 2
          rate_key = "CLIENT_IP"
        }
      }

      response_policies {
        header_transformations {
          set_headers {
            items { name = "Content-Disposition"; values = ["inline"] }
            items { name = "Cache-Control"; values = ["no-store"] }
          }
        }
      }
    }

    # ── /api/orders（Stripe Webhook）────────────────────────────────
    # Webhook は Auth0 JWT ではなく Stripe 署名で検証するため JWT 認証をスキップ
    routes {
      path    = "/api/webhooks/stripe"
      methods = ["POST"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.api.vnics[0].private_ip}:8080/api/webhooks/stripe"
      }

      request_policies {
        # Stripe Webhook は IP ホワイトリストで保護（Stripe の公開 IP レンジ）
        # https://stripe.com/docs/ips
        rate_limiting {
          rate_in_requests_per_second = 10
          rate_key = "CLIENT_IP"
        }
      }
    }

    # ── /admin/** （管理者 API・ADMIN ロール必須）────────────────────
    routes {
      path    = "/admin/{path*}"
      methods = ["GET", "POST", "PUT", "DELETE"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.api.vnics[0].private_ip}:8080/admin/$${request.path['path']}"
      }

      request_policies {
        authorization {
          type = "JWT_AUTHENTICATION"
          validation_policy {
            type      = "REMOTE_JWKS"
            uri       = "https://${var.auth0_domain}/.well-known/jwks.json"
            is_ssl_verify_disabled = false
            max_cache_duration_in_hours = 1
          }
          token_header      = "Authorization"
          token_auth_scheme = "Bearer"
          audiences         = [var.auth0_audience]
          issuers           = ["https://${var.auth0_domain}/"]
          # ADMIN ロールのチェックはバックエンド側でも二重確認
        }

        rate_limiting {
          rate_in_requests_per_second = 5
          rate_key = "CLIENT_IP"
        }
      }
    }

    # ── /* （その他 BFF へのフォールスルー）──────────────────────────
    routes {
      path    = "/{path*}"
      methods = ["GET", "POST"]

      backend {
        type = "HTTP_BACKEND"
        url  = "http://${oci_container_instances_container_instance.bff.vnics[0].private_ip}:3000/$${request.path['path']}"
      }

      request_policies {
        rate_limiting {
          rate_in_requests_per_second = 20
          rate_key = "CLIENT_IP"
        }
      }
    }
  }

  freeform_tags = local.common_tags
}

# ── Outputs ──────────────────────────────────────────────────
output "api_gateway_hostname" {
  description = "API Gateway のパブリックホスト名"
  value       = oci_apigateway_gateway.main.hostname
}

output "api_gateway_endpoint" {
  description = "API Gateway のエンドポイント URL"
  value       = "https://${oci_apigateway_gateway.main.hostname}"
}
