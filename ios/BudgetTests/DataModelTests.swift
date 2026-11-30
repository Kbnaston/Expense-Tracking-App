import SwiftData
import XCTest
@testable import Budget

@MainActor
final class DataModelTests: XCTestCase {
    private var container: ModelContainer!
    private var context: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try Persistence.inMemory()
    }

    func testSeedingIsIdempotent() throws {
        DefaultData.seedIfNeeded(context)
        DefaultData.seedIfNeeded(context)
        let count = try context.fetchCount(FetchDescriptor<BudgetCategory>())
        XCTAssertEqual(count, DefaultData.categories.count)
        XCTAssertNotNil(DefaultData.categoriesByKey(context)["groceries"])
    }

    func testDefaultCategoriesIncludeCommonOnes() throws {
        DefaultData.seedIfNeeded(context, defaults: freshDefaults())
        let names = Set(try context.fetch(FetchDescriptor<BudgetCategory>()).map(\.name))
        for name in ["Food & Drinks", "Groceries", "Transport", "Education", "Pets", "Insurance", "Salary", "Refunds"] {
            XCTAssertTrue(names.contains(name), "missing \(name)")
        }
    }

    func testUpgradeAddsNewCategoriesAndKeepsUserChanges() throws {
        // A version 1 install: the user renamed Health, deleted Travel and made their own category.
        let v1: [(String, String, Bool)] = [("dining", "Dining", false), ("health", "Gym & Doctor", false),
                                            ("other", "Other", false), ("income", "Income", true)]
        for (index, (key, name, isIncome)) in v1.enumerated() {
            context.insert(BudgetCategory(name: name, symbol: "star", colorHex: "#000000", isIncome: isIncome, sortOrder: index, key: key))
        }
        let coffee = BudgetCategory(name: "Coffee", symbol: "cup.and.saucer.fill", colorHex: "#000000", sortOrder: 4)
        context.insert(coffee)
        try context.save()

        let defaults = freshDefaults()
        DefaultData.seedIfNeeded(context, defaults: defaults)
        let byKey = DefaultData.categoriesByKey(context)
        XCTAssertEqual(byKey["dining"]?.name, "Food & Drinks")   // untouched default name → renamed
        XCTAssertEqual(byKey["health"]?.name, "Gym & Doctor")    // user's own name is kept
        XCTAssertEqual(byKey["income"]?.name, "Salary")
        XCTAssertNotNil(byKey["pets"])
        XCTAssertNotNil(byKey["refunds"])
        XCTAssertNil(byKey["travel"])                            // deleted on purpose, not brought back
        XCTAssertGreaterThan(coffee.sortOrder, byKey["otherIncome"]!.sortOrder)

        // Running again changes nothing.
        let count = try context.fetchCount(FetchDescriptor<BudgetCategory>())
        DefaultData.seedIfNeeded(context, defaults: defaults)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BudgetCategory>()), count)
    }

    private func freshDefaults() -> UserDefaults {
        let name = "test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testCategorySpendingCountsOnlyIncludedExpensesInRange() throws {
        DefaultData.seedIfNeeded(context)
        let dining = try XCTUnwrap(DefaultData.categoriesByKey(context)["dining"])
        let month = MonthRange.interval(containing: .now)

        func add(_ amount: Decimal, _ kind: EntryKind, date: Date = .now, excluded: Bool = false) {
            let entry = LedgerEntry(amount: amount, kind: kind, date: date, merchant: "x", currencyCode: "USD")
            context.insert(entry)
            entry.category = dining
            entry.isExcluded = excluded
        }
        add(20, .expense)
        add(5, .expense)
        add(100, .expense, excluded: true)
        add(50, .income)
        add(70, .expense, date: month.start.addingTimeInterval(-86400)) // last month
        try context.save()

        XCTAssertEqual(dining.spent(in: month), 25)
        XCTAssertEqual(CategorySpend.group(dining.entries.filter { month.contains($0.date) }).first?.amount, 25)
    }

    func testGoalSavedSumsDepositsAndWithdrawals() throws {
        let goal = SavingsGoal(name: "Trip", symbol: "airplane", colorHex: "#000000", target: 1000)
        context.insert(goal)
        for amount: Decimal in [300, 200, -100] {
            let c = GoalContribution(amount: amount)
            context.insert(c)
            c.goal = goal
        }
        try context.save()
        XCTAssertEqual(goal.saved, 400)
        XCTAssertEqual(goal.progress, 0.4, accuracy: 0.0001)
        XCTAssertFalse(goal.isComplete)
    }

    func testEraseAllRemovesUserDataAndReseeds() throws {
        SampleData.load(into: context, currency: "USD")
        XCTAssertGreaterThan(try context.fetchCount(FetchDescriptor<LedgerEntry>()), 0)
        try DataService.eraseAll(context)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LedgerEntry>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<Account>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SavingsGoal>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BudgetCategory>()), DefaultData.categories.count)
    }

    func testDeletingAccountCascadesToItsTransactions() throws {
        let account = Account(name: "Card", kind: .credit, currencyCode: "USD")
        context.insert(account)
        let entry = LedgerEntry(amount: 10, kind: .expense, merchant: "x", currencyCode: "USD")
        context.insert(entry)
        entry.account = account
        try context.save()
        context.delete(account)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LedgerEntry>()), 0)
    }
}
