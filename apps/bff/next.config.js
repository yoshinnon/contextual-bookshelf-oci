/** @type {import('next').NextConfig} */
const nextConfig = {
  output: "standalone",
  reactStrictMode: true,

  // API サーバー（Go API）へのリバースプロキシ
  async rewrites() {
    return [
      {
        source: "/api/:path*",
        destination: `${process.env.API_BASE_URL}/api/:path*`,
      },
      {
        source: "/admin/:path*",
        destination: `${process.env.API_BASE_URL}/admin/:path*`,
      },
    ];
  },

  // セキュリティヘッダー
  async headers() {
    return [
      {
        source: "/(.*)",
        headers: [
          { key: "X-Frame-Options", value: "DENY" },
          { key: "X-Content-Type-Options", value: "nosniff" },
          { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
          {
            key: "Content-Security-Policy",
            value: [
              "default-src 'self'",
              "script-src 'self' 'unsafe-eval' 'unsafe-inline'",
              "style-src 'self' 'unsafe-inline'",
              "img-src 'self' data: blob:",
              "connect-src 'self' https://*.auth0.com https://api.stripe.com",
              "frame-src https://js.stripe.com",
            ].join("; "),
          },
        ],
      },
      // PDF ストリームのキャッシュ禁止
      {
        source: "/api/books/:id/read",
        headers: [
          { key: "Cache-Control", value: "no-store" },
          { key: "Content-Disposition", value: "inline" },
        ],
      },
    ];
  },
};

module.exports = nextConfig;
