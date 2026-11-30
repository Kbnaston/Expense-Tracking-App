import { Router } from "express";
import { z } from "zod";
import { requireAuth, userIdOf } from "../auth/middleware.js";
import { confirmIdentity, reauthFields } from "../auth/reauth.js";
import type { AppContext } from "../context.js";
import { HttpError } from "../errors.js";

export function userRouter(ctx: AppContext): Router {
  const r = Router();
  r.use(requireAuth(ctx));

  r.get("/", (req, res) => {
    const u = ctx.db
      .prepare("SELECT id, email, totp_enabled, password_hash, google_sub, created_at FROM users WHERE id = ?")
      .get(userIdOf(req)) as {
      id: string;
      email: string;
      totp_enabled: number;
      password_hash: string;
      google_sub: string | null;
      created_at: number;
    };
    res.json({
      id: u.id,
      email: u.email,
      mfaEnabled: u.totp_enabled === 1,
      hasPassword: u.password_hash !== "",
      googleLinked: u.google_sub !== null,
      createdAt: new Date(u.created_at).toISOString(),
    });
  });

  /** Everything the server holds about the user (GDPR/CCPA access request). */
  r.get("/export", (req, res) => {
    const userId = userIdOf(req);
    const user = ctx.db.prepare("SELECT id, email, totp_enabled, created_at FROM users WHERE id = ?").get(userId);
    const connections = ctx.db
      .prepare("SELECT item_id, institution_name, status, created_at FROM plaid_items WHERE user_id = ?")
      .all(userId);
    const activity = ctx.db
      .prepare("SELECT event, ip, created_at FROM audit_log WHERE user_id = ? ORDER BY id DESC LIMIT 500")
      .all(userId);
    res.setHeader("Content-Disposition", 'attachment; filename="account-export.json"');
    res.json({ exportedAt: new Date().toISOString(), user, connections, activity });
  });

  /** Permanent account deletion (required by App Store Guideline 5.1.1(v)). */
  r.delete("/", async (req, res) => {
    const userId = userIdOf(req);
    const body = z.object(reauthFields).parse(req.body ?? {});
    const row = ctx.db.prepare("SELECT password_hash, google_sub FROM users WHERE id = ?").get(userId) as {
      password_hash: string;
      google_sub: string | null;
    };
    if (!(await confirmIdentity(ctx, row, body))) {
      throw new HttpError(401, "invalid_credentials", "We couldn't confirm it's you. Check your password and try again.");
    }
    const items = ctx.db.prepare("SELECT access_token_enc FROM plaid_items WHERE user_id = ?").all(userId) as {
      access_token_enc: string;
    }[];
    // Revoke bank access at Plaid first so no connection outlives the account.
    for (const item of items) {
      try {
        await ctx.plaid.removeItem(ctx.box.open(item.access_token_enc, userId));
      } catch (err) {
        console.warn("[delete-account] Plaid item removal failed; continuing", err);
      }
    }
    ctx.db.prepare("DELETE FROM users WHERE id = ?").run(userId); // cascades
    res.status(204).end();
  });

  return r;
}
