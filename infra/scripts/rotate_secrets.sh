#!/usr/bin/env bash
# ============================================================
# rotate_secrets.sh — シークレットローテーションスクリプト
# ============================================================
# 対象:
#   - Autonomous DB ADMIN パスワード
#   - Stripe Webhook シークレット
#
# 使用方法:
#   ./scripts/rotate_secrets.sh --target adb|stripe|all
# ============================================================
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; BOLD='\033[1m'; RESET='\033[0m'

log_info()  { echo -e "${BLUE}[INFO]${RESET}  $*"; }
log_ok()    { echo -e "${GREEN}[OK]${RESET}    $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
log_error() { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
log_step()  { echo -e "\n${BOLD}▶ $*${RESET}"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TERRAFORM_DIR="${SCRIPT_DIR}/../infra/terraform"
TARGET="all"

while [[ $# -gt 0 ]]; do
  case $1 in
    --target) TARGET="$2"; shift 2 ;;
    --help|-h)
      echo "Usage: $0 --target adb|stripe|all"
      exit 0 ;;
    *) log_error "不明なオプション: $1"; exit 1 ;;
  esac
done

# ── パスワード生成ユーティリティ ─────────────────────────────
generate_password() {
  # ADB パスワード要件: 12文字以上、大文字/小文字/数字/記号を含む
  LC_ALL=C tr -dc 'A-Za-z0-9!#$%&()*+,-./:;<=>?@[]^_{|}~' </dev/urandom \
    | head -c 24
  echo
}

# ── ADB パスワードローテーション ─────────────────────────────
rotate_adb_password() {
  log_step "Autonomous DB パスワードのローテーション"

  : "${OCI_COMPARTMENT_OCID:?OCI_COMPARTMENT_OCID を設定してください}"

  # Terraform output から ADB ID を取得
  cd "${TERRAFORM_DIR}"
  ADB_ID=$(terraform output -raw adb_id 2>/dev/null || echo "")

  if [[ -z "${ADB_ID}" ]]; then
    log_error "ADB ID が取得できません。terraform apply 済みか確認してください。"
    exit 1
  fi

  NEW_PASSWORD=$(generate_password)

  log_info "新しい ADB パスワードを OCI CLI で更新中..."
  oci db autonomous-database update \
    --autonomous-database-id "${ADB_ID}" \
    --admin-password "${NEW_PASSWORD}" \
    --wait-for-state AVAILABLE \
    --max-wait-seconds 300

  log_ok "ADB パスワード更新完了"

  # OCI Vault にシークレットとして保存（推奨）
  log_info "新しいパスワードを環境変数に設定してください:"
  echo ""
  echo "  export TF_VAR_adb_admin_password='${NEW_PASSWORD}'"
  echo ""
  log_warn "このパスワードを安全な場所（OCI Vault / 1Password 等）に保存してください"
}

# ── Stripe Webhook シークレット確認 ──────────────────────────
rotate_stripe_secret() {
  log_step "Stripe Webhook シークレットの更新"

  log_info "Stripe Webhook シークレットは Stripe Dashboard で手動ローテーションが必要です:"
  echo ""
  echo "  1. https://dashboard.stripe.com/webhooks にアクセス"
  echo "  2. 対象の Webhook エンドポイントを選択"
  echo "  3. 「署名シークレットを確認」→「ロールオーバー」"
  echo "  4. 新しいシークレットを取得後、以下を実行:"
  echo ""
  echo "     export TF_VAR_stripe_webhook_secret='whsec_new_secret_here'"
  echo "     cd infra/terraform && terraform apply -target=oci_container_instances_container_instance.api"
  echo ""
  log_warn "ローテーション後、古いシークレットの無効化は Stripe Dashboard で行ってください"
}

# ── メイン ───────────────────────────────────────────────────
echo -e "${BOLD}============================================================${RESET}"
echo -e "${BOLD} Contextual Bookshelf — シークレットローテーション${RESET}"
echo -e "${BOLD}============================================================${RESET}"

case "${TARGET}" in
  adb)    rotate_adb_password ;;
  stripe) rotate_stripe_secret ;;
  all)    rotate_adb_password; rotate_stripe_secret ;;
  *)      log_error "不明なターゲット: ${TARGET}"; exit 1 ;;
esac

log_ok "ローテーション処理完了"
