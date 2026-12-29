import Foundation

enum BillStatementError: LocalizedError {
    case size, layout, period, payment, total

    var errorDescription: String? {
        switch self {
        case .size: return "Choose a single monthly statement with at most 500 payments."
        case .layout: return "No scheduled payments found. Choose an original Betalingsoversigt PDF with selectable text."
        case .period: return "The payment dates don’t identify one valid statement month. Choose a single monthly overview."
        case .payment: return "Couldn’t read a payment safely. Check that the PDF lists outgoing payments in Danish kroner."
        case .total: return "Couldn’t verify every payment against the printed account totals. Check that all pages are included."
        }
    }
}

/// Only validated debits leave this parser. Never return the document text,
/// account numbers or invoice lines, even in errors.
struct BillStatement {
    let month: String
    let bills: [ScheduledBill]
    let totalOre: Int

    private static let months = ["JANUAR", "FEBRUAR", "MARTS", "APRIL", "MAJ", "JUNI",
                                 "JULI", "AUGUST", "SEPTEMBER", "OKTOBER", "NOVEMBER", "DECEMBER"]
    private static let period = try! NSRegularExpression(
        pattern: #"^(?:BETALINGSOVERSIGT(?: FOR)?[: ]+|MÅNED[: ]+)?(?:0?1\.? ?)?("#
            + months.joined(separator: "|") + #") ([0-9]{4})(?: SIDE [0-9]+(?: AF [0-9]+)?)?$"#)
    private static let payment = try! NSRegularExpression(
        pattern: #"^(?:DEN )?([0-9]{1,2})\.? ?([A-Z]+)(?: ([0-9]{4}))? BETALES (?:DETTE BELØB )?(?:VEDR\.? )?AFTALE ?(?:NR\.?|NUMMER)[: ]*[\dX*.-]*$"#)
    private static let total = try! NSRegularExpression(
        pattern: #"^I ?ALT (?:HÆVES|TRÆKKES)(?: DER)? (?:PÅ|FRA) (?:DIN )?KONTO(?: ?NR\.?)?[ :.\dX*-]*$"#)
    private static let amount = try! NSRegularExpression(
        pattern: #"(?:^| |:)(?:(?:DKK|KR\.?) )?([0-9.]+,[0-9]{2})(?: ?(?:DKK|KR\.?))?$"#)
    private static let privateSuffix = try! NSRegularExpression(
        pattern: #"\b(?:BS[- ]?)?(?:AFTALE|KUNDE|MEDLEMS?|POLICE|FAKTURA|DEBITOR|ABONNEMENTS?|KONTO|REG|CVR|CPR|PBS|REF)(?:\.? ?(?:NR|NUMMER|ID|ERENCE))?\b|[0-9]{4,}|@"#,
        options: .caseInsensitive)

    static func parse(_ text: String) throws -> BillStatement {
        guard text.utf8.count <= 1_000_000 else { throw BillStatementError.size }
        // Preserve page boundaries so a recipient's name on the next page
        // cannot silently become the payee of a truncated payment heading.
        let raw = text.replacingOccurrences(of: "\u{0c}", with: "\n<PAGE>\n")
            .split(whereSeparator: { $0.isNewline })
        guard raw.count <= 15_000 else { throw BillStatementError.size }
        let lines = try raw.compactMap { row -> String? in
            guard row.utf8.count <= 2_000 else { throw BillStatementError.size }
            let line = row.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            return line.isEmpty ? nil : line.precomposedStringWithCanonicalMapping
        }
        // A date in the page footer can be the only indication of the year.
        // Never infer it from today's date or an invoice's service period.
        let statementMonth = try monthOfStatement(lines)
        var bills = [ScheduledBill]()
        var balance = 0
        var index = 0
        while index < lines.count {
            let line = lines[index].uppercased()
            index += 1
            let isTotal = line.hasPrefix("I ALT HÆVES") || line.hasPrefix("IALT HÆVES")
                || line.hasPrefix("I ALT TRÆKKES") || line.hasPrefix("IALT TRÆKKES")
            let isCharge = line.contains("BETALES DETTE BELØB") || line.contains("BETALES AFTALE")
                || line.contains("BETALES VEDR.")
            if line.contains("INDSÆTTES DETTE BELØB") || line.hasPrefix("I ALT INDSÆTTES") {
                throw BillStatementError.payment
            }
            guard isTotal || isCharge else { continue }
            let (heading, ore) = try splitAmount(line, lines: lines, index: &index)
            let range = NSRange(heading.startIndex..., in: heading)
            if isTotal {
                guard total.firstMatch(in: heading, range: range) != nil, balance == ore else {
                    throw BillStatementError.total
                }
                balance = 0
                continue
            }
            guard bills.count < 500 else { throw BillStatementError.size }
            guard let match = payment.firstMatch(in: heading, range: range), index < lines.count else {
                throw BillStatementError.payment
            }
            let name = (heading as NSString).substring(with: match.range(at: 2))
            guard let number = months.firstIndex(of: name) else { throw BillStatementError.period }
            let day = (heading as NSString).substring(with: match.range(at: 1))
            guard statementMonth.hasSuffix(String(format: "-%02d", number + 1)),
                  let date = Days.canonical(statementMonth + "-" + day) else { throw BillStatementError.period }
            if match.range(at: 3).location != NSNotFound,
               (heading as NSString).substring(with: match.range(at: 3)) != String(statementMonth.prefix(4)) {
                throw BillStatementError.period
            }
            let payee = try readPayee(lines, index: &index)
            bills.append(ScheduledBill(day: date, payee: payee, ore: ore))
            balance += ore
        }
        guard !bills.isEmpty else { throw BillStatementError.layout }
        guard balance == 0 else { throw BillStatementError.total }
        return BillStatement(month: statementMonth, bills: bills, totalOre: bills.reduce(0) { $0 + $1.ore })
    }

    private static func monthOfStatement(_ lines: [String]) throws -> String {
        var result: String?
        for line in lines {
            let upper = line.uppercased()
            guard let match = period.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)),
                  let number = months.firstIndex(of: (upper as NSString).substring(with: match.range(at: 1)))
            else { continue }
            let year = (upper as NSString).substring(with: match.range(at: 2))
            let month = year + String(format: "-%02d", number + 1)
            guard result == nil || result == month else { throw BillStatementError.period }
            result = month
        }
        guard let result else { throw lines.isEmpty ? BillStatementError.layout : BillStatementError.period }
        return result
    }

    // Only the amount column on the heading (or a whole amount on its
    // own line) is authoritative. Itemised charges below it are ignored.
    private static func splitAmount(_ line: String, lines: [String], index: inout Int) throws -> (String, Int) {
        if let match = amount.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
           let ore = Statement.parseAmount((line as NSString).substring(with: match.range(at: 1))), ore > 0 {
            return ((line as NSString).substring(to: match.range.location), ore)
        }
        if index < lines.count {
            let next = lines[index].uppercased()
            if let match = amount.firstMatch(in: next, range: NSRange(next.startIndex..., in: next)),
               match.range.location == 0,
               let ore = Statement.parseAmount((next as NSString).substring(with: match.range(at: 1))), ore > 0 {
                index += 1
                return (line, ore)
            }
        }
        throw BillStatementError.payment
    }

    private static func readPayee(_ lines: [String], index: inout Int) throws -> String {
        // If a heading ends a page, skip the page furniture (including the
        // addressee) only up to the matching continuation on the next page.
        if lines[index].uppercased().hasPrefix("OVERFØRT TIL NÆSTE SIDE") {
            index += 1
            while index < lines.count {
                let part = lines[index].uppercased()
                index += 1
                if part.hasPrefix("OVERFØRT FRA FORRIGE SIDE") { break }
                if part.hasPrefix("OVERFØRT") || part.contains("BETALES") || part.contains("HÆVES PÅ KONTO") {
                    throw BillStatementError.payment
                }
            }
        }
        guard index < lines.count else { throw BillStatementError.payment }
        let line = lines[index]
        index += 1
        var name = line
        if let match = privateSuffix.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) {
            name = (line as NSString).substring(to: match.range.location)
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,:-./"))
        }
        let upper = line.uppercased()
        guard upper != "<PAGE>", !upper.hasPrefix("SIDE "), !upper.hasPrefix("FRA "),
              period.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)) == nil,
              name.count <= 160, name.contains(where: { $0.isLetter }),
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !upper.contains("BETALES"), !upper.contains("BETALINGSOVERSIGT"),
              !upper.hasPrefix("I ALT"), !upper.hasPrefix("IALT"), !upper.hasPrefix("OVERFØRT"),
              amount.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)) == nil
        else { throw BillStatementError.payment }
        return name
    }
}
