import Foundation
import XCTest
@testable import ForbrugCore

final class InsightsTests: XCTestCase {
    private func report(_ month: String, _ fixtures: [(String, String, Int)], asOf: String = "2026-07-12") throws -> SpendingInsights {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: asOf + "T12:00:00Z"))
        var ledger = Ledger()
        try ledger.merge(fixtures.enumerated().map { index, item in
            Posting(id: String(index), day: item.0, text: item.1, ore: item.2)
        })
        return SpendingInsights(ledger: ledger, month: month, now: now)
    }

    func testSharedSavedRangeAcrossYearBoundary() throws {
        let result = try report("2026-01", [
            ("2025-12-05", "Netto", -5_000), ("2025-12-12", "Wolt", -2_000),
            ("2025-12-13", "IKEA", -40_000), ("2026-01-03", "Netto", -10_000),
            ("2026-01-05", "Netto", -6_000), ("2026-01-12", "Spotify", -1_000),
            ("2026-01-13", "Netto", -2_000)
        ], asOf: "2026-01-12")
        let comparison = try XCTUnwrap(result.comparison)
        XCTAssertEqual(comparison.previousMonth, "2025-12")
        XCTAssertEqual(comparison.start, 5)
        XCTAssertEqual(comparison.end, 12)
        XCTAssertEqual(comparison.total, 7_000)
        XCTAssertEqual(comparison.earlier, 7_000)
        XCTAssertEqual(result.month.total, 19_000)
        XCTAssertEqual(comparison.changes.first?.group, .dining)
        XCTAssertEqual(comparison.changes.first?.difference, -2_000)
        XCTAssertEqual(comparison.changes.reduce(0) { $0 + $1.difference }, comparison.difference)
    }

    func testLeapFebruaryAndCalendarOffset() throws {
        let rows = [("2024-02-01", "Løn", 200_000), ("2024-02-29", "Netto", -500),
                    ("2024-03-29", "Netto", -600), ("2024-03-31", "Netto", -700)]
        let feb = try report("2024-02", rows)
        XCTAssertEqual(feb.days.count, 29)
        XCTAssertEqual(feb.days.last?.total, 500)
        XCTAssertEqual(feb.calendarOffset, 3) // Thursday, Monday-first
        let march = try report("2024-03", rows)
        XCTAssertEqual(march.comparison?.end, 29)
        XCTAssertEqual(march.comparison?.difference, 100)
        XCTAssertEqual(march.days.reduce(0) { $0 + $1.total }, march.month.total)
    }

    func testUnrecordedMonthsNeverBecomeZeroComparisons() throws {
        let result = try report("2026-03", [("2026-01-01", "Netto", -500), ("2026-03-20", "Wolt", -2_000)])
        XCTAssertNil(result.comparison)
        XCTAssertEqual(result.history[4].coverage, .missing)
        XCTAssertEqual(result.month.coverage, .partial)
        XCTAssertTrue(result.rises.isEmpty)
        let sparse = try report("2026-03", [("2026-02-27", "Wolt", -500), ("2026-03-05", "Wolt", -1_000)])
        XCTAssertNil(sparse.comparison)
        XCTAssertNil(try report("2026-03", []).comparison)
    }

    func testMerchantTotalsRespectCorrectionsAndNicknames() throws {
        let rows = [
            Posting(id: "1", day: "2026-03-03", text: "Netto Vesterbro", ore: -300),
            Posting(id: "2", day: "2026-04-04", text: "NETTO421", ore: -500),
            Posting(id: "3", day: "2026-04-05", text: "Kort 0001", ore: -100),
            Posting(id: "4", day: "2026-04-06", text: "Netto", ore: 500),
            Posting(id: "5", day: "2026-04-07", text: "Netto", ore: -800)
        ]
        var ledger = Ledger()
        try ledger.merge(rows)
        ledger.setPersonalName("Netto", for: rows[2], remember: false)
        ledger.classify(rows[4], as: .transfer, remember: false)
        let result = SpendingInsights(ledger: ledger, month: "2026-04")
        XCTAssertEqual(result.month.total, ledger.summary(month: "2026-04").total)
        XCTAssertEqual(result.merchants.first?.total, 600)
        XCTAssertEqual(result.allMerchants.count, 1)
        XCTAssertEqual(result.allMerchants.first?.total, 900)
    }

    func testRisingCategoriesAndUnusualAmountsNeedHistory() throws {
        let rows = [("2026-01-01", "Netto", -5_000), ("2026-01-13", "Netto", -6_000),
                    ("2026-02-01", "Netto", -8_000), ("2026-02-10", "Netto", -8_000),
                    ("2026-03-01", "Netto", -9_000), ("2026-03-29", "Netto", -17_000),
                    ("2026-04-01", "Netto", -18_000), ("2026-04-03", "Netto", -17_999),
                    ("2026-04-04", "IKEA", -2_000_000)]
        let result = try report("2026-04", rows)
        XCTAssertEqual(result.rises.map(\.group), [.groceries])
        XCTAssertEqual(result.rises.first?.difference, 15_000)
        XCTAssertEqual(result.standouts.count, 1)
        XCTAssertEqual(result.standouts.first?.median, 8_000)
        XCTAssertEqual(result.standouts.first?.payment.amount, 18_000)
        let gap = try report("2026-04", rows.filter { !$0.0.hasPrefix("2026-02") })
        XCTAssertTrue(gap.standouts.isEmpty)
        XCTAssertTrue(gap.rises.isEmpty)
    }
}
