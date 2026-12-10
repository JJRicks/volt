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
    /// StatsScreen.pinned: a reading Hub search opened. Readings shows that row alone, with its name in the field, until
    /// the owner types there; nothing about it is saved, so the owner's own search (stats_query) stays as it was.
    @Published var pinned: String?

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

    // MARK: MainActivity's Live Stats return (#743 r2 F04)

    /// Data shows again (opened, or Volt back in front over it): ten seconds away, another boot, or a fresh start
    /// opens it on Overview (expireStatsSection(true)); the away clock stops (markStatsActive).
    func returned(nowMs: Int64 = DataChoices.nowMs(), boot: Int = DataChoices.bootID) {
        DataChoices.expireSection(settings, retainActive: true, nowMs: nowMs, boot: boot)
        DataChoices.markActive(settings)
        // The stored section, which an expiry over Data & history may have reset (#779 r1 F07).
        let stored = StatsKeys.validSection(prefs.get(PrefsRegistry.App.statsSection))
        if section != stored { section = stored }
    }

    /// The elapsed clock, deep sleep included (Android's elapsedRealtime; CLOCK_MONOTONIC counts sleep on Darwin).
    static func nowMs() -> Int64 { Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1_000_000) }

    /// This boot (Android's boot count): the boot time, in seconds.
    static let bootID: Int = {
        var time = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0 else { return -1 }
        return Int(time.tv_sec)
    }()

    /// expireStatsSection: Overview again, and the away clock cleared, when StatsSectionReturn says the absence was too
    /// long, and Data's scroll back to its top (scrollPositions.put(DATA, 0), resetScroll: PageTop). retainActive false is
    /// a fresh start of Volt (AppModel's launch). True when the section changed.
    @discardableResult
    static func expireSection(_ settings: UserDefaults, retainActive: Bool, nowMs: Int64 = nowMs(), boot: Int = bootID) -> Bool {
        let p = Prefs(UserDefaultsPrefStorage(settings))
        let away = p.get(PrefsRegistry.App.statsAwayElapsed) ?? -1
        let awayBoot = p.get(PrefsRegistry.App.statsAwayBoot) ?? -1
        guard StatsSectionReturn.expired(awayAtMs: away, awayBoot: awayBoot, nowMs: nowMs, boot: boot, retainActive: retainActive) else { return false }
        let changed = StatsKeys.validSection(p.get(PrefsRegistry.App.statsSection)) != StatsKeys.overview
        _ = p.set(PrefsRegistry.App.statsSection, StatsKeys.overview)
        markActive(settings)
        PageTop.ask(HubPages.data)
        return changed
    }

    /// markStatsAway: Data left (another subject's page, or Volt out of sight over it); the first leave starts the clock.
    static func markAway(_ settings: UserDefaults, nowMs: Int64 = nowMs(), boot: Int = bootID) {
        let p = Prefs(UserDefaultsPrefStorage(settings))
        if (p.get(PrefsRegistry.App.statsAwayElapsed) ?? -1) >= 0 { return }
        _ = p.set(PrefsRegistry.App.statsAwayElapsed, nowMs)
        _ = p.set(PrefsRegistry.App.statsAwayBoot, boot)
    }

    /// markStatsActive.
    static func markActive(_ settings: UserDefaults) {
        let p = Prefs(UserDefaultsPrefStorage(settings))
        _ = p.remove(PrefsRegistry.App.statsAwayElapsed)
        _ = p.remove(PrefsRegistry.App.statsAwayBoot)
    }
}

/// MainActivity's Live Stats clock on a page of Data's (Data, Data & history): leaving for a page outside Data, or Volt
/// going out of sight over it, starts the clock (markStatsAway, leaving()); Volt back in front over it judges the
/// absence (expireStatsSection(true), markStatsActive). `back` is Data's own return (DataChoices.returned).
private struct DataAwayClock: ViewModifier {
    let settings: UserDefaults
    let back: () -> Void
    @EnvironmentObject private var router: Router
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onDisappear { if !inData { DataChoices.markAway(settings) } }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { DataChoices.markAway(settings) } else if phase == .active { back() }
            }
    }

    /// The page shown is one of Data's (MainActivity.inData: its subject is Data).
    private var inData: Bool { router.path.last.map { HubPages.subjectOf($0.page) == HubPages.data } ?? false }
}

extension View {
    func dataAwayClock(_ settings: UserDefaults, back: @escaping () -> Void) -> some View {
        modifier(DataAwayClock(settings: settings, back: back))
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
                                        wallNow: seen, lastSeenWallMs: seen, keptWallMs: c.keptWallMs,
                                        keptWallByKey: c.keptWallByKey)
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
        DataPageBody(choices: choices, connection: model.connection, events: model.activity.events.lines, storedSize: storedSize,
                     exitSimulation: { model.exitSimulation(); router.path = [] })
            .onAppear {
                refreshSize(); choices.returned()
                // A reading search opened: Readings with that row alone (StatsScreen.pinned).
                if let key = SearchLanding.shared.takeReading() { choices.section = StatsKeys.sections[1]; choices.pinned = key }
            }
            .onReceive(tick) { _ in refreshSize() }
            // MainActivity.leaving: a page of Data's own (Data & history) keeps the clock off; any other starts it.
            .dataAwayClock(model.settings) { choices.returned() }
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
    /// The app's event list (AppModel.activity), for Diagnostics with no connection.
    let events: [String]
    let storedSize: String?
    let exitSimulation: () -> Void

    var body: some View {
        // Live Stats' title with its live dot stays fixed above the page, as Android's header keeps it (addPageTitle).
        VoltPage(title: "", page: HubPages.data, titleView: AnyView(title)) {
            DataSectionTabs(selection: $choices.section)
                .padding(.top, 2).padding(.bottom, 2)
            // StatsScreen.showSection (Motion.takeTurns, D22): a new tab's section crossfades with the old one in place,
            // no slide: the old fades out over EXIT_MS while the new fades in over CHANGE_MS; at once with Reduce Motion.
            ZStack(alignment: .top) {
                section
                    .id(choices.section)
                    .voltRevealed()
            }
            .voltReveals(choices.section)
            // Under every section: Data's link to Data & history, with the stored history's size (StatsScreen).
            SettingsGroup {
                SettingsLinkRow(title: L.dataStorageTitle, value: storedSize, route: .dataStorage)
            }
            .padding(.top, 6)
        }
        .navigationTitle("")
    }

    @ViewBuilder private var title: some View {
        if let connection { DataTitle(connection: connection) } else { DataTitleText(live: false) }
    }

    @ViewBuilder private var section: some View {
        switch choices.section {
        case "Readings":
            if let connection { ReadingsSection(connection: connection, choices: choices) } else { NoReadings() }
        case "Charts":
            DataChartsSection(connection: connection, choices: choices)
        case "Diagnostics":
            if let connection { DiagnosticsSection(connection: connection, choices: choices) } else {
                // No connection: the app's recent events still show (StatsScreen.refreshEvents reads BleController's).
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    NoReadings()
                    VoltSectionLabel(text: L.statsDiagnosticsEvents)
                    DiagnosticsEventsCard(lines: events)
                }
            }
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

/// StatsScreen's SegmentedSelector (useCompactPadding, setWrapChoices, setBalancedRows): the four sections in one
/// outlined strip, the chosen one red. Each name takes its own width (13 pt bold, 4 points either side) and the row's
/// spare room is shared out equally, so the four keep one row wherever their words fit (G12); when they don't, balanced
/// rows of two, then one per row, of equal widths (never a name cut).
struct DataSectionTabs: View {
    @Binding var selection: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// SegmentedSelector's choice: ui.text(label, 13, true).
    static let font = VoltTypeSpec(.bold, 13, .subheadline)
    /// useCompactPadding: 4 dp either side (the selector's own 12 dp otherwise).
    static let padding: CGFloat = 4

    var body: some View {
        ViewThatFits(in: .horizontal) {
            strip(rows: [StatsKeys.sections], single: true)
            strip(rows: [Array(StatsKeys.sections.prefix(2)), Array(StatsKeys.sections.suffix(2))], single: false)
            strip(rows: StatsKeys.sections.map { [$0] }, single: false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L.statsSections)
    }

    private func strip(rows: [[String]], single: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                SelectorRowLayout(natural: single) {
                    ForEach(row, id: \.self) { tab($0) }
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
    }

    private func tab(_ id: String) -> some View {
        let chosen = id == selection
        return Button { VoltMotion.animate(reduce: reduceMotion, .easeInOut(duration: 0.18)) { selection = id } } label: {
            Text(L.statsTab(id))
                .font(Self.font.font)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(chosen ? Color.white : VoltPalette.text)
                .padding(.horizontal, Self.padding)
                // setMinWidth / setMinHeight 48 dp.
                .frame(minWidth: 48, maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(chosen ? VoltPalette.accent : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("live-stats-section-" + id)
    }
}

/// SegmentedSelector.Track's row: in one row (natural) each choice its own width plus an equal share of the spare room;
/// in wrapped rows, equal widths. Its ideal width is what that placement needs, so ViewThatFits picks the strip exactly:
/// the one row while the natural widths together fit; a wrapped row while its widest choice fits its equal share
/// (SelectorWrap.balancedColumns: two rows of two only where the widest name fits half the room, else one per row).
struct SelectorRowLayout: Layout {
    let natural: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let width = proposal.width ?? SelectorRowLayout.needed(ideal.map(\.width), natural: natural)
        let height = ideal.map(\.height).max() ?? 0
        return CGSize(width: width, height: height)
    }

    /// The room a row needs: natural, the choices' widths together; wrapped, its widest choice in each equal cell.
    static func needed(_ ideal: [CGFloat], natural: Bool) -> CGFloat {
        if natural { return ideal.reduce(0, +) }
        let widest: CGFloat = ideal.max() ?? 0
        return widest * CGFloat(ideal.count)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = SelectorRowLayout.widths(subviews.map { $0.sizeThatFits(.unspecified).width }, room: bounds.width, natural: natural)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: widths[index], height: bounds.height))
            x += widths[index]
        }
    }

    /// Each choice's width: natural, its own width and an equal share of what's left (Track.onMeasure's single row:
    /// natural + extra / count); otherwise, or where the natural widths don't fit, the room shared equally.
    static func widths(_ ideal: [CGFloat], room: CGFloat, natural: Bool) -> [CGFloat] {
        let count = ideal.count
        guard count > 0 else { return [] }
        let total = ideal.reduce(0, +)
        if natural && total <= room {
            let extra = (room - total) / CGFloat(count)
            return ideal.map { $0 + extra }
        }
        return Array(repeating: room / CGFloat(count), count: count)
    }
}
