import SwiftData
import XCTest
@testable import Budget

@MainActor
final class PersonalSetupTests: XCTestCase {
    private let groceries = UUID(), dining = UUID(), transport = UUID(), housing = UUID()
    private var categories: [(id: UUID, key: String)] {
        [(groceries, "groceries"), (dining, "dining"), (transport, "transport"), (housing, "housing")]
    }

    private func answers() -> PersonalSetup.Answers {
        var a = PersonalSetup.Answers()
        a.name = "  Alex "
        a.income = 3000
        a.fixed = ["housing": 1000]
        a.spendKeys = ["groceries", "dining", "transport"]
        a.goal = .trip
        a.goalTarget = 1300
        a.goalSaved = 100
        a.goalMonths = 6
        return a
    }

    func testFixedCostsThenGoalThenEverydayWithACushion() {
        let plan = PersonalSetup.plan(answers(), categories: categories)
        XCTAssertEqual(plan.fixedTotal, 1000)
        XCTAssertEqual(plan.goalMonthly, 200) // (1,300 − 100) over 6 months
        // 3,000 − 1,000 − 200 = 1,800 left; 10% stays spare, so about 1,620 is budgeted.
        XCTAssertLessThanOrEqual(plan.budget.everydayTotal, 1620)
        XCTAssertGreaterThan(plan.budget.everydayTotal, 1550)
        XCTAssertGreaterThanOrEqual(plan.budget.spare, 180)
        // Groceries get the biggest typical share of the three.
        let caps = Dictionary(uniqueKeysWithValues: plan.budget.lines.map { ($0.categoryID, $0.cap) })
        XCTAssertGreaterThan(caps[groceries] ?? 0, caps[dining] ?? 0)
        XCTAssertGreaterThan(caps[dining] ?? 0, caps[transport] ?? 0)
        XCTAssertNil(caps[housing], "Fixed costs aren't everyday budgets")
        XCTAssertFalse(plan.doesntFit)
    }

    func testWarnsWhenCostsAndGoalAreMoreThanPay() {
        var a = answers()
        a.fixed = ["housing": 2900]
        let plan = PersonalSetup.plan(a, categories: categories)
        XCTAssertTrue(plan.doesntFit)
        XCTAssertTrue(plan.budget.lines.isEmpty)
    }

    func testNoGoalAndNoPayStillWork() {
        var a = PersonalSetup.Answers()
        a.goal = .car // picked but no amount: not a goal yet
        XCTAssertFalse(a.hasGoal)
        let plan = PersonalSetup.plan(a, categories: categories)
        XCTAssertEqual(plan.goalMonthly, 0)
        XCTAssertTrue(plan.budget.lines.isEmpty)
        XCTAssertFalse(plan.doesntFit)
    }

    func testApplySavesNameBudgetsAndGoal() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let settings = AppSettings(defaults: UserDefaults(suiteName: "PersonalSetupTests.\(UUID().uuidString)")!)
        DefaultData.seedIfNeeded(context)
        let all = try context.fetch(FetchDescriptor<BudgetCategory>())
        let a = answers()
        let plan = PersonalSetup.plan(a, categories: all.compactMap { c in c.key.map { (c.id, $0) } })
        PersonalSetup.apply(a, plan: plan, context: context, settings: settings)

        XCTAssertEqual(settings.userName, "Alex")
        XCTAssertEqual(settings.monthlyIncome, 3000)
        XCTAssertEqual(all.first { $0.key == "housing" }?.monthlyLimit, 1000)
        XCTAssertNotNil(all.first { $0.key == "groceries" }?.monthlyLimit)
        XCTAssertNil(all.first { $0.key == "pets" }?.monthlyLimit, "Unpicked categories get no budget")
        let goal = try XCTUnwrap(context.fetch(FetchDescriptor<SavingsGoal>()).first)
        XCTAssertEqual(goal.name, "Trip")
        XCTAssertEqual(goal.target, 1300)
        XCTAssertEqual(goal.saved, 100)
        XCTAssertNotNil(goal.targetDate)
    }
}
