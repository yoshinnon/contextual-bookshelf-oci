# ── Build Stage ──────────────────────────────────────────────
FROM golang:1.22-alpine AS builder

RUN apk add --no-cache git ca-certificates tzdata

WORKDIR /app
COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 GOOS=linux GOARCH=amd64 \
    go build -ldflags="-w -s \
      -X main.buildDate=$(date -u +%Y-%m-%dT%H:%M:%SZ) \
      -X main.gitSHA=${GIT_SHA:-unknown}" \
    -o /bin/api ./cmd/server

# ── Runtime Stage ─────────────────────────────────────────────
FROM gcr.io/distroless/static-debian12

COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/
COPY --from=builder /usr/share/zoneinfo /usr/share/zoneinfo
COPY --from=builder /bin/api /api

ENV TZ=Asia/Tokyo

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=10s --start-period=15s --retries=3 \
  CMD ["/api", "-health"] 

ENTRYPOINT ["/api"]
