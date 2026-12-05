// The ride map's renders (DEBUG only): a ride's details with a synthetic loop round Hagley Park, Christchurch, New
// Zealand (no real ride: made-up fixes, pressure and scooter readings), coloured by each metric, a popup near the
// map's top and bottom, the full-screen map, and a recording that can't be read. With Apple's map: on and following the
// theme, picked dark or light, full screen, the consent step, Map settings (on and off) and About's Online map row.
//
//   -voltRender route-map | route-map-speed | route-map-grade | route-map-accel | route-map-elevation
//   -voltRender route-map-popup-top | route-map-popup-bottom | route-map-full | route-map-unavailable
//   -voltRender route-map-basemap | route-map-basemap-dark | route-map-basemap-light | route-map-basemap-full
//   -voltRender route-map-consent | route-map-settings | route-map-settings-off | route-map-about
//   -voltRender route-map-home | route-map-home-dark | route-map-home-light | route-map-home-off | route-map-home-consent
//     (Home's Just back card, the ride ended 26 minutes ago, with its map on, picked dark or light, off, and asking)
//   -voltRender route-map-settings-card (Map settings with only Map on Home's last ride on)

import SwiftUI
import VoltKit

final class RouteMapArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        #if DEBUG
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-route-map", isDirectory: true)
        r.scene(where: { $0.hasPrefix("route-map") }, savedScooters: true, options: { s in
            try? FileManager.default.removeItem(at: root)
            return AreaRegistry.ModelOptions(ridesRoot: root) { model in
                RouteMapRender.seedMaps(s, model.settings)
                RenderRides.seedHistory(root, newestAgoMs: s.hasPrefix("route-map-home") ? 26 * 60_000 : 2 * 3_600_000)
                if s == "route-map-unavailable" { RouteMapRender.seedUnreadable(root) } else { RouteMapRender.seedLoop(root) }
            }
        }) { s, model, router in
            model.rides.open()
            RouteMapRender.metric = ["speed", "grade", "accel", "elevation"].first { s.hasSuffix("-" + $0) } ?? "power"
            RouteMapRender.popup = s.hasSuffix("-top") ? .top : s.hasSuffix("-bottom") || s.hasSuffix("-full") ? .bottom : nil
            RouteMapRender.expand = s.hasSuffix("-full")
            RouteMapRender.consent = s == "route-map-consent"
            RouteMapRender.mapSettings = s.hasPrefix("route-map-settings")
            RouteMapRender.cardConsent = s == "route-map-home-consent"
            if s.hasPrefix("route-map-home") {
                // The saved scooter last connected Jan 1 2026 00:00 UTC, as the Android parity renders' profile
                // (ParityScreens: lastConnected 1767225600000), so Home's line reads "Disconnected · last seen …" on both.
                if let id = model.activeScooter?.id { AppBackupStorage.markConnected(defaults: model.settings, id, nowMs: 1_767_225_600_000) }
                router.path = []
                return
            }
            if s.hasPrefix("route-map-settings") { router.path = [.ride, .recording]; return }
            if s == "route-map-about" { router.path = [.settings, .about]; return }
            router.path = [.ride, .rides, .rideDetail(RenderRides.historyIds.first ?? "")]
        }
        #endif
    }
}

#if DEBUG
/// What a route-map render shows once the map is on screen.
enum RouteMapRender {
    enum Popup { case top, bottom }
    static var metric: String?
    static var popup: Popup?
    static var expand = false
    /// Opens the consent step from the Basemap switch, as a tap on it would.
    static var consent = false
    /// Opens Map settings from Recording settings' row, as a tap on it would.
    static var mapSettings = false
    /// Opens the consent step from the Just back card's map switch, as a tap on it would.
    static var cardConsent = false

    /// The scene's map settings: Apple's map on and agreed to (the basemap and settings scenes), with a pick or none.
    static func seedMaps(_ s: String, _ defaults: UserDefaults) {
        let on = s.hasPrefix("route-map-basemap") || s == "route-map-settings" || s == "route-map-about"
        let storage = UserDefaultsPrefStorage(defaults)
        if on {
            _ = storage.set(.boolean(true), "app_settings", AppleMaps.enabledKey)
            _ = storage.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        }
        // Home's card: its own switch, on with the consent (not for -off and -consent).
        if (s.hasPrefix("route-map-home") && s != "route-map-home-off" && s != "route-map-home-consent") || s == "route-map-settings-card" {
            _ = storage.set(.boolean(true), "app_settings", AppleMaps.cardKey)
            _ = storage.set(.boolean(true), "app_settings", AppleMaps.explainedKey)
        }
        if s.hasSuffix("-dark") { _ = storage.set(.string(MapStyle.DARK), "app_settings", MapStyle.KEY) }
        if s.hasSuffix("-light") { _ = storage.set(.string(MapStyle.LIGHT), "app_settings", MapStyle.KEY) }
    }

    /// Applies the render's colouring and inspected point to a map that has its size: the point is tapped on the line,
    /// as a rider would.
    static func apply(_ controller: RouteMapController, expand: () -> Void) {
        guard let metric else { return }
        self.metric = nil
        controller.choose(metric)
        let model = controller.model
        model.fitIfNeeded()
        if let popup, !model.points.isEmpty {
            var pick = 0
            for i in model.points.indices {
                let y: Double = model.screenY(model.points[i]), best: Double = model.screenY(model.points[pick])
                if popup == .top ? y < best : y > best { pick = i }
            }
            if model.points.indices.contains(pick) {
                let i = pick
                let p = RouteMapModel.Pointer(id: 0, x: model.screenX(model.points[i]), y: model.screenY(model.points[i]))
                model.down(p)
                model.up(p)
            }
        }
        if self.expand { self.expand = false; expand() }
    }

    /// The newest history ride's phone journal: 14 minutes most of the way round an ellipse in Hagley Park (about 1.2 by 0.66 km), a fix
    /// and a pressure reading every second over a gentle rise, and the scooter's speed and power every second except
    /// while its link was lost (the ride's 40 s Bluetooth gap halfway: power and scooter speed missing there).
    static func seedLoop(_ root: URL) {
        guard let (id, w0, m0, seconds, journal) = open(root) else { return }
        try? journal.start(id, wallMs: w0 + 800, monoMs: m0 + 800)
        let centerLat = -43.5310, centerLon = 172.6205
        let metresPerLat = 111_195.0, metresPerLon = 111_195.0 * cos(centerLat * Double.pi / 180)
        var rows = ""
        for t in 1..<max(2, seconds) {
            let wall = w0 + Int64(t) * 1000, mono = m0 + Int64(t) * 1000
            // Seven eighths of the loop, so the start and the end markers sit apart.
            let angle: Double = 1.75 * Double.pi * Double(t) / Double(seconds)
            let north: Double = 330 * sin(angle), east: Double = 600 * cos(angle)
            let lat: Double = centerLat + north / metresPerLat
            let lon: Double = centerLon + east / metresPerLon
            let wave: Double = 1.6 * sin(Double(t) / 37)
            let speed: Double = 3.6 + wave + 0.6 * sin(Double(t) / 7)
            rows += PhoneRideJournal.row("GPS", wall, mono, [.double(lat), .double(lon), .double(4.0), .double(max(0, speed)),
                                                             .double(0.4), .double(12.0), .double(3.0)])
            rows += PhoneRideJournal.row("PRESSURE", wall + 100, mono + 100, [.double(1013.25 - 0.9 * sin(angle * 2))])
            let lost = t >= seconds / 2 && t < seconds / 2 + 40
            if !lost {
                let kmh: Double = (max(0, speed) * 36).rounded() / 10
                let swing: Double = 380 * sin(Double(t) / 29)
                let hill: Double = 260 * cos(angle * 2)
                let watts: Double = (420 + swing + hill).rounded()
                rows += PhoneRideJournal.row("TELEMETRY", wall + 200, mono + 200, [.double(kmh), .double(watts), .double(80.0 - Double(t) / 60)])
            }
        }
        try? journal.appendBatch(id, journal: rows, motion: "")
        try? journal.stop(id, wallMs: w0 + Int64(seconds) * 1000, monoMs: m0 + Int64(seconds) * 1000)
    }

    /// A phone journal that can't be read (a folder where the file should be): the map's place says Route unavailable.
    static func seedUnreadable(_ root: URL) {
        guard let (id, _, _, _, _) = open(root) else { return }
        let folder = root.appendingPathComponent("phone-rides", isDirectory: true).appendingPathComponent(id + "-phone.csv", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private static func open(_ root: URL) -> (String, Int64, Int64, Int, PhoneRideJournal)? {
        guard let id = RenderRides.historyIds.first,
              let library = try? RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                             heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true)),
              let ride = (try? library.get(id)) ?? nil,
              let journal = try? PhoneRideJournal(directory: root.appendingPathComponent("phone-rides", isDirectory: true)) else { return nil }
        return (id, ride.startWallMs, ride.startMonotonicMs, Int(ride.elapsedMs / 1000), journal)
    }
}
#endif
