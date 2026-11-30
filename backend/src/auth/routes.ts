import { Router } from "express";
import { randomUUID } from "node:crypto";
import argon2 from "argon2";
import { z } from "zod";
import type { AppContext } from "../context.js";
import { audit } from "../db.js";
import { HttpError } from "../errors.js";
import { requireAuth, userIdOf } from "./middleware.js";
import { confirmIdentity, reauthFields } from "./reauth.js";
import {
  createMfaToken,
  issueTokens,
  revokeAllForUser,
  revokeRefreshToken,
  rotateRefreshToken,
  verifyToken,
} from "./tokens.js";
import { checkTotp, consumeRecoveryCode, createRecoveryCodes, generateTotpSecret, otpauthUrl } from "./totp.js";

const MAX_FAILED_ATTEMPTS = 5;
const LOCKOUT_MS = 15 * 60 * 1000;
const ARGON_OPTS = { type: argon2.argon2id, memoryCost: 19456, timeCost: 2, parallelism: 1 } as const;

const email = z.string().trim().toLowerCase().email("Enter a valid email address").max(254);
const password = z
  .string()
  .min(12, "Password must be at least 12 characters")
  .max(128, "Password must be at most 128 characters");
const code = z.string().trim().min(6).max(20);

const COMMON_PASSWORDS = new Set([
  "password1234", "123456789012", "qwertyuiopas", "passwordpassword", "iloveyou1234", "letmein12345",
]);

interface UserRow {
  id: string;
  email: string;
  /** Empty for accounts created with Sign in with Google. */
  password_hash: string;
  google_sub: string | null;
  totp_secret_enc: string | null;
  pending_totp_secret_enc: string | null;
  totp_enabled: number;
  last_totp_code: string | null;
  last_totp_at: number | null;
  failed_logins: number;
  locked_until: number | null;
}

export function authRouter(ctx: AppContext): Router {
  const r = Router();
  const auth = requireAuth(ctx);
  // Hash once so unknown-email logins take the same time as wrong-password ones.
  const dummyHash = argon2.hash("timing-equaliser-" + randomUUID(), ARGON_OPTS);

  const getUser = (id: string) => ctx.db.prepare("SELECT * FROM users WHERE id = ?").get(id) as UserRow | undefined;

  const recordFailure = (user: UserRow, ip?: string) => {
    const failures = user.failed_logins + 1;
    const lockedUntil = failures >= MAX_FAILED_ATTEMPTS ? Date.now() + LOCKOUT_MS : null;
    ctx.db
      .prepare("UPDATE users SET failed_logins = ?, locked_until = ? WHERE id = ?")
      .run(lockedUntil ? 0 : failures, lockedUntil, user.id);
    audit(ctx.db, user.id, lockedUntil ? "account_locked" : "login_failed", ip);
  };

  const assertNotLocked = (user: UserRow) => {
    if (user.locked_until && user.locked_until > Date.now()) {
      throw new HttpError(423, "account_locked", "Too many attempts. Try again in 15 minutes.");
    }
  };

  /** Verifies a TOTP code (rejecting replays) or a single-use recovery code. */
  const verifySecondFactor = (user: UserRow, value: string): boolean => {
    if (!user.totp_secret_enc) return false;
    const secret = ctx.box.open(user.totp_secret_enc, user.id);
    if (checkTotp(value, secret)) {
      const replay = user.last_totp_code === value && user.last_totp_at && Date.now() - user.last_totp_at < 120_000;
      if (replay) return false;
      ctx.db.prepare("UPDATE users SET last_totp_code = ?, last_totp_at = ? WHERE id = ?").run(value, Date.now(), user.id);
      return true;
    }
    return consumeRecoveryCode(ctx, user.id, value);
  };

  r.post("/register", async (req, res) => {
    const body = z.object({ email, password }).parse(req.body);
    if (COMMON_PASSWORDS.has(body.password.toLowerCase())) {
      throw new HttpError(400, "weak_password", "That password is too common. Choose another.");
    }
    const exists = ctx.db.prepare("SELECT 1 FROM users WHERE email = ?").get(body.email);
    if (exists) throw new HttpError(409, "email_taken", "An account with that email already exists.");

    const id = randomUUID();
    ctx.db
      .prepare("INSERT INTO users (id, email, password_hash, created_at) VALUES (?, ?, ?, ?)")
      .run(id, body.email, await argon2.hash(body.password, ARGON_OPTS), Date.now());
    audit(ctx.db, id, "register", req.ip);
    res.status(201).json({ mfaRequired: false, tokens: await issueTokens(ctx, id) });
  });

  r.post("/login", async (req, res) => {
    const body = z.object({ email, password: z.string().max(128) }).parse(req.body);
    const user = ctx.db.prepare("SELECT * FROM users WHERE email = ?").get(body.email) as UserRow | undefined;
    if (!user) {
      await argon2.verify(await dummyHash, body.password);
      throw new HttpError(401, "invalid_credentials", "Incorrect email or password.");
    }
    assertNotLocked(user);
    if (!user.password_hash) {
      throw new HttpError(401, "use_google", "This account uses Sign in with Google. Tap Continue with Google.");
    }
    if (!(await argon2.verify(user.password_hash, body.password))) {
      recordFailure(user, req.ip);
      throw new HttpError(401, "invalid_credentials", "Incorrect email or password.");
    }
    ctx.db.prepare("UPDATE users SET failed_logins = 0, locked_until = NULL WHERE id = ?").run(user.id);

    if (user.totp_enabled) {
      res.json({ mfaRequired: true, mfaToken: await createMfaToken(ctx, user.id) });
      return;
    }
    audit(ctx.db, user.id, "login", req.ip);
    res.json({ mfaRequired: false, tokens: await issueTokens(ctx, user.id) });
  });

  /**
   * Sign in with Google. The app sends the ID token Google gave it; we verify it
   * and then sign in the linked account, link an existing account with the same
   * verified email, or create a new account. Two-factor still applies.
   */
  r.post("/google", async (req, res) => {
    const body = z.object({ idToken: z.string().min(20).max(4096) }).parse(req.body);
    const identity = await ctx.google.verify(body.idToken);
    const bySub = () => ctx.db.prepare("SELECT * FROM users WHERE google_sub = ?").get(identity.sub) as UserRow | undefined;

    let user = bySub();
    let created = false;
    if (!user) {
      if (!identity.emailVerified) {
        throw new HttpError(403, "email_not_verified", "Verify your Google account's email address, then try again.");
      }
      const existing = ctx.db.prepare("SELECT * FROM users WHERE email = ?").get(identity.email) as UserRow | undefined;
      if (existing?.google_sub) {
        throw new HttpError(409, "google_conflict", "This email is already linked to a different Google account.");
      }
      if (existing) {
        ctx.db.prepare("UPDATE users SET google_sub = ? WHERE id = ?").run(identity.sub, existing.id);
        audit(ctx.db, existing.id, "google_linked", req.ip);
      } else {
        const id = randomUUID();
        ctx.db
          .prepare("INSERT INTO users (id, email, password_hash, google_sub, created_at) VALUES (?, ?, '', ?, ?)")
          .run(id, identity.email, identity.sub, Date.now());
        audit(ctx.db, id, "register_google", req.ip);
        created = true;
      }
      user = bySub()!;
    }

    assertNotLocked(user);
    if (user.totp_enabled) {
      res.json({ mfaRequired: true, mfaToken: await createMfaToken(ctx, user.id) });
      return;
    }
    audit(ctx.db, user.id, "login_google", req.ip);
    res.status(created ? 201 : 200).json({ mfaRequired: false, tokens: await issueTokens(ctx, user.id) });
  });

  r.post("/mfa/verify", async (req, res) => {
    const body = z.object({ mfaToken: z.string().max(2048), code }).parse(req.body);
    const userId = await verifyToken(ctx, body.mfaToken, "mfa");
    const user = getUser(userId);
    if (!user) throw new HttpError(401, "unauthorized", "Session expired. Please sign in again.");
    assertNotLocked(user);
    if (!verifySecondFactor(user, body.code)) {
      recordFailure(user, req.ip);
      throw new HttpError(401, "invalid_code", "That code is incorrect or expired.");
    }
    audit(ctx.db, user.id, "login_mfa", req.ip);
    res.json({ mfaRequired: false, tokens: await issueTokens(ctx, user.id) });
  });

  r.post("/refresh", async (req, res) => {
    const body = z.object({ refreshToken: z.string().min(20).max(256) }).parse(req.body);
    res.json(await rotateRefreshToken(ctx, body.refreshToken));
  });

  r.post("/logout", async (req, res) => {
    const body = z.object({ refreshToken: z.string().max(256) }).parse(req.body);
    revokeRefreshToken(ctx, body.refreshToken);
    res.status(204).end();
  });

  r.post("/logout-all", auth, async (req, res) => {
    const userId = userIdOf(req);
    revokeAllForUser(ctx, userId);
    audit(ctx.db, userId, "logout_all", req.ip);
    res.status(204).end();
  });

  // --- Two-factor enrolment -------------------------------------------------

  r.post("/mfa/setup", auth, async (req, res) => {
    const user = getUser(userIdOf(req))!;
    if (user.totp_enabled) throw new HttpError(409, "mfa_already_enabled", "Two-factor is already on.");
    const secret = generateTotpSecret();
    ctx.db.prepare("UPDATE users SET pending_totp_secret_enc = ? WHERE id = ?").run(ctx.box.seal(secret, user.id), user.id);
    res.json({ secret, otpauthUrl: otpauthUrl(user.email, ctx.config.APP_NAME, secret) });
  });

  r.post("/mfa/enable", auth, async (req, res) => {
    const body = z.object({ code }).parse(req.body);
    const user = getUser(userIdOf(req))!;
    if (!user.pending_totp_secret_enc) throw new HttpError(400, "mfa_not_started", "Start two-factor setup first.");
    const secret = ctx.box.open(user.pending_totp_secret_enc, user.id);
    if (!checkTotp(body.code, secret)) throw new HttpError(401, "invalid_code", "That code is incorrect or expired.");
    ctx.db
      .prepare(
        `UPDATE users SET totp_secret_enc = ?, pending_totp_secret_enc = NULL, totp_enabled = 1,
         last_totp_code = ?, last_totp_at = ? WHERE id = ?`,
      )
      .run(user.pending_totp_secret_enc, body.code, Date.now(), user.id);
    audit(ctx.db, user.id, "mfa_enabled", req.ip);
    res.json({ recoveryCodes: createRecoveryCodes(ctx, user.id) });
  });

  r.post("/mfa/disable", auth, async (req, res) => {
    const body = z.object({ ...reauthFields, code }).parse(req.body);
    const user = getUser(userIdOf(req))!;
    if (!user.totp_enabled) throw new HttpError(400, "mfa_not_enabled", "Two-factor is not on.");
    if (!(await confirmIdentity(ctx, user, body)) || !verifySecondFactor(user, body.code)) {
      recordFailure(user, req.ip);
      throw new HttpError(401, "invalid_credentials", "Password or code is incorrect.");
    }
    ctx.db
      .prepare("UPDATE users SET totp_secret_enc = NULL, totp_enabled = 0, last_totp_code = NULL WHERE id = ?")
      .run(user.id);
    ctx.db.prepare("DELETE FROM recovery_codes WHERE user_id = ?").run(user.id);
    audit(ctx.db, user.id, "mfa_disabled", req.ip);
    res.status(204).end();
  });

  return r;
}

export { ARGON_OPTS };
