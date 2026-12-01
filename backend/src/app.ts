import express from "express";
import helmet from "helmet";
import { rateLimit } from "express-rate-limit";
import { authRouter } from "./auth/routes.js";
import type { AppContext } from "./context.js";
import { errorHandler } from "./errors.js";
import { dataRouter } from "./user/data.js";
import { userRouter } from "./user/routes.js";

export function createApp(ctx: AppContext) {
  const app = express();
  app.disable("x-powered-by");
  app.set("trust proxy", ctx.config.TRUST_PROXY);
  app.use(helmet());

  const isTest = ctx.config.NODE_ENV === "test";
  const limiter = (limit: number) =>
    rateLimit({ windowMs: 15 * 60 * 1000, limit, standardHeaders: "draft-8", legacyHeaders: false, skip: () => isTest });

  app.get("/health", (_req, res) => {
    res.json({ ok: true });
  });

  // Saved app data can be larger than other requests, so it has its own body limit.
  app.use("/me/data", limiter(300), dataRouter(ctx));
  app.use(express.json({ limit: "100kb" }));
  app.use("/auth", limiter(30), authRouter(ctx));
  app.use("/me", limiter(100), userRouter(ctx));

  app.use((_req, res) => {
    res.status(404).json({ error: "not_found", message: "Not found" });
  });
  app.use(errorHandler);
  return app;
}
