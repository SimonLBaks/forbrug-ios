import SwiftUI
import UniformTypeIdentifiers

struct SourcesView: View {
    @EnvironmentObject private var book: Book
    @EnvironmentObject private var privacy: Privacy
    @Environment(\.openURL) private var openURL
    @State private var picker = false
    @State private var importing = false
    @State private var plan: ImportPlan?
    @State private var address = Connection.setupURL?.absoluteString ?? ""
    @State private var token = ""
    @State private var clear = false
    @State private var disconnect = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Show", selection: Binding(get: { book.source }, set: { book.select($0) })) {
                        ForEach(Source.allCases) { source in Text(source.rawValue).tag(source) }
                    }.pickerStyle(.segmented)
                    LabeledContent("Transactions", value: String(book.ledger.rows.count))
                    if !book.ledger.rules.isEmpty {
                        NavigationLink("Saved rules (\(book.ledger.rules.count))") { Rules() }
                    }
                } header: { Text("Viewing") } footer: {
                    Text("Each source has its own transactions and rules. Switching between them keeps your totals separate.")
                }
                bank
                if book.address != nil { automation }
                if book.source == .bank {
                    Section {
                        NavigationLink {
                            BillsView()
                        } label: {
                            Label("Betalingsservice", systemImage: "calendar.badge.clock")
                        }
                    } footer: {
                        Text("Import a monthly Betalingsoversigt PDF and check which bills have been paid.")
                    }
                }
                privacySettings
                Section {
                    Button { picker = true } label: {
                        Label(importing ? "Reading…" : "Import statement", systemImage: "doc.badge.plus")
                    }
                } header: { Text("CSV from netbank") } footer: {
                    Text("Use Eksporter in netbank and choose CSV if available. Import one account in DKK with dates, descriptions and signed amounts. Files are read on your iPhone.")
                }
                Section {
                    Button(book.source == .sample ? "Reset example" : "Clear \(book.source.rawValue) data", role: .destructive) {
                        clear = true
                    }
                } footer: {
                    Text("Clears transactions, rules, labels, imported bills and recurring choices for this source. Clearing bank data also turns off automatic refresh. Disconnect separately to close bank access.")
                }
            }
            .disabled(book.busy || importing)
            .scrollContentBackground(.hidden).background(Color.canvas)
            .navigationTitle("Data")
            .toolbar {
                if book.busy || importing {
                    ToolbarItem(placement: .topBarTrailing) { ProgressView() }
                }
            }
            .confirmationDialog("Clear \(book.source.rawValue) records and rules?", isPresented: $clear, titleVisibility: .visible) {
                Button("Clear data", role: .destructive) { book.clear() }
            }
            .confirmationDialog("Disconnect ends the bank session. If the connector is unreachable, you can forget the pairing on this phone and revoke access separately.", isPresented: $disconnect, titleVisibility: .visible) {
                Button("End session and disconnect", role: .destructive) { Task { await book.disconnect() } }
                Button("Forget pairing on this phone only", role: .destructive) { book.forgetPairing() }
            }
            .fileImporter(isPresented: $picker, allowedContentTypes: [.commaSeparatedText, .plainText, .tabSeparatedText]) { result in
                Task { @MainActor in
                    importing = true
                    defer { importing = false }
                    do { plan = try await book.prepare(try result.get()) }
                    catch let error as CocoaError where error.code == .userCancelled { return }
                    catch { book.issue = error.localizedDescription }
                }
            }
            .sheet(item: $plan) { preview in
                NavigationStack {
                    Form {
                        Section {
                            LabeledContent("New transactions", value: String(preview.added))
                            LabeledContent("Already imported", value: String(preview.skipped))
                            LabeledContent("From", value: preview.first)
                            LabeledContent("To", value: preview.last)
                        } footer: { Text("These records go into the CSV view only. Check you selected the same DKK account as previous files.") }
                        Button("Import \(preview.added) transactions") {
                            plan = nil
                            book.apply(preview)
                        }.disabled(preview.added == 0)
                    }
                    .navigationTitle("Check statement").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { plan = nil } } }
                }.presentationDetents([.medium, .large])
            }
        }
    }

    private var privacySettings: some View {
        Section {
            Toggle("Lock with Face ID or passcode", isOn: Binding(
                get: { privacy.required }, set: { value in Task { await privacy.setRequired(value) } }
            )).disabled(privacy.checking)
            Toggle("Shake to hide spending", isOn: Binding(get: { privacy.shake }, set: { privacy.setShake($0) }))
            Button("Hide spending now") { privacy.hide() }
            if let warning = privacy.warning { Text(warning).font(.footnote) }
        } header: { Text("Privacy") } footer: {
            Text("Lock when Forbrug goes into the background. Hiding spending closes the current screen and any unsaved edits. Motion stays on this device.")
        }
    }

    private var automation: some View {
        Section {
            Toggle("Automatic bank sync", isOn: Binding(get: { book.automatic }, set: { _ = book.setAutomatic($0) }))
            if book.automatic {
                if book.schedulingUnavailable {
                    Label("Background refresh unavailable. Check Settings → General → Background App Refresh and Low Power Mode. Forbrug will still check when opened.", systemImage: "clock.badge.exclamationmark")
                        .font(.footnote)
                } else {
                    Label("Background refresh requested", systemImage: "arrow.triangle.2.circlepath").font(.footnote)
                }
                if let time = book.plan.lastAttempt {
                    LabeledContent("Last attempt", value: time.formatted(date: .abbreviated, time: .shortened))
                }
            }
            if let message = book.syncMessage {
                Label(message, systemImage: "exclamationmark.circle").font(.footnote)
                if let address = book.address, let url = Connection.validatedURL(address) {
                    Link("Open private setup", destination: url)
                }
            }
        } header: { Text("Refresh") } footer: {
            Text("Forbrug requests an update about every eight hours when your private connector is reachable. iOS chooses the time. After the first unlock, the pairing token can be used while locked. Downloads wait in a protected inbox until unlock. Turn this off for manual sync only.")
        }
    }

    private var bank: some View {
        Section {
            Label("Bank connection", systemImage: "building.columns.fill").font(.headline)
            if let endpoint = book.address {
                Text(endpoint).font(.footnote).foregroundStyle(.secondary)
                Button("Connect or renew access") {
                    Task {
                        if let url = await book.authorize() {
                            openURL(url) { accepted in
                                if !accepted { book.issue = "Couldn’t open your browser. Try connecting again." }
                            }
                        }
                    }
                }
                Button("Sync now") { Task { await book.syncBank() } }
                Button("Disconnect", role: .destructive) { disconnect = true }
            } else {
                Text("Use your private NAS setup page to connect through Enable Banking. Pair this phone with the token shown there.")
                    .font(.subheadline)
                if let url = Connection.validatedURL(address) {
                    Link("Open private setup", destination: url)
                }
                TextField("https://your-private-host", text: $address)
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Connector pairing token", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Pair connector") {
                    if book.pair(address: address, token: token) { token = "" }
                }.disabled(address.isEmpty || token.isEmpty)
            }
            if let sync = book.lastSync {
                LabeledContent("Last sync", value: sync.formatted(date: .abbreviated, time: .shortened))
                Text("\(book.accounts) DKK account(s) · \(book.skipped) non-DKK items skipped").font(.footnote)
            }
            if let notice = book.notice { Text(notice).font(.footnote.weight(.medium)) }
        } header: { Text("Bank sync") } footer: {
            Text("No bank passwords or MitID codes belong here. Sync brings in booked DKK transactions.")
        }
    }
}

private struct Rules: View {
    @EnvironmentObject private var book: Book
    var body: some View {
        let keys = book.ledger.rules.keys.sorted()
        List {
            Section {
                ForEach(keys, id: \.self) { key in
                    let name = key.hasPrefix("merchant|") ? String(key.dropFirst(9)) : key
                    LabeledContent(name, value: book.ledger.rules[key]?.rawValue ?? "")
                }
                .onDelete { indexes in
                    for index in indexes { book.forget(keys[index]) }
                }
            } footer: { Text("Swipe to remove a rule. Individually categorized payments keep their corrections.") }
        }.navigationTitle("Saved rules")
    }
}
