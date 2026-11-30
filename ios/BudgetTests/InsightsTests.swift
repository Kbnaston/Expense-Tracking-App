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

    // MARK: Runway

    func testRunwayAppliesBillsIncomeAndDailyPace() {
        let rent = Insights.BillInfo(id: UUID(), name: "Rent", amount: 1000, nextDue: day(11, 25), frequency: .monthly, isSubscription: false)
        let payroll = Insights.Recurring(name: "Payroll", key: "payroll", kind: .income, frequency: .monthly, lastAmount: 2000,
                                         previousAmount: 2000, lastDate: day(11, 1), nextExpected: day(12, 1), count: 3, chargedTwiceRecently: false)
        // $300 of everyday spending in the last 30 days → $10/day. The rent payment itself is left out.
        let recent = [txn("Groceries", 300, day(11, 10)), txn("Rent", 1000, day(10, 25))]
        let runway = Insights.runway(startBalance: 1200, bills: [rent], recurringIncome: [payroll], recentTxns: recent,
                                     days: 30, now: day(11, 20), calendar: cal)
        XCTAssertEqual(runway.dailySpend, 10)
        // Nov 25 (5 days in): 1200 − 5×10 − 1000 = 150.
        XCTAssertEqual(runway.points[5].balance, 150)
        XCTAssertEqual(runway.lowest?.balance, 100) // Nov 30, the day before payday: 1200 − 10×10 − 1000
        XCTAssertNil(runway.runsOutOn)
        XCTAssertEqual(runway.endBalance, 1200 - 300 - 1000 + 2000)
    }

    func testRunwayWarnsWhenBalanceGoesNegative() {
        let runway = Insights.runway(startBalance: 100, bills: [], recurringIncome: [], recentTxns: [txn("Food", 600, day(11, 15))],
                                     days: 30, now: day(11, 20), calendar: cal)
        XCTAssertEqual(runway.dailySpend, 20)
        XCTAssertEqual(runway.runsOutOn, cal.startOfDay(for: day(11, 26)))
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

    func testSpikesFindUnusuallyLargePurchases() {
        let shopping = UUID()
        let history = [20, 25, 30, 22].map { txn("Shop", Decimal($0), day(10, 3), category: shopping) }
        let this = [txn("Shop", 24, day(11, 3), category: shopping), txn("Big TV", 480, day(11, 9), category: shopping)]
        let spikes = Insights.spikes(thisMonth: this, history: history)
        XCTAssertEqual(spikes.map(\.merchant), ["Big TV"])
    }

    // MARK: Savings

    func testSavingsIdeaMovesHalfOfLeftoverToNeediestGoal() {
        let leftover = Insights.projectedLeftover(incomeSoFar: 3000, spentSoFar: 1000, elapsedFraction: 0.5) // 3000 − 2000
        XCTAssertEqual(leftover, 1000)
        let trip = Insights.GoalInfo(id: UUID(), name: "Trip", remaining: 2000, monthlyNeeded: 400, deadline: day(3, 1, 2027))
        let fund = Insights.GoalInfo(id: UUID(), name: "Fund", remaining: 5000, monthlyNeeded: 100, deadline: nil)
        let ideas = Insights.savingsIdeas(leftover: leftover, goals: [fund, trip], trendsUp: [],
                                          subscriptions: .init(items: []))
        XCTAssertEqual(ideas.first?.kind, .moveLeftover)
        XCTAssertEqual(ideas.first?.amount, 500)
        XCTAssertEqual(ideas.first?.goalName, "Trip")
    }

    func testMoneyAlreadyMovedToGoalsIsNotSuggestedAgain() {
        let leftover = Insights.projectedLeftover(incomeSoFar: 3000, spentSoFar: 1000, elapsedFraction: 0.5, savedToGoalsThisMonth: 500)
        XCTAssertEqual(leftover, 500)
    }

    func testNoLeftoverIdeaWhenSpendingOutpacesIncome() {
        let leftover = Insights.projectedLeftover(incomeSoFar: 1000, spentSoFar: 800, elapsedFraction: 0.5)
        let ideas = Insights.savingsIdeas(leftover: leftover, goals: [], trendsUp: [], subscriptions: .init(items: []))
        XCTAssertTrue(ideas.isEmpty)
    }
}
