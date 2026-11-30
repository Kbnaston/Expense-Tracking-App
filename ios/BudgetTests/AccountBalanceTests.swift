import XCTest
@testable import Budget

@MainActor
final class AccountBalanceTests: XCTestCase {
    func testExpenseLowersBankBalanceAndIncomeRaisesIt() {
        let wallet = Account(name: "Wallet", kind: .cash, balance: 100, currencyCode: "USD")
        AccountBalance.apply(kind: .expense, amount: 24.5, to: wallet)
        XCTAssertEqual(wallet.balance, 75.5)
        AccountBalance.apply(kind: .income, amount: 50, to: wallet)
        XCTAssertEqual(wallet.balance, 125.5)
    }

    func testCardSpendingIncreasesAmountOwed() {
        let card = Account(name: "Card", kind: .credit, balance: 200, currencyCode: "USD")
        AccountBalance.apply(kind: .expense, amount: 30, to: card)
        XCTAssertEqual(card.balance, 230)
        AccountBalance.apply(kind: .income, amount: 100, to: card) // a payment
        XCTAssertEqual(card.balance, 130)
    }

    func testReversingUndoesTheChange() {
        let wallet = Account(name: "Wallet", kind: .cash, balance: 100, currencyCode: "USD")
        AccountBalance.apply(kind: .expense, amount: 40, to: wallet)
        AccountBalance.apply(kind: .expense, amount: 40, to: wallet, reversing: true)
        XCTAssertEqual(wallet.balance, 100)
    }

    func testLinkedAccountsAndTransfersAreLeftAlone() {
        let bank = Account(name: "Bank", kind: .checking, balance: 500, currencyCode: "USD")
        bank.plaidAccountId = "acc_1"
        AccountBalance.apply(kind: .expense, amount: 20, to: bank)
        XCTAssertEqual(bank.balance, 500, "Linked balances come from the bank")

        let cash = Account(name: "Cash", kind: .cash, balance: 50, currencyCode: "USD")
        AccountBalance.apply(kind: .transfer, amount: 20, to: cash)
        XCTAssertEqual(cash.balance, 50)
    }
}
