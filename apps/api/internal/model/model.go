package model

import (
	"time"
)

// ── Book ─────────────────────────────────────────────────────
type Book struct {
	ID                 string    `json:"id" db:"ID"`
	Title              string    `json:"title" db:"TITLE"`
	Author             string    `json:"author" db:"AUTHOR"`
	Summary            string    `json:"summary,omitempty" db:"SUMMARY"`
	Price              float64   `json:"price" db:"PRICE"`
	PdfObjectPath      string    `json:"-" db:"PDF_OBJECT_PATH"`
	PreviewObjectPath  string    `json:"-" db:"PREVIEW_OBJECT_PATH"`
	PublishedAt        *time.Time `json:"published_at,omitempty" db:"PUBLISHED_AT"`
	IsPublished        int       `json:"is_published" db:"IS_PUBLISHED"`
	Language           string    `json:"language" db:"LANGUAGE"`
	FileSizeBytes      int64     `json:"file_size_bytes,omitempty" db:"FILE_SIZE_BYTES"`
	DownloadCount      int64     `json:"download_count" db:"DOWNLOAD_COUNT"`
	CreatedAt          time.Time `json:"created_at" db:"CREATED_AT"`
}

type BookCreateRequest struct {
	Title       string  `json:"title" binding:"required,max=500"`
	Author      string  `json:"author" binding:"required,max=200"`
	Summary     string  `json:"summary"`
	Price       float64 `json:"price" binding:"required,min=0"`
	Language    string  `json:"language"`
	PublishedAt *time.Time `json:"published_at"`
}

type BookUpdateRequest struct {
	Title       *string    `json:"title"`
	Author      *string    `json:"author"`
	Summary     *string    `json:"summary"`
	Price       *float64   `json:"price"`
	IsPublished *int       `json:"is_published"`
	PublishedAt *time.Time `json:"published_at"`
}

// ── User ─────────────────────────────────────────────────────
type User struct {
	ID        string    `json:"id" db:"ID"`
	Email     string    `json:"email" db:"EMAIL"`
	Role      string    `json:"role" db:"ROLE"`
	CreatedAt time.Time `json:"created_at" db:"CREATED_AT"`
}

const (
	RoleAdmin = "ADMIN"
	RoleUser  = "USER"
)

// ── Order ────────────────────────────────────────────────────
type Order struct {
	ID              string     `json:"id" db:"ID"`
	UserID          string     `json:"user_id" db:"USER_ID"`
	BookID          string     `json:"book_id" db:"BOOK_ID"`
	StripeSessionID string     `json:"stripe_session_id" db:"STRIPE_SESSION_ID"`
	Amount          float64    `json:"amount" db:"AMOUNT"`
	Status          string     `json:"status" db:"STATUS"`
	PurchasedAt     *time.Time `json:"purchased_at,omitempty" db:"PURCHASED_AT"`
	ExpiresAt       *time.Time `json:"expires_at,omitempty" db:"EXPIRES_AT"`
	CreatedAt       time.Time  `json:"created_at" db:"CREATED_AT"`
}

const (
	OrderStatusPending   = "PENDING"
	OrderStatusCompleted = "COMPLETED"
	OrderStatusRefunded  = "REFUNDED"
)

// ── MoodPreset ───────────────────────────────────────────────
type MoodPreset struct {
	ID        string    `json:"id" db:"ID"`
	Label     string    `json:"label" db:"LABEL"`
	SortOrder int       `json:"sort_order" db:"SORT_ORDER"`
	CreatedAt time.Time `json:"created_at" db:"CREATED_AT"`
}

// ── Favorite ─────────────────────────────────────────────────
type Favorite struct {
	ID        string    `json:"id" db:"ID"`
	UserID    string    `json:"user_id" db:"USER_ID"`
	BookID    string    `json:"book_id" db:"BOOK_ID"`
	CreatedAt time.Time `json:"created_at" db:"CREATED_AT"`
}

// ── API Response Wrappers ─────────────────────────────────────
type Response struct {
	Data    interface{} `json:"data,omitempty"`
	Error   string      `json:"error,omitempty"`
	Message string      `json:"message,omitempty"`
}

type PaginatedResponse struct {
	Data       interface{} `json:"data"`
	Total      int         `json:"total"`
	Page       int         `json:"page"`
	PageSize   int         `json:"page_size"`
	TotalPages int         `json:"total_pages"`
}
