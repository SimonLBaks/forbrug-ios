import SwiftUI

struct FinancesView: View {
    @EnvironmentObject private var book: Book
    @State private var payday = 1

    var body: some View {
        let ledger = book.ledger
        let date = book.recurringReport.asOf
        let period = PayPeriod(ledger: ledger, asOf: date)
        let upcoming = book.recurringReport.expected(from: date, until: period.end)
        let reserve = upcoming.reduce(0) { partial, bill in
            partial > Int.max - bill.ore ? Int.max : partial + bill.ore
        }
        let net = period.credits - period.spending
        let estimated = net.subtractingReportingOverflow(reserve)
        return List {
            Section {
                Picker("Payday", selection: $payday) {
                    ForEach(1...31, id: \.self) { day in Text("Day \(day)").tag(day) }
                }
                .onChange(of: payday) { _, value in
                    if value != book.ledger.finances.payday {
                        book.updateLedger { $0.finances.payday = value }
                    }
                }
                LabeledContent("Since", value: period.start)
                LabeledContent("Next payday", value: period.end)
            } header: {
                Text("\(book.source.rawValue) · Current pay period")
            } footer: {
                Text("Choose the usual day you get paid. Short months use the last day. Weekends and holidays can shift actual pay dates.")
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Estimated after upcoming bills").font(.subheadline)
                    Text(estimated.overflow ? "Outside estimate range" : DKK.format(estimated.partialValue))
                        .font(.system(.title, design: .rounded).bold()).foregroundStyle(Color.pine)
                        .minimumScaleFactor(0.55).lineLimit(1)
                }.padding(.vertical, 8)
                LabeledContent("Money in", value: DKK.format(period.credits))
                LabeledContent("Already spent", value: DKK.format(period.spending))
                LabeledContent("Upcoming payments", value: DKK.format(reserve))
            } footer: {
                Text("An estimate from saved transactions through \(date). It includes incoming refunds and excludes recognized own-account transfers. Starting balances, pending card purchases and unrecognized bills are missing. Check balances in your bank.")
            }
            if !upcoming.isEmpty {
                Section("Expected before payday") {
                    ForEach(upcoming) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(item.name, value: DKK.format(item.ore))
                            Text("\(item.day) · \(item.sourceLabel)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                NavigationLink("Refunds & shared expenses") { ReimbursementsView() }
                NavigationLink("My labels") { PersonalLabels() }
            }
        }
        .onAppear { payday = ledger.finances.payday }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Payday to payday").navigationBarTitleDisplayMode(.inline)
    }
}

struct ReimbursementsView: View {
    @EnvironmentObject private var book: Book
    @State private var selected: Posting?

    var body: some View {
        let ledger = book.ledger
        let links = ledger.finances.repayments
        let eligible = ledger.rows.filter { row in
            row.ore > 0 && (ledger.isPossibleReimbursement(row) || links[row.id] != nil)
        }
        let paid = ledger.repaymentsByPurchase
        let purchases = ledger.rows.filter { $0.month == book.month && ledger.isPurchase($0) }
        let returned = purchases.reduce(0) { $0 + paid[$1.id, default: 0] }
        let gross = purchases.reduce(0) { $0 - $1.ore }
        let targets = Set(links.values)
        let linked = Dictionary(uniqueKeysWithValues: ledger.rows.filter { targets.contains($0.id) }.map { ($0.id, $0) })
        return List {
            Section {
                MonthPicker().buttonStyle(.borderless)
                LabeledContent("Gross purchases", value: DKK.format(gross))
                LabeledContent("Paid back", value: DKK.format(returned))
                LabeledContent("Your share", value: DKK.format(gross - returned)).bold().foregroundStyle(Color.pine)
            } footer: {
                Text("This adjusts your share in the purchase month, even if you were paid back later. Spending and money in retain the original amounts. Changing a purchase to Transfer removes its links.")
            }
            Section {
                if eligible.isEmpty { Text("No incoming payments to match.").foregroundStyle(.secondary) }
                ForEach(eligible) { credit in
                    let purchase = links[credit.id].flatMap { linked[$0] }
                    Button { selected = credit } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(ledger.displayName(credit), value: DKK.format(credit.ore)).font(.subheadline.bold())
                            Text(credit.day).font(.caption).foregroundStyle(.secondary)
                            if let purchase {
                                Label(ledger.displayName(purchase) + " · " + purchase.day, systemImage: "link")
                                    .font(.caption).foregroundStyle(Color.pine)
                            } else if let match = ledger.likelyRefund(for: credit) {
                                Label("Possible refund · " + match.day, systemImage: "arrow.uturn.backward")
                                    .font(.caption.bold()).foregroundStyle(Color.pine)
                            } else {
                                Text("Choose a purchase").font(.caption).foregroundStyle(Color.pine)
                            }
                        }.padding(.vertical, 3).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            } header: { Text("Incoming payments · All months") }
              footer: { Text("Select a refund or MobilePay repayment to link it to an earlier purchase. You can link several repayments to one purchase. Recognized pay and internal transfers are excluded.") }
        }
        .sheet(item: $selected) { MatchPurchase(credit: $0) }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Paid back").navigationBarTitleDisplayMode(.inline)
    }
}

private struct MatchPurchase: View {
    @EnvironmentObject private var book: Book
    @Environment(\.dismiss) private var dismiss
    let credit: Posting
    @State private var query = ""
    @State private var matches: [Posting] = []
    @State private var problem = false

    var body: some View {
        let ledger = book.ledger
        let paid = ledger.repaymentsByPurchase
        let refund = ledger.likelyRefund(for: credit)
        return NavigationStack {
            List {
                Section {
                    Text(credit.text).font(.headline)
                    LabeledContent(credit.day, value: DKK.format(credit.ore))
                }
                if let id = ledger.finances.repayments[credit.id] {
                    Section("Linked purchase") {
                        if let row = ledger.rows.first(where: { $0.id == id }) {
                            LabeledContent(row.text, value: DKK.format(-row.ore))
                            Text(row.day)
                        }
                        Button("Unlink repayment", role: .destructive) {
                            if book.updateLedger({ $0.finances.repayments[credit.id] = nil }) { dismiss() }
                            else { problem = true }
                        }
                    }
                } else {
                    Section {
                        ForEach(matches.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) ||
                            ledger.displayName($0).localizedCaseInsensitiveContains(query) || $0.day.contains(query) }) { row in
                            Button {
                                var linked = false
                                let saved = book.updateLedger { linked = $0.link(credit, to: row) }
                                if saved && linked { dismiss() } else { problem = true }
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    if row.id == refund?.id {
                                        Label("Same merchant and amount", systemImage: "checkmark.circle")
                                            .font(.caption.bold()).foregroundStyle(Color.pine)
                                    }
                                    Text(row.text).font(.subheadline.bold())
                                    Text(row.day + " · " + DKK.format(-row.ore) + " · Your share " +
                                         DKK.format(-row.ore - paid[row.id, default: 0] - credit.ore))
                                        .font(.caption).foregroundStyle(.secondary)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if matches.isEmpty { Text("No earlier purchases with enough left to repay.").foregroundStyle(.secondary) }
                    } header: { Text("Tap a purchase to link it") }
                }
            }
            .onAppear { matches = ledger.matchCandidates(for: credit) }
            .searchable(text: $query, prompt: "Merchant or date")
            .navigationTitle("Match repayment").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .alert("Couldn’t save this link", isPresented: $problem) { Button("OK") {} }
        }
    }
}

struct PersonalLabels: View {
    @EnvironmentObject private var book: Book
    @State private var chosen: Posting?

    var body: some View {
        let ledger = book.ledger
        let labelled = ledger.rows.filter { ledger.isPurchase($0) && ledger.customLabel($0) != nil }
        let groups = Dictionary(grouping: labelled, by: { ledger.customLabel($0) ?? "" })
        return List {
            Section {
                Text("Use a label on any payment to track your own group across categories. Tap a payment to edit its label.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(groups.keys.sorted(), id: \.self) { name in
                let rows = groups[name] ?? []
                let total = rows.reduce(0) { $0 - $1.ore }
                Section(name + " · " + DKK.format(total)) {
                    ForEach(rows) { row in
                        Button { chosen = row } label: {
                            VStack(alignment: .leading) {
                                LabeledContent(ledger.displayName(row), value: DKK.format(-row.ore))
                                Text(row.day).font(.caption).foregroundStyle(.secondary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(item: $chosen) { CategorySheet(row: $0) }
        .navigationTitle("My labels").navigationBarTitleDisplayMode(.inline)
    }
}
