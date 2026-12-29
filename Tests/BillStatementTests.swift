import Foundation
import XCTest
@testable import ForbrugCore

final class BillStatementTests: XCTestCase {
    private let overview = """
        BETALINGSOVERSIGT
        Udstedt den 20. januar 2024
        Februar 2024     Side 1 af 2
        2. FEBRUAR BETALES DETTE BELØB VEDR. AFTALENR. 000001    1.020,25
        Eksempel Varme A/S    Kundenr. 000011
        VARME FOR PERIODEN 1. FEBRUAR 2023 TIL 28. FEBRUAR 2023
        Forbrug 1.000,00
        Gebyr 20,25
        BETALINGSOVERSIGT
        Februar 2024     Side 2 af 2
        29. februar betales dette beløb vedr. aftalenr 000002   10,05 kr.
        Forening Ø
        I ALT HÆVES PÅ KONTO 0000-0000000000:   1.030,30
        """

    func testIgnoresInvoiceDetailsAndStripsReference() throws {
        let statement = try BillStatement.parse(overview)
        XCTAssertEqual(statement.month, "2024-02")
        XCTAssertEqual(statement.bills.map(\.day), ["2024-02-02", "2024-02-29"])
        XCTAssertEqual(statement.bills.map(\.payee), ["Eksempel Varme A/S", "Forening Ø"])
        XCTAssertEqual(statement.bills.map(\.ore), [102025, 1005])
        XCTAssertEqual(statement.totalOre, 103030)
    }

    func testAccountsMustBalanceIndividuallyAndEqualRowsAreRetained() throws {
        let group = """
            3. FEBRUAR BETALES AFTALENR. 000000
            11,01
            Eksempel Vand
            I ALT TRÆKKES FRA KONTO:
            11,01 DKK
            """
        let text = ["Februar 2024", group, group].joined(separator: "\r\n")
            .replacingOccurrences(of: " ", with: "\u{a0}")
        let statement = try BillStatement.parse(text)
        XCTAssertEqual(statement.totalOre, 2202)
        XCTAssertEqual(statement.bills.count, 2)
        XCTAssertNotEqual(statement.bills.first?.id, statement.bills.last?.id)
        let wrong = ["Februar 2024", group.replacingOccurrences(of: "11,01 DKK", with: "11,02"),
                     group.replacingOccurrences(of: "11,01 DKK", with: "11,00")].joined(separator: "\n")
        XCTAssertThrowsError(try BillStatement.parse(wrong))
    }

    func testPayeeContinuesOnNextPageAndOnlyFootersIdentifyMonth() throws {
        let text = """
            4. MARTS BETALES DETTE BELØB VEDR. AFTALENR 000001  25,00
            Eksempel Vand, CVR.NR. 00000000 00000000000000
            6. MARTS BETALES DETTE BELØB VEDR. AFTALENR 000002  13,75
            OVERFØRT TIL NÆSTE SIDE 38,75
            1. MARTS 2028
            SIDE 1
            00000000
            Recipient placeholder
            Address placeholder
            OVERFØRT FRA FORRIGE SIDE 38,75
            TEST A/S (EL) BS-KUNDENUMMER 000000
            I ALT HÆVES PÅ KONTO 0000-0000000000 38,75
            Nye aftaler
            AFTALENR 000003
            Another company
            1. MARTS 2028
            SIDE 2
            """
        let statement = try BillStatement.parse(text)
        XCTAssertEqual(statement.month, "2028-03")
        XCTAssertEqual(statement.bills.map(\.payee), ["Eksempel Vand", "TEST A/S (EL)"])
        XCTAssertEqual(statement.totalOre, 3875)
        XCTAssertThrowsError(try BillStatement.parse(text.replacingOccurrences(of: "FRA FORRIGE", with: "MISSING")))
        XCTAssertThrowsError(try BillStatement.parse(text + "\n1. MARTS 2029\nSIDE 3"))
    }

    func testOnlyTheProviderNameSurvives() throws {
        for marker in ["KUNDENR.", "MEDLEMSNR", "BS-KUNDENR", "KUNDENUMMER", "Policenr.", ""] {
            let input = overview.replacingOccurrences(of: "Forening Ø", with: "Forening Ø \(marker) 000000000")
            XCTAssertEqual(try BillStatement.parse(input).bills.last?.payee, "Forening Ø")
        }
    }

    func testIncompleteOrInvalidDocumentsNeverProducePartialResults() {
        for (original, change) in [
            ("1.030,30", "1.030,31"), ("I ALT HÆVES", "Ingen total"),
            ("29. februar", "30. februar"), ("29. februar", "29. marts"),
            ("Februar 2024", "Februar 2023"), ("Februar 2024", "Februar"),
            ("1.020,25", "1.02,25"), ("1.020,25", "-1.020,25"),
            ("10,05 kr.", "10,05 EUR"), ("10,05 kr.", "0,00"),
            ("Forening Ø", "Medlemsnr. 00000"), ("Forening Ø", ""),
            ("Forening Ø", "1. FEBRUAR 2024"), ("Forening Ø", "SIDE 2"),
            ("Forening Ø", "\u{0c}Recipient placeholder"),
            ("Forening Ø", "EKSEMPEL 1.234,56")
        ] {
            XCTAssertThrowsError(try BillStatement.parse(overview.replacingOccurrences(of: original, with: change)),
                                 "Accepted invalid change \(change)")
        }
        XCTAssertThrowsError(try BillStatement.parse(overview + "\n2. FEBRUAR BETALES AFTALENR. 000003 3,50\nEksempel"))
        XCTAssertThrowsError(try BillStatement.parse(""))
        XCTAssertThrowsError(try BillStatement.parse(String(repeating: " ", count: 1_000_001)))
    }
}
