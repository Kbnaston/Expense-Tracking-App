import express, { Router } from "express";
import { z } from "zod";
import { requireAuth, userIdOf } from "../auth/middleware.js";
import type { AppContext } from "../context.js";
import { audit } from "../db.js";
import { HttpError } from "../errors.js";

/** Largest snapshot accepted, as JSON. Years of transactions fit comfortably. */
export const MAX_DATA_BYTES = 8 * 1024 * 1024;

type Row = { data_enc: string; version: number; size: number; device: string | null; updated_at: number };

const aad = (userId: string) => `user-data:${userId}`;

/**
 * The signed-in user's saved app data, so it follows them to other devices.
 * One encrypted snapshot per user, with a version number: an upload must say which
 * version it was based on, so two devices can't silently overwrite each other.
 */
export function dataRouter(ctx: AppContext): Router {
  const r = Router();
  r.use(requireAuth(ctx));
  r.use(express.json({ limit: MAX_DATA_BYTES + 64 * 1024 }));

  const load = (userId: string) =>
    ctx.db.prepare("SELECT data_enc, version, size, device, updated_at FROM user_data WHERE user_id = ?").get(userId) as
      | Row
      | undefined;

  /** Version and time only, so devices can check for changes cheaply. */
  r.get("/status", (req, res) => {
    const row = load(userIdOf(req));
    if (!row) {
      res.json({ version: 0 });
      return;
    }
    res.json({ version: row.version, updatedAt: new Date(row.updated_at).toISOString(), device: row.device, size: row.size });
  });

  r.get("/", (req, res) => {
    const userId = userIdOf(req);
    const row = load(userId);
    if (!row) {
      res.status(204).end();
      return;
    }
    const data = JSON.parse(ctx.box.open(row.data_enc, aad(userId)));
    res.json({ version: row.version, updatedAt: new Date(row.updated_at).toISOString(), device: row.device, data });
  });

  const putSchema = z.object({
    baseVersion: z.number().int().min(0),
    device: z.string().trim().max(60).optional(),
    data: z.record(z.string(), z.unknown()),
  });

  r.put("/", (req, res) => {
    const userId = userIdOf(req);
    const body = putSchema.parse(req.body ?? {});
    const json = JSON.stringify(body.data);
    const size = Buffer.byteLength(json);
    if (size > MAX_DATA_BYTES) throw new HttpError(413, "payload_too_large", "Your data is too large to save.");

    const now = Date.now();
    const sealed = ctx.box.seal(json, aad(userId));
    const save = ctx.db.transaction(() => {
      const current = (load(userId)?.version ?? 0);
      if (current !== body.baseVersion) return { conflict: true as const, current };
      const version = current + 1;
      ctx.db
        .prepare(
          `INSERT INTO user_data (user_id, data_enc, version, size, device, updated_at) VALUES (?, ?, ?, ?, ?, ?)
           ON CONFLICT(user_id) DO UPDATE SET data_enc = excluded.data_enc, version = excluded.version,
             size = excluded.size, device = excluded.device, updated_at = excluded.updated_at`,
        )
        .run(userId, sealed, version, size, body.device ?? null, now);
      return { conflict: false as const, version };
    });
    const result = save();
    if (result.conflict) {
      res.status(409).json({
        error: "conflict",
        message: "Your data was changed on another device.",
        version: result.current,
      });
      return;
    }
    res.json({ version: result.version, updatedAt: new Date(now).toISOString() });
  });

  /** Removes the saved copy. The app keeps its own data. */
  r.delete("/", (req, res) => {
    const userId = userIdOf(req);
    ctx.db.prepare("DELETE FROM user_data WHERE user_id = ?").run(userId);
    audit(ctx.db, userId, "data_deleted", req.ip);
    res.status(204).end();
  });

  return r;
}

/** The decrypted snapshot, for the account export. */
export function readUserData(ctx: AppContext, userId: string): unknown {
  const row = ctx.db.prepare("SELECT data_enc FROM user_data WHERE user_id = ?").get(userId) as { data_enc: string } | undefined;
  return row ? JSON.parse(ctx.box.open(row.data_enc, aad(userId))) : null;
}
