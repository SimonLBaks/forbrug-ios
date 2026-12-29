import Foundation

/// A statement is a schedule only. Booking a payment always requires an actual posting.
struct ScheduledBill: Codable, Equatable, Identifiable {
    var id = UUID()
    var day: String
    var payee: String
    var ore: Int
    var category: Category? = nil

    var month: String { String(day.prefix(7)) }

    var isValid: Bool {
        Days.canonical(day) == day && (1...DKK.maxOre).contains(ore)
            && payee.count <= 160 && payee.contains(where: \.isLetter)
            && payee.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
            && category != .credit && category != .transfer
    }

    static func samePayee(_ first: String, _ second: String) -> Bool {
        guard let key = BillPayee(first)?.key else { return false }
        return key == BillPayee(second)?.key
    }

    fileprivate var previousMonth: String {
        let year = Int(day.prefix(4)) ?? 0
        let number = Int(month.suffix(2)) ?? 0
        return String(format: "%04d-%02d", number == 1 ? year - 1 : year, number == 1 ? 12 : number - 1)
    }

    fileprivate var bookingDays: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let due = calendar.date(from:
            DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return [] }
        return (-3...3).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: due) else { return nil }
            let ymd = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", ymd.year!, ymd.month!, ymd.day!)
        }
    }
}

struct BillStatus: Identifiable {
    let bill: ScheduledBill
    let category: Category
    let matched: Posting?
    let previousOre: Int?
    var id: UUID { bill.id }
}

/// A broad merchant substring is helpful for suggesting a category but could
/// merge two divisions of the same provider. Only accept whole payee aliases.
private struct BillPayee {
    let merchant: Merchant?
    let key: String

    private static let prefixes: Set<String> = ["bs", "pbs", "betalingsservice", "betaling", "til", "fra"]
    private static let generic: Set<String> = [
        "mobilepay", "paypal", "stripe", "nets", "klarna", "visa", "dankort", "betalinger",
        "overførsel", "konto", "forsikring", "husleje", "unknown", "ukendt", "payment",
        "ref", "aftalenr", "apple", "com", "bill", "bank", "transfer", "kort", "kortkøb",
        "card", "purchase", "dkk", "direkte", "debit", "direct", "mastercard", "gebyr"
    ]

    private static func words(_ name: String) -> [String] {
        var tokens = Category.normalize(name.replacingOccurrences(of: "+", with: " plus "))
            .split(separator: " ").map(String.init)[...]
        while let first = tokens.first, prefixes.contains(first) || isReference(first) {
            tokens.removeFirst()
        }
        if let last = tokens.last, isReference(last) {
            tokens.removeLast()
            if let label = tokens.last, ["ref", "aftalenr", "nr"].contains(label) { tokens.removeLast() }
        }
        if tokens.suffix(2).elementsEqual(["a", "s"]) { tokens.removeLast(2) }
        else if let last = tokens.last, ["aps", "as", "amba"].contains(last) { tokens.removeLast() }
        return Array(tokens)
    }

    private static func isReference(_ token: String) -> Bool {
        token.count >= 6 && token.allSatisfy(\.isNumber)
    }

    private static let aliases: [String: Merchant] = {
        var index: [String: Merchant] = [:]
        for (category, entries) in Merchant.directory {
            for line in entries.split(separator: "\n") {
                let names = line.split(separator: "|").map(String.init)
                guard let name = names.first else { continue }
                let merchant = Merchant(name: name, category: category)
                for alias in names { index[words(alias).joined()] = merchant }
            }
        }
        return index
    }()

    init?(_ name: String) {
        let words = Self.words(name)
        let brand = Self.aliases[words.joined()]
        guard brand != nil || words.contains(where: {
            !Self.generic.contains($0) && $0.filter(\.isLetter).count >= 3
        }) else { return nil }
        merchant = brand
        key = brand?.ruleKey ?? words.joined(separator: " ")
    }
}

extension Ledger {
    mutating func replaceBills(_ bills: [ScheduledBill], for month: String) throws {
        let retained = scheduledBills.filter { $0.month != month }
        var ids = Set(retained.map(\.id))
        guard Days.canonical(month + "-01") == month + "-01", retained.count + bills.count <= DKK.maxRows,
              bills.allSatisfy({ $0.isValid && $0.month == month && ids.insert($0.id).inserted })
        else { throw LedgerError.invalid }
        scheduledBills = (retained + bills).sorted { $0.day < $1.day }
    }

    func scheduledCategory(_ bill: ScheduledBill) -> Category {
        if let override = bill.category { return override }
        let name = Category.normalize(bill.payee)
        let store = BillPayee(bill.payee)?.merchant ?? Merchant.match(bill.payee)
        let suggested = store.map { rules[$0.ruleKey] ?? $0.category }
        let choice = rules[name] ?? suggested ?? Category.fallback(bill.payee, mcc: nil)
        return choice == .transfer ? .review : choice
    }

    /// Recompute on demand after imports and edits. The amount, date window
    /// and payee have to identify exactly one partner in both directions.
    var billStatuses: [BillStatus] {
        guard !scheduledBills.isEmpty else { return [] }
        var byMonth: [String: [ScheduledBill]] = [:]
        var byCharge: [String: [UUID]] = [:]
        var historyMonths = Set<String>()
        var days = Set<String>()
        for bill in scheduledBills {
            guard let key = BillPayee(bill.payee)?.key else { continue }
            byMonth[bill.month + "|" + key, default: []].append(bill)
            historyMonths.insert(bill.previousMonth)
            for day in bill.bookingDays {
                days.insert(day)
                byCharge[day + "|" + String(bill.ore) + "|" + key, default: []].append(bill.id)
            }
        }

        var history: [String: [Posting]] = [:]
        var candidates: [UUID: Posting] = [:]
        var ambiguous = Set<UUID>()
        for row in rows where row.ore < 0 && (days.contains(row.day) || historyMonths.contains(row.month)) {
            guard let key = BillPayee(row.text)?.key, isPurchase(row) else { continue }
            if historyMonths.contains(row.month) {
                history[row.month + "|" + key, default: []].append(row)
            }
            guard let claims = byCharge[row.day + "|" + String(-row.ore) + "|" + key] else { continue }
            if claims.count == 1, let id = claims.first {
                if candidates.updateValue(row, forKey: id) != nil { ambiguous.insert(id) }
            } else {
                ambiguous.formUnion(claims)
            }
        }

        func previousAmount(_ bill: ScheduledBill) -> Int? {
            guard let key = BillPayee(bill.payee)?.key, byMonth[bill.month + "|" + key]?.count == 1
            else { return nil }
            let prior = bill.previousMonth + "|" + key
            if let previous = byMonth[prior] {
                return previous.count == 1 ? previous.first?.ore : nil
            }
            // An early booking of this month's bill cannot serve as its own baseline.
            guard let debits = history[prior], debits.count == 1, let previous = debits.first,
                  byCharge[previous.day + "|" + String(-previous.ore) + "|" + key] == nil
            else { return nil }
            return -previous.ore
        }

        return scheduledBills.map { bill in
            let match = ambiguous.contains(bill.id) ? nil : candidates[bill.id]
            let group = bill.category ?? match.map { category($0) } ?? scheduledCategory(bill)
            return BillStatus(bill: bill, category: group, matched: match, previousOre: previousAmount(bill))
        }
    }
}
