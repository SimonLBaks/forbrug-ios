import Foundation

/// A snapshot of gross outgoing payments in one ledger. Never combine data sources.
struct SpendingInsights {
    final class Payment: Identifiable {
        let row: Posting
        let group: Category
        let name: String
        var id: String { row.id }
        var amount: Int { -row.ore }

        init(_ row: Posting, group: Category, name: String) {
            self.row = row
            self.group = group
            self.name = name
        }
    }

    struct Period: Identifiable {
        enum Coverage { case missing, partial, withinHistory }

        let id: String
        let coverage: Coverage
        let payments: [Payment]
        let total: Int
    }

    struct Place: Identifiable {
        let id: String
        let name: String
        let total: Int
        let payments: [Payment]
    }

    struct Change: Identifiable {
        let group: Category
        let current: [Payment]
        let previous: [Payment]
        let newTotal: Int
        let oldTotal: Int
        var id: Category { group }
        var difference: Int { newTotal - oldTotal }
    }

    struct Comparison {
        let previousMonth: String
        let start: Int
        let end: Int
        let changes: [Change]
        var total: Int { changes.reduce(0) { $0 + $1.newTotal } }
        var earlier: Int { changes.reduce(0) { $0 + $1.oldTotal } }
        var difference: Int { total - earlier }
    }

    struct Rise: Identifiable {
        let group: Category
        let periods: [Period]
        var id: Category { group }
        var difference: Int { periods[2].total - periods[0].total }
    }

    struct Standout: Identifiable {
        let payment: Payment
        let median: Int
        var id: String { payment.id }
    }

    let month: Period
    let history: [Period]
    let comparison: Comparison?
    let calendarOffset: Int
    let days: [Period]
    let merchants: [Place]
    let allMerchants: [Place]
    let rises: [Rise]
    let standouts: [Standout]

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen") ?? .current
        return calendar
    }()

    init(ledger: Ledger, month selected: String, now: Date = Date()) {
        let calendar = Self.calendar
        let today = Days.month(from: now)
        let todayNumber = calendar.component(.day, from: now)
        let date = calendar.date(from: DateComponents(year: Int(selected.prefix(4)), month: Int(selected.suffix(2)), day: 1)) ?? now
        var oldest = ledger.rows.last?.day ?? ""
        var newest = ledger.rows.first?.day ?? ""
        var recorded: Set<String> = []
        var payments: [Payment] = []
        for row in ledger.rows {
            oldest = min(oldest, row.day)
            newest = max(newest, row.day)
            recorded.insert(row.month)
            guard row.ore < 0 else { continue }
            let group = ledger.category(row)
            guard group != .transfer, group != .credit else { continue }
            payments.append(Payment(row, group: group, name: ledger.displayName(row)))
        }
        let byMonth = Dictionary(grouping: payments, by: { $0.row.month })
        let periods: [Period] = (-5...0).map { offset in
            let key = Days.month(offset: offset, from: date)
            let entries = byMonth[key] ?? []
            let enclosed = oldest <= key + "-01" && newest >= key + "-\(Self.length(key))" && key < today
            let coverage: Period.Coverage = recorded.contains(key) ? (enclosed ? .withinHistory : .partial) : .missing
            return Period(id: key, coverage: coverage, payments: entries, total: Self.sum(entries))
        }
        let current = periods[5]
        let previous = periods[4]
        history = periods
        month = current
        calendarOffset = (calendar.component(.weekday, from: date) + 5) % 7
        let daily = Dictionary(grouping: current.payments, by: { $0.row.day })
        let daysInMonth = Self.length(selected)
        days = (1...daysInMonth).map { day in
            let key = selected + String(format: "-%02d", day)
            let rows = daily[key] ?? []
            let inside = key >= oldest && key <= newest && recorded.contains(selected)
            return Period(id: key, coverage: inside ? .withinHistory : .missing, payments: rows, total: Self.sum(rows))
        }
        merchants = Self.places(current.payments)
        allMerchants = Self.places(payments)
        comparison = Self.compare(current, previous, first: oldest, last: newest, today: today, day: todayNumber)
        // Require three adjacent months inside the saved history. Never bridge missing months.
        let end = current.coverage == .withinHistory ? 6 : 5
        rises = Self.increases(Array(periods[(end - 3)..<end]))
        standouts = Self.unusual(in: current, reference: periods[2...4].flatMap(\.payments))
    }

    private static func sum(_ entries: [Payment]) -> Int {
        entries.reduce(0) { $0 + $1.amount }
    }

    private static func length(_ month: String) -> Int {
        let parts = DateComponents(year: Int(month.prefix(4)), month: Int(month.suffix(2)), day: 1)
        guard let date = calendar.date(from: parts) else { return 31 }
        return calendar.range(of: .day, in: .month, for: date)?.count ?? 31
    }

    /// Show only the matching day numbers within both saved ranges. Missing data is unknown.
    private static func compare(_ current: Period, _ previous: Period, first: String, last: String,
                                today: String, day: Int) -> Comparison? {
        guard current.id <= today, current.coverage != .missing, previous.coverage != .missing else { return nil }
        let start = first.hasPrefix(previous.id) ? Int(first.suffix(2)) ?? 1 : 1
        let cutoff = current.id == today ? day : 31
        let latest = last.hasPrefix(current.id) ? Int(last.suffix(2)) ?? cutoff : cutoff
        let end = min(cutoff, latest, length(previous.id), length(current.id))
        guard start <= end else { return nil }
        func grouped(_ period: Period) -> [Category: [Payment]] {
            let entries = period.payments.filter { (start...end).contains(Int($0.row.day.suffix(2)) ?? 0) }
            return Dictionary(grouping: entries, by: \.group)
        }
        let currentGroups = grouped(current)
        let previousGroups = grouped(previous)
        guard !currentGroups.isEmpty, !previousGroups.isEmpty else { return nil }
        let keys = Set(currentGroups.keys).union(previousGroups.keys)
        let changes = keys.map { group -> Change in
            let current = currentGroups[group] ?? []
            let previous = previousGroups[group] ?? []
            return Change(group: group, current: current, previous: previous, newTotal: sum(current), oldTotal: sum(previous))
        }.sorted {
            if abs($0.difference) == abs($1.difference) { return $0.group.rawValue < $1.group.rawValue }
            return abs($0.difference) > abs($1.difference)
        }
        return Comparison(previousMonth: previous.id, start: start, end: end, changes: changes)
    }

    private static func places(_ payments: [Payment]) -> [Place] {
        let byName = Dictionary(grouping: payments, by: { $0.name.lowercased() })
        return byName.map { key, items in
            Place(id: key, name: items.first?.name ?? key, total: sum(items), payments: items)
        }.sorted { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
    }

    private static func increases(_ months: [Period]) -> [Rise] {
        guard months.allSatisfy({ $0.coverage == .withinHistory }) else { return [] }
        let grouped = months.map { Dictionary(grouping: $0.payments, by: \.group) }
        var rising: [Rise] = []
        for group in Category.allCases where group != .review && group != .other {
            let periods = months.indices.map { index -> Period in
                let rows = grouped[index][group] ?? []
                return Period(id: months[index].id, coverage: .withinHistory, payments: rows, total: sum(rows))
            }
            guard periods[0].total > 0, periods[1].total > periods[0].total,
                  periods[2].total > periods[1].total, periods[2].total - periods[0].total >= 10_000 else { continue }
            rising.append(Rise(group: group, periods: periods))
        }
        return rising.sorted { $0.difference > $1.difference }
    }

    private static func unusual(in month: Period, reference: [Payment]) -> [Standout] {
        let prior = Dictionary(grouping: reference, by: \.group)
        var medians: [Category: Int] = [:]
        for (group, rows) in prior where group != .review && group != .other && rows.count >= 5 {
            guard Set(rows.map { $0.row.month }).count >= 2 else { continue }
            let costs = rows.map(\.amount).sorted()
            medians[group] = (costs[(costs.count - 1) / 2] + costs[costs.count / 2]) / 2
        }
        return month.payments.compactMap { payment -> Standout? in
            guard let median = medians[payment.group], payment.amount >= 2 * median,
                  payment.amount - median >= 10_000 else { return nil }
            return Standout(payment: payment, median: median)
        }.sorted { $0.payment.amount > $1.payment.amount }
    }
}
