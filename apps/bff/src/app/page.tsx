import { Suspense } from "react";
import { fetchMoodPresets, fetchRecommendations, fetchBooks } from "@/lib/api";
import BookGrid from "@/components/BookGrid";
import MoodSelector from "@/components/MoodSelector";
import Header from "@/components/Header";
import type { MoodPreset, Book } from "@/types";

interface HomeProps {
  searchParams: { mood_id?: string };
}

export const revalidate = 60; // ISR: 60秒ごとに再検証

export default async function HomePage({ searchParams }: HomeProps) {
  const [presets, initialBooks] = await Promise.all([
    fetchMoodPresets(),
    fetchBooks(1, 20),
  ]);

  // mood_id が指定されていれば類似書籍を取得
  const activeMoodId = searchParams.mood_id ?? presets[0]?.id ?? null;
  let featuredBooks: Book[] = initialBooks.data;

  if (activeMoodId) {
    try {
      featuredBooks = await fetchRecommendations(activeMoodId);
    } catch {
      // フォールバック: 通常一覧を表示
    }
  }

  const activeMood = presets.find((p) => p.id === activeMoodId);

  return (
    <div className="min-h-screen">
      <Header />

      <main className="mx-auto max-w-6xl px-4 py-10">
        {/* ── ヒーローセクション ─────────────────────────── */}
        <section className="mb-12 text-center">
          <h1 className="mb-3 text-4xl font-bold tracking-tight text-stone-900">
            読後感で選ぶ、電子書籍
          </h1>
          <p className="text-lg text-stone-500">
            「泣きたい」「深く考えたい」今の気分にぴったりの一冊を見つけよう
          </p>
        </section>

        {/* ── ムードセレクター ──────────────────────────── */}
        <section className="mb-10">
          <h2 className="mb-4 text-sm font-semibold uppercase tracking-widest text-stone-400">
            今の気分は？
          </h2>
          <Suspense fallback={<MoodSelectorSkeleton />}>
            <MoodSelector presets={presets} activeMoodId={activeMoodId} />
          </Suspense>
        </section>

        {/* ── 書籍グリッド ──────────────────────────────── */}
        <section>
          {activeMood && (
            <h2 className="mb-6 text-xl font-semibold text-stone-800">
              「{activeMood.label}」におすすめの本
            </h2>
          )}
          <Suspense fallback={<BookGridSkeleton />}>
            <BookGrid books={featuredBooks} />
          </Suspense>
        </section>
      </main>
    </div>
  );
}

function MoodSelectorSkeleton() {
  return (
    <div className="flex flex-wrap gap-2">
      {Array.from({ length: 8 }).map((_, i) => (
        <div key={i} className="h-9 w-24 animate-pulse rounded-full bg-stone-200" />
      ))}
    </div>
  );
}

function BookGridSkeleton() {
  return (
    <div className="grid grid-cols-2 gap-4 sm:grid-cols-3 lg:grid-cols-4">
      {Array.from({ length: 8 }).map((_, i) => (
        <div key={i} className="card h-64 animate-pulse bg-stone-100" />
      ))}
    </div>
  );
}
