import SwiftData
import XCTest
@testable import Budget

@MainActor
final class AppSnapshotTests: XCTestCase {
    /// Containers stay alive for the whole test; a context outlives a released container badly.
    private var containers: [ModelContainer] = []

    private func makeContext() throws -> ModelContext {
        let container = try Persistence.inMemory()
        containers.append(container)
        return container.mainContext
    }

    private func makeSettings() -> AppSettings {
        AppSettings(defaults: UserDefaults(suiteName: "AppSnapshotTests.\(UUID().uuidString)")!)
    }

    /// One of everything, linked together the way the app links them.
    private func fill(_ context: ModelContext, settings: AppSettings) throws {
        let food = BudgetCategory(name: "Food", symbol: "fork.knife", colorHex: "#FF8800", monthlyLimit: Decimal(string: "412.35"), sortOrder: 1, key: "dining")
        let rent = BudgetCategory(name: "Rent", symbol: "house", colorHex: "#3366FF", monthlyLimit: 1500, sortOrder: 0, key: "housing")
        let bank = Account(name: "Everyday", kind: .checking, balance: Decimal(string: "2345.67")!, currencyCode: "SGD", institution: "DBS")
        bank.mask = "1234"
        bank.colorHex = "#12808A"
        let entry = LedgerEntry(amount: Decimal(string: "12.10")!, kind: .expense, date: Date(timeIntervalSince1970: 1_790_000_000.5),
                                merchant: "Corner Cafe", note: "latte", currencyCode: "SGD")
        entry.userCategorized = true
        let bill = Bill(name: "Rent", amount: 1500, nextDueDate: Date(timeIntervalSince1970: 1_790_500_000), frequency: .monthly, isAutoPay: true, remindDaysBefore: 3)
        let goal = SavingsGoal(name: "Trip", symbol: "airplane", colorHex: "#6A5ACD", target: 2000, targetDate: Date(timeIntervalSince1970: 1_800_000_000))
        goal.planData = Data("plan".utf8)
        let deposit = GoalContribution(amount: 150, note: "first")
        [food, rent].forEach(context.insert)
        context.insert(bank); context.insert(entry); context.insert(bill); context.insert(goal); context.insert(deposit)
        entry.category = food; entry.account = bank
        bill.category = rent; bill.payFrom = bank
        deposit.goal = goal
        try context.save()
        settings.monthlyIncome = 3200
        settings.mainAccountID = bank.id
        settings.homePlanGoalID = goal.id
    }

    func testRestoreGivesBackExactlyWhatWasSaved() throws {
        let source = try makeContext()
        let sourceSettings = makeSettings()
        try fill(source, settings: sourceSettings)
        let saved = try AppSnapshot.capture(source, settings: sourceSettings)

        // Round-trip through JSON, as it travels to the server and back.
        let travelled = try JSONDecoder().decode(AppSnapshot.self, from: saved.encoded())

        let target = try makeContext()
        let targetSettings = makeSettings()
        DefaultData.seedIfNeeded(target) // the other device already has its own default categories
        try travelled.restore(into: target, settings: targetSettings)

        XCTAssertEqual(try AppSnapshot.capture(target, settings: targetSettings), saved)
        let bill = try XCTUnwrap(target.fetch(FetchDescriptor<Bill>()).first)
        XCTAssertEqual(bill.payFrom?.name, "Everyday")
        XCTAssertEqual(bill.category?.name, "Rent")
        XCTAssertEqual(try target.fetch(FetchDescriptor<SavingsGoal>()).first?.saved, 150)
        XCTAssertEqual(targetSettings.monthlyIncome, 3200)
    }

    func testFingerprintChangesOnlyWhenDataChanges() throws {
        let context = try makeContext()
        let settings = makeSettings()
        try fill(context, settings: settings)
        let first = try AppSnapshot.capture(context, settings: settings).fingerprint()
        XCTAssertEqual(try AppSnapshot.capture(context, settings: settings).fingerprint(), first)

        try XCTUnwrap(context.fetch(FetchDescriptor<LedgerEntry>()).first).amount = 13
        try context.save()
        XCTAssertNotEqual(try AppSnapshot.capture(context, settings: settings).fingerprint(), first)
    }

    func testDefaultCategoriesAloneAreNotUserData() throws {
        let context = try makeContext()
        let settings = makeSettings()
        DefaultData.seedIfNeeded(context)
        XCTAssertFalse(try AppSnapshot.capture(context, settings: settings).hasUserData)
        try fill(context, settings: settings)
        XCTAssertTrue(try AppSnapshot.capture(context, settings: settings).hasUserData)
    }

    func testRefusesDataFromANewerAppVersion() throws {
        var snapshot = AppSnapshot()
        snapshot.schema = AppSnapshot.currentSchema + 1
        XCTAssertThrowsError(try snapshot.restore(into: makeContext(), settings: makeSettings()))
    }
}
