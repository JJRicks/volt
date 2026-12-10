// Ride (HubPages.RIDE): the Ride page, its Home subject, the short-ride Undo bar and ride messages over every page,
// and the ride renders.

import SwiftUI
import VoltKit

extension Route {
    /// HubPages.RIDE: the Ride page (RidesScreen's summary).
    static let ride = Route(HubPages.ride)
    /// HubPages.RIDE_RIDES: All rides & compare.
    static let rides = Route(HubPages.rideRides)
    /// A ride's details (under All rides & compare, or from the Ride page's recent rides).
    static func rideDetail(_ id: String) -> Route { Route(rideDetailPage, item: id) }
    static let rideDetailPage = "ride.rides.detail"
    /// HubPages.RIDE_RECORDING: Recording settings (the phone sensors).
    static let recording = Route(HubPages.rideRecording)
}

final class RidesArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.ride.page) { _ in RidePageView() }
        r.page(Route.rides.page) { _ in AllRidesView() }
        r.page(Route.rideDetailPage) { route in RideDetailView(id: route.item ?? "") }
        r.page(Route.recording.page) { _ in RecordingSettingsView() }
        r.subject(HubPages.ride, opens: .ride, summary: { $0.rideSummary() })
        // The short-ride Undo bar and the ride messages, over every page (ShortRideUndoBar sits in the window's decor).
        r.root { content in content.overlay(alignment: .bottom) { RideOverlay() } }
        #if DEBUG
        let ridesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-rides", isDirectory: true)
        r.scene(where: { $0 == "rides-all" || $0.hasPrefix("ride-") }, savedScooters: true, options: { s in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { _ in
                // …-temperature: the rides record battery temperatures (the Battery temperature line, #969).
                RenderRides.seedHistory(ridesRoot, temperatures: s.hasSuffix("-temperature"))
                // …-phone: the ride has a synthetic phone recording (open ocean), drawn in the full chart.
                if s.hasSuffix("-phone") { RenderPhoneHardware.seedPhoneRide(ridesRoot) }
                // ride-list-routes: All rides with three rides' synthetic routes (open ocean) and two without GPS.
                if s == "ride-list-routes" { RenderRides.seedRoutes(ridesRoot) }
            }
        }) { s, model, router in
            // All rides & compare's scenes (RenderRides.seedHistory): the list, a ride's details and chart, a comparison.
            model.rides.open()
            let chosen: [String] = s == "ride-graph" || s.hasSuffix("-several") ? ["power_w", "speed_kmh", "voltage_v"]
                : s.hasSuffix("-one") ? ["power_w"] : s.hasSuffix("-phone") ? ["speed_kmh", "gps_speed", "elevation"]
                : s.hasSuffix("-temperature") ? ["power_w", "temperature_c"] : ["power_w", "speed_kmh"]
            model.rides.settings.set(chosen, forKey: "ride_chart_series")
            if s == "ride-compare" { model.rides.comparisonChoice = Array(RenderRides.historyIds.prefix(2)); RenderRides.openComparison = true }
            let detail = s == "ride-detail" || s.hasPrefix("ride-graph") || s == "ride-delete" || s.hasPrefix("ride-export") || s.hasPrefix("ride-chart-full")
            router.path = detail ? [.ride, .rides, .rideDetail(RenderRides.historyIds.first ?? "")] : [.ride, .rides]
        }
        // Ride › Recording settings' Phone sensors: the defaults with location allowed, both switches off, location refused,
        // and while a ride records (Next ride). The phone's sensors are a stand-in (RenderPhoneHardware): no real location.
        // A ride's details with a phone recording (synthetic, open ocean): Phone & route and the chart's GPS speed and
        // elevation beside wheel speed.
        r.scene(where: { $0 == "phone-sensors-ride" }, savedScooters: true, options: { _ in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { model in
                RenderRides.seedHistory(ridesRoot)
                RenderPhoneHardware.seedPhoneRide(ridesRoot)
                RenderPhoneHardware.prepare("phone-sensors-on", model)
            }
        }) { _, model, router in
            model.rides.open()
            model.rides.settings.set(["speed_kmh", "gps_speed", "elevation"], forKey: "ride_chart_series")
            router.path = [.ride, .rides, .rideDetail(RenderRides.historyIds.first ?? "")]
        }
        // Ride auto-save's rows in each state (RideAutoSaveSection): off, on with no folder here, saving to a folder in the
        // app's own Documents ("VoltRides", a stand-in for one the picker gave), the folder gone, a write that failed.
        r.scene(where: { $0.hasPrefix("auto-save-") }, savedScooters: true, options: { _ in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { _ in }
        }) { screen, model, router in
            let runner = model.rides.autoExport
            runner.set(on: false)
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("VoltRides", isDirectory: true)
            try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            switch screen {
            case "auto-save-choose": model.settings.set(true, forKey: RideAutoExport.on)
            case "auto-save-saving": try? runner.keep(docs, turnOn: true)
            case "auto-save-folder": try? runner.keep(docs, turnOn: true); model.settings.set(RideAutoExport.Problem.FOLDER.id, forKey: RideAutoExport.problem)
            case "auto-save-save": try? runner.keep(docs, turnOn: true); model.settings.set(RideAutoExport.Problem.SAVE.id, forKey: RideAutoExport.problem)
            default: break
            }
            model.rides.open()
            router.path = [.ride, .recording]
        }
        r.scene(where: { ["phone-sensors-on", "phone-sensors-off", "phone-sensors-refused"].contains($0) }, savedScooters: true, options: { screen in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { model in RenderPhoneHardware.prepare(screen, model) }
        }) { _, model, router in
            model.rides.open()
            router.path = [.ride, .recording]
        }
        r.scene(where: { ($0.hasPrefix("rides-") && $0 != "rides-all") || $0 == "home-recording" || $0 == "home-undo" || $0 == "home-undo-kept" || $0.hasPrefix("riding-undo")
                         || $0 == "phone-sensors-recording" || $0 == "home-just-back" || $0.hasPrefix("home-fade-") },
                savedScooters: true, options: { screen in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { model in
                if screen == "rides-three" || screen == "rides-loading" { RenderRides.seed(ridesRoot) }
                // Home's Just back: the newest ride ended 12 minutes ago, with its phone journal's route.
                if screen == "home-just-back" || screen == "home-fade-close" || screen == "home-fade-ride" {
                    RenderRides.seedHistory(ridesRoot, newestAgoMs: 26 * 60_000)
                    RenderPhoneHardware.seedPhoneRide(ridesRoot)
                }
                if screen == "rides-loading" { model.rides.beforeEachRead = { Thread.sleep(forTimeInterval: 1.2) } }
                if screen == "phone-sensors-recording" { RenderPhoneHardware.prepare(screen, model) }
            }
        }) { s, model, router in
            // A saved scooter answered by a simulated one, riding: its speed and odometer pushed every second.
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
            var transport: RenderSimulatedTransport?
            model.makeTransport = { _, scheduler in
                let t = RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral)
                transport = t
                return t
            }
            model.connect(saved.id)
            model.rides.open()
            // rides-recording-all: All rides while a ride records (its live card above Compare two rides).
            router.path = s == "rides-recording-all" ? [.ride, .rides] : s.hasPrefix("rides-") ? [.ride]
                : s == "phone-sensors-recording" ? [.ride, .recording] : []
            var odometer = 12_340
            let pushes = Timer(timeInterval: 1, repeats: true) { _ in
                odometer += 1
                // Home's recording moment: a speed that changes, so its ribbon draws a line (RecordingFit.trace).
                let parked = s == "home-undo" || s == "home-undo-kept" || s.hasPrefix("riding-undo") || s == "home-just-back" || s == "home-fade-close" || s == "home-fade-ride"
                let speed = parked ? 0 : s == "home-recording" ? Int(184 + 70 * sin(Double(odometer) / 6)) : 184
                transport?.ride(speedTenths: speed, odometerTenths: odometer)
                model.rides.linkChanged()
            }
            RunLoop.main.add(pushes, forMode: .common)
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            // …-undo-kept: the bar's Undo tapped after its tap guard, so "Ride kept" shows (owner, Dec 10 2026).
            let kept = s.hasSuffix("-undo-kept")
            let undo = s.hasSuffix("-undo") || s == "riding-undo-night" || kept
            if s.hasPrefix("rides-recording") || s == "home-recording" || undo || s == "phone-sensors-recording" { at(1.5) { model.rides.start() } }
            // riding-undo: the too-short ride's Undo bar over riding mode, at the top (ShortRideUndoBar's atTop);
            // riding-undo-night: the same with night vision on (the bar takes riding mode's night look, #801 r1 F06).
            if s == "riding-undo-night" { model.settings.set(NightSchedule.ON, forKey: NightSchedule.MODE_KEY) }
            if s.hasPrefix("riding-undo") { at(2) { RidingHost.shared.open(model) } }
            if undo { at(3) { model.rides.stop() } }
            if kept { at(4.5) { if let offer = model.rides.undoOffer { model.rides.undoTapped(offer.rideId, shownMs: 0) } } }
            // Home's crossfades (held part way by -voltFadeAt): Just back closed by its X, a ride starting over it, and the
            // recording handing off to its ride's Just back.
            if s == "home-fade-close" {
                at(6) { UserDefaults.standard.set(model.rides.rides.first?.id ?? "", forKey: PrefsRegistry.App.homeJustBackDismissed.name) }
            }
            if s == "home-fade-ride" || s == "home-fade-handoff" { at(s == "home-fade-ride" ? 6 : 1.5) { model.rides.start() } }
            if s == "home-fade-handoff" { at(26) { model.rides.stop() } }
        }
        #endif
    }
}

#if DEBUG
/// Renders only: the phone's sensors as a stand-in (location allowed or refused, a barometer, device motion) that never
/// starts CoreLocation or CoreMotion, so no render can hold a real position.
final class RenderPhoneHardware: PhoneSensorHardware {
    let refused: Bool
    init(refused: Bool) { self.refused = refused }
    var locationPermitted: Bool { !refused }
    var locationUndecided: Bool { false }
    var hasBarometer: Bool { true }
    var motion: PhoneMotionKind { .device }
    func locationServicesOn() -> Bool { true }
    func askLocation(_ answered: @escaping (Bool) -> Void) { answered(!refused) }
    func start(location: Bool, pressure: Bool, motion: Bool, sink: PhoneSensorSink) {}
    func startLocation(sink: PhoneSensorSink) {}
    func stop() {}

    /// The newest history ride's phone journal: a fix and a pressure reading every second, heading north-east at about
    /// 20 km/h over a gentle rise and fall, in the open ocean near 0.5 N, 160 W (no real place).
    static func seedPhoneRide(_ root: URL) {
        guard let id = RenderRides.historyIds.first,
              let library = try? RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                             heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true)),
              let ride = (try? library.get(id)) ?? nil,
              let journal = try? PhoneRideJournal(directory: root.appendingPathComponent("phone-rides", isDirectory: true)) else { return }
        let w0 = ride.startWallMs, m0 = ride.startMonotonicMs, seconds = Int(ride.elapsedMs / 1000)
        try? journal.start(id, wallMs: w0 + 800, monoMs: m0 + 800)
        var rows = ""
        for t in 1..<max(2, seconds) {
            let wall = w0 + Int64(t) * 1000, mono = m0 + Int64(t) * 1000
            let step = Double(t) * 5.5 / 111_195.0
            let speed = 5.5 + 1.5 * sin(Double(t) / 40)
            rows += PhoneRideJournal.row("GPS", wall, mono, [.double(0.5 + step), .double(-160.0 + step * 0.6), .double(4.0), .double(speed),
                                                              .double(0.4), .double(12.0 + 6 * sin(Double(t) / 150)), .double(3.0)])
            rows += PhoneRideJournal.row("PRESSURE", wall + 100, mono + 100, [.double(1013.25 - 0.7 * sin(Double(t) / 150))])
        }
        try? journal.appendBatch(id, journal: rows, motion: "")
        try? journal.stop(id, wallMs: w0 + Int64(seconds) * 1000, monoMs: m0 + Int64(seconds) * 1000)
    }

    /// A phone-sensors scene: the stand-in, and the two switches (the page reads the app's defaults, the recorder the
    /// model's: both).
    static func prepare(_ screen: String, _ model: AppModel) {
        model.phone.useRenderHardware(RenderPhoneHardware(refused: screen == "phone-sensors-refused"))
        let on = screen != "phone-sensors-off"
        for defaults in [model.settings, UserDefaults.standard] {
            defaults.set(on, forKey: PrefsRegistry.App.phoneGps.name)
            defaults.set(on, forKey: PrefsRegistry.App.phoneMotion.name)
        }
    }
}

/// Renders only: four synthetic finished rides (today, yesterday, three days ago and twelve days ago), each a few
/// minutes of made-up readings, so the Ride page shows its three recent rides and every totals tile.
enum RenderRides {
    static func seed(_ root: URL) {
        guard let library = try? RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                             heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true)) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let day: Int64 = 86_400_000
        let starts: [Int64] = [now - 2 * 3_600_000, now - day - 5 * 3_600_000, now - 3 * day, now - 12 * day]
        let minutes = [14, 22, 9, 31]
        for (i, start) in starts.enumerated() {
            guard (try? library.start(scooterId: "render-scooter", label: "", wallMs: start, monoMs: 0)) != nil else { continue }
            let seconds = minutes[i] * 60
            for t in stride(from: 0, to: seconds, by: 2) {
                let ms = Int64(t) * 1000
                let km = 100.0 + Double(t) * 0.0055
                let battery = 80.0 - Double(t) / Double(seconds) * Double(6 + i * 3)
                let readings: [(key: String, reading: RideJournal.Reading?)] = [
                    ("speed_kmh", RideJournal.Reading(number: 19.8, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: km, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: battery.rounded(), sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("voltage_v", RideJournal.Reading(number: 52.1, unit: "V", sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("current_a", RideJournal.Reading(number: 6.4, unit: "A", sourceCmd: 0x72, updatedMonoMs: ms))]
                try? library.sample(wallMs: start + ms, monoMs: ms, readings: readings)
            }
            _ = try? library.stop(wallMs: start + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
        }
    }
}

extension RenderRides {
    /// The history scenes' rides, newest first.
    nonisolated(unsafe) static var historyIds: [String] = []
    /// ride-compare: All rides opens with its comparison sheet.
    nonisolated(unsafe) static var openComparison = false

    /// Renders only: five synthetic rides for All rides & compare, with readings that move (so the chart has shape),
    /// a Bluetooth gap in the newest, a name on two, and one too short for an energy figure.
    static func seedHistory(_ root: URL, newestAgoMs: Int64 = 2 * 3_600_000, temperatures: Bool = false) {
        guard let library = try? RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                             heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true)) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let day: Int64 = 86_400_000
        let starts: [Int64] = [now - 12 * day, now - 5 * day, now - 3 * day, now - day - 5 * 3_600_000, now - newestAgoMs]
        let minutes = [31, 1, 9, 22, 14]
        let names = ["", "", "Hill loop", "", "Commute home"]
        var ids: [String] = []
        for (i, start) in starts.enumerated() {
            guard let id = try? library.start(scooterId: "render-scooter", label: "", wallMs: start, monoMs: 0) else { continue }
            let seconds = minutes[i] * 60
            var km = 100.0 + Double(i) * 20
            var t = 0
            while t < seconds {
                // The newest ride loses Bluetooth for 40 s halfway.
                if i == 4 && t == seconds / 2 {
                    try? library.markGap(wallMs: start + Int64(t) * 1000, monoMs: Int64(t) * 1000, reason: "Bluetooth disconnected")
                    t += 40
                    continue
                }
                let ms = Int64(t) * 1000
                let phase = Double(t)
                let speed = max(0, 20 + 7 * sin(phase / 45) + 3 * sin(phase / 9))
                km += speed / 3600 * 2
                let current = max(-2, 7 + 6 * sin(phase / 30) + 2 * sin(phase / 7))
                let volts = 53.4 - phase / Double(seconds) * 1.8 - current * 0.05
                let battery = 84.0 - phase / Double(seconds) * Double(5 + i * 2)
                let readings: [(key: String, reading: RideJournal.Reading?)] = [
                    ("speed_kmh", RideJournal.Reading(number: (speed * 10).rounded() / 10, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: (km * 100).rounded() / 100, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("battery_percent", RideJournal.Reading(number: battery.rounded(), sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("voltage_v", RideJournal.Reading(number: (volts * 100).rounded() / 100, unit: "V", sourceCmd: 0x72, updatedMonoMs: ms)),
                    ("current_a", RideJournal.Reading(number: (current * 100).rounded() / 100, unit: "A", sourceCmd: 0x72, updatedMonoMs: ms))]
                // The battery warming through the ride, read every 10 s.
                let warm: [(key: String, reading: RideJournal.Reading?)] = temperatures && t % 10 == 0
                    ? [("temperature_c", RideJournal.Reading(number: (18 + phase / Double(seconds) * 9 + sin(phase / 60)).rounded(),
                                                             sourceCmd: 0x72, updatedMonoMs: ms))] : []
                try? library.sample(wallMs: start + ms, monoMs: ms, readings: readings + warm)
                t += 2
            }
            _ = try? library.stop(wallMs: start + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
            if !names[i].isEmpty { try? library.rename(id: id, name: names[i]) }
            ids.append(id)
        }
        historyIds = ids.reversed()
    }

    /// Renders only (ride-list-routes): phone journals for three of the history rides, each a different synthetic shape
    /// (a loop, an out-and-back with a turn, a long north-south run) far out in the open ocean (0.5 N, 160 W: no real
    /// place), with a few fixes too inaccurate to keep; the other two rides have no GPS, so their rows keep the glyph.
    static func seedRoutes(_ root: URL) {
        guard historyIds.count >= 5,
              let journal = try? PhoneRideJournal(directory: root.appendingPathComponent("phone-rides", isDirectory: true)) else { return }
        let shapes: [(String, (Double) -> (Double, Double))] = [
            (historyIds[0], { t in (0.5 + 0.004 * sin(t * 2 * .pi) + 0.001 * sin(t * 6 * .pi), -160.0 + 0.006 * (1 - cos(t * 2 * .pi))) }),
            (historyIds[2], { t in t < 0.5 ? (0.5 + t * 0.01, -160.0 + t * 0.004) : (0.505 + (t - 0.5) * 0.002, -159.998 + (t - 0.5) * 0.014) }),
            (historyIds[3], { t in (0.5 + t * 0.03, -160.0 + 0.002 * sin(t * 5 * .pi)) })]
        for (id, shape) in shapes {
            try? journal.start(id, wallMs: 1_000, monoMs: 0)
            var rows = ""
            for i in 0..<240 {
                let (lat, lon) = shape(Double(i) / 239)
                let accuracy = i % 31 == 7 ? 60.0 : 4.0 + Double(i % 5)
                rows += PhoneRideJournal.row("GPS", 1_000 + Int64(i) * 1000, Int64(i) * 1000,
                                             [.double(lat), .double(lon), .double(accuracy), .double(5.5), .double(0.4), .double(12.0), .double(3.0)])
            }
            try? journal.appendBatch(id, journal: rows, motion: "")
            try? journal.stop(id, wallMs: 241_000, monoMs: 240_000)
        }
    }
}
#endif
