# Security

## Design summary

| Area | Measure |
|---|---|
| Data location | Budgets and transactions stay on the device (SwiftData, iOS Data Protection). Nothing syncs to iCloud. The server never sees transactions. |
| Bank access | None. The app never connects to banks and never asks for bank credentials. |
| Secrets at rest (server) | TOTP secrets are encrypted with AES-256-GCM, bound to the owning user ID as associated data. Passwords use argon2id. Refresh tokens and recovery codes are stored only as SHA-256 hashes. |
| Sessions | 15-minute HS256 access JWTs (issuer, audience and purpose checked). 30-day single-use refresh tokens with rotation and **reuse detection**: replaying an old token revokes the whole session family. Tokens live in the iOS Keychain (`AfterFirstUnlockThisDeviceOnly`, not synced). |
| Sign-in protection | 2FA (TOTP, ±30 s drift, replay-protected) with 10 single-use recovery codes. Account lockout after 5 failures for 15 minutes. Identical errors and timing for unknown emails. Rate limits on all routes. |
| Transport | HTTPS only (ATS); TLS 1.2 minimum. Ephemeral `URLSession` with no disk cache. Optional pinning via `NSPinnedDomains`. |
| On-device privacy | Optional Face ID / Touch ID / passcode App Lock with a grace period; app-switcher blur; "Hide amounts" (also applied to notification text); device authentication before exports and erase; exported files written with complete file protection and deleted when the share sheet closes or the app backgrounds; clipboard copies of 2FA secrets are local-only and expire after 2 minutes. |
| Input handling | Zod validation and length limits on every endpoint, 100 KB body limit, Helmet security headers, no stack traces in responses, CSV formula-injection neutralization in exports. |
| User rights | Export everything (CSV/JSON, plus the server's data about you). In-app account deletion. Erase all local data. |

## Reporting a vulnerability

Email [security@yourdomain.com]. Please don't open public issues for security reports.
