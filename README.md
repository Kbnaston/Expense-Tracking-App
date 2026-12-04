<p align="center"><img src="ios/Budget/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="120" alt="Pebble app icon" style="border-radius: 26px"></p>

<h1 align="center">Pebble</h1>
<p align="center"><em>Little habits, lasting wealth</em></p>

Pebble is a native **SwiftUI** budgeting and expense-tracking app for iPhone, with an optional Node.js backend for accounts, Sign in with Google and two-factor authentication.

![Platform](https://img.shields.io/badge/platform-iOS%2017%2B-blue)
![Swift](https://img.shields.io/badge/SwiftUI-SwiftData-orange)
![Backend](https://img.shields.io/badge/backend-Node%2022%20%2B%20TypeScript-green)

The app is **local-first**. Your budgets, transactions, bills and goals are stored on your iPhone with SwiftData. Pebble never connects to your bank: you add your accounts and transactions yourself, or let a Shortcuts automation add every Apple Pay payment for you, on the device. An online account is optional, and the server never sees your transactions.

---

## The app at a glance

A clean, minimal design in light and dark mode. Pick your theme colour in You › Preferences: Coral (default), Ocean, Teal, Sage, Lavender or Rose.

| Tab | What's there |
|---|---|
| **Home** | A **Safe to spend today** card up top (everyday budget left over the days remaining, an on-track pill, and In accounts / Spent / Income tiles), then your accounts as coloured cards, the most urgent budget alert, your savings plan, spending by category, upcoming bills and recent transactions. Settings open from the avatar. |
| **Accounts** | Your total balance, every account, and **All transactions** with search and filters. Tap an account to see its balance, money in and out this month and all its transactions, to edit it, or to add a transaction to it. |
| **+** | Quick Add: type the amount with the iPhone keyboard, tap a category (most-used first), optionally choose which account to pay from or add to, and tap Add. Date and description are one tap away. |
| **Plan** | Budgets, Bills and Goals in one place, switched with a toggle at the top. |
| **You** (avatar on Home) | Sign in, two-factor, Face ID lock, appearance (System, Light or Dark), alerts, **Auto-add Apple Pay** (a ready-made Shortcuts automation, added in two taps, that logs each Apple Pay payment with its shop and a learned category. A **Your cards** list lets you switch cards off and pick the account each card pays from, and a master switch turns auto-add off), currency, export and legal. |

---

## Features

| Area | What's included |
|---|---|
| **Insights** | Worked out on the iPhone from what you've entered; nothing leaves the device. **Month in review**: last month's spending, change from the month before, top categories, money saved, budgets kept, no-spend days and most-visited place, plus a year recap in December and January. **Your habits**: a spending calendar (darker days mean more spending, tap a day to see its purchases, no-spend days and streaks) and Little habits (what purchases under $10 add up to over a year, your regular places, and weekday vs weekend spending). **Savings plan**: opens the savings coach (see Savings goals). The plan can be shown on Home with this month's target, the next step and an "Add money" button. **Ways to save**: simple cost-cutting tips, such as a daily amount when a budget is running low, a warning when spending is ahead of income, categories to bring back to normal, and subscriptions worth reviewing. Any tip can be hidden with ×, for example a subscription you still use. |
| **Transactions by month** | **All transactions** is grouped by month, each with a card showing what went out and came in, and a calendar button jumps to any month. Tap **Spent** or **Income** on Home to see that month's transactions, with ‹ › arrows to move between months. Account pages, category pages and Insights' Month in review also have month arrows. |
| **Spending by category** | A pie chart of the month's expenses on Home, and a full breakdown page where you can tap a slice, see each category's share, and switch months. |
| **Accounts & balances** | Each account has its own **colour** and a badge with the bank's initials; the coloured card at the top of Home takes the colour of the account on show. Set a **main account**: it's tagged "Main", shown first on Home and picked automatically in Quick Add. Each account's balance updates as you add, edit or delete transactions for it. |
| **Budgets & categories** | A **Your month** card shows how your take-home pay splits between saving for goals, budgeted spending and what's not yet planned. 23 built-in categories (18 for spending, such as Food & Drinks, Groceries, Transport, Education and Pets, and 5 for income) with editable names, icons and colors, monthly limits, progress bars that turn amber near the limit and red when over, an "on pace" indicator, a 6-month trend chart and a month switcher. |
| **Alerts & bill reminders** | Notifications when a category nears or goes over its limit (fixed costs like rent and bills are left out), rapid-purchase alerts, bill and subscription reminders 0–7 days ahead, and "mark paid" that rolls the due date forward. Autopay bills can be taken out of a chosen account automatically on each due date. |
| **Bills & subscriptions** | Separate monthly totals for bills and for subscriptions; tap a total to see only those, with the yearly cost. Repeating charges found in your spending can be added as subscriptions in one tap, and price rises or double charges are flagged on the bill. |
| **Savings goals** | Goals with a target and deadline, "save $X/month" guidance, progress rings, deposits/withdrawals and a history chart. **Savings coach** (the wand button): a few questions (what you're saving for, how much and by when, what you've already saved, how often and how much you're paid, and for each everyday category whether it's **Essential**, **Can cut** or **Don't use**), then a personal step-by-step plan built from your own spending: which account to use, how much to move each payday, a monthly limit and a practical tip for each category you picked, subscriptions to review, what to do if the goal is a stretch, and monthly milestones. The plan is saved on the goal as a checklist with an on-track check, and the next step shows on Home. **Adjust my budgets for me** fits the new goal, every other dated goal and your bills into what you usually earn, then sets a monthly limit for each everyday category and shows how much you can spend a day. Extras are trimmed before essentials like groceries and transport, and if even the essentials don't fit, Pebble suggests a later date instead of setting budgets you can't live on. |
| **Security & privacy** | Email and password or **Sign in with Google**, Face ID / Touch ID App Lock, privacy screen in the app switcher, "Hide amounts" mode, optional 2FA, Keychain-stored sessions, CSV/JSON export, erase-all and in-app account deletion. |
| **Legal** | In-app Privacy Policy, Terms of Service, Financial Disclaimer, open-source licenses and a privacy manifest. |

---

## Project structure

```
├── ios/                     SwiftUI app
│   ├── Budget.xcodeproj     Open this in Xcode (the project and target keep the name Budget)
│   ├── Budget/              App source, assets, legal docs
│   │   ├── App/             App entry point and root view
│   │   ├── Features/        One folder per screen (Home, Accounts, Transactions, Insights, Budgets, Bills, Goals…)
│   │   ├── Models/          SwiftData models
│   │   ├── Logic/           Pure, unit-tested logic (budgets, bills, goals, account balances, insights)
│   │   ├── Design/          Theme (colors, cards) and shared components
│   │   ├── Services/        API client, sign-in, notifications, security
│   │   └── Resources/       Assets, legal markdown, privacy manifest
│   ├── BudgetTests/         Unit tests
│   ├── Support/             Info.plist and entitlements
│   └── project.yml          Optional XcodeGen spec (not required)
├── backend/                 Node 22 + TypeScript API (auth, Google sign-in, 2FA)
│   ├── src/
│   └── test/                Automated tests (vitest)
├── SECURITY.md              Security design and how to report issues
└── LICENSE
```

---

## Getting started

### Requirements
- A Mac with **Xcode 16 or newer**
- An Apple ID (a free one works for running on your own iPhone)
- An iPhone on iOS 17 or later, or the iOS Simulator

### 1. Run in the Simulator

```bash
git clone https://github.com/Kbnaston/Pebble-Expense-Tracker.git
cd Pebble-Expense-Tracker/ios
open Budget.xcodeproj
```

1. Wait for Xcode to download the Google Sign-In package (first open only).
2. Pick an iPhone simulator from the device menu at the top and press **⌘R**.
3. On the last onboarding screen, tap **Explore with sample data** to see every screen filled in.
4. Press **⌘U** to run the unit tests.

### 2. Run on your iPhone

1. In Xcode, click the blue **Budget** project in the sidebar → **Budget** target → **Signing & Capabilities**.
2. Open the **Team** dropdown → **Add an Account…** and sign in with your Apple ID, then select your team.
3. If you forked this repo, change the **Bundle Identifier** to something unique (e.g. `com.yourname.budget`).
4. Plug in your iPhone, tap **Trust**, and turn on **Settings → Privacy & Security → Developer Mode**.
5. Select your iPhone in Xcode's device menu and press **⌘R**.
6. If the phone says "Untrusted Developer", go to **Settings → General → VPN & Device Management**, tap your Apple ID and choose **Trust**.

> **Free Apple ID note:** apps installed this way expire after 7 days. Plug the phone in and press ⌘R again to reinstall.

### 3. Run the backend (optional, for sign-in)

1. Install and configure:

```bash
cd backend
npm install
cp .env.example .env
```

2. Fill in `.env`. Generate `JWT_SECRET` and `ENCRYPTION_KEY` separately with `openssl rand -hex 32`.
3. Test and start the server:

```bash
npm test
npm run dev
```

4. In the Simulator the Debug build already points at `http://localhost:8080`. In the app go to **You → Sign in or create an account**.

> **On a real iPhone** the phone can't reach `localhost`. Expose the server over HTTPS (for example with ngrok or Cloudflare Tunnel) and set the `API_BASE_URL` build setting for Debug on the Budget target in Xcode.

### 4. Turn on Sign in with Google (optional)

1. In the [Google Cloud Console](https://console.cloud.google.com/apis/credentials), create a project, set up the **OAuth consent screen**, then **Create credentials → OAuth client ID → iOS** with your app's bundle ID (`com.kynastonbustan.budget`).
2. In Xcode, on the **Budget** target → **Build Settings**, set:
   - `GOOGLE_CLIENT_ID` to the client ID (`1234-abc.apps.googleusercontent.com`)
   - `GOOGLE_REVERSED_CLIENT_ID` to the iOS URL scheme Google shows (`com.googleusercontent.apps.1234-abc`)
3. In `backend/.env`, set `GOOGLE_CLIENT_IDS` to the same client ID and restart the server.

The app sends Google's ID token to `POST /auth/google`, and the server checks its signature against Google's keys. The server then signs in the linked account, links an existing account with the same verified email, or creates a new one. Two-factor still applies. Accounts created with Google have no password, so deleting the account or turning off 2FA asks the user to confirm with Google instead.

---

## Tech stack

**iOS:** SwiftUI, SwiftData, Swift Charts, LocalAuthentication, UserNotifications, Keychain and Google Sign-In. iPhone only, portrait, with Dynamic Type, VoiceOver labels, and light and dark mode.

**Backend:** Express 5, SQLite (better-sqlite3), argon2id password hashing, JWT (jose), TOTP 2FA (otplib), Zod validation, Helmet and rate limiting.

| Endpoint | Purpose |
|---|---|
| `POST /auth/register`, `/auth/login`, `/auth/mfa/verify` | Sign up / sign in (with 2FA step) |
| `POST /auth/google` | Sign in with Google (verifies Google ID token) |
| `POST /auth/refresh`, `/auth/logout`, `/auth/logout-all` | Rotating refresh tokens |
| `POST /auth/mfa/setup`, `/auth/mfa/enable`, `/auth/mfa/disable` | 2FA enrolment and recovery codes |
| `GET /me`, `GET /me/export`, `DELETE /me` | Profile, data export, account deletion |

---

## Roadmap

- [ ] Deploy the backend (`backend/Dockerfile`) behind HTTPS
- [ ] Custom app icon
- [ ] Fill in the `[bracketed]` placeholders in `ios/Budget/Resources/Legal/*.md` and have them reviewed
- [ ] App Store submission

---

## Security

See [SECURITY.md](SECURITY.md) for the security design and how to report a vulnerability. Never commit your real `backend/.env` file; it is already listed in `.gitignore`.

## License

Proprietary, all rights reserved. See [LICENSE](LICENSE). Third-party notices are in `ios/Budget/Resources/Legal/licenses.md`.
