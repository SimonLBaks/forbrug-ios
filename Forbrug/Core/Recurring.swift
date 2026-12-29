import Foundation

/// User decisions live with this source. Inferences are rebuilt from the actual
/// postings so correcting a transfer or a merchant also updates the forecast.
struct RecurrenceState: Codable, Equatable {
    enum Choice: String, Codable {
        case subscription, bill, hidden
    }

    private(set) var choices: [String: Choice] = [:]

    mutating func set(_ choice: Choice?, for id: String) {
        choices[id] = choice
    }
}

private enum BillingDay {
    // Calendar arithmetic is on the nominal booking day, independent of DST.
    static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }()

    static func date(_ day: String) -> Date? {
        guard Days.canonical(day) == day else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func string(_ date: Date, using cal: Calendar = calendar) -> String {
        let parts = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func distance(_ first: Date, _ last: Date) -> Int {
        calendar.dateComponents([.day], from: first, to: last).day ?? 0
    }
}

enum PaymentCadence: String, CaseIterable {
    case weekly = "Weekly"
    case fortnightly = "Every 2 weeks"
    case monthly = "Monthly"
    case bimonthly = "Every 2 months"
    case quarterly = "Quarterly"
    case semiannual = "Every 6 months"
    case yearly = "Yearly"

    var paymentsPerYear: Int {
        switch self {
        case .weekly: return 52
        case .fortnightly: return 26
        case .monthly: return 12
        case .bimonthly: return 6
        case .quarterly: return 4
        case .semiannual: return 2
        case .yearly: return 1
        }
    }

    fileprivate var weeklySchedule: Bool { paymentsPerYear > 12 }
    fileprivate var tolerance: Int { weeklySchedule ? 1 : 4 }

    /// Always advance from the original anchor. Adding a month to Feb 28
    /// repeatedly would move a Jan 31 plan to the 28th permanently.
    fileprivate func advance(_ date: Date, by cycles: Int, anchor: Int? = nil) -> Date? {
        let cal = BillingDay.calendar
        if weeklySchedule {
            return cal.date(byAdding: .day, value: (364 / paymentsPerYear) * cycles, to: date)
        }
        guard let moved = cal.date(byAdding: .month, value: (12 / paymentsPerYear) * cycles, to: date)
        else { return nil }
        guard let anchor, let days = cal.range(of: .day, in: .month, for: moved) else { return moved }
        let shift = min(anchor, days.count) - cal.component(.day, from: moved)
        return cal.date(byAdding: .day, value: shift, to: moved)
    }

    fileprivate func matches(earlier: Date, latest: Date, cycles: Int) -> Bool {
        guard let target = advance(latest, by: -cycles) else { return false }
        return abs(BillingDay.distance(earlier, target)) <= tolerance
    }
}

struct RecurringPayment: Identifiable {
    enum Kind { case subscription, bill, possible, past, hidden }

    let id: String
    let name: String
    let category: Category
    let cadence: PaymentCadence
    let history: [Posting] // newest first, including the original bank descriptions
    let kind: Kind
    let choice: RecurrenceState.Choice?
    let nextDay: String
    fileprivate let lastDate: Date
    fileprivate let anchor: Int?

    var ore: Int { -history[0].ore }
    var annualOre: Int { ore * cadence.paymentsPerYear }
    var monthlyOre: Int { (annualOre + 6) / 12 }
    var confirmed: Bool { choice == .subscription || choice == .bill }
    var changeOre: Int { ore + history[1].ore }

    /// Price comparisons follow the latest two debits. A changed bill can
    /// reflect usage or exchange rates, so the UI only describes the amount.
    var changed: Bool { changeOre != 0 }

    fileprivate func expected(from start: Date, until end: Date) -> [ExpectedPayment] {
        var result: [ExpectedPayment] = []
        var cycle = 1
        while let date = cadence.advance(lastDate, by: cycle, anchor: anchor), date < end {
            if date >= start {
                result.append(.estimate(self, BillingDay.string(date)))
            }
            cycle += 1
        }
        return result
    }
}

enum ExpectedPayment: Identifiable {
    case estimate(RecurringPayment, String)
    case scheduled(ScheduledBill)

    var day: String {
        switch self {
        case .estimate(_, let day): return day
        case .scheduled(let bill): return bill.day
        }
    }

    var id: String {
        switch self {
        case .estimate(let payment, let day): return payment.id + "|" + day
        case .scheduled(let bill): return bill.id.uuidString
        }
    }

    var ore: Int {
        switch self {
        case .estimate(let payment, _): return payment.ore
        case .scheduled(let bill): return bill.ore
        }
    }

    var name: String {
        switch self {
        case .estimate(let payment, _): return payment.name
        case .scheduled(let bill): return bill.payee
        }
    }

    var sourceLabel: String {
        switch self {
        case .estimate(let payment, _): return payment.cadence.rawValue + " estimate"
        case .scheduled: return "Betalingsservice"
        }
    }
}

struct RecurrenceReport {
    static var today: String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Copenhagen") ?? .current
        return BillingDay.string(Date(), using: cal)
    }

    let asOf: String
    let payments: [RecurringPayment]
    let subscriptions: [RecurringPayment]
    let bills: [RecurringPayment]
    let billStatuses: [BillStatus]
    let upcoming: [ExpectedPayment]
    let annualOre: Int
    var monthlyOre: Int { annualOre / 12 + (annualOre % 12 >= 6 ? 1 : 0) }

    init(ledger: Ledger, state: RecurrenceState = RecurrenceState(), today: String = RecurrenceReport.today) {
        asOf = today
        let patterns = Self.detect(ledger: ledger, state: state, today: today)
        payments = patterns
        subscriptions = patterns.filter { $0.kind == .subscription }
        bills = patterns.filter { $0.kind == .bill }
        billStatuses = ledger.billStatuses
        let active = subscriptions + bills
        annualOre = active.reduce(0) { total, payment in
            // Annualizing weekly payments magnifies the normal ledger bounds.
            total > Int.max - payment.annualOre ? Int.max : total + payment.annualOre
        }
        if let date = BillingDay.date(today),
           let end = BillingDay.calendar.date(byAdding: .day, value: 31, to: date) {
            upcoming = Self.schedule(active, statements: billStatuses, from: date, until: end)
        } else {
            upcoming = []
        }
    }

    /// Half-open dates make adjacent forecasts safe to combine.
    func expected(from: String, until: String) -> [ExpectedPayment] {
        guard let first = BillingDay.date(max(from, asOf)), let last = BillingDay.date(until),
              first < last else { return [] }
        return Self.schedule(subscriptions + bills, statements: billStatuses, from: first, until: last)
    }

    private static func schedule(_ payments: [RecurringPayment], statements: [BillStatus],
                                 from: Date, until: Date) -> [ExpectedPayment] {
        let start = BillingDay.string(from)
        let end = BillingDay.string(until)
        var result = statements.compactMap { status -> ExpectedPayment? in
            let bill = status.bill
            guard status.matched == nil, bill.day >= start, bill.day < end else { return nil }
            return .scheduled(bill)
        }
        // Check a few days either side of the window as well. A change of due
        // date can move the actual payment across a payday or month boundary.
        let nearby = statements.compactMap { status -> (ScheduledBill, Date)? in
            guard let date = BillingDay.date(status.bill.day),
                  BillingDay.distance(from, date) >= -6, BillingDay.distance(until, date) <= 6 else { return nil }
            return (status.bill, date)
        }
        for payment in payments {
            let guesses = payment.expected(from: from, until: until)
            let tolerance = payment.cadence.weeklySchedule ? 2 : 6
            for guess in guesses {
                guard let date = BillingDay.date(guess.day) else { continue }
                // A statement supersedes the estimate even when the price changed.
                let covered = nearby.contains { bill, due in
                    abs(BillingDay.distance(date, due)) <= tolerance &&
                    (ScheduledBill.samePayee(bill.payee, payment.history[0].text) ||
                     ScheduledBill.samePayee(bill.payee, payment.name))
                }
                if !covered { result.append(guess) }
            }
        }
        return result.sorted { $0.day == $1.day ? $0.id < $1.id : $0.day < $1.day }
    }

    /// Group recognized aliases across terminal references. For unknown
    /// descriptions, keep the full normalized payee and avoid generic payment
    /// gateways which can collect charges for many unrelated businesses.
    private static func identity(_ row: Posting, category: Category) -> String? {
        switch category {
        case .credit, .transfer, .cash, .groceries, .dining, .shopping, .clothes, .electronics, .holidays:
            return nil
        default: break
        }
        if let merchant = Merchant.match(row.text) { return merchant.ruleKey }
        let key = row.key
        let generic = ["apple com bill", "mobilepay", "mobile pay", "paypal", "visa", "visakort", "dankort",
                       "kortkøb", "kortbetaling", "betaling", "overførsel", "betalingsservice", "card payment",
                       "bank transfer", "purchase", "transfer", "unknown"]
        guard !generic.contains(key), row.reviewClue != nil else { return nil }
        if category != .services && ["mobilepay ", "mobile pay ", "overførsel ", "transfer "]
            .contains(where: { key.hasPrefix($0) }) { return nil }
        return "text|" + key
    }

    private static func detect(ledger: Ledger, state: RecurrenceState, today: String) -> [RecurringPayment] {
        guard let now = BillingDay.date(today) else { return [] }
        var groups: [String: [Posting]] = [:]
        for row in ledger.rows where row.ore < 0 && row.day <= today {
            if let key = identity(row, category: ledger.category(row)) {
                groups[key, default: []].append(row)
            }
        }
        var result: [RecurringPayment] = []
        for (key, rows) in groups where rows.count >= 2 {
            // Ledger guarantees newest-first ordering. Only the latest
            // consecutive run counts, so past lapses cannot create phantom bills.
            let latest = rows[0]
            guard let date = BillingDay.date(latest.day), let previous = BillingDay.date(rows[1].day),
                  let cadence = PaymentCadence.allCases.first(where: {
                      $0.matches(earlier: previous, latest: date, cycles: 1)
                  }) else { continue }
            let category = ledger.category(latest)
            let familiar = [Category.services, .bills, .housing, .insurance].contains(category)
            let minimum = (familiar ? 2 : 3) + (cadence.weeklySchedule ? 1 : 0)
            var history = [latest]
            for row in rows.dropFirst() {
                guard let earlier = BillingDay.date(row.day),
                      cadence.matches(earlier: earlier, latest: date, cycles: history.count) else { break }
                history.append(row)
            }
            guard history.count >= minimum else { continue }
            let previousOre = -history[1].ore
            // Unknown vendors need a highly consistent charge. Recognized
            // plans have room for a price change or a variable utility bill.
            let tolerance = familiar ? 35 : 2
            let recent = history.prefix(4)
            let choice = state.choices[key]
            // A confirmed plan can jump in price, and users must be able to
            // unhide a dismissed pattern even if its price has since changed.
            guard choice != nil || recent.allSatisfy({ abs(-$0.ore - previousOre) * 100 <= previousOre * tolerance })
            else { continue }

            let monthDays = recent.compactMap { Int($0.day.suffix(2)) }
            let anchor = monthDays.allSatisfy { $0 >= 28 } ? monthDays.max() : nil
            guard let next = cadence.advance(date, by: 1, anchor: anchor) else { continue }
            let kind: RecurringPayment.Kind
            if choice == .hidden { kind = .hidden }
            else if BillingDay.distance(next, now) > cadence.tolerance + 2 { kind = .past }
            else if choice == .subscription { kind = .subscription }
            else if choice == .bill { kind = .bill }
            else if !familiar { kind = .possible }
            else { kind = category == .services ? .subscription : .bill }
            result.append(RecurringPayment(id: key, name: ledger.displayName(latest), category: category,
                cadence: cadence, history: history, kind: kind, choice: choice,
                nextDay: BillingDay.string(next), lastDate: date, anchor: anchor))
        }
        return result.sorted { $0.nextDay == $1.nextDay ? $0.id < $1.id : $0.nextDay < $1.nextDay }
    }
}
