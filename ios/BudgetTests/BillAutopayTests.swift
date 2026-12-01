import SwiftData
import XCTest
@testable import Budget

@MainActor
final class BillAutopayTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private func day(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }

    func testFindsEveryDueDateUpToToday() {
        let (due, next) = BillAutopay.dueDates(from: day(10, 5), frequency: .monthly, now: day(12, 5), calendar: calendar)
        XCTAssertEqual(due, [day(10, 5), day(11, 5), day(12, 5)])
        XCTAssertEqual(next, calendar.date(byAdding: .month, value: 1, to: day(12, 5)))
    }

    func testNothingDueYet() {
        let (due, next) = BillAutopay.dueDates(from: day(12, 20), frequency: .monthly, now: day(12, 5), calendar: calendar)
        XCTAssertTrue(due.isEmpty)
        XCTAssertEqual(next, day(12, 20))
    }

    func testPaysFromTheLinkedAccountAndMovesTheDateOn() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let account = Account(name: "Everyday", kind: .checking, balance: 2000, currencyCode: "USD")
        let rent = Bill(name: "Rent", amount: 1500, nextDueDate: day(12, 1), frequency: .monthly, isAutoPay: true)
        let manual = Bill(name: "Gym", amount: 40, nextDueDate: day(12, 1), frequency: .monthly, isAutoPay: false)
        context.insert(account); context.insert(rent); context.insert(manual)
        rent.payFrom = account
        manual.payFrom = account

        let paid = BillAutopay.run(context: context, now: day(12, 3), calendar: calendar)
        XCTAssertEqual(paid.count, 1)
        XCTAssertEqual(paid.first?.merchant, "Rent")
        XCTAssertEqual(account.balance, 500)
        XCTAssertEqual(rent.nextDueDate, calendar.date(byAdding: .month, value: 1, to: day(12, 1)))
        XCTAssertEqual(manual.nextDueDate, day(12, 1)) // not autopay: left alone

        // Running again the same day pays nothing more.
        XCTAssertTrue(BillAutopay.run(context: context, now: day(12, 3), calendar: calendar).isEmpty)
        XCTAssertEqual(account.balance, 500)
    }
}
