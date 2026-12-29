import Foundation
import XCTest
@testable import ForbrugCore

final class BillScheduleTests: XCTestCase {
    private func bill(_ day: String = "2028-03-01", _ payee: String = "Orbit Forest ApS",
                      _ ore: Int = 4550) -> ScheduledBill {
        ScheduledBill(day: day, payee: payee, ore: ore)
    }

    private func debit(_ id: String, _ day: String = "2028-03-01", _ payee: String = "BS Orbit Forest",
                       _ ore: Int = 4550) -> Posting {
        Posting(id: id, day: day, text: payee, ore: -ore)
    }

    func testReplaceOnlyTheSelectedMonthAndKeepGenuineDuplicates() throws {
        let legacy = Data(#"{"rows":[],"rules":{},"overrides":{}}"#.utf8)
        var ledger = try JSONDecoder().decode(Ledger.self, from: legacy)
        XCTAssertTrue(ledger.scheduledBills.isEmpty)
        let prior = bill("2028-02-29")
        let current = [bill(), bill()]
        try ledger.replaceBills([prior], for: "2028-02")
        try ledger.replaceBills(current, for: "2028-03")
        try ledger.replaceBills(current, for: "2028-03")
        ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        XCTAssertEqual(ledger.scheduledBills, [prior] + current)
        XCTAssertTrue(ledger.rows.isEmpty)
        XCTAssertEqual(ledger.summary(month: "2028-03").total, 0)
        try ledger.replaceBills([], for: "2028-03")
        XCTAssertEqual(ledger.scheduledBills, [prior])
    }

    func testInvalidReplacementIsAtomic() throws {
        var ledger = Ledger()
        let original = bill()
        try ledger.replaceBills([original], for: "2028-03")
        var wrongCategory = bill()
        wrongCategory.category = .credit
        for invalid in [bill("2028-02-27"), bill("2028-03-32"), bill("2028-3-1"),
                        bill("2028-03-03", "123"), bill("2028-03-03", "X\nY"),
                        bill("2028-03-03", "Orchid", 0), bill("2028-03-03", "Orchid", -1),
                        bill("2028-03-03", "Orchid", DKK.maxOre + 1), wrongCategory] {
            XCTAssertThrowsError(try ledger.replaceBills([bill(), invalid], for: "2028-03"))
        }
        XCTAssertThrowsError(try ledger.replaceBills([original, original], for: "2028-03"))
        var duplicateID = original
        duplicateID.day = "2028-04-02"
        XCTAssertThrowsError(try ledger.replaceBills([duplicateID], for: "2028-04"))
        XCTAssertThrowsError(try ledger.replaceBills([], for: "2028-13"))
        XCTAssertEqual(ledger.scheduledBills, [original])
    }

    func testExactPayeeAndAliasesKeepProcessorsAndSubsidiariesApart() {
        XCTAssertTrue(ScheduledBill.samePayee("BS Orbit Forest 123456", "Orbit Forest A/S"))
        XCTAssertTrue(ScheduledBill.samePayee("betalingsservice - 778899 Metro Trees", "METRO TREES"))
        XCTAssertTrue(ScheduledBill.samePayee("BS HBO Nordic ApS", "HBO Max"))
        XCTAssertFalse(ScheduledBill.samePayee("BS", "Betalingsservice"))
        XCTAssertFalse(ScheduledBill.samePayee("PAYPAL", "PayPal"))
        XCTAssertFalse(ScheduledBill.samePayee("BS 456789", "BS 456789"))
        XCTAssertFalse(ScheduledBill.samePayee("HBO Max North", "HBO Max South"))
        XCTAssertFalse(ScheduledBill.samePayee("Orbit 1 ApS", "Orbit 2 ApS"))
        XCTAssertFalse(ScheduledBill.samePayee("Wolt+", "Wolt"))
    }

    func testOnlyUniqueExactDebitsWithinThreeDaysMatchIncludingLeapDay() throws {
        var ledger = Ledger()
        let early = debit("early", "2028-02-27")
        let late = debit("late", "2028-03-04", "Orbit Forest", 5000)
        let transfer = debit("transfer")
        try ledger.merge([early, late, debit("too early", "2028-02-26"), debit("too late", "2028-03-05"),
                          debit("other", "2028-03-02", "Orbit Forest West"),
                          debit("credit", "2028-03-01", "Orbit Forest", -4550),
                          debit("rounding", "2028-03-01", "Orbit Forest", 4551), transfer])
        ledger.classify(transfer, as: .transfer, remember: false)
        let original = ledger.rows
        let first = bill()
        let second = bill("2028-03-01", "Orbit Forest", 5000)
        try ledger.replaceBills([first, second], for: "2028-03")
        let statuses = ledger.billStatuses
        XCTAssertEqual(statuses.map(\.id), [first.id, second.id])
        XCTAssertEqual(statuses.compactMap(\.matched), [early, late])
        XCTAssertTrue(statuses.allSatisfy { $0.previousOre == nil })
        XCTAssertEqual(ledger.rows, original)
    }

    func testMatchingDoesNotBreakTiesInEitherDirection() throws {
        var ledger = Ledger()
        try ledger.replaceBills([bill()], for: "2028-03")
        XCTAssertNil(ledger.billStatuses.first?.matched)
        try ledger.merge([debit("one")])
        XCTAssertEqual(ledger.billStatuses.first?.matched?.id, "one")
        try ledger.merge([debit("two", "2028-03-04")])
        XCTAssertNil(ledger.billStatuses.first?.matched)
        try ledger.replaceBills([bill("2028-02-29")], for: "2028-02")
        XCTAssertTrue(ledger.billStatuses.allSatisfy { $0.matched == nil })
        try ledger.replaceBills([], for: "2028-03")
        XCTAssertEqual(ledger.billStatuses.first?.matched?.id, "one")
    }

    func testPreviousMonthComparisonAcrossYearAndAmbiguities() throws {
        var ledger = Ledger()
        let next = bill("2029-01-02")
        try ledger.replaceBills([next], for: "2029-01")
        try ledger.merge([debit("first", "2028-12-01", "Orbit Forest", 4050)])
        XCTAssertEqual(ledger.billStatuses.first?.previousOre, 4050)
        try ledger.merge([debit("second", "2028-12-11")])
        XCTAssertNil(ledger.billStatuses.first?.previousOre)
        let prior = bill("2028-12-01", "Orbit Forest", 4210)
        try ledger.replaceBills([prior], for: "2028-12")
        XCTAssertEqual(ledger.billStatuses.last?.previousOre, 4210)
        try ledger.replaceBills([prior, bill("2028-12-28")], for: "2028-12")
        XCTAssertNil(ledger.billStatuses.last?.previousOre)
    }

    func testEarlyBookingNeverComparesWithItselfAndBillChangesLeaveBankIntact() throws {
        var ledger = Ledger()
        var scheduled = bill()
        let booked = debit("paid", "2028-02-29")
        let originalRule = debit("rule", "2028-01-21", "Orbit Forest ApS")
        ledger.classify(originalRule, as: .leisure, remember: true)
        try ledger.replaceBills([scheduled], for: "2028-03")
        XCTAssertEqual(ledger.billStatuses.first?.category, .leisure)
        try ledger.merge([booked])
        ledger.classify(booked, as: .bills, remember: false)
        XCTAssertNil(ledger.billStatuses.first?.previousOre)
        XCTAssertEqual(ledger.billStatuses.first?.category, .bills)
        scheduled.category = .other
        try ledger.replaceBills([scheduled], for: "2028-03")
        XCTAssertEqual(ledger.billStatuses.first?.category, .other)
        XCTAssertEqual(ledger.category(booked), .bills)
        XCTAssertEqual(ledger.category(originalRule), .leisure)
        XCTAssertEqual(ledger.summary(month: "2028-02").total, 4550)
        XCTAssertEqual(ledger.summary(month: "2028-03").total, 0)
    }
}
