import XCTest
@testable import Budget

@MainActor
final class BudgetLogicTests: XCTestCase {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, calendar: Calendar? = nil) -> Date {
        (calendar ?? utc).date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: Bills

    func testMonthlyAdvanceClampsToEndOfShortMonth() {
        let next = BillSchedule.advance(date(2026, 1, 31), by: .monthly, calendar: utc)
        XCTAssertEqual(utc.component(.month, from: next), 2)
        XCTAssertEqual(utc.component(.day, from: next), 28)
    }

    func testOtherFrequencies() {
        let start = date(2026, 3, 1)
        XCTAssertEqual(BillSchedule.advance(start, by: .weekly, calendar: utc), date(2026, 3, 8))
        XCTAssertEqual(BillSchedule.advance(start, by: .biweekly, calendar: utc), date(2026, 3, 15))
        XCTAssertEqual(BillSchedule.advance(start, by: .quarterly, calendar: utc), date(2026, 6, 1))
        XCTAssertEqual(BillSchedule.advance(start, by: .yearly, calendar: utc), date(2027, 3, 1))
    }

    func testReminderDate() {
        XCTAssertEqual(BillSchedule.reminderDate(due: date(2026, 3, 10, 18), daysBefore: 2, calendar: utc), date(2026, 3, 8, 9))
        XCTAssertEqual(BillSchedule.reminderDate(due: date(2026, 3, 10), daysBefore: 0, calendar: utc), date(2026, 3, 10, 9))
        XCTAssertNil(BillSchedule.reminderDate(due: date(2026, 3, 10), daysBefore: -1, calendar: utc))
    }

    func testMonthlyCostNormalisation() {
        XCTAssertEqual(BillSchedule.monthlyCost(amount: 12, frequency: .weekly), 52)
        XCTAssertEqual(BillSchedule.monthlyCost(amount: 120, frequency: .yearly), 10)
        XCTAssertEqual(BillSchedule.monthlyCost(amount: 90, frequency: .quarterly), 30)
        XCTAssertEqual(BillSchedule.monthlyCost(amount: 50, frequency: .monthly), 50)
    }

    // MARK: Goals

    func testGoalProgressIsClamped() {
        XCTAssertEqual(GoalMath.progress(saved: 250, target: 1000), 0.25, accuracy: 0.0001)
        XCTAssertEqual(GoalMath.progress(saved: 1500, target: 1000), 1)
        XCTAssertEqual(GoalMath.progress(saved: -10, target: 1000), 0)
        XCTAssertEqual(GoalMath.progress(saved: 10, target: 0), 0)
    }

    func testMonthlyNeeded() {
        let now = date(2026, 1, 1)
        XCTAssertEqual(GoalMath.monthlyNeeded(target: 1200, saved: 0, deadline: date(2026, 7, 1), now: now, calendar: utc), 200)
        XCTAssertEqual(GoalMath.monthlyNeeded(target: 1200, saved: 1200, deadline: date(2026, 7, 1), now: now, calendar: utc), 0)
        XCTAssertEqual(GoalMath.monthlyNeeded(target: 500, saved: 0, deadline: date(2026, 1, 10), now: now, calendar: utc), 500)
        XCTAssertNil(GoalMath.monthlyNeeded(target: 1200, saved: 0, deadline: nil, now: now, calendar: utc))
    }

    // MARK: Alerts

    func testBudgetAlertLevels() {
        XCTAssertNil(AlertRules.level(spent: 79, limit: 100, warningThreshold: 0.8))
        XCTAssertEqual(AlertRules.level(spent: 80, limit: 100, warningThreshold: 0.8), .warning)
        XCTAssertEqual(AlertRules.level(spent: 100, limit: 100, warningThreshold: 0.8), .exceeded)
        XCTAssertEqual(AlertRules.level(spent: 140, limit: 100, warningThreshold: 0.8), .exceeded)
        XCTAssertNil(AlertRules.level(spent: 50, limit: 0, warningThreshold: 0.8))
    }

    func testFixedCostsSkipBudgetAlerts() {
        for key in DefaultData.fixedCostKeys {
            XCTAssertTrue(AlertRules.skipsBudgetAlerts(categoryKey: key), key)
        }
        XCTAssertFalse(AlertRules.skipsBudgetAlerts(categoryKey: "groceries"))
        XCTAssertFalse(AlertRules.skipsBudgetAlerts(categoryKey: nil))
    }

    func testRapidPurchaseBurst() {
        let t = date(2026, 5, 1, 14)
        XCTAssertTrue(AlertRules.hasRapidBurst([t, t.addingTimeInterval(120), t.addingTimeInterval(540)]))
        XCTAssertFalse(AlertRules.hasRapidBurst([t, t.addingTimeInterval(400), t.addingTimeInterval(1200)]))
        XCTAssertFalse(AlertRules.hasRapidBurst([t, t.addingTimeInterval(10)]))
        // Order shouldn't matter.
        XCTAssertTrue(AlertRules.hasRapidBurst([t.addingTimeInterval(3600), t.addingTimeInterval(60), t, t.addingTimeInterval(300)]))
    }

    func testBusyDays() {
        let day = date(2026, 5, 1, 12)
        let busy = Array(repeating: day, count: 8) + [date(2026, 5, 2)]
        XCTAssertEqual(AlertRules.busyDays(busy, calendar: utc), [utc.startOfDay(for: day)])
        // 7 in a day is no longer enough: the default needs 8.
        XCTAssertTrue(AlertRules.busyDays(Array(repeating: day, count: 7), calendar: utc).isEmpty)
    }

    // MARK: Export

    func testCSVEscaping() {
        XCTAssertEqual(CSVExporter.escape("Plain"), "Plain")
        XCTAssertEqual(CSVExporter.escape("Smith, Jones"), "\"Smith, Jones\"")
        XCTAssertEqual(CSVExporter.escape("He said \"hi\""), "\"He said \"\"hi\"\"\"")
        XCTAssertEqual(CSVExporter.escape("=HYPERLINK(\"x\")"), "\"'=HYPERLINK(\"\"x\"\")\"")
        XCTAssertEqual(CSVExporter.escape("@SUM(A1)"), "'@SUM(A1)")
        XCTAssertEqual(CSVExporter.escape("-12.50"), "-12.50") // numbers are left alone
    }

    func testCSVSignsAndHeader() {
        let local = Calendar.current
        let rows = [
            ExportRow(date: date(2026, 4, 3, 12, 0, calendar: local), merchant: "Café", category: "Dining", account: "Card",
                      kind: "expense", amount: Decimal(string: "4.75")!, currency: "USD", excluded: false, note: ""),
            ExportRow(date: date(2026, 4, 1, 12, 0, calendar: local), merchant: "Payroll", category: "Income", account: "Checking",
                      kind: "income", amount: 2000, currency: "USD", excluded: false, note: "April"),
        ]
        let lines = CSVExporter.csv(rows).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], CSVExporter.header.joined(separator: ","))
        XCTAssertEqual(lines[1], "2026-04-03,Café,Dining,Card,expense,-4.75,USD,no,")
        XCTAssertEqual(lines[2], "2026-04-01,Payroll,Income,Checking,income,2000,USD,no,April")
    }

    func testMoneyConversionIsExact() {
        XCTAssertEqual(Decimal.money(0.1 + 0.2), Decimal(string: "0.3"))
        XCTAssertEqual(Decimal.money(19.99), Decimal(string: "19.99"))
    }

    // MARK: Legal rendering

    func testMarkdownParsing() {
        let blocks = MarkdownBlock.parse("# Title\n\n## Section\nLine one\nLine two\n\n- Bullet\n> Note")
        XCTAssertEqual(blocks.count, 4) // H1 is dropped (shown as the navigation title)
        guard case .heading(2, "Section") = blocks[0] else { return XCTFail("expected heading") }
        guard case .paragraph("Line one\nLine two") = blocks[1] else { return XCTFail("expected paragraph") }
        guard case .bullet("Bullet") = blocks[2] else { return XCTFail("expected bullet") }
        guard case .quote("Note") = blocks[3] else { return XCTFail("expected quote") }
    }
}
