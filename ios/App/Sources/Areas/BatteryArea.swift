// Battery & charging (HubPages.BATTERY): its page (BatteryView, with Battery modes' rows), its Home subject, the
// missed-start alert over every page, and its renders (BatteryRenders).

import SwiftUI
import VoltKit

extension Route {
    /// Battery & charging (HubPages.BATTERY).
    static let battery = Route(HubPages.battery)
    /// Charge history & recordings (HubPages.BATTERY_HISTORY), a sub-page of Battery & charging.
    static let batteryHistory = Route(HubPages.batteryHistory)
    /// The same page, opened by the charge invite's Record this charge: it asks to record this charge as it opens
    /// (MoreScreen.openHeld). Still the Charge history page to the router and the away rule.
    static let batteryHistoryRecord = Route(HubPages.batteryHistory, item: "record")
    /// The recordings list and one recording's details: Android's ChargeHistoryDialog (a dialog over Charge history,
    /// so leaving over them keeps the page, as SubPageAway's own dialogs do).
    static let chargeRecordingsPage = "battery.history.recordings", chargeRecordingPage = "battery.history.recordings.detail"
    static func chargeRecordings(_ profile: String) -> Route { Route(chargeRecordingsPage, item: profile) }
    static func chargeRecording(_ session: ChargeSessionStore.HistorySession) -> Route {
        ChargeRecordingRoutes.sessions[session.id] = session
        return Route(chargeRecordingPage, item: session.id)
    }
}

extension Router {
    /// Charge history's Record this charge question (the charger), open over the whole app, so a rebuilt page stack (the
    /// phone's text size, Language) never loses it (#825 r1).
    var chargeRecordAsking: Bool {
        get { sheets["battery-record"] != nil }
        set { sheets["battery-record"] = newValue ? AnyHashable(true) : nil }
    }
}

struct ChargeRecordRootSheet: View {
    let content: AnyView
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var model: AppModel
    var body: some View {
        content.sheet(isPresented: $router.chargeRecordAsking) {
            RecordChargeSheet(model: model, charges: model.charges, refused: ChargeRecordRootSheet.refused(model))
        }
    }

    /// A refused or failed start, on the app's message line as Home's question says it: Charge history's status line
    /// may be gone (a notice's route) or scrolled off (a rebuilt page) by then (#835 r1).
    static func refused(_ model: AppModel) -> (String) -> Void { { [weak model] in model?.rides.notify($0) } }
}

/// The recordings a details route was opened with, by id (a route carries the id only).
enum ChargeRecordingRoutes {
    nonisolated(unsafe) static var sessions: [String: ChargeSessionStore.HistorySession] = [:]
}

private struct ChargeRecordingsRoute: View {
    let profile: String
    @EnvironmentObject private var model: AppModel
    var body: some View { ChargeRecordingsView(charges: model.charges, profile: profile) }
}

private struct ChargeRecordingRoute: View {
    let id: String
    @EnvironmentObject private var model: AppModel
    var body: some View {
        if let session = ChargeRecordingRoutes.sessions[id] {
            ChargeRecordingDetail(charges: model.charges, profile: session.profile, session: session)
        }
    }
}

final class BatteryArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.battery.page) { _ in BatteryView() }
        // Its sub-pages behind the link rows (MainActivity.scooterPage): Battery modes (ControlsScreen over its spec),
        // Estimates & charger, and Charge history & recordings (MoreScreen's charging section).
        r.page(HubPages.batteryModes) { _ in ControlsView(page: HubPages.batteryModes) }
        r.page(HubPages.batteryEstimates) { _ in BatteryEstimatesView() }
        r.page(HubPages.batteryHistory) { route in ChargeHistoryPage(recordOnOpen: route == .batteryHistoryRecord) }
        r.page(Route.chargeRecordingsPage) { route in ChargeRecordingsRoute(profile: route.item ?? "") }
        r.page(Route.chargeRecordingPage) { route in ChargeRecordingRoute(id: route.item ?? "") }
        r.subject(HubPages.battery, opens: .battery, summary: { $0.batterySummary() })
        // A missed scheduled start, on whichever page Volt is showing (MainActivity.maybeShowMissedStart).
        r.root { content in MissedStartRoot(content: content) }
        r.root { content in ChargeRecordRootSheet(content: content) }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("battery") && !BatteryRenders.inviteScenes.contains($0) && $0 != "battery-missed-start" }) { s, model, router in
            BatteryRenders.prepare(s, model: model, router: router)
        }
        r.scene(["battery-missed-start"], savedScooters: true) { _, model, router in
            BatteryRenders.seedMissedStart(model)
            router.path = [.battery]
        }
        // The charge invite shows only with a scooter chosen: these scenes have the saved ones.
        r.scene(BatteryRenders.inviteScenes, savedScooters: true) { s, model, router in BatteryRenders.prepare(s, model: model, router: router) }
        // Charging (ChargeRenders): charges kept in a temporary root, never the app's own folder.
        let chargesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-charges", isDirectory: true)
        r.scene(where: ChargeRenders.handles, options: { _ in
            try? FileManager.default.removeItem(at: chargesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: chargesRoot)
        }) { s, model, router in ChargeRenders.prepare(s, model: model, router: router) }
        // Usable ride energy (UsableEnergyViews): the Battery page's row scrolled into sight, or Estimates & charger's panel,
        // for a saved scooter answered by the simulated one with three synthetic rides (not yet enough: the progress bar).
        r.scene(["usable-energy-row", "usable-energy-panel"], savedScooters: true,
                options: { _ in AreaRegistry.ModelOptions(ridesRoot: RangeSourceRenders.ridesRoot) }) { s, model, router in
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
            RangeSourceRenders.seedRides(profile: saved.id.uuidString)
            model.rides.open()
            model.makeTransport = { _, scheduler in RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral) }
            model.connect(saved.id)
            router.path = s == "usable-energy-row" ? [.battery] : [.battery, Route(HubPages.batteryEstimates)]
        }
        // Range source (RangeSourceViews): rides kept in a temporary root, never the app's own folder.
        r.scene(RangeSourceRenders.scenes, savedScooters: true, options: { _ in AreaRegistry.ModelOptions(ridesRoot: RangeSourceRenders.ridesRoot) }) {
            s, model, router in RangeSourceRenders.prepare(s, model: model, router: router)
        }
        #endif
    }
}

private struct MissedStartRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    var body: some View { content.modifier(MissedStartAlert(hub: model.chargeSchedule)) }
}
