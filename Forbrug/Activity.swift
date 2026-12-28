import SwiftUI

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
                    Picker("Date range", selection: $allMonths) {
                        Text("One month").tag(false)
                        Text("All months").tag(true)
                    }.pickerStyle(.segmented)
                    if !allMonths { MonthPicker().buttonStyle(.borderless) }
                }
            }
            Section {
                if rows.isEmpty {
                    if filter == .review && query.isEmpty {
                        Label("Everything is categorized", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
                    } else { Text("No matching transactions").foregroundStyle(.secondary) }
                }
                ForEach(rows) { row in
                    let group = book.ledger.category(row)
                    Button { chosen = row } label: {
                        HStack(spacing: 10) {
                            Badge(group: group)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(row.text).font(.subheadline.weight(.semibold)).lineLimit(2)
                                Text("\(row.day) · \(group.rawValue)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 2)
                            Text(DKK.format(row.ore)).font(.subheadline.weight(.medium))
                                .monospacedDigit().foregroundStyle(row.ore > 0 ? Color.pine : Color.primary)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }.padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } header: {
                let period = allMonths ? "All months" : Days.label(month ?? book.month)
                Text("\(book.source.rawValue) · \(period) · \(rows.count)")
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle(filter?.rawValue ?? "Activity")
        .searchable(text: $query, prompt: "Merchant, category or date")
        .sheet(item: $chosen) { row in CategorySheet(row: row) }
    }
}

struct CategorySheet: View {
    @EnvironmentObject private var book: Book
    @Environment(\.dismiss) private var dismiss
    let row: Posting
    @State private var remember = false
    @State private var selection: Category?
    @State private var saveError = false

    var body: some View {
        let current = selection ?? book.ledger.category(row)
        let merchant = Merchant.match(row.text)
        NavigationStack {
            List {
                Section {
                    Text(row.text).font(.headline)
                    if let merchant {
                        LabeledContent("Recognized merchant", value: merchant.name)
                    }
                    LabeledContent(row.day, value: DKK.format(row.ore)).monospacedDigit()
                }
                if row.ore < 0 {
                    if !row.key.isEmpty {
                        Section {
                            Toggle(merchant.map { "Remember for " + $0.name } ?? "Remember this description", isOn: $remember)
                        } footer: {
                            if merchant != nil {
                                Text("Applies across branches and reference numbers in this source. Individual corrections take priority.")
                            } else {
                                Text("Applies to matching past and future payments in \(book.source.rawValue). Individual corrections take priority.")
                            }
                        }
                    }
                    Section("Category") {
                        ForEach(Category.allCases.filter { $0 != .credit }) { category in
                            Button { selection = category } label: {
                                HStack {
                                    Badge(group: category)
                                    Text(category.rawValue)
                                    Spacer()
                                    if category == current { Image(systemName: "checkmark").foregroundStyle(Color.pine).bold() }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(category == current ? .isSelected : [])
                        }
                    }
                    Section { Text("Mark transfers between your own accounts as Transfer to exclude them from spending.").font(.footnote) }
                } else {
                    Text("Incoming transactions are excluded from spending. Refunds do not reduce the original category total.")
                }
            }
            .navigationTitle("Payment details").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                if row.ore < 0 {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if book.classify(row, as: current, remember: remember) { dismiss() }
                            else { saveError = true }
                        }
                    }
                }
            }
            .alert("Couldn’t save your correction", isPresented: $saveError) { Button("OK") {} }
        }
    }
}
