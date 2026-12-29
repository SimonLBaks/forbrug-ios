import SwiftUI
import Charts

@main
struct ForbrugApp: App {
    @UIApplicationDelegateAdaptor(RefreshDelegate.self) private var delegate
    @StateObject private var book = Book.shared
    @StateObject private var privacy = Privacy()
    @StateObject private var sharedBills = SharedBillInbox()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ZStack {
                if privacy.hidden {
                    PrivacyCover()
                } else if book.loadFailed {
                    ContentUnavailableView {
                        Label("Data unavailable", systemImage: "lock")
                    } description: {
                        Text("Unlock your phone and retry to open your saved transactions.")
                    } actions: {
                        Button("Try again") { book.load() }
                    }
                } else {
                    TabView(selection: $book.tab) {
                        Dashboard().tabItem { Label("Spending", systemImage: "chart.pie.fill") }.tag(0)
                        Activity().tabItem { Label("Activity", systemImage: "list.bullet") }.tag(1)
                        RecurringView().tabItem { Label("Recurring", systemImage: "repeat.circle.fill") }.tag(3)
                        SourcesView().tabItem { Label("Data", systemImage: "building.columns.fill") }.tag(2)
                    }
                    .allowsHitTesting(sharedBills.stage == nil)
                    .accessibilityHidden(sharedBills.stage != nil)
                    if sharedBills.stage != nil {
                        SharedBillScreen(inbox: sharedBills)
                    }
                }
                if phase != .active {
                    Color.canvas.ignoresSafeArea()
                    Label("Forbrug", systemImage: "chart.pie.fill").font(.title.bold()).foregroundStyle(Color.pine)
                }
            }
            .environmentObject(book)
            .environmentObject(privacy)
            .tint(Color.pine)
            .onOpenURL { url in sharedBills.receive(url) }
            .onChange(of: phase, initial: true) { _, value in
                privacy.phase(value)
                if value == .active {
                    Task { await book.refreshIfNeeded() }
                } else if value == .background { book.scheduleRefresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                if phase == .active { Task { await book.refreshIfNeeded() } }
            }
            .alert("Forbrug", isPresented: Binding(get: { book.issue != nil }, set: { if !$0 { book.issue = nil } })) {
                Button("OK") { book.issue = nil }
            } message: { Text(book.issue ?? "") }
        }
    }
}

extension Color {
    static let canvas = Color(uiColor: UIColor { style in
        style.userInterfaceStyle == .dark ? UIColor(red: 0.06, green: 0.10, blue: 0.10, alpha: 1) :
            UIColor(red: 0.965, green: 0.966, blue: 0.94, alpha: 1)
    })
    static let panel = Color(uiColor: .secondarySystemGroupedBackground)
    static let pine = Color(uiColor: UIColor { style in
        style.userInterfaceStyle == .dark ? UIColor(red: 0.47, green: 0.89, blue: 0.75, alpha: 1) :
            UIColor(red: 0.04, green: 0.35, blue: 0.29, alpha: 1)
    })
}

extension Category {
    var art: (symbol: String, color: Color) {
        switch self {
        case .groceries: return ("basket.fill", Color(red: 0.33, green: 0.70, blue: 0.52))
        case .dining: return ("fork.knife", Color(red: 0.96, green: 0.49, blue: 0.32))
        case .housing: return ("house.fill", Color(red: 0.07, green: 0.43, blue: 0.39))
        case .travel: return ("tram.fill", Color(red: 0.26, green: 0.54, blue: 0.84))
        case .shopping: return ("bag.fill", Color(red: 0.61, green: 0.49, blue: 0.86))
        case .clothes: return ("tshirt.fill", Color(red: 0.72, green: 0.42, blue: 0.30))
        case .electronics: return ("desktopcomputer", Color(red: 0.13, green: 0.52, blue: 0.69))
        case .pets: return ("pawprint.fill", Color(red: 0.64, green: 0.49, blue: 0.17))
        case .insurance: return ("shield.fill", Color(red: 0.33, green: 0.39, blue: 0.72))
        case .services: return ("repeat", Color(red: 0.85, green: 0.38, blue: 0.57))
        case .bills: return ("bolt.fill", .indigo)
        case .leisure: return ("gamecontroller.fill", .pink)
        case .care: return ("cross.case.fill", .red)
        case .holidays: return ("airplane", .cyan)
        case .cash: return ("banknote.fill", .brown)
        case .other: return ("ellipsis", .gray)
        case .review: return ("questionmark", Color(red: 0.92, green: 0.65, blue: 0.11))
        case .transfer: return ("arrow.left.arrow.right", .secondary)
        case .credit: return ("arrow.down.left", .pine)
        }
    }
}

struct Badge: View {
    let group: Category
    var body: some View {
        Image(systemName: group.art.symbol)
            .font(.subheadline.bold()).foregroundStyle(group.art.color)
            .frame(width: 38, height: 38)
            .background(group.art.color.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
    }
}

struct MonthPicker: View {
    @EnvironmentObject private var book: Book
    var body: some View {
        let months = book.ledger.months
        let current = months.firstIndex(of: book.month) ?? 0
        HStack {
            Button {
                if current + 1 < months.count { book.month = months[current + 1] }
            } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
            .accessibilityLabel("Earlier month with transactions").disabled(current + 1 >= months.count)
            Spacer()
            Menu {
                ForEach(months, id: \.self) { month in
                    Button(Days.label(month)) { book.month = month }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(Days.label(book.month)).font(.headline)
                    Image(systemName: "chevron.down").font(.caption.bold())
                }.foregroundStyle(.primary)
            }
            Spacer()
            Button {
                if current > 0 { book.month = months[current - 1] }
            } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
            .accessibilityLabel("Later month with transactions").disabled(current == 0)
        }
    }
}

private struct SpendingRing: View {
    let summary: Breakdown
    var body: some View {
        ZStack {
            Chart(summary.slices) { slice in
                SectorMark(angle: .value("Øre", slice.amount), innerRadius: .ratio(0.81), angularInset: 1.3)
                    .cornerRadius(5).foregroundStyle(slice.group.art.color)
            }
            .chartLegend(.hidden)
            .frame(width: 242, height: 242)
            .accessibilityHidden(true)
            VStack(spacing: 5) {
                Text("Spent").font(.subheadline).foregroundStyle(.secondary)
                Text(DKK.format(summary.total))
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.46)
                Text("\(summary.count) payments").font(.caption).foregroundStyle(.secondary)
            }
            .frame(width: 174)
            .accessibilityElement(children: .combine)
        }
    }
}

struct Dashboard: View {
    @EnvironmentObject private var privacy: Privacy
    @EnvironmentObject private var book: Book
    var body: some View {
        let summary = book.ledger.summary(month: book.month)
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if book.ledger.rows.isEmpty {
                        ContentUnavailableView {
                            Label("No transactions yet", systemImage: "tray")
                        } description: {
                            Text("Connect your bank or choose a DKK statement to get started.")
                        } actions: { Button("Open data sources") { book.tab = 2 }.buttonStyle(.borderedProminent) }
                    } else {
                        MonthPicker()
                        if summary.total > 0 {
                            SpendingRing(summary: summary)
                            ReviewLink()
                            overviewLinks
                            HStack {
                                Text("Categories").font(.title3.bold())
                                Spacer()
                                Button("View all") { book.tab = 1 }.font(.subheadline.weight(.medium))
                            }.padding(.top, 6)
                            VStack(spacing: 0) {
                                ForEach(summary.slices) { slice in
                                    NavigationLink {
                                        Activity(filter: slice.group, month: book.month)
                                    } label: {
                                        HStack(spacing: 12) {
                                            Badge(group: slice.group)
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(slice.group.rawValue).font(.body.weight(.medium))
                                                let percent = Double(slice.amount) / Double(summary.total)
                                                Text(percent.formatted(.percent.precision(.fractionLength(1))))
                                                    .font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 4)
                                            Text(DKK.format(slice.amount)).font(.subheadline.bold())
                                                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                                            Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                                        }.padding(.vertical, 12).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    if slice.id != summary.slices.last?.id { Divider().padding(.leading, 50) }
                                }
                            }.padding(.horizontal, 15).background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
                        } else {
                            Text("No spending this month").font(.title3.bold()).padding(.vertical, 30)
                            ReviewLink()
                            overviewLinks
                        }
                        VStack(spacing: 10) {
                            LabeledContent("Money in", value: DKK.format(summary.credits))
                            LabeledContent("Transfers out", value: DKK.format(summary.transfers))
                        }.font(.subheadline).padding(.horizontal, 6)
                        Text("Spending includes payments awaiting review. Incoming money, including refunds, and marked transfers are shown separately.")
                            .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                        if book.source == .sample {
                            Button("Use my transactions") { book.tab = 2 }.buttonStyle(.borderedProminent)
                        }
                    }
                }.padding(.horizontal, 20).padding(.bottom, 28)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle("Spending")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { privacy.hide() } label: { Label("Hide spending", systemImage: "eye.slash") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { book.tab = 2 } label: {
                        Label(book.source == .sample ? "Example data" : book.source.rawValue,
                              systemImage: book.source == .bank ? "building.columns.fill" : "square.and.arrow.down")
                            .font(.subheadline.weight(.semibold)).labelStyle(.titleAndIcon)
                    }
                }
            }
        }.id(book.source)
    }

    private var overviewLinks: some View {
        VStack(spacing: 0) {
            NavigationLink { InsightsView() } label: {
                Label("Where did my money go?", systemImage: "chart.bar.xaxis")
                    .font(.subheadline.bold())
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(.vertical, 15)
            Divider()
            Button { book.tab = 3 } label: { RecurringSummary() }.padding(.vertical, 12)
            Divider()
            NavigationLink { FinancesView() } label: {
                Label("Payday to payday", systemImage: "calendar.badge.clock").font(.subheadline.bold())
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.padding(.vertical, 14)
            if !book.ledger.customLabels.isEmpty {
                Divider()
                NavigationLink { PersonalLabels() } label: {
                    Label("My labels", systemImage: "tag").font(.subheadline.bold())
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }.padding(.vertical, 14)
            }
        }.buttonStyle(.plain)
            .padding(.horizontal, 16).background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
    }
}
