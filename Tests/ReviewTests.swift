import Foundation
import XCTest
@testable import ForbrugCore

final class ReviewTests: XCTestCase {
    private func payment(_ id: String, _ text: String, day: String = "2026-03-05",
                         ore: Int = -4250, mcc: String? = nil) -> Posting {
        Posting(id: id, day: day, text: text, ore: ore, mcc: mcc)
    }

    func testReasonsAndMonthScope() throws {
        let clean = payment("a", "NETTO 121", mcc: "5411")
        let conflict = payment("b", "REMA 1000", mcc: "5812")
        let broad = payment("c", "Unlisted vendor", mcc: "5541")
        let obscure = payment("d", "VISA 7726364")
        let processor = payment("e", "MobilePay Anna")
        let unknown = payment("f", "Unlisted charge", day: "2026-02-28")
        let income = payment("g", "Refund", ore: 500)
        let transfer = payment("h", "Mellem egne konti")
        var ledger = Ledger()
        try ledger.merge([clean, conflict, broad, obscure, processor, unknown, income, transfer])
        let items = ledger.reviewItems()
        XCTAssertEqual(items.count, 5)
        XCTAssertEqual(ledger.reviewItems(month: "2026-03").count, 4)
        XCTAssertEqual(items.first { $0.id == "b" }?.reasons, [.conflict])
        XCTAssertEqual(items.first { $0.id == "c" }?.reasons, [.weak])
        XCTAssertEqual(items.first { $0.id == "d" }?.reasons, [.ambiguous])
        XCTAssertEqual(items.first { $0.id == "e" }?.reasons, [.ambiguous])
        XCTAssertEqual(items.first { $0.id == "f" }?.reasons, [.unknown])
        let detail = ledger.reviewContext(for: conflict)
        XCTAssertEqual(detail.item.category, .groceries)
        XCTAssertEqual(detail.suggestions.first?.category, .dining)
        ledger.classify(conflict, as: .groceries, remember: false)
        XCTAssertFalse(ledger.reviewItems().contains { $0.id == conflict.id })
        ledger.classify(broad, as: .travel, remember: true)
        XCTAssertFalse(ledger.reviewItems().contains { $0.id == broad.id })
        ledger.forget(broad.key)
        XCTAssertTrue(ledger.reviewItems().contains { $0.id == broad.id })
    }

    func testHistoryCanSuggestButNeverAutoClassifies() throws {
        var ledger = Ledger()
        let old = payment("a", "VISA Zed Orchard 3786", day: "2026-01-03")
        let new = payment("b", "ZED ORCHARD 9666")
        let similar = payment("c", "Zed Orchard 4948", day: "2026-02-05")
        try ledger.merge([old, new, similar])
        ledger.classify(old, as: .groceries, remember: false)
        XCTAssertEqual(ledger.reviewContext(for: new).suggestions.first?.category, .groceries)
        XCTAssertEqual(ledger.category(new), .review)
        ledger.classify(similar, as: .leisure, remember: false)
        XCTAssertTrue(ledger.reviewContext(for: new).suggestions.isEmpty)
        XCTAssertEqual(ledger.category(new), .review)
    }

    func testAliasesSurviveSyncWithoutChangingRawTextOrMatchingDifferentPunctuation() throws {
        var ledger = Ledger()
        let first = payment("x", "WOLT+")
        let second = payment("y", "wolt+", day: "2026-03-06")
        let other = payment("z", "Wolt")
        try ledger.merge([first, other])
        ledger.setPersonalName("  Monthly   delivery  ", for: first, remember: true)
        try ledger.merge([first, second])
        XCTAssertEqual(ledger.displayName(second), "Monthly delivery")
        XCTAssertEqual(ledger.displayName(other), "Wolt")
        ledger.setPersonalName("Just once", for: first, remember: false)
        ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(ledger.displayName(first), "Just once")
        XCTAssertEqual(ledger.displayName(second), "Monthly delivery")
        ledger.setPersonalName("", for: first, remember: false)
        XCTAssertNil(ledger.personalName(first))
        XCTAssertEqual(ledger.rows.first { $0.id == "x" }?.text, "WOLT+")
        XCTAssertEqual(ledger.category(first), .services)
        XCTAssertEqual(ledger.category(other), .dining)
    }

    func testCheckDuplicateNeverDropsRowsAndReopensForNewCopies() throws {
        let one = payment("a", "Netto")
        let two = payment("b", "netto")
        let different = payment("c", "Netto", ore: -300)
        var ledger = Ledger()
        try ledger.merge([one, two, different])
        XCTAssertEqual(ledger.reviewItems().count, 2)
        XCTAssertEqual(ledger.reviewContext(for: one).item.copies, 2)
        ledger.checkCopies(of: one, count: 2)
        ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        XCTAssertTrue(ledger.reviewItems().isEmpty)
        XCTAssertEqual(ledger.summary(month: one.month).total, 8800)
        try ledger.merge([payment("d", "Netto")])
        XCTAssertEqual(ledger.reviewItems().count, 3)
        XCTAssertEqual(ledger.rows.count, 4)
    }

    func testBatchOnlyAffectsPreviewedMatchingUnresolvedCharges() throws {
        let first = payment("a", "Zed Orchard")
        let second = payment("b", "zed  orchard", day: "2026-03-02")
        let manual = payment("c", "Zed Orchard", day: "2026-03-03")
        let otherCode = payment("d", "Zed Orchard", mcc: "9099")
        let income = payment("e", "Zed Orchard", ore: 100)
        let later = payment("f", "Zed Orchard", day: "2026-03-08")
        var ledger = Ledger()
        try ledger.merge([first, second, manual, otherCode, income])
        ledger.classify(manual, as: .other, remember: false)
        let preview = ledger.reviewContext(for: first)
        XCTAssertEqual(preview.matchingIDs, ["a", "b"])
        try ledger.merge([later])
        ledger.categorizeMatches(of: first, as: .dining, ids: preview.matchingIDs)
        XCTAssertEqual(ledger.category(first), .dining)
        XCTAssertEqual(ledger.category(second), .dining)
        XCTAssertEqual(ledger.category(manual), .other)
        XCTAssertEqual(ledger.category(otherCode), .review)
        XCTAssertEqual(ledger.category(income), .credit)
        XCTAssertEqual(ledger.category(later), .review)
        XCTAssertTrue(ledger.rules.isEmpty)
    }

    func testGenericGatewaysDoNotSuggestFromUnrelatedPayments() throws {
        var ledger = Ledger()
        let first = payment("a", "APPLE.COM/BILL")
        let second = payment("b", "APPLE.COM/BILL", day: "2026-03-06")
        try ledger.merge([first, second])
        ledger.classify(first, as: .leisure, remember: false)
        XCTAssertTrue(ledger.reviewContext(for: second).suggestions.isEmpty)
        XCTAssertTrue(ledger.reviewContext(for: second).matchingIDs.isEmpty)
    }
}
