import type { Metadata } from "next";
import { UserProvider } from "@auth0/nextjs-auth0/client";
import "./globals.css";

export const metadata: Metadata = {
  title: "Contextual Bookshelf — 読後感で選ぶ電子書籍",
  description:
    "「泣ける」「知性が磨かれる」など読後感でぴったりの本を見つける電子書籍ストア",
};

export default function RootLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <html lang="ja">
      <body className="bg-stone-50 text-stone-900 antialiased">
        <UserProvider>{children}</UserProvider>
      </body>
    </html>
  );
}
