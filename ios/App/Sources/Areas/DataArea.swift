// Data (HubPages.DATA): what the iPhone has of it, the readings page (the iPhone's More readings), and Data & history
// (HubPages.DATA_STORAGE) under it.

import SwiftUI
import UIKit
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

    #if DEBUG
    /// A render's tab and favourites (StatsScreen's stored choices).
    static func choose(_ screen: String, _ settings: UserDefaults) {
        let p = Prefs(UserDefaultsPrefStorage(settings))
        let section = screen.contains("readings") ? "Readings" : screen.contains("charts") ? "Charts"
            : screen.contains("diagnostics") ? "Diagnostics" : "Overview"
        _ = p.set(PrefsRegistry.App.statsSection, section)
        if screen.hasSuffix("-fav") || screen.hasSuffix("-history") {
            _ = p.set(PrefsRegistry.App.statsFavourites, ["voltage_v", "speed_kmh", "temperature_c", "driving_mode"])
            _ = p.set(PrefsRegistry.App.statsChartFavourites, ["battery_percent"])
        }
        for group in ["Battery", "Ride"] { if let pref = PrefsRegistry.App.statsChartGroup(group) { _ = p.set(pref, true) } }
        if screen.contains("readings") {
            for group in ["Battery", "Ride"] { if let pref = PrefsRegistry.App.statsGroup(group) { _ = p.set(pref, true) } }
        }
        if screen.contains("history") { _ = p.set(PrefsRegistry.App.statsChartWindow, 5) }
        // Readings searched for the drive mode (its colour cue, Ui.styleDriveMode).
        _ = p.set(PrefsRegistry.App.statsQuery, screen.hasSuffix("-mode") ? "mode" : "")
    }

    /// Made-up history (render and test data only): `days` of readings for one scooter, one snapshot every `step` ms,
    /// in rides of an hour with gaps between, battery falling and climbing, speed and voltage moving with it. Recorded
    /// with recordAll (the same rows as one record per snapshot, in one transaction: a render's thousands of
    /// snapshots no longer write a journal each, Dec 4 2026).
    static func month(_ history: TelemetryHistory, _ profile: String, now: Int64, days: Int64 = 30, step: Int64) {
        var made: [(snapshot: HistorySnapshot, session: Int64)] = []
        let start = now - days * 86_400_000
        var session: Int64 = 1
        var wall = start
        var i: Int64 = 0
        while wall < now {
            let hour = (wall - start) / 3_600_000
            if hour % 6 < 2 {
                let phase = Double(i % 600) / 600
                let battery = 30 + 60 * abs(sin(phase * 3.1))
                var readings = OrderedMap<HistoryReading>()
                func put(_ key: String, _ value: Double, _ text: String) {
                    readings.put(key, HistoryReading(key: key, label: key, group: HistoryCatalog.metric(key)?.group ?? "Ride", value: text,
                                                     unit: HistoryCatalog.unitFor(key), number: value, capturedWallMs: wall, live: true))
                }
                put("battery_percent", battery.rounded(), String(Int(battery.rounded())) + " %")
                put("voltage_v", 44 + battery * 0.08, JavaFormat.fixed(44 + battery * 0.08, 2) + " V")
                put("speed_kmh", 18 + 10 * sin(phase * 40), JavaFormat.fixed(18 + 10 * sin(phase * 40), 1) + " km/h")
                put("temperature_c", 21 + 4 * sin(phase * 7), JavaFormat.fixed(21 + 4 * sin(phase * 7), 0) + " °C")
                made.append((HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall), session))
                i += 1
            } else if hour % 6 == 2 { session = hour }
            wall += step
        }
        history.recordAll(profile, made, enabled: true)
    }

    /// Renders only: the page on screen scrolled down by `points` (at most to its end), as a finger would leave it. The
    /// page's scroll view is the largest visible one in the key window.
    static func scrollFrontPage(by points: CGFloat) {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        var best: (scroll: UIScrollView, area: CGFloat)?
        func visit(_ view: UIView) {
            if view.isHidden || view.alpha < 0.01 { return }
            if let s = view as? UIScrollView, s.isScrollEnabled, s.contentSize.height > s.bounds.height {
                let frame = s.convert(s.bounds, to: window).intersection(window.bounds)
                let area = frame.isNull ? 0 : frame.width * frame.height
                if area > (best?.area ?? 0) { best = (s, area) }
            }
            view.subviews.forEach(visit)
        }
        visit(window)
        guard let scroll = best?.scroll else { return }
        let end = max(-scroll.adjustedContentInset.top, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: min(scroll.contentOffset.y + points, end)), animated: false)
    }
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
        r.scene(["data-storage", "data-storage-empty", "data-storage-off", "data-storage-clear"], savedScooters: true, options: { _ in
            try? FileManager.default.removeItem(at: DataArea.renderRoot)
            return AreaRegistry.ModelOptions(ridesRoot: DataArea.renderRoot)
        }) { screen, model, router in
            // Made-up readings for the first saved scooter: about three hours of five-second snapshots, so every tier
            // has rows (an earlier render's history goes first).
            model.history.clear(nil) {}
            if screen != "data-storage-empty", let id = model.store.scooters.first?.id.uuidString {
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                var made: [(snapshot: HistorySnapshot, session: Int64)] = []
                for i in 0..<2000 {
                    let wall = now - Int64(2000 - i) * 5000
                    var readings = OrderedMap<HistoryReading>()
                    for key in ["battery_percent", "speed_kmh", "voltage_v"] {
                        let value = Double((i * 7) % 100)
                        readings.put(key, HistoryReading(key: key, label: key, group: "Ride", value: "\(value)", unit: HistoryCatalog.unitFor(key),
                                                         number: value, capturedWallMs: wall, live: true))
                    }
                    made.append((HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall), 1))
                }
                model.history.recordAll(id, made, enabled: true)
            }
            if screen == "data-storage-off" { Prefs(UserDefaultsPrefStorage(model.settings)).set(PrefsRegistry.App.historyEnabled, false) }
            router.path = [.moreReadings, .dataStorage]
        }
        // Data's tabs from the simulation (Android's StatsScreen sections): each tab, Overview with starred readings and
        // charts, and Charts after a month of made-up history for a saved scooter (offline: its last readings come from
        // that history too), in a folder of its own.
        r.scene(["data-overview", "data-overview-fav", "data-readings", "data-readings-mode", "data-readings-details", "data-charts",
                 "data-diagnostics"]) { screen, model, router in
            DataArea.choose(screen, model.settings)
            model.startSimulation()
            router.path = [.moreReadings]
        }
        r.scene(["data-charts-history", "data-overview-history"], savedScooters: true, options: { _ in
            try? FileManager.default.removeItem(at: DataArea.renderRoot)
            return AreaRegistry.ModelOptions(ridesRoot: DataArea.renderRoot)
        }) { screen, model, router in
            DataArea.choose(screen, model.settings)
            if let id = model.store.scooters.first?.id {
                DataArea.month(model.history, id.uuidString, now: Int64(Date().timeIntervalSince1970 * 1000), days: 7, step: 60_000)
                model.history.drain()
                model.showIdle(id)
            }
            router.path = [.moreReadings]
        }
        // Data's scroll reset (MainActivity.openDiagnostics): Data on Readings, scrolled down; Service opened over it; then
        // Service's Diagnostics & connection activity row's own open path. Frames: ~4 s Data scrolled, ~7 s Service,
        // from ~10 s Data brought back.
        r.scene(["data-scroll-reset"]) { _, model, router in
            DataArea.choose("data-readings", model.settings)
            model.startSimulation()
            router.path = [.moreReadings]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { DataArea.scrollFrontPage(by: 900) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { router.path.append(.service) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { ServiceDiagnosticsRow.open(model.settings, router) }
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
