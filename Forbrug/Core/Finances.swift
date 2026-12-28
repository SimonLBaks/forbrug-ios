import Foundation

struct FinanceSettings: Codable {
    var payday = 1
    var repayments: [String: String] = [:]   // incoming posting ID to original purchase ID
    var labels: [String: String] = [:]
    var labelRules: [String: String] = [:]
}

extension Ledger {
    private func labelKey(_ row: Posting) -> String {
        Merchant.match(row.text)?.ruleKey ?? row.key
    }

    var customLabels: [String] {
        Set(Array(finances.labels.values) + Array(finances.labelRules.values)).filter { !$0.isEmpty }.sorted()
    }

    func customLabel(_ row: Posting) -> String? {
        guard row.ore < 0 else { return nil }
        let name = finances.labels[row.id] ?? finances.labelRules[labelKey(row)]
        return name?.isEmpty == true ? nil : name
    }

    mutating func setCustomLabel(_ name: String, for row: Posting, remember: Bool) {
        guard row.ore < 0 else { return }
        let clean = String(name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(40))
        let key = labelKey(row)
        if remember && !key.isEmpty {
            finances.labelRules[key] = clean.isEmpty ? nil : clean
            finances.labels[row.id] = nil
        } else {
            // An empty override suppresses an inherited label on just this row.
            finances.labels[row.id] = clean == (finances.labelRules[key] ?? "") ? nil : clean
        }
    }

    func isPurchase(_ row: Posting) -> Bool { row.ore < 0 && category(row) != .transfer }

    func isPossibleReimbursement(_ row: Posting) -> Bool {
        guard row.ore > 0 else { return false }
        let tokens = Set(row.key.split(separator: " ").map(String.init))
        return tokens.isDisjoint(with: ["løn", "salary", "payroll", "lønindbetaling", "lønoverførsel"])
            && Category.suggest(row.text, mcc: row.mcc) != .transfer
    }

    var repaymentsByPurchase: [String: Int] {
        var result: [String: Int] = [:]
        for credit in rows where credit.ore > 0 {
            if let id = finances.repayments[credit.id] { result[id, default: 0] += credit.ore }
        }
        return result
    }

    func matchCandidates(for credit: Posting) -> [Posting] {
        guard isPossibleReimbursement(credit), finances.repayments[credit.id] == nil else { return [] }
        let available = repaymentsByPurchase
        let merchant = Merchant.match(credit.text)?.ruleKey
        let matches = rows.compactMap { row -> (Posting, Int)? in
            guard row.day <= credit.day, isPurchase(row),
                  -row.ore - available[row.id, default: 0] >= credit.ore else { return nil }
            let same = merchant.map { $0 == Merchant.match(row.text)?.ruleKey } ?? (row.key == credit.key)
            let exact = -row.ore - available[row.id, default: 0] == credit.ore
            return (row, (same ? 2 : 0) + (exact ? 1 : 0))
        }
        return matches.sorted { a, b in
            a.1 == b.1 ? a.0.day > b.0.day : a.1 > b.1
        }.map { $0.0 }
    }

    mutating func removeTransferLinks() {
        guard !finances.repayments.isEmpty else { return }
        let targets = Set(finances.repayments.values)
        let valid = Set(rows.filter { targets.contains($0.id) && isPurchase($0) }.map(\.id))
        finances.repayments = finances.repayments.filter { valid.contains($0.value) }
    }

    func likelyRefund(for credit: Posting) -> Posting? {
        guard isPossibleReimbursement(credit), finances.repayments[credit.id] == nil,
              let name = Merchant.match(credit.text)?.ruleKey else { return nil }
        let paid = repaymentsByPurchase
        let matches = rows.filter { row in
            row.day <= credit.day && row.ore == -credit.ore && paid[row.id] == nil &&
            isPurchase(row) && Merchant.match(row.text)?.ruleKey == name
        }
        return matches.count == 1 ? matches.first : nil
    }

    @discardableResult
    mutating func link(_ credit: Posting, to purchase: Posting) -> Bool {
        guard rows.contains(credit), rows.contains(purchase), isPossibleReimbursement(credit),
              finances.repayments[credit.id] == nil, purchase.day <= credit.day,
              isPurchase(purchase), credit.ore <= -purchase.ore - repaymentsByPurchase[purchase.id, default: 0]
        else { return false }
        finances.repayments[credit.id] = purchase.id
        return true
    }
}

struct PayPeriod {
    let start: String
    let end: String  // next payday, exclusive
    let credits: Int
    let spending: Int

    static func today(_ now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen") ?? .current
        return Days.month(from: now) + String(format: "-%02d", calendar.component(.day, from: now))
    }

    init(ledger: Ledger, asOf day: String) {
        let payday = min(31, max(1, ledger.finances.payday))
        let year = Int(day.prefix(4)) ?? 2000
        let month = Int(day.prefix(7).suffix(2)) ?? 1
        let index = year * 12 + month - 1
        func payDate(_ serial: Int) -> String {
            let prefix = String(format: "%04d-%02d-", serial / 12, serial % 12 + 1)
            var d = payday
            while d > 28 && Days.canonical(prefix + String(d)) == nil { d -= 1 }
            return prefix + String(format: "%02d", d)
        }
        let current = day >= payDate(index) ? index : index - 1
        let from = payDate(current)
        start = from
        end = payDate(current + 1)
        let payments = ledger.rows.filter { $0.day >= from && $0.day <= day }
        spending = payments.filter(ledger.isPurchase).reduce(0) { $0 - $1.ore }
        credits = payments.filter {
            $0.ore > 0 && Category.suggest($0.text, mcc: $0.mcc) != .transfer
        }.reduce(0) { $0 + $1.ore }
    }
}
