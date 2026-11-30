import XCTest
@testable import Budget

final class HabitsTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func day(_ m: Int, _ d: Int, _ y: Int = 2026, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func month(_ m: Int) -> DateInterval { MonthRange.interval(containing: day(m, 1), calendar: cal) }

    private func spend(_ amount: Decimal, _ date: Date, _ merchant: String = "Shop", category: UUID? = nil) -> Insights.Txn {
        .init(date: date, amount: amount, kind: .expense, merchant: merchant, categoryID: category)
    }

    // MARK: Review

    func testMonthReviewSummarisesTheMonth() {
        let food = UUID(), fun = UUID()
        let txns: [Insights.Txn] = [
            .init(date: day(10, 1), amount: 3000, kind: .income, merchant: "Payroll"),
            spend(100, day(10, 3), "Cafe", category: food), spend(50, day(10, 9), "Cafe", category: food),
            spend(160, day(10, 20), "Cinema", category: fun),
            spend(200, day(9, 10), category: food), // September: $200
        ]
        let review = Habits.review(txns, interval: month(10), previous: month(9),
                                   budgets: [.init(categoryID: food, limit: 120), .init(categoryID: fun, limit: 200)],
                                   now: day(11, 15), calendar: cal)!
        XCTAssertEqual(review.spent, 310)
        XCTAssertEqual(review.saved, 2690)
        XCTAssertEqual(review.change ?? 0, 0.55, accuracy: 0.001) // 310 vs 200
        XCTAssertEqual(review.topCategories.map(\.id), [fun, food])
        XCTAssertEqual(review.biggestRise?.id, fun)
        XCTAssertEqual(review.budgetsKept, 1) // food went over 120
        XCTAssertEqual(review.budgetsTotal, 2)
        XCTAssertEqual(review.topPlace?.name, "Cafe")
        XCTAssertEqual(review.noSpendDays, 28) // 31 days, 3 with spending
    }

    func testNoReviewWithoutSpending() {
        XCTAssertNil(Habits.review([], interval: month(10), previous: nil, now: day(11, 1), calendar: cal))
    }

    // MARK: Calendar

    func testNoSpendStreaksIgnoreDaysBeforeTrackingStarted() {
        // Tracking starts 5 Nov. Spending on 5th and 8th; today is the 12th.
        let txns = [spend(10, day(11, 5)), spend(10, day(11, 8))]
        let days = Habits.days(in: month(11), txns: txns, now: day(11, 12), calendar: cal)
        XCTAssertEqual(days.count, 12) // 1–12 Nov, nothing after today
        let summary = Habits.noSpendSummary(days, trackingSince: Habits.firstEntryDay(txns, calendar: cal))
        XCTAssertEqual(summary.count, 6)   // 6, 7, 9, 10, 11, 12
        XCTAssertEqual(summary.current, 4) // 9–12
        XCTAssertEqual(summary.best, 4)
    }

    func testIntensityIsByRankSoOneBigDayDoesNotWashOutTheRest() {
        let txns = [spend(5, day(11, 1)), spend(10, day(11, 2)), spend(20, day(11, 3)), spend(1500, day(11, 4))]
        let days = Habits.days(in: month(11), txns: txns, now: day(11, 5), calendar: cal)
        let levels = Habits.intensity(days)
        XCTAssertEqual(levels[cal.startOfDay(for: day(11, 1))], 1)
        XCTAssertEqual(levels[cal.startOfDay(for: day(11, 3))], 3)
        XCTAssertEqual(levels[cal.startOfDay(for: day(11, 4))], 4)
        XCTAssertEqual(levels[cal.startOfDay(for: day(11, 5))], 0)
    }

    // MARK: Little habits

    func testSmallPurchasesAddUpOverAYear() {
        let txns = (1...20).map { spend(6, day(11, $0), "Coffee") } + [spend(80, day(11, 3), "Groceries")]
        let small = Habits.smallPurchases(txns, now: day(11, 25), calendar: cal)!
        XCTAssertEqual(small.count, 20)
        XCTAssertEqual(small.total, 120)
        XCTAssertEqual(small.perYear, 1460) // 120 × 365 ÷ 30
    }

    func testFrequentPlacesGroupMessyNames() {
        let txns = [spend(4, day(11, 2), "BLUE DOOR CAFE #12"), spend(5, day(11, 4), "Blue Door Cafe"),
                    spend(6, day(11, 9), "Blue Door Cafe"), spend(90, day(11, 9), "Hardware")]
        let places = Habits.frequentPlaces(txns, now: day(11, 20), calendar: cal)
        XCTAssertEqual(places.count, 1)
        XCTAssertEqual(places.first?.count, 3)
        XCTAssertEqual(places.first?.total, 15)
    }

    func testWeekendPatternLeavesOutBills() {
        // 1 Nov 2026 is a Sunday. Every weekend day $30, every weekday $10, plus rent on Monday 2 Nov.
        var txns: [Insights.Txn] = []
        for offset in 0..<28 {
            let date = cal.date(byAdding: .day, value: offset, to: day(11, 1))!
            txns.append(spend(cal.isDateInWeekend(date) ? 30 : 10, date))
        }
        txns.append(spend(1500, day(11, 2), "Riverside Apartments"))
        let rent = Insights.BillInfo(id: UUID(), name: "Riverside Apartments", amount: 1500, nextDue: day(12, 2),
                                     frequency: .monthly, isSubscription: false)
        let pattern = Habits.weekPattern(txns, bills: [rent], weeks: 4, now: day(11, 29, hour: 9), calendar: cal)!
        XCTAssertEqual(pattern.weekdayAverage, 10)
        XCTAssertEqual(pattern.weekendAverage, 30)
        XCTAssertEqual(pattern.ratio ?? 0, 3, accuracy: 0.001)
    }
}
