import { randomBytes } from "node:crypto";
import { vi } from "vitest";
import { createApp } from "../src/app.js";
import { loadConfig } from "../src/config.js";
import { createContext } from "../src/context.js";
import { openDatabase } from "../src/db.js";
import { HttpError } from "../src/errors.js";

export function makeTestApp() {
  const config = loadConfig({
    NODE_ENV: "test",
    JWT_SECRET: randomBytes(32).toString("hex"),
    ENCRYPTION_KEY: randomBytes(32).toString("hex"),
    DATABASE_PATH: ":memory:",
  });
  const db = openDatabase(":memory:");
  // Fake Google: a token "google|<sub>|<email>|<verified>" stands in for a signed ID token.
  const google = {
    verify: vi.fn(async (idToken: string) => {
      const [prefix, sub, email, verified] = idToken.split("|");
      if (prefix !== "google" || !sub || !email) {
        throw new HttpError(401, "invalid_google_token", "Google sign-in failed. Please try again.");
      }
      return { sub, email, emailVerified: verified !== "unverified" };
    }),
  };
  const ctx = createContext(config, db, google);
  return { app: createApp(ctx), ctx, db, google };
}

