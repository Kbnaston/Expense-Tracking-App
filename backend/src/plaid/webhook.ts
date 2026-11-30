import express, { Router } from "express";
import { decodeProtectedHeader, importJWK, jwtVerify, type JWK } from "jose";
import type { AppContext } from "../context.js";
import { safeEqual, sha256 } from "../crypto.js";

const keyCache = new Map<string, { key: CryptoKey | Uint8Array; expiresAt: number }>();

/**
 * Verifies the `Plaid-Verification` header: an ES256 JWT signed by Plaid whose
 * `request_body_sha256` claim must match the raw body. Rejects anything older
 * than five minutes to stop replays.
 */
export async function verifyPlaidWebhook(ctx: AppContext, rawBody: Buffer, jwt: string | undefined): Promise<boolean> {
  if (!jwt) return false;
  try {
    const header = decodeProtectedHeader(jwt);
    if (header.alg !== "ES256" || !header.kid) return false;
    let cached = keyCache.get(header.kid);
    if (!cached || cached.expiresAt < Date.now()) {
      const jwk = await ctx.plaid.getWebhookVerificationKey(header.kid);
      if ((jwk as { expired_at?: number | null }).expired_at) return false;
      cached = { key: await importJWK(jwk as unknown as JWK, "ES256"), expiresAt: Date.now() + 60 * 60 * 1000 };
      keyCache.set(header.kid, cached);
    }
    const { payload } = await jwtVerify(jwt, cached.key, { algorithms: ["ES256"], maxTokenAge: "5 min" });
    const claimed = payload.request_body_sha256;
    return typeof claimed === "string" && safeEqual(claimed, sha256(rawBody));
  } catch {
    return false;
  }
}

export function webhookRouter(ctx: AppContext): Router {
  const r = Router();
  r.post("/", express.raw({ type: "application/json", limit: "100kb" }), async (req, res) => {
    const raw = Buffer.isBuffer(req.body) ? req.body : Buffer.alloc(0);
    if (!(await verifyPlaidWebhook(ctx, raw, req.header("plaid-verification")))) {
      res.status(401).json({ error: "invalid_signature" });
      return;
    }
    let event: { webhook_type?: string; webhook_code?: string; item_id?: string };
    try {
      event = JSON.parse(raw.toString("utf8"));
    } catch {
      res.status(400).json({ error: "invalid_json" });
      return;
    }
    const { webhook_type: type, webhook_code: code, item_id: itemId } = event;
    if (itemId) {
      if (type === "TRANSACTIONS" && (code === "SYNC_UPDATES_AVAILABLE" || code === "DEFAULT_UPDATE")) {
        ctx.db.prepare("UPDATE plaid_items SET needs_sync = 1 WHERE item_id = ?").run(itemId);
        // Production next step: send a silent APNs push to the user's devices here
        // so the app syncs in the background (see README "Real-time sync").
      } else if (type === "ITEM" && (code === "ERROR" || code === "PENDING_EXPIRATION" || code === "PENDING_DISCONNECT")) {
        ctx.db.prepare("UPDATE plaid_items SET status = 'login_required' WHERE item_id = ?").run(itemId);
      } else if (type === "ITEM" && code === "USER_PERMISSION_REVOKED") {
        ctx.db.prepare("UPDATE plaid_items SET status = 'revoked' WHERE item_id = ?").run(itemId);
      }
    }
    res.json({ received: true });
  });
  return r;
}
