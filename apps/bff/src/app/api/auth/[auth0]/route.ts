import { handleAuth } from "@auth0/nextjs-auth0";

// /api/auth/login, /api/auth/logout, /api/auth/callback, /api/auth/me
// を Auth0 SDK が自動的に処理する
export const GET = handleAuth();
