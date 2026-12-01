import XCTest
@testable import Budget

final class HelpArticleTests: XCTestCase {
    private func topResult(_ query: String) -> String? { HelpArticle.search(query).first?.id }

    func testFindsByQuestionWords() {
        XCTAssertEqual(topResult("safe to spend"), "safe-to-spend")
        XCTAssertEqual(topResult("export"), "export")
    }

    func testFindsByKeywordsNotInTheQuestion() {
        XCTAssertEqual(topResult("csv"), "export")
        XCTAssertEqual(topResult("touch id"), "face-id")
        XCTAssertTrue(HelpArticle.search("deduct").map(\.id).contains("autopay"))
    }

    func testMatchesTheStartOfAWordAndPlurals() {
        XCTAssertFalse(HelpArticle.search("subscr").isEmpty)
        XCTAssertEqual(Set(HelpArticle.search("bills").map(\.id)), Set(HelpArticle.search("bill").map(\.id)))
    }

    func testIgnoresCaseFillerWordsAndPunctuation() {
        XCTAssertEqual(topResult("How do I EXPORT my data?"), "export")
        XCTAssertTrue(HelpArticle.search("how do i").isEmpty)
        XCTAssertTrue(HelpArticle.search("   ").isEmpty)
    }

    func testApplePayInAppQuestionIsFound() {
        XCTAssertEqual(topResult("tada"), "apple-pay-in-app")
        XCTAssertEqual(topResult("apple pay not added"), "apple-pay-in-app")
    }

    func testEveryWordMustMatch() {
        XCTAssertTrue(HelpArticle.search("budget xylophone").isEmpty)
    }

    func testContentIsWellFormed() {
        let ids = HelpArticle.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Article ids must be unique")
        XCTAssertEqual(HelpArticle.popular.count, HelpArticle.popularIDs.count, "Every popular id must exist")
        for topic in HelpArticle.Topic.allCases {
            XCTAssertTrue(HelpArticle.all.contains { $0.topic == topic }, "\(topic.rawValue) has no questions")
        }
    }
}
