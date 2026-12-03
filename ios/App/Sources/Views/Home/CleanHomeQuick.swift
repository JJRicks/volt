// What Clean Home's four quick actions show and do (CleanHomeScreen.quickAction, MainActivity.quickAction): a control
// that is a direct toggle flips through ScooterConnection.change (the gate decides, the readback confirms; a tap while
// its change is in flight is the same operation, so it does nothing); Record starts or ends a ride through the ride
// screens' recorder; every other id opens the page that holds it. The iPhone opens a page where Android opens a quick
// sheet (Lights, Ride settings, Battery settings, Line and Star lights, Dashboard & sound).

import SwiftUI
import VoltKit

struct CleanHomeQuick: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject var rides: RideController
    /// Charge done by and the other charge actions read the schedule (its blocked reasons dim them).
    @ObservedObject var schedule: ChargeScheduleHub
    @State private var asking: CleanHomeQuickLogic.Ask?

    var body: some View {
        let ids = model.homeQuickIDs()
        let items: [CleanQuickItem] = ids.compactMap { id in HomeQuickActions.entry(id).map { item(id, $0) } }
        CleanQuickActions(items: items, tap: perform, edit: { router.homeEdit = .slots })
            .confirmationDialog(asking?.caution ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { ask in
                Button(L.continueWord) { connection.change(ask.key, to: ask.value) }
                Button(L.cancel, role: .cancel) {}
            }
    }

    private func row(_ key: String?) -> ControlPanel.Row? { CleanHomeQuickLogic.row(connection, key) }

    private func item(_ id: String, _ entry: QuickAccessActions.Entry) -> CleanQuickItem {
        CleanHomeQuickLogic.item(id, entry, connection: connection, recording: rides.recording,
                                 plan: schedule.view.map(HomeChargeQuick.Plan.init), measuring: schedule.measuring)
    }

    private func perform(_ id: String) {
        CleanHomeQuickLogic.perform(id, connection: connection, rides: rides, open: { page in
            guard AreaRegistry.shared.hasPage(page) else { return }
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        }, ask: { asking = $0 })
    }
}

/// The quick actions' looks and taps, apart from the view so the app tests run them on the simulated scooter.
enum CleanHomeQuickLogic {
    static func row(_ connection: ScooterConnection, _ key: String?) -> ControlPanel.Row? {
        guard let key else { return nil }
        return connection.controls.sections.lazy.flatMap(\.rows).first { $0.key == key }
    }

    static func item(_ id: String, _ entry: QuickAccessActions.Entry, connection: ScooterConnection, recording: Bool,
                     plan: HomeChargeQuick.Plan? = nil, measuring: Bool = false) -> CleanQuickItem {
        let live = connection.controls.live
        if let kind = HomeChargeQuick.kind(id) {
            // QuickAccessGrid: the schedule's blocked reason dims the circle (Charge done by's plan look); the reason is
            // what VoiceOver says of it.
            let ready = connection.phase == .ready
            let blocked = HomeChargeQuick.blocked(kind, plan: plan, live: ready, measuring: measuring)
            let look = HomeChargeQuick.look(kind, plan: plan, live: ready, measuring: measuring)
            let armed = plan?.doneByEnabled == true && kind == .doneBy
            let spoken: String = blocked ?? TextCatalog.string(armed ? "common_on" : "common_off")
            return CleanQuickItem(id: id, entry: entry, state: look, pending: plan?.busy == true, spokenState: spoken)
        }
        if id == HomeQuickActions.record {
            let on = recording
            return CleanQuickItem(id: id, entry: entry, state: QuickActionLayout.State(look: on ? .on : .off, dimmed: false, open: false),
                                  pending: false, spokenState: TextCatalog.string(on ? "common_on" : "common_off"))
        }
        if entry.featureKey == "lock" {
            let bar = connection.controls.lock
            let value: Int? = bar.state == .locked ? 1 : bar.state == .unlocked ? 0 : nil
            return CleanQuickItem(id: id, entry: entry, state: QuickActionLayout.lock(value, live: bar.live), pending: bar.pending,
                                  spokenState: bar.word)
        }
        if let r = row(connection, entry.featureKey), r.kind == .toggle || r.kind == .choice {
            let off: Int? = r.kind == .toggle ? r.options.first?.value : r.options.first { $0.label == TextCatalog.string("common_off") }?.value
            let state = QuickActionLayout.setting(r.current, off: off, live: live && !r.lastKnown)
            let spoken: String? = r.current.flatMap { v in r.options.first { $0.value == v }?.label }
            return CleanQuickItem(id: id, entry: entry, state: state, pending: r.pending, spokenState: spoken)
        }
        return CleanQuickItem(id: id, entry: entry, state: nil, pending: false, spokenState: nil)
    }

    /// The page that holds a control (ControlsPages), for a control that isn't a direct toggle.
    static func pageOf(_ key: String) -> String? {
        ControlsPages.specs.first { $0.includes(key) }?.page
    }

    /// A change waiting for its confirmation (the official app's caution).
    struct Ask: Identifiable, Equatable { let key: String; let value: Int; let caution: String; var id: String { "\(key)=\(value)" } }

    /// - Parameter caution: the official app's confirmation for a change (ScooterConnection.caution; tests pass their own).
    static func perform(_ id: String, connection: ScooterConnection, rides: RideController, open: (String) -> Void,
                        ask: (Ask) -> Void = { _ in }, caution: ((String, Int) -> String?)? = nil) {
        if id == HomeQuickActions.record {
            let outcome = rides.recording ? rides.stop() : rides.start()
            if let words = RideController.words(outcome) { rides.notify(words) }
            return
        }
        if id == HomeQuickActions.riding { open(HubPages.ride); return }
        guard let entry = HomeQuickActions.entry(id) else { return }
        if let feature = entry.feature {
            let r = row(connection, feature.key)
            if let page = HubRoutes.forFeature(feature, lab: r?.kind == .experimental) { open(page); return }
            if feature.key == "lock" {
                let bar = connection.controls.lock
                if !bar.pending, bar.state != .unknown { connection.lock(bar.state != .locked) }
                return
            }
            if entry.directToggle, let r, r.kind == .toggle {
                // A tap while its change is in flight is the same operation; an unread switch has nothing to flip.
                guard !r.pending, let current = r.current, let off = r.options.first?.value, let on = r.options.last?.value else { return }
                let target = current == off ? on : off
                // The official app's confirmation before some changes, as the Controls page asks it (ControlsView.pick;
                // Android's confirmChange): the change goes only after Continue.
                let words: String? = caution.map { $0(r.key, target) } ?? connection.caution(r.key, target)
                if let words { ask(CleanHomeQuickLogic.Ask(key: r.key, value: target, caution: words)); return }
                connection.change(r.key, to: target)
                return
            }
            if let page = pageOf(feature.key) { open(page) }
            return
        }
        if let page = HubRoutes.pageFor(id) { open(page); return }
        switch id {
        case "lights", "section:Dashboard & sound": open(HubPages.lights)
        case "section:Ride": open(HubPages.controls)
        case "section:Line lights": open(HubPages.lightsLine)
        case "section:Star lights": open(HubPages.lightsStar)
        case "section:Battery", "charge_done_by", "charge_done_time", QuickAccessActions.chargeAlertsId: open(HubPages.battery)
        case "section:Profile": open(HubPages.settingsScooters)
        default: break
        }
    }
}
