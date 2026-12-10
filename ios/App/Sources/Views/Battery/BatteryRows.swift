// The Battery & charging page's pieces: the summary card, the schedule's rows (Android's ControlRow.refreshChargeSchedule
// and ChargeDoneRow), the Charge done by sheet, the time pickers and the answer line (Android's toast).

import SwiftUI
import UIKit
import VoltKit

// MARK: the summary (HubBatterySummary)

extension VoltType {
    /// HubBatterySummary's level: 48 sp bold, the percent sign at 0.44 of it (SIGN).
    static let summaryLevel = VoltTypeSpec(.bold, 48, .largeTitle)
    static let summaryLevelSign = VoltTypeSpec(.bold, (48 * 0.44).rounded(), .title)
    /// The range line and the right column: 14 sp regular, muted.
    static let summaryLine = VoltTypeSpec(.regular, 14, .subheadline)
}

struct BatterySummaryCard: View {
    @ObservedObject var connection: ScooterConnection
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The rider's units, converted as Home converts them (DashboardReadings.shown).
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault

    var body: some View {
        let r = BatterySummaryCard.shown(connection, units: units, temperature: temperature)
        if let level = r.batteryPercent {
            VoltCard {
                VStack(alignment: .leading, spacing: 12) {
                    if typeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 10) { figures(level, r); facts(r) }
                    } else {
                        HStack(alignment: .top, spacing: 12) { figures(level, r); Spacer(minLength: 8); facts(r) }
                    }
                    ChargeBar(level: Double(level), limit: limit.map(Double.init), live: r.batteryLive)
                }
            }
            .accessibilityElement(children: .combine)
            // A level kept from the last connection is said to be last known, as Home's battery card says it.
            .accessibilityValue(r.batteryLive ? "" : L.lastKnown)
        }
    }

    /// The charge limit the scooter reports, nil when unknown: the panel's charge limit row, in 1...100
    /// (an unset limit some models read as 0 is no limit, so the line says plain Charging).
    private var limit: Int? { BatterySummaryCard.limit(connection.controls) }

    /// The readings in the rider's units, as Home shows them.
    static func shown(_ c: ScooterConnection, units: String, temperature: String) -> DashboardReadings {
        c.readings.shown(units: units, temperature: temperature)
    }

    static func limit(_ controls: ControlPanel.Snapshot) -> Int? {
        guard let row = controls.sections.first(where: { $0.page == ControlsPages.battery })?.rows.first(where: { $0.key == "charge_limit" }),
              let value = row.current, value > 0, value <= 100, row.options.contains(where: { $0.value == value }) else { return nil }
        return value
    }

    private func figures(_ level: Int, _ r: DashboardReadings) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // The language's percent template says where the smaller sign sits (HubBatterySummary.large(Fmt.percent)):
            // "74%" in English, "%74" in Turkish (#1036 r1 F03).
            let parts = BatteryCellLook.percentParts(level)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                if !parts.before.isEmpty { Text(parts.before).font(VoltType.summaryLevelSign.font) }
                Text(parts.amount).font(VoltType.summaryLevel.font).monospacedDigit()
                if !parts.unit.isEmpty { Text(parts.unit).font(VoltType.summaryLevelSign.font) }
            }
            // A last-seen level is drawn muted (HubBatterySummary: soc.live ? text : muted).
            .foregroundStyle(r.batteryLive ? VoltPalette.text : VoltPalette.muted)
            // "about 40 mi left", the line Home's battery card draws, beside a live or a last-seen level alike
            // (HubBatterySummary.java:141-144: shown whenever there is a range).
            if let line = r.rangeLeftText {
                Text(line)
                    .font(VoltType.summaryLine.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func facts(_ r: DashboardReadings) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let health = health(r) { fact(L.healthCompact, BatterySummaryCard.percent(health)) }
            if r.temperature.live, let t = r.temperature.text { fact(L.packTemperatureCompact, t) }
            if r.batteryLive, let charging = r.charging {
                // The state line is muted like the rest of the column (HubBatterySummary.java:69).
                Text(BatterySummaryCard.stateLine(charging: charging, limit: limit))
                    .font(VoltType.summaryLine.font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
    }

    /// A level, health or charge target through the language's percent template (Fmt.percent): "97%", "%97" in
    /// Turkish, "97 %" in German (#1036 r1 F03).
    static func percent(_ n: Int) -> String { L.percentText(String(n)) }

    /// The state line: "Charging to 80%" with a known charge target, "Charging", or "Not charging".
    static func stateLine(charging: Bool, limit: Int?) -> String {
        charging ? (limit.map { L.batteryChargingTo(percent($0)) } ?? L.charging) : L.batteryNotCharging
    }

    /// "Health 97%": the name and the value both muted and regular, 5 dp apart (HubBatterySummary.fact, FACT_GAP_DP).
    private func fact(_ name: String, _ value: String) -> some View {
        HStack(spacing: 5) {
            Text(name).font(VoltType.summaryLine.font).foregroundStyle(VoltPalette.muted)
            Text(value).font(VoltType.summaryLine.font).foregroundStyle(VoltPalette.muted)
        }
    }

    /// HubSummaries.health: a live reported health in 1...100.
    private func health(_ r: DashboardReadings) -> Int? {
        guard r.liveKeys.contains("battery_health_percent") else { return nil }
        for group in r.groups {
            if let m = group.metrics.first(where: { $0.key == "battery_health_percent" }), let v = m.numericValue, v > 0, v <= 100 {
                return Int(v.rounded())
            }
        }
        return nil
    }
}

/// ChargeTrack: the level filled (grey when last seen), with a tick at a known charge limit.
private struct ChargeBar: View {
    let level: Double
    let limit: Double?
    let live: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.track)
                Capsule().fill(live ? VoltPalette.accent : VoltPalette.stale)
                    .frame(width: g.size.width * min(1, max(0, level / 100)))
                if let limit, limit > 0, limit < 100 {
                    Rectangle().fill(VoltPalette.text).frame(width: 2, height: VoltMetrics.batteryBar + 6)
                        .offset(x: g.size.width * limit / 100 - 1)
                }
            }
        }
        .frame(height: VoltMetrics.batteryBar)
        .accessibilityHidden(true)
    }
}

// MARK: the answer line

struct MessageCard: View {
    let text: String
    var body: some View {
        VoltCard(outlined: true) {
            Text(text)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityAddTraits(.updatesFrequently)
        .onAppear { UIAccessibility.post(notification: .announcement, argument: text) }
        .accessibilityIdentifier("battery-message")
    }
}

// MARK: rows

/// A row of the schedule (Ui.settingRow): the icon, the name, the value and a chevron; greyed while blocked, and a tap
/// on a blocked row says why (the tap's own action does).
struct ScheduleRow: View {
    let symbol: String
    let title: String
    let value: String
    let blocked: String?
    let busy: Bool
    /// The row's sub-line under its name (SettingLine.setSub), or nil.
    var sub: String? = nil
    let tap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: tap) {
            ScheduleRowLayout(symbol: symbol, title: title, muted: blocked != nil, sub: sub) {
                if busy { ProgressView().controlSize(.small) }
                Text(value)
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(blocked.map { L.labelValueDetail(title, value, $0) } ?? L.labelValue(title, value))
    }
}

/// Scheduled charging's switch: the controller's side (the asked side while its change runs, behind a spinner).
struct ScheduleToggleRow: View {
    @ObservedObject var hub: ChargeScheduleHub
    let tap: () -> Void

    var body: some View {
        let v = hub.view
        let blocked = v == nil ? L.scheduleConnectYourScooter : v!.manualBlockedReason.flatMap(ChargeScheduleText.shown)
        let busy = v?.busy == true
        let on = busy ? (v?.busyManualTarget ?? v?.manualEnabled ?? false) : (v?.manualEnabled ?? false)
        Button(action: tap) {
            ScheduleRowLayout(symbol: "clock.badge.checkmark", title: L.scheduledCharging, muted: blocked != nil && !busy) {
                if busy { ProgressView().controlSize(.small) }
                else {
                    Toggle(L.scheduledCharging, isOn: Binding(get: { on }, set: { _ in tap() }))
                        .labelsHidden()
                        .tint(VoltPalette.accent)
                        .disabled(blocked != nil)
                        .allowsHitTesting(blocked == nil)
                }
            }
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.scheduledCharging)
        .accessibilityValue(blocked.map { "\(on ? L.on : L.off), \($0)" } ?? (on ? L.on : L.off))
        .accessibilityAddTraits(.isButton)
        .sensoryFeedback(.selection, trigger: v?.manualEnabled)
    }
}

/// Test scheduled charging (UT5 MAX): the running test's phase, else the last test's result.
struct TestRow: View {
    @ObservedObject var hub: ChargeScheduleHub
    let tap: () -> Void

    var body: some View {
        let v = hub.view
        let value: String = {
            guard let v else { return "" }
            if let phase = v.testPhase { return L.testStatus(phase, leftMs: v.testStartWallMs - hub.nowWall()) }
            return L.lastTestLabel(v.lastTest) ?? ""
        }()
        let blocked = v?.testPhase == nil ? v?.testBlockedReason.flatMap(ChargeScheduleText.shown) : nil
        // ScheduleTestRow.refresh: a blocked test says why under its name while the scooter is connected.
        let ready = hub.connection?.phase == .ready
        ScheduleRow(symbol: "checkmark.seal", title: L.testRow, value: value, blocked: blocked,
                    busy: v?.testPhase != nil, sub: ready ? blocked : nil, tap: tap)
    }
}

/// Charger for estimates (MainActivity's chargerLine): the family estimates use and why; a tap opens the choice (Auto,
/// Stock, High-speed). Shown where the model's charging reference tells chargers apart (the UT5 MAX); a saved scooter
/// only can change it (the simulation's charger is its scene's).
struct ChargerRow: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @State private var choosing = false

    /// MainActivity's chargerLine: the family and its detail line. Locked only for a recording label the owner chose
    /// (chargerChoosable); an automatic recording's detected label reads as detected; "Auto ·" only under a saved Auto.
    static func shown(effective: ChargeSessionStore.Charger?, basis: ChargeEstimator.Basis, savedAuto: Bool,
                      locked: Bool) -> (value: String, sub: String?) {
        let family = effective == .highSpeed ? L.chargerHighSpeed : L.chargerStock
        let detected = basis == .detected || basis == .recording && !locked
        let value = effective == nil ? L.chargerAutomatic : detected && savedAuto ? L.chargerAutoFamily(family) : family
        let sub: String? = basis == .recording && locked ? L.chargerRecordingLabel : detected ? L.chargerDetected
            : locked ? L.chargerStopRecording : nil
        return (value, sub)
    }

    static func offered(_ c: ScooterConnection) -> Bool {
        guard let d = c.session?.descriptor else { return false }
        return ChargerDetection.supports(ModelRegistry.chargeReferenceProduct(d))
    }

    var body: some View {
        let chosen = connection.chosenCharger
        let now = connection.nowMs
        // The family estimates use (effectiveChargeCharger: a running recording's label first) and why.
        let effective = connection.chargeEstimator?.charger(now) ?? chosen
        let basis: ChargeEstimator.Basis = connection.chargeEstimator?.basis(now) ?? (chosen != nil ? .manual : .unknown)
        let locked = !model.charges.chargerChoosable(profile: connection.scooterID?.uuidString)
        let (value, sub) = Self.shown(effective: effective, basis: basis, savedAuto: chosen == nil, locked: locked)
        let editable = !connection.isSimulated && connection.scooterID != nil && !locked
        Button { if editable { choosing = true } } label: {
            // The detail line is the row's sub-line under its name (MainActivity.java:3542-3544, chargerLine.setSub).
            ScheduleRowLayout(symbol: "powerplug", title: L.chargerRow, muted: !editable, sub: sub) {
                Text(value).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.voltRow)
        // Locked or not the owner's to change: VoiceOver says the row is dimmed, as TalkBack does Android's (#780 r2).
        .disabled(!editable)
        .accessibilityLabel(L.labelValue(L.chargerRow, sub.map { value + ", " + $0 } ?? value))
        .sheet(isPresented: $choosing) { ChargerSheet(connection: connection) }
        // A recording the owner labels starting while the choice is open: it can't save, so it closes.
        .onChange(of: locked) { _, now in if now { choosing = false } }
    }
}

/// showChargerEstimateChoice: Android's sheet (sheetContent: the title, its intro and the round close), Auto, Stock or
/// High-speed on Volt's selector, and the note; as tall as what it holds. A pick saves and closes the sheet.
struct ChargerSheet: View {
    @ObservedObject var connection: ScooterConnection
    @Environment(\.dismiss) private var dismiss
    /// Set by the first pick: a second tap while the sheet goes saves nothing more.
    @State private var picked = false

    /// The selector's order (Auto, Stock, High-speed): nil is Auto.
    static let choices: [ChargeSessionStore.Charger?] = [nil, .stock, .highSpeed]

    var body: some View {
        let chosen = connection.chosenCharger
        VoltSheet(title: L.chargerRow) {
            VoltSheetNote(text: L.chargerIntro)
            VoltSegmentedChoices(title: L.chargerRow, labels: [L.chargerAuto, L.chargerStock, L.chargerHighSpeed],
                                 selected: Self.choices.firstIndex(of: chosen)) { i in
                // SegmentedSelector: the chosen choice again does nothing; a new one ticks, saves and closes.
                let charger = Self.choices[i]
                guard !picked, charger != chosen else { return }
                VoltHaptics.tick()
                picked = true
                connection.setChosenCharger(charger)
                dismiss()
            }
            .accessibilityIdentifier("estimate-charger-selector")
            // mainChargerNote: a caption 12 dp under the selector.
            Text(L.chargerNote).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
    }
}

struct ScheduleRowLayout<Trailing: View>: View {
    let symbol: String
    let title: String
    let muted: Bool
    /// SettingLine's sub-line under the name (12 sp muted, 3 dp under it), or nil.
    var sub: String? = nil
    @ViewBuilder let trailing: Trailing
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.voltBareRows) private var bare

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    name
                    HStack(spacing: 8) { trailing }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: VoltMetrics.rowIconGap) {
                    // Battery & charging's rows have no icon tile (SettingLine.bare): the name starts at the card's padding.
                    if !bare { VoltIconSquare(symbol: symbol) }
                    name
                    Spacer(minLength: 8)
                    trailing
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: VoltMetrics.rowMinHeight)
        .opacity(muted ? 0.5 : 1)
        .contentShape(Rectangle())
    }

    private var name: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(VoltType.rowTitle.font)
                .foregroundStyle(muted ? VoltPalette.muted : VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if let sub {
                Text(sub)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: Charge done by's sheet (its switch, "Enable", and its time, "Finish charging by")

struct DoneBySheet: View {
    @ObservedObject var hub: ChargeScheduleHub
    let toggle: () -> Void
    @State private var picking: TimePick?

    var body: some View {
        let v = hub.view
        let measuring = hub.measuring
        let on = v?.doneByEnabled ?? false
        let pending = (v?.busy ?? false) || measuring
        let clock = L.clock(ChargeScheduleHub.todayAt(v?.doneByMinuteOfDay ?? 8 * 60, zone: hub.zone()), zone: hub.zone())
        // MainActivity.showChargeDoneSheet: sheetContent's title and close, then one group card with the two rows.
        ControlSheetFrame(title: L.doneBy) {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                if let message = hub.pageMessage { MessageCard(text: message) }
                if measuring, let notices = hub.notices { NotificationsOffLine(notices: notices) }
                VoltCard(padding: 0) {
                    VStack(spacing: 0) {
                        Button(action: toggle) {
                            ScheduleRowLayout(symbol: "clock", title: L.doneByEnable, muted: false) {
                                if measuring { Text(L.measuringValue(hub.measureMinutes)).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted) }
                                if pending { ProgressView().controlSize(.small) }
                                else {
                                    Toggle(L.doneByEnable, isOn: Binding(get: { on }, set: { _ in toggle() })).labelsHidden().tint(VoltPalette.accent)
                                }
                            }
                        }
                        .buttonStyle(.voltRow)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(L.labelValue(L.doneBy, L.doneByEnable))
                        .accessibilityValue(measuring ? L.measuringValue(hub.measureMinutes) : on ? L.on : L.off)
                        .accessibilityAddTraits(.isButton)
                        Rectangle().fill(VoltPalette.outline).frame(height: 1)
                        ScheduleRow(symbol: "clock", title: L.doneByFinish, value: clock,
                                    blocked: v?.timeBlockedReason.flatMap(ChargeScheduleText.shown), busy: false,
                                    tap: { picking = hub.doneByTimePick() })
                    }
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
                }
            }
        }
        .sheet(item: $picking) { pick in
            TimePickerSheet(pick: pick, done: { hour, minute in picking = nil; hub.picked(pick, hour: hour, minute: minute) })
        }
        #if DEBUG
        .onAppear {
            if BatteryRenders.opensDoneByTime { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { picking = hub.doneByTimePick() } }
        }
        #endif
    }
}

// MARK: time pickers (TimePickerDialog: the phone's local time; whole hours where the model takes only those)

struct TimePick: Identifiable {
    enum Kind { case start, doneBy }
    let kind: Kind
    /// Whose schedule the picker opened for: a different scooter by the time it answers sends nothing.
    let scope: String
    let minute: Int
    let wholeHours: Bool
    let title: String
    let zone: TimeZone
    var id: String { "\(kind)-\(scope)" }
}

struct TimePickerSheet: View {
    let pick: TimePick
    let done: (Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var hour = 0

    var body: some View {
        NavigationStack {
            Group {
                if pick.wholeHours {
                    Picker(pick.title, selection: $hour) {
                        ForEach(0..<24, id: \.self) { h in Text(L.clock(ChargeScheduleHub.todayAt(h * 60, zone: pick.zone), zone: pick.zone)).tag(h) }
                    }
                    .pickerStyle(.wheel)
                } else {
                    DatePicker(pick.title, selection: $date, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.wheel)
                        .environment(\.timeZone, pick.zone)
                        // Volt's Time format and language, as the page's times (DisplayTime.clock).
                        .environment(\.locale, TimePickerSheet.pickerLocale)
                }
            }
            .labelsHidden()
            .padding()
            .navigationTitle(pick.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L.done) { answer() } }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            hour = pick.minute / 60
            date = Date(timeIntervalSince1970: Double(ChargeScheduleHub.todayAt(pick.minute, zone: pick.zone)) / 1000)
        }
    }

    static var pickerLocale: Locale {
        var parts = Locale.Components(locale: AppSettingsState.displayLocale)
        parts.hourCycle = AppSettingsState.use24Hour ? .zeroToTwentyThree : .oneToTwelve
        return Locale(components: parts)
    }

    private func answer() {
        if pick.wholeHours { done(hour, 0); return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = pick.zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        done(parts.hour ?? 0, parts.minute ?? 0)
    }
}

// MARK: the missed-start alert (presented from the app's root)

/// MainActivity.maybeShowMissedStart: Turn off schedule, or OK to acknowledge. Only the buttons answer it; the hub marks
/// it shown once it is presented, and keeps it with the scooter it is about.
struct MissedStartAlert: ViewModifier {
    @ObservedObject var hub: ChargeScheduleHub

    func body(content: Content) -> some View {
        content.background(MissedStartPresenter(hub: hub, missed: hub.missed).frame(width: 0, height: 0))
    }
}

/// Presents the missed-start alert over whatever is on top (a sheet included), and tells the hub it was shown only from
/// the presentation's completion: an alert that could not be presented is not marked shown, and is tried again.
private struct MissedStartPresenter: UIViewControllerRepresentable {
    let hub: ChargeScheduleHub
    let missed: ChargeScheduleController.Missed?

    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ holder: Holder, context: Context) { holder.hub = hub; holder.follow(missed) }

    final class Holder: UIViewController {
        weak var hub: ChargeScheduleHub?
        private weak var alert: UIAlertController?
        private var showing: Int64?
        private var retry: DispatchWorkItem?

        func follow(_ missed: ChargeScheduleController.Missed?) {
            guard let m = missed else {
                retry?.cancel(); retry = nil
                if let alert, alert.presentingViewController != nil { alert.dismiss(animated: true) }
                alert = nil; showing = nil
                return
            }
            if showing == m.startWallMs, alert?.presentingViewController != nil { return }
            guard let hub, let top = topmost(), !top.isBeingDismissed, !top.isBeingPresented, !(top is UIAlertController) else {
                return later(m)
            }
            let a = UIAlertController(title: L.missedTitle(m), message: L.missedText(m, zone: hub.zone()), preferredStyle: .alert)
            a.addAction(UIAlertAction(title: L.turnOffSchedule, style: .default) { [weak hub] _ in hub?.turnOffMissed() })
            a.addAction(UIAlertAction(title: L.ok, style: .cancel) { [weak hub] _ in hub?.acknowledgeMissed() })
            alert = a; showing = m.startWallMs
            top.present(a, animated: true) { [weak hub] in hub?.missedPresented(m) }
            later(m)
        }

        /// Checked again shortly: an alert UIKit declined to present (a sheet coming or going) is presented then.
        private func later(_ m: ChargeScheduleController.Missed) {
            retry?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, let hub = self.hub, hub.missed?.startWallMs == m.startWallMs else { return }
                if self.alert?.presentingViewController == nil { self.alert = nil; self.showing = nil; self.follow(hub.missed) }
            }
            retry = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
        }

        private func topmost() -> UIViewController? {
            var top = view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top
        }
    }
}
