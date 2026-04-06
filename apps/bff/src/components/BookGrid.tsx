import Link from "next/link";
import { formatPrice } from "@/lib/utils";
import type { Book } from "@/types";

interface BookGridProps {
  books: Book[];
}

export default function BookGrid({ books }: BookGridProps) {
  if (books.length === 0) {
    return (
      <div className="py-16 text-center text-stone-400">
        <p className="text-lg">この気分にぴったりの本が見つかりませんでした</p>
        <p className="mt-2 text-sm">別の気分を選んでみてください</p>
      </div>
    );
  }

  return (
    <div className="grid grid-cols-2 gap-4 sm:grid-cols-3 lg:grid-cols-4">
      {books.map((book) => (
        <BookCard key={book.id} book={book} />
      ))}
    </div>
  );
}

function BookCard({ book }: { book: Book }) {
  return (
    <Link
      href={`/books/${book.id}`}
      className="card group flex flex-col overflow-hidden transition-shadow hover:shadow-md"
    >
      {/* 書影プレースホルダー（書影 URL が設定されたら img に差し替え） */}
      <div className="flex h-40 items-center justify-center bg-gradient-to-br from-indigo-50 to-stone-100">
        <span className="text-4xl">📖</span>
      </div>

      <div className="flex flex-1 flex-col p-4">
        <h3 className="mb-1 line-clamp-2 text-sm font-semibold leading-snug text-stone-800 group-hover:text-indigo-700">
          {book.title}
        </h3>
        <p className="mb-3 text-xs text-stone-400 line-clamp-1">{book.author}</p>
        <div className="mt-auto flex items-center justify-between">
          <span className="text-sm font-bold text-stone-900">
            {formatPrice(book.price)}
          </span>
          <span className="rounded-full bg-indigo-50 px-2 py-0.5 text-xs text-indigo-600">
            {book.language === "ja" ? "日本語" : book.language}
          </span>
        </div>
      </div>
    </Link>
  );
}
