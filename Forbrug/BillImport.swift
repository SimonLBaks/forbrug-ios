import SwiftUI
import UniformTypeIdentifiers

struct BillImportButton: View {
    @EnvironmentObject private var book: Book
    @State private var picking = false
    @State private var reading = false
    @State private var preview: Preview?
    @State private var problem: String?
    let onImport: (String) -> Void

    private struct Preview: Identifiable {
        let id = UUID()
        let statement: BillStatement
    }

    var body: some View {
        Button {
            picking = true
        } label: {
            if reading {
                HStack { ProgressView(); Text("Checking PDF…") }
            } else {
                Label("Import Betalingsoversigt PDF", systemImage: "doc.badge.plus")
            }
        }
        .disabled(reading || book.source != .bank)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            Task { @MainActor in
                reading = true
                defer { reading = false }
                do {
                    let url = try result.get()
                    let statement = try await Task.detached(priority: .userInitiated) {
                        try BillPDF.read(url)
                    }.value
                    guard book.source == .bank else { return }
                    preview = Preview(statement: statement)
                } catch let error as BillStatementError {
                    problem = error.errorDescription
                } catch let error as CocoaError where error.code == .userCancelled {
                    return
                } catch {
                    // A file-provider error can contain a sensitive path.
                    problem = "Couldn't read the PDF. Save it in On My iPhone in Files, then try again."
                }
            }
        }
        .alert("No bills imported", isPresented: Binding(
            get: { problem != nil }, set: { if !$0 { problem = nil } }
        )) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
        .sheet(item: $preview) { item in
            BillPreview(statement: item.statement) {
                preview = nil
                onImport(item.statement.month)
            }
        }
    }
}

private struct BillPreview: View {
    @EnvironmentObject private var book: Book
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var bills: [ScheduledBill]
    @State private var confirming = false
    @State private var failed = false
    let statement: BillStatement
    let onSave: () -> Void

    init(statement: BillStatement, onSave: @escaping () -> Void) {
        self.statement = statement
        self.onSave = onSave
        _bills = State(initialValue: statement.bills)
    }

    var body: some View {
        let month = Days.label(statement.month)
        let replacing = book.ledger.scheduledBills.contains { $0.month == statement.month }
        NavigationStack {
            List {
                Section {
                    Text(month).font(.headline)
                    LabeledContent("Payments", value: String(bills.count))
                    LabeledContent("Statement total", value: DKK.format(statement.totalOre))
                        .font(.headline).monospacedDigit()
                    Label("Amounts match the printed total", systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(Color.pine)
                } footer: {
                    Text("Check the dates, payees and amounts. Tap a payee to correct the name. Forbrug saves only the schedule on this phone. The original file stays in Files.")
                }
                Section("Scheduled payments") {
                    ForEach($bills) { $bill in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Payee", text: $bill.payee, axis: .vertical)
                                .autocorrectionDisabled().font(.headline).lineLimit(1...4)
                            LabeledContent(bill.day, value: DKK.format(bill.ore))
                                .font(.subheadline).monospacedDigit()
                            if bill.isValid {
                                Text(book.ledger.scheduledCategory(bill).rawValue)
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Enter a payee of up to 160 characters including a letter.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }.padding(.vertical, 3)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("Review bills").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if replacing { confirming = true } else { save() }
                } label: {
                    Text(replacing ? "Replace \(month) bills" : "Import \(bills.count) bills")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(book.source != .bank || !bills.allSatisfy(\.isValid))
                .padding().background(.regularMaterial)
                .confirmationDialog("Replace the saved bills for \(month)?", isPresented: $confirming,
                                    titleVisibility: .visible) {
                    Button("Replace bills", role: .destructive) { save() }
                } message: {
                    Text("This replaces the entire month, including any edits. Other months and bank transactions stay unchanged.")
                }
            }
            .alert("Couldn’t save these bills", isPresented: $failed) {
                Button("OK") {}
            } message: {
                Text("Check the payee names and available storage, then try again. Your saved bills are unchanged.")
            }
        }
        .overlay {
            if phase != .active { Color.canvas.ignoresSafeArea() }
        }
    }

    private func save() {
        guard book.source == .bank else { failed = true; return }
        var ledger = book.ledger
        let clean = bills.map { row in
            var bill = row
            bill.payee = row.payee.trimmingCharacters(in: .whitespacesAndNewlines)
            return bill
        }
        do {
            try ledger.replaceBills(clean, for: statement.month)
            guard book.updateLedger({ $0.scheduledBills = ledger.scheduledBills }) else {
                failed = true
                return
            }
            onSave()
        } catch { failed = true }
    }
}
