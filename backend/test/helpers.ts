import { generateKeyPairSync, randomBytes } from "node:crypto";
import { vi } from "vitest";
import { createApp } from "../src/app.js";
import { loadConfig } from "../src/config.js";
import { createContext } from "../src/context.js";
import { openDatabase } from "../src/db.js";
import { HttpError } from "../src/errors.js";
import type { PlaidGateway } from "../src/plaid/gateway.js";

export function plaidError(code: string) {
  return Object.assign(new Error(code), { plaidErrorCode: code });
}

export function fakeTransaction(id: string, amount = 12.5) {
  return {
    transaction_id: id,
    account_id: "acc_1",
    amount,
    iso_currency_code: "USD",
    date: "2026-11-20",
    authorized_date: "2026-11-19",
    authorized_datetime: "2026-11-19T15:04:05Z",
    name: "Coffee Shop",
    merchant_name: "Blue Bottle",
    pending: false,
    personal_finance_category: { primary: "FOOD_AND_DRINK", detailed: "FOOD_AND_DRINK_COFFEE" },
    logo_url: null,
  };
}

export function makeTestApp() {
  const config = loadConfig({
    NODE_ENV: "test",
    JWT_SECRET: randomBytes(32).toString("hex"),
    ENCRYPTION_KEY: randomBytes(32).toString("hex"),
    DATABASE_PATH: ":memory:",
  });
  const db = openDatabase(":memory:");
  const plaid = {
    createLinkToken: vi.fn(async () => ({ linkToken: "link-sandbox-123", expiration: "2026-12-01T00:00:00Z" })),
    exchangePublicToken: vi.fn(async () => ({ accessToken: "access-sandbox-secret", itemId: "item_1" })),
    getAccounts: vi.fn(async () => [
      {
        account_id: "acc_1",
        name: "Checking",
        official_name: "Plaid Checking",
        mask: "0000",
        type: "depository",
        subtype: "checking",
        balances: { current: 1200.5, available: 1100, limit: null, iso_currency_code: "USD" },
      },
    ]),
    syncTransactions: vi.fn(async () => ({
      added: [fakeTransaction("t1")],
      modified: [],
      removed: [],
      next_cursor: "cursor-1",
      has_more: false,
      accounts: [],
    })),
    removeItem: vi.fn(async () => {}),
    getWebhookVerificationKey: vi.fn(),
  } as unknown as PlaidGateway & Record<keyof PlaidGateway, ReturnType<typeof vi.fn>>;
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
  const ctx = createContext(config, db, plaid, google);
  return { app: createApp(ctx), ctx, db, plaid, google };
}

export const webhookKeys = () => generateKeyPairSync("ec", { namedCurve: "P-256" });
