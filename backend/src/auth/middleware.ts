import type { RequestHandler } from "express";
import type { AppContext } from "../context.js";
import { HttpError } from "../errors.js";
import { verifyToken } from "./tokens.js";

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      userId?: string;
    }
  }
}

export function requireAuth(ctx: AppContext): RequestHandler {
  return async (req, _res, next) => {
    const header = req.header("authorization") ?? "";
    const [scheme, token] = header.split(" ");
    if (scheme !== "Bearer" || !token) throw new HttpError(401, "unauthorized", "Missing access token");
    const userId = await verifyToken(ctx, token, "access");
    const exists = ctx.db.prepare("SELECT 1 FROM users WHERE id = ?").get(userId);
    if (!exists) throw new HttpError(401, "unauthorized", "Account no longer exists");
    req.userId = userId;
    next();
  };
}

export function userIdOf(req: { userId?: string }): string {
  if (!req.userId) throw new HttpError(401, "unauthorized", "Not signed in");
  return req.userId;
}
