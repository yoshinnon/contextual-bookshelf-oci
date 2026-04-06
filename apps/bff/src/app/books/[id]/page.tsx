import { notFound } from "next/navigation";
import { getSession } from "@auth0/nextjs-auth0";
import { fetchBook } from "@/lib/api";
import { formatPrice, formatFileSize, formatDate } from "@/lib/utils";
import PdfViewer from "@/components/PdfViewer";
import PurchaseButton from "@/components/PurchaseButton";
import Header from "@/components/Header";

interface BookPageProps {
  params: { id: string };
}

export default async function BookPage({ params }: BookPageProps) {
  const [book, session] = await Promise.all([
    fetchBook(params.id),
    getSession(),
  ]);

  if (!book) notFound();

  const isLoggedIn = !!session?.user;
  // アクセストークンは Server Component 内で取得
  const accessToken = session?.accessToken as string | undefined;

  return (
    <div className="min-h-screen">
      <Header />

      <main className="mx-auto max-w-5xl px-4 py-10">
        <div className="grid gap-10 lg:grid-cols-[1fr_360px]">

          {/* ── 書籍情報 ─────────────────────────────────── */}
          <div>
            <h1 className="mb-2 text-3xl font-bold leading-tight text-stone-900">
              {book.title}
            </h1>
            <p className="mb-6 text-lg text-stone-500">{book.author}</p>

            {book.summary && (
              <div className="mb-8 rounded-xl bg-stone-100 p-5 text-stone-700 leading-relaxed">
                {book.summary}
              </div>
            )}

            <dl className="mb-8 grid grid-cols-2 gap-3 text-sm">
              <div>
                <dt className="text-stone-400">言語</dt>
                <dd className="font-medium">{book.language === "ja" ? "日本語" : book.language}</dd>
              </div>
              <div>
                <dt className="text-stone-400">ファイルサイズ</dt>
                <dd className="font-medium">{formatFileSize(book.file_size_bytes)}</dd>
              </div>
              <div>
                <dt className="text-stone-400">発売日</dt>
                <dd className="font-medium">{formatDate(book.published_at)}</dd>
              </div>
              <div>
                <dt className="text-stone-400">ダウンロード数</dt>
                <dd className="font-medium">{book.download_count.toLocaleString()}</dd>
              </div>
            </dl>

            {/* ── プレビュー PDF ────────────────────────── */}
            <div className="mb-2 flex items-center justify-between">
              <h2 className="text-sm font-semibold text-stone-500 uppercase tracking-wider">
                試し読み（先頭10ページ）
              </h2>
            </div>
            {/* PdfViewer は BFF ストリームエンドポイント経由で表示 */}
            <PdfViewer
              src={`/api/books/${book.id}/preview`}
              className="mb-8 h-[520px] w-full overflow-hidden rounded-xl border border-stone-200"
            />
          </div>

          {/* ── 購入パネル ──────────────────────────────── */}
          <aside className="lg:sticky lg:top-8 self-start">
            <div className="card p-6">
              <p className="mb-1 text-sm text-stone-400">価格</p>
              <p className="mb-6 text-4xl font-bold text-stone-900">
                {formatPrice(book.price)}
              </p>

              <PurchaseButton
                book={book}
                isLoggedIn={isLoggedIn}
                accessToken={accessToken}
              />

              <p className="mt-4 text-xs text-stone-400 text-center">
                購入後は無期限でダウンロード可能
              </p>

              <hr className="my-5 border-stone-100" />

              <ul className="space-y-2 text-sm text-stone-500">
                <li className="flex items-center gap-2">
                  <span className="text-green-500">✓</span> PDF 形式
                </li>
                <li className="flex items-center gap-2">
                  <span className="text-green-500">✓</span> ブラウザで即読み可能
                </li>
                <li className="flex items-center gap-2">
                  <span className="text-green-500">✓</span> クレジットカード決済
                </li>
              </ul>
            </div>
          </aside>
        </div>
      </main>
    </div>
  );
}
