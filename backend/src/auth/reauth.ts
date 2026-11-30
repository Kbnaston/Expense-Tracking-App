import argon2 from "argon2";
import { z } from "zod";
import type { AppContext } from "../context.js";

/** Proof that the signed-in person is really the account owner, for sensitive actions. */
export const reauthFields = {
  password: z.string().max(128).optional(),
  googleIdToken: z.string().max(4096).optional(),
};

interface ReauthUser {
  password_hash: string;
  google_sub: string | null;
}

/**
 * Accepts the account password, or (for accounts linked to Google) a fresh Google
 * ID token for the same Google account. Google-only accounts have no password.
 */
export async function confirmIdentity(
  ctx: AppContext,
  user: ReauthUser,
  proof: { password?: string; googleIdToken?: string },
): Promise<boolean> {
  if (proof.password && user.password_hash) {
    return argon2.verify(user.password_hash, proof.password);
  }
  if (proof.googleIdToken && user.google_sub) {
    try {
      return (await ctx.google.verify(proof.googleIdToken)).sub === user.google_sub;
    } catch {
      return false;
    }
  }
  return false;
}
