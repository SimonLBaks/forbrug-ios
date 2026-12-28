import SwiftUI

enum Source: String, CaseIterable, Identifiable, Codable {
    case sample = "Example"
    case bank = "Bank"
    case file = "CSV"
    var id: String { rawValue }
}

private struct Archive: Codable {
    var selected = Source.sample
    var ledgers: [Source: Ledger] = [.sample: .sample()]
    var lastSync: Date?
    var skipped = 0
    var accounts = 0
}

struct ImportPlan: Identifiable {
    let id = UUID()
    let ledger: Ledger
    let first: String
    let last: String
    let added: Int
    let skipped: Int
}

@MainActor
final class Book: ObservableObject {
    @Published private var archive = Archive()
    @Published var month = Days.month()
    @Published var issue: String?
    @Published var notice: String?
    @Published var tab = 0
    @Published private(set) var busy = false
    @Published private(set) var address: String?
    @Published private(set) var loadFailed = false
    private var lastAttempt: Date?
    private var archiveURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Forbrug", isDirectory: true).appendingPathComponent("ledger.json")
    }

    var ledger: Ledger { archive.ledgers[source] ?? Ledger() }
    var source: Source { archive.selected }
    var lastSync: Date? { archive.lastSync }
    var skipped: Int { archive.skipped }
    var accounts: Int { archive.accounts }

    init() { load() }

    func load() {
        do {
            do {
                archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: archiveURL))
                month = ledger.months.first ?? Days.month()
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                archive = Archive()
            }
            address = try Connection.read()?.origin.absoluteString
            loadFailed = false
        } catch {
            loadFailed = true
            issue = "Couldn’t open your saved data. Unlock the phone and retry. The saved file has been left untouched."
        }
    }

    @discardableResult
    private func commit(_ updated: Archive) -> Bool {
        guard !loadFailed else { return false }
        do {
            var directory = archiveURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try directory.setResourceValues(options)
            try JSONEncoder().encode(updated).write(to: archiveURL, options: [.atomic, .completeFileProtection])
            archive = updated
            return true
        } catch {
            issue = "Couldn’t save this change. Unlock the phone and check available storage."
            return false
        }
    }

    func select(_ source: Source) {
        var next = archive
        next.selected = source
        if commit(next) { month = ledger.months.first ?? Days.month() }
    }

    func clear() {
        var next = archive
        next.ledgers[source] = source == .sample ? .sample() : nil
        if source == .bank { next.lastSync = nil; next.skipped = 0; next.accounts = 0 }
        if commit(next) { month = ledger.months.first ?? Days.month() }
    }

    func classify(_ row: Posting, as category: Category, remember: Bool) -> Bool {
        var next = archive
        next.ledgers[source]?.classify(row, as: category, remember: remember)
        return commit(next)
    }

    func forget(_ key: String) {
        var next = archive
        next.ledgers[source]?.forget(key)
        commit(next)
    }

    func prepare(_ url: URL) async throws -> ImportPlan {
        let previous = archive.ledgers[.file] ?? Ledger()
        return try await Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let rows = try Statement.parse(try handle.read(upToCount: 10_000_001) ?? Data())
            var ledger = previous
            let count = try ledger.merge(rows)
            let dates = rows.map(\.day)
            return ImportPlan(ledger: ledger, first: dates.min() ?? "", last: dates.max() ?? "",
                              added: count, skipped: rows.count - count)
        }.value
    }

    func apply(_ plan: ImportPlan) {
        var next = archive
        next.ledgers[.file] = plan.ledger
        next.selected = .file
        if commit(next) { month = String(plan.last.prefix(7)); tab = 0 }
    }

    func pair(address: String, token: String) -> Bool {
        do {
            let connection = try Connection(address: address, token: token)
            try connection.save()
            self.address = connection.origin.absoluteString
            notice = "Pairing saved. Tap Sync now if you approved access on the setup page. Otherwise connect your bank first."
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    func forgetPairing() {
        do {
            try Connection.remove()
            address = nil
            notice = "Phone unpaired. Revoke any active consent separately with the bank or provider."
        } catch { issue = error.localizedDescription }
    }

    private func client() throws -> BankClient {
        guard let connection = try Connection.read() else { throw ConnectionError.setup }
        return BankClient(connection: connection)
    }

    func authorize() async -> URL? {
        guard !busy else { return nil }
        busy = true
        defer { busy = false }
        do {
            let link = try await client().authorize()
            notice = "Approve in your browser. Come back here and tap Sync now."
            return link
        } catch { issue = error.localizedDescription; return nil }
    }

    func refreshIfNeeded() async {
        guard !loadFailed, source == .bank, address != nil, let sync = lastSync,
              Date().timeIntervalSince(lastAttempt ?? sync) > 8 * 3600 else { return }
        await syncBank(automatic: true)
    }

    func syncBank(automatic: Bool = false) async {
        guard !busy else { return }
        busy = true
        lastAttempt = Date()
        defer { busy = false }
        do {
            let result = try await client().fetch()
            var next = archive
            var bank = next.ledgers[.bank] ?? Ledger()
            let viewingLatest = source == .bank && (bank.rows.isEmpty || month == bank.rows.first?.month)
            let added = try bank.merge(result.transactions)
            next.ledgers[.bank] = bank
            next.lastSync = Date()
            next.skipped = result.skipped
            next.accounts = result.accounts
            if !automatic { next.selected = .bank }
            if commit(next) {
                notice = "Synced · \(added) new transactions"
                if !automatic || viewingLatest { month = bank.rows.first?.month ?? Days.month() }
                if !automatic { tab = 0 }
            }
        } catch {
            if automatic { notice = "Sync failed. \(error.localizedDescription)" }
            else { issue = error.localizedDescription }
        }
    }

    func disconnect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await client().disconnect()
            try Connection.remove()
            address = nil
            notice = "Disconnected. Saved transactions stay on this phone until you clear them."
        } catch { issue = error.localizedDescription }
    }
}
