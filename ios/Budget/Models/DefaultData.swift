import Foundation
import SwiftData

enum DefaultData {
    struct CategorySeed {
        let key: String
        let name: String
        let symbol: String
        let colorHex: String
        var isIncome = false
    }

    /// Built-in categories, in display order. Expenses first, with Other last, then income.
    /// Keys never change once shipped: they link a category to its seed across renames and upgrades.
    static let categories: [CategorySeed] = [
        .init(key: "dining", name: "Food & Drinks", symbol: "fork.knife", colorHex: "#FF9F0A"),
        .init(key: "groceries", name: "Groceries", symbol: "cart.fill", colorHex: "#30B158"),
        .init(key: "transport", name: "Transport", symbol: "car.fill", colorHex: "#0A84FF"),
        .init(key: "housing", name: "Housing", symbol: "house.fill", colorHex: "#5E5CE6"),
        .init(key: "utilities", name: "Bills & Utilities", symbol: "bolt.fill", colorHex: "#E6B800"),
        .init(key: "shopping", name: "Shopping", symbol: "bag.fill", colorHex: "#FF375F"),
        .init(key: "entertainment", name: "Entertainment", symbol: "film.fill", colorHex: "#BF5AF2"),
        .init(key: "subscriptions", name: "Subscriptions", symbol: "repeat", colorHex: "#AC8E68"),
        .init(key: "health", name: "Health & Fitness", symbol: "heart.fill", colorHex: "#FF453A"),
        .init(key: "personal", name: "Personal Care", symbol: "sparkles", colorHex: "#FF6FB5"),
        .init(key: "education", name: "Education", symbol: "graduationcap.fill", colorHex: "#118896"),
        .init(key: "family", name: "Family & Kids", symbol: "figure.and.child.holdinghands", colorHex: "#D9822B"),
        .init(key: "pets", name: "Pets", symbol: "pawprint.fill", colorHex: "#8B5E3C"),
        .init(key: "gifts", name: "Gifts & Donations", symbol: "gift.fill", colorHex: "#C2185B"),
        .init(key: "travel", name: "Travel", symbol: "airplane", colorHex: "#32ADE6"),
        .init(key: "insurance", name: "Insurance", symbol: "shield.fill", colorHex: "#5A7D9A"),
        .init(key: "debt", name: "Loans & Debt", symbol: "creditcard.fill", colorHex: "#7D5BA6"),
        .init(key: "other", name: "Other", symbol: "ellipsis.circle.fill", colorHex: "#8E8E93"),
        .init(key: "income", name: "Salary", symbol: "arrow.down.circle.fill", colorHex: "#34C759", isIncome: true),
        .init(key: "sideIncome", name: "Side Income", symbol: "briefcase.fill", colorHex: "#00A88F", isIncome: true),
        .init(key: "investmentIncome", name: "Interest & Dividends", symbol: "chart.line.uptrend.xyaxis", colorHex: "#0F9D58", isIncome: true),
        .init(key: "refunds", name: "Refunds", symbol: "arrow.uturn.backward.circle.fill", colorHex: "#64D2FF", isIncome: true),
        .init(key: "otherIncome", name: "Other Income", symbol: "dollarsign.circle.fill", colorHex: "#7CB342", isIncome: true),
    ]

    /// Default names that changed in version 2. A category still using its old
    /// default name gets the new one; one the user renamed keeps their name.
    private static let renamedDefaults = ["dining": "Dining", "health": "Health", "income": "Income"]

    /// Categories introduced in version 2. Only these are added for existing users, so a
    /// built-in category someone deleted on purpose doesn't come back.
    private static let addedInVersion2: Set = [
        "education", "family", "pets", "gifts", "insurance", "debt",
        "sideIncome", "investmentIncome", "refunds", "otherIncome",
    ]

    /// Categories for costs paid in one go each month (rent, bills, insurance, loans, subscriptions).
    /// Pace-based advice like "slow down" doesn't apply to them.
    static let fixedCostKeys = ["housing", "utilities", "insurance", "debt", "subscriptions"]

    /// Bump when the built-in list changes so existing users receive the new categories once.
    static let categoriesVersion = 2
    private static let versionKey = "defaultCategoriesVersion"

    static let palette = [
        "#5E5CE6", "#30B158", "#FF9F0A", "#0A84FF", "#E6B800", "#FF375F", "#BF5AF2",
        "#AC8E68", "#FF453A", "#FF6FB5", "#32ADE6", "#8E8E93", "#34C759", "#118896",
        "#D9822B", "#8B5E3C", "#C2185B", "#5A7D9A", "#7D5BA6", "#00A88F",
    ]

    static let categorySymbols = [
        "house.fill", "cart.fill", "fork.knife", "cup.and.saucer.fill", "car.fill", "fuelpump.fill", "tram.fill",
        "bolt.fill", "wifi", "phone.fill", "bag.fill", "tshirt.fill", "gift.fill", "film.fill", "gamecontroller.fill",
        "music.note", "repeat", "heart.fill", "cross.case.fill", "pills.fill", "sparkles", "airplane", "bed.double.fill",
        "graduationcap.fill", "book.fill", "pawprint.fill", "figure.and.child.holdinghands", "dumbbell.fill",
        "wrench.and.screwdriver.fill", "shield.fill", "creditcard.fill", "building.columns.fill", "dollarsign.circle.fill",
        "arrow.down.circle.fill", "arrow.uturn.backward.circle.fill", "chart.line.uptrend.xyaxis", "briefcase.fill",
        "ellipsis.circle.fill",
    ]

    static let goalSymbols = [
        "shield.lefthalf.filled", "airplane", "house.fill", "car.fill", "graduationcap.fill", "gift.fill",
        "heart.fill", "laptopcomputer", "beach.umbrella.fill", "ring", "figure.and.child.holdinghands", "star.fill",
    ]

    /// Inserts the built-in categories the first time the app runs, and adds any
    /// newly introduced ones for existing users (once per list version).
    @MainActor
    static func seedIfNeeded(_ context: ModelContext, defaults: UserDefaults = .standard) {
        let existing = (try? context.fetch(FetchDescriptor<BudgetCategory>())) ?? []
        if existing.isEmpty {
            for (index, seed) in categories.enumerated() {
                context.insert(BudgetCategory(
                    name: seed.name, symbol: seed.symbol, colorHex: seed.colorHex,
                    isIncome: seed.isIncome, sortOrder: index, key: seed.key
                ))
            }
        } else if defaults.integer(forKey: versionKey) < categoriesVersion {
            upgrade(existing, context: context)
        } else {
            return
        }
        try? context.save()
        defaults.set(categoriesVersion, forKey: versionKey)
    }

    /// Adds the new built-in categories, applies renamed defaults the user hasn't
    /// customized, and puts everything in the new order. Nothing is deleted.
    @MainActor
    private static func upgrade(_ existing: [BudgetCategory], context: ModelContext) {
        let byKey = Dictionary(existing.compactMap { c in c.key.map { ($0, c) } }, uniquingKeysWith: { first, _ in first })
        for (index, seed) in categories.enumerated() {
            if let category = byKey[seed.key] {
                if let oldName = renamedDefaults[seed.key], category.name == oldName { category.name = seed.name }
                category.sortOrder = index
            } else if addedInVersion2.contains(seed.key) {
                context.insert(BudgetCategory(
                    name: seed.name, symbol: seed.symbol, colorHex: seed.colorHex,
                    isIncome: seed.isIncome, sortOrder: index, key: seed.key
                ))
            }
        }
        // The user's own categories follow the built-in ones, in their existing order.
        let builtInKeys = Set(categories.map(\.key))
        let custom = existing.filter { category in category.key.map { !builtInKeys.contains($0) } ?? true }
        for (offset, category) in custom.sorted(by: { $0.sortOrder < $1.sortOrder }).enumerated() {
            category.sortOrder = categories.count + offset
        }
    }

    @MainActor
    static func categoriesByKey(_ context: ModelContext) -> [String: BudgetCategory] {
        let all = (try? context.fetch(FetchDescriptor<BudgetCategory>())) ?? []
        return Dictionary(all.compactMap { c in c.key.map { ($0, c) } }, uniquingKeysWith: { first, _ in first })
    }
}
