import SwiftUI

struct InsightsView: View {
    @EnvironmentObject private var book: Book
    @State private var report: SpendingInsights?
    @State private var source: Source?

    private struct Request: Equatable {
        let revision: Int
        let month: String
        let source: Source
    }

    var body: some View {
        let request = Request(revision: book.revision, month: book.month, source: book.source)
        ScrollView {
            VStack(spacing: 16) {
                MonthPicker()
                if book.ledger.rows.isEmpty {
                    ContentUnavailableView("No saved payments", systemImage: "chart.bar.xaxis")
                } else if let report, source == book.source, report.month.id == book.month {
                    Recap(report: report, source: book.source)
                    ChangeCard(report: report)
                    if !report.standouts.isEmpty { StandoutCard(report: report) }
                    DayMap(report: report).id(report.month.id)
                    MerchantCard(report: report)
                    HistoryCard(report: report).id(report.month.id)
                    Text("Based on saved payments in \(book.source.rawValue). Totals include items awaiting review. Transfers and incoming money, including refunds, are excluded. Gaps in your history can affect comparisons.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ProgressView("Adding up your payments").padding(.top, 40)
                }
            }.padding(.horizontal, 18).padding(.bottom, 28)
        }
        .background(Color.canvas.ignoresSafeArea())
        .navigationTitle("Insights").navigationBarTitleDisplayMode(.inline)
        .task(id: request) {
            let ledger = book.ledger
            let snapshot = await Task.detached(priority: .userInitiated) {
                SpendingInsights(ledger: ledger, month: request.month)
            }.value
            guard !Task.isCancelled else { return }
            source = request.source
            report = snapshot
        }
    }
}

private extension View {
    func insightPanel() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
    }
}

private func signedAmount(_ amount: Int) -> String {
    (amount > 0 ? "+" : "") + DKK.format(amount)
}

private func paymentCount(_ count: Int) -> String {
    count == 1 ? "1 payment" : "\(count) payments"
}

private struct Recap: View {
    let report: SpendingInsights
    let source: Source
    @ScaledMetric private var height: CGFloat = 180

    var body: some View {
        TabView {
            let activeDays = report.days.filter { $0.total > 0 }.count
            slide(title: "Spent · " + source.rawValue, amount: report.month.total,
                  detail: paymentCount(report.month.payments.count) + " across " + (activeDays == 1 ? "1 day" : "\(activeDays) days"),
                  symbol: "chart.pie.fill")
            if let top = report.merchants.first {
                slide(title: "Top merchant or description", amount: top.total, detail: top.name, symbol: "storefront.fill")
            }
            if let peak = report.days.max(by: { $0.total < $1.total }), peak.total > 0 {
                slide(title: "Biggest spending day", amount: peak.total,
                      detail: peak.id + " · " + paymentCount(peak.payments.count), symbol: "calendar")
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: height)
        .background(Color(red: 0.035, green: 0.31, blue: 0.27), in: RoundedRectangle(cornerRadius: 24))
    }

    private func slide(title: String, amount: Int, detail: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
            Text(DKK.format(amount)).font(.system(.largeTitle, design: .rounded).bold())
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(detail).font(.subheadline).lineLimit(2)
        }.foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18).padding(.bottom, 24)
            .accessibilityElement(children: .combine)
    }
}

private struct ChangeCard: View {
    let report: SpendingInsights
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where did it go?").font(.title3.bold())
            if let comparison = report.comparison {
                let current = Days.label(report.month.id)
                let prior = Days.label(comparison.previousMonth)
                Text(comparison.difference == 0 ? "Same spending as last month" :
                        DKK.format(abs(comparison.difference)) + (comparison.difference > 0 ? " more" : " less"))
                    .font(.title2.bold()).foregroundStyle(Color.pine)
                Text("Matching days \(comparison.start)–\(comparison.end) within your saved history")
                    .font(.footnote).foregroundStyle(.secondary)
                VStack(spacing: 6) {
                    LabeledContent(current, value: DKK.format(comparison.total))
                    LabeledContent(prior, value: DKK.format(comparison.earlier))
                }.font(.subheadline).monospacedDigit()
                let changes = comparison.changes
                ForEach(changes.prefix(expanded ? changes.count : 4)) { change in
                    Divider()
                    NavigationLink {
                        InsightPayments(title: change.group.rawValue, sections: [
                            PaymentSection(title: current, payments: change.current),
                            PaymentSection(title: prior, payments: change.previous)
                        ], note: "Days \(comparison.start)–\(comparison.end) in both months")
                    } label: {
                        HStack(spacing: 10) {
                            Badge(group: change.group)
                            Text(change.group.rawValue).font(.subheadline.weight(.medium))
                            Spacer(minLength: 3)
                            Text(signedAmount(change.difference)).font(.subheadline.bold()).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.7)
                            Chevron()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if changes.count > 4 {
                    Button(expanded ? "Show fewer" : "All \(changes.count) categories") { expanded.toggle() }
                        .font(.subheadline.weight(.semibold))
                }
            } else {
                Text("A comparison needs spending on the same range of days in this month and the month before.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }.insightPanel()
    }
}

private struct StandoutCard: View {
    let report: SpendingInsights
    @State private var editing: Posting?
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Larger than usual").font(.title3.bold())
            Text("At least twice the category median and 100 kr. above it, compared with five or more payments across the previous three months.")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(report.standouts.prefix(expanded ? report.standouts.count : 3)) { item in
                Button { editing = item.payment.row } label: {
                    HStack {
                        Badge(group: item.payment.group)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.payment.name).font(.subheadline.bold()).lineLimit(2)
                            Text("\(item.payment.group.rawValue) median · \(DKK.format(item.median))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 2)
                        Text(DKK.format(item.payment.amount)).font(.subheadline.bold())
                        Chevron()
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if report.standouts.count > 3 {
                Button(expanded ? "Show fewer" : "All \(report.standouts.count) payments") { expanded.toggle() }
                    .font(.subheadline.weight(.semibold))
            }
        }.insightPanel()
            .sheet(item: $editing) { CategorySheet(row: $0) }
    }
}

private struct DayMap: View {
    let report: SpendingInsights
    @State private var selected: String?
    private let letters = ["M", "T", "W", "T", "F", "S", "S"]

    var body: some View {
        let peak = report.days.max(by: { $0.total < $1.total })
        let chosen = report.days.first { $0.id == selected && $0.coverage != .missing }
            ?? (peak?.total == 0 ? report.days.first { $0.coverage != .missing } : peak)
        VStack(alignment: .leading, spacing: 12) {
            Text("Daily spending").font(.title3.bold())
            Text("Tap a day for its total. Darker tiles show higher spending. Faded dates are outside your saved history.")
                .font(.footnote).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5) {
                ForEach(letters.indices, id: \.self) { i in
                    Text(letters[i]).font(.caption2.bold()).foregroundStyle(.secondary)
                }
                ForEach((-report.calendarOffset)..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(report.days) { day in
                    tile(day, peak: peak?.total ?? 0, selected: chosen?.id == day.id)
                }
            }
            if let chosen {
                NavigationLink {
                    InsightPayments(title: chosen.id, sections: [PaymentSection(title: "Payments", payments: chosen.payments)])
                } label: {
                    HStack {
                        Text(chosen.id)
                        Spacer()
                        Text(chosen.total > 0 ? DKK.format(chosen.total) : "No saved spending").bold()
                        if chosen.total > 0 { Chevron() }
                    }.font(.subheadline).monospacedDigit().contentShape(Rectangle())
                }.disabled(chosen.total == 0)
            }
        }.insightPanel()
    }

    private func tile(_ day: SpendingInsights.Period, peak: Int, selected: Bool) -> some View {
        let score = (Double(day.total) / Double(max(peak, 1))).squareRoot()
        let tint = Color(red: 0.04, green: 0.39, blue: 0.32)
        let missing = day.coverage == .missing
        let shade = day.total == 0 ? Color.secondary.opacity(0.08) : tint.opacity(0.18 + 0.82 * score)
        return Button { self.selected = day.id } label: {
            Text(String(Int(day.id.suffix(2)) ?? 0)).font(.caption.weight(.medium))
                .foregroundStyle(score > 0.55 ? Color.white : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(missing ? Color.clear : shade, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.primary : .clear, lineWidth: 2))
        }.buttonStyle(.plain).disabled(missing).opacity(missing ? 0.35 : 1)
            .accessibilityLabel(day.id)
            .accessibilityValue(missing ? "Outside saved history" : day.total > 0 ? DKK.format(day.total) : "No saved spending")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct MerchantCard: View {
    let report: SpendingInsights
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Merchants").font(.title3.bold())
            if report.merchants.isEmpty {
                Text("No outgoing payments saved for this month.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(report.merchants.prefix(3)) { place in
                PlaceLink(place: place)
            }
            NavigationLink {
                MerchantList(report: report)
            } label: {
                Label("Explore all merchants", systemImage: "magnifyingglass").font(.subheadline.bold())
            }
        }.insightPanel()
    }
}

private struct MerchantList: View {
    let report: SpendingInsights
    @State private var allMonths = false
    @State private var query = ""

    var body: some View {
        let places = allMonths ? report.allMerchants : report.merchants
        let matches = places.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        List {
            Section {
                Picker("Period", selection: $allMonths) {
                    Text(Days.label(report.month.id)).tag(false)
                    Text("All saved").tag(true)
                }.pickerStyle(.segmented)
            } footer: {
                Text("Payments are grouped by your nicknames, recognized merchants or the bank description.")
            }
            if matches.isEmpty { Text("No matching merchants").foregroundStyle(.secondary) }
            ForEach(matches) { place in PlaceLink(place: place, chevron: false) }
        }
        .navigationTitle("Merchants")
        .searchable(text: $query, prompt: "Name or description")
    }
}

private struct PlaceLink: View {
    let place: SpendingInsights.Place
    var chevron = true
    var body: some View {
        NavigationLink {
            InsightPayments(title: place.name, sections: [PaymentSection(title: "Payments", payments: place.payments)])
        } label: {
            HStack(spacing: 10) {
                if let first = place.payments.first { Badge(group: first.group) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(place.name).font(.subheadline.bold()).lineLimit(2)
                    Text(paymentCount(place.payments.count)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
                Text(DKK.format(place.total)).font(.subheadline.bold()).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                if chevron { Chevron() }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct HistoryCard: View {
    let report: SpendingInsights
    @State private var selected: String?

    var body: some View {
        let periods = report.history
        let maximum = periods.map(\.total).max() ?? 0
        let month = periods.first { $0.id == selected } ?? report.month
        VStack(alignment: .leading, spacing: 14) {
            Text("Six months").font(.title3.bold())
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(periods) { period in
                    bar(period, maximum: maximum, active: month.id == period.id)
                }
            }
            NavigationLink {
                InsightPayments(title: Days.label(month.id), sections: [PaymentSection(title: "Payments", payments: month.payments)])
            } label: {
                HStack {
                    Text(Days.label(month.id))
                    Spacer()
                    Text(DKK.format(month.total)).monospacedDigit().bold()
                    if month.total > 0 { Chevron() }
                }.font(.subheadline).contentShape(Rectangle())
            }.disabled(month.total == 0)
            Text("Tap a bar for details. * marks a potentially partial month. A dash means no saved records.")
                .font(.footnote).foregroundStyle(.secondary)
            if !report.rises.isEmpty {
                Divider()
                Text("Higher in each of three months").font(.headline)
                ForEach(report.rises) { rise in
                    NavigationLink {
                        InsightPayments(title: rise.group.rawValue, sections: rise.periods.map {
                            PaymentSection(title: Days.label($0.id), payments: $0.payments)
                        })
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(rise.group.rawValue)
                                Spacer()
                                Text(signedAmount(rise.difference)).bold()
                                Chevron()
                            }.font(.subheadline)
                            Text(rise.periods.map { String(Days.label($0.id).prefix(3)) + " " + DKK.format($0.total) }.joined(separator: " → "))
                                .font(.caption).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }.insightPanel()
    }

    private func bar(_ month: SpendingInsights.Period, maximum: Int, active: Bool) -> some View {
        let ratio = CGFloat(month.total) / CGFloat(max(maximum, 1))
        let missing = month.coverage == .missing
        let suffix = month.coverage == .partial ? "*" : ""
        let title = String(Days.label(month.id).prefix(3)) + suffix
        return Button { selected = month.id } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .bottom) {
                    Color.secondary.opacity(0.07)
                    if missing {
                        Text("–").foregroundStyle(.secondary).padding(.bottom, 5)
                    } else {
                        Color.pine.opacity(active ? 1 : 0.4).frame(height: max(2, 102 * ratio))
                    }
                }.frame(height: 102).clipShape(RoundedRectangle(cornerRadius: 7))
                Text(title).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(active ? Color.pine : Color.secondary)
            }
        }.buttonStyle(.plain).disabled(missing)
            .accessibilityLabel(Days.label(month.id))
            .accessibilityValue(missing ? "No records" : DKK.format(month.total))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct PaymentSection: Identifiable {
    let title: String
    let payments: [SpendingInsights.Payment]
    var id: String { title }
}

private struct InsightPayments: View {
    let title: String
    let sections: [PaymentSection]
    var note: String? = nil
    @State private var editing: Posting?

    var body: some View {
        List {
            if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
            ForEach(sections) { section in
                Section {
                    if section.payments.isEmpty {
                        Text("No saved spending").foregroundStyle(.secondary)
                    }
                    ForEach(section.payments) { item in
                        Button { editing = item.row } label: {
                            HStack(spacing: 10) {
                                Badge(group: item.group)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.name).font(.subheadline.bold())
                                    if item.name != item.row.text {
                                        Text(item.row.text).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(item.row.day).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                Text(DKK.format(item.amount)).font(.subheadline.bold())
                                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                } header: {
                    LabeledContent(section.title, value: DKK.format(section.payments.reduce(0) { $0 + $1.amount }))
                }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { CategorySheet(row: $0) }
    }
}

private struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}
