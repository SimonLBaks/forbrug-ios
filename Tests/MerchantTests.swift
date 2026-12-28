import Foundation
import XCTest
@testable import ForbrugCore

final class MerchantTests: XCTestCase {
    func testEveryListedSpellingWorksOnCardStatement() {
        var seen = Set<String>()
        for (category, text) in Merchant.directory {
            for line in text.split(separator: "\n") {
                let aliases = line.split(separator: "|").map(String.init)
                let canonical = aliases[0]
                XCTAssertTrue(seen.insert(canonical).inserted, canonical)
                for alias in aliases {
                    let result = Merchant.match("VISA/Dankort: \(alias.uppercased()) Aalborg 3791")
                    XCTAssertEqual(result?.category, category, alias)
                    XCTAssertEqual(result?.name, canonical, alias)
                }
            }
        }
        XCTAssertGreaterThan(seen.count, 500)
    }

    func testSpecificBrandsWinAndAmbiguousTransfersStayUnclassified() {
        let cases: [(String, ForbrugCore.Category)] = [
            ("Visa WOLT market AALBORG", .groceries), ("MobilePay: Wolt", .dining),
            ("Wolt+", .services), ("VISA NETTO0451", .groceries), ("FØTEX158", .groceries),
            ("SuperBrugsen 31", .groceries), ("Q8 Hobro", .travel),
            ("AMZN MKTP DE 343", .shopping), ("AMAZON PRIME VIDEO", .services),
            ("AMAZON WEB SERVICES", .services), ("JYSK", .shopping), ("Jysk Energi", .bills),
            ("BS NORLYS OPLADNING", .travel), ("NORLYS", .bills),
            ("FDM Forsikring", .insurance), ("FDM", .travel), ("Apple Store", .electronics),
            ("Über Eats", .dining), ("Uber Trip", .travel), ("Søstrene Grene", .shopping),
            ("Salling Super", .groceries), ("Paypal *STEAMGAMES.COM", .leisure),
            ("PlayStation Plus", .services), ("Sony Interactive Entertainment", .leisure),
            ("ZOOPLUS DK", .pets), ("H & M", .clothes), ("PROSHOP A/S", .electronics),
            ("Aalborg Forsyning", .bills), ("Faarup Sommerland", .leisure),
            ("MobilePay Anna", .review), ("PAYPAL", .review), ("Apple.com/bill", .review),
            ("Shellac", .review), ("Nettoindtægt", .review), ("Sparring", .review)
        ]
        for (label, category) in cases {
            XCTAssertEqual(Category.suggest(label), category, label)
        }
    }

    func testCategoryCodeFallback() {
        XCTAssertEqual(Category.suggest("Unlisted charge", mcc: "0742"), .pets)
        XCTAssertEqual(Category.suggest("Unlisted charge", mcc: "5814"), .dining)
        XCTAssertEqual(Category.suggest("Unlisted charge", mcc: "5732"), .electronics)
        XCTAssertEqual(Category.suggest("Nørresundby Apotek", mcc: "9999"), .care)
        XCTAssertEqual(Category.suggest("Rema1000", mcc: "5814"), .groceries)
    }

    func testMerchantRuleAcrossBranchesWithExceptionsAndRemoval() throws {
        let store = Posting(id: "1", day: "2026-12-01", text: "NETTO 142 Aalborg", ore: -4632)
        let branch = Posting(id: "2", day: "2026-12-02", text: "Visa NETTO753 Aarhus", ore: -999)
        let income = Posting(id: "3", day: "2026-12-03", text: "NETTO", ore: 500)
        var ledger = Ledger()
        try ledger.merge([store, branch, income])
        ledger.classify(store, as: .shopping, remember: true)
        XCTAssertEqual(ledger.category(branch), .shopping)
        XCTAssertEqual(ledger.category(income), .credit)
        ledger.classify(branch, as: .other, remember: false)
        ledger = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(ledger))
        ledger.classify(store, as: .dining, remember: true)
        XCTAssertEqual(ledger.category(branch), .other)
        ledger.forget("merchant|Netto")
        XCTAssertEqual(ledger.category(store), .groceries)
        XCTAssertEqual(ledger.category(branch), .other)
    }
}
