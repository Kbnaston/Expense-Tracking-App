import Database from "better-sqlite3";
import { mkdirSync } from "node:fs";
import { dirname } from "node:path";

export type DB = Database.Database;

export function openDatabase(path: string): DB {
  if (path !== ":memory:") mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path);
  db.pragma("journal_mode = WAL");
  db.pragma("foreign_keys = ON");
  migrate(db);
  return db;
}

function migrate(db: DB) {
  db.exec(`
    CREATE TABLE IF NOT EXISTS users (
      id TEXT PRIMARY KEY,
      email TEXT NOT NULL UNIQUE COLLATE NOCASE,
      password_hash TEXT NOT NULL,
      totp_secret_enc TEXT,
      pending_totp_secret_enc TEXT,
      totp_enabled INTEGER NOT NULL DEFAULT 0,
      last_totp_code TEXT,
      last_totp_at INTEGER,
      failed_logins INTEGER NOT NULL DEFAULT 0,
      locked_until INTEGER,
      created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS refresh_tokens (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      family_id TEXT NOT NULL,
      token_hash TEXT NOT NULL UNIQUE,
      expires_at INTEGER NOT NULL,
      revoked_at INTEGER,
      created_at INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS idx_refresh_family ON refresh_tokens(family_id);

    CREATE TABLE IF NOT EXISTS recovery_codes (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      code_hash TEXT NOT NULL,
      used_at INTEGER
    );

    -- Only connection metadata is stored. Transactions are passed through to the
    -- device and never persisted on the server (data minimisation).
    CREATE TABLE IF NOT EXISTS plaid_items (
      id TEXT PRIMARY KEY,
      user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
      item_id TEXT NOT NULL UNIQUE,
      access_token_enc TEXT NOT NULL,
      institution_id TEXT,
      institution_name TEXT,
      status TEXT NOT NULL DEFAULT 'active',
      needs_sync INTEGER NOT NULL DEFAULT 0,
      created_at INTEGER NOT NULL
    );

    CREATE TABLE IF NOT EXISTS audit_log (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      user_id TEXT REFERENCES users(id) ON DELETE CASCADE,
      event TEXT NOT NULL,
      ip TEXT,
      created_at INTEGER NOT NULL
    );
  `);

  // v2: Sign in with Google. Google-only accounts have an empty password_hash.
  const userColumns = db.prepare("PRAGMA table_info(users)").all() as { name: string }[];
  if (!userColumns.some((c) => c.name === "google_sub")) {
    db.exec("ALTER TABLE users ADD COLUMN google_sub TEXT");
  }
  db.exec("CREATE UNIQUE INDEX IF NOT EXISTS idx_users_google_sub ON users(google_sub)");
}

export function audit(db: DB, userId: string | null, event: string, ip?: string) {
  db.prepare("INSERT INTO audit_log (user_id, event, ip, created_at) VALUES (?, ?, ?, ?)").run(
    userId,
    event,
    ip ?? null,
    Date.now(),
  );
}
