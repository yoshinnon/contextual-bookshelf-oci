"use client";

import Link from "next/link";
import { useUser } from "@auth0/nextjs-auth0/client";
import { BookOpen, LogIn, LogOut, User, ShieldCheck } from "lucide-react";

export default function Header() {
  const { user, isLoading } = useUser();
  const isAdmin = (user as any)?.role === "ADMIN";

  return (
    <header className="sticky top-0 z-50 border-b border-stone-200 bg-white/90 backdrop-blur-sm">
      <div className="mx-auto flex max-w-6xl items-center justify-between px-4 py-3">
        {/* ロゴ */}
        <Link
          href="/"
          className="flex items-center gap-2 font-bold text-stone-900 hover:text-indigo-700"
        >
          <BookOpen size={22} className="text-indigo-600" />
          <span>Contextual Bookshelf</span>
        </Link>

        {/* ナビゲーション */}
        <nav className="flex items-center gap-3">
          {!isLoading && (
            <>
              {user ? (
                <>
                  {isAdmin && (
                    <Link
                      href="/admin"
                      className="flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-sm font-medium text-stone-600 hover:bg-stone-100"
                    >
                      <ShieldCheck size={16} />
                      管理
                    </Link>
                  )}
                  <Link
                    href="/mybooks"
                    className="flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-sm font-medium text-stone-600 hover:bg-stone-100"
                  >
                    <User size={16} />
                    マイ本棚
                  </Link>
                  <a
                    href="/api/auth/logout"
                    className="flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-sm font-medium text-stone-600 hover:bg-stone-100"
                  >
                    <LogOut size={16} />
                    ログアウト
                  </a>
                </>
              ) : (
                <a href="/api/auth/login" className="btn-primary py-2 text-sm">
                  <LogIn size={16} />
                  ログイン
                </a>
              )}
            </>
          )}
        </nav>
      </div>
    </header>
  );
}
