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
    #if DEBUG
    /// The Data & history renders' own folder (their history database), in the app's temporary folder.
    static let renderRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-data", isDirectory: true)
    #endif

    override class func register(_ r: AreaRegistry) {
        r.page(Route.moreReadings.page) { _ in MoreReadingsView() }
        r.page(Route.dataStorage.page) { _ in DataStorageView() }
        r.subject(HubPages.data, opens: .moreReadings, summary: { _ in HubSummaryText.data })
        #if DEBUG
        r.scene(["more"]) { _, model, router in
            model.startSimulation()
            router.path = [.moreReadings]
        }
        // Data & history's scenes keep their history in a folder of their own (#738 r1), never the app's real one: the
        // scene clears it and writes made-up rows.
        r.scene(["data-storage", "data-storage-empty", "data-storage-off"], savedScooters: true, options: { _ in
            try? FileManager.default.removeItem(at: DataArea.renderRoot)
            return AreaRegistry.ModelOptions(ridesRoot: DataArea.renderRoot)
        }) { screen, model, router in
            // Made-up readings for the first saved scooter: about three hours of five-second snapshots, so every tier
            // has rows (an earlier render's history goes first).
            model.history.clear(nil) {}
            if screen != "data-storage-empty", let id = model.store.scooters.first?.id.uuidString {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                for i in 0..<2000 {
                    let wall = now - Int64(2000 - i) * 5000
                    var readings = OrderedMap<HistoryReading>()
                    for key in ["battery_percent", "speed_kmh", "voltage_v"] {
                        let value = Double((i * 7) % 100)
                        readings.put(key, HistoryReading(key: key, label: key, group: "Ride", value: "\(value)", unit: HistoryCatalog.unitFor(key),
                                                         number: value, capturedWallMs: wall, live: true))
                    }
                    model.history.record(id, HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall), session: 1, enabled: true)
                }
            }
            if screen == "data-storage-off" { Prefs(UserDefaultsPrefStorage(model.settings)).set(PrefsRegistry.App.historyEnabled, false) }
            router.path = [.moreReadings, .dataStorage]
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
