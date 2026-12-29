import Foundation

// Booking dates are calendar days, never instants that shift when travelling.
enum Days {
    static func canonical(_ input: String) -> String? {
        let fields = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: CharacterSet(charactersIn: "-/."))
        guard fields.count == 3, let first = Int(fields[0]), let month = Int(fields[1]),
              let last = Int(fields[2]) else { return nil }
        let (year, day) = fields[0].count == 4 ? (first, last) : (last, first)
        guard (1900...2199).contains(year), (1...12).contains(month) else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...lengths[month - 1]).contains(day) else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func month(offset: Int = 0, from date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Copenhagen") ?? .current
        let date = calendar.date(byAdding: .month, value: offset, to: date) ?? date
        return String(format: "%04d-%02d", calendar.component(.year, from: date), calendar.component(.month, from: date))
    }

    static func label(_ month: String) -> String {
        let names = ["January", "February", "March", "April", "May", "June",
                     "July", "August", "September", "October", "November", "December"]
        guard let number = Int(month.suffix(2)), (1...12).contains(number) else { return month }
        return names[number - 1] + " " + String(month.prefix(4))
    }
}

enum DKK {
    // Limit single postings and ledger size so a full sum always fits in Int64.
    static let maxOre = 10_000_000_000_000
    static let maxRows = 200_000

    static func format(_ ore: Int) -> String {
        let value = abs(ore)
        var whole = String(value / 100)
        var parts = [String]()
        while !whole.isEmpty {
            parts.insert(String(whole.suffix(3)), at: 0)
            whole.removeLast(min(3, whole.count))
        }
        let fraction = value % 100 == 0 ? "" : String(format: ",%02d", value % 100)
        return (ore < 0 ? "−" : "") + parts.joined(separator: ".") + fraction + " kr."
    }
}

enum Category: String, CaseIterable, Identifiable, Codable {
    case groceries = "Groceries"
    case dining = "Eating out"
    case housing = "Housing"
    case travel = "Transport"
    case shopping = "Shopping"
    case clothes = "Clothing & shoes"
    case electronics = "Electronics"
    case pets = "Pets"
    case insurance = "Insurance"
    case services = "Subscriptions"
    case bills = "Bills & utilities"
    case leisure = "Leisure"
    case care = "Health & care"
    case holidays = "Holidays"
    case cash = "Cash"
    case other = "Other"
    case review = "Needs review"
    case transfer = "Transfer"
    case credit = "Money in"

    var id: String { rawValue }

    static func normalize(_ text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    // Generic hints are used only when there is no recognized merchant.
    private static let hints: [(Category, [String])] = [
        (.transfer, ["egen overførsel", "mellem egne konti", "til egen konto", "til opsparing", "egen kontooverførsel"]),
        (.cash, ["hæveautomat", "kontanthævning", "atm withdrawal"]),
        (.housing, ["husleje", "boligforening", "realkredit", "leje bolig", "rent payment", "boligselskab"]),
        (.pets, ["dyrlæge", "dyreklinik", "dyrehospital"]),
        (.insurance, ["forsikring", "forsikringer", "a kasse", "arbejdsløshedskasse", "sygeforsikring", "sygeforsikringen"]),
        (.care, ["apotek", "tandlæge", "fysioterapi", "kiropraktor", "frisør", "optiker"]),
        (.dining, ["café", "cafe", "pizzeria", "restaurant", "sushi", "pizzaria", "grillbar", "kaffebar"]),
        (.groceries, ["bageri", "købmand", "supermarked", "grønthandler", "slagter"]),
        (.holidays, ["hotel", "vandrerhjem", "campingplads"]),
        (.travel, ["parkering", "parkeringshus", "taxa", "taxi", "bilsyn", "bilvask",
                   "motoropkrævning", "ejerafgift", "vægtafgift", "motorstyrelsen"]),
        (.bills, ["fjernvarme", "vandværk", "elselskab", "bredbånd", "varmeværk", "vandforsyning",
                  "studielån", "studiegæld", "su lån", "fagforening", "licens", "renovation"]),
        (.leisure, ["biograf", "teater", "museum", "svømmehal", "fitnesscenter", "fitness", "gym", "idrætsforening"])
    ]

    static func suggest(_ text: String, mcc: String? = nil) -> Category {
        Merchant.match(text)?.category ?? fallback(text, mcc: mcc)
    }

    static func fallback(_ text: String, mcc: String?) -> Category {
        let words = " " + normalize(text) + " "
        for (group, aliases) in hints where aliases.contains(where: { words.contains(" " + $0 + " ") }) {
            return group
        }
        // Merchant category codes are a broad fallback, never a merchant identity.
        switch mcc {
        case "5411", "5422", "5441", "5451", "5462", "5499": return .groceries
        case "5811", "5812", "5813", "5814": return .dining
        case "4111", "4112", "4121", "4131", "4784", "4789", "5532", "5533",
             "5541", "5542", "5552", "7523", "7531", "7534", "7538", "7542", "7549": return .travel
        case "5912", "7230", "7298", "8011", "8021", "8031", "8041", "8042", "8043",
             "8049", "8050", "8062", "8071", "8099": return .care
        case "4814", "4899", "4900": return .bills
        case "7011", "4722", "4511", "4411", "7033", "7512": return .holidays
        case "6011": return .cash
        case "6513": return .housing
        case "6300": return .insurance
        case "0742", "5995": return .pets
        case "4812", "5722", "5732": return .electronics
        case "5611", "5621", "5631", "5641", "5651", "5655", "5661", "5691", "5699": return .clothes
        case "5200", "5211", "5231", "5251", "5261", "5311", "5331", "5399", "5712", "5719",
             "5941", "5942", "5944", "5945", "5947", "5992": return .shopping
        case "5816", "7832", "7922", "7932", "7933", "7991", "7996": return .leisure
        default: return .review
        }
    }
}

struct Posting: Codable, Identifiable, Equatable {
    let id: String
    let day: String
    let text: String
    let ore: Int
    var mcc: String? = nil
    var month: String { String(day.prefix(7)) }
    var key: String { Category.normalize(text) }
}

enum LedgerError: LocalizedError {
    case invalid
    var errorDescription: String? {
        "This import contains incomplete or invalid transactions, or it exceeds the storage limit. Nothing was added."
    }
}

struct Ledger: Codable {
    private(set) var rows: [Posting] = []
    private(set) var rules: [String: Category] = [:]
    private var overrides: [String: Category] = [:]

    var reviewState = ReviewState()
    var recurrence = RecurrenceState()
    var finances = FinanceSettings()
    var scheduledBills: [ScheduledBill] = []

    init() {}

    // Version 1 archives contain only rows, rules and overrides.
    private enum CodingKeys: String, CodingKey {
        case rows, rules, overrides, reviewState, recurrence, finances, scheduledBills
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rows = try c.decode([Posting].self, forKey: .rows)
        rules = try c.decode([String: Category].self, forKey: .rules)
        overrides = try c.decode([String: Category].self, forKey: .overrides)
        reviewState = try c.decodeIfPresent(ReviewState.self, forKey: .reviewState) ?? ReviewState()
        recurrence = try c.decodeIfPresent(RecurrenceState.self, forKey: .recurrence) ?? RecurrenceState()
        finances = try c.decodeIfPresent(FinanceSettings.self, forKey: .finances) ?? FinanceSettings()
        scheduledBills = try c.decodeIfPresent([ScheduledBill].self, forKey: .scheduledBills) ?? []
        guard scheduledBills.count <= DKK.maxRows, scheduledBills.allSatisfy(\.isValid),
              Set(scheduledBills.map(\.id)).count == scheduledBills.count else { throw LedgerError.invalid }
    }

    func overrideCategory(_ row: Posting) -> Category? { overrides[row.id] }

    var months: [String] { Set(rows.map(\.month)).sorted(by: >) }

    func category(_ row: Posting) -> Category {
        if row.ore >= 0 { return .credit }
        if let correction = overrides[row.id] ?? rules[row.key] { return correction }
        if let merchant = Merchant.match(row.text) { return rules[merchant.ruleKey] ?? merchant.category }
        return Category.fallback(row.text, mcc: row.mcc)
    }

    mutating func classify(_ row: Posting, as group: Category, remember: Bool) {
        guard row.ore < 0, group != .credit else { return }
        if remember && !row.key.isEmpty {
            let key = Merchant.match(row.text)?.ruleKey ?? row.key
            if key != row.key { rules[row.key] = nil }
            rules[key] = group
            overrides[row.id] = nil
        } else {
            overrides[row.id] = group
        }
    }

    mutating func forget(_ key: String) { rules[key] = nil }

    @discardableResult
    mutating func merge(_ incoming: [Posting]) throws -> Int {
        var known: [String: Posting] = [:]
        for row in rows {
            guard known.updateValue(row, forKey: row.id) == nil else { throw LedgerError.invalid }
        }
        var fresh: [Posting] = []
        for row in incoming {
            guard Days.canonical(row.day) == row.day, !row.id.isEmpty,
                  !row.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  row.text.count <= 1000, row.id.count <= 1200,
                  (-DKK.maxOre...DKK.maxOre).contains(row.ore) else { throw LedgerError.invalid }
            if let previous = known[row.id] {
                guard previous.ore == row.ore, previous.day == row.day else { throw LedgerError.invalid }
                continue
            }
            guard known.count < DKK.maxRows else { throw LedgerError.invalid }
            known[row.id] = row
            fresh.append(row)
        }
        if !fresh.isEmpty {
            rows.append(contentsOf: fresh)
            rows.sort { $0.day > $1.day }
        }
        return fresh.count
    }

    func summary(month: String) -> Breakdown {
        Breakdown(rows: rows.filter { $0.month == month }, category: category)
    }

    static func sample(now: Date = Date()) -> Ledger {
        var ledger = Ledger()
        let examples: [(Int, String, Int)] = [
            (1, "Husleje", -465000), (2, "REMA 1000 Aalborg", -45350), (3, "Spotify", -10900),
            (3, "Rejsekort", -35000), (4, "Netto Vesterbro", -25875), (5, "Løn", 1930000),
            (6, "Wolt", -21900), (7, "Til opsparing", -200000), (8, "IKEA Aalborg", -79900),
            (9, "Føtex", -63600), (10, "Espresso House", -6400), (11, "MobilePay Anna", -12000),
            (12, "REMA 1000 Aalborg", -39500), (14, "Netflix", -12900), (15, "DSB", -28700),
            (17, "Café Vi2", -31500), (18, "MobilePay Anna", -8500), (19, "Netto Vesterbro", -19725)
        ]
        for offset in [-1, 0] {
            let month = Days.month(offset: offset, from: now)
            let set = offset == 0 ? examples : Array(examples.prefix(15))
            for (index, item) in set.enumerated() {
                ledger.rows.append(Posting(id: "sample-\(month)-\(index)",
                    day: month + String(format: "-%02d", item.0), text: item.1, ore: item.2))
            }
        }
        ledger.rows.reverse()
        return ledger
    }
}

struct Slice: Identifiable {
    let group: Category
    let amount: Int
    let count: Int
    var id: Category { group }
}

struct Breakdown {
    let slices: [Slice]
    let total: Int
    let count: Int
    let credits: Int
    let transfers: Int

    init(rows: [Posting], category: (Posting) -> Category) {
        let grouped = Dictionary(grouping: rows, by: category)
        credits = grouped[.credit, default: []].reduce(0) { $0 + $1.ore }
        transfers = grouped[.transfer, default: []].reduce(0) { $0 - $1.ore }
        let entries = grouped.compactMap { key, values -> Slice? in
            guard key != .transfer, key != .credit else { return nil }
            return Slice(group: key, amount: values.reduce(0) { $0 - $1.ore }, count: values.count)
        }
        slices = entries.sorted { $0.amount == $1.amount ? $0.group.rawValue < $1.group.rawValue : $0.amount > $1.amount }
        total = entries.reduce(0) { $0 + $1.amount }
        count = entries.reduce(0) { $0 + $1.count }
    }
}
