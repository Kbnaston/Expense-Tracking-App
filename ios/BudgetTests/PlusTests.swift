import SwiftData
import XCTest
@testable import Budget

@MainActor
final class PlusTests: XCTestCase {
    func testFreeUsersGetTwoGoals() {
        XCTAssertTrue(PlusRules.canAddGoal(existing: 0, isPlus: false))
        XCTAssertTrue(PlusRules.canAddGoal(existing: 1, isPlus: false))
        XCTAssertFalse(PlusRules.canAddGoal(existing: 2, isPlus: false))
        XCTAssertTrue(PlusRules.canAddGoal(existing: 12, isPlus: true))
    }

    func testFreeUsersGetPebbleAndCoral() {
        XCTAssertTrue(PlusRules.canUse(.pebble, isPlus: false))
        XCTAssertTrue(PlusRules.canUse(.coral, isPlus: false))
        XCTAssertFalse(PlusRules.canUse(.ocean, isPlus: false))
        XCTAssertFalse(PlusRules.canUse(.rose, isPlus: false))
        for theme in AccentTheme.allCases { XCTAssertTrue(PlusRules.canUse(theme, isPlus: true)) }
    }

    func testApplePayNeedsPlus() throws {
        let container = try Persistence.inMemory()
        let context = container.mainContext
        let settings = AppSettings(defaults: UserDefaults(suiteName: "PlusTests-\(UUID())")!)
        settings.plusActive = false

        let outcome = try ApplePayLogger.record(amount: "4.80", merchant: "Cafe", card: "Visa ••4821",
                                                context: context, settings: settings)
        guard case .needsPlus = outcome else { return XCTFail("Expected Plus to be required") }
        XCTAssertTrue(try context.fetch(FetchDescriptor<LedgerEntry>()).isEmpty)
    }

    func testEveryFeatureIsDescribed() {
        for feature in PlusFeature.allCases {
            XCTAssertFalse(feature.title.isEmpty)
            XCTAssertFalse(feature.detail.isEmpty)
        }
    }
}
