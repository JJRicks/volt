// Battery alerts on Battery & charging (Android's MainActivity.ChargeAlertRow and ChargeAlertSheet): two rows, Charge
// alert and Low battery alert, for models without a charge limit of their own, both opening one sheet of Volt's own
// per-scooter choices (saved as they change; nothing here sends a scooter command). And the alert that fires while Volt
// is open (maybeShowChargeAlert): a dialog over whatever is showing, whose closing stops the alarm.

import SwiftUI
import UIKit
import VoltKit

/// The two rows, or nothing for a model with its own charge limit (or no scooter).
struct ChargeAlertRows: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ChargeAlertRowsContent(hub: model.chargeAlerts, notices: model.notices)
    }
}

struct ChargeAlertRowsContent: View {
    @ObservedObject var hub: ChargeAlertHub
    @ObservedObject var notices: Notices

    var body: some View {
        if hub.offered {
            VoltCard(padding: 0) {
                VStack(spacing: 0) {
                    row(low: false).searchAnchor(HubSearchTables.rowChargeAlert)
                    Rectangle().fill(VoltPalette.outline).frame(height: 1)
                    row(low: true).searchAnchor(HubSearchTables.rowLowAlert)
                }
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
            }
            #if DEBUG
            .onAppear { if ChargeAlertRenders.opensSheet { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { hub.showSheet() } } }
            #endif
        }
    }

    private func row(low: Bool) -> some View {
        let a = hub.settings
        let on = low ? a.low : a.charge
        let value = !on ? L.off : low ? L.alertBelow(String(a.lowBelow)) : ChargeAlertPolicy.levelText(a.chargeAt)
        let blocked = on ? ChargeAlertRowsContent.blocked(a, allowed: notices.allowed, soundsOff: notices.soundsOff) : nil
        let sub = blocked ?? (on && !low && hub.watching ? L.alertWatching : nil)
        let title = low ? L.alertLow : L.alertCharge
        return Button { hub.showSheet() } label: {
            VStack(alignment: .leading, spacing: 0) {
                ScheduleRowLayout(symbol: low ? "battery.25percent" : "bolt.fill", title: title, muted: false) {
                    Text(value)
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.right")
                        .voltSymbol(13, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
                if let sub {
                    Text(sub)
                        .font(VoltType.caption.font)
                        .foregroundStyle(blocked != nil ? VoltPalette.accentText : VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 2)
                        .padding(.bottom, 8)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(sub.map { L.labelValueDetail(title, value, $0) } ?? L.labelValue(title, value))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(low ? "charge-alert-low-row" : "charge-alert-charge-row")
    }

    /// MainActivity.chargeAlertBlocked: why an alert that is on can't reach the rider (no delivery chosen, or
    /// notifications off; on the iPhone both of Android's checks are Volt's notification permission). The iPhone adds
    /// one: Alarm sound chosen while iOS's Sounds setting for Volt is off (the alarm would come silently).
    static func blocked(_ a: ChargeAlertPolicy.Settings, allowed: Bool, soundsOff: Bool = false) -> String? {
        guard a.charge || a.low else { return nil }
        if !a.notify && !a.alarm { return L.alertChooseDelivery }
        if !allowed { return L.alertNotificationsOff }
        if a.alarm && soundsOff { return L.alertSoundsOff }
        return nil
    }
}

/// The sheet: both alerts with their levels, then how to alert (Notify me, Alarm sound), saved as each changes.
struct ChargeAlertSheet: View {
    /// Under Alarm sound: iOS's Sounds setting for Volt is off while it is chosen (the alarm would be silent).
    static func alarmNote(_ a: ChargeAlertPolicy.Settings, soundsOff: Bool) -> String? { a.alarm && soundsOff ? L.alertSoundsOff : nil }

    @ObservedObject var hub: ChargeAlertHub
    @ObservedObject var notices: Notices
    @Environment(\.dismiss) private var dismiss
    /// A level while its slider is dragged (saved when the drag ends, as Android's onStopTrackingTouch).
    @State private var chargeDrag: Double?
    @State private var lowDrag: Double?

    var body: some View {
        let a = hub.settings
        let chargeAt = chargeDrag.map { Int($0) } ?? a.chargeAt
        let lowBelow = lowDrag.map { Int($0) } ?? a.lowBelow
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    Text(L.alertIntro)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    card {
                        toggleRow(symbol: "bolt.fill", title: L.alertCharge, value: a.charge ? ChargeAlertPolicy.levelText(chargeAt) : nil,
                                  on: a.charge, id: "charge-alert-charge") { save(a.charge(!a.charge, a.chargeAt)) }
                        if a.charge {
                            levelSlider(value: Double(chargeAt), range: ChargeAlertPolicy.CHARGE_MIN...ChargeAlertPolicy.CHARGE_MAX,
                                        label: L.alertChargeLevel, shown: ChargeAlertPolicy.levelText(chargeAt),
                                        low: L.percentText(String(ChargeAlertPolicy.CHARGE_MIN)), high: L.alertFull,
                                        drag: $chargeDrag, id: "charge-alert-charge-level") { save(hub.settings.charge(true, $0)) }
                        }
                        divider
                        toggleRow(symbol: "battery.25percent", title: L.alertLow, value: a.low ? L.alertBelow(String(lowBelow)) : nil,
                                  on: a.low, id: "charge-alert-low") { save(a.low(!a.low, a.lowBelow)) }
                        if a.low {
                            levelSlider(value: Double(lowBelow), range: ChargeAlertPolicy.LOW_MIN...ChargeAlertPolicy.LOW_MAX,
                                        label: L.alertLowLevel, shown: L.alertBelow(String(lowBelow)),
                                        low: L.percentText(String(ChargeAlertPolicy.LOW_MIN)), high: L.percentText(String(ChargeAlertPolicy.LOW_MAX)),
                                        drag: $lowDrag, id: "charge-alert-low-level") { save(hub.settings.low(true, $0)) }
                        }
                    }
                    VoltSectionLabel(text: L.alertWith)
                    card {
                        toggleRow(symbol: "app.badge", title: L.alertNotify, value: nil, on: a.notify, id: "charge-alert-notify") {
                            save(a.delivery(!a.notify, a.alarm))
                        }
                        divider
                        toggleRow(symbol: "speaker.wave.2.fill", title: L.alertAlarm, detail: L.alertAlarmDetail, value: nil, on: a.alarm,
                                  id: "charge-alert-alarm") { save(a.delivery(a.notify, !a.alarm)) }
                    }
                    // Where Alarm sound is chosen, as the row says it (#751 F09).
                    if let note = ChargeAlertSheet.alarmNote(a, soundsOff: notices.soundsOff) {
                        Text(note)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.accentText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("charge-alert-sounds-off")
                    }
                    if (a.charge || a.low) && !a.notify && !a.alarm {
                        Text(L.alertNeedDelivery)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.accentText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("charge-alert-delivery-note")
                    }
                    if !notices.allowed {
                        HStack(spacing: 12) {
                            Text(L.alertPermApp)
                                .font(VoltType.caption.font)
                                .foregroundStyle(VoltPalette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(L.notificationsAllow) { notices.allowTapped() }
                                .font(VoltType.caption.font.weight(.semibold))
                                .foregroundStyle(VoltPalette.accentText)
                                .accessibilityHint(L.notificationsAllowDescription)
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16).fill(VoltPalette.accent.opacity(0.12)))
                        .accessibilityIdentifier("charge-alert-permission")
                    }
                    Text(L.alertBackground)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.top, 8)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.alertTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents([.large])
        // Another scooter selected, or one with its own charge limit: the sheet goes (ChargeAlertSheet.current()).
        .onChange(of: hub.offered) { _, offered in if !offered { dismiss() } }
    }

    /// setChargeAlerts, and iOS's prompt when Notify me or Alarm sound is turned on with notifications never asked
    /// (both need Volt's notifications on the iPhone).
    private func save(_ next: ChargeAlertPolicy.Settings) {
        let before = hub.settings
        guard hub.set(next) else { dismiss(); return }
        if (next.notify && !before.notify) || (next.alarm && !before.alarm) { hub.askForNotifications() }
    }

    private var divider: some View { Rectangle().fill(VoltPalette.outline).frame(height: 1) }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VoltCard(padding: 0) {
            VStack(spacing: 0) { content() }
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
        }
    }

    private func toggleRow(symbol: String, title: String, detail: String? = nil, value: String?, on: Bool, id: String,
                           tap: @escaping () -> Void) -> some View {
        let state: String = on ? L.on : L.off
        let spoken: String = detail.map { title + ", " + $0 } ?? title
        let spokenValue: String = value.map { state + ", " + $0 } ?? state
        return Button(action: tap) { toggleLabel(symbol: symbol, title: title, detail: detail, value: value, on: on, tap: tap) }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityValue(spokenValue)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private func toggleLabel(symbol: String, title: String, detail: String?, value: String?, on: Bool,
                             tap: @escaping () -> Void) -> some View {
        let binding = Binding<Bool>(get: { on }, set: { _ in tap() })
        VStack(alignment: .leading, spacing: 0) {
            ScheduleRowLayout(symbol: symbol, title: title, muted: false) {
                if let value { Text(value).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted) }
                Toggle(title, isOn: binding).labelsHidden().tint(VoltPalette.accent)
            }
            if let detail {
                Text(detail)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 2)
                    .padding(.bottom, 8)
            }
        }
    }

    private func levelSlider(value: Double, range: ClosedRange<Int>, label: String, shown: String, low: String, high: String,
                             drag: Binding<Double?>, id: String, commit: @escaping (Int) -> Void) -> some View {
        VStack(spacing: 2) {
            Slider(value: Binding(get: { drag.wrappedValue ?? value },
                                  set: { if let level = LevelCommit.changed($0, drag: &drag.wrappedValue) { commit(level) } }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: Double(ChargeAlertPolicy.STEP)) { editing in
                if let level = LevelCommit.editing(editing, value: value, drag: &drag.wrappedValue) { commit(level) }
            }
            .tint(VoltPalette.accent)
            .accessibilityLabel(label)
            .accessibilityValue(shown)
            .accessibilityIdentifier(id)
            HStack {
                Text(low)
                Spacer()
                Text(high)
            }
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }
}

/// When a level slider saves (Android's onStopTrackingTouch): a finger's drag when it lets go; any other change at once,
/// VoiceOver's swipe up or down included, which moves the value with no drag at all.
enum LevelCommit {
    /// A drag began (the shown level is held while it runs) or ended (the level to save).
    static func editing(_ on: Bool, value: Double, drag: inout Double?) -> Int? {
        if on { if drag == nil { drag = value }; return nil }
        defer { drag = nil }
        return drag.map { Int($0) }
    }

    /// The value moved: held while a drag runs, else saved now.
    static func changed(_ value: Double, drag: inout Double?) -> Int? {
        if drag != nil { drag = value; return nil }
        return Int(value)
    }
}

/// The alert that fired while Volt is open, presented from the app's root over whatever shows (a sheet included); and
/// the alerts sheet (ChargeAlertHub.showSheet), from the rows or Home's Alerts quick action.
struct ChargeAlertDialog: ViewModifier {
    @ObservedObject var hub: ChargeAlertHub

    func body(content: Content) -> some View {
        content
            .background(ChargeAlertPresenter(hub: hub, alert: hub.pending, sounding: hub.sounding).frame(width: 0, height: 0))
            .sheet(isPresented: $hub.sheetShown) {
                if let notices = hub.noticesForSheet { ChargeAlertSheet(hub: hub, notices: notices) }
            }
    }
}

private struct ChargeAlertPresenter: UIViewControllerRepresentable {
    let hub: ChargeAlertHub
    let alert: ChargeAlertHub.Shown?
    let sounding: Bool

    func makeUIViewController(context: Context) -> Holder { Holder() }
    func updateUIViewController(_ holder: Holder, context: Context) { holder.hub = hub; holder.follow(alert, sounding: sounding) }

    final class Holder: UIViewController {
        weak var hub: ChargeAlertHub?
        private weak var shownAlert: UIAlertController?
        private var showing: ChargeAlertHub.Shown?
        private var retry: DispatchWorkItem?

        func follow(_ alert: ChargeAlertHub.Shown?, sounding: Bool) {
            guard let alert else {
                retry?.cancel(); retry = nil
                if let shownAlert, shownAlert.presentingViewController != nil { shownAlert.dismiss(animated: true) }
                shownAlert = nil; showing = nil
                return
            }
            if showing == alert, shownAlert?.presentingViewController != nil { return }
            guard let top = topmost(), !top.isBeingDismissed, !top.isBeingPresented, !(top is UIAlertController) else {
                return later(alert, sounding)
            }
            let a = UIAlertController(title: alert.title, message: alert.text, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: sounding ? L.alertStopAlarm : L.ok, style: .default) { [weak hub] _ in hub?.dialogClosed(alert) })
            shownAlert = a; showing = alert
            top.present(a, animated: true)
        }

        private func later(_ alert: ChargeAlertHub.Shown, _ sounding: Bool) {
            retry?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, let hub = self.hub, hub.pending == alert else { return }
                self.follow(alert, sounding: sounding)
            }
            retry = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
        }

        private func topmost() -> UIViewController? {
            var top = view.window?.rootViewController
            while let next = top?.presentedViewController { top = next }
            return top
        }
    }
}

#if DEBUG
/// Render launches (-voltRender alerts-…, RenderSetup): a saved GT3 Max (no charge limit of its own, so the alerts are
/// offered), not connected, on Battery & charging.
///   alerts-off          the rows, both off
///   alerts-set          Charge alert at 85%, Low battery below 20%, Notify me (notifications not yet allowed: its line)
///   alerts-nodelivery   both on, neither Notify me nor Alarm sound (Choose how to alert)
///   alerts-sheet        alerts-set with the sheet open
///   alerts-dialog       the in-app alert at 85% with the alarm sounding
enum ChargeAlertRenders {
    static var opensSheet: Bool { RenderSetup.current?.screen == "alerts-sheet" }
    static func prepare(_ screen: String, model: AppModel, router: Router) {
        let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                 advertisedPid: "24182", serial: "N2418000US0000001")
        model.store.put(saved)
        model.select(saved.id)
        router.path = [.battery]
        let hub = model.chargeAlerts
        switch screen {
        case "alerts-set", "alerts-sheet", "alerts-dialog":
            hub.set(ChargeAlertPolicy.Settings(true, 85, true, 20, true, screen == "alerts-dialog"))
        case "alerts-nodelivery":
            hub.set(ChargeAlertPolicy.Settings(true, 80, true, 20, false, false))
        default: break
        }
        if screen == "alerts-dialog" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { hub.renderAlert(name: model.displayName(saved)) }
        }
    }
}
#endif
