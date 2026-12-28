import Foundation
import XCTest
@testable import ForbrugCore

final class SpendingTests: XCTestCase {
    func testDanishNumbersWithoutFloatingPoint() {
        XCTAssertEqual(Statement.parseAmount("-1.234,56"), -123456)
        XCTAssertEqual(Statement.parseAmount("−1 234,5 kr."), -123450)
        XCTAssertEqual(Statement.parseAmount("0,02"), 2)
        XCTAssertEqual(Statement.parseAmount("+1,234.90"), 123490)
        XCTAssertEqual(DKK.format(-123450), "−1.234,50 kr.")
        for invalid in ["1.234", "11.22,33", "1234.000,00", "1.2.3", "--10", "9e6", "NaN", ""] {
            XCTAssertNil(Statement.parseAmount(invalid))
        }
    }

    func testDatesAndYearBoundary() {
        XCTAssertNil(Days.canonical("29-02-2025"))
        XCTAssertNil(Days.canonical("31/04/2025"))
        XCTAssertEqual(Days.canonical("29/02/2024"), "2024-02-29")
        XCTAssertEqual(Days.canonical("2025-01-02"), "2025-01-02")
        XCTAssertEqual(Days.label("2026-03"), "March 2026")
    }

    func testDanishStatement() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Spending.csv")
        var ledger = Ledger()
        let rows = try Statement.parse(Data(contentsOf: url))
        XCTAssertEqual(try ledger.merge(rows), 10)
        XCTAssertEqual(try ledger.merge(rows), 0)
        let summary = ledger.summary(month: "2026-10")
        XCTAssertEqual(summary.count, 8)
        XCTAssertEqual(summary.total, 580000)
        XCTAssertEqual(summary.credits, 2200000)
        XCTAssertEqual(summary.transfers, 100000)
        XCTAssertEqual(summary.slices.first { $0.group == .groceries }?.amount, 41700)
        XCTAssertEqual(summary.slices.first { $0.group == .review }?.count, 2)
    }

    func testQuotedNewlinesEscapesAndPreamble() throws {
        let input = "\u{feff}Preamble\r\nDato;Tekst;Beløb\r\n01.04.2026;\"A; \"\"B\"\"\r\nC\";-12,34\r\n"
        let rows = try Statement.parse(Data(input.utf8))
        XCTAssertEqual(rows.first?.text, "A; \"B\"\nC")
        XCTAssertEqual(rows.first?.ore, -1234)
    }

    func testDuplicateOccurrencesAndCorrectionsPersist() throws {
        let header = "Date,Description,Amount\n"
        let line = "2026-01-02,MobilePay Anna,-75.00\n"
        let two = try Statement.parse(Data((header + line + line).utf8))
        var ledger = Ledger()
        XCTAssertEqual(try ledger.merge(two), 2)
        ledger.classify(two[0], as: .travel, remember: false)
        ledger.classify(two[1], as: .shopping, remember: true)
        ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        let three = try Statement.parse(Data((header + line + line + line).utf8))
        XCTAssertEqual(try ledger.merge(three), 1)
        XCTAssertEqual(ledger.category(three[0]), .travel)
        XCTAssertEqual(ledger.category(three[1]), .shopping)
        XCTAssertEqual(ledger.category(three[2]), .shopping)
        ledger.forget(two[1].key)
        XCTAssertEqual(ledger.category(three[1]), .review)
        XCTAssertEqual(ledger.category(three[0]), .travel)
    }

    func testBadRowsFailWholeImport() throws {
        let header = "Dato;Tekst;Beløb;Valuta\n1/1/2026;Netto;-1,25;DKK\n"
        for bad in ["12/04/2026;Spotify;-10;EUR", "2026-01-01;Shop;60.000;DKK", "01/02/26;X;-1;DKK", "\"oops"] {
            XCTAssertThrowsError(try Statement.parse(Data((header + bad).utf8)))
        }
        let good = Posting(id: "1", day: "2026-01-01", text: "Netto", ore: -125)
        let conflict = Posting(id: "1", day: "2026-01-01", text: "Netto", ore: -155)
        var ledger = Ledger()
        XCTAssertThrowsError(try ledger.merge([good, conflict]))
        XCTAssertTrue(ledger.rows.isEmpty)
    }

    func testMerchantRulesAndMCCs() {
        XCTAssertEqual(Category.suggest("VISA DANKORT FØTEX, Aalborg"), .groceries)
        XCTAssertEqual(Category.suggest("MobilePay: Wolt"), .dining)
        XCTAssertEqual(Category.suggest("Mellem egne konti"), .transfer)
        XCTAssertEqual(Category.suggest("X", mcc: "4112"), .travel)
        XCTAssertEqual(Category.suggest("MobilePay: Anna"), .review)
        XCTAssertEqual(Category.suggest("Shellac"), .review)
    }

    func testBridgeContractAndGrossSpending() throws {
        let payload = #"[{"id":"a","text":"Cinema","day":"2026-10-01","ore":-25000,"mcc":""},{"id":"b","text":"Refund","day":"2026-10-02","ore":1000,"mcc":""}]"#
        let postings = try JSONDecoder().decode([Posting].self, from: Data(payload.utf8))
        var ledger = Ledger()
        try ledger.merge(postings)
        XCTAssertEqual(ledger.summary(month: "2026-10").total, 25000)
        XCTAssertEqual(ledger.summary(month: "2026-10").credits, 1000)
        XCTAssertEqual(ledger.summary(month: "2026-09").total, 0)
        ledger.classify(postings[0], as: .transfer, remember: false)
        XCTAssertEqual(ledger.summary(month: "2026-10").total, 0)
    }
}
