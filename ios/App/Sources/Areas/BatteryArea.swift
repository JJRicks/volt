// Battery & charging (HubPages.BATTERY): its page (BatteryView, with Battery modes' rows), its Home subject, the
// missed-start alert over every page, and its renders (BatteryRenders).

import SwiftUI
import VoltKit

extension Route {
    /// Battery & charging (HubPages.BATTERY).
    static let battery = Route(HubPages.battery)
}

final class BatteryArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.battery.page) { _ in BatteryView() }
        // Its sub-pages behind the link rows (MainActivity.scooterPage): Battery modes (ControlsScreen over its spec),
        // Estimates & charger, and Charge history & recordings (MoreScreen's charging section).
        r.page(HubPages.batteryModes) { _ in ControlsView(page: HubPages.batteryModes) }
        r.page(HubPages.batteryEstimates) { _ in BatteryEstimatesView() }
        r.page(HubPages.batteryHistory) { _ in ChargeHistoryPage() }
        r.subject(HubPages.battery, opens: .battery, summary: { $0.batterySummary() })
        // A missed scheduled start, on whichever page Volt is showing (MainActivity.maybeShowMissedStart).
        r.root { content in MissedStartRoot(content: content) }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("battery") && !BatteryRenders.inviteScenes.contains($0) }) { s, model, router in
            BatteryRenders.prepare(s, model: model, router: router)
        }
        // The charge invite shows only with a scooter chosen: these scenes have the saved ones.
        r.scene(BatteryRenders.inviteScenes, savedScooters: true) { s, model, router in BatteryRenders.prepare(s, model: model, router: router) }
        // Charging (ChargeRenders): charges kept in a temporary root, never the app's own folder.
        let chargesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-charges", isDirectory: true)
        r.scene(where: ChargeRenders.handles, options: { _ in
            try? FileManager.default.removeItem(at: chargesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: chargesRoot)
        }) { s, model, router in ChargeRenders.prepare(s, model: model, router: router) }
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
