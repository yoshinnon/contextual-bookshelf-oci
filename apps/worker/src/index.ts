import "dotenv/config";
import oracledb from "oracledb";
import winston from "winston";
import { startQueue } from "./queue/processor";

// ── ロガー ───────────────────────────────────────────────────
export const logger = winston.createLogger({
  level: process.env.LOG_LEVEL ?? "info",
  format: winston.format.combine(
    winston.format.timestamp(),
    winston.format.json()
  ),
  transports: [new winston.transports.Console()],
});

// ── メイン ───────────────────────────────────────────────────
async function main(): Promise<void> {
  logger.info("Worker 起動");

  // Oracle DB 接続プールの初期化
  // oracledb は Thick Mode を使用（Autonomous DB の mTLS ウォレット対応）
  oracledb.initOracleClient({ libDir: process.env.ORACLE_CLIENT_LIB });

  const pool = await oracledb.createPool({
    user:          process.env.ADB_USERNAME ?? "ADMIN",
    password:      process.env.ADB_PASSWORD,
    connectString: process.env.ADB_CONNECTION_STRING ?? "cbookshelf_high",
    poolMin:       2,
    poolMax:       10,
    poolIncrement: 2,
    poolTimeout:   60,
    // mTLS ウォレット設定
    walletLocation: process.env.TNS_ADMIN,
    walletPassword: process.env.ADB_WALLET_PASSWORD,
  });

  logger.info("Oracle DB 接続プール初期化完了");

  // Graceful Shutdown
  const shutdown = async (signal: string) => {
    logger.info(`${signal} 受信 — シャットダウン開始`);
    await pool.close(10);
    logger.info("Worker 停止完了");
    process.exit(0);
  };

  process.on("SIGINT",  () => shutdown("SIGINT"));
  process.on("SIGTERM", () => shutdown("SIGTERM"));

  // ヘルスチェック用 HTTP エンドポイント（Container Instances の TCP ヘルスチェック用）
  const http = await import("http");
  const healthServer = http.createServer((req, res) => {
    if (req.url === "/health") {
      res.writeHead(200);
      res.end(JSON.stringify({ status: "ok" }));
    } else {
      res.writeHead(404);
      res.end();
    }
  });
  healthServer.listen(9090, () => {
    logger.info("ヘルスチェックサーバー起動 :9090");
  });

  // キュー処理開始（無限ループ）
  await startQueue(pool);
}

main().catch((err) => {
  logger.error("Worker 起動失敗", { err });
  process.exit(1);
});
