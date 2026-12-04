// Data (Android's StatsScreen on a phone): the title with its live dot (LiveStatsTitle), the section tabs (Overview,
// Readings, Charts, Diagnostics; the choice kept under stats_section), the chosen section, and Data & history's row with
// the stored history's size under every section (refreshed at most once a minute while the page shows).
import SwiftUI
import VoltKit

/// The page's stored choices, under Android's names (StatsScreen, StatsCharts): the section, favourite readings and
/// charts with their shared order, the chart window and searches, and each group's open state.
final class DataChoices: ObservableObject {
    let settings: UserDefaults
    private var prefs: Prefs { Prefs(UserDefaultsPrefStorage(settings)) }
    @Published var section: String { didSet { if section != oldValue { _ = prefs.set(PrefsRegistry.App.statsSection, section) } } }
    @Published private(set) var favourites: Set<String>
    @Published private(set) var chartFavourites: Set<String>
    @Published private(set) var orderText: String
    @Published var window: Int { didSet { if window != oldValue { _ = prefs.set(PrefsRegistry.App.statsChartWindow, window) } } }
    @Published var chartQuery: String { didSet { if chartQuery != oldValue { _ = prefs.set(PrefsRegistry.App.statsChartQuery, chartQuery) } } }
    @Published var query: String { didSet { if query != oldValue { _ = prefs.set(PrefsRegistry.App.statsQuery, query) } } }
    @Published private(set) var openGroups: Set<String> = []

    init(settings: UserDefaults) {
        self.settings = settings
        let p = Prefs(UserDefaultsPrefStorage(settings))
        section = StatsKeys.validSection(p.get(PrefsRegistry.App.statsSection))
        favourites = p.get(PrefsRegistry.App.statsFavourites) ?? []
        chartFavourites = p.get(PrefsRegistry.App.statsChartFavourites) ?? []
        orderText = p.get(PrefsRegistry.App.statsFavouriteOrder) ?? ""
        window = StatsChartRules.windowIndex(p.get(PrefsRegistry.App.statsChartWindow) ?? 0)
        chartQuery = p.get(PrefsRegistry.App.statsChartQuery) ?? ""
        query = p.get(PrefsRegistry.App.statsQuery) ?? ""
        var open = Set<String>()
        for group in DashboardReadings.groupOrder {
            if let pref = PrefsRegistry.App.statsGroup(group), p.get(pref) == true { open.insert("r:" + group) }
            if let pref = PrefsRegistry.App.statsChartGroup(group), p.get(pref) == true { open.insert("c:" + group) }
        }
        openGroups = open
    }

    /// StatsScreen.favouriteOrder over the catalogue's keys.
    func order(_ catalog: [String]) -> [String] {
        StatsFavouriteOrder.resolve(orderText, readings: favourites, charts: chartFavourites, catalog: catalog)
    }

    func saveOrder(_ order: [String]) {
        orderText = StatsFavouriteOrder.encode(order)
        _ = prefs.set(PrefsRegistry.App.statsFavouriteOrder, orderText)
    }

    /// StatsScreen.toggleFavourite: the star, then the order saved as it now resolves.
    func toggleFavourite(_ key: String, catalog: [String]) {
        if favourites.remove(key) == nil { favourites.insert(key) }
        _ = prefs.set(PrefsRegistry.App.statsFavourites, favourites)
        saveOrder(order(catalog))
    }

    /// StatsScreen.toggleChartFavourite.
    func toggleChartFavourite(_ key: String, catalog: [String]) {
        if chartFavourites.remove(key) == nil { chartFavourites.insert(key) }
        _ = prefs.set(PrefsRegistry.App.statsChartFavourites, chartFavourites)
        saveOrder(order(catalog))
    }

    /// A Readings group ("r:") or Charts group ("c:") open; saved under stats_group_ / stats_chart_group_.
    func isOpen(_ id: String) -> Bool { openGroups.contains(id) }
    func toggleOpen(_ id: String) {
        let open = !openGroups.contains(id)
        if open { openGroups.insert(id) } else { openGroups.remove(id) }
        let name = String(id.dropFirst(2))
        let family = id.hasPrefix("c:") ? PrefsRegistry.App.statsChartGroup : PrefsRegistry.App.statsGroup
        if let pref = family(name) { _ = prefs.set(pref, open) }
    }
}

/// What the Data tabs read from the connection: Android's displayReadings (every reading supplied, live by its own rule,
/// dated), in Telemetry's order.
struct DataReadings {
    let map: OrderedMap<HistoryReading>
    let simulating: Bool
    let linkUp: Bool
    let profile: String?

    init(_ c: ScooterConnection?) {
        guard let c else { map = OrderedMap(); simulating = false; linkUp = false; profile = nil; return }
        let metrics = c.readings.groups.flatMap(\.metrics)
        // Dated from the last report's own wall and session times, so a reading's time doesn't move between redraws.
        let seen = c.lastSeen.flatMap { DisplayTime.wallMs($0) } ?? 0
        map = StatsDisplayReadings.make(metrics: metrics, liveKeys: c.readings.liveKeys, sessionNowMs: c.lastSeenSessionMs,
                                        wallNow: seen, lastSeenWallMs: seen)
        simulating = c.isSimulated
        linkUp = c.phase == .ready
        profile = c.scooterID?.uuidString
    }

    subscript(key: String) -> HistoryReading? { map[key] }
    var keys: [String] { map.keys }
    var dictionary: [String: HistoryReading] { Dictionary(uniqueKeysWithValues: map.entries.map { ($0.key, $0.value) }) }
}

struct MoreReadingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @StateObject private var holder = ChoicesHolder()
    @State private var storedSize: String?
    @State private var sizeGate = HistoryRefreshGate(intervalMs: HistoryRefreshGate.linkMs)
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// The choices object, made once with the model's settings.
    final class ChoicesHolder: ObservableObject { var choices: DataChoices? }

    var body: some View {
        let choices = holder.choices ?? makeChoices()
        DataPageBody(choices: choices, connection: model.connection, storedSize: storedSize,
                     exitSimulation: { model.exitSimulation(); router.path = [] })
            .onAppear { refreshSize() }
            .onReceive(tick) { _ in refreshSize() }
    }

    private func makeChoices() -> DataChoices {
        let made = DataChoices(settings: model.settings)
        holder.choices = made
        return made
    }

    /// StatsScreen.refreshStoredSize: at most once a minute while the page shows.
    private func refreshSize() {
        guard sizeGate.ask(nowMs: Int64(ProcessInfo.processInfo.systemUptime * 1000)) else { return }
        model.history.storage { storage in
            sizeGate.answered()
            storedSize = storage.bytes > 0 ? DataStorageView.shownMib(storage.bytes) : nil
        }
    }
}

private struct DataPageBody: View {
    @ObservedObject var choices: DataChoices
    let connection: ScooterConnection?
    let storedSize: String?
    let exitSimulation: () -> Void

    var body: some View {
        VoltPage(title: "", page: HubPages.data) {
            if let connection { DataTitle(connection: connection) } else { DataTitleText(live: false) }
            if connection?.isSimulated == true { SimulationBanner(exit: exitSimulation) }
            DataSectionTabs(selection: $choices.section)
                .padding(.top, 2).padding(.bottom, 2)
            section
            // Under every section: Data's link to Data & history, with the stored history's size (StatsScreen).
            SettingsGroup {
                SettingsLinkRow(title: L.dataStorageTitle, value: storedSize, route: .dataStorage)
            }
            .padding(.top, 6)
        }
        .navigationTitle("")
    }

    @ViewBuilder private var section: some View {
        switch choices.section {
        case "Readings":
            if let connection { ReadingsSection(connection: connection, choices: choices) } else { NoReadings() }
        case "Charts":
            DataChartsSection(connection: connection, choices: choices)
        case "Diagnostics":
            if let connection { DiagnosticsSection(connection: connection, choices: choices) } else { NoReadings() }
        default:
            if let connection { OverviewSection(connection: connection, choices: choices) } else { NoReadings() }
        }
    }
}

private struct NoReadings: View {
    var body: some View {
        Text(L.noReadingsYet).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
    }
}

/// LiveStatsTitle: "Data" with its live dot (grey and still while not connected).
private struct DataTitle: View {
    @ObservedObject var connection: ScooterConnection
    var body: some View { DataTitleText(live: connection.phase == .ready) }
}

private struct DataTitleText: View {
    let live: Bool
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(HubPages.title(HubPages.data) ?? "")
                .font(VoltType.pageTitle.font)
                .foregroundStyle(live ? VoltPalette.text : VoltPalette.muted)
            Circle().fill(live ? VoltPalette.accent : VoltPalette.stale).frame(width: 9, height: 9).accessibilityHidden(true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(live ? L.statsLiveConnected : L.statsLiveDisconnected)
        .accessibilityAddTraits(.isHeader)
    }
}

/// StatsScreen's SegmentedSelector: the four sections in one outlined strip, the chosen one red; when the names don't
/// fit one row, balanced rows of two (never a name cut).
struct DataSectionTabs: View {
    @Binding var selection: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(rows: [StatsKeys.sections])
            strip(rows: [Array(StatsKeys.sections.prefix(2)), Array(StatsKeys.sections.suffix(2))])
            strip(rows: StatsKeys.sections.map { [$0] })
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.statsSections)
    }

    private func strip(rows: [[String]]) -> some View {
        VStack(spacing: 4) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(row, id: \.self) { tab($0) }
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
    }

    private func tab(_ id: String) -> some View {
        let chosen = id == selection
        return Button { withAnimation(.easeInOut(duration: 0.18)) { selection = id } } label: {
            Text(L.statsTab(id))
                .font(VoltType.button.font)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(chosen ? Color.white : VoltPalette.text)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(chosen ? VoltPalette.accent : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("live-stats-section-" + id)
    }
}
