import XCTest
@testable import Budget

final class InsightsTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func day(_ m: Int, _ d: Int, _ y: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private func txn(_ merchant: String, _ amount: Decimal, _ date: Date, kind: EntryKind = .expense, category: UUID? = nil) -> Insights.Txn {
        Insights.Txn(date: date, amount: amount, kind: kind, merchant: merchant, categoryID: category)
    }

    // MARK: Recurring and subscriptions

    func testNormalizeMatchesMessyMerchantNames() {
        XCTAssertEqual(Insights.normalize("NETFLIX.COM 8827"), "netflix")
        XCTAssertEqual(Insights.normalize("Netflix"), "netflix")
    }

    func testFindsMonthlySubscriptionAndPriceIncrease() {
        let txns = [
            txn("StreamFlix", 12.99, day(9, 5)),
            txn("StreamFlix", 12.99, day(10, 5)),
            txn("StreamFlix", 15.49, day(11, 5)),
            txn("Corner Cafe", 4.5, day(11, 2)), // one-off
        ]
        let found = Insights.recurring(txns, now: day(11, 20), calendar: cal)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].frequency, .monthly)
        XCTAssertEqual(found[0].priceIncrease, Decimal(string: "2.5"))
        XCTAssertEqual(found[0].nextExpected, day(12, 5))
    }

    func testRegularShopWithVaryingAmountsIsNotASubscription() {
        // Two prices happen to be close (68.20 and 68.75), but most back-to-back charges differ.
        let txns = [txn("Home Goods", 77.41, day(8, 24)), txn("Home Goods", 68.20, day(9, 24)),
                    txn("Home Goods", 68.75, day(10, 24)), txn("Home Goods", 81.95, day(11, 24))]
        let found = Insights.recurring(txns, now: day(11, 28), calendar: cal)
        XCTAssertEqual(found.first?.isFixedPrice, false)
        XCTAssertNil(found.first?.priceIncrease)
        XCTAssertTrue(Insights.subscriptions(bills: [], recurring: found).items.isEmpty)
    }

    func testIgnoresRepeatsThatStopped() {
        let txns = [txn("Gym", 30, day(3, 1)), txn("Gym", 30, day(4, 1)), txn("Gym", 30, day(5, 1))]
        XCTAssertTrue(Insights.recurring(txns, now: day(11, 20), calendar: cal).isEmpty)
    }

    func testFlagsDoubleChargeInOneCycle() {
        let txns = [txn("Music", 10, day(9, 1)), txn("Music", 10, day(10, 1)), txn("Music", 10, day(11, 1)), txn("Music", 10, day(11, 3))]
        let found = Insights.recurring(txns, now: day(11, 10), calendar: cal)
        XCTAssertEqual(found.first?.chargedTwiceRecently, true)
    }

    func testSubscriptionReportMergesBillsAndUntrackedCharges() {
        let bill = Insights.BillInfo(id: UUID(), name: "StreamFlix", amount: 15.49, nextDue: day(12, 5), frequency: .monthly, isSubscription: true)
        let txns = [
            txn("StreamFlix", 12.99, day(10, 5)), txn("StreamFlix", 15.49, day(11, 5)),
            txn("Cloud Storage", 2.99, day(10, 12)), txn("Cloud Storage", 2.99, day(11, 12)),
        ]
        let report = Insights.subscriptions(bills: [bill], recurring: Insights.recurring(txns, now: day(11, 20), calendar: cal))
        XCTAssertEqual(report.items.count, 2)
        XCTAssertEqual(report.items.first(where: { $0.billID == bill.id })?.priceIncrease, Decimal(string: "2.5"))
        XCTAssertEqual(report.items.first(where: { $0.untracked })?.name, "Cloud Storage")
        XCTAssertEqual(report.monthlyTotal, Decimal(string: "18.48"))
    }

    func testRentUnderLandlordNameAndLargePaymentsAreNotSubscriptions() {
        let rent = Insights.BillInfo(id: UUID(), name: "Rent", amount: 1650, nextDue: day(12, 1), frequency: .monthly, isSubscription: false)
        let txns = [
            txn("Riverside Apartments", 1650, day(10, 1)), txn("Riverside Apartments", 1650, day(11, 1)),
            txn("Car Loan Co", 450, day(10, 15)), txn("Car Loan Co", 450, day(11, 15)),
            txn("Music Plus", 9.99, day(10, 20)), txn("Music Plus", 9.99, day(11, 20)),
        ]
        let report = Insights.subscriptions(bills: [rent], recurring: Insights.recurring(txns, now: day(11, 25), calendar: cal))
        XCTAssertEqual(report.items.map(\.name), ["Music Plus"])
    }

    // MARK: Patterns

    func testTrendsCompareThisMonthPaceWithUsual() {
        let dining = UUID(), groceries = UUID()
        let history = [
            [txn("A", 200, day(9, 10), category: dining), txn("B", 400, day(9, 10), category: groceries)],
            [txn("A", 200, day(10, 10), category: dining), txn("B", 400, day(10, 10), category: groceries)],
        ]
        // Half the month gone: dining $200 so far → on pace for $400 (usual $200); groceries $100 → $200 (usual $400).
        let this = [txn("A", 200, day(11, 10), category: dining), txn("B", 100, day(11, 10), category: groceries)]
        let result = Insights.trends(thisMonth: this, history: history, elapsedFraction: 0.5)
        XCTAssertEqual(result.up.map(\.categoryID), [dining])
        XCTAssertEqual(result.up.first?.difference, 200)
        XCTAssertEqual(result.down.map(\.categoryID), [groceries])
    }

    func testTrendsWaitUntilEnoughOfTheMonthHasPassed() {
        let id = UUID()
        let result = Insights.trends(thisMonth: [txn("A", 500, day(11, 2), category: id)],
                                     history: [[txn("A", 100, day(10, 2), category: id)]], elapsedFraction: 0.05)
        XCTAssertTrue(result.up.isEmpty)
    }

    // MARK: Ways to save

    private func ideas(budgets: [Insights.BudgetInfo] = [], spent: [UUID: Decimal] = [:], elapsed: Double = 0.5,
                       daysLeft: Int = 15, leftover: Decimal? = nil, trendsUp: [Insights.Trend] = [],
                       subscriptions: Insights.SubscriptionReport = .init(items: []),
                       hidden: Set<String> = []) -> [Insights.SavingsIdea] {
        Insights.savingsIdeas(budgets: budgets, spentByCategory: spent, elapsedFraction: elapsed, daysLeft: daysLeft,
                              leftover: leftover, trendsUp: trendsUp, subscriptions: subscriptions,
                              monthKey: "2026-11", hidden: hidden)
    }

    private func subscription(_ name: String, yearly: Decimal) -> Insights.SubscriptionReport.Item {
        .init(key: "bill-\(name)", name: name, monthlyCost: yearly / 12, yearlyCost: yearly, nextDue: nil, billID: UUID(),
              priceIncrease: nil, chargedTwice: false, untracked: false)
    }

    func testHiddenSubscriptionTipMakesRoomForTheNextOne() {
        let report = Insights.SubscriptionReport(items: [subscription("Gym", yearly: 468), subscription("StreamFlix", yearly: 186)])
        XCTAssertEqual(ideas(subscriptions: report).first?.subscriptionName, "Gym")
        let afterHiding = ideas(subscriptions: report, hidden: [Insights.subscriptionTipKey("Gym")])
        XCTAssertEqual(afterHiding.map(\.subscriptionName), ["StreamFlix"])
    }

    func testHiddenBudgetTipOnlyLastsForThatMonth() {
        let dining = UUID()
        let found = ideas(budgets: [.init(categoryID: dining, limit: 200)], spent: [dining: 150])
        XCTAssertEqual(found.first?.key, "slow-\(dining)-2026-11")
        XCTAssertTrue(ideas(budgets: [.init(categoryID: dining, limit: 200)], spent: [dining: 150],
                            hidden: ["slow-\(dining)-2026-11"]).isEmpty)
    }

    func testNeverSuggestsMovingMoneyWhenThereIsLeftover() {
        let leftover = Insights.projectedLeftover(incomeSoFar: 3000, spentSoFar: 1000, elapsedFraction: 0.5)
        XCTAssertEqual(leftover, 1000)
        XCTAssertTrue(ideas(leftover: leftover).isEmpty)
    }

    func testWarnsWhenSpendingPaceIsAheadOfIncome() {
        let leftover = Insights.projectedLeftover(incomeSoFar: 1000, spentSoFar: 800, elapsedFraction: 0.5) // 1000 − 1600
        let found = ideas(leftover: leftover)
        XCTAssertEqual(found.first?.kind, .spendingOverIncome)
        XCTAssertEqual(found.first?.amount, 600)
    }

    func testTightBudgetSuggestsADailyAmount() {
        let dining = UUID()
        // Half the month gone, $150 of $200 spent → on pace for $300. $50 left over 10 days = $5 a day.
        let found = ideas(budgets: [.init(categoryID: dining, limit: 200)], spent: [dining: 150], daysLeft: 10)
        XCTAssertEqual(found.first?.kind, .slowDown)
        XCTAssertEqual(found.first?.amount, 50)
        XCTAssertEqual(found.first?.perDay, 5)
    }

    func testNoSlowDownTipForFixedCostsOrUsedUpBudgets() {
        let rent = UUID(), dining = UUID()
        // Rent paid in full early in the month, and a budget spent exactly to the limit.
        let found = ideas(budgets: [.init(categoryID: rent, limit: 1500, isFixed: true), .init(categoryID: dining, limit: 200)],
                          spent: [rent: 1500, dining: 200], daysLeft: 10)
        XCTAssertFalse(found.contains { $0.kind == .slowDown })
    }

    func testOverBudgetComesBeforeTightBudget() {
        let shopping = UUID(), dining = UUID()
        let found = ideas(budgets: [.init(categoryID: dining, limit: 200), .init(categoryID: shopping, limit: 100)],
                          spent: [dining: 150, shopping: 130])
        XCTAssertEqual(found.map(\.kind), [.overBudget, .slowDown])
        XCTAssertEqual(found.first?.categoryID, shopping)
        XCTAssertEqual(found.first?.amount, 30)
    }

    func testBudgetOnTrackGivesNoTip() {
        let groceries = UUID()
        XCTAssertTrue(ideas(budgets: [.init(categoryID: groceries, limit: 600)], spent: [groceries: 250]).isEmpty)
    }

    func testEarlyBigPurchaseDoesNotWarnOnDayTwo() {
        let groceries = UUID()
        XCTAssertTrue(ideas(budgets: [.init(categoryID: groceries, limit: 600)], spent: [groceries: 120], elapsed: 0.05).isEmpty)
    }

    func testTrendTipSkipsCategoryAlreadyFlaggedForBudget() {
        let dining = UUID()
        let trend = Insights.Trend(categoryID: dining, spentSoFar: 150, projected: 300, usual: 150)
        let found = ideas(budgets: [.init(categoryID: dining, limit: 200)], spent: [dining: 150], trendsUp: [trend])
        XCTAssertEqual(found.map(\.kind), [.slowDown])
    }
}

final class PaceProjectionTests: XCTestCase {
    func testRentPaidOnTheFirstIsNotProjected() {
        // Day 1-ish: rent of 1,650 paid, 2,450 income. Old maths projected rent over the month.
        XCTAssertNil(Insights.projectedLeftover(incomeSoFar: 2450, spentSoFar: 1650, fixedSoFar: 1650, elapsedFraction: 0.03))
        // Halfway: rent counts once, everyday 600 doubles to 1,200.
        XCTAssertEqual(Insights.projectedLeftover(incomeSoFar: 4900, spentSoFar: 2250, fixedSoFar: 1650, elapsedFraction: 0.5), 2050)
    }
}
