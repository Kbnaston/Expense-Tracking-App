import type { Config } from "./config.js";
import type { DB } from "./db.js";
import { SecretBox } from "./crypto.js";
import type { PlaidGateway } from "./plaid/gateway.js";

export interface AppContext {
  config: Config;
  db: DB;
  box: SecretBox;
  jwtKey: Uint8Array;
  plaid: PlaidGateway;
}

export function createContext(config: Config, db: DB, plaid: PlaidGateway): AppContext {
  return {
    config,
    db,
    plaid,
    box: new SecretBox(config.ENCRYPTION_KEY),
    jwtKey: Buffer.from(config.JWT_SECRET, "hex"),
  };
}
