#if canImport(PDFKit)
import Foundation
import CoreGraphics
import CoreText
import XCTest
@testable import ForbrugCore

final class BillPDFTests: XCTestCase {
    // Generate a text PDF in memory with separate columns, multiple pages,
    // a line-item breakdown and an unrelated agreement below the final total.
    private func sample(total: String = "237,95") throws -> Data {
        let data = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: data as CFMutableData))
        var bounds = CGRect(x: 0, y: 0, width: 600, height: 800)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        func draw(_ string: String, _ x: CGFloat, _ y: CGFloat) {
            let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
            let text = NSAttributedString(string: string, attributes: attributes)
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }

        context.beginPDFPage(nil)
        draw("2.", 40, 650)
        draw("JUNI BETALES DETTE BELØB VEDR. AFTALENR 000001", 62, 650)
        draw("175,45", 495, 650)
        draw("Eksempel Kraft A/S BS-KUNDENUMMER 000000", 62, 635)
        draw("Energi 100,00", 75, 620)
        draw("Andre gebyrer 75,45", 75, 605)
        draw("7. JUNI BETALES DETTE BELØB VEDR. AFTALENR 000002", 40, 112)
        draw("62,50", 495, 112)
        draw("OVERFØRT TIL NÆSTE SIDE", 40, 90)
        draw("237,95", 495, 90)
        draw("1. JUNI 2028", 460, 710)
        context.endPDFPage()
        context.beginPDFPage(nil)
        draw("1. JUNI 2028", 460, 710)
        draw("OVERFØRT FRA FORRIGE SIDE", 40, 660)
        draw("237,95", 495, 660)
        draw("Form Fitness MEDLEMSNR 000000", 62, 645)
        draw("I ALT HÆVES PÅ KONTO 0000-0000000000", 40, 510)
        draw(total, 495, 510)
        draw("AFTALENR 000003", 40, 405)
        draw("Eksempel Klub", 40, 390)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    func testReadVisualRowsFromPDF() throws {
        let result = try BillPDF.parse(sample())
        XCTAssertEqual(result.month, "2028-06")
        XCTAssertEqual(result.bills.map(\.day), ["2028-06-02", "2028-06-07"])
        XCTAssertEqual(result.bills.map(\.payee), ["Eksempel Kraft A/S", "Form Fitness"])
        XCTAssertEqual(result.totalOre, 23795)
    }

    func testRejectsWrongPrintedTotalAndOversizedDocument() throws {
        let wrong = try sample(total: "232,95")
        XCTAssertThrowsError(try BillPDF.parse(wrong)) { error in
            guard case BillStatementError.total = error else { return XCTFail("Expected total mismatch") }
        }
        XCTAssertThrowsError(try BillPDF.parse(Data(count: BillPDF.byteLimit + 1)))
    }

    func testSharedPDFReusesPreviewAndOnlyRemovesPrivateCopies() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let inbox = root.appendingPathComponent("Inbox", isDirectory: true)
        let provider = root.appendingPathComponent("Provider/Inbox", isDirectory: true)
        try files.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: provider, withIntermediateDirectories: true)
        let source = provider.appendingPathComponent("Example.PDF")
        let copy = inbox.appendingPathComponent("Example.PDF")
        let bytes = try sample()
        try bytes.write(to: source)
        try files.copyItem(at: source, to: copy)
        let fromFiles = try BillPDF.read(source)
        let sharedSource = try BillPDF.readShared(source, inboxes: [inbox])
        let sharedCopy = try BillPDF.readShared(copy, inboxes: [inbox])
        XCTAssertEqual(fromFiles.totalOre, sharedCopy.totalOre)
        XCTAssertEqual(sharedSource.bills.map(\.payee), sharedCopy.bills.map(\.payee))
        XCTAssertEqual(sharedCopy.bills.count, 2)
        XCTAssertFalse(files.fileExists(atPath: copy.path))
        let noExtension = inbox.appendingPathComponent("Statement")
        try files.copyItem(at: source, to: noExtension)
        XCTAssertEqual(try BillPDF.readShared(noExtension, inboxes: [inbox]).totalOre, fromFiles.totalOre)
        XCTAssertFalse(files.fileExists(atPath: noExtension.path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testBadShareCleansOnlyTheDeliveredCopy() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Test-Inbox", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let invalid = folder.appendingPathComponent("Invalid.pdf")
        let sibling = folder.appendingPathComponent("Sibling.pdf")
        let outside = root.appendingPathComponent("Other.pdf")
        let link = folder.appendingPathComponent("Link.pdf")
        try sample(total: "232,95").write(to: invalid)
        try sample().write(to: sibling)
        try files.copyItem(at: sibling, to: outside)
        try files.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try BillPDF.readShared(invalid, inboxes: [folder]))
        XCTAssertFalse(files.fileExists(atPath: invalid.path))
        BillPDF.discardInboxCopy(link, inboxes: [folder])
        XCTAssertTrue(files.fileExists(atPath: link.path))
        XCTAssertTrue(files.fileExists(atPath: outside.path))
        XCTAssertTrue(files.fileExists(atPath: sibling.path))
        let nonFile = try XCTUnwrap(URL(string: "example:statement.pdf"))
        XCTAssertThrowsError(try BillPDF.readShared(nonFile, inboxes: [folder]))
        XCTAssertThrowsError(try BillPDF.readShared(folder, inboxes: [folder]))
    }
}
#endif
