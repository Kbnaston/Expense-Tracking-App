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
        let busy = Array(repeating: day, count: 6) + [date(2026, 5, 2)]
        XCTAssertEqual(AlertRules.busyDays(busy, threshold: 6, calendar: utc), [utc.startOfDay(for: day)])
        XCTAssertTrue(AlertRules.busyDays(Array(repeating: day, count: 5), threshold: 6, calendar: utc).isEmpty)
    }

    // MARK: Category mapping

    func testCategoryMapping() {
        func map(_ p: String?, _ d: String? = nil, _ amount: Double = 10) -> String {
            let result = CategoryMapper.map(primary: p, detailed: d, plaidAmount: amount)
            return "\(result.kind.rawValue):\(result.key)"
        }
        XCTAssertEqual(map("FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES"), "expense:groceries")
        XCTAssertEqual(map("FOOD_AND_DRINK", "FOOD_AND_DRINK_COFFEE"), "expense:dining")
        XCTAssertEqual(map("RENT_AND_UTILITIES", "RENT_AND_UTILITIES_RENT"), "expense:housing")
        XCTAssertEqual(map("RENT_AND_UTILITIES", "RENT_AND_UTILITIES_GAS_AND_ELECTRICITY"), "expense:utilities")
        XCTAssertEqual(map("ENTERTAINMENT", "ENTERTAINMENT_TV_AND_MOVIES"), "expense:subscriptions")
        XCTAssertEqual(map("INCOME", "INCOME_WAGES", -2000), "income:income")
        XCTAssertEqual(map("TRANSFER_OUT"), "transfer:other")
        XCTAssertEqual(map("LOAN_PAYMENTS", "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT"), "transfer:other")
        XCTAssertEqual(map("LOAN_PAYMENTS", "LOAN_PAYMENTS_MORTGAGE_PAYMENT"), "expense:housing")
        XCTAssertEqual(map("GENERAL_MERCHANDISE", nil, -25), "income:income") // refund
        XCTAssertEqual(map(nil), "expense:other")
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
                      kind: "expense", amount: Decimal(string: "4.75")!, currency: "USD", pending: false, excluded: false, note: ""),
            ExportRow(date: date(2026, 4, 1, 12, 0, calendar: local), merchant: "Payroll", category: "Income", account: "Checking",
                      kind: "income", amount: 2000, currency: "USD", pending: true, excluded: false, note: "April"),
        ]
        let lines = CSVExporter.csv(rows).components(separatedBy: "\r\n")
        XCTAssertEqual(lines[0], CSVExporter.header.joined(separator: ","))
        XCTAssertEqual(lines[1], "2026-04-03,Café,Dining,Card,expense,-4.75,USD,no,no,")
        XCTAssertEqual(lines[2], "2026-04-01,Payroll,Income,Checking,income,2000,USD,yes,no,April")
    }

    func testMoneyConversionIsExact() {
        XCTAssertEqual(Decimal.money(0.1 + 0.2), Decimal(string: "0.3"))
        XCTAssertEqual(Decimal.money(19.99), Decimal(string: "19.99"))
    }

    // MARK: Bank sync parsing

    private func remote(date: String = "2026-11-20", datetime: String? = nil) -> RemoteTransaction {
        RemoteTransaction(id: "t", accountId: "a", amount: 10, currency: "USD", date: date, authorizedDate: nil,
                          datetime: datetime, name: "Shop", merchantName: nil, pending: false, category: nil, categoryDetailed: nil)
    }

    func testParseDatePrefersPreciseTime() {
        let (parsed, precise) = BankSyncService.parseDate(remote(datetime: "2026-11-19T15:04:05Z"))
        XCTAssertTrue(precise)
        XCTAssertEqual(parsed, date(2026, 11, 19, 15, 4).addingTimeInterval(5))
    }

    func testParseDateFallsBackToNoon() {
        let (parsed, precise) = BankSyncService.parseDate(remote(), calendar: utc)
        XCTAssertFalse(precise)
        XCTAssertEqual(parsed, date(2026, 11, 20, 12))
    }

    func testAccountKindMapping() {
        func kind(_ type: String, _ subtype: String?) -> AccountKind {
            BankSyncService.kind(for: RemoteAccount(id: "1", itemId: "i", institutionName: nil, name: "x", officialName: nil, mask: nil,
                                                    type: type, subtype: subtype, currentBalance: nil, availableBalance: nil,
                                                    creditLimit: nil, currency: "USD"))
        }
        XCTAssertEqual(kind("depository", "checking"), .checking)
        XCTAssertEqual(kind("depository", "savings"), .savings)
        XCTAssertEqual(kind("depository", "paypal"), .wallet)
        XCTAssertEqual(kind("credit", "credit card"), .credit)
        XCTAssertEqual(kind("loan", "mortgage"), .loan)
        XCTAssertEqual(kind("investment", "401k"), .investment)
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
