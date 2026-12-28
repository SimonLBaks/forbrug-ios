import Foundation

struct BankBatch: Codable {
    let transactions: [Posting]
    let accounts: Int
    let skipped: Int
}

/// Only the connector token needs to be accessible after first unlock. The
/// staging file may be created while locked, then read on the next unlock.
struct BankDelivery: Codable {
    let pairing: UUID
    let received: Date
    let batch: BankBatch

    @discardableResult
    func merge(into ledger: inout Ledger, pairing current: UUID) throws -> Int {
        guard pairing == current, batch.accounts > 0, batch.skipped >= 0 else { throw LedgerError.invalid }
        return try ledger.merge(batch.transactions)
    }
}

/// Nonfinancial scheduling metadata. Manual sync is always available. Network
/// failures and interrupted attempts also consume an automatic refresh window.
struct SyncPlan: Codable {
    static let spacing: TimeInterval = 8 * 60 * 60
    var lastAttempt: Date?
    var lastDownload: Date?
    var problem: Problem?

    enum Problem: String, Codable {
        case access, temporary, limited, interrupted, storage
    }

    func next(after lastSync: Date?, now: Date) -> Date {
        guard let last = [lastSync, lastAttempt, lastDownload].compactMap({ $0 }).max() else { return now }
        let wait: TimeInterval = problem == .limited || problem == .access ? 24 * 3600 : Self.spacing
        return min(last, now).addingTimeInterval(wait)
    }

    func due(after lastSync: Date?, now: Date) -> Bool {
        next(after: lastSync, now: now) <= now
    }

    mutating func begin(at date: Date) {
        lastAttempt = date
        problem = .interrupted
    }

    mutating func downloaded(at date: Date) {
        lastDownload = date
        problem = nil
    }
}
