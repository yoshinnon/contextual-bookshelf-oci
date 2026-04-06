import axios from "axios";
import type { ApiResponse, Book, MoodPreset, PaginatedResponse } from "@/types";

// BFF 内部から Go API を呼び出す axios インスタンス
const api = axios.create({
  baseURL: process.env.API_BASE_URL ?? "http://localhost:8080",
  timeout: 30_000,
  headers: { "Content-Type": "application/json" },
});

// ── Books ─────────────────────────────────────────────────────
export async function fetchBooks(
  page = 1,
  pageSize = 20
): Promise<PaginatedResponse<Book>> {
  const { data } = await api.get<PaginatedResponse<Book>>("/api/books", {
    params: { page, page_size: pageSize },
  });
  return data;
}

export async function fetchBook(id: string): Promise<Book | null> {
  try {
    const { data } = await api.get<ApiResponse<Book>>(`/api/books/${id}`);
    return data.data ?? null;
  } catch {
    return null;
  }
}

export async function fetchRecommendations(
  moodId: string
): Promise<Book[]> {
  const { data } = await api.get<ApiResponse<Book[]>>(
    "/api/books/recommend",
    { params: { mood_id: moodId } }
  );
  return data.data ?? [];
}

// ── MoodPresets ───────────────────────────────────────────────
export async function fetchMoodPresets(): Promise<MoodPreset[]> {
  const { data } = await api.get<ApiResponse<MoodPreset[]>>("/api/moods");
  return data.data ?? [];
}

// ── Checkout ─────────────────────────────────────────────────
export async function createCheckout(
  bookId: string,
  accessToken: string,
  successUrl: string,
  cancelUrl: string
): Promise<string> {
  const { data } = await api.post<ApiResponse<{ checkout_url: string }>>(
    "/api/checkout",
    { book_id: bookId, success_url: successUrl, cancel_url: cancelUrl },
    { headers: { Authorization: `Bearer ${accessToken}` } }
  );
  if (!data.data?.checkout_url) throw new Error("checkout_url が取得できませんでした");
  return data.data.checkout_url;
}
