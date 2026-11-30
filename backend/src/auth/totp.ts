import { authenticator } from "otplib";
import { randomBytes, randomUUID } from "node:crypto";
import type { AppContext } from "../context.js";
import { sha256 } from "../crypto.js";

// Accept the current 30s step plus one either side to tolerate clock drift.
authenticator.options = { window: 1, step: 30, digits: 6 };

export const generateTotpSecret = () => authenticator.generateSecret(20);

export const otpauthUrl = (email: string, issuer: string, secret: string) =>
  authenticator.keyuri(email, issuer, secret);

export const checkTotp = (code: string, secret: string) => /^\d{6}$/.test(code) && authenticator.check(code, secret);

/** Allow tests to generate a valid code. */
export const currentTotp = (secret: string) => authenticator.generate(secret);

export function createRecoveryCodes(ctx: AppContext, userId: string): string[] {
  ctx.db.prepare("DELETE FROM recovery_codes WHERE user_id = ?").run(userId);
  const insert = ctx.db.prepare("INSERT INTO recovery_codes (id, user_id, code_hash) VALUES (?, ?, ?)");
  const codes: string[] = [];
  for (let i = 0; i < 10; i++) {
    const raw = randomBytes(5).toString("hex"); // 40 bits each
    const code = `${raw.slice(0, 5)}-${raw.slice(5)}`;
    insert.run(randomUUID(), userId, sha256(normalizeRecovery(code)));
    codes.push(code);
  }
  return codes;
}

const normalizeRecovery = (code: string) => code.trim().toLowerCase().replace(/[^a-z0-9]/g, "");

export function consumeRecoveryCode(ctx: AppContext, userId: string, code: string): boolean {
  const result = ctx.db
    .prepare("UPDATE recovery_codes SET used_at = ? WHERE user_id = ? AND code_hash = ? AND used_at IS NULL")
    .run(Date.now(), userId, sha256(normalizeRecovery(code)));
  return result.changes === 1;
}
