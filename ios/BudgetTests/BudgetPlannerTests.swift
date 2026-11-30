import XCTest
@testable import Budget

final class BudgetPlannerTests: XCTestCase {
    func testSplitsWhatsLeftAfterFixedCostsAndSavings() {
        let plan = BudgetPlanner.make(.init(
            income: 4000, fixed: ["housing": 1500, "utilities": 200], savings: 800,
            everyday: ["groceries", "dining"], daysInMonth: 30))
        XCTAssertEqual(plan.fixedTotal, 1700)
        XCTAssertEqual(plan.spendable, 1500)
        XCTAssertEqual(plan.shortBy, 0)
        // Typical shares 24 : 18 of 1500 → 857.14 and 642.86, rounded down to fives.
        XCTAssertEqual(plan.caps.map(\.key), ["groceries", "dining"])
        XCTAssertEqual(plan.caps.map(\.monthly), [855, 640])
        XCTAssertLessThanOrEqual(plan.everydayTotal, plan.spendable)
        XCTAssertEqual(plan.daily, Decimal(string: "49.83"))
        XCTAssertEqual(plan.daily(for: plan.caps[1]), Decimal(string: "21.33"))
    }

    func testLeansOnWhatTheUserActuallySpends() {
        let plan = BudgetPlanner.make(.init(
            income: 3000, fixed: [:], savings: 1000, everyday: ["groceries", "transport"],
            history: ["groceries": 100, "transport": 900]))
        let transport = plan.caps.first { $0.key == "transport" }?.monthly ?? 0
        let groceries = plan.caps.first { $0.key == "groceries" }?.monthly ?? 0
        XCTAssertGreaterThan(transport, groceries)
        XCTAssertGreaterThan(groceries, 0) // still gets a share
    }

    func testReportsShortfallWhenCostsAndSavingsExceedIncome() {
        let plan = BudgetPlanner.make(.init(
            income: 2000, fixed: ["housing": 1800], savings: 400, everyday: ["groceries"]))
        XCTAssertEqual(plan.shortBy, 200)
        XCTAssertTrue(plan.caps.isEmpty)
    }

    func testIgnoresFixedCategoriesInEverydayList() {
        let plan = BudgetPlanner.make(.init(income: 1000, fixed: [:], savings: 0, everyday: ["housing", "dining"]))
        XCTAssertEqual(plan.caps.map(\.key), ["dining"])
        XCTAssertEqual(plan.caps.first?.monthly, 1000)
    }

    func testAveragesByCategory() {
        let averages = BudgetPlanner.averages([("dining", 90), ("dining", 60), (nil, 500), ("transport", 30)], months: 3)
        XCTAssertEqual(averages["dining"], 50)
        XCTAssertEqual(averages["transport"], 10)
        XCTAssertNil(averages["other"])
    }
}
