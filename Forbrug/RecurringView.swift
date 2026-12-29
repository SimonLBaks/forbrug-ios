import SwiftUI

private extension RecurrenceReport {
    var changedPayments: [RecurringPayment] {
        (subscriptions + bills).filter(\.changed).sorted { $0.history[0].day > $1.history[0].day }
    }

    var recurringCount: Int { subscriptions.count + bills.count }
}

private func billingDate(_ day: String) -> String {
    let month = Days.label(String(day.prefix(7))).prefix(3)
    return "\(Int(day.suffix(2)) ?? 0) \(month) \(day.prefix(4))"
}

struct RecurringSummary: View {
    @EnvironmentObject private var book: Book

    var body: some View {
        let report = book.recurringReport
        let changes = report.changedPayments.count
        HStack(spacing: 12) {
            Badge(group: .services)
            VStack(alignment: .leading, spacing: 4) {
                Text("Recurring payments").font(.subheadline.bold()).foregroundStyle(.primary)
                if changes > 0 {
                    Text(changes == 1 ? "1 amount changed" : "\(changes) amounts changed").foregroundStyle(Color.pine)
                } else if let next = report.upcoming.first {
                    Text("Next · \(next.name) on \(billingDate(next.day))").foregroundStyle(.secondary)
                } else {
                    Text("Subscriptions and bills").foregroundStyle(.secondary)
                }
            }
            .font(.caption).lineLimit(2)
            Spacer(minLength: 2)
            if report.recurringCount > 0 {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(DKK.format(report.monthlyOre)).font(.subheadline.bold()).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("Est. monthly").font(.caption).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
        }
        .padding(15)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private enum RecurringPage: String, CaseIterable {
    case plans = "Plans"
    case upcoming = "Upcoming"
    case changes = "Changes"
}

struct RecurringView: View {
    @EnvironmentObject private var book: Book
    @State private var page: RecurringPage = .plans

    var body: some View {
        let report = book.recurringReport
        NavigationStack {
            List {
                if book.source == .bank {
                    Section {
                        NavigationLink {
                            BillsView()
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Betalingsservice").font(.headline)
                                    Text(report.billStatuses.isEmpty ? "Import your monthly PDF" : "Scheduled, paid and pending bills")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "calendar.badge.clock").foregroundStyle(Color.pine)
                            }
                        }
                    }
                }
                Section {
                    RecurringOverview(report: report)
                } header: {
                    Text("\(book.source.rawValue) · All months")
                } footer: {
                    Text("Estimates use the latest charge at each interval. Actual prices and booking days can change.")
                }
                Section {
                    Picker("Recurring payments", selection: $page) {
                        ForEach(RecurringPage.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                if report.payments.isEmpty && page != .upcoming {
                    Section {
                        ContentUnavailableView("No repeating payments yet", systemImage: "repeat",
                            description: Text("Look here after two or more similar payments to the same provider. More history helps distinguish a plan from an occasional purchase."))
                    }
                } else {
                    switch page {
                    case .plans: plans(report)
                    case .upcoming: upcoming(report)
                    case .changes: changes(report)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.canvas)
            .navigationTitle("Recurring")
        }.id(book.source)
    }

    @ViewBuilder private func plans(_ report: RecurrenceReport) -> some View {
        let changes = report.changedPayments.count
        if changes > 0 {
            Section {
                Button { page = .changes } label: {
                    HStack {
                        Label(changes == 1 ? "1 amount changed" : "\(changes) amounts changed",
                              systemImage: "arrow.up.arrow.down")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline.weight(.semibold))
                }
            }
        }
        group("Subscriptions", report.subscriptions)
        group("Bills & fixed expenses", report.bills)
        group("Possible plans", report.payments.filter { $0.kind == .possible },
              note: "These repeat regularly. Confirm a subscription or bill to include it in estimates.")
        group("No recent payment", report.payments.filter { $0.kind == .past },
              note: "The next charge hasn't appeared. These are excluded from estimates. Check when you last synced before assuming a plan ended.")
        group("Hidden", report.payments.filter { $0.kind == .hidden },
              note: "Open a payment to restore it. Hiding affects the forecast only.")
    }

    @ViewBuilder private func group(_ title: String, _ items: [RecurringPayment], note: String? = nil) -> some View {
        if !items.isEmpty {
            Section {
                ForEach(items) { payment in
                    NavigationLink {
                        RecurringDetails(id: payment.id)
                    } label: {
                        RecurringRow(payment: payment)
                    }
                }
            } header: {
                Text("\(title) · \(items.count)")
            } footer: {
                if let note { Text(note) }
            }
        }
    }

    @ViewBuilder private func upcoming(_ report: RecurrenceReport) -> some View {
        let items = report.upcoming
        Section {
            LabeledContent("Next 31 days", value: DKK.format(items.reduce(0) { total, item in
                total > Int.max - item.ore ? Int.max : total + item.ore
            }))
                .font(.headline).monospacedDigit()
            if items.isEmpty {
                Text("No payments expected in this window.").foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                NavigationLink {
                    switch item {
                    case .estimate(let payment, _): RecurringDetails(id: payment.id)
                    case .scheduled(let bill): BillDetailView(id: bill.id)
                    }
                } label: {
                    HStack(spacing: 12) {
                        VStack(spacing: 0) {
                            Text(String(Days.label(String(item.day.prefix(7))).prefix(3))).font(.caption.bold())
                            Text(String(item.day.suffix(2))).font(.headline.monospacedDigit())
                        }
                        .frame(width: 44, height: 48)
                        .foregroundStyle(Color.pine)
                        .background(Color.pine.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityLabel(billingDate(item.day))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.name).font(.subheadline.bold()).lineLimit(2)
                            Text(item.sourceLabel).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 2)
                        Text(DKK.format(item.ore)).font(.subheadline.bold()).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }.padding(.vertical, 3)
                }
            }
        } footer: {
            Text("Starting \(billingDate(report.asOf)). Imported bill dates come from the statement. Other dates are estimates from earlier payments.")
        }
    }

    @ViewBuilder private func changes(_ report: RecurrenceReport) -> some View {
        let changes = report.changedPayments
        Section {
            if changes.isEmpty {
                Label("No recent changes", systemImage: "checkmark.circle.fill").foregroundStyle(Color.pine)
            }
            ForEach(changes) { payment in
                NavigationLink {
                    RecurringDetails(id: payment.id)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(payment.name).font(.subheadline.bold()).lineLimit(2)
                            Spacer(minLength: 2)
                            ChargeDelta(amount: payment.changeOre)
                        }
                        Text("\(DKK.format(-payment.history[1].ore)) → \(DKK.format(payment.ore))")
                            .font(.subheadline).monospacedDigit()
                        Text(billingDate(payment.history[0].day)).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }
            }
        } header: {
            Text("Latest amount changes")
        } footer: {
            Text("Compares the last two payments on each active plan. Usage, discounts or exchange rates can affect the amount.")
        }
    }
}

private struct RecurringOverview: View {
    let report: RecurrenceReport

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Estimated per month").font(.subheadline).foregroundStyle(.secondary)
            Text(DKK.format(report.monthlyOre))
                .font(.system(size: 33, weight: .bold, design: .rounded))
                .monospacedDigit().foregroundStyle(Color.pine).lineLimit(1).minimumScaleFactor(0.57)
            Text("\(DKK.format(report.annualOre)) per year").font(.subheadline.weight(.medium))
            if report.recurringCount > 0 {
                Divider().padding(.vertical, 4)
                overviewLine("Subscriptions", payments: report.subscriptions, color: Category.services.art.color)
                overviewLine("Bills", payments: report.bills, color: Category.bills.art.color)
            }
        }
        .padding(.vertical, 7)
    }

    private func overviewLine(_ label: String, payments: [RecurringPayment], color: Color) -> some View {
        let total = payments.reduce(0) { $0 + $1.monthlyOre }
        return HStack {
            Circle().fill(color).frame(width: 9, height: 9)
            Text("\(label) · \(payments.count)")
            Spacer()
            Text("\(DKK.format(total)) / mo").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }.font(.subheadline)
    }
}

private struct ChargeDelta: View {
    let amount: Int

    var body: some View {
        Text((amount > 0 ? "+" : "") + DKK.format(amount))
            .font(.caption.bold()).monospacedDigit()
            .foregroundStyle(amount > 0 ? Color.orange : Color.pine)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background((amount > 0 ? Color.orange : Color.pine).opacity(0.12), in: Capsule())
    }
}

private struct RecurringRow: View {
    let payment: RecurringPayment

    var body: some View {
        HStack(spacing: 10) {
            Badge(group: payment.category)
            VStack(alignment: .leading, spacing: 4) {
                Text(payment.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("\(payment.cadence.rawValue) · \(payment.history.count) payments")
                    .font(.caption).foregroundStyle(.secondary)
                if payment.kind == .subscription || payment.kind == .bill {
                    Text("Expected \(billingDate(payment.nextDay))").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 2)
            VStack(alignment: .trailing, spacing: 4) {
                Text(DKK.format(payment.ore)).font(.subheadline.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7)
                if payment.changed {
                    ChargeDelta(amount: payment.changeOre)
                } else if payment.confirmed {
                    Text("Confirmed").font(.caption).foregroundStyle(Color.pine)
                }
            }
        }.padding(.vertical, 5)
    }
}

private struct RecurringDetails: View {
    @EnvironmentObject private var book: Book
    @Environment(\.dismiss) private var dismiss
    let id: String

    var body: some View {
        List {
            if let payment = book.recurringReport.payments.first(where: { $0.id == id }) {
                Section {
                    LabeledContent("Frequency", value: payment.cadence.rawValue)
                    LabeledContent("Last payment", value: DKK.format(payment.ore))
                    if payment.kind == .subscription || payment.kind == .bill {
                        LabeledContent("Next estimate", value: billingDate(payment.nextDay))
                        LabeledContent("Annual estimate", value: DKK.format(payment.annualOre))
                    }
                    if payment.changed {
                        LabeledContent("Since previous charge") { ChargeDelta(amount: payment.changeOre) }
                    }
                } header: {
                    Text(payment.name).textCase(nil).font(.title2.bold()).foregroundStyle(.primary)
                } footer: {
                    Text("Found \(payment.history.count) similar charges at a regular interval since \(billingDate(payment.history.last!.day)).")
                }
                Section {
                    if payment.kind != .past {
                        choice("Confirm subscription", .subscription, current: payment.choice)
                        choice("Confirm bill", .bill, current: payment.choice)
                    }
                    if payment.kind != .hidden {
                        Button("Hide from recurring", role: .destructive) { save(.hidden) }
                    }
                    if payment.choice != nil {
                        Button(payment.kind == .hidden ? "Restore automatic detection" : "Reset to automatic") { save(nil) }
                    }
                } footer: {
                    Text("Applies to this provider in \(book.source.rawValue). Your transaction categories and spending totals stay the same.")
                }
                Section("Payment history") {
                    ForEach(payment.history) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(billingDate(row.day), value: DKK.format(-row.ore))
                                .font(.subheadline.weight(.medium)).monospacedDigit()
                            Text(row.text).font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 3)
                    }
                }
            } else {
                Text("This pattern is no longer present in your transactions.").foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden).background(Color.canvas)
        .navigationTitle("Recurring details").navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ name: String, _ value: RecurrenceState.Choice, current: RecurrenceState.Choice?) -> some View {
        Button { save(value) } label: {
            HStack {
                Text(name)
                Spacer()
                if value == current { Image(systemName: "checkmark") }
            }
        }.disabled(value == current)
    }

    private func save(_ choice: RecurrenceState.Choice?) {
        var state = book.recurrence
        state.set(choice, for: id)
        book.saveRecurrence(state)
        dismiss()
    }
}
