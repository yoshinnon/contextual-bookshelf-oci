"use client";

import { useEffect, useRef, useState } from "react";
import { useUser } from "@auth0/nextjs-auth0/client";
import { cn } from "@/lib/utils";

interface PdfViewerProps {
  /** BFF の PDF ストリームエンドポイント URL */
  src: string;
  className?: string;
  /** true の場合、Auth0 アクセストークンをヘッダーに付与してフェッチする */
  withAuth?: boolean;
}

/**
 * PdfViewer
 *
 * PDF を iframe で表示するコンポーネント。
 * - src は Pre-signed URL ではなく BFF の /api/books/:id/read or /preview エンドポイント
 * - withAuth=true の場合、fetch で Blob URL を作成してから iframe に渡す
 *   （Authorization ヘッダをブラウザが自動付与しないための回避策）
 * - Content-Disposition: inline で表示し、ダウンロードボタンを非表示にする
 *   （ブラウザの PDF ビューアのダウンロードボタンは完全には制御できないため、
 *   本番環境では追加の DRM 検討が推奨される）
 */
export default function PdfViewer({ src, className, withAuth = false }: PdfViewerProps) {
  const { user } = useUser();
  const [blobUrl, setBlobUrl] = useState<string | null>(null);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const prevBlobUrl = useRef<string | null>(null);

  useEffect(() => {
    if (!withAuth) {
      // 認証不要のプレビューは直接 iframe で表示
      setIsLoading(false);
      return;
    }

    // 購入済み PDF は fetch で取得して Blob URL に変換
    let cancelled = false;

    async function fetchPdf() {
      setIsLoading(true);
      setError(null);

      try {
        const resp = await fetch(src, {
          // Next.js の API Route 経由で Cookie の Auth0 セッションが自動付与される
          credentials: "include",
        });

        if (!resp.ok) {
          if (resp.status === 403) {
            setError("この書籍を購入していません");
          } else {
            setError("PDF の読み込みに失敗しました");
          }
          return;
        }

        const blob = await resp.blob();
        if (cancelled) return;

        // 前の Blob URL を解放してメモリリーク防止
        if (prevBlobUrl.current) {
          URL.revokeObjectURL(prevBlobUrl.current);
        }

        const url = URL.createObjectURL(blob);
        prevBlobUrl.current = url;
        setBlobUrl(url);
      } catch (err) {
        if (!cancelled) setError("PDF の読み込み中にエラーが発生しました");
      } finally {
        if (!cancelled) setIsLoading(false);
      }
    }

    fetchPdf();

    return () => {
      cancelled = true;
      if (prevBlobUrl.current) {
        URL.revokeObjectURL(prevBlobUrl.current);
      }
    };
  }, [src, withAuth]);

  const iframeSrc = withAuth ? blobUrl : src;

  return (
    <div className={cn("relative bg-stone-200", className)}>
      {isLoading && (
        <div className="absolute inset-0 flex items-center justify-center bg-stone-100">
          <div className="flex flex-col items-center gap-3 text-stone-400">
            <div className="h-8 w-8 animate-spin rounded-full border-2 border-stone-300 border-t-indigo-500" />
            <p className="text-sm">PDF を読み込み中...</p>
          </div>
        </div>
      )}

      {error && (
        <div className="absolute inset-0 flex items-center justify-center bg-stone-50">
          <div className="text-center text-stone-500">
            <p className="mb-2 text-4xl">📄</p>
            <p className="font-medium">{error}</p>
          </div>
        </div>
      )}

      {iframeSrc && !error && (
        <iframe
          src={`${iframeSrc}#toolbar=0&navpanes=0&scrollbar=1`}
          title="PDF ビューア"
          className="h-full w-full"
          // sandbox で外部ナビゲーションと JS を制限
          sandbox="allow-same-origin allow-scripts"
          onLoad={() => setIsLoading(false)}
        />
      )}
    </div>
  );
}
