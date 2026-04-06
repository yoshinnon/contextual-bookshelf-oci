import { PDFDocument } from "pdf-lib";
import { logger } from "../index";

export interface PreviewResult {
  previewBytes: Uint8Array;
  totalPages: number;
  previewPages: number;
}

const PREVIEW_PAGE_COUNT = parseInt(
  process.env.PREVIEW_PAGE_COUNT ?? "10",
  10
);

/**
 * extractPreview
 * PDF のバイナリから先頭 N ページを抽出して新しい PDF バイナリを返す。
 * pdf-lib はサーバーサイド Node.js で動作する（PDF.js はブラウザ向けのため不使用）。
 */
export async function extractPreview(
  pdfBytes: Uint8Array
): Promise<PreviewResult> {
  // 元 PDF をロード
  const srcDoc = await PDFDocument.load(pdfBytes, {
    // パスワード付き PDF はエラーを返す
    ignoreEncryption: false,
  });

  const totalPages = srcDoc.getPageCount();
  const previewPages = Math.min(PREVIEW_PAGE_COUNT, totalPages);

  logger.info(`PDF ページ数: ${totalPages}, プレビュー: ${previewPages} ページ`);

  // 新しい PDF ドキュメントを作成してページをコピー
  const previewDoc = await PDFDocument.create();

  // copyPages は一括コピーが効率的
  const pageIndices = Array.from({ length: previewPages }, (_, i) => i);
  const copiedPages = await previewDoc.copyPages(srcDoc, pageIndices);

  for (const page of copiedPages) {
    previewDoc.addPage(page);
  }

  // ウォーターマークテキストを各ページに追加
  await addWatermark(previewDoc, `プレビュー版 (全${totalPages}ページ中 先頭${previewPages}ページ)`);

  const previewBytes = await previewDoc.save({
    // 圧縮を有効化してサイズ削減
    useObjectStreams: true,
  });

  return {
    previewBytes,
    totalPages,
    previewPages,
  };
}

/**
 * addWatermark
 * プレビュー PDF の各ページ下部にウォーターマークテキストを追加する
 */
async function addWatermark(doc: PDFDocument, text: string): Promise<void> {
  const { rgb } = await import("pdf-lib");
  const pages = doc.getPages();

  for (const page of pages) {
    const { width } = page.getSize();
    page.drawText(text, {
      x: 20,
      y: 10,
      size: 8,
      color: rgb(0.6, 0.6, 0.6),
      maxWidth: width - 40,
    });
  }
}

/**
 * getFileSizeBytes
 * PDF バイナリのサイズを返す（DB の file_size_bytes カラム用）
 */
export function getFileSizeBytes(pdfBytes: Uint8Array): number {
  return pdfBytes.byteLength;
}
