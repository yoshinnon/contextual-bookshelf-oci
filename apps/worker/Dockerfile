# ── Build Stage ──────────────────────────────────────────────
FROM node:20-alpine AS builder

WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev

COPY tsconfig.json ./
COPY src ./src
RUN npm run build

# ── Runtime Stage ─────────────────────────────────────────────
FROM node:20-alpine

# Oracle Instant Client（oracledb Thick Mode 用）
RUN apk add --no-cache libaio libnsl libc6-compat curl && \
    ln -s /lib/libc.musl-x86_64.so.1 /lib/ld-linux-x86-64.so.2

WORKDIR /app

# 本番依存のみインストール
COPY package*.json ./
RUN npm ci --omit=dev

# ビルド成果物
COPY --from=builder /app/dist ./dist

ENV NODE_ENV=production \
    TZ=Asia/Tokyo

EXPOSE 9090

HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
  CMD curl -f http://localhost:9090/health || exit 1

CMD ["node", "dist/index.js"]
