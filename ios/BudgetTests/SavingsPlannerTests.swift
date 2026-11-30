import XCTest
@testable import Budget

final class SavingsPlannerTests: XCTestCase {
    private let dining = UUID(), shopping = UUID(), rent = UUID()

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func day(_ m: Int, _ d: Int, _ y: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    /// One month: $3,000 income, $1,500 rent, plus the given dining and shopping spend.
    private func month(_ m: Int, dining diningSpend: Decimal, shopping shoppingSpend: Decimal, income: Decimal = 3000) -> [Insights.Txn] {
        [
            .init(date: day(m, 1), amount: income, kind: .income, merchant: "Payroll"),
            .init(date: day(m, 2), amount: 1500, kind: .expense, merchant: "Rent", categoryID: rent),
            .init(date: day(m, 10), amount: diningSpend, kind: .expense, merchant: "Cafe", categoryID: dining),
            .init(date: day(m, 12), amount: shoppingSpend, kind: .expense, merchant: "Store", categoryID: shopping),
        ]
    }

    private func plan(target: Decimal, months: Int, history: [[Insights.Txn]]) -> SavingsPlanner.Plan {
        let now = day(12, 1)
        return SavingsPlanner.make(target: target, deadline: cal.date(byAdding: .month, value: months, to: now)!,
                                   history: history, flexibleCategories: [dining, shopping], now: now, calendar: cal)
    }

    func testPlanThatFitsNeedsNoCuts() {
        // $3,000 in, $2,000 out → $1,000 free. $3,000 over 6 months = $500 a month.
        let p = plan(target: 3000, months: 6, history: [month(9, dining: 300, shopping: 200), month(10, dining: 300, shopping: 200)])
        XCTAssertEqual(p.monthly, 500)
        XCTAssertEqual(p.free, 1000)
        XCTAssertTrue(p.fits)
        XCTAssertTrue(p.cuts.isEmpty)
    }

    func testCutsFlexibleCategoriesInProportionWhenShort() {
        // $3,000 in, $2,700 out → $300 free. $2,400 over 6 months = $400 → $100 short.
        let p = plan(target: 2400, months: 6, history: [month(10, dining: 600, shopping: 600)])
        XCTAssertEqual(p.monthly, 400)
        XCTAssertEqual(p.cuts.map(\.cut), [50, 50])
        XCTAssertEqual(Set(p.cuts.map(\.categoryID)), [dining, shopping]) // rent is never cut
        XCTAssertTrue(p.fits)
        XCTAssertNil(p.suggestedDate)
    }

    func testNoCategoryIsCutByMoreThanThirtyPercent() {
        // Free: $3,000 − $2,000 = $1,000. Need $2,000 a month → $1,000 short; cuts max out at 30% of $500.
        let p = plan(target: 6000, months: 3, history: [month(10, dining: 300, shopping: 200)])
        XCTAssertEqual(p.cuts.first { $0.categoryID == dining }?.cut, 90)
        XCTAssertEqual(p.cuts.first { $0.categoryID == shopping }?.cut, 60)
        XCTAssertEqual(p.shortBy, 850)
        XCTAssertFalse(p.fits)
        // $1,150 a month is possible → 6 months.
        XCTAssertEqual(p.suggestedDate, cal.date(byAdding: .month, value: 6, to: day(12, 1)))
    }

    func testWithoutHistoryThereIsNoAdviceYet() {
        let p = plan(target: 1200, months: 12, history: [[], []])
        XCTAssertEqual(p.monthly, 100)
        XCTAssertEqual(p.weekly, 24) // 100 × 12 ÷ 52 = 23.08, rounded up
        XCTAssertFalse(p.hasHistory)
        XCTAssertTrue(p.cuts.isEmpty)
    }

    func testDatePickedWithoutTimeStillCountsFullMonths() {
        // Now is 3:47 pm on 30 Nov; the picker gives midnight on 30 May → still 6 months.
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 15, minute: 47))!
        let deadline = cal.date(from: DateComponents(year: 2027, month: 5, day: 30))!
        let p = SavingsPlanner.make(target: 1200, deadline: deadline, history: [], flexibleCategories: [], now: now, calendar: cal)
        XCTAssertEqual(p.months, 6)
        XCTAssertEqual(p.monthly, 200)
    }

    func testBudgetForACutRoundsDownToFive() {
        let cut = SavingsPlanner.Cut(categoryID: dining, usual: 287, cut: 50)
        XCTAssertEqual(SavingsPlanner.budget(for: cut), 235)
    }
}
