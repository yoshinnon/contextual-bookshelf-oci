// ── Book ─────────────────────────────────────────────────────
export interface Book {
  id: string;
  title: string;
  author: string;
  summary?: string;
  price: number;
  language: string;
  file_size_bytes?: number;
  download_count: number;
  is_published: 0 | 1;
  published_at?: string;
  created_at: string;
}

// ── MoodPreset ───────────────────────────────────────────────
export interface MoodPreset {
  id: string;
  label: string;
  sort_order: number;
  created_at: string;
}

// ── Order ────────────────────────────────────────────────────
export interface Order {
  id: string;
  user_id: string;
  book_id: string;
  stripe_session_id: string;
  amount: number;
  status: "PENDING" | "COMPLETED" | "REFUNDED";
  purchased_at?: string;
  expires_at?: string;
  created_at: string;
}

// ── API Response ─────────────────────────────────────────────
export interface ApiResponse<T = unknown> {
  data?: T;
  error?: string;
  message?: string;
}

export interface PaginatedResponse<T = unknown> {
  data: T[];
  total: number;
  page: number;
  page_size: number;
  total_pages: number;
}

// ── User（Auth0 セッション拡張）──────────────────────────────
export interface AppUser {
  sub: string;
  email: string;
  role: "ADMIN" | "USER";
  name?: string;
  picture?: string;
}
