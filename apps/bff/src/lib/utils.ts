import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";

export function cn(...inputs: ClassValue[]) {
  return twMerge(clsx(inputs));
}

/** 価格を日本円フォーマットで返す（例: ¥1,500） */
export function formatPrice(price: number): string {
  return new Intl.NumberFormat("ja-JP", {
    style: "currency",
    currency: "JPY",
    minimumFractionDigits: 0,
  }).format(price);
}

/** ファイルサイズを人間可読な形式で返す（例: 4.2 MB） */
export function formatFileSize(bytes?: number): string {
  if (!bytes) return "不明";
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
}

/** ISO 文字列を日本語日付表示に変換（例: 2024年6月1日） */
export function formatDate(iso?: string): string {
  if (!iso) return "—";
  return new Intl.DateTimeFormat("ja-JP", {
    year: "numeric",
    month: "long",
    day: "numeric",
  }).format(new Date(iso));
}
