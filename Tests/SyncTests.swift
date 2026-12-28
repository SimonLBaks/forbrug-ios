import Foundation
import XCTest
@testable import ForbrugCore

final class SyncTests: XCTestCase {
    private let instant = Date(timeIntervalSinceReferenceDate: 750_000_000)
    private let hour: TimeInterval = 3600

    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }

    private func delivery(_ rows: [Posting], pairing: UUID, accounts: Int = 2,
                          skipped: Int = 0, after seconds: TimeInterval = 0) -> BankDelivery {
        BankDelivery(pairing: pairing, received: instant.addingTimeInterval(seconds),
                     batch: BankBatch(transactions: rows, accounts: accounts, skipped: skipped))
    }

    func testOriginalLedgerDecodesRulesOverridesAndDefaults() throws {
        let legacy = Data(#"""
        {"rows":[
          {"id":"second","day":"2025-01-03","text":"NETTO 34","ore":-2500},
          {"id":"first","day":"2025-01-01","text":"Netto","ore":-1000,"mcc":"5411"}
        ],"rules":{"merchant|Netto":"Shopping"},"overrides":{"first":"Pets"}}
        """#.utf8)
        let original = try JSONDecoder().decode(Ledger.self, from: legacy)
        let ledger = try roundTrip(original)
        XCTAssertEqual(ledger.rows, original.rows)
        XCTAssertEqual(ledger.rows.map(ledger.category), [.shopping, .pets])
        XCTAssertEqual(ledger.finances.payday, 1)
        XCTAssertTrue(ledger.recurrence.choices.isEmpty)
        XCTAssertTrue(ledger.customLabels.isEmpty)
        XCTAssertNil(ledger.personalName(ledger.rows[0]))
        XCTAssertEqual(ledger.summary(month: "2025-01").total, 3500)
    }

    func testLockedBatchesOverlapWithoutDroppingOldestOrLocalDecisions() throws {
        let pairing = UUID()
        let oldest = Posting(id: "first", day: "2025-01-01", text: "Spotify", ore: -9900)
        let prior = Posting(id: "second", day: "2025-02-01", text: "Spotify", ore: -9900)
        let latest = Posting(id: "third", day: "2025-03-01", text: "VISA SPOTIFY 1234", ore: -9900)
        let morning = try roundTrip(delivery([prior, oldest], pairing: pairing, skipped: 3))
        let evening = try roundTrip(delivery([latest, prior], pairing: pairing, after: 8 * hour))
        XCTAssertEqual(morning.batch.skipped, 3)
        XCTAssertTrue(morning.received < evening.received)
        var ledger = Ledger()
        XCTAssertEqual(try morning.merge(into: &ledger, pairing: pairing), 2)
        ledger.classify(oldest, as: .leisure, remember: false)
        ledger.setPersonalName("Music", for: prior, remember: true)
        ledger.setCustomLabel("Streaming", for: prior, remember: true)
        ledger.recurrence.set(.hidden, for: "merchant|Spotify")
        ledger.finances.payday = 25
        ledger = try roundTrip(ledger)
        XCTAssertEqual(try evening.merge(into: &ledger, pairing: pairing), 1)
        XCTAssertEqual(try morning.merge(into: &ledger, pairing: pairing), 0)
        XCTAssertEqual(ledger.rows, [latest, prior, oldest])
        XCTAssertEqual(ledger.category(oldest), .leisure)
        XCTAssertEqual(ledger.displayName(prior), "Music")
        XCTAssertEqual(ledger.customLabel(latest), "Streaming")
        XCTAssertEqual(ledger.finances.payday, 25)
        let report = RecurrenceReport(ledger: ledger, state: ledger.recurrence, today: "2025-03-05")
        XCTAssertEqual(report.payments.first?.kind, .hidden)
        XCTAssertTrue(report.upcoming.isEmpty)
    }

    func testWrongPairingBadMetadataAndConflictsDoNotPartiallyMerge() throws {
        let pairing = UUID()
        let known = Posting(id: "known", day: "2025-02-15", text: "Føtex", ore: -12550)
        let fresh = Posting(id: "fresh", day: "2025-02-18", text: "Lidl", ore: -8000)
        let conflict = Posting(id: known.id, day: known.day, text: known.text, ore: -9999)
        let invalid = Posting(id: "invalid", day: "2025-02-29", text: "Netto", ore: -100)
        var ledger = Ledger()
        try ledger.merge([known])
        for batch in [
            delivery([fresh], pairing: UUID()), delivery([fresh], pairing: pairing, accounts: 0),
            delivery([fresh], pairing: pairing, skipped: -1), delivery([fresh, conflict], pairing: pairing),
            delivery([fresh, invalid], pairing: pairing)
        ] {
            XCTAssertThrowsError(try batch.merge(into: &ledger, pairing: pairing))
            XCTAssertEqual(ledger.rows, [known])
        }
        XCTAssertEqual(try delivery([], pairing: pairing).merge(into: &ledger, pairing: pairing), 0)
    }

    func testScheduleUsesLatestSuccessfulOrAttemptedTimeAcrossRestarts() throws {
        var plan = SyncPlan()
        XCTAssertTrue(plan.due(after: nil, now: instant))
        XCTAssertFalse(plan.due(after: instant, now: instant.addingTimeInterval(8 * hour - 1)))
        XCTAssertTrue(plan.due(after: instant, now: instant.addingTimeInterval(8 * hour)))
        plan.begin(at: instant)
        plan = try roundTrip(plan)
        XCTAssertEqual(plan.problem, .interrupted)
        XCTAssertFalse(plan.due(after: nil, now: instant.addingTimeInterval(7 * hour)))
        let received = instant.addingTimeInterval(15)
        plan.downloaded(at: received)
        plan = try roundTrip(plan)
        XCTAssertNil(plan.problem)
        XCTAssertEqual(plan.next(after: instant, now: received), received.addingTimeInterval(8 * hour))
        XCTAssertFalse(plan.due(after: nil, now: instant.addingTimeInterval(8 * hour)))
        XCTAssertTrue(plan.due(after: nil, now: received.addingTimeInterval(8 * hour)))
        let manual = instant.addingTimeInterval(hour)
        XCTAssertEqual(plan.next(after: manual, now: manual), manual.addingTimeInterval(8 * hour))
    }

    func testBackoffAndClockChanges() throws {
        var plan = SyncPlan()
        plan.begin(at: instant)
        for problem in [SyncPlan.Problem.access, .limited, .interrupted, .temporary, .storage] {
            plan.problem = problem
            let delay = (problem == .limited || problem == .access ? 24 : 8) * hour
            let restored = try roundTrip(plan)
            XCTAssertFalse(restored.due(after: nil, now: instant.addingTimeInterval(delay - 1)))
            XCTAssertTrue(restored.due(after: nil, now: instant.addingTimeInterval(delay)))
        }
        let earlier = instant.addingTimeInterval(-120)
        XCTAssertFalse(plan.due(after: nil, now: earlier))
        XCTAssertLessThanOrEqual(plan.next(after: nil, now: earlier), earlier.addingTimeInterval(8 * hour))
        XCTAssertThrowsError(try JSONDecoder().decode(SyncPlan.self, from: Data(#"{"problem":"unknown"}"#.utf8)))
    }

    func testRefundRequiresUniqueEarlierMerchantAndExactAmount() throws {
        let order = Posting(id: "buy", day: "2025-03-01", text: "NETTO052", ore: -13000)
        let later = Posting(id: "late", day: "2025-03-04", text: "Netto", ore: -13000)
        let other = Posting(id: "other", day: "2025-03-02", text: "Lidl", ore: -13000)
        let credit = Posting(id: "refund", day: "2025-03-03", text: "Netto return", ore: 13000)
        let partial = Posting(id: "part", day: credit.day, text: credit.text, ore: 12999)
        var ledger = Ledger()
        try ledger.merge([order, later, other, credit, partial])
        XCTAssertEqual(ledger.likelyRefund(for: credit), order)
        XCTAssertNil(ledger.likelyRefund(for: partial))
        XCTAssertEqual(ledger.matchCandidates(for: credit), [order, other])
        XCTAssertFalse(ledger.link(credit, to: later))
        let second = Posting(id: "buy2", day: "2025-03-02", text: "Netto", ore: -13000)
        XCTAssertFalse(ledger.link(credit, to: second))
        try ledger.merge([second])
        XCTAssertNil(ledger.likelyRefund(for: credit))
        XCTAssertTrue(ledger.link(credit, to: order))
        XCTAssertNil(ledger.likelyRefund(for: credit))
        XCTAssertTrue(ledger.matchCandidates(for: credit).isEmpty)
    }

    func testSharedCostsCannotDoubleCountOrExceedPurchase() throws {
        let purchase = Posting(id: "meal", day: "2025-01-01", text: "Restaurant", ore: -25000)
        let first = Posting(id: "one", day: "2025-01-02", text: "MobilePay Friend A", ore: 12000)
        let second = Posting(id: "two", day: "2025-01-03", text: "MobilePay Friend B", ore: 13000)
        let tooMuch = Posting(id: "extra", day: "2025-01-03", text: "MobilePay Friend C", ore: 13001)
        let salary = Posting(id: "salary", day: "2025-01-03", text: "Løn", ore: 3000)
        let transfer = Posting(id: "internal", day: "2025-01-03", text: "Mellem egne konti", ore: 3000)
        var ledger = Ledger()
        try ledger.merge([purchase, first, second, tooMuch, salary, transfer])
        XCTAssertFalse(ledger.link(salary, to: purchase))
        XCTAssertFalse(ledger.link(transfer, to: purchase))
        XCTAssertTrue(ledger.link(first, to: purchase))
        XCTAssertFalse(ledger.link(first, to: purchase))
        XCTAssertFalse(ledger.link(tooMuch, to: purchase))
        XCTAssertTrue(ledger.matchCandidates(for: tooMuch).isEmpty)
        XCTAssertTrue(ledger.link(second, to: purchase))
        ledger = try roundTrip(ledger)
        XCTAssertEqual(ledger.repaymentsByPurchase[purchase.id], 25000)
        XCTAssertEqual(ledger.summary(month: "2025-01").total, 25000)
    }

    func testNewTransferRuleRemovesLinkedRepaymentsButRespectsExceptions() throws {
        let first = Posting(id: "first", day: "2025-03-01", text: "Netto 12", ore: -5500)
        let second = Posting(id: "second", day: "2025-03-02", text: "Netto 13", ore: -5600)
        let credit = Posting(id: "credit", day: "2025-03-05", text: "MobilePay A", ore: 5000)
        let other = Posting(id: "other", day: "2025-03-06", text: "MobilePay B", ore: 5000)
        var ledger = Ledger()
        try ledger.merge([first, second, credit, other])
        XCTAssertTrue(ledger.link(credit, to: first))
        XCTAssertTrue(ledger.link(other, to: second))
        ledger.classify(second, as: .groceries, remember: false)
        ledger.classify(first, as: .transfer, remember: true)
        ledger.removeTransferLinks()
        XCTAssertEqual(ledger.finances.repayments, [other.id: second.id])
        XCTAssertFalse(ledger.link(credit, to: first))
        XCTAssertEqual(ledger.summary(month: "2025-03").total, 5600)
    }

    func testLabelsCanBeSuppressedPerPaymentAndRemoved() throws {
        let first = Posting(id: "first", day: "2025-05-01", text: "REMA 1000", ore: -5300)
        let second = Posting(id: "second", day: "2025-05-02", text: "Rema1000 123", ore: -4400)
        let credit = Posting(id: "credit", day: "2025-05-03", text: "REMA 1000", ore: 1200)
        var ledger = Ledger()
        try ledger.merge([first, second, credit])
        ledger.setCustomLabel("  Lunch   at work ", for: first, remember: true)
        XCTAssertEqual(ledger.customLabel(second), "Lunch at work")
        XCTAssertNil(ledger.customLabel(credit))
        ledger.setCustomLabel("", for: second, remember: false)
        ledger = try roundTrip(ledger)
        XCTAssertNil(ledger.customLabel(second))
        XCTAssertEqual(ledger.customLabels, ["Lunch at work"])
        ledger.setCustomLabel("", for: first, remember: true)
        XCTAssertTrue(ledger.customLabels.isEmpty)
        ledger.setCustomLabel(String(repeating: "ø", count: 80), for: second, remember: false)
        XCTAssertEqual(ledger.customLabel(second)?.count, 40)
    }

    func testPaydayUsesShortMonthsAndYearRollover() {
        var ledger = Ledger()
        ledger.finances.payday = 31
        for (day, first, end) in [
            ("2024-02-28", "2024-01-31", "2024-02-29"),
            ("2024-02-29", "2024-02-29", "2024-03-31"),
            ("2025-02-28", "2025-02-28", "2025-03-31"),
            ("2025-04-30", "2025-04-30", "2025-05-31"),
            ("2026-01-01", "2025-12-31", "2026-01-31")
        ] {
            let period = PayPeriod(ledger: ledger, asOf: day)
            XCTAssertEqual(period.start, first)
            XCTAssertEqual(period.end, end)
        }
        ledger.finances.payday = 0
        XCTAssertEqual(PayPeriod(ledger: ledger, asOf: "2025-12-31").end, "2026-01-01")
    }

    func testPayPeriodExcludesFutureAndTransfers() throws {
        var ledger = Ledger()
        ledger.finances.payday = 25
        try ledger.merge([
            Posting(id: "old", day: "2025-05-24", text: "Husleje", ore: -440000),
            Posting(id: "salary", day: "2025-05-25", text: "Løn", ore: 1550000),
            Posting(id: "savings", day: "2025-05-26", text: "Til opsparing", ore: -150000),
            Posting(id: "internal", day: "2025-05-27", text: "Mellem egne konti", ore: 75000),
            Posting(id: "lunch", day: "2025-06-02", text: "Café", ore: -8400),
            Posting(id: "new", day: "2025-06-03", text: "Netto", ore: -5300)
        ])
        let period = PayPeriod(ledger: ledger, asOf: "2025-06-02")
        XCTAssertEqual(period.start, "2025-05-25")
        XCTAssertEqual(period.end, "2025-06-25")
        XCTAssertEqual(period.credits, 1550000)
        XCTAssertEqual(period.spending, 8400)
    }
}
