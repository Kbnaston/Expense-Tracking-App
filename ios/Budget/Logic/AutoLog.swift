import Foundation

/// Pure helpers for turning an Apple Pay payment (from a Shortcuts Wallet automation)
/// into a transaction: reading the amount, guessing the category and the account,
/// and spotting the same payment arriving twice. Everything runs on the iPhone.
enum AutoLog {
    // MARK: Amount

    /// Reads amounts the way Shortcuts passes them as text: "12.5", "$12.50", "SGD 1,234.56",
    /// "1.234,56 €". Returns nil when there's no positive amount.
    static func parseAmount(_ text: String) -> Decimal? {
        let kept = text.filter { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
        guard kept.contains(where: \.isNumber) else { return nil }

        let lastDot = kept.lastIndex(of: "."), lastComma = kept.lastIndex(of: ",")
        var decimalSeparator: Character?
        if let lastDot, let lastComma {
            decimalSeparator = lastDot > lastComma ? "." : ","
        } else if let only = lastDot ?? lastComma {
            // One kind of separator: it's a decimal point if it appears once and has 1–2 digits after it.
            let separator = kept[only]
            let digitsAfter = kept.distance(from: kept.index(after: only), to: kept.endIndex)
            if kept.filter({ $0 == separator }).count == 1, (1...2).contains(digitsAfter) {
                decimalSeparator = separator
            }
        }

        var normalized = ""
        for character in kept {
            if character.isNumber { normalized.append(character) }
            else if character == decimalSeparator { normalized.append(".") }
        }
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return value.rounded(scale: 2)
    }

    // MARK: Merchant

    /// Trims and tidies the merchant name Wallet gives us.
    static func cleanMerchant(_ text: String?) -> String {
        let words = (text ?? "").split(whereSeparator: \.isWhitespace)
        return String(words.joined(separator: " ").prefix(120))
    }

    /// Lowercased words only, used to compare merchant names: "McDonald's #123" → "mcdonald s 123".
    static func matchKey(_ merchant: String) -> String {
        let lowered = merchant.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let spaced = lowered.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(spaced).split(separator: " ").joined(separator: " ")
    }

    /// Store-number noise like "#123" or "0042" is dropped so branches of the same shop match.
    static func merchantKey(_ merchant: String) -> String {
        matchKey(merchant).split(separator: " ").filter { !$0.allSatisfy(\.isNumber) }.joined(separator: " ")
    }

    // MARK: Category

    /// Common merchants and words, checked in order, so "Uber Eats" is food before "Uber" is transport.
    static let keywordRules: [(categoryKey: String, keywords: [String])] = [
        ("dining", ["uber eats", "ubereats", "grabfood", "foodpanda", "deliveroo", "doordash", "grubhub", "menulog", "just eat"]),
        ("subscriptions", ["netflix", "spotify", "disney", "hbo", "youtube premium", "apple com bill", "icloud", "prime video",
                           "audible", "patreon", "chatgpt", "openai", "adobe", "microsoft 365", "dropbox"]),
        ("transport", ["uber", "lyft", "grab", "gojek", "bolt", "taxi", "cab", "comfortdelgro", "transit", "metro", "mrt",
                       "bus", "train", "railway", "parking", "toll", "shell", "esso", "caltex", "chevron", "exxon", "bp",
                       "petrol", "fuel", "gas station", "ez link", "simplygo", "oyster", "tfl"]),
        ("groceries", ["supermarket", "grocery", "groceries", "fairprice", "ntuc", "cold storage", "giant", "sheng siong",
                       "walmart", "costco", "kroger", "safeway", "trader joe", "whole foods", "aldi", "lidl", "tesco",
                       "sainsbury", "asda", "woolworths", "coles", "countdown", "market"]),
        ("dining", ["restaurant", "cafe", "coffee", "starbucks", "mcdonald", "kfc", "burger", "subway", "pizza", "domino",
                    "sushi", "bakery", "bistro", "bar", "pub", "grill", "kitchen", "eatery", "food", "foods", "noodle",
                    "chicken", "tea", "boba", "chatime", "koi", "toast", "kopitiam", "hawker", "dunkin", "tim hortons",
                    "chipotle", "taco bell", "wendy", "nando", "pret", "costa", "jollibee"]),
        ("health", ["pharmacy", "chemist", "guardian", "watsons", "boots", "cvs", "walgreens", "clinic", "hospital", "dental",
                    "dentist", "medical", "gym", "fitness", "anytime fitness", "yoga"]),
        ("personal", ["salon", "barber", "hair", "spa", "nail", "nails", "sephora", "beauty", "cosmetics"]),
        ("entertainment", ["cinema", "cinemas", "movie", "movies", "theatre", "theater", "golden village", "shaw", "cathay",
                           "amc", "steam", "playstation", "xbox", "nintendo", "concert", "ticket", "tickets", "bowling", "arcade"]),
        ("travel", ["airline", "airlines", "airways", "air asia", "airasia", "scoot", "jetstar", "hotel", "hotels", "airbnb",
                    "booking com", "agoda", "expedia", "hostel", "resort"]),
        ("utilities", ["electric", "electricity", "water", "power", "energy", "sp group", "singtel", "starhub", "m1",
                       "verizon", "at t", "t mobile", "vodafone", "telstra", "optus", "internet", "broadband", "mobile"]),
        ("education", ["school", "university", "college", "tuition", "course", "udemy", "coursera", "bookstore", "books", "popular"]),
        ("pets", ["pet", "pets", "petco", "petsmart", "vet", "veterinary"]),
        ("shopping", ["amazon", "shopee", "lazada", "taobao", "ebay", "etsy", "uniqlo", "zara", "h m", "ikea", "target",
                      "best buy", "apple store", "challenger", "decathlon", "daiso", "muji", "mall", "store", "shop", "boutique"]),
    ]

    /// The built-in category key whose keywords appear as whole words in the merchant name.
    static func keywordCategoryKey(for merchant: String) -> String? {
        let padded = " \(matchKey(merchant)) "
        guard padded.count > 2 else { return nil }
        for rule in keywordRules where rule.keywords.contains(where: { padded.contains(" \($0) ") }) {
            return rule.categoryKey
        }
        return nil
    }

    /// A past transaction, reduced to what's needed to learn categories.
    struct Past {
        let merchant: String
        let categoryID: UUID?
        let userCategorized: Bool
        let date: Date
    }

    /// The category this merchant was last given, preferring ones the user picked themselves.
    /// This is how Pebble learns: change the category once and the next payment follows.
    static func learnedCategory(for merchant: String, history: [Past]) -> UUID? {
        let key = merchantKey(merchant)
        guard !key.isEmpty else { return nil }
        let matches = history
            .filter { $0.categoryID != nil && merchantKey($0.merchant) == key }
            .sorted { $0.date > $1.date }
        return (matches.first(where: \.userCategorized) ?? matches.first)?.categoryID
    }

    // MARK: Account

    struct AccountInfo {
        let id: UUID
        let name: String
        let institution: String?
        let mask: String?
    }

    /// Finds the account that matches the Wallet card's name ("DBS Visa ••1234", "Apple Card"),
    /// by its last digits first, then by name. Returns nil when nothing or more than one account fits.
    static func matchAccount(card: String?, accounts: [AccountInfo]) -> UUID? {
        guard let card, !card.isEmpty else { return nil }
        let cardKey = " \(matchKey(card)) "
        let digits = card.filter(\.isNumber)

        let byMask = accounts.filter { account in
            guard let mask = account.mask?.filter(\.isNumber), mask.count >= 3 else { return false }
            return digits.hasSuffix(mask) || digits.contains(mask)
        }
        if byMask.count == 1 { return byMask[0].id }

        let byName = accounts.filter { account in
            let name = matchKey(account.name)
            if name.count >= 3, cardKey.contains(" \(name) ") { return true }
            let cardName = matchKey(card)
            return cardName.count >= 3 && " \(name) ".contains(" \(cardName) ")
        }
        if byName.count == 1 { return byName[0].id }

        // Last resort: the bank's name, if only one account is with that bank.
        let byInstitution = accounts.filter { account in
            guard let institution = account.institution.map(matchKey), institution.count >= 3 else { return false }
            return cardKey.contains(" \(institution) ")
        }
        return byInstitution.count == 1 ? byInstitution[0].id : nil
    }

    // MARK: Duplicates

    /// Automations can fire twice for one tap. Same amount at the same shop within two minutes counts as one.
    static func isDuplicate(amount: Decimal, merchant: String, at date: Date,
                            recent: [(amount: Decimal, merchant: String, date: Date)]) -> Bool {
        let key = merchantKey(merchant)
        return recent.contains { other in
            other.amount == amount && merchantKey(other.merchant) == key && abs(other.date.timeIntervalSince(date)) < 120
        }
    }
}

private extension Decimal {
    func rounded(scale: Int) -> Decimal {
        var value = self, result = Decimal()
        NSDecimalRound(&result, &value, scale, .plain)
        return result
    }
}
