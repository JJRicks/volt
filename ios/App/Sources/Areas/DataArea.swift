// Data (HubPages.DATA): what the iPhone has of it, the readings page (the iPhone's More readings), and Data & history
// (HubPages.DATA_STORAGE) under it.

import SwiftUI
import VoltKit

extension Route {
    /// Data's readings (the iPhone's More readings).
    static let moreReadings = Route(HubPages.data)
    /// Data & history (HubPages.DATA_STORAGE), under Data.
    static let dataStorage = Route(HubPages.dataStorage)
}

final class DataArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.moreReadings.page) { _ in MoreReadingsView() }
        r.page(Route.dataStorage.page) { _ in DataStorageView() }
        r.subject(HubPages.data, opens: .moreReadings, summary: { _ in HubSummaryText.data })
        #if DEBUG
        r.scene(["more"]) { _, model, router in
            model.startSimulation()
            router.path = [.moreReadings]
        }
        r.scene(["more-stale"]) { _, model, router in
            // The simulation's link ends after a few seconds: last-known values, "Disconnected · last seen".
            let c = model.startSimulation()
            router.path = [.moreReadings]
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.close() }
        }
        #endif
    }
}
