#!/usr/bin/env bash
# ============================================================
# deploy.sh — Contextual Bookshelf 本番デプロイスクリプト
# ============================================================
# 使用方法:
#   ./scripts/deploy.sh [--service bff|api|worker|all] [--tag <image-tag>]
#
# 依存コマンド: oci, docker, terraform
# ============================================================
set -euo pipefail

# ── カラー出力 ───────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; BOLD='\033[1m'; RESET='\033[0m'

log_info()  { echo -e "${BLUE}[INFO]${RESET}  $*"; }
log_ok()    { echo -e "${GREEN}[OK]${RESET}    $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
log_error() { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
log_step()  { echo -e "\n${BOLD}▶ $*${RESET}"; }

# ── デフォルト設定 ───────────────────────────────────────────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
TERRAFORM_DIR="${ROOT_DIR}/infra/terraform"

SERVICE="all"
IMAGE_TAG="$(git -C "${ROOT_DIR}" rev-parse --short HEAD 2>/dev/null || echo 'latest')"
DRY_RUN=false

# ── 引数パース ───────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case $1 in
    --service) SERVICE="$2"; shift 2 ;;
    --tag)     IMAGE_TAG="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --help|-h)
      echo "Usage: $0 [--service bff|api|worker|all] [--tag <tag>] [--dry-run]"
      exit 0 ;;
    *) log_error "不明なオプション: $1"; exit 1 ;;
  esac
done

# ── 必須環境変数チェック ─────────────────────────────────────
REQUIRED_VARS=(
  OCI_REGION
  OCI_TENANCY_NAMESPACE
  OCI_COMPARTMENT_OCID
  TF_VAR_adb_admin_password
  TF_VAR_stripe_webhook_secret
)

log_step "環境変数チェック"
for var in "${REQUIRED_VARS[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    log_error "環境変数 ${var} が設定されていません"
    exit 1
  fi
done
log_ok "必須環境変数 OK"

# ── 設定値 ───────────────────────────────────────────────────
REGION="${OCI_REGION:-ap-tokyo-1}"
NAMESPACE="${OCI_TENANCY_NAMESPACE}"
REGISTRY="${REGION}.ocir.io"
REPO_BASE="${REGISTRY}/${NAMESPACE}/cbookshelf"

declare -A SERVICE_MAP=(
  [bff]="${REPO_BASE}/bff"
  [api]="${REPO_BASE}/api"
  [worker]="${REPO_BASE}/worker"
)

declare -A DOCKERFILE_MAP=(
  [bff]="${ROOT_DIR}/apps/bff/Dockerfile"
  [api]="${ROOT_DIR}/apps/api/Dockerfile"
  [worker]="${ROOT_DIR}/apps/worker/Dockerfile"
)

# ── 関数定義 ─────────────────────────────────────────────────
check_command() {
  if ! command -v "$1" &>/dev/null; then
    log_error "コマンド '$1' が見つかりません。インストールしてください。"
    exit 1
  fi
}

docker_login_ocir() {
  log_step "OCIR ログイン"
  local token
  token=$(oci iam user generate-auth-token \
    --description "deploy-$(date +%Y%m%d%H%M%S)" \
    --user-id "$(oci iam user list --query "data[0].id" --raw-output 2>/dev/null || echo '')" \
    --query "data.token" --raw-output 2>/dev/null || true)

  # Auth Token が取得できない場合は既存の認証情報を使用
  if [[ -z "${token}" ]]; then
    log_warn "Auth Token の自動取得をスキップ。docker login の認証情報を使用します。"
  else
    echo "${token}" | docker login "${REGISTRY}" \
      --username "${NAMESPACE}/$(oci iam user list --query 'data[0].name' --raw-output)" \
      --password-stdin
    log_ok "OCIR ログイン完了"
  fi
}

build_and_push() {
  local svc="$1"
  local image_uri="${SERVICE_MAP[$svc]}:${IMAGE_TAG}"
  local dockerfile="${DOCKERFILE_MAP[$svc]}"
  local context_dir
  context_dir="$(dirname "${dockerfile}")"

  log_step "${svc} ビルド → ${image_uri}"

  if [[ ! -f "${dockerfile}" ]]; then
    log_error "Dockerfile が見つかりません: ${dockerfile}"
    exit 1
  fi

  if [[ "${DRY_RUN}" == "true" ]]; then
    log_warn "[DRY-RUN] docker build -t ${image_uri} ${context_dir}"
    log_warn "[DRY-RUN] docker push ${image_uri}"
    return
  fi

  docker build \
    --platform linux/amd64 \
    --build-arg BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --build-arg GIT_SHA="${IMAGE_TAG}" \
    -t "${image_uri}" \
    -f "${dockerfile}" \
    "${context_dir}"

  log_ok "${svc} ビルド完了"

  docker push "${image_uri}"
  log_ok "${svc} プッシュ完了: ${image_uri}"

  # latest タグも更新
  docker tag "${image_uri}" "${SERVICE_MAP[$svc]}:latest"
  docker push "${SERVICE_MAP[$svc]}:latest"
}

update_terraform_vars() {
  log_step "Terraform 変数ファイルのイメージタグ更新"

  local tfvars="${TERRAFORM_DIR}/terraform.tfvars"
  if [[ ! -f "${tfvars}" ]]; then
    log_error "${tfvars} が見つかりません"
    exit 1
  fi

  for svc in bff api worker; do
    local key="${svc}_image"
    local value="${SERVICE_MAP[$svc]}:${IMAGE_TAG}"
    # sed でイメージタグを更新
    sed -i.bak "s|^${key}.*|${key} = \"${value}\"|" "${tfvars}"
    log_ok "${key} = ${value}"
  done

  rm -f "${tfvars}.bak"
}

terraform_apply() {
  log_step "Terraform apply"

  cd "${TERRAFORM_DIR}"

  if [[ "${DRY_RUN}" == "true" ]]; then
    log_warn "[DRY-RUN] terraform plan"
    terraform plan
    return
  fi

  terraform plan -out=tfplan
  terraform apply tfplan
  rm -f tfplan

  log_ok "Terraform apply 完了"
}

health_check() {
  local endpoint
  endpoint=$(cd "${TERRAFORM_DIR}" && terraform output -raw api_gateway_hostname 2>/dev/null || echo "")

  if [[ -z "${endpoint}" ]]; then
    log_warn "API Gateway エンドポイントが取得できませんでした。ヘルスチェックをスキップします。"
    return
  fi

  log_step "ヘルスチェック: https://${endpoint}/api/health"

  local max_retry=12
  local interval=10

  for i in $(seq 1 "${max_retry}"); do
    local http_status
    http_status=$(curl -s -o /dev/null -w "%{http_code}" \
      --max-time 10 "https://${endpoint}/api/health" || echo "000")

    if [[ "${http_status}" == "200" ]]; then
      log_ok "ヘルスチェック成功 (HTTP ${http_status})"
      return
    fi

    log_warn "試行 ${i}/${max_retry}: HTTP ${http_status} — ${interval}秒後に再試行..."
    sleep "${interval}"
  done

  log_error "ヘルスチェックがタイムアウトしました"
  exit 1
}

# ── メイン処理 ───────────────────────────────────────────────
echo -e "${BOLD}============================================================${RESET}"
echo -e "${BOLD} Contextual Bookshelf — デプロイ開始${RESET}"
echo -e " サービス  : ${SERVICE}"
echo -e " イメージタグ: ${IMAGE_TAG}"
echo -e " リージョン : ${REGION}"
echo -e " DRY-RUN  : ${DRY_RUN}"
echo -e "${BOLD}============================================================${RESET}"

# 依存コマンドチェック
for cmd in oci docker terraform git curl; do
  check_command "${cmd}"
done

# OCIR ログイン
docker_login_ocir

# ビルド & プッシュ
if [[ "${SERVICE}" == "all" ]]; then
  for svc in bff api worker; do
    build_and_push "${svc}"
  done
else
  if [[ -z "${SERVICE_MAP[$SERVICE]:-}" ]]; then
    log_error "不明なサービス: ${SERVICE}。bff / api / worker / all を指定してください。"
    exit 1
  fi
  build_and_push "${SERVICE}"
fi

# Terraform 変数更新 → apply
update_terraform_vars
terraform_apply

# ヘルスチェック
health_check

echo -e "\n${GREEN}${BOLD}✓ デプロイ完了${RESET}"
