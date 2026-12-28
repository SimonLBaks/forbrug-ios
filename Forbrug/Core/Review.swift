import Foundation

/// Stored with each ledger, so a bank correction cannot leak into CSV or example data.
struct ReviewState: Codable {
    fileprivate var names: [String: String] = [:]
    fileprivate var descriptionNames: [String: String] = [:]
    fileprivate var checkedCounts: [String: Int] = [:]
}

enum ReviewReason: String, CaseIterable, Identifiable {
    case ambiguous = "Unclear name"
    case unknown = "No match"
    case conflict = "Mixed signals"
    case weak = "Broad match"
    case duplicate = "Possible duplicate"

    var id: String { rawValue }
}

struct ReviewItem: Identifiable {
    let row: Posting
    let category: Category
    let reasons: [ReviewReason]
    let copies: Int
    var id: String { row.id }
}

struct ReviewSuggestion: Identifiable {
    let category: Category
    let explanation: String
    var id: Category { category }
}

struct ReviewContext {
    let item: ReviewItem
    let basis: String
    let suggestions: [ReviewSuggestion]
    let related: [Posting]
    let matchingIDs: Set<String>
    let ruleCount: Int
}

extension Posting {
    /// Keep punctuation. In particular Wolt+ and Wolt have different meanings.
    var descriptionKey: String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    fileprivate var chargeKey: String { day + "|" + String(ore) + "|" + descriptionKey }

    private static let wrappers: Set<String> = [
        "kort", "visa", "mc", "dankort", "mastercard", "visadankort", "køb", "kortkøb",
        "betaling", "betalingsservice", "card", "purchase", "pos", "ref", "dk", "dkk", "payment"
    ]
    private static let processors: Set<String> = [
        "mobilepay", "paypal", "klarna", "nets", "stripe", "sumup", "izettle", "vipps",
        "applepay", "googlepay", "google", "pay", "apple", "com", "bill", "betaling", "overførsel"
    ]

    /// This loose key is strictly for showing context. It never writes a rule or joins payments.
    var reviewClue: String? {
        let words = key.split(separator: " ").map(String.init).filter {
            !Self.wrappers.contains($0) && $0.filter(\.isNumber).count < 4
        }
        guard words.contains(where: { $0.filter(\.isLetter).count >= 3 && !Self.processors.contains($0) }) else {
            return nil
        }
        return words.joined(separator: " ")
    }

    fileprivate var unclear: Bool {
        guard reviewClue != nil else { return true }
        return key.split(separator: " ").contains { Self.processors.contains(String($0)) }
    }
}

extension Ledger {
    func personalName(_ row: Posting) -> String? {
        let name = reviewState.names[row.id] ?? reviewState.descriptionNames[row.descriptionKey]
        return name?.isEmpty == false ? name : nil
    }

    func displayName(_ row: Posting) -> String {
        personalName(row) ?? Merchant.match(row.text)?.name ?? row.text
    }

    /// The empty per-payment value hides an inherited name on this occurrence only.
    mutating func setPersonalName(_ raw: String, for row: Posting, remember: Bool) {
        let name = String(raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(60))
        if remember {
            reviewState.descriptionNames[row.descriptionKey] = name.isEmpty ? nil : name
            reviewState.names[row.id] = nil
        } else {
            let inherited = reviewState.descriptionNames[row.descriptionKey] ?? ""
            reviewState.names[row.id] = name == inherited ? nil : name
        }
    }

    private func assessment(_ row: Posting, copies: Int) -> ReviewItem {
        let group = category(row)
        var reasons: [ReviewReason] = []
        if row.ore < 0 && group != .transfer {
            let store = Merchant.match(row.text)
            let rule = rules[row.key] ?? store.flatMap { rules[$0.ruleKey] }
            if group == .review {
                reasons.append(row.unclear ? .ambiguous : .unknown)
            } else if overrideCategory(row) == nil && rule == nil {
                let code = Category.fallback("", mcc: row.mcc)
                if code != .review && code != group {
                    reasons.append(.conflict)
                } else if store == nil {
                    reasons.append(row.unclear ? .ambiguous : .weak)
                }
            }
            if copies > 1 && reviewState.checkedCounts[row.chargeKey] != copies {
                reasons.append(.duplicate)
            }
        }
        return ReviewItem(row: row, category: group, reasons: reasons, copies: copies)
    }

    func reviewItems(month: String? = nil) -> [ReviewItem] {
        let debits = rows.filter { $0.ore < 0 && (month == nil || $0.month == month) }
        var counts: [String: Int] = [:]
        for row in debits { counts[row.chargeKey, default: 0] += 1 }
        return debits.compactMap { row in
            let item = assessment(row, copies: counts[row.chargeKey] ?? 1)
            return item.reasons.isEmpty ? nil : item
        }
    }

    /// Acknowledge only the visible group. A newly synced third charge reopens the check.
    mutating func checkCopies(of row: Posting, count: Int) {
        guard count > 1 else { return }
        reviewState.checkedCounts[row.chargeKey] = count
    }

    private func canBatch(_ other: Posting, like row: Posting) -> Bool {
        guard other.ore < 0, other.descriptionKey == row.descriptionKey, other.mcc == row.mcc,
              overrideCategory(other) == nil, category(other) == .review else { return false }
        return true
    }

    /// Exact, explicitly previewed unresolved payments only. No effect on future imports.
    mutating func categorizeMatches(of row: Posting, as choice: Category, ids: Set<String>) {
        guard choice != .review, choice != .credit, row.reviewClue != nil, ids.contains(row.id) else { return }
        let targets = rows.filter { ids.contains($0.id) && canBatch($0, like: row) }
        for target in targets { classify(target, as: choice, remember: false) }
    }

    func reviewContext(for row: Posting) -> ReviewContext {
        let store = Merchant.match(row.text)
        let clue = row.reviewClue
        let key = row.descriptionKey
        let charge = row.chargeKey
        let exactRule = rules[row.key]
        let rule = exactRule ?? store.flatMap { rules[$0.ruleKey] }
        let code = Category.fallback("", mcc: row.mcc)
        let term = Category.fallback(row.text, mcc: nil)
        var copies = 0
        var related: [Posting] = []
        var matchingIDs = Set<String>()
        var votes: [Category: Int] = [:]
        var ruleCount = 0
        for other in rows where other.ore < 0 {
            let exact = other.descriptionKey == key
            if exact && other.chargeKey == charge { copies += 1 }
            let manual = overrideCategory(other)
            let sameStore = store.map { Merchant.match(other.text)?.ruleKey == $0.ruleKey } ?? false
            let inRule = store == nil ? other.key == row.key :
                (sameStore && (other.key == row.key || rules[other.key] == nil))
            if inRule && (other.id == row.id || manual == nil) { ruleCount += 1 }
            if exact && clue != nil && canBatch(other, like: row) { matchingIDs.insert(other.id) }
            guard other.id != row.id else { continue }
            let similar = clue != nil && clue == other.reviewClue
            if exact || sameStore || similar {
                related.append(other)
                if let manual, manual != .review, manual != .transfer, manual != .credit,
                   (sameStore || (store == nil && similar && Merchant.match(other.text) == nil)) {
                    votes[manual, default: 0] += 1
                }
            }
        }
        let item = assessment(row, copies: copies)
        let basis: String
        if row.ore >= 0 {
            basis = "Incoming money is shown separately from spending."
        } else if overrideCategory(row) != nil {
            basis = "You chose a category for this payment."
        } else if rule != nil {
            basis = exactRule != nil ? "Your saved description rule applies." : "Your saved merchant rule applies."
        } else if let store {
            basis = "The bank text matches \(store.name) in the merchant directory."
        } else if term != .review {
            basis = "A word in the bank text suggests \(term.rawValue.lowercased())."
        } else if code != .review {
            basis = "Only the bank’s merchant code suggests a category. Check what you bought."
        } else if row.unclear {
            basis = "The bank text may identify a payment service or reference instead of the seller."
        } else {
            basis = "No merchant or category matched this bank text."
        }
        var suggestions: [ReviewSuggestion] = []
        if votes.count == 1, let (choice, count) = votes.first {
            let detail = count == 1 ? "one similar payment" : "\(count) similar payments"
            suggestions.append(ReviewSuggestion(category: choice, explanation: "You chose this for \(detail)."))
        }
        if code != .review, let mcc = row.mcc, !suggestions.contains(where: { $0.category == code }) {
            suggestions.append(ReviewSuggestion(category: code, explanation: "Bank merchant code \(mcc)"))
        }
        if !matchingIDs.contains(row.id) { matchingIDs.removeAll() }
        return ReviewContext(item: item, basis: basis, suggestions: suggestions,
                             related: related, matchingIDs: matchingIDs, ruleCount: ruleCount)
    }
}
