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

    static let categories: [CategorySeed] = [
        .init(key: "housing", name: "Housing", symbol: "house.fill", colorHex: "#5E5CE6"),
        .init(key: "groceries", name: "Groceries", symbol: "cart.fill", colorHex: "#30B158"),
        .init(key: "dining", name: "Dining", symbol: "fork.knife", colorHex: "#FF9F0A"),
        .init(key: "transport", name: "Transport", symbol: "car.fill", colorHex: "#0A84FF"),
        .init(key: "utilities", name: "Bills & Utilities", symbol: "bolt.fill", colorHex: "#E6B800"),
        .init(key: "shopping", name: "Shopping", symbol: "bag.fill", colorHex: "#FF375F"),
        .init(key: "entertainment", name: "Entertainment", symbol: "film.fill", colorHex: "#BF5AF2"),
        .init(key: "subscriptions", name: "Subscriptions", symbol: "repeat", colorHex: "#AC8E68"),
        .init(key: "health", name: "Health", symbol: "heart.fill", colorHex: "#FF453A"),
        .init(key: "personal", name: "Personal Care", symbol: "sparkles", colorHex: "#FF6FB5"),
        .init(key: "travel", name: "Travel", symbol: "airplane", colorHex: "#32ADE6"),
        .init(key: "other", name: "Other", symbol: "ellipsis.circle.fill", colorHex: "#8E8E93"),
        .init(key: "income", name: "Income", symbol: "arrow.down.circle.fill", colorHex: "#34C759", isIncome: true),
    ]

    static let palette = [
        "#5E5CE6", "#30B158", "#FF9F0A", "#0A84FF", "#E6B800", "#FF375F", "#BF5AF2",
        "#AC8E68", "#FF453A", "#FF6FB5", "#32ADE6", "#8E8E93", "#34C759", "#118896",
    ]

    static let categorySymbols = [
        "house.fill", "cart.fill", "fork.knife", "cup.and.saucer.fill", "car.fill", "fuelpump.fill", "tram.fill",
        "bolt.fill", "wifi", "phone.fill", "bag.fill", "tshirt.fill", "gift.fill", "film.fill", "gamecontroller.fill",
        "music.note", "repeat", "heart.fill", "cross.case.fill", "pills.fill", "sparkles", "airplane", "bed.double.fill",
        "graduationcap.fill", "book.fill", "pawprint.fill", "figure.and.child.holdinghands", "dumbbell.fill",
        "wrench.and.screwdriver.fill", "building.columns.fill", "dollarsign.circle.fill", "arrow.down.circle.fill",
        "briefcase.fill", "ellipsis.circle.fill",
    ]

    static let goalSymbols = [
        "shield.lefthalf.filled", "airplane", "house.fill", "car.fill", "graduationcap.fill", "gift.fill",
        "heart.fill", "laptopcomputer", "beach.umbrella.fill", "ring", "figure.and.child.holdinghands", "star.fill",
    ]

    /// Inserts the built-in categories the first time the app runs.
    @MainActor
    static func seedIfNeeded(_ context: ModelContext) {
        let count = (try? context.fetchCount(FetchDescriptor<BudgetCategory>())) ?? 0
        guard count == 0 else { return }
        for (index, seed) in categories.enumerated() {
            context.insert(BudgetCategory(
                name: seed.name, symbol: seed.symbol, colorHex: seed.colorHex,
                isIncome: seed.isIncome, sortOrder: index, key: seed.key
            ))
        }
        try? context.save()
    }

    @MainActor
    static func categoriesByKey(_ context: ModelContext) -> [String: BudgetCategory] {
        let all = (try? context.fetch(FetchDescriptor<BudgetCategory>())) ?? []
        return Dictionary(all.compactMap { c in c.key.map { ($0, c) } }, uniquingKeysWith: { first, _ in first })
    }
}
