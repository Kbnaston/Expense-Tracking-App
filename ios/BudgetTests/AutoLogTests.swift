import SwiftData
import XCTest
@testable import Budget

@MainActor
final class AutoLogTests: XCTestCase {
    // MARK: Amounts

    func testReadsCommonAmountFormats() {
        XCTAssertEqual(AutoLog.parseAmount("12.5"), Decimal(string: "12.5"))
        XCTAssertEqual(AutoLog.parseAmount("$12.50"), Decimal(string: "12.5"))
        XCTAssertEqual(AutoLog.parseAmount("SGD 1,234.56"), Decimal(string: "1234.56"))
        XCTAssertEqual(AutoLog.parseAmount("1.234,56 €"), Decimal(string: "1234.56"))
        XCTAssertEqual(AutoLog.parseAmount("12,50 €"), Decimal(string: "12.5"))
        XCTAssertEqual(AutoLog.parseAmount("1,234"), 1234)
        XCTAssertEqual(AutoLog.parseAmount("-$8.00"), 8)
    }

    func testRejectsMissingOrZeroAmounts() {
        XCTAssertNil(AutoLog.parseAmount(""))
        XCTAssertNil(AutoLog.parseAmount("abc"))
        XCTAssertNil(AutoLog.parseAmount("$0.00"))
    }

    // MARK: Categories

    func testGuessesCategoryFromMerchantName() {
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "STARBUCKS #1234"), "dining")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "McDonald's"), "dining")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "Uber Eats"), "dining")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "Uber Trip"), "transport")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "NTUC FairPrice"), "groceries")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "Whole Foods Market"), "groceries")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "Netflix.com"), "subscriptions")
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "Watsons"), "health")
    }

    func testMatchesWholeWordsOnly() {
        XCTAssertEqual(AutoLog.keywordCategoryKey(for: "The Barber Shop"), "personal")
        XCTAssertNil(AutoLog.keywordCategoryKey(for: "Zxqv Ltd"))
    }

    func testLearnsFromThePastAndPrefersTheUsersChoice() {
        let food = UUID(), fun = UUID(), now = Date.now
        let history = [
            AutoLog.Past(merchant: "Joe's Corner #12", categoryID: food, userCategorized: false, date: now),
            AutoLog.Past(merchant: "JOE'S CORNER #40", categoryID: fun, userCategorized: true, date: now.addingTimeInterval(-86_400)),
        ]
        XCTAssertEqual(AutoLog.learnedCategory(for: "Joe's Corner #7", history: history), fun)
        XCTAssertNil(AutoLog.learnedCategory(for: "Somewhere else", history: history))
    }

    // MARK: Accounts

    func testMatchesCardToAccount() {
        let visa = UUID(), apple = UUID(), savings = UUID()
        let accounts = [
            AutoLog.AccountInfo(id: visa, name: "Everyday Visa", institution: "DBS", mask: "4821"),
            AutoLog.AccountInfo(id: apple, name: "Apple Card", institution: nil, mask: nil),
            AutoLog.AccountInfo(id: savings, name: "Savings", institution: "OCBC", mask: nil),
        ]
        XCTAssertEqual(AutoLog.matchAccount(card: "DBS Visa ••4821", accounts: accounts), visa)
        XCTAssertEqual(AutoLog.matchAccount(card: "Apple Card", accounts: accounts), apple)
        XCTAssertEqual(AutoLog.matchAccount(card: "OCBC 365", accounts: accounts), savings)
        XCTAssertNil(AutoLog.matchAccount(card: "Amex Gold", accounts: accounts))
        XCTAssertNil(AutoLog.matchAccount(card: nil, accounts: accounts))
    }

    // MARK: Duplicates

    func testSpotsTheSamePaymentTwice() {
        let now = Date.now
        let recent: [(amount: Decimal, merchant: String, date: Date)] = [(12.5, "Starbucks #1", now.addingTimeInterval(-30))]
        XCTAssertTrue(AutoLog.isDuplicate(amount: 12.5, merchant: "STARBUCKS #1", at: now, recent: recent))
        XCTAssertFalse(AutoLog.isDuplicate(amount: 13, merchant: "Starbucks #1", at: now, recent: recent))
        XCTAssertFalse(AutoLog.isDuplicate(amount: 12.5, merchant: "Starbucks #1", at: now.addingTimeInterval(600), recent: recent))
    }

    // MARK: Saving

    func testRecordsAnExpenseAndUpdatesTheAccount() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AutoLogTests-\(UUID())")!)
        settings.plusActive = true
        let card = Account(name: "Everyday Visa", kind: .credit, balance: 100, currencyCode: "USD")
        card.mask = "4821"
        context.insert(card)
        try context.save()

        let outcome = try ApplePayLogger.record(amount: "$4.80", merchant: " Starbucks  #22 ", card: "Visa ••4821",
                                                context: context, settings: settings)
        guard case .added(let entry) = outcome else { return XCTFail("Expected a new entry") }
        XCTAssertEqual(entry.amount, Decimal(string: "4.8"))
        XCTAssertEqual(entry.merchant, "Starbucks #22")
        XCTAssertEqual(entry.category?.key, "dining")
        XCTAssertEqual(entry.account?.id, card.id)
        XCTAssertEqual(card.balance, Decimal(string: "104.8"))

        // The automation firing again straight away doesn't add it twice.
        let again = try ApplePayLogger.record(amount: "4.80", merchant: "Starbucks #22", card: "Visa ••4821",
                                              context: context, settings: settings)
        guard case .duplicate = again else { return XCTFail("Expected a duplicate") }
        XCTAssertEqual(card.balance, Decimal(string: "104.8"))
    }

    func testRemembersNewCardsAndSkipsTurnedOffOnes() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AutoLogTests-\(UUID())")!)
        settings.plusActive = true

        _ = try ApplePayLogger.record(amount: "10", merchant: "Cafe", card: " Work  Amex ", context: context, settings: settings)
        XCTAssertEqual(settings.walletCards.map(\.name), ["Work Amex"])
        XCTAssertTrue(settings.walletCards[0].isTracked)

        settings.walletCards[0].isTracked = false
        let outcome = try ApplePayLogger.record(amount: "20", merchant: "Shop", card: "WORK AMEX", context: context, settings: settings)
        guard case .skipped(let card) = outcome else { return XCTFail("Expected the card to be skipped") }
        XCTAssertEqual(card, "WORK AMEX")
        XCTAssertEqual(settings.walletCards.count, 1)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LedgerEntry>()), 1)
    }

    func testUsesTheAccountChosenForTheCard() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AutoLogTests-\(UUID())")!)
        settings.plusActive = true
        let visa = Account(name: "Visa", kind: .credit, balance: 0, currencyCode: "USD")
        let savings = Account(name: "Savings", kind: .savings, balance: 500, currencyCode: "USD")
        context.insert(visa)
        context.insert(savings)
        settings.walletCards = [WalletCard(key: AutoLog.matchKey("My Visa"), name: "My Visa", accountID: savings.id, lastUsed: .distantPast)]

        let outcome = try ApplePayLogger.record(amount: "25", merchant: "Shop", card: "My Visa", context: context, settings: settings)
        guard case .added(let entry) = outcome else { return XCTFail("Expected a new entry") }
        XCTAssertEqual(entry.account?.id, savings.id) // the choice beats the name match with "Visa"
        XCTAssertEqual(savings.balance, 475)
        XCTAssertEqual(visa.balance, 0)
    }

    func testTakesFromTheOnlyAccountWhenNothingElseMatches() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AutoLogTests-\(UUID())")!)
        settings.plusActive = true
        let everyday = Account(name: "Everyday", kind: .checking, balance: 100, currencyCode: "USD")
        context.insert(everyday)

        let outcome = try ApplePayLogger.record(amount: "12.50", merchant: "Grab", card: "Unknown Card", context: context, settings: settings)
        guard case .added(let entry) = outcome else { return XCTFail("Expected a new entry") }
        XCTAssertEqual(entry.account?.id, everyday.id)
        XCTAssertEqual(everyday.balance, Decimal(string: "87.5"))
    }

    func testUnreadableAmountThrows() throws {
        let container = try Persistence.inMemory()
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AutoLogTests-\(UUID())")!)
        settings.plusActive = true
        XCTAssertThrowsError(try ApplePayLogger.record(amount: "free", merchant: "Shop", card: nil,
                                                       context: container.mainContext, settings: settings))
    }

    func testExplainsWhyAPurchaseWasNotAdded() throws {
        let container = try Persistence.inMemory()
        let settings = AppSettings(defaults: UserDefaults(suiteName: "AutoLogTests-\(UUID())")!)
        let locked = try ApplePayLogger.record(amount: "5", merchant: "Cafe", card: nil, context: container.mainContext, settings: settings)
        XCTAssertTrue(locked.needsTelling)
        XCTAssertTrue(ApplePayLogger.message(for: locked, settings: settings).contains("Pebble Plus"))

        settings.plusActive = true
        settings.applePayEnabled = false
        let paused = try ApplePayLogger.record(amount: "5", merchant: "Cafe", card: nil, context: container.mainContext, settings: settings)
        XCTAssertTrue(paused.needsTelling)
        XCTAssertFalse(paused.isAdded)
        XCTAssertTrue(ApplePayLogger.message(for: paused, settings: settings).contains("turned off"))

        settings.applePayEnabled = true
        let added = try ApplePayLogger.record(amount: "5", merchant: "Cafe", card: nil, context: container.mainContext, settings: settings)
        XCTAssertTrue(added.isAdded)
        XCTAssertFalse(added.needsTelling)
        XCTAssertTrue(ApplePayLogger.message(for: added, settings: settings).contains("Cafe"))
    }
}
