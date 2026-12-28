import Foundation
import XCTest
@testable import ForbrugCore

final class RecurringTests: XCTestCase {
    private func report(_ entries: [(String, String, Int)], today: String,
                        state: RecurrenceState = RecurrenceState()) throws -> RecurrenceReport {
        var ledger = Ledger()
        try ledger.merge(entries.enumerated().map { index, entry in
            Posting(id: String(index), day: entry.0, text: entry.1, ore: entry.2)
        })
        return RecurrenceReport(ledger: ledger, state: state, today: today)
    }

    func testMonthlyAliasesChangeAndEndOfMonth() throws {
        let result = try report([
            ("2025-01-31", "VISA SPOTIFY 1337", -9900),
            ("2025-02-28", "Spotify 34", -10900),
            ("2025-02-28", "Spotify return", 9900),
            ("2025-03-31", "Spotify", -10900) // future entry
        ], today: "2025-03-01")
        let item = try XCTUnwrap(result.subscriptions.first)
        XCTAssertEqual(item.cadence, .monthly)
        XCTAssertEqual(item.history.count, 2)
        XCTAssertEqual(item.nextDay, "2025-03-31")
        XCTAssertEqual(item.changeOre, 1000)
        XCTAssertEqual(result.monthlyOre, 10900)
        XCTAssertEqual(result.annualOre, 130800)
        XCTAssertEqual(result.upcoming.map(\.day), ["2025-03-31"])
    }

    func testQuarterlyBillsAndAnnualEstimates() throws {
        let result = try report([
            ("2024-12-03", "Forsikring Plus", -120099), ("2025-12-03", "Forsikring Plus", -120099),
            ("2025-09-10", "Norlys", -75000), ("2025-12-12", "Norlys", -73500)
        ], today: "2025-12-15")
        XCTAssertEqual(result.bills.map(\.cadence), [.quarterly, .yearly])
        XCTAssertEqual(result.bills.first?.changeOre, -1500)
        XCTAssertEqual(result.subscriptions.count, 0)
        XCTAssertEqual(result.annualOre, 414099)
        XCTAssertEqual(result.monthlyOre, 34508)
        XCTAssertTrue(result.upcoming.isEmpty)
    }

    func testMultipleWeeklyPaymentsAndSeparateDateWindows() throws {
        let result = try report([
            ("2025-06-02", "Spotify", -5000), ("2025-06-09", "Spotify", -5000),
            ("2025-06-16", "Spotify", -5000)
        ], today: "2025-06-23")
        XCTAssertEqual(result.subscriptions.first?.cadence, .weekly)
        XCTAssertEqual(result.upcoming.map(\.day),
                       ["2025-06-23", "2025-06-30", "2025-07-07", "2025-07-14", "2025-07-21"])
        XCTAssertEqual(result.expected(from: "2025-06-23", until: "2025-06-30").map(\.day), ["2025-06-23"])
        XCTAssertEqual(result.expected(from: "2025-06-30", until: "2025-07-01").map(\.ore), [5000])
        XCTAssertEqual(result.annualOre, 260000)
    }

    func testNoOrdinaryShopsGatewaysTransfersCreditsOrIsolatedCharges() throws {
        var entries = [(String, String, Int)]()
        for day in ["2025-09-10", "2025-10-10", "2025-11-10"] {
            for name in ["Netto", "Til opsparing", "MobilePay Anna", "Apple.com/bill", "PayPal", "1234", "VISA 1234"] {
                entries.append((day, name, -8800))
            }
            entries.append((day, "Spotify", 20000))
        }
        entries += [("2025-10-10", "Spotify", -5000), ("2025-11-10", "Spotify", -100000),
                    ("2025-11-10", "Netflix", -10000), ("2025-11-10", "Netflix", -10000)]
        XCTAssertTrue(try report(entries, today: "2025-11-12").payments.isEmpty)
    }

    func testSuggestionNeedsApprovalAndHiddenCanBeRestored() throws {
        let entries = [("2025-01-10", "Moon Box", -9000), ("2025-02-09", "Moon Box", -9000),
                       ("2025-03-10", "MOON BOX", -9000)]
        let first = try report(entries, today: "2025-03-12")
        XCTAssertEqual(first.monthlyOre, 0)
        let item = try XCTUnwrap(first.payments.first)
        XCTAssertEqual(item.kind, .possible)
        var state = RecurrenceState()
        state.set(.subscription, for: item.id)
        let decoded = try JSONDecoder().decode(RecurrenceState.self, from: JSONEncoder().encode(state))
        let approved = try report(entries, today: "2025-03-12", state: decoded)
        XCTAssertEqual(approved.subscriptions.first?.confirmed, true)
        XCTAssertEqual(approved.monthlyOre, 9000)
        let changed = try report(entries + [("2025-04-10", "Moon Box", -14000)], today: "2025-04-15", state: decoded)
        XCTAssertEqual(changed.subscriptions.first?.changeOre, 5000)
        state.set(.hidden, for: item.id)
        let hidden = try report(entries + [("2025-04-10", "Moon Box", -9000)], today: "2025-04-15", state: state)
        XCTAssertEqual(hidden.payments.first?.kind, .hidden)
        XCTAssertTrue(hidden.upcoming.isEmpty)
        state.set(nil, for: item.id)
        XCTAssertTrue(state.choices.isEmpty)
    }

    func testStaleAndManuallyExcludedSeriesNeverInflateForecast() throws {
        let dates = ["2025-01-01", "2025-02-01"]
        var ledger = Ledger()
        let rows = dates.map { Posting(id: $0, day: $0, text: "Husleje", ore: -550000) }
        try ledger.merge(rows)
        let past = RecurrenceReport(ledger: ledger, today: "2025-03-22")
        XCTAssertEqual(past.payments.first?.kind, .past)
        XCTAssertTrue(past.upcoming.isEmpty)
        XCTAssertEqual(past.monthlyOre, 0)
        ledger.classify(rows[0], as: .transfer, remember: true)
        XCTAssertTrue(RecurrenceReport(ledger: ledger, today: "2025-02-15").payments.isEmpty)
    }
}
