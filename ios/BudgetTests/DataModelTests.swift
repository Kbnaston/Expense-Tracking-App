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
