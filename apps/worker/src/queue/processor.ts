import oracledb from "oracledb";
import { extractPreview } from "../pdf/extractor";
import { generateEmbedding, float32ArrayToOracleVectorLiteral } from "../embedding/generator";
import { uploadToObjectStorage, downloadFromObjectStorage } from "./objectstorage";
import { logger } from "../index";

const POLL_INTERVAL_MS = parseInt(process.env.POLL_INTERVAL_MS ?? "5000", 10);
const WORKER_CONCURRENCY = parseInt(process.env.WORKER_CONCURRENCY ?? "4", 10);

interface PendingBook {
  id: string;
  title: string;
  summary: string;
  pdfObjectPath: string;
}

/**
 * startQueue
 * DB をポーリングして未処理の書籍（preview_object_path が NULL）を取得し、
 * PDF 先頭10ページ抽出 → Object Storage 保存 → Embedding 生成 → DB 更新 を実行する。
 *
 * OCI Functions（Embeddingバッチ）とは異なり、
 * Container Instances 内の常駐プロセスとして動作する。
 */
export async function startQueue(pool: oracledb.Pool): Promise<void> {
  logger.info("Worker キュー開始", {
    pollIntervalMs: POLL_INTERVAL_MS,
    concurrency: WORKER_CONCURRENCY,
  });

  // ポーリングループ
  while (true) {
    try {
      const pending = await fetchPendingBooks(pool, WORKER_CONCURRENCY);

      if (pending.length === 0) {
        await sleep(POLL_INTERVAL_MS);
        continue;
      }

      logger.info(`${pending.length} 件の未処理書籍を処理開始`);

      // 並列処理（WORKER_CONCURRENCY 件まで同時実行）
      await Promise.allSettled(
        pending.map((book) => processBook(pool, book))
      );
    } catch (err) {
      logger.error("キューポーリングエラー", { err });
      await sleep(POLL_INTERVAL_MS * 2); // エラー時は少し長めに待つ
    }
  }
}

/**
 * fetchPendingBooks
 * preview_object_path が NULL の書籍を取得し、
 * 処理中フラグとして preview_object_path を 'PROCESSING' に更新する（楽観ロック）
 */
async function fetchPendingBooks(
  pool: oracledb.Pool,
  limit: number
): Promise<PendingBook[]> {
  const conn = await pool.getConnection();
  try {
    // FOR UPDATE SKIP LOCKED で他の Worker と競合しない
    const result = await conn.execute<[string, string, string, string]>(
      `SELECT LOWER(RAWTOHEX(id)), title, summary, pdf_object_path
       FROM Books
       WHERE preview_object_path IS NULL
         AND is_published = 0
       FETCH FIRST :1 ROWS ONLY
       FOR UPDATE SKIP LOCKED`,
      [limit],
      { outFormat: oracledb.OUT_FORMAT_ARRAY }
    );

    if (!result.rows || result.rows.length === 0) {
      await conn.rollback();
      return [];
    }

    const books: PendingBook[] = result.rows.map(([id, title, summary, pdfPath]) => ({
      id,
      title,
      summary,
      pdfObjectPath: pdfPath,
    }));

    // 処理中マーク（他の Worker がスキップできるように）
    const ids = books.map((b) => b.id);
    await conn.execute(
      `UPDATE Books SET preview_object_path = 'PROCESSING'
       WHERE id IN (${ids.map((_, i) => `HEXTORAW(:${i + 1})`).join(",")})`,
      ids.map((id) => id.replace(/-/g, ""))
    );

    await conn.commit();
    return books;
  } finally {
    await conn.close();
  }
}

/**
 * processBook
 * 1冊分の処理:
 *   1. Object Storage から PDF をダウンロード
 *   2. pdf-lib で先頭10ページを抽出
 *   3. プレビュー PDF を Object Storage にアップロード
 *   4. あらすじを OCI GenAI で Embedding 化
 *   5. DB に preview_object_path と experience_vector を更新
 */
async function processBook(pool: oracledb.Pool, book: PendingBook): Promise<void> {
  logger.info("書籍処理開始", { bookId: book.id, title: book.title });
  const startTime = Date.now();

  try {
    // Step 1: PDF ダウンロード
    logger.info("PDF ダウンロード中", { path: book.pdfObjectPath });
    const pdfBytes = await downloadFromObjectStorage(
      process.env.BUCKET_PDF ?? "cbookshelf-pdf",
      book.pdfObjectPath
    );

    // Step 2: プレビュー抽出（pdf-lib）
    const { previewBytes, totalPages, previewPages } = await extractPreview(
      new Uint8Array(pdfBytes)
    );
    logger.info("プレビュー抽出完了", { totalPages, previewPages });

    // Step 3: プレビュー PDF をアップロード
    const previewPath = `previews/${book.id}_preview.pdf`;
    await uploadToObjectStorage(
      process.env.BUCKET_PREVIEW ?? "cbookshelf-preview",
      previewPath,
      Buffer.from(previewBytes),
      "application/pdf"
    );
    logger.info("プレビューアップロード完了", { path: previewPath });

    // Step 4: Embedding 生成（あらすじが空の場合はタイトルをフォールバック）
    const embeddingInput = book.summary?.trim() || book.title;
    const vector = await generateEmbedding(embeddingInput);
    const vectorLiteral = float32ArrayToOracleVectorLiteral(vector);

    // Step 5: DB 更新
    await updateBookRecord(pool, book.id, previewPath, vectorLiteral, totalPages);

    const elapsed = Date.now() - startTime;
    logger.info("書籍処理完了", { bookId: book.id, elapsedMs: elapsed });
  } catch (err) {
    logger.error("書籍処理失敗", { bookId: book.id, err });
    // 処理失敗時は preview_object_path を NULL に戻して再試行可能にする
    await resetBookProcessingState(pool, book.id);
  }
}

async function updateBookRecord(
  pool: oracledb.Pool,
  bookId: string,
  previewPath: string,
  vectorLiteral: string,
  totalPages: number
): Promise<void> {
  const conn = await pool.getConnection();
  try {
    await conn.execute(
      `UPDATE Books
       SET preview_object_path = :1,
           experience_vector   = TO_VECTOR(:2),
           file_size_bytes     = NVL(file_size_bytes, :3)
       WHERE id = HEXTORAW(:4)`,
      [previewPath, vectorLiteral, totalPages, bookId.replace(/-/g, "")]
    );
    await conn.commit();
  } finally {
    await conn.close();
  }
}

async function resetBookProcessingState(
  pool: oracledb.Pool,
  bookId: string
): Promise<void> {
  const conn = await pool.getConnection();
  try {
    await conn.execute(
      `UPDATE Books SET preview_object_path = NULL WHERE id = HEXTORAW(:1)`,
      [bookId.replace(/-/g, "")]
    );
    await conn.commit();
  } catch (err) {
    logger.error("リセット失敗", { bookId, err });
  } finally {
    await conn.close();
  }
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}
