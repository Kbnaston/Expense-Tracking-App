# Privacy Policy

_Last updated: November 30, 2026_

> **Template notice:** This policy describes how the app is built. Before publishing, replace every `[bracketed]` placeholder and have it reviewed by a qualified lawyer for the places you operate (for example GDPR, UK GDPR, CCPA/CPRA, PIPEDA, GLBA).

This Privacy Policy explains how [Company Name] ("we", "us") handles information when you use the Budget app and its related services (the "Service").

## The short version

- Your budgets, transactions, bills and goals are stored **on your iPhone**.
- An online account is **optional**. You only need one to connect banks.
- Bank connections are **read-only**. The app cannot move money.
- We **never sell** your data, show ads, or track you across apps or websites.
- You can **export** or **delete** your data at any time from Settings.

## Information we process

### Stored only on your device
Transactions, categories, budgets, bills, savings goals, manual accounts and app preferences. This data is protected by iOS data protection and, if you turn it on, App Lock (Face ID, Touch ID or your passcode). It is not uploaded to our servers. It may be included in your own encrypted iPhone or iCloud device backups if you have backups turned on.

### If you create an account
- **Email address and password.** Your password is stored only as a salted Argon2id hash. We cannot read it.
- **Two-factor authentication secret** (if you enable it), stored encrypted.
- **Security logs**: sign-in events, the IP address used, and time stamps, kept to protect your account.

### If you connect a bank, card or e-wallet
We use **Plaid Inc.** to connect to your financial institutions. You sign in to your institution inside Plaid's secure interface; **we never see or store your bank username or password.**
- We store an encrypted Plaid access token and the institution name for each connection.
- Account details (names, last 4 digits, balances) and transactions pass through our server to your device. **Our server does not keep a copy of your transactions.**
- Plaid's handling of your data is described in the [Plaid End User Privacy Policy](https://plaid.com/legal/#end-user-privacy-policy).

## How we use information
- To provide the Service: syncing accounts, categorizing transactions and sending the alerts you turn on.
- To keep your account secure, for example detecting suspicious sign-ins.
- To meet legal obligations.

We do not use your financial data for advertising, profiling, or training machine-learning models.

## Notifications
Budget alerts, bill reminders and unusual-spending alerts are calculated **on your device** and delivered as local notifications. You can turn each type off in Settings, and you can hide amounts so they never appear on your lock screen.

## Sharing
We share information only:
- With **Plaid**, to provide bank connections.
- With **service providers** that host our infrastructure ([Hosting Provider]), under contracts that limit their use of the data.
- When **required by law**, or to protect the rights, safety and security of our users or the public.
- In a **business transfer** (such as a merger), subject to this policy.

We do not sell or "share" personal information as those terms are defined under California law.

## Security
- All network traffic uses HTTPS (TLS 1.2 or later).
- Bank access tokens and 2FA secrets are encrypted at rest with AES-256-GCM.
- Sessions use short-lived access tokens and rotating refresh tokens stored in the iOS Keychain.
- Optional App Lock, a privacy screen in the app switcher, and a "Hide amounts" mode.

No system is perfectly secure. If you believe your account has been compromised, contact us right away.

## Retention and deletion
- **On-device data** stays until you delete it (Settings › Data › Erase all data) or delete the app.
- **Account data** is kept while your account is active. When you delete your account (Settings › Account › Delete account), we revoke all bank connections with Plaid and delete your account records immediately. Backups are purged within [30] days.

## Your rights
Depending on where you live, you may have the right to access, correct, export, or delete your personal information, and to object to or restrict certain processing. You can:
- **Export** your on-device data as CSV or JSON, and download the data our server holds, from Settings › Data.
- **Delete** your account in the app.
- Contact us at [privacy@yourdomain.com] for any other request. We will not discriminate against you for exercising your rights.

If you are in the EEA or UK, our legal bases are performance of a contract (providing the Service), legitimate interests (security), and consent (notifications). You may complain to your local data protection authority.

## Children
The Service is not directed to children under 13 (or the minimum age in your country), and you must be at least 18 or the age of majority to connect a financial account.

## International transfers
Our servers are located in [Country/Region]. Where data is transferred internationally, we use appropriate safeguards such as Standard Contractual Clauses.

## Changes
We will notify you in the app before material changes take effect.

## Contact
[Company Name]
[Postal Address]
[privacy@yourdomain.com]
