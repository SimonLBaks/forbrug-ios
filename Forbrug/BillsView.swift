import SwiftUI

struct BillsView: View {
    @EnvironmentObject private var book: Book
    @State private var selectedMonth: String?
    @State private var confirmRemoval = false

    init(initialMonth: String? = nil) {
        _selectedMonth = State(initialValue: initialMonth)
    }

    var body: some View {
        let statuses = book.recurringReport.billStatuses
        let months = Set(statuses.map(\.bill.month)).sorted()
        let current = Days.month()
        let month = months.first(where: { $0 == selectedMonth })
            ?? months.first(where: { $0 >= current }) ?? months.last
        List {
            if book.source != .bank {
                Text("Choose Bank under Data to view your bills.")
            } else if let month {
                let bills = statuses.filter { $0.bill.month == month }
                    .sorted { $0.bill.day < $1.bill.day }
                Section {
                    monthPicker(month, months: months)
                    BillTotals(bills: bills)
                } footer: {
                    Text("Paid means Forbrug found a matching bank transaction. A pending bill may already have been paid. Sync and check your bank if the due date has passed.")
                }
                importSection
                payments("Pending", bills: bills.filter { $0.matched == nil })
                payments("Paid", bills: bills.filter { $0.matched != nil })
                Section {
                    Button("Remove \(Days.label(month)) bills", role: .destructive) {
                        confirmRemoval = true
                    }
                    .confirmationDialog("Remove bills for \(Days.label(month))?", isPresented: $confirmRemoval,
                                        titleVisibility: .visible) {
                        Button("Remove bills", role: .destructive) {
                            guard book.source == .bank else { return }
                            book.updateLedger { ledger in
                                ledger.scheduledBills.removeAll { $0.month == month }
                            }
                        }
                    } message: {
                        Text("This removes the imported schedule and your edits for this month. Bank transactions stay as they are.")
                    }
                }
            } else {
                Section {
                    ContentUnavailableView("See bills before they’re due", systemImage: "calendar.badge.clock",
                        description: Text("Open your Betalingsoversigt in e-Boks and tap ••• → Del → Forbrug. You can also choose a PDF from Files here."))
                }
                importSection
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Betalingsservice").navigationBarTitleDisplayMode(.inline)
    }

    private var importSection: some View {
        Section {
            BillImportButton { month in selectedMonth = month }
        } footer: {
            Text("You can also share a PDF from e-Boks with ••• → Del → Forbrug. Forbrug reads it on your iPhone. Only bank transactions count toward spending.")
        }
    }

    @ViewBuilder private func monthPicker(_ month: String, months: [String]) -> some View {
        if months.count > 1, let index = months.firstIndex(of: month) {
            HStack {
                Button {
                    if index > 0 { selectedMonth = months[index - 1] }
                } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("Earlier statement").disabled(index == 0)
                Spacer()
                Menu {
                    ForEach(months.reversed(), id: \.self) { value in
                        Button(Days.label(value)) { selectedMonth = value }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(Days.label(month)).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }.foregroundStyle(.primary)
                }
                Spacer()
                Button {
                    if index + 1 < months.count { selectedMonth = months[index + 1] }
                } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel("Later statement").disabled(index == months.count - 1)
            }.buttonStyle(.borderless)
        } else {
            Text(Days.label(month)).font(.headline).frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder private func payments(_ title: String, bills: [BillStatus]) -> some View {
        if !bills.isEmpty {
            Section("\(title) · \(bills.count)") {
                ForEach(bills) { status in
                    NavigationLink {
                        BillDetailView(id: status.id)
                    } label: {
                        BillRow(status: status)
                    }
                }
            }
        }
    }
}

private struct BillTotals: View {
    let bills: [BillStatus]

    var body: some View {
        let total = bills.reduce(0) { $0 + $1.bill.ore }
        let paid = bills.filter { $0.matched != nil }.reduce(0) { $0 + $1.bill.ore }
        VStack(alignment: .leading, spacing: 10) {
            Text("Statement total").font(.subheadline).foregroundStyle(.secondary)
            Text(DKK.format(total)).font(.system(.largeTitle, design: .rounded).bold())
                .foregroundStyle(Color.pine).lineLimit(1).minimumScaleFactor(0.5)
            HStack(spacing: 8) {
                subtotal("Paid", symbol: "checkmark.circle.fill", amount: paid)
                Spacer(minLength: 0)
                subtotal("Pending", symbol: "clock", amount: total - paid)
            }
            ProgressView(value: Double(paid), total: Double(max(1, total)))
                .tint(Color.pine).accessibilityLabel("Share paid")
        }.monospacedDigit().padding(.vertical, 6)
    }

    private func subtotal(_ title: String, symbol: String, amount: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
            Text(DKK.format(amount)).font(.headline).lineLimit(1).minimumScaleFactor(0.65)
        }.accessibilityElement(children: .combine)
    }
}

private func billDay(_ day: String) -> String {
    let month = Days.label(String(day.prefix(7))).prefix(3)
    return "\(Int(day.suffix(2)) ?? 0) \(month)"
}

private struct BillRow: View {
    let status: BillStatus
    var body: some View {
        let bill = status.bill
        HStack(spacing: 10) {
            Badge(group: status.category)
            VStack(alignment: .leading, spacing: 4) {
                Text(bill.payee).font(.subheadline.bold()).lineLimit(2)
                Text(status.category.rawValue).font(.caption).foregroundStyle(.secondary)
                if let previous = status.previousOre, bill.ore > previous {
                    Text("+\(DKK.format(bill.ore - previous)) since last month")
                        .font(.caption.bold()).foregroundStyle(.orange)
                }
            }
            Spacer(minLength: 2)
            VStack(alignment: .trailing, spacing: 4) {
                Text(DKK.format(bill.ore)).font(.subheadline.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                if let match = status.matched {
                    Text("Paid \(billDay(match.day))").font(.caption.bold()).foregroundStyle(Color.pine)
                } else {
                    Text("Due \(billDay(bill.day))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }.padding(.vertical, 4)
    }
}

struct BillDetailView: View {
    @EnvironmentObject private var book: Book
    @State private var editing: ScheduledBill?
    let id: UUID

    var body: some View {
        List {
            if book.source == .bank, let status = book.recurringReport.billStatuses.first(where: { $0.id == id }) {
                let bill = status.bill
                Section {
                    Text(bill.payee).font(.title2.bold())
                    LabeledContent("Amount", value: DKK.format(bill.ore)).monospacedDigit()
                    LabeledContent("Due", value: bill.day)
                    LabeledContent("Category", value: status.category.rawValue)
                    if let previous = status.previousOre {
                        LabeledContent("Previous month", value: DKK.format(previous))
                        if bill.ore != previous {
                            LabeledContent("Change", value: (bill.ore > previous ? "+" : "") + DKK.format(bill.ore - previous))
                                .foregroundStyle(bill.ore > previous ? Color.orange : Color.pine)
                        }
                    }
                    Button("Edit payee or category") { editing = bill }
                }
                Section {
                    if let match = status.matched {
                        Label("Paid", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
                        LabeledContent("Booked", value: match.day)
                        Text(match.text).textSelection(.enabled)
                    } else {
                        Label("Pending", systemImage: "clock")
                        Text("Forbrug looks for one debit with the same payee and amount within three days of the due date. If your bank uses a different name, try editing the payee to match it.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } header: { Text("Bank match") }
            } else {
                Text("This bill is no longer available.").foregroundStyle(.secondary)
            }
        }
        .sheet(item: $editing) { bill in BillEditor(original: bill) }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Bill details").navigationBarTitleDisplayMode(.inline)
    }
}

private struct BillEditor: View {
    @EnvironmentObject private var book: Book
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    let original: ScheduledBill
    @State private var draft: ScheduledBill
    @State private var saveError = false

    init(original: ScheduledBill) {
        self.original = original
        _draft = State(initialValue: original)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Payee", text: $draft.payee).autocorrectionDisabled()
                    Picker("Category", selection: $draft.category) {
                        Text("Automatic").tag(nil as Category?)
                        ForEach(Category.allCases.filter { $0 != .credit && $0 != .transfer }) { option in
                            Text(option.rawValue).tag(Optional(option))
                        }
                    }
                } footer: {
                    Text("Changes apply only to this bill. Changing the payee can change the bank match. Your bank transactions stay the same.")
                }
                if !draft.isValid {
                    Text("Enter a payee of up to 160 characters including at least one letter.").font(.footnote)
                }
            }
            .navigationTitle("Edit bill").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!draft.isValid || draft == original)
                }
            }
            .alert("Couldn’t save this bill. Close and reopen the details to try again.", isPresented: $saveError) {
                Button("OK") {}
            }
        }
        .overlay {
            if phase != .active { Color.canvas.ignoresSafeArea() }
        }
    }

    private func save() {
        var updated = draft
        updated.payee = draft.payee.trimmingCharacters(in: .whitespacesAndNewlines)
        guard updated.isValid, book.source == .bank,
              let index = book.ledger.scheduledBills.firstIndex(of: original) else { saveError = true; return }
        if book.updateLedger({ $0.scheduledBills[index] = updated }) { dismiss() }
        else { saveError = true }
    }
}
