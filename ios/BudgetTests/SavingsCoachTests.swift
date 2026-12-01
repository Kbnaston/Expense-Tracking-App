import XCTest
@testable import Budget

final class SavingsCoachTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 1))!
    private let dining = UUID(), shopping = UUID()

    private func month(_ offset: Int, income: Decimal, dining diningSpend: Decimal, shopping shoppingSpend: Decimal) -> [Insights.Txn] {
        let date = calendar.date(byAdding: .month, value: offset, to: now)!
        return [
            .init(date: date, amount: income, kind: .income, merchant: "Pay", categoryID: nil),
            .init(date: date, amount: diningSpend, kind: .expense, merchant: "Cafe", categoryID: dining),
            .init(date: date, amount: shoppingSpend, kind: .expense, merchant: "Shop", categoryID: shopping),
        ]
    }

    private func answers(target: Decimal, months: Int, saved: Decimal = 0, frequency: SavingsCoach.PayFrequency = .monthly,
                         pace: SavingsCoach.Pace = .steady) -> SavingsCoach.Answers {
        SavingsCoach.Answers(
            kind: .trip, name: "Japan", target: target, alreadySaved: saved,
            deadline: calendar.date(byAdding: .month, value: months, to: now)!, frequency: frequency, payday: 25, pace: pace,
            cutCategories: [.init(id: dining, key: "dining", name: "Food & Drinks"), .init(id: shopping, key: "shopping", name: "Shopping")],
            savingsAccount: "High-Yield Savings")
    }

    func testPerPaydayFollowsPayFrequency() {
        let history = [month(-3, income: 3000, dining: 400, shopping: 200)]
        let monthly = SavingsCoach.make(answers(target: 1200, months: 6), history: history, now: now, calendar: calendar)
        XCTAssertEqual(monthly.monthly, 200)
        XCTAssertEqual(monthly.perPayday, 200)
        let fortnightly = SavingsCoach.make(answers(target: 1200, months: 6, frequency: .fortnightly), history: history, now: now, calendar: calendar)
        XCTAssertEqual(fortnightly.perPayday, 93) // 200 × 12 ÷ 26 = 92.3, rounded up
    }

    func testStepsUseTheUsersOwnNumbers() {
        // Income only just covers spending, so the $500/month must come from cuts.
        let history = [month(-1, income: 600, dining: 400, shopping: 200)]
        let plan = SavingsCoach.make(answers(target: 600, months: 6, saved: 0, pace: .ambitious), history: history, now: now, calendar: calendar)
        let titles = plan.steps.map(\.title)
        XCTAssertEqual(titles.first, "Keep it in High-Yield Savings")
        XCTAssertTrue(titles.contains("Move $100 on the 25th of each month"))
        let diningStep = plan.steps.first { $0.id == "cut-dining" }
        XCTAssertNotNil(diningStep)
        XCTAssertTrue(diningStep!.detail.contains("You usually spend $400"))
        XCTAssertTrue(diningStep!.detail.contains("Cook at home"))
        XCTAssertEqual(plan.steps.last?.id, "checkin")
    }

    func testFlagsAGapWhenTheGoalDoesNotFit() {
        let history = [month(-1, income: 600, dining: 400, shopping: 200)]
        let plan = SavingsCoach.make(answers(target: 6000, months: 3, pace: .gentle), history: history, now: now, calendar: calendar)
        XCTAssertGreaterThan(plan.basis.shortBy, 0)
        XCTAssertTrue(plan.steps.contains { $0.id == "gap" })
    }

    func testAlreadySavedAddsAStepAndCountsTowardMilestones() {
        let plan = SavingsCoach.make(answers(target: 1000, months: 4, saved: 200), history: [], now: now, calendar: calendar)
        XCTAssertTrue(plan.steps.contains { $0.id == "start" })
        XCTAssertEqual(plan.milestones.map(\.amount), [400, 600, 800, 1000])
    }

    func testLongPlansShowFiveCheckpointsEndingAtTheTarget() {
        let plan = SavingsCoach.make(answers(target: 2400, months: 24), history: [], now: now, calendar: calendar)
        XCTAssertEqual(plan.milestones.count, 5)
        XCTAssertEqual(plan.milestones.last?.amount, 2400)
    }

    func testFindsTheUsualPayday() {
        let dates = [25, 25, 24].map { calendar.date(from: DateComponents(year: 2026, month: 9, day: $0))! }
        XCTAssertEqual(SavingsCoach.usualPayday(dates, calendar: calendar), 25)
        XCTAssertNil(SavingsCoach.usualPayday([dates[0]], calendar: calendar))
    }

    func testEmergencyFundIsThreeMonthsOfSpending() {
        XCTAssertEqual(SavingsCoach.emergencyTarget(usualSpending: 3040.33), 9200)
    }

    func testExpectedProgress() {
        let start = calendar.date(byAdding: .month, value: -2, to: now)!
        XCTAssertEqual(SavingsCoach.expected(startSaved: 100, monthly: 200, target: 1000, start: start, now: now, calendar: calendar), 500)
    }

    func testOrdinals() {
        XCTAssertEqual([1, 2, 3, 11, 22, 25].map(SavingsCoach.ordinal), ["1st", "2nd", "3rd", "11th", "22nd", "25th"])
    }
}

final class SavingsPlannerPrecisionTests: XCTestCase {
    /// Amounts that don't split evenly used to turn into NaN on the second pass and drop every cut.
    func testUnevenSplitsStillProduceCuts() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let a = UUID(), b = UUID()
        let month = [
            Insights.Txn(date: now, amount: 600, kind: .income, merchant: "Pay", categoryID: nil),
            Insights.Txn(date: now, amount: 400, kind: .expense, merchant: "A", categoryID: a),
            Insights.Txn(date: now, amount: 200, kind: .expense, merchant: "B", categoryID: b),
        ]
        let plan = SavingsPlanner.make(target: 600, deadline: calendar.date(byAdding: .month, value: 6, to: now)!,
                                       history: [month], flexibleCategories: [a, b], now: now, calendar: calendar)
        XCTAssertEqual(plan.cuts.map(\.cut), [67, 34])
        XCTAssertEqual(plan.shortBy, 0)
    }
}

final class WholeBudgetTests: XCTestCase {
    private let food = UUID(), fun = UUID()

    func testKeepsUsualSpendingWhenEverythingFits() {
        let budget = SavingsCoach.wholeBudget(
            income: 5000, fixed: 2000, goals: [.init(name: "Trip", monthly: 600, isNew: true), .init(name: "Laptop", monthly: 150)],
            everyday: [food: 400, fun: 100], daysInMonth: 30)
        XCTAssertEqual(budget.goalsTotal, 750)
        XCTAssertEqual(budget.spendable, 2250)
        XCTAssertEqual(budget.lines.map(\.cap), [400, 100])
        XCTAssertEqual(budget.spare, 1750)
        XCTAssertEqual(budget.daily, Decimal(string: "16.66"))
        XCTAssertFalse(budget.isTight)
    }

    func testUsesThePlansLowerLimits() {
        let budget = SavingsCoach.wholeBudget(income: 3000, fixed: 1000, goals: [], everyday: [food: 400, fun: 100],
                                              targets: [fun: 60])
        XCTAssertEqual(budget.lines.first { $0.categoryID == fun }?.cap, 60)
    }

    func testShrinksEverydaySpendingEvenlyWhenGoalsDontFit() {
        // 300 left for 500 of usual spending: everything scales to 60%.
        let budget = SavingsCoach.wholeBudget(income: 2000, fixed: 1200, goals: [.init(name: "Car", monthly: 500)],
                                              everyday: [food: 400, fun: 100])
        XCTAssertEqual(budget.lines.map(\.cap), [240, 60])
        XCTAssertLessThanOrEqual(budget.everydayTotal, budget.spendable)
        XCTAssertTrue(budget.isTight)
    }

    func testReportsShortfallWhenGoalsAndFixedCostsExceedIncome() {
        let budget = SavingsCoach.wholeBudget(income: 2000, fixed: 1800, goals: [.init(name: "Car", monthly: 500)],
                                              everyday: [food: 400])
        XCTAssertEqual(budget.shortBy, 300)
        XCTAssertTrue(budget.lines.isEmpty)
    }
}

final class WholeBudgetPriorityTests: XCTestCase {
    func testTrimsExtrasBeforeEssentials() {
        let groceries = UUID(), shopping = UUID()
        // 500 left: groceries (400) keep their usual amount, shopping gets the remaining 100.
        let budget = SavingsCoach.wholeBudget(income: 2000, fixed: 1000, goals: [.init(name: "Car", monthly: 500)],
                                              everyday: [groceries: 400, shopping: 300], essentials: [groceries])
        XCTAssertEqual(budget.lines.first { $0.categoryID == groceries }?.cap, 400)
        XCTAssertEqual(budget.lines.first { $0.categoryID == shopping }?.cap, 100)
    }

    func testOtherGoalsCountTowardWhetherAPlanFits() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let fun = UUID()
        let month = [
            Insights.Txn(date: now, amount: 1000, kind: .income, merchant: "Pay", categoryID: nil),
            Insights.Txn(date: now, amount: 500, kind: .expense, merchant: "Fun", categoryID: fun),
        ]
        let deadline = calendar.date(byAdding: .month, value: 5, to: now)!
        let alone = SavingsPlanner.make(target: 1000, deadline: deadline, history: [month], flexibleCategories: [fun], now: now, calendar: calendar)
        XCTAssertTrue(alone.cuts.isEmpty) // 500 free covers 200 a month
        let withOthers = SavingsPlanner.make(target: 1000, deadline: deadline, history: [month], flexibleCategories: [fun],
                                             committed: 400, now: now, calendar: calendar)
        XCTAssertEqual(withOthers.cuts.map(\.cut), [100]) // only 100 free once other goals take 400
    }
}

final class WholeBudgetEssentialsTests: XCTestCase {
    func testFlagsWhenEssentialsDontFit() {
        let groceries = UUID()
        let budget = SavingsCoach.wholeBudget(income: 2000, fixed: 1000, goals: [.init(name: "Car", monthly: 800)],
                                              everyday: [groceries: 400], essentials: [groceries])
        XCTAssertEqual(budget.spendable, 200)
        XCTAssertTrue(budget.essentialsDontFit)
    }
}

final class IncomeOverrideTests: XCTestCase {
    /// Take-home pay typed in by the user is used when no income has been recorded.
    func testEnteredIncomeIsUsed() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let fun = UUID()
        let month = [Insights.Txn(date: now, amount: 500, kind: .expense, merchant: "Fun", categoryID: fun)]
        let deadline = calendar.date(byAdding: .month, value: 5, to: now)!
        let plan = SavingsPlanner.make(target: 1000, deadline: deadline, history: [month], flexibleCategories: [fun],
                                       income: 3000, now: now, calendar: calendar)
        XCTAssertEqual(plan.usualIncome, 3000)
        XCTAssertTrue(plan.hasIncome)
        XCTAssertTrue(plan.cuts.isEmpty) // 2,500 free covers 200 a month
    }
}

final class TypicalSplitTests: XCTestCase {
    func testSplitsByWeight() {
        let a = UUID(), b = UUID()
        let split = SavingsCoach.split(1000, weights: [a: 3, b: 1])
        XCTAssertEqual(split[a], 750)
        XCTAssertEqual(split[b], 250)
        XCTAssertTrue(SavingsCoach.split(0, weights: [a: 1]).isEmpty)
    }
}

final class SmallBudgetTests: XCTestCase {
    func testSmallAmountsKeepEveryCategory() {
        let ids = (0..<6).map { _ in UUID() }
        let everyday = Dictionary(uniqueKeysWithValues: ids.map { ($0, Decimal(10)) })
        let budget = SavingsCoach.wholeBudget(income: 1000, fixed: 0, goals: [.init(name: "Trip", monthly: 940)], everyday: everyday)
        XCTAssertEqual(budget.lines.count, 6) // $10 each, none rounded away
        XCTAssertEqual(budget.everydayTotal, 60)
    }
}
