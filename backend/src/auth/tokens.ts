import { SignJWT, jwtVerify } from "jose";
import { randomUUID } from "node:crypto";
import type { AppContext } from "../context.js";
import { randomToken, sha256 } from "../crypto.js";
import { HttpError } from "../errors.js";

const ISSUER = "budget-api";
const ACCESS_TTL_SECONDS = 15 * 60;
const MFA_TTL_SECONDS = 5 * 60;
const REFRESH_TTL_MS = 30 * 24 * 60 * 60 * 1000;

type Purpose = "access" | "mfa";

async function sign(ctx: AppContext, userId: string, purpose: Purpose, ttl: number) {
  return new SignJWT({ purpose })
    .setProtectedHeader({ alg: "HS256" })
    .setSubject(userId)
    .setIssuer(ISSUER)
    .setAudience(purpose)
    .setIssuedAt()
    .setJti(randomUUID())
    .setExpirationTime(`${ttl}s`)
    .sign(ctx.jwtKey);
}

export async function verifyToken(ctx: AppContext, token: string, purpose: Purpose): Promise<string> {
  try {
    const { payload } = await jwtVerify(token, ctx.jwtKey, {
      issuer: ISSUER,
      audience: purpose,
      algorithms: ["HS256"],
    });
    if (payload.purpose !== purpose || typeof payload.sub !== "string") throw new Error("wrong purpose");
    return payload.sub;
  } catch {
    throw new HttpError(401, purpose === "mfa" ? "mfa_token_invalid" : "unauthorized", "Session expired. Please sign in again.");
  }
}

export const createMfaToken = (ctx: AppContext, userId: string) => sign(ctx, userId, "mfa", MFA_TTL_SECONDS);

export interface TokenPair {
  accessToken: string;
  refreshToken: string;
  expiresIn: number;
}

/** Issues an access token plus a rotating, single-use refresh token. */
export async function issueTokens(ctx: AppContext, userId: string, familyId: string = randomUUID()): Promise<TokenPair> {
  const refreshToken = randomToken(48);
  const now = Date.now();
  ctx.db
    .prepare(
      `INSERT INTO refresh_tokens (id, user_id, family_id, token_hash, expires_at, created_at)
       VALUES (?, ?, ?, ?, ?, ?)`,
    )
    .run(randomUUID(), userId, familyId, sha256(refreshToken), now + REFRESH_TTL_MS, now);
  return { accessToken: await sign(ctx, userId, "access", ACCESS_TTL_SECONDS), refreshToken, expiresIn: ACCESS_TTL_SECONDS };
}

interface RefreshRow {
  id: string;
  user_id: string;
  family_id: string;
  expires_at: number;
  revoked_at: number | null;
}

/**
 * Rotates a refresh token. If an already-used token is presented again, it was
 * probably stolen, so the whole token family (every device session descended
 * from that sign-in) is revoked.
 */
export async function rotateRefreshToken(ctx: AppContext, presented: string): Promise<TokenPair> {
  const row = ctx.db
    .prepare("SELECT id, user_id, family_id, expires_at, revoked_at FROM refresh_tokens WHERE token_hash = ?")
    .get(sha256(presented)) as RefreshRow | undefined;

  if (!row) throw new HttpError(401, "unauthorized", "Session expired. Please sign in again.");
  if (row.revoked_at !== null) {
    revokeFamily(ctx, row.family_id);
    throw new HttpError(401, "token_reused", "Session expired. Please sign in again.");
  }
  if (row.expires_at < Date.now()) throw new HttpError(401, "unauthorized", "Session expired. Please sign in again.");

  ctx.db.prepare("UPDATE refresh_tokens SET revoked_at = ? WHERE id = ?").run(Date.now(), row.id);
  return issueTokens(ctx, row.user_id, row.family_id);
}

export function revokeRefreshToken(ctx: AppContext, presented: string) {
  ctx.db
    .prepare("UPDATE refresh_tokens SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL")
    .run(Date.now(), sha256(presented));
}

export function revokeFamily(ctx: AppContext, familyId: string) {
  ctx.db
    .prepare("UPDATE refresh_tokens SET revoked_at = ? WHERE family_id = ? AND revoked_at IS NULL")
    .run(Date.now(), familyId);
}

export function revokeAllForUser(ctx: AppContext, userId: string) {
  ctx.db
    .prepare("UPDATE refresh_tokens SET revoked_at = ? WHERE user_id = ? AND revoked_at IS NULL")
    .run(Date.now(), userId);
}
