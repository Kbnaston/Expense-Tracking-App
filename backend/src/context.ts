import type { Config } from "./config.js";
import type { DB } from "./db.js";
import { SecretBox } from "./crypto.js";
import type { PlaidGateway } from "./plaid/gateway.js";
import { createGoogleVerifier, type GoogleVerifier } from "./auth/google.js";

export interface AppContext {
  config: Config;
  db: DB;
  box: SecretBox;
  jwtKey: Uint8Array;
  plaid: PlaidGateway;
  google: GoogleVerifier;
}

export function createContext(
  config: Config,
  db: DB,
  plaid: PlaidGateway,
  google: GoogleVerifier = createGoogleVerifier(config.GOOGLE_CLIENT_IDS),
): AppContext {
  return {
    config,
    db,
    plaid,
    google,
    box: new SecretBox(config.ENCRYPTION_KEY),
    jwtKey: Buffer.from(config.JWT_SECRET, "hex"),
  };
}
