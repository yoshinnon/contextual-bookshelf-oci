#!/usr/bin/env bash
# ============================================================
# init_db.sh — Autonomous DB 23ai スキーマ初期化スクリプト
# ============================================================
# 使用方法:
#   ./scripts/init_db.sh [--reset]
#
# --reset を指定すると既存テーブルをすべて DROP して再作成する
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
RESET_MODE=false

while [[ $# -gt 0 ]]; do
  case $1 in
    --reset) RESET_MODE=true; shift ;;
    --help|-h)
      echo "Usage: $0 [--reset]"
      exit 0 ;;
    *) log_error "不明なオプション: $1"; exit 1 ;;
  esac
done

# ── 必須環境変数チェック ─────────────────────────────────────
: "${TF_VAR_adb_admin_password:?TF_VAR_adb_admin_password を設定してください}"

# ── Terraform output から接続情報を取得 ──────────────────────
log_step "Terraform output から接続情報を取得"
cd "${TERRAFORM_DIR}"

ADB_PRIVATE_EP=$(terraform output -raw adb_private_endpoint 2>/dev/null || echo "")
if [[ -z "${ADB_PRIVATE_EP}" ]]; then
  log_error "adb_private_endpoint が取得できませんでした。terraform apply 済みか確認してください。"
  exit 1
fi

log_ok "ADB エンドポイント: ${ADB_PRIVATE_EP}"

# ── ウォレットのセットアップ ─────────────────────────────────
log_step "ウォレットのセットアップ"
WALLET_DIR="/tmp/cbookshelf-wallet"
mkdir -p "${WALLET_DIR}"

# Terraform state からウォレット（Base64）を取得して展開
terraform show -json | \
  python3 -c "
import json, sys, base64, os
state = json.load(sys.stdin)
resources = state.get('values', {}).get('root_module', {}).get('resources', [])
for r in resources:
  if r.get('type') == 'oci_database_autonomous_database_wallet':
    wallet_b64 = r['values'].get('content', '')
    if wallet_b64:
      import zipfile, io
      wallet_bytes = base64.b64decode(wallet_b64)
      with zipfile.ZipFile(io.BytesIO(wallet_bytes)) as z:
        z.extractall('${WALLET_DIR}')
      print('OK')
      sys.exit(0)
print('NOT_FOUND')
sys.exit(1)
" && log_ok "ウォレット展開完了: ${WALLET_DIR}" || {
  log_warn "ウォレットの自動展開に失敗しました。手動でウォレットを ${WALLET_DIR} に配置してください。"
}

# sqlplus の TNS_ADMIN を設定
export TNS_ADMIN="${WALLET_DIR}"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}:/usr/lib/oracle/21/client64/lib"

# ── sqlplus が利用可能か確認 ─────────────────────────────────
if ! command -v sqlplus &>/dev/null; then
  log_warn "sqlplus が見つかりません。SQL ファイルの内容を表示して終了します。"
  log_warn "手動で Autonomous DB の SQL Worksheet（OCI Console）に貼り付けて実行してください。"
  SQLPLUS_AVAILABLE=false
else
  SQLPLUS_AVAILABLE=true
fi

# ── DDL 生成 ─────────────────────────────────────────────────
log_step "DDL 生成"
DDL_FILE="/tmp/cbookshelf_schema.sql"

cat > "${DDL_FILE}" <<'SQL'
-- ============================================================
-- Contextual Bookshelf — Autonomous DB 23ai Schema
-- ============================================================

-- ── DROP（--reset モード時のみ）──────────────────────────────
-- RESET_PLACEHOLDER

-- ── Extensions（23ai Vector Search）──────────────────────────
-- VECTOR 型は 23ai でネイティブサポートのため追加設定不要

-- ── MoodPresets テーブル ─────────────────────────────────────
CREATE TABLE MoodPresets (
    id          RAW(16)        DEFAULT SYS_GUID() PRIMARY KEY,
    label       VARCHAR2(100)  NOT NULL,
    vector      VECTOR(1024, FLOAT32),
    sort_order  NUMBER         DEFAULT 0 NOT NULL,
    created_at  TIMESTAMP      DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT uq_moodpresets_label UNIQUE (label)
);

-- ── Books テーブル ───────────────────────────────────────────
CREATE TABLE Books (
    id                  RAW(16)         DEFAULT SYS_GUID() PRIMARY KEY,
    title               VARCHAR2(500)   NOT NULL,
    author              VARCHAR2(200)   NOT NULL,
    summary             CLOB,
    price               NUMBER(10,2)    NOT NULL,
    pdf_object_path     VARCHAR2(1000)  NOT NULL,
    preview_object_path VARCHAR2(1000),
    experience_vector   VECTOR(1024, FLOAT32),
    published_at        DATE,
    is_published        NUMBER(1)       DEFAULT 0 NOT NULL,
    language            VARCHAR2(10)    DEFAULT 'ja' NOT NULL,
    file_size_bytes     NUMBER,
    download_count      NUMBER          DEFAULT 0 NOT NULL,
    created_at          TIMESTAMP       DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT chk_books_is_published CHECK (is_published IN (0, 1)),
    CONSTRAINT chk_books_price CHECK (price >= 0)
);

-- ── Users テーブル ───────────────────────────────────────────
-- id は Auth0 の sub クレーム（例: auth0|507f1f77bcf86cd799439011）
CREATE TABLE Users (
    id          VARCHAR2(128)  PRIMARY KEY,
    email       VARCHAR2(255)  NOT NULL,
    role        VARCHAR2(20)   DEFAULT 'USER' NOT NULL,
    created_at  TIMESTAMP      DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT uq_users_email UNIQUE (email),
    CONSTRAINT chk_users_role CHECK (role IN ('ADMIN', 'USER'))
);

-- ── Orders テーブル ──────────────────────────────────────────
CREATE TABLE Orders (
    id                RAW(16)         DEFAULT SYS_GUID() PRIMARY KEY,
    user_id           VARCHAR2(128)   NOT NULL,
    book_id           RAW(16)         NOT NULL,
    stripe_session_id VARCHAR2(200)   NOT NULL,
    amount            NUMBER(10,2)    NOT NULL,
    status            VARCHAR2(20)    DEFAULT 'PENDING' NOT NULL,
    purchased_at      TIMESTAMP,
    expires_at        TIMESTAMP,
    created_at        TIMESTAMP       DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT fk_orders_user FOREIGN KEY (user_id) REFERENCES Users(id),
    CONSTRAINT fk_orders_book FOREIGN KEY (book_id) REFERENCES Books(id),
    CONSTRAINT uq_orders_stripe_session UNIQUE (stripe_session_id),
    CONSTRAINT chk_orders_status CHECK (status IN ('PENDING', 'COMPLETED', 'REFUNDED'))
);

-- ── Favorites テーブル ───────────────────────────────────────
CREATE TABLE Favorites (
    id         RAW(16)       DEFAULT SYS_GUID() PRIMARY KEY,
    user_id    VARCHAR2(128) NOT NULL,
    book_id    RAW(16)       NOT NULL,
    created_at TIMESTAMP     DEFAULT SYSTIMESTAMP NOT NULL,
    CONSTRAINT fk_favorites_user FOREIGN KEY (user_id) REFERENCES Users(id) ON DELETE CASCADE,
    CONSTRAINT fk_favorites_book FOREIGN KEY (book_id) REFERENCES Books(id) ON DELETE CASCADE,
    CONSTRAINT uq_favorites UNIQUE (user_id, book_id)
);

-- ── Vector Index（HNSW — 近似最近傍検索の高速化）────────────
-- VECTOR_DISTANCE の ORDER BY を高速化するためのインデックス
CREATE VECTOR INDEX idx_books_vector
    ON Books(experience_vector)
    ORGANIZATION NEIGHBOR PARTITIONS
    WITH TARGET ACCURACY 95
    DISTANCE COSINE;

-- ── 通常インデックス ─────────────────────────────────────────
CREATE INDEX idx_books_published ON Books(is_published, published_at DESC);
CREATE INDEX idx_orders_user     ON Orders(user_id, status);
CREATE INDEX idx_orders_book     ON Orders(book_id);
CREATE INDEX idx_favorites_user  ON Favorites(user_id);

-- ── MoodPresets 初期データ ───────────────────────────────────
-- ベクトルは Embedding バッチで後から UPDATE する
INSERT INTO MoodPresets (label, sort_order) VALUES ('泣ける', 1);
INSERT INTO MoodPresets (label, sort_order) VALUES ('知性が磨かれる', 2);
INSERT INTO MoodPresets (label, sort_order) VALUES ('高揚感・興奮', 3);
INSERT INTO MoodPresets (label, sort_order) VALUES ('深い洞察', 4);
INSERT INTO MoodPresets (label, sort_order) VALUES ('切ない・余韻', 5);
INSERT INTO MoodPresets (label, sort_order) VALUES ('笑える', 6);
INSERT INTO MoodPresets (label, sort_order) VALUES ('勇気が出る', 7);
INSERT INTO MoodPresets (label, sort_order) VALUES ('世界観に没入できる', 8);

COMMIT;

-- ── 確認クエリ ───────────────────────────────────────────────
SELECT table_name, num_rows
FROM user_tables
ORDER BY table_name;
SQL

# --reset フラグ時に DROP 文を注入
if [[ "${RESET_MODE}" == "true" ]]; then
  log_warn "--reset モード: 既存テーブルを DROP します"
  RESET_SQL=$(cat <<'DROPSQL'
BEGIN
  FOR t IN (SELECT table_name FROM user_tables
            WHERE table_name IN ('FAVORITES','ORDERS','BOOKS','USERS','MOODPRESETS'))
  LOOP
    EXECUTE IMMEDIATE 'DROP TABLE ' || t.table_name || ' CASCADE CONSTRAINTS';
  END LOOP;
  FOR i IN (SELECT index_name FROM user_indexes
            WHERE index_name IN ('IDX_BOOKS_VECTOR','IDX_BOOKS_PUBLISHED','IDX_ORDERS_USER','IDX_ORDERS_BOOK','IDX_FAVORITES_USER'))
  LOOP
    BEGIN
      EXECUTE IMMEDIATE 'DROP INDEX ' || i.index_name;
    EXCEPTION WHEN OTHERS THEN NULL;
    END;
  END LOOP;
END;
/
DROPSQL
)
  # プレースホルダーを置換
  sed -i "s|-- RESET_PLACEHOLDER|${RESET_SQL}|" "${DDL_FILE}"
else
  sed -i "s|-- RESET_PLACEHOLDER||" "${DDL_FILE}"
fi

# ── SQL 実行 ─────────────────────────────────────────────────
if [[ "${SQLPLUS_AVAILABLE}" == "true" ]]; then
  log_step "DDL をデータベースに適用"
  sqlplus -s "ADMIN/${TF_VAR_adb_admin_password}@cbookshelf_high" <<SQLEOF
    @${DDL_FILE}
    EXIT;
SQLEOF
  log_ok "スキーマ適用完了"
else
  log_step "DDL ファイルの内容（OCI Console の SQL Worksheet に貼り付けて実行）"
  echo "---"
  cat "${DDL_FILE}"
  echo "---"
  log_warn "DDL ファイルは ${DDL_FILE} に保存されています"
fi
