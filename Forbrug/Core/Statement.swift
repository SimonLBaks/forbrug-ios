import Foundation

enum StatementError: LocalizedError {
    case file, header, quoting, row(Int), currency(Int)

    var errorDescription: String? {
        switch self {
        case .file: return "Choose a nonempty CSV or text file under 10 MB."
        case .header: return "Include a header with a date, description and signed amount, such as Dato, Tekst and Beløb."
        case .quoting: return "This file has an unfinished quoted field. Export a fresh copy from netbank."
        case .row(let n): return "Check record \(n). It needs a valid date, description and signed amount. Nothing was imported."
        case .currency(let n): return "Record \(n) has a different currency. Use a statement in DKK only."
        }
    }
}

enum Statement {
    private static let dates = ["bogføringsdato", "bogføringsdag", "bogført", "posteringsdato", "dato", "booking date", "date"]
    private static let descriptions = ["tekst", "posteringstekst", "beskrivelse", "betalingstekst", "transaktionstekst",
                                       "forretning", "modtager", "title", "description", "text", "merchant"]
    private static let amounts = ["beløb", "beløb dkk", "beløb i dkk", "belob", "amount", "amount dkk"]
    private static let currencies = ["valuta", "currency", "valutakode"]

    static func parse(_ data: Data) throws -> [Posting] {
        guard (1...10_000_000).contains(data.count),
              let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { throw StatementError.file }
        let text = decoded.replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Find the header even when netbank places the account name and period above it.
        for (index, line) in text.components(separatedBy: "\n").prefix(20).enumerated() {
            for delimiter: Character in [";", ",", "\t"] where line.contains(delimiter) {
                guard let header = try? records(line, delimiter).first else { continue }
                let keys = header.map(Category.normalize)
                func column(_ names: [String]) -> Int? { names.compactMap { keys.firstIndex(of: $0) }.first }
                guard let date = column(dates), let description = column(descriptions), let amount = column(amounts) else { continue }
                let currency = column(currencies)
                let rest = text.split(separator: "\n", maxSplits: index + 1, omittingEmptySubsequences: false)
                guard rest.count == index + 2, let body = rest.last else { throw StatementError.file }
                var occurrences: [String: Int] = [:]
                var rows: [Posting] = []
                for (offset, record) in try records(String(body), delimiter).enumerated() {
                    let number = index + offset + 2
                    guard record.count == header.count,
                          let day = Days.canonical(record[date]), let ore = parseAmount(record[amount]),
                          !record[description].isEmpty else { throw StatementError.row(number) }
                    if let currency, !["", "DKK", "KR", "KR."].contains(record[currency].uppercased()) {
                        throw StatementError.currency(number)
                    }
                    // Do not collapse two identical purchases in one export. Overlapping
                    // exports keep the largest observed occurrence count for each tuple.
                    let key = "csv|\(day)|\(ore)|\(record[description])"
                    occurrences[key, default: 0] += 1
                    let id = key + "|\(occurrences[key, default: 0])"
                    rows.append(Posting(id: id, day: day, text: record[description], ore: ore))
                }
                guard !rows.isEmpty else { throw StatementError.file }
                return rows
            }
        }
        throw StatementError.header
    }

    static func parseAmount(_ value: String) -> Int? {
        var raw = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "−", with: "-")
        for suffix in ["dkk", "kr.", "kr"] where raw.hasSuffix(suffix) {
            raw.removeLast(suffix.count)
            raw = raw.trimmingCharacters(in: .whitespaces)
        }
        let negative = raw.first == "-"
        if negative || raw.first == "+" { raw.removeFirst() }
        guard !raw.isEmpty, raw.count <= 30, raw.allSatisfy({ "0123456789., ".contains($0) || $0 == "\u{a0}" }) else { return nil }
        // A lone separator with three trailing digits is ambiguous. Never guess its scale.
        var fraction = 0
        if let position = raw.lastIndex(where: { $0 == "." || $0 == "," }) {
            let tail = String(raw[raw.index(after: position)...])
            guard (1...2).contains(tail.count), let cents = Int(tail) else { return nil }
            let decimal = raw[position]
            raw = String(raw[..<position])
            guard !raw.contains(decimal) else { return nil }
            fraction = tail.count == 1 ? cents * 10 : cents
        }
        let separators = Set(raw.filter { !$0.isNumber })
        if let grouping = separators.first {
            let chunks = raw.split(separator: grouping, omittingEmptySubsequences: false)
            guard separators.count == 1, (1...3).contains(chunks[0].count),
                  chunks.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            raw = chunks.joined()
        }
        guard let whole = Int(raw), whole <= DKK.maxOre / 100 else { return nil }
        let amount = whole * 100 + fraction
        guard amount <= DKK.maxOre else { return nil }
        return negative ? -amount : amount
    }

    private static func records(_ text: String, _ delimiter: Character) throws -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var closed = false
        var it = text.makeIterator()
        func endField() {
            row.append(field.trimmingCharacters(in: .whitespacesAndNewlines))
            field = ""
            closed = false
        }
        func endRow() {
            endField()
            if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
            row = []
        }
        while let char = it.next() {
            if quoted {
                if char == "\"" { quoted = false; closed = true } else { field.append(char) }
            } else if char == delimiter {
                endField()
            } else if char == "\n" {
                endRow()
            } else if char == "\"" && closed {
                field.append(char)
                quoted = true
                closed = false
            } else if char == "\"" && field.isEmpty {
                quoted = true
            } else if closed {
                guard char.isWhitespace else { throw StatementError.quoting }
            } else {
                field.append(char)
            }
        }
        guard !quoted else { throw StatementError.quoting }
        endRow()
        return rows
    }
}
