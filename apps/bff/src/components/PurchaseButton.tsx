"use client";

import { useState } from "react";
import { ShoppingCart, BookOpen } from "lucide-react";
import { createCheckout } from "@/lib/api";
import type { Book } from "@/types";

interface PurchaseButtonProps {
  book: Book;
  isLoggedIn: boolean;
  accessToken?: string;
}

export default function PurchaseButton({
  book,
  isLoggedIn,
  accessToken,
}: PurchaseButtonProps) {
  const [isLoading, setIsLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const handlePurchase = async () => {
    if (!isLoggedIn) {
      window.location.href = `/api/auth/login?returnTo=/books/${book.id}`;
      return;
    }

    setIsLoading(true);
    setError(null);

    try {
      const successUrl = `${window.location.origin}/books/${book.id}/read?success=1`;
      const cancelUrl  = `${window.location.origin}/books/${book.id}?cancelled=1`;

      const checkoutUrl = await createCheckout(
        book.id,
        accessToken ?? "",
        successUrl,
        cancelUrl
      );

      // Stripe Checkout ページへリダイレクト
      window.location.href = checkoutUrl;
    } catch (err: any) {
      if (err?.response?.status === 409) {
        setError(null);
        // 既購入 → 読書ページへ
        window.location.href = `/books/${book.id}/read`;
        return;
      }
      setError("購入処理の開始に失敗しました。もう一度お試しください。");
    } finally {
      setIsLoading(false);
    }
  };

  return (
    <div className="space-y-3">
      <button
        onClick={handlePurchase}
        disabled={isLoading}
        className="btn-primary w-full py-3"
      >
        {isLoading ? (
          <span className="flex items-center gap-2">
            <span className="h-4 w-4 animate-spin rounded-full border-2 border-white/40 border-t-white" />
            処理中...
          </span>
        ) : (
          <>
            <ShoppingCart size={18} />
            {isLoggedIn ? "購入する" : "ログインして購入"}
          </>
        )}
      </button>

      {error && (
        <p className="text-center text-xs text-red-500">{error}</p>
      )}
    </div>
  );
}
