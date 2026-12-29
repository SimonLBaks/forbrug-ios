#if canImport(PDFKit)
import Foundation
import PDFKit

/// The caller receives a validated schedule. Neither the file nor the page text
/// is written to app storage. Run the entire operation on a single worker task.
enum BillPDF {
    static let byteLimit = 12_000_000

    static func read(_ url: URL) throws -> BillStatement {
        guard url.isFileURL else { throw BillStatementError.layout }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try parse(try handle.read(upToCount: byteLimit + 1) ?? Data())
    }

    static func parse(_ bytes: Data) throws -> BillStatement {
        guard bytes.count <= byteLimit else { throw BillStatementError.size }
        guard let document = PDFDocument(data: bytes), !document.isLocked,
              document.allowsCopying, document.pageCount > 0 else { throw BillStatementError.layout }
        guard document.pageCount <= 60 else { throw BillStatementError.size }
        var text = ""
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            let contents = try autoreleasepool { () throws -> String in
                guard let page = document.page(at: index), page.numberOfCharacters > 0 else {
                    throw BillStatementError.layout
                }
                guard page.numberOfCharacters <= 50_000 else { throw BillStatementError.size }
                return try rows(from: page)
            }
            guard text.utf8.count + contents.utf8.count < 1_000_000 else { throw BillStatementError.size }
            text += contents + "\u{0c}"
        }
        return try BillStatement.parse(text)
    }

    // Some writers emit the day, heading, and right-aligned amount as three
    // separate text runs. Reassemble the visual rows before looking for bills.
    private static func rows(from page: PDFPage) throws -> String {
        let range = NSRange(location: 0, length: page.numberOfCharacters)
        guard let selection = page.selection(for: range) else { throw BillStatementError.layout }
        let fragments = selection.selectionsByLine().compactMap { line -> (CGRect, String)? in
            guard let text = line.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            let bounds = line.bounds(for: page)
            guard !bounds.isEmpty, bounds.midY.isFinite, bounds.minX.isFinite else { return nil }
            return (bounds, text)
        }.sorted { $0.0.midY > $1.0.midY }
        guard let first = fragments.first else { throw BillStatementError.layout }
        var row = [first]
        var lines = [String]()
        func lineText() -> String {
            row.sorted { $0.0.minX < $1.0.minX }.map { $0.1 }.joined(separator: " ")
        }
        for item in fragments.dropFirst() {
            let anchor = row[0].0
            let tolerance = min(anchor.height, item.0.height) * 0.35
            if anchor.midY - item.0.midY > tolerance {
                lines.append(lineText())
                row.removeAll(keepingCapacity: true)
            }
            row.append(item)
        }
        lines.append(lineText())
        return lines.joined(separator: "\n")
    }
}
#endif
