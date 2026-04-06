import { getSession } from "@auth0/nextjs-auth0";
import { redirect } from "next/navigation";
import { fetchBook } from "@/lib/api";
import PdfViewer from "@/components/PdfViewer";

interface ReadPageProps {
  params: { id: string };
}

/**
 * /books/[id]/read — 購入済みフル PDF 閲覧ページ
 * 未ログインの場合はログインページへリダイレクト。
 * 購入チェックはバックエンド（StreamFullPDF）が行う。
 */
export default async function ReadPage({ params }: ReadPageProps) {
  const session = await getSession();

  if (!session?.user) {
    redirect(`/api/auth/login?returnTo=/books/${params.id}/read`);
  }

  const book = await fetchBook(params.id);
  if (!book) redirect("/");

  return (
    <div className="flex h-screen flex-col bg-stone-900">
      {/* ── ヘッダーバー ─────────────────────────────────── */}
      <div className="flex items-center justify-between bg-stone-800 px-4 py-2">
        <a
          href={`/books/${params.id}`}
          className="flex items-center gap-2 text-sm text-stone-300 hover:text-white"
        >
          ← {book.title}
        </a>
        <span className="text-xs text-stone-500">
          ※ このPDFはブラウザ内でのみ閲覧可能です
        </span>
      </div>

      {/* ── PDF ビューア（全画面）──────────────────────── */}
      {/*
        src は BFF の /api/books/:id/read エンドポイント。
        このエンドポイントは:
          1. Auth0 JWT 検証
          2. Orders テーブルで購入済み確認
          3. Object Storage からストリーム配信
        を行い、Pre-signed URL はフロントに一切露出しない。
      */}
      <PdfViewer
        src={`/api/books/${params.id}/read`}
        className="flex-1"
        withAuth
      />
    </div>
  );
}
