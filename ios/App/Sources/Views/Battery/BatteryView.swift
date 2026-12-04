// Battery & charging (Android's HubPages.BATTERY: HubBatterySummary over ControlsScreen's battery spec), reached from
// Home. The summary card (level, range, health, pack temperature, charging, the bar with the limit tick), then the
// CHARGING card: the charge limit, Scheduled charging and its start time, and Charge done by (one row; its sheet holds
// the switch and the finish time), each drawn from ChargeScheduleController's view, so a switch shows the controller's
// side, never a tap's guess. Battery modes and Estimates & charger follow as sections (one card per Android sub-page,
// as the Controls page does). The HISTORY card (ChargeHistoryViews) opens Charge history & recordings. Above CHARGING,
// the invite to record charges (ChargeInviteViews) until it's hidden or answered. Not on iPhone
// yet, so not shown: usable energy (work/ios-port/battery-page-STATE.md).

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
    @ObservedObject var hub: ChargeScheduleHub
    let connection: ScooterConnection?
    let backgroundConnection: Bool
    let exitSimulation: () -> Void

    enum Ask: Identifiable {
        case measureOffer, measuring, testIntro, testing
        var id: Int { switch self { case .measureOffer: 0; case .measuring: 1; case .testIntro: 2; case .testing: 3 } }
    }
    @State private var asking: Ask?
    @State private var doneBySheet = false
    /// Charge history & recordings, as the invite's sheet asked (at its Record this charge row or not).
    @State private var inviteOpens: ChargeInviteOpen?
    @State private var picking: TimePick?
    @Environment(\.scenePhase) private var scenePhase
    @State private var onPage = false
    /// Counts up whenever the page stops being seen: a clear planned before that is dropped.
    @State private var seenRun = 0

    var body: some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            if connection?.isSimulated == true { SimulationBanner(exit: exitSimulation) }
            if let connection {
                if connection.phase != .ready {
                    Text(ControlsText.controlsNotConnected)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                }
                BatterySummaryCard(connection: connection)
            }
            if let message = hub.pageMessage { MessageCard(text: message) }
            if hub.measuring, let notices = hub.notices { NotificationsOffLine(notices: notices) }
            // The invite to record charges (ChargeInviteViews.swift): under the status banners, above CHARGING.
            ChargeInviteBanner { inviteOpens = $0 }
            VoltSectionLabel(text: L.batterySectionCharging)
            if let connection {
                PanelSections(connection: connection, hub: hub, testTap: testTapped, schedule: { scheduleRows })
            } else {
                Text(ControlsText.controlsNotConnected)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                groupCard { scheduleRows }
                ChargeAlertRows() // battery alerts (ChargeAlertViews.swift): in CHARGING, as Android's Battery group has them
                KeepOnRow() // keep on while charging (KeepOnViews.swift): glued below the alerts, as Android's, above Live charging
                ChargeLiveRow() // Live charging (ChargeLiveViews.swift): every model, under the alerts, as Android's
                BatteryHistory(model: model)
                // ControlsPages' card under HISTORY: Range estimate, always shown (MainActivity.offered), opening the Range source sheet.
                groupCard { RangeEstimateRow() }
            }
        }
        .onAppear {
            onPage = true
            hub.tick()
            // An answer that came while the page was away shows now, for the same while.
            clearLater()
            #if DEBUG
            if BatteryRenders.opensDoneBySheet { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { doneBySheet = true } }
            #endif
        }
        .onDisappear { onPage = false; seenRun += 1 }
        // Android's long toast: about four seconds on screen, then gone (a newer answer replaces it). The four seconds
        // start when the page is seen with it: an answer that came while Volt was away waits for the owner's return.
        .onChange(of: hub.message) { _, _ in clearLater() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { clearLater() } else { seenRun += 1 } }
        // The finish time's picker opens from inside this sheet (one sheet at a time per view).
        .sheet(isPresented: $doneBySheet) { DoneBySheet(hub: hub, toggle: toggleDoneBy) }
        .navigationDestination(item: $inviteOpens) { ChargeHistoryPage(recordOnOpen: $0 == .record) }
        .sheet(item: $picking) { pick in TimePickerSheet(pick: pick, done: { picked(pick, $0, $1) }) }
        .alert(alertTitle, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking,
               actions: alertActions, message: { Text(alertMessage($0)) })
        .alert(hub.testDialog?.title ?? "", isPresented: Binding(get: { hub.testDialog != nil }, set: { if !$0 { hub.testDialogDone() } }),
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

    @ViewBuilder private var scheduleRows: some View {
        let v = hub.view
        if hub.doneByOffered || connection?.session == nil {
            ScheduleToggleRow(hub: hub, tap: toggleManual)
            divider
            ScheduleRow(symbol: "calendar.badge.clock", title: L.chargeStartShort, value: startValue(v),
                        blocked: v == nil ? L.scheduleConnectYourScooter : v!.manualTimeBlockedReason.flatMap(ChargeScheduleText.shown),
                        busy: false, tap: pickStart)
            divider
            ScheduleRow(symbol: "clock", title: L.doneBy, value: doneByValue(v), blocked: nil, busy: false,
                        tap: { if connection == nil { hub.message = L.scheduleSelectScooter } else { doneBySheet = true } })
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
        case .testIntro: return L.testTitle
        case .testing: return L.testingTitle
        case nil: return ""
        }
    }

    private func alertMessage(_ ask: Ask) -> String {
        switch ask {
        case .measureOffer: return backgroundConnection ? L.measureBody : L.measureBodyForeground
        case .measuring: return L.measuringBody(hub.measureMinutes)
        case .testIntro: return L.testIntro
        case .testing: return L.testBody(L.clock(hub.view?.testStartWallMs ?? 0, zone: hub.zone()))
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
        case .testIntro:
            Button(L.startTest) { if let refused = hub.startTest() { hub.message = ChargeScheduleText.shown(refused) } }
            Button(L.cancel, role: .cancel) {}
        case .testing:
            Button(L.keepTesting, role: .cancel) {}
            Button(L.cancelTest, role: .destructive) { hub.cancelTest() }
        }
    }

    private func testTapped() {
        guard connection != nil, let v = hub.view else { hub.message = L.scheduleConnectTheScooter; return }
        if hub.controller.testing() {
            if let phase = v.testPhase, phase != .ending { asking = .testing }
            else if let phase = v.testPhase { hub.message = L.testStatus(phase, leftMs: v.testStartWallMs - hub.nowWall()) }
            return
        }
        if let blocked = v.testBlockedReason { hub.message = ChargeScheduleText.shown(blocked); return }
        asking = .testIntro
    }
}

// MARK: the panel's battery rows around the schedule's

/// The open connection's battery pages from ControlPanel (Android's battery spec), with the schedule's rows after the
/// charge limit, then Battery modes, then Estimates & charger's schedule test (UT5 MAX).
private struct PanelSections<Schedule: View>: View {
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var hub: ChargeScheduleHub
    let testTap: () -> Void
    @ViewBuilder let schedule: Schedule
    @State private var asking: Caution?
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    struct Caution: Identifiable { let key: String; let value: Int; let words: String; var id: String { "\(key)=\(value)" } }
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let snapshot = connection.controls.shown(units: units)
        let battery = snapshot.sections.first { $0.page == ControlsPages.battery }?.rows ?? []
        let modes = snapshot.sections.first { $0.page == ControlsPages.batteryModes }?.rows ?? []
        // Range estimate isn't the scooter's range mode here: it's Volt's Range source choice, in the card under HISTORY.
        let limit = battery.filter { $0.key == "charge_limit" }
        let rest = battery.filter { $0.key != "charge_limit" && $0.key != "range_algorithm" && $0.kind != .topSpeed }
        groupCard {
            ForEach(limit) { row in ControlRowView(row: row, pick: pick); Rectangle().fill(VoltPalette.outline).frame(height: 1) }
            schedule
            ForEach(rest) { row in Rectangle().fill(VoltPalette.outline).frame(height: 1); ControlRowView(row: row, pick: pick) }
        }
        ChargeAlertRows() // battery alerts (ChargeAlertViews.swift): in CHARGING, as Android's Battery group has them
        KeepOnRow() // keep on while charging (KeepOnViews.swift): glued below the alerts, as Android's, above Live charging
        ChargeLiveRow() // Live charging (ChargeLiveViews.swift): every model, under the alerts, as Android's
        // The Layout Plan's HISTORY card stands alone between the CHARGING rows and the rest.
        BatteryHistory(model: model)
        // ControlsPages' card under HISTORY: Range estimate, always shown (MainActivity.offered), opening the Range source sheet.
        groupCard { RangeEstimateRow() }
        if !modes.isEmpty {
            VoltSectionLabel(text: L.batteryModesTitle)
            groupCard { rows(modes) }
        }
        let charger = ChargerRow.offered(connection)
        if hub.testOffered || charger {
            VoltSectionLabel(text: L.batteryEstimatesTitle)
            groupCard {
                if charger { ChargerRow(connection: connection) }
                if charger && hub.testOffered { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                if hub.testOffered { TestRow(hub: hub, tap: testTap) }
            }
        }
        Color.clear.frame(height: 0)
            .confirmationDialog(asking?.words ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { ask in
                Button(L.continueWord) { connection.change(ask.key, to: ask.value) }
                Button(L.cancel, role: .cancel) {}
            }
    }

    @ViewBuilder private func rows(_ list: [ControlPanel.Row]) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.id) { index, row in
            if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
            ControlRowView(row: row, pick: pick)
        }
    }

    private func pick(_ key: String, _ value: Int) {
        if let caution = connection.caution(key, value) { asking = Caution(key: key, value: value, words: caution); return }
        connection.change(key, to: value)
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
        ChargeHistoryCardView(charges: model.charges, profile: model.activeScooter?.id.uuidString)
    }
}
