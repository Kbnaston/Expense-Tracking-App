import Foundation

/// Ready-made answers to common questions about Pebble, and a simple keyword search over them.
/// Everything is written in and runs on the iPhone; nothing is sent anywhere.
struct HelpArticle: Identifiable, Hashable {
    enum Topic: String, CaseIterable, Identifiable {
        case gettingStarted = "Getting started"
        case spending = "Safe to spend & budgets"
        case saving = "Saving & goals"
        case bills = "Bills & subscriptions"
        case accounts = "Accounts & transactions"
        case applePay = "Apple Pay"
        case insights = "Insights"
        case alerts = "Alerts"
        case privacy = "Privacy & security"
        case data = "Your data"
        case plus = "Pebble Plus"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .gettingStarted: "sparkles"
            case .spending: "gauge.with.needle"
            case .saving: "target"
            case .bills: "calendar.badge.clock"
            case .accounts: "building.columns"
            case .applePay: "wave.3.right"
            case .insights: "chart.bar.xaxis"
            case .alerts: "bell.badge"
            case .privacy: "lock.shield"
            case .data: "square.and.arrow.up.on.square"
            case .plus: "star.circle"
            }
        }
    }

    let id: String
    let topic: Topic
    let question: String
    let answer: String
    /// Extra words people might search with that aren't in the question.
    var keywords: [String] = []

    // MARK: Search

    /// Articles that match every word typed, best match first.
    /// A word in the question counts most, then a keyword, then the answer or topic.
    static func search(_ query: String, in articles: [HelpArticle] = all) -> [HelpArticle] {
        let words = normalize(query).split(separator: " ").map(String.init).filter { !stopWords.contains($0) }
        guard !words.isEmpty else { return [] }

        let scored: [(HelpArticle, Int)] = articles.compactMap { article in
            let question = normalize(article.question)
            let keywords = normalize(article.keywords.joined(separator: " "))
            let rest = normalize(article.answer + " " + article.topic.rawValue)
            var total = 0
            for word in words {
                let score = matchScore(word, question) * 6 + matchScore(word, keywords) * 4 + matchScore(word, rest)
                guard score > 0 else { return nil }
                total += score
            }
            return (article, total)
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// 2 for a whole word, 1 for the start of a word (so "subscr" finds "subscriptions"), 0 otherwise.
    private static func matchScore(_ word: String, _ text: String) -> Int {
        let padded = " \(text) "
        if padded.contains(" \(word) ") { return 2 }
        if padded.contains(" \(word)") { return 1 }
        // Simple plurals: "bill" finds "bills" above, and "bills" finds "bill" here.
        if word.count > 3, word.hasSuffix("s"), padded.contains(" \(word.dropLast()) ") { return 2 }
        return 0
    }

    static func normalize(_ text: String) -> String {
        let folded = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        let spaced = folded.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(spaced).split(separator: " ").joined(separator: " ")
    }

    private static let stopWords: Set<String> = [
        "a", "an", "the", "i", "my", "me", "is", "are", "do", "does", "can", "how", "what", "why", "to", "of",
        "in", "on", "for", "it", "and", "or", "with", "pebble", "app", "be", "when", "where", "which", "should",
    ]

    // MARK: Content

    /// Shown first, before the user searches.
    static let popularIDs = ["safe-to-spend", "savings-plan", "apple-pay-in-app", "autopay", "budget-not-changing", "add-transaction"]

    static var popular: [HelpArticle] { popularIDs.compactMap { id in all.first { $0.id == id } } }

    static let all: [HelpArticle] = [
        // Getting started
        .init(id: "first-steps", topic: .gettingStarted,
              question: "Where do I start?",
              answer: "1. Add your bank accounts in the Accounts tab with their current balances.\n2. Add your take-home pay and set monthly budgets in Plan › Budgets, or let the savings coach set them for you (Goals › Help me save).\n3. Add your bills in Plan › Bills so you're reminded before they're due.\n4. Log spending with the + button.\nHome then shows what's safe to spend today.",
              keywords: ["setup", "set up", "begin", "new", "beginner", "how to use", "tutorial"]),
        .init(id: "sample-data", topic: .gettingStarted,
              question: "Can I try Pebble with example data first?",
              answer: "Yes. Open your avatar on Home › Export & data › Load sample data. It adds example accounts, transactions, bills and goals. They mix in with your own items, so you can erase everything later from the same screen.",
              keywords: ["demo", "example", "test", "explore"]),
        .init(id: "need-account", topic: .gettingStarted,
              question: "Do I need to sign up?",
              answer: "No. There's no account or sign-in. Pebble works entirely on this iPhone, and everything you add stays here.",
              keywords: ["account", "login", "log in", "register", "sign in", "signup"]),
        .init(id: "find-settings", topic: .gettingStarted,
              question: "Where are the settings?",
              answer: "Tap your avatar at the top of Home. That's where you'll find privacy and security, appearance and theme colour, alerts, currency, export and help.",
              keywords: ["preferences", "options", "avatar", "profile"]),

        // Safe to spend & budgets
        .init(id: "safe-to-spend", topic: .spending,
              question: "How is \"Safe to spend today\" worked out?",
              answer: "Pebble takes what's left in your everyday budgets (groceries, dining, transport and so on) and spreads it over the days left in the month. Rent, bills and other fixed costs are kept separate so they don't eat into it. Spend less today and tomorrow's number goes up; spend more and it goes down.",
              keywords: ["daily", "today", "hero", "home", "number", "calculate", "calculated", "left"]),
        .init(id: "on-track", topic: .spending,
              question: "What do \"On track\" and \"Spending fast\" mean?",
              answer: "Pebble compares how much of your everyday budget you've used with how much of the month has passed. \"Spending fast\" means you're ahead of that pace; \"Over budget\" means you've spent more than the budget. Fixed costs like rent are left out, so paying rent on the 1st doesn't set it off.",
              keywords: ["pace", "warning", "badge", "over budget", "fast", "too fast"]),
        .init(id: "set-budgets", topic: .spending,
              question: "How do I set a budget?",
              answer: "Go to Plan › Budgets and tap a category to set its monthly limit. Not sure what to pick? Pebble can suggest a limit from your last three months of spending, or the savings coach can set every budget for you.",
              keywords: ["limit", "category", "monthly", "create budget"]),
        .init(id: "budget-not-changing", topic: .spending,
              question: "Why didn't my budgets change after making a savings plan?",
              answer: "On the savings coach's last step, keep \"Adjust my budgets for me\" switched on and tap Start. Pebble then shows your new monthly and daily limits for each category in Plan › Budgets, and the \"Your month\" card shows how your pay splits between saving, spending and what's left. If budgets can't be set, the coach explains why, usually because your take-home pay is missing.",
              keywords: ["plan", "apply", "coach", "not updating", "didnt change", "budget"]),
        .init(id: "take-home-pay", topic: .spending,
              question: "Why does Pebble ask for my take-home pay?",
              answer: "It's what lands in your account each month after tax. Pebble uses it to check your budgets and goals fit, and to show how your month adds up on the \"Your month\" card. You can change it any time in Plan › Budgets.",
              keywords: ["salary", "income", "pay", "wage", "your month"]),
        .init(id: "categories", topic: .spending,
              question: "Can I add or change categories?",
              answer: "Yes. In Plan › Budgets, tap Add category to make your own with a name, icon and colour, or tap a category to edit it. Deleting a category leaves its transactions and bills uncategorized.",
              keywords: ["category", "rename", "icon", "colour", "color", "custom"]),

        // Saving & goals
        .init(id: "savings-plan", topic: .saving,
              question: "How does the savings coach work?",
              answer: "The savings coach is part of Pebble Plus. Go to Plan › Goals › Help me save. Tell it what you're saving for, by when, your take-home pay, and which spending is essential, can be cut, or you don't use. It works out how much to save each month and builds a step-by-step plan, then can set your monthly budgets to match.",
              keywords: ["coach", "help me save", "plan", "save money", "saving plan"]),
        .init(id: "goal-progress", topic: .saving,
              question: "How do I add money to a goal?",
              answer: "Open the goal and tap Add money (or Withdraw). This records progress in Pebble only; it doesn't move real money between your bank accounts.",
              keywords: ["deposit", "contribute", "withdraw", "goal", "progress"]),
        .init(id: "plan-doesnt-fit", topic: .saving,
              question: "What if my savings plan doesn't fit my pay?",
              answer: "Pebble tells you when your goals and budgets add up to more than your pay. Lower a budget, mark more spending as \"can cut\", or move the goal's date later. The coach can also suggest a later date that works.",
              keywords: ["too much", "cant afford", "afford", "tight", "not enough"]),

        // Bills
        .init(id: "bill-reminders", topic: .bills,
              question: "How do bill reminders work?",
              answer: "Add a bill in Plan › Bills and choose how many days ahead to be reminded. Reminders arrive at 9:00 AM. You can turn them all off in Alerts & reminders.",
              keywords: ["remind", "reminder", "due", "notification", "notify", "subscription"]),
        .init(id: "autopay", topic: .bills,
              question: "Can Pebble take bills out of my account automatically?",
              answer: "Yes. When adding or editing a bill, choose an account under \"Take it from\". On the due date Pebble records the payment and takes it from that account's balance in the app. It doesn't move real money; it keeps your balances matching what your bank does.",
              keywords: ["auto pay", "automatic", "deduct", "deduction", "direct debit", "giro", "recurring"]),
        .init(id: "mark-paid", topic: .bills,
              question: "How do I mark a bill as paid?",
              answer: "In Plan › Bills, swipe a bill to the right and tap Paid. You can add it as an expense or just mark it paid. Its next due date moves forward automatically.",
              keywords: ["paid", "pay bill", "swipe", "done"]),
        .init(id: "subscriptions-found", topic: .bills,
              question: "How does Pebble find my subscriptions?",
              answer: "It looks for the same amount at the same place repeating regularly in your transactions, and lists them under \"Found in your spending\" in Plan › Bills. Tap Add to track one as a bill, or \"Not a subscription\" to hide it. It also spots price rises and double charges.",
              keywords: ["subscription", "netflix", "spotify", "recurring", "price increase", "charged twice"]),

        // Accounts & transactions
        .init(id: "add-transaction", topic: .accounts,
              question: "How do I add an expense or income?",
              answer: "Tap the + button in the middle of the tab bar. Enter the amount, pick a category and account, and save. Switch the type to Income for pay or money coming in.",
              keywords: ["log", "record", "expense", "income", "quick add", "plus", "spending"]),
        .init(id: "edit-transaction", topic: .accounts,
              question: "How do I edit or delete a transaction?",
              answer: "Tap a transaction to edit it. To delete, swipe it to the left and tap Delete. The account's balance updates either way.",
              keywords: ["change", "remove", "delete", "mistake", "wrong"]),
        .init(id: "exclude", topic: .accounts,
              question: "Can I keep a transaction out of my budgets?",
              answer: "Yes. Open the transaction and mark it Excluded. It stays in your history but doesn't count toward budgets or totals. Handy for refunds you're owed or money moved between your own accounts.",
              keywords: ["exclude", "ignore", "transfer", "refund", "not count"]),
        .init(id: "accounts-balances", topic: .accounts,
              question: "How do account balances stay up to date?",
              answer: "Add each account with its current balance. Every expense, income and autopay bill you record against it updates the balance. Pebble doesn't log in to your bank, so if they drift apart, edit the account and set the correct balance.",
              keywords: ["balance", "wrong balance", "bank", "sync", "connect", "update"]),
        .init(id: "main-account", topic: .accounts,
              question: "What is the main account?",
              answer: "It's the account Pebble uses by default for new transactions. Open an account and tap Set as main account to change it.",
              keywords: ["default", "main"]),
        .init(id: "find-transaction", topic: .accounts,
              question: "How do I find an old transaction?",
              answer: "Open All transactions from Home. They're grouped by month; use Jump to month, or the filter button to show one category or type.",
              keywords: ["search", "filter", "history", "past", "month"]),

        // Apple Pay
        .init(id: "apple-pay-setup", topic: .applePay,
              question: "How do I make Pebble add Apple Pay purchases automatically?",
              answer: "Auto-add is part of Pebble Plus. Open your avatar › Auto-add Apple Pay, tap Add to Shortcuts, then Add Shortcut. Open the new Pebble: Apple Pay shortcut and turn on the switch at the top. From then on, each time you tap your iPhone or Apple Watch to pay in a shop, Pebble adds the purchase with the amount, shop and a category.",
              keywords: ["auto add", "auto log", "automatic", "shortcut", "shortcuts", "wallet", "tap to pay", "setup"]),
        .init(id: "apple-pay-in-app", topic: .applePay,
              question: "Why wasn't my Apple Pay payment in an app or website added?",
              answer: "iPhone only tells Shortcuts about Apple Pay when you tap to pay at a card reader in a shop. Paying with Apple Pay inside another app (like a taxi, food delivery or shopping app) or on a website doesn't trigger it, so Pebble never hears about it. Add those with the + button. This is a limit of iOS, not a setting you can change.",
              keywords: ["in app", "online", "website", "taxi", "tada", "grab", "gojek", "uber", "delivery", "missing", "not added", "not logged", "didnt log"]),
        .init(id: "apple-pay-missed", topic: .applePay,
              question: "I tapped to pay in a shop but nothing was added. Why?",
              answer: "Check that: Pebble Plus is active; the Pebble: Apple Pay shortcut's switch is on in Shortcuts; Auto-add purchases is on in Pebble; the card isn't turned off under Your cards; Wallet can send notifications (Settings › Notifications › Wallet) and use mobile data. Some banks send the payment to Wallet late, which can make the automation miss it. In that case add it with the + button.",
              keywords: ["not working", "missing", "not added", "nothing happened", "tap", "shop", "store"]),
        .init(id: "apple-pay-two-alerts", topic: .applePay,
              question: "Why do I get a Shortcuts notification as well as Pebble's?",
              answer: "That banner comes from Shortcuts, not Pebble. Open Shortcuts, go to the Automation tab, tap the Pebble automation and turn off Notify When Run. After that you only get Pebble's notification with the amount, category and account.",
              keywords: ["shortcuts notification", "two notifications", "double", "pop up", "popup", "banner", "running your automation", "too many notifications", "notify when run"]),
        .init(id: "apple-pay-cards", topic: .applePay,
              question: "Can I choose which cards and accounts are used?",
              answer: "Yes. Each card appears under Your cards in Auto-add Apple Pay after you first pay with it. Turn a card off to ignore its payments, or pick the account its payments go to. Best match picks the account by the card's name or last digits, or uses your main account.",
              keywords: ["card", "cards", "account", "credit card", "debit card", "which account"]),
        .init(id: "apple-pay-category", topic: .applePay,
              question: "How does Pebble pick a category for Apple Pay purchases?",
              answer: "It recognises common shops and words (like a cafe or supermarket) and learns from you: change a purchase's category once and that shop's next purchase follows.",
              keywords: ["category", "wrong category", "learn", "categorise", "categorize"]),
        .init(id: "apple-pay-off", topic: .applePay,
              question: "How do I stop Apple Pay purchases being added?",
              answer: "Turn off Auto-add purchases in Auto-add Apple Pay and Pebble ignores them. To remove it completely, open Shortcuts, press and hold Pebble: Apple Pay and tap Delete.",
              keywords: ["turn off", "disable", "stop", "remove", "pause"]),
        .init(id: "apple-pay-privacy", topic: .applePay,
              question: "Does auto-add connect to my bank?",
              answer: "No. There's no bank login and no server. Wallet passes the amount, shop and card name to Pebble on your iPhone, and nothing leaves the phone.",
              keywords: ["bank", "login", "privacy", "safe", "secure"]),

        // Insights
        .init(id: "insights", topic: .insights,
              question: "What's in the Insights tab?",
              answer: "Your month in review (spending, saving, budgets kept), a spending calendar that shades each day by how much you spent and marks no-spend days, spending by category over six months, your habits, and money-saving tips.",
              keywords: ["review", "report", "chart", "stats", "habits"]),
        .init(id: "calendar", topic: .insights,
              question: "What does the spending calendar show?",
              answer: "Each day is shaded by how much you spent: darker means more. Days with no spending are marked as no-spend days. Tap a day to see what you spent.",
              keywords: ["heat map", "heatmap", "no spend", "streak", "day"]),
        .init(id: "tips", topic: .insights,
              question: "Where do the money-saving tips come from?",
              answer: "They're worked out on your iPhone from your budgets, bills and spending, such as a budget running low or a subscription you could cancel. Tap Hide this tip to dismiss one. They're estimates, not financial advice.",
              keywords: ["tip", "advice", "suggestion", "hide"]),

        // Alerts
        .init(id: "alerts-list", topic: .alerts,
              question: "What notifications can Pebble send?",
              answer: "Budget alerts when you reach a set percentage of a budget or go over it, unusual spending when you log 3 or more purchases within 10 minutes or 8 or more in a day, bill and subscription reminders, and a notice when money is taken out automatically. Turn each on or off in Alerts & reminders.",
              keywords: ["notification", "notifications", "alert", "push"]),
        .init(id: "deduction-alert", topic: .alerts,
              question: "Can I get told when money is taken out automatically?",
              answer: "Yes. Turn on \"Money taken out automatically\" in Alerts & reminders. You'll get a notification with the amount and the account's new balance whenever an autopay bill is taken out or an Apple Pay purchase is added automatically.",
              keywords: ["deduct", "deduction", "autopay", "taken out", "withdrawn"]),
        .init(id: "no-notifications", topic: .alerts,
              question: "Why am I not getting notifications?",
              answer: "Open Alerts & reminders. If it says notifications are turned off, tap Open iPhone Settings and allow them for Pebble. Also check the alert you want is switched on, and that Focus or Do Not Disturb isn't hiding them.",
              keywords: ["not working", "missing", "no alerts", "notifications off"]),

        // Privacy
        .init(id: "data-private", topic: .privacy,
              question: "Where is my financial data stored?",
              answer: "Only on this iPhone. There's no account and nothing is uploaded. Pebble has no ads and no tracking, and doesn't log in to your bank. To keep a copy elsewhere, export a backup from Export & data.",
              keywords: ["private", "privacy", "safe", "secure", "cloud", "server", "share"]),
        .init(id: "face-id", topic: .privacy,
              question: "Can I lock Pebble with Face ID?",
              answer: "Yes. In Privacy & security, turn on Lock with Face ID (or Touch ID) and choose how soon it locks after you leave. Your iPhone needs a passcode set.",
              keywords: ["lock", "face id", "touch id", "passcode", "biometric"]),
        .init(id: "hide-amounts", topic: .privacy,
              question: "Can I hide my balances when others are around?",
              answer: "Turn on Hide amounts in Privacy & security to show •••• instead of numbers, including in notifications. Hide in app switcher covers Pebble when you switch apps.",
              keywords: ["hide", "privacy", "blur", "shoulder", "app switcher"]),

        // Pebble Plus
        .init(id: "plus-what", topic: .plus,
              question: "What do I get with Pebble Plus?",
              answer: "Apple Pay auto-add, the savings coach, full insights (month and year reviews, your habits and the spending calendar), unlimited goals and every theme colour. Open your avatar › Get Pebble Plus to see the plans.",
              keywords: ["premium", "pro", "upgrade", "subscription", "paid", "features", "unlock"]),
        .init(id: "plus-free", topic: .plus,
              question: "What stays free?",
              answer: "Everything you need to budget day to day: safe to spend, quick add, accounts, budgets, bills and reminders, alerts, export, Face ID lock and up to \(PlusRules.freeGoalLimit) savings goals. There are no ads.",
              keywords: ["free", "cost", "without paying", "ads"]),
        .init(id: "plus-price", topic: .plus,
              question: "How much is Pebble Plus, and how do I cancel?",
              answer: "The Pebble Plus screen shows the prices in your currency: monthly, yearly (with a free trial) or a one-off Lifetime payment. Monthly and yearly renew automatically until you cancel. To cancel, open your avatar › Manage subscription, or iPhone Settings › Apple Account › Subscriptions, at least 24 hours before it renews.",
              keywords: ["price", "cost", "cancel", "unsubscribe", "refund", "trial", "renew", "lifetime"]),
        .init(id: "plus-restore", topic: .plus,
              question: "I paid for Pebble Plus but it isn't unlocked. What do I do?",
              answer: "Open your avatar › Pebble Plus › Restore purchases, signed in with the same Apple Account you paid with. This also unlocks Plus on a new iPhone. If a family member approves purchases for you (Ask to Buy), Plus unlocks once they approve.",
              keywords: ["restore", "new phone", "not working", "bought", "paid", "missing", "locked"]),
        .init(id: "plus-ends", topic: .plus,
              question: "What happens if my Pebble Plus ends?",
              answer: "Nothing is deleted. Your goals, plans and history stay, but you can't add more than \(PlusRules.freeGoalLimit) goals, Apple Pay purchases stop being added automatically, the full insights and savings coach lock again, and the colour goes back to Pebble gold.",
              keywords: ["expire", "expired", "cancelled", "lapse", "stop paying", "downgrade"]),

        // Data
        .init(id: "export", topic: .data,
              question: "Can I export my transactions?",
              answer: "Yes. Open Export & data and choose Export transactions (CSV) to open in Numbers, Excel or Google Sheets, or Export full backup (JSON) for everything.",
              keywords: ["csv", "excel", "spreadsheet", "backup", "download", "data", "save", "share"]),
        .init(id: "currency", topic: .data,
              question: "How do I change the currency?",
              answer: "Open your avatar › Currency and pick yours. Amounts are shown in that currency; Pebble doesn't convert existing amounts.",
              keywords: ["sgd", "usd", "dollar", "money format"]),
        .init(id: "theme", topic: .data,
              question: "Can I change the colours or use dark mode?",
              answer: "Yes. Under Preferences, choose Appearance (System, Light or Dark) and a Theme colour. The whole app changes straight away.",
              keywords: ["dark mode", "colour", "color", "theme", "appearance", "light"]),
        .init(id: "erase", topic: .data,
              question: "How do I delete all my data?",
              answer: "Open Export & data › Erase all data on this iPhone. This can't be undone, so export a backup first.",
              keywords: ["delete", "erase", "reset", "start over", "remove"]),
    ]
}
