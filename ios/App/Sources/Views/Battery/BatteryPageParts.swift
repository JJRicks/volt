// Battery & charging's layout pieces (MainActivity.ControlsScreen over ControlsPages' battery spec): its rows have no
// icon tiles (SettingLine.bare), the battery alerts, Keep on while charging and Live charging sit inside the CHARGING
// card (one groupCard, a rule between rows), and Battery modes, Estimates & charger and Charge history & recordings are
// sub-pages behind link rows in the card under HISTORY. Estimates & charger is its own page here: the charger row and
// the schedule test, with the test's questions.

import SwiftUI
import VoltKit

// MARK: environment

private struct BareRowsKey: EnvironmentKey { static let defaultValue = false }
private struct InCardKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Rows drawn without their icon tile (ControlsPages.iconTiles is false only for Battery & charging).
    var voltBareRows: Bool {
        get { self[BareRowsKey.self] }
        set { self[BareRowsKey.self] = newValue }
    }
    /// A row group that would draw its own card is inside another card instead (the card draws the rules).
    var voltInCard: Bool {
        get { self[InCardKey.self] }
        set { self[InCardKey.self] = newValue }
    }
}

extension View {
    /// What a sheet opened from a Battery & charging row shows: its own rows keep their icon tiles.
    func voltPageRows() -> some View { environment(\.voltBareRows, false).environment(\.voltInCard, false) }
}

/// A row group's own card (Ui.groupCard: 12 dp sides, 2 dp above and below), or, inside another card, just its rows
/// (the card puts the rules between the pieces it shows).
struct BatteryCardPiece: ViewModifier {
    @Environment(\.voltInCard) private var inCard

    func body(content: Content) -> some View {
        if inCard {
            content
        } else {
            VoltCard(padding: 0) {
                content
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
            }
        }
    }
}

// MARK: link rows

/// ControlsScreen.linkRow: a sub-page's title and a chevron (its tile is "battery", or "chart" for Charge history; none
/// on Battery & charging), opening the page.
struct BatteryLinkRow: View {
    let page: String

    var body: some View {
        let title = HubPages.title(page) ?? page
        NavigationLink(value: Route(page)) {
            ScheduleRowLayout(symbol: page == HubPages.batteryHistory ? "chart.xyaxis.line" : "battery.100percent", title: title, muted: false) {
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(title)
        .accessibilityIdentifier("hub-link-" + page)
    }
}

/// ControlsPages.linkShown for Battery & charging's links: Battery modes while it has a row, Estimates & charger while
/// the charger row or the schedule test shows, Charge history & recordings always (no spec of its own).
enum BatteryLinks {
    static func shown(modes: Bool, estimates: Bool) -> [String] {
        var pages: [String] = []
        if modes { pages.append(HubPages.batteryModes) }
        if estimates { pages.append(HubPages.batteryEstimates) }
        pages.append(HubPages.batteryHistory)
        return pages
    }
}

// MARK: Estimates & charger

/// HubPages.BATTERY_ESTIMATES: ControlsScreen over its spec (the charger row, then the schedule test), under the Last
/// seen banner, then Usable ride energy's panel (UsableEnergyViews.swift).
struct BatteryEstimatesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VoltPage(title: HubPages.title(HubPages.batteryEstimates) ?? "", page: HubPages.batteryEstimates) {
            BatteryEstimatesContent(hub: model.chargeSchedule, connection: model.connection)
        }
        .navigationTitle("")
    }
}

private struct BatteryEstimatesContent: View {
    @ObservedObject var hub: ChargeScheduleHub
    let connection: ScooterConnection?
    @State private var asking: ScheduleTestAsk?
    @Environment(\.scenePhase) private var scenePhase
    @State private var onPage = false
    /// Counts up whenever the page stops being seen: a clear planned before that is dropped.
    @State private var seenRun = 0

    var body: some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            LastSeenBannerHost(page: HubPages.batteryEstimates)
            // ControlsScreen's "Limited controls on this model" banner (a model Volt can't identify yet), after its Last seen banner.
            if let connection { LimitedModelNotice(connection: connection) }
            if let connection { EuModelsNotice(connection: connection) }
            TestReviewBannerHost()
            if let message = hub.pageMessage { MessageCard(text: message) }
            if let connection {
                EstimatesCard(connection: connection, hub: hub, testTap: { asking = ScheduleTestAsk.tap(hub, connection) })
            }
            // Usable ride energy under the rows (UsableEnergyPanel), with or without a connection.
            UsableEnergyPanel().padding(.top, -VoltMetrics.cardGap)
        }
        .onAppear { onPage = true; hub.tick(); clearLater() }
        #if DEBUG
        .renderAsk("battery-test-intro", "battery-test-running", after: 5.5) { asking = ScheduleTestAsk.tap(hub, connection) }
        #endif
        .onDisappear { onPage = false; seenRun += 1 }
        // As Battery & charging's: the page's answer shows about four seconds once seen (Android's long toast).
        .onChange(of: hub.message) { _, _ in clearLater() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { clearLater() } else { seenRun += 1 } }
        .alert(asking == .intro ? L.testTitle : L.testingTitle,
               isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { ask in
            if ask == .intro {
                Button(L.startTest) { if let refused = hub.startTest() { hub.message = ChargeScheduleText.shown(refused) } }
                Button(L.cancel, role: .cancel) {}
            } else {
                Button(L.keepTesting, role: .cancel) {}
                Button(L.cancelTest, role: .destructive) { hub.cancelTest() }
            }
        } message: { ask in
            Text(ask == .intro ? L.testIntro : L.testBody(L.clock(hub.view?.testStartWallMs ?? 0, zone: hub.zone())))
        }
        // The test's result, while this page is the one seen (Battery & charging shows it otherwise).
        .alert(hub.testDialog?.title ?? "", isPresented: Binding(get: { onPage && hub.testDialog != nil }, set: { if !$0 { hub.testDialogDone() } }),
               actions: { Button(L.ok, role: .cancel) { hub.testDialogDone() } },
               message: { Text(hub.testDialog?.text ?? "").onAppear { hub.testDialogShown() } })
    }

    private func clearLater() {
        guard onPage, scenePhase == .active, let shown = hub.pageMessage else { return }
        let run = seenRun
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if run == seenRun, onPage, scenePhase == .active, hub.message == shown { hub.message = nil }
        }
    }
}

private struct EstimatesCard: View {
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var hub: ChargeScheduleHub
    let testTap: () -> Void

    var body: some View {
        let charger = ChargerRow.offered(connection)
        if charger || hub.testOffered {
            VoltCard(padding: 0) {
                VStack(spacing: 0) {
                    if charger { ChargerRow(connection: connection).searchAnchor(HubSearchTables.rowCharger) }
                    if charger && hub.testOffered { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                    if hub.testOffered { TestRow(hub: hub, tap: testTap).searchAnchor(HubSearchTables.rowScheduleTest) }
                }
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
            }
        }
    }
}

/// The schedule test's two questions (MainActivity's test dialogs): Start test, or Keep testing / Cancel test.
enum ScheduleTestAsk: Identifiable {
    case intro, testing
    var id: Int { self == .intro ? 0 : 1 }

    /// MainActivity's test row tap: a running test asks Keep or Cancel (or says its phase), a blocked one says why, else
    /// the intro asks to start. Nil when the page's message answers instead.
    static func tap(_ hub: ChargeScheduleHub, _ connection: ScooterConnection?) -> ScheduleTestAsk? {
        guard connection != nil, let v = hub.view else { hub.message = L.scheduleConnectTheScooter; return nil }
        if hub.controller.testing() {
            if let phase = v.testPhase, phase != .ending { return .testing }
            if let phase = v.testPhase { hub.message = L.testStatus(phase, leftMs: v.testStartWallMs - hub.nowWall()) }
            return nil
        }
        if let blocked = v.testBlockedReason { hub.message = ChargeScheduleText.shown(blocked); return nil }
        return .intro
    }
}
