import { Router } from "express";
import { randomUUID } from "node:crypto";
import { z } from "zod";
import { requireAuth, userIdOf } from "../auth/middleware.js";
import type { AppContext } from "../context.js";
import { audit } from "../db.js";
import { HttpError } from "../errors.js";
import { plaidErrorCode } from "./gateway.js";
import { normalizeAccount, normalizeTransaction, type ApiTransaction } from "./normalize.js";

interface ItemRow {
  id: string;
  item_id: string;
  access_token_enc: string;
  institution_name: string | null;
  institution_id: string | null;
  status: string;
  needs_sync: number;
  created_at: number;
}

const LOGIN_REQUIRED = new Set(["ITEM_LOGIN_REQUIRED", "PENDING_EXPIRATION", "PENDING_DISCONNECT"]);
const MAX_PAGES = 50;

export function plaidRouter(ctx: AppContext): Router {
  const r = Router();
  r.use(requireAuth(ctx));

  const itemsFor = (userId: string) =>
    ctx.db.prepare("SELECT * FROM plaid_items WHERE user_id = ? ORDER BY created_at").all(userId) as ItemRow[];

  const itemFor = (userId: string, itemId: string) => {
    const row = ctx.db.prepare("SELECT * FROM plaid_items WHERE user_id = ? AND item_id = ?").get(userId, itemId) as
      | ItemRow
      | undefined;
    if (!row) throw new HttpError(404, "item_not_found", "That connection was not found.");
    return row;
  };

  // Access tokens are bound to their owner via AES-GCM associated data.
  const accessToken = (userId: string, row: ItemRow) => ctx.box.open(row.access_token_enc, userId);

  const setStatus = (row: ItemRow, status: string) =>
    ctx.db.prepare("UPDATE plaid_items SET status = ? WHERE id = ?").run(status, row.id);

  r.post("/link-token", async (req, res) => {
    const userId = userIdOf(req);
    const body = z.object({ itemId: z.string().max(100).optional() }).parse(req.body ?? {});
    const token = body.itemId ? accessToken(userId, itemFor(userId, body.itemId)) : undefined;
    res.json(await ctx.plaid.createLinkToken({ userId, accessToken: token }));
  });

  r.post("/exchange", async (req, res) => {
    const userId = userIdOf(req);
    const body = z
      .object({
        publicToken: z.string().min(1).max(200),
        institutionId: z.string().max(100).optional(),
        institutionName: z.string().max(200).optional(),
      })
      .parse(req.body);

    const { accessToken: token, itemId } = await ctx.plaid.exchangePublicToken(body.publicToken);
    ctx.db
      .prepare(
        `INSERT INTO plaid_items (id, user_id, item_id, access_token_enc, institution_id, institution_name, needs_sync, created_at)
         VALUES (?, ?, ?, ?, ?, ?, 1, ?)
         ON CONFLICT(item_id) DO UPDATE SET access_token_enc = excluded.access_token_enc, status = 'active'`,
      )
      .run(
        randomUUID(),
        userId,
        itemId,
        ctx.box.seal(token, userId),
        body.institutionId ?? null,
        body.institutionName ?? null,
        Date.now(),
      );
    audit(ctx.db, userId, "plaid_item_linked", req.ip);
    res.status(201).json({ itemId });
  });

  r.get("/items", (req, res) => {
    const items = itemsFor(userIdOf(req)).map((i) => ({
      itemId: i.item_id,
      institutionName: i.institution_name,
      status: i.status,
      needsSync: i.needs_sync === 1,
      linkedAt: new Date(i.created_at).toISOString(),
    }));
    res.json({ items });
  });

  r.delete("/items/:itemId", async (req, res) => {
    const userId = userIdOf(req);
    const row = itemFor(userId, z.string().max(100).parse(req.params.itemId));
    try {
      await ctx.plaid.removeItem(accessToken(userId, row));
    } catch (err) {
      // If Plaid already forgot the item, still remove our copy.
      if (plaidErrorCode(err) !== "ITEM_NOT_FOUND") throw err;
    }
    ctx.db.prepare("DELETE FROM plaid_items WHERE id = ?").run(row.id);
    audit(ctx.db, userId, "plaid_item_removed", req.ip);
    res.status(204).end();
  });

  r.get("/accounts", async (req, res) => {
    const userId = userIdOf(req);
    const accounts = [];
    const errors: { itemId: string; status: string }[] = [];
    for (const row of itemsFor(userId)) {
      try {
        const list = await ctx.plaid.getAccounts(accessToken(userId, row));
        accounts.push(...list.map((a) => normalizeAccount(a, row.item_id, row.institution_name)));
      } catch (err) {
        const code = plaidErrorCode(err);
        if (!code) throw err;
        const status = LOGIN_REQUIRED.has(code) ? "login_required" : "error";
        setStatus(row, status);
        errors.push({ itemId: row.item_id, status });
      }
    }
    res.json({ accounts, errors });
  });

  /**
   * Incremental sync. The device keeps the cursor for each connection and only
   * commits it after saving the results, so nothing is lost if the app is killed
   * mid-sync. The server passes transactions through without storing them.
   */
  r.post("/transactions/sync", async (req, res) => {
    const userId = userIdOf(req);
    const body = z
      .object({ cursors: z.record(z.string().max(100), z.string().max(4096)).default({}) })
      .parse(req.body ?? {});

    const results = [];
    for (const row of itemsFor(userId)) {
      const start = body.cursors[row.item_id];
      try {
        results.push({ itemId: row.item_id, status: "ok", ...(await syncItem(accessToken(userId, row), start)) });
        ctx.db.prepare("UPDATE plaid_items SET needs_sync = 0, status = 'active' WHERE id = ?").run(row.id);
      } catch (err) {
        const code = plaidErrorCode(err);
        if (!code) throw err;
        const status = LOGIN_REQUIRED.has(code) ? "login_required" : "error";
        setStatus(row, status);
        results.push({ itemId: row.item_id, status, nextCursor: start ?? null, added: [], modified: [], removed: [] });
      }
    }
    res.json({ items: results });
  });

  async function syncItem(token: string, startCursor?: string) {
    // Plaid asks clients to restart pagination from the original cursor if data
    // changes mid-pagination.
    for (let attempt = 0; attempt < 3; attempt++) {
      const added: ApiTransaction[] = [];
      const modified: ApiTransaction[] = [];
      const removed: string[] = [];
      let cursor = startCursor;
      try {
        for (let page = 0; page < MAX_PAGES; page++) {
          const data = await ctx.plaid.syncTransactions(token, cursor);
          added.push(...data.added.map(normalizeTransaction));
          modified.push(...data.modified.map(normalizeTransaction));
          removed.push(...data.removed.map((t) => t.transaction_id).filter((id): id is string => !!id));
          cursor = data.next_cursor;
          if (!data.has_more) break;
        }
        return { nextCursor: cursor ?? null, added, modified, removed };
      } catch (err) {
        if (plaidErrorCode(err) !== "TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION") throw err;
      }
    }
    throw new HttpError(503, "sync_busy", "Your bank is updating. Try again in a minute.");
  }

  return r;
}
