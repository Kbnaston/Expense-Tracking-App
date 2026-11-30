import { createRemoteJWKSet, jwtVerify } from "jose";
import { HttpError } from "../errors.js";

export interface GoogleIdentity {
  /** Google's stable, unique account ID. Never changes, unlike the email. */
  sub: string;
  email: string;
  emailVerified: boolean;
}

export interface GoogleVerifier {
  /** Verifies a Google ID token from the iOS app and returns who it belongs to. */
  verify(idToken: string): Promise<GoogleIdentity>;
}

const GOOGLE_CERTS = new URL("https://www.googleapis.com/oauth2/v3/certs");
const GOOGLE_ISSUERS = ["https://accounts.google.com", "accounts.google.com"];

/**
 * Checks the token's signature against Google's published keys, and that it was
 * issued by Google, for one of our OAuth client IDs, and hasn't expired.
 */
export function createGoogleVerifier(clientIds: string[]): GoogleVerifier {
  const keys = createRemoteJWKSet(GOOGLE_CERTS);
  return {
    async verify(idToken) {
      if (clientIds.length === 0) {
        throw new HttpError(503, "google_not_configured", "Sign in with Google isn't set up on the server yet.");
      }
      try {
        const { payload } = await jwtVerify(idToken, keys, {
          issuer: GOOGLE_ISSUERS,
          audience: clientIds,
          algorithms: ["RS256"],
        });
        if (typeof payload.sub !== "string" || typeof payload.email !== "string") throw new Error("missing claims");
        const verified = payload.email_verified === true || payload.email_verified === "true";
        return { sub: payload.sub, email: payload.email.trim().toLowerCase(), emailVerified: verified };
      } catch {
        throw new HttpError(401, "invalid_google_token", "Google sign-in failed. Please try again.");
      }
    },
  };
}
