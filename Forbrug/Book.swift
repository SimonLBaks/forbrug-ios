import SwiftUI
import UIKit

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
    static let shared = Book()
    private static let planKey = "bank-refresh-plan"
    @Published private(set) var automatic = false
    @Published private(set) var schedulingUnavailable = false
    @Published private(set) var plan = SyncPlan() {
        didSet {
            if let bytes = try? JSONEncoder().encode(plan) {
                UserDefaults.standard.set(bytes, forKey: Self.planKey)
            }
        }
    }

    private(set) var revision = 0
    private var reportCache: RecurrenceReport?
    var recurrence: RecurrenceState { ledger.recurrence }
    var recurringReport: RecurrenceReport {
        if let reportCache, reportCache.asOf == RecurrenceReport.today { return reportCache }
        let current = RecurrenceReport(ledger: ledger, state: recurrence)
        reportCache = current
        return current
    }

    private func revised() {
        revision += 1
        reportCache = nil
    }

    private var archiveURL: URL { ProtectedInbox.directory.appendingPathComponent("ledger.json") }

    var ledger: Ledger { archive.ledgers[source] ?? Ledger() }
    var source: Source { archive.selected }
    var lastSync: Date? { archive.lastSync }
    var skipped: Int { archive.skipped }
    var accounts: Int { archive.accounts }

    private init() {
        if let bytes = UserDefaults.standard.data(forKey: Self.planKey),
           let saved = try? JSONDecoder().decode(SyncPlan.self, from: bytes) { plan = saved }
        load()
    }

    func load() {
        guard UIApplication.shared.isProtectedDataAvailable else { loadFailed = true; return }
        do {
            do {
                archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: archiveURL))
                month = ledger.months.first ?? Days.month()
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                archive = Archive()
            }
            revised()
            var connection = try Connection.read()
            if var older = connection, older.pairing == nil || older.automatic == nil {
                older.pairing = UUID()
                older.automatic = true
                try older.save()
                connection = older
            }
            address = connection?.origin.absoluteString
            automatic = connection?.automatic == true
            if loadFailed { issue = nil }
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
            try ProtectedInbox.prepare()
            try JSONEncoder().encode(updated).write(to: archiveURL, options: [.atomic, .completeFileProtection])
            revised()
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
        guard !busy else { return }
        if source == .bank {
            if automatic && !setAutomatic(false) { return }
            do { try ProtectedInbox.clear() }
            catch { issue = "Couldn’t clear the pending download."; return }
            plan = SyncPlan()
        }
        var next = archive
        next.ledgers[source] = source == .sample ? .sample() : nil
        if source == .bank { next.lastSync = nil; next.skipped = 0; next.accounts = 0 }
        if commit(next) { month = ledger.months.first ?? Days.month() }
    }

    @discardableResult
    func updateLedger(_ edit: (inout Ledger) -> Void) -> Bool {
        var next = archive
        var changed = ledger
        edit(&changed)
        changed.removeTransferLinks()
        next.ledgers[source] = changed
        return commit(next)
    }

    func saveRecurrence(_ state: RecurrenceState) {
        updateLedger { $0.recurrence = state }
    }

    func classify(_ row: Posting, as category: Category, remember: Bool) -> Bool {
        updateLedger { $0.classify(row, as: category, remember: remember) }
    }

    func forget(_ key: String) {
        updateLedger { $0.forget(key) }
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
            guard !busy else { return false }
            try ProtectedInbox.clear()
            try connection.save()
            self.address = connection.origin.absoluteString
            automatic = true
            plan = SyncPlan()
            scheduleRefresh()
            notice = "Pairing saved. Tap Sync now if you approved access on the setup page. Otherwise connect your bank first."
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    private func removeConnection() throws {
        try ProtectedInbox.clear()
        try Connection.remove()
        address = nil
        automatic = false
        plan = SyncPlan()
        RefreshDelegate.cancel()
    }

    func forgetPairing() {
        guard !busy else { return }
        do {
            try removeConnection()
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

    @discardableResult
    func setAutomatic(_ enabled: Bool) -> Bool {
        guard !busy, !loadFailed else { return false }
        do {
            guard var connection = try Connection.read() else { throw ConnectionError.setup }
            connection.automatic = enabled
            try connection.save()
            automatic = enabled
            scheduleRefresh()
            notice = enabled ? "Automatic refresh enabled." : "Automatic refresh off. You can still sync manually."
            return true
        } catch { issue = error.localizedDescription; return false }
    }

    func scheduleRefresh() {
        guard !loadFailed else { return }
        guard automatic, address != nil else {
            RefreshDelegate.cancel()
            schedulingUnavailable = false
            return
        }
        schedulingUnavailable = !RefreshDelegate.schedule(plan.next(after: lastSync, now: Date()))
            || UIApplication.shared.backgroundRefreshStatus != .available
    }

    var syncMessage: String? {
        switch plan.problem {
        case .access: return "Check your pairing or bank consent. Open the private setup page for details."
        case .limited: return "The bank limited requests. Automatic sync will wait a day."
        case .interrupted: return busy ? nil : "The last download was interrupted. Your saved data is unchanged."
        case .temporary: return "Couldn’t refresh. Check your private network. You can retry with Sync now."
        case .storage: return "Couldn’t import the bank download. Unlock your phone, check storage and try Sync now."
        case nil: return nil
        }
    }

    func refreshIfNeeded() async {
        if loadFailed { load() }
        guard !loadFailed, !busy else { return }
        defer { scheduleRefresh() }
        guard address != nil else { return }
        do {
            if let connection = try Connection.read() {
                try importPending(connection: connection)
            }
        } catch {
            plan.problem = .storage
            return
        }
        guard automatic, plan.due(after: lastSync, now: Date()) else { return }
        await syncBank(automatic: true)
    }

    /// The background path can run before the ledger can be read. Never replace
    /// that file from this path. Store the response for an unlocked merge.
    func backgroundRefresh() async -> Bool {
        let now = Date()
        // Schedule a successor before any work that iOS might interrupt.
        _ = RefreshDelegate.schedule(now.addingTimeInterval(SyncPlan.spacing))
        guard !busy, !Task.isCancelled else { return false }
        do {
            guard let connection = try Connection.read(), connection.automatic == true else {
                RefreshDelegate.cancel()
                return true
            }
            guard plan.due(after: lastSync, now: now) else {
                _ = RefreshDelegate.schedule(plan.next(after: lastSync, now: now))
                return true
            }
            busy = true
            defer { busy = false }
            try await download(connection: connection, background: true, manual: false)
            return true
        } catch {
            failed(error, manual: false)
            return false
        }
    }

    func syncBank(automatic isAutomatic: Bool = false) async {
        guard !busy, !loadFailed else { return }
        busy = true
        defer { busy = false; scheduleRefresh() }
        do {
            let connection = try client().connection
            try await download(connection: connection, background: false, manual: !isAutomatic)
        } catch { failed(error, manual: !isAutomatic) }
    }

    private func download(connection: Connection, background: Bool, manual: Bool) async throws {
        guard let pairing = connection.pairing else { throw ConnectionError.setup }
        try Task.checkCancellation()
        plan.begin(at: Date())
        notice = nil
        let result = try await BankClient(connection: connection).fetch(background: background)
        try Task.checkCancellation()
        let delivery = BankDelivery(pairing: pairing, received: Date(), batch: result)
        // Save before merging so locking the phone during a request loses no data.
        try ProtectedInbox.save(delivery)
        plan.downloaded(at: delivery.received)
        if UIApplication.shared.isProtectedDataAvailable && !loadFailed {
            try importPending(connection: connection, manualDate: manual ? delivery.received : nil)
        }
    }

    private func importPending(connection: Connection, manualDate: Date? = nil) throws {
        try ProtectedInbox.drain { item in
            guard item.pairing == connection.pairing else { return }
            try accept(item, connection: connection, manual: item.received == manualDate)
        }
    }

    private func accept(_ delivery: BankDelivery, connection: Connection, manual: Bool) throws {
        guard let pairing = connection.pairing else { throw ConnectionError.setup }
        var next = archive
        var bank = next.ledgers[.bank] ?? Ledger()
        let viewingLatest = source == .bank && (bank.rows.isEmpty || month == bank.rows.first?.month)
        let added = try delivery.merge(into: &bank, pairing: pairing)
        next.ledgers[.bank] = bank
        if delivery.received >= (next.lastSync ?? .distantPast) {
            next.lastSync = delivery.received
            next.skipped = delivery.batch.skipped
            next.accounts = delivery.batch.accounts
        }
        if manual { next.selected = .bank }
        guard commit(next) else { throw LedgerError.invalid }
        if plan.problem == .storage { plan.problem = nil }
        notice = "Synced · \(added) new transactions"
        if manual || viewingLatest { month = bank.rows.first?.month ?? Days.month() }
        if manual { tab = 0 }
    }

    private func failed(_ error: Error, manual: Bool) {
        if let connectionError = error as? ConnectionError {
            switch connectionError {
            case .needsConsent, .denied, .setup: plan.problem = .access
            case .limited: plan.problem = .limited
            default: plan.problem = .temporary
            }
        } else if error is CancellationError {
            plan.problem = .interrupted
        } else {
            plan.problem = .storage
        }
        if manual { issue = error.localizedDescription }
    }

    func disconnect() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await client().disconnect()
            try removeConnection()
            notice = "Disconnected. Saved transactions stay on this phone until you clear them."
        } catch { issue = error.localizedDescription }
    }
}
