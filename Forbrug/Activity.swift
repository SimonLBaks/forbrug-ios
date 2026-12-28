import SwiftUI

struct ReviewLink: View {
    @EnvironmentObject private var book: Book
    var alwaysVisible = false
    @State private var count = 0

    var body: some View {
        VStack(spacing: 0) {
            if alwaysVisible || count > 0 {
                NavigationLink { ReviewInbox() } label: {
                    if alwaysVisible {
                        Label("Review inbox", systemImage: "tray.full.fill").badge(count)
                    } else {
                        Label("Review \(count) · All months", systemImage: "tray.full.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 11)
                            .background(Category.review.art.color.opacity(0.17), in: Capsule())
                    }
                }
            }
        }
        .task(id: book.revision) {
            let ledger = book.ledger
            let updated = await Task.detached(priority: .userInitiated) { ledger.reviewItems().count }.value
            guard !Task.isCancelled else { return }
            count = updated
        }
    }
}

struct Activity: View {
    @EnvironmentObject private var book: Book
    var filter: Category? = nil
    var month: String? = nil
    @State private var query = ""
    @State private var chosen: Posting?
    @State private var allMonths = false

    private var visible: [Posting] {
        let ledger = book.ledger
        return ledger.rows.filter { row in
            guard allMonths || row.month == (month ?? book.month) else { return false }
            if filter == nil && query.isEmpty { return true }
            let category = ledger.category(row)
            guard filter == nil || category == filter else { return false }
            return query.isEmpty || row.text.localizedCaseInsensitiveContains(query)
                || ledger.displayName(row).localizedCaseInsensitiveContains(query)
                || ledger.customLabel(row)?.localizedCaseInsensitiveContains(query) == true
                || category.rawValue.localizedCaseInsensitiveContains(query) || row.day.contains(query)
        }
    }

    var body: some View {
        if filter == nil {
            NavigationStack { list }
        } else {
            list
        }
    }

    private var list: some View {
        let rows = visible
        return List {
            if filter == nil {
                Section {
                    ReviewLink(alwaysVisible: true)
                    NavigationLink { ReimbursementsView() } label: {
                        Label("Refunds & shared expenses", systemImage: "arrow.uturn.backward.circle")
                    }
                }
                Section {
                    Picker("Date range", selection: $allMonths) {
                        Text("One month").tag(false)
                        Text("All months").tag(true)
                    }.pickerStyle(.segmented)
                    if !allMonths { MonthPicker().buttonStyle(.borderless) }
                }
            }
            Section {
                if rows.isEmpty { Text("No matching transactions").foregroundStyle(.secondary) }
                ForEach(rows) { row in
                    Button { chosen = row } label: {
                        PaymentLine(row: row, group: book.ledger.category(row))
                    }.buttonStyle(.plain)
                }
            } header: {
                let period = allMonths ? "All months" : Days.label(month ?? book.month)
                Text("\(book.source.rawValue) · \(period) · \(rows.count)")
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(filter?.rawValue ?? "Activity")
        .searchable(text: $query, prompt: "Name, bank text, label or date")
        .sheet(item: $chosen) { row in CategorySheet(row: row) }
    }
}

private struct PaymentLine: View {
    @EnvironmentObject private var book: Book
    let row: Posting
    let group: Category
    var reasons: [ReviewReason] = []

    var body: some View {
        let name = book.ledger.displayName(row)
        let category = book.ledger.customLabel(row) ?? group.rawValue
        HStack(spacing: 10) {
            MerchantBadge(row: row, group: group)
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.subheadline.weight(.semibold)).lineLimit(2)
                if name != row.text {
                    Text(row.text).font(.caption).lineLimit(1).foregroundStyle(.secondary)
                }
                Text("\(row.day) · \(category)").font(.caption).foregroundStyle(.secondary)
                if !reasons.isEmpty {
                    Text(reasons.map(\.rawValue).joined(separator: " · "))
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.pine)
                }
            }
            Spacer(minLength: 2)
            Text(DKK.format(row.ore)).font(.subheadline.weight(.medium))
                .monospacedDigit().foregroundStyle(row.ore > 0 ? Color.pine : Color.primary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }.padding(.vertical, 4).contentShape(Rectangle())
    }
}

struct ReviewInbox: View {
    @EnvironmentObject private var book: Book
    private let month: String?
    @State private var allMonths: Bool
    @State private var filter: ReviewReason?
    @State private var chosen: Posting?
    @State private var results: [ReviewItem]?
    @State private var snapshot: Request?

    private struct Request: Equatable {
        let revision: Int
        let month: String?
    }

    init(month: String? = nil) {
        self.month = month
        _allMonths = State(initialValue: month == nil)
    }

    var body: some View {
        let period = month ?? book.month
        let request = Request(revision: book.revision, month: allMonths ? nil : period)
        Group {
            if let results, snapshot == request {
                inbox(results, period: period)
            } else {
                ProgressView("Checking payments")
            }
        }
        .navigationTitle("Review inbox")
        .task(id: request) {
            let ledger = book.ledger
            let items = await Task.detached(priority: .userInitiated) {
                ledger.reviewItems(month: request.month)
            }.value
            guard !Task.isCancelled else { return }
            snapshot = request
            results = items
        }
        .sheet(item: $chosen) { row in CategorySheet(row: row) }
    }

    private func inbox(_ items: [ReviewItem], period: String) -> some View {
        let visible = filter.map { reason in items.filter { $0.reasons.contains(reason) } } ?? items
        let groups = Dictionary(grouping: visible, by: { $0.row.descriptionKey })
        let keys = groups.keys.sorted {
            let a = groups[$0]?.first?.row.day ?? ""
            let b = groups[$1]?.first?.row.day ?? ""
            return a == b ? $0 < $1 : a > b
        }
        return List {
            Section {
                Picker("Review period", selection: $allMonths) {
                    Text(Days.label(period)).tag(false)
                    Text("All months").tag(true)
                }.pickerStyle(.segmented).onChange(of: allMonths) { _, _ in filter = nil }
                if !items.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            chip(nil, count: items.count)
                            ForEach(ReviewReason.allCases) { reason in
                                let count = items.filter { $0.reasons.contains(reason) }.count
                                if count > 0 || reason == filter { chip(reason, count: count) }
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
            } footer: {
                Text("Check uncertain matches and repeated charges. Payments stay in your totals. Tap a payment to see its clues, or swipe to accept a suggested match.")
            }
            if visible.isEmpty {
                ContentUnavailableView {
                    Label(items.isEmpty ? "Inbox clear" : "No more in this filter", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.pine)
                } description: {
                    Text("Reviewed payments are still in Activity.")
                } actions: {
                    if filter != nil { Button("Show all checks") { filter = nil } }
                }.listRowBackground(Color.clear)
            }
            ForEach(keys, id: \.self) { key in
                let members = groups[key] ?? []
                Section {
                    ForEach(members) { item in reviewButton(item) }
                } header: {
                    if members.count > 1 { Text("\(members.count) payments with the same bank text") }
                }
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
    }

    private func chip(_ reason: ReviewReason?, count: Int) -> some View {
        let active = reason == filter
        return Button { filter = reason } label: {
            Text("\(reason?.rawValue ?? "All")  \(count)")
                .font(.caption.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 9)
                .foregroundStyle(active ? Color.canvas : Color.pine)
                .background(active ? Color.pine : Color.pine.opacity(0.09), in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func reviewButton(_ item: ReviewItem) -> some View {
        Button { chosen = item.row } label: {
            PaymentLine(row: item.row, group: item.category, reasons: item.reasons)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if item.category != .review && !item.reasons.contains(.duplicate) {
                Button("Keep category", systemImage: "checkmark") {
                    _ = book.classify(item.row, as: item.category, remember: false)
                }.tint(Color.pine)
            }
        }
    }
}

private enum ReviewScope: Hashable {
    case payment, matching, rule
}

struct CategorySheet: View {
    @EnvironmentObject private var book: Book
    @Environment(\.dismiss) private var dismiss
    let row: Posting
    @State private var scope = ReviewScope.payment
    @State private var selection: Category?
    @State private var saveError = false
    @State private var checked = false
    @State private var name: String?
    @State private var label: String?
    @State private var rememberName = false
    @State private var rememberLabel = false
    @State private var context: ReviewContext?
    @State private var source: Source?

    var body: some View {
        NavigationStack {
            Group {
                if let context {
                    contents(context)
                } else { ProgressView() }
            }
            .navigationTitle("Payment details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if let context {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { save(context) }
                            .disabled(!canSave(context))
                    }
                }
            }
            .alert("Couldn’t save your correction", isPresented: $saveError) { Button("OK") {} }
        }
        .task(id: row.id) {
            if context == nil {
                let ledger = book.ledger
                let payment = row
                source = book.source
                let detail = await Task.detached(priority: .userInitiated) {
                    ledger.reviewContext(for: payment)
                }.value
                guard !Task.isCancelled, source == book.source else { return }
                context = detail
            }
        }
    }

    private func canSave(_ detail: ReviewContext) -> Bool {
        guard source == book.source else { return false }
        let current = selection ?? detail.item.category
        if scope != .payment && current == .review { return false }
        return name != nil || label != nil || checked || selection != nil || scope == .rule
    }

    private func save(_ detail: ReviewContext) {
        let current = selection ?? detail.item.category
        guard source == book.source, book.ledger.rows.contains(row) else { saveError = true; return }
        let saved = book.updateLedger { ledger in
            if let name { ledger.setPersonalName(name, for: row, remember: rememberName) }
            if let label { ledger.setCustomLabel(label, for: row, remember: rememberLabel) }
            if checked { ledger.checkCopies(of: row, count: detail.item.copies) }
            if row.ore < 0 && (selection != nil || scope != .payment) {
                if scope == .matching {
                    ledger.categorizeMatches(of: row, as: current, ids: detail.matchingIDs)
                } else {
                    ledger.classify(row, as: current, remember: scope == .rule)
                }
            }
        }
        if saved { dismiss() }
        else { saveError = true }
    }

    private func contents(_ detail: ReviewContext) -> some View {
        let current = selection ?? detail.item.category
        return List {
            Section {
                HStack {
                    MerchantBadge(row: row, group: current)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(DKK.format(row.ore)).font(.title2.bold()).monospacedDigit()
                        Text(row.day).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Original bank text").font(.caption).foregroundStyle(.secondary)
                    Text(row.text).font(.body.weight(.medium)).textSelection(.enabled)
                    if let mcc = row.mcc, !mcc.isEmpty {
                        Text("Merchant code \(mcc)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(detail.basis).font(.subheadline).foregroundStyle(.secondary)
            }
            if detail.item.reasons.contains(.duplicate) {
                Section("Possible duplicate") {
                    Text("\(detail.item.copies) bookings have the same date, text and amount. Check your account before deciding. Each stays in your totals.")
                    Toggle("I checked these charges", isOn: $checked)
                }
            }
            if row.ore < 0 {
                categoryOptions(detail, current: current)
            }
            nameOptions
            if row.ore < 0 { labelOptions }
            if !detail.related.isEmpty {
                Section("Similar payments · \(detail.related.count)") {
                    ForEach(detail.related.prefix(5)) { other in
                        PaymentLine(row: other, group: book.ledger.category(other))
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(Color.canvas)
    }

    @ViewBuilder
    private func categoryOptions(_ detail: ReviewContext, current: Category) -> some View {
        Section("Category") {
            Picker(selection: Binding(get: { current }, set: { selection = $0 })) {
                ForEach(Category.allCases.filter { $0 != .credit }) { category in
                    Label(category.rawValue, systemImage: category.art.symbol).tag(category)
                }
            } label: {
                Label("Category", systemImage: current.art.symbol)
            }
            if detail.item.category != .review && selection == nil && detail.item.reasons.contains(where: { $0 != .duplicate }) {
                Button("Keep \(detail.item.category.rawValue)") { selection = detail.item.category }
            }
            ForEach(detail.suggestions) { suggestion in
                Button { selection = suggestion.category } label: {
                    HStack {
                        Badge(group: suggestion.category)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(suggestion.category.rawValue).font(.subheadline.bold())
                            Text(suggestion.explanation).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if current == suggestion.category { Image(systemName: "checkmark").foregroundStyle(Color.pine) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if current == .review {
                Text("Pick a category to finish reviewing. Other works for anything outside the list.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if current == .transfer {
                Text("Transfers between your own accounts are excluded from spending.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        if !row.key.isEmpty && (row.reviewClue != nil || Merchant.match(row.text) != nil) {
            Section {
                Picker("Apply category to", selection: $scope) {
                    Text("This payment").tag(ReviewScope.payment)
                    if detail.matchingIDs.count > 1 {
                        Text("\(detail.matchingIDs.count) matches").tag(ReviewScope.matching)
                    }
                    Text("Saved rule").tag(ReviewScope.rule)
                }
            } footer: {
                switch scope {
                case .payment: Text("Only this payment changes.")
                case .matching: Text("Only the \(detail.matchingIDs.count) uncategorized payments with matching text and merchant code in this source change. Future payments are unchanged.")
                case .rule:
                    let subject = Merchant.match(row.text)?.name ?? "this description"
                    Text("Remember for \(subject) across \(book.source.rawValue). This applies to \(detail.ruleCount) existing payments and future matches. Other individual corrections take priority.")
                }
            }
        }
    }

    private var nameOptions: some View {
        let current = book.ledger.personalName(row) ?? ""
        return Section {
            TextField("Personal name", text: Binding(get: { name ?? current }, set: { name = String($0.prefix(60)) }))
            if name != nil && (row.reviewClue != nil || Merchant.match(row.text) != nil) {
                Toggle("Use for this bank text", isOn: $rememberName)
            }
        } header: { Text("Display name") }
        footer: { Text("Use a name you recognize. The original bank text stays searchable.") }
    }

    private var labelOptions: some View {
        let current = book.ledger.customLabel(row) ?? ""
        let choices = book.ledger.customLabels
        return Section {
            HStack {
                TextField("For example, Work lunches", text: Binding(get: { label ?? current }, set: { label = String($0.prefix(40)) }))
                if !choices.isEmpty {
                    Menu {
                        ForEach(choices, id: \.self) { item in Button(item) { label = item } }
                    } label: { Label("Saved labels", systemImage: "tag").labelStyle(.iconOnly) }
                }
            }
            if label != nil && (row.reviewClue != nil || Merchant.match(row.text) != nil) {
                Toggle("Remember for \(Merchant.match(row.text)?.name ?? "this description")", isOn: $rememberLabel)
            }
        } header: { Text("Custom label") }
        footer: { Text("Use a more specific label inside the category.") }
    }
}
