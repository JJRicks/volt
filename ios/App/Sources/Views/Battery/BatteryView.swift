// Battery & charging (Android's HubPages.BATTERY: HubBatterySummary over ControlsScreen's battery spec), reached from
// Home. The summary card (level, range, health, pack temperature, charging, the bar with the limit tick), the "Last seen
// (disconnected)" banner with Connect while the scooter isn't connected, and the invite to record charges
// (ChargeInviteViews) until it's hidden or answered. Then ControlsPages.cards' order: the CHARGING card (the charge limit,
// Scheduled charging and its start time, Charge done by, the battery alerts, Keep on while charging, Live charging), the
// HISTORY card (ChargeHistoryViews), and Range estimate with the links to Battery modes, Estimates & charger and Charge
// history & recordings, pages of their own (BatteryPageParts). The schedule's rows are drawn from
// ChargeScheduleController's view, so a switch shows the controller's side, never a tap's guess. The page's rows have no
// icon tiles (ControlsPages.iconTiles). Not on iPhone yet, so not shown: the Usable ride energy row.

import SwiftUI
import VoltKit

struct BatteryView: View {
    /// The ControlPanel pages this page shows (the Controls page leaves them out).
    static let pages: Set<String> = [ControlsPages.battery, ControlsPages.batteryModes]

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.batteryTitle, page: HubPages.battery) {
            BatteryContent(hub: model.chargeSchedule, connection: model.connection,
                           backgroundConnection: model.backgroundConnection,
                           exitSimulation: { model.exitSimulation(); router.path = [] })
        }
        .navigationTitle("")
    }
}

private struct BatteryContent: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject var hub: ChargeScheduleHub
    let connection: ScooterConnection?
    let backgroundConnection: Bool
    let exitSimulation: () -> Void

    enum Ask: Identifiable {
        case measureOffer, measuring
        var id: Int { self == .measureOffer ? 0 : 1 }
    }
    @State private var asking: Ask?
    @State private var doneBySheet = false
    @State private var picking: TimePick?
    @Environment(\.scenePhase) private var scenePhase
    @State private var onPage = false
    /// Counts up whenever the page stops being seen: a clear planned before that is dropped.
    @State private var seenRun = 0

    var body: some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            if let connection { BatterySummaryCard(connection: connection) }
            // HubBatterySummary over ControlsScreen: its "Last seen (disconnected)" banner with Connect under the summary.
            LastSeenBannerHost(page: HubPages.battery)
            // Then ControlsScreen's "Limited controls on this model" banner (a model Volt can't identify yet), after its Last seen banner.
            if let connection { LimitedModelNotice(connection: connection) }
            if let connection { EuModelsNotice(connection: connection) }
            TestReviewBannerHost()
            if let message = hub.pageMessage { MessageCard(text: message) }
            if hub.measuring, let notices = hub.notices { NotificationsOffLine(notices: notices) }
            // The invite to record charges (ChargeInviteViews.swift): under the status banners, above CHARGING.
            // Charge history & recordings, as the sheet asked: a page of the stack, so the away rule counts it.
            ChargeInviteBanner { router.path.append($0.route) }
            VoltSectionLabel(text: L.batterySectionCharging)
            if let connection {
                PanelSections(connection: connection, hub: hub, schedule: { scheduleRows })
            } else {
                ChargingCard(limit: [], rest: [], connection: nil, scheduleShown: BatteryContent.scheduleShown(hub, nil),
                             alerts: model.chargeAlerts, keepOn: model.keepOn) { scheduleRows }
                BatteryHistory(model: model)
                groupCard {
                    RangeEstimateRow()
                    Rectangle().fill(VoltPalette.outline).frame(height: 1)
                    UsableEnergyRow()
                    BatteryLinkCardTail(links: BatteryLinks.shown(modes: false, estimates: false))
                }
            }
        }
        // Android's Battery & charging rows have no icon tiles (ControlsPages.iconTiles); sheets opened here keep theirs.
        .environment(\.voltBareRows, true)
        .onAppear {
            onPage = true
            hub.tick()
            // An answer that came while the page was away shows now, for the same while.
            clearLater()
            #if DEBUG
            if BatteryRenders.opensDoneBySheet { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { doneBySheet = true } }
            if BatteryRenders.offersMeasure { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { asking = .measureOffer } }
            #endif
        }
        .onDisappear { onPage = false; seenRun += 1 }
        // Android's long toast: about four seconds on screen, then gone (a newer answer replaces it). The four seconds
        // start when the page is seen with it: an answer that came while Volt was away waits for the owner's return.
        .onChange(of: hub.message) { _, _ in clearLater() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { clearLater() } else { seenRun += 1 } }
        // The finish time's picker opens from inside this sheet (one sheet at a time per view).
        .sheet(isPresented: $doneBySheet) { DoneBySheet(hub: hub, toggle: toggleDoneBy) }
        .sheet(item: $picking) { pick in TimePickerSheet(pick: pick, done: { picked(pick, $0, $1) }) }
        .alert(alertTitle, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking,
               actions: alertActions, message: { Text(alertMessage($0)) })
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

    // MARK: the schedule's rows

    /// The schedule's three rows show on a model that takes Charge done by, and with no scooter connected (scheduleRows'
    /// own condition, which the CHARGING card's rules follow).
    static func scheduleShown(_ hub: ChargeScheduleHub, _ connection: ScooterConnection?) -> Bool {
        hub.doneByOffered || connection?.session == nil
    }

    @ViewBuilder private var scheduleRows: some View {
        let v = hub.view
        if hub.doneByOffered || connection?.session == nil {
            ScheduleToggleRow(hub: hub, tap: toggleManual).searchAnchor("timed_charging")
            divider
            ScheduleRow(symbol: "calendar.badge.clock", title: L.chargeStartShort, value: startValue(v),
                        blocked: v == nil ? L.scheduleConnectYourScooter : v!.manualTimeBlockedReason.flatMap(ChargeScheduleText.shown),
                        busy: false, tap: pickStart)
                .searchAnchor("charge_start")
            divider
            ScheduleRow(symbol: "clock", title: L.doneBy, value: doneByValue(v), blocked: nil, busy: false,
                        tap: { if connection == nil { hub.message = L.scheduleSelectScooter } else { doneBySheet = true } })
                .searchAnchor(HubSearchTables.rowChargeDoneBy)
        }
    }

    private func startValue(_ v: ChargeScheduleController.View?) -> String {
        guard let v, v.manualStartWallMs > 0 else { return L.notScheduled }
        return L.clock(v.manualStartWallMs, zone: hub.zone())
    }

    private func doneByValue(_ v: ChargeScheduleController.View?) -> String {
        if hub.measuring { return L.measuringValue(hub.measureMinutes) }
        guard let v, v.doneByEnabled else { return L.off }
        return L.clock(ChargeScheduleHub.todayAt(v.doneByMinuteOfDay, zone: hub.zone()), zone: hub.zone())
    }

    private var divider: some View { Rectangle().fill(VoltPalette.outline).frame(height: 1) }

    // MARK: the taps (MainActivity's toggleManualCharge, showChargingTime, toggleChargeDoneBy, showChargeDoneTime)

    private func toggleManual() {
        guard connection != nil, let v = hub.view else { hub.message = L.scheduleConnectYourScooter; return }
        if let blocked = v.manualBlockedReason { hub.message = ChargeScheduleText.shown(blocked); return }
        hub.setManual(!v.manualEnabled)
    }

    private func pickStart() {
        guard connection != nil, let v = hub.view else { hub.message = L.scheduleConnectYourScooter; return }
        if let blocked = v.manualTimeBlockedReason { hub.message = ChargeScheduleText.shown(blocked); return }
        let whole = hub.context().wholeHours
        let at = v.manualStartWallMs > 0 ? v.manualStartWallMs : hub.nowWall()
        let minute = ChargeScheduleHub.minuteOfDay(at, zone: hub.zone())
        picking = TimePick(kind: .start, scope: hub.scope(), minute: whole ? minute / 60 * 60 : minute, wholeHours: whole,
                           title: whole ? L.nextStartHour : L.nextStart, zone: hub.zone())
    }

    private func toggleDoneBy() {
        guard connection != nil, let v = hub.view else { hub.message = L.connectChargerFirst; return }
        if hub.measuring { if hub.arming { hub.message = L.settingSchedule } else { doneBySheet = false; asking = .measuring }; return }
        if let blocked = doneByActionBlocked(v) { hub.message = blocked; return }
        let enable = !v.doneByEnabled
        if enable && hub.offerMeasure { doneBySheet = false; asking = .measureOffer; return }
        hub.setDoneBy(enable)
    }

    /// MainActivity.doneByActionBlocked: turning on asks the controller; turning off needs the scooter and no change in flight.
    private func doneByActionBlocked(_ v: ChargeScheduleController.View) -> String? {
        if !v.doneByEnabled { return ChargeScheduleText.shown(v.doneByBlockedReason) }
        if hub.liveSession() == nil { return L.scheduleConnectYourScooter }
        return v.busy ? L.scheduleWaitScooterChange : nil
    }

    private func picked(_ pick: TimePick, _ hour: Int, _ minute: Int) {
        picking = nil
        hub.picked(pick, hour: hour, minute: minute)
    }

    // MARK: dialogs

    private var alertTitle: String {
        switch asking {
        case .measureOffer: return L.measureTitle
        case .measuring: return L.measuringTitle
        case nil: return ""
        }
    }

    private func alertMessage(_ ask: Ask) -> String {
        switch ask {
        case .measureOffer: return backgroundConnection ? L.measureBody : L.measureBodyForeground
        case .measuring: return L.measuringBody(hub.measureMinutes)
        }
    }

    @ViewBuilder private func alertActions(_ ask: Ask) -> some View {
        switch ask {
        case .measureOffer:
            Button(L.measureFirst) {
                // Conditions can change while the dialog is open; never leave the request unanswered.
                // Choosing Measure first is the rider's tap that asks for notifications (once ever): its result is a notice
                // out of sight. Measuring runs whatever the answer; the result also shows on this page.
                hub.notices?.askFromTap()
                if hub.startMeasuring() { hub.message = L.measuringToast(hub.measureMinutes) } else { hub.setDoneBy(true) }
            }
            Button(L.scheduleNow) { hub.setDoneBy(true) }
            Button(L.cancel, role: .cancel) {}
        case .measuring:
            Button(L.keepMeasuring, role: .cancel) {}
            Button(L.scheduleNow) { hub.scheduleNow() }
            Button(L.stopMeasuring, role: .destructive) { hub.stopMeasuring() }
        }
    }
}

// MARK: the panel's battery rows around the schedule's

/// The open connection's Battery & charging rows in ControlsPages.cards' order: the CHARGING card (the charge limit, the
/// schedule's rows, the battery alerts, Keep on while charging, Live charging), the HISTORY card, then Range estimate
/// with the links to Battery modes and Estimates & charger (while they have rows) and Charge history & recordings.
private struct PanelSections<Schedule: View>: View {
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var hub: ChargeScheduleHub
    @ViewBuilder let schedule: Schedule
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    @EnvironmentObject private var model: AppModel

    var body: some View {
        let snapshot = connection.controls.shown(units: units)
        let battery = snapshot.sections.first { $0.page == ControlsPages.battery }?.rows ?? []
        let modes = snapshot.sections.first { $0.page == ControlsPages.batteryModes }?.rows ?? []
        // Range estimate isn't the scooter's range mode here: it's Volt's Range source choice, in the card under HISTORY.
        let limit = battery.filter { $0.key == "charge_limit" }
        let rest = battery.filter { $0.key != "charge_limit" && $0.key != "range_algorithm" && $0.kind != .topSpeed }
        ChargingCard(limit: limit, rest: rest, connection: connection, scheduleShown: BatteryContent.scheduleShown(hub, connection),
                     alerts: model.chargeAlerts, keepOn: model.keepOn) { schedule }
        // The Layout Plan's HISTORY card stands alone between the CHARGING rows and the rest.
        BatteryHistory(model: model)
        // ControlsPages' card under HISTORY: Range estimate, always shown (MainActivity.offered), opening the Range source
        // sheet; Usable ride energy; then the sub-pages' links.
        groupCard {
            RangeEstimateRow()
            // Usable ride energy (ControlsPages.USABLE_ENERGY), after Range estimate: it opens Estimates & charger.
            Rectangle().fill(VoltPalette.outline).frame(height: 1)
            UsableEnergyRow()
            BatteryLinkCardTail(links: BatteryLinks.shown(modes: !modes.isEmpty,
                                                          estimates: ChargerRow.offered(connection) || hub.testOffered))
        }
    }
}

/// The CHARGING card (ControlsPages' battery spec): the charge limit, the schedule's rows, any other battery rows, the
/// battery alerts, Keep on while charging glued under Low battery alert, then Live charging. A rule goes between the
/// pieces that show (ControlsScreen.place), never before the first.
struct ChargingCard<Schedule: View>: View {
    let limit: [ControlPanel.Row]
    let rest: [ControlPanel.Row]
    let connection: ScooterConnection?
    let scheduleShown: Bool
    @ObservedObject var alerts: ChargeAlertHub
    @ObservedObject var keepOn: KeepOnHub
    @ViewBuilder let schedule: Schedule

    enum Piece: Hashable { case row(String), schedule, alerts, keepOn, live }

    static func pieces(limit: [String], rest: [String], schedule: Bool, alerts: Bool, keepOn: Bool) -> [Piece] {
        limit.map(Piece.row) + (schedule ? [.schedule] : []) + rest.map(Piece.row)
            + (alerts ? [.alerts] : []) + (keepOn ? [.keepOn] : []) + [.live]
    }

    var body: some View {
        let rows = Dictionary((limit + rest).map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let pieces = Self.pieces(limit: limit.map(\.key), rest: rest.map(\.key), schedule: scheduleShown,
                                 alerts: alerts.offered, keepOn: keepOn.offered)
        groupCard {
            ForEach(Array(pieces.enumerated()), id: \.element) { index, piece in
                if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                switch piece {
                case .row(let key): if let row = rows[key], let connection { ControlRowView(row: row, connection: connection) }
                case .schedule: schedule
                case .alerts: ChargeAlertRows() // battery alerts (ChargeAlertViews.swift)
                case .keepOn: KeepOnRow() // keep on while charging (KeepOnViews.swift): models with a confirmed lock duration
                case .live: ChargeLiveRow() // Live charging (ChargeLiveViews.swift): every model
                }
            }
        }
        .environment(\.voltInCard, true)
    }
}

/// The links after Range estimate, each after a rule.
private struct BatteryLinkCardTail: View {
    let links: [String]
    var body: some View {
        ForEach(links, id: \.self) { page in
            Rectangle().fill(VoltPalette.outline).frame(height: 1)
            BatteryLinkRow(page: page)
        }
    }
}

/// Ui.groupCard: 12 dp sides, 2 dp above and below, a full-width rule between rows.
@ViewBuilder private func groupCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    VoltCard(padding: 0) {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
    }
}

/// HISTORY: the label and the card (MainActivity's HISTORY card on Battery & charging).
private struct BatteryHistory: View {
    let model: AppModel
    var body: some View {
        VoltSectionLabel(text: L.historyLabel)
        // The page it opens (Charge history & recordings) keeps its rows' icon tiles: Battery & charging's bare rows stop here.
        ChargeHistoryCardView(charges: model.charges, profile: model.activeScooter?.id.uuidString)
            .voltPageRows()
    }
}
