// DEBUG builds only: launch arguments that open one screen with made-up data, for simulator renders and UI checks
// (the Simulator has no Bluetooth). Nothing here reaches a Release build, the Keychain or the saved-scooter list:
// a render runs on in-memory storage.
//
//   -voltRender scooters | forget | add | key | replace | dashboard | more | stale | more-stale      the screen to open
//   -voltRender controls | controls@<page> | lock-locked | lock-unlocked | lock-pending | lock-refused | lock-notconfirmed |
//               lock-disconnected                             the Controls page (scrolled to a page's section), the lock bar
//   -voltRender charging-early | charging-mid | charging-top    the dashboard while charging: 22% to 100%, 55% to an
//                                                               80% limit, 96.5% to 100% in the tapering finish
//   -voltRender charging-mid-note                              charging-mid with the time tile's long-press note open
//   -voltRender controls-lastknown@<page>                      Controls after a status that lacks Low Battery Mode's
//                                                               field (from ~2 s; the next status read shows it)
//   -voltRender controls-lastknown-speed@<page>                the same from Maximum speed's field on (its card grey)
//   -voltRender units                                         the Units settings page
//   -voltRender home-empty | home-offline | home-connecting    Home with no saved scooter (Welcome), with a saved
//                                                               scooter not connected (auto_connect off), and connecting
//   -voltRender bluetooth-off | bluetooth-denied | bluetooth-unsupported   Home for a saved scooter while Bluetooth is
//                                                               off, not allowed or missing (a stand-in transport says so)
//   -voltRender settings | settings-sim | developer            Settings (simulating: its Developer options value), and
//                                                               Developer options while simulating
//   -voltRender home-paused | home-note                       Home for a saved scooter (a simulated scooter behind a
//                                                               stand-in transport): its connection ended by the
//                                                               background stop (last readings, "Paused in background"),
//                                                               and connected again with a refused attempt's held note
//   -voltRender rides-empty | rides-three | rides-recording | rides-loading | home-recording | home-undo
//   -voltRender rides-all | ride-detail | ride-graph | ride-compare
//                                                               All rides & compare over five synthetic rides, the newest's
//                                                               details (ride-graph: three series chosen), a comparison
//                                                               the Ride page with no rides, with four synthetic rides
//                                                               (three shown), while recording, while a slow library loads
//                                                               (placeholder rows, then the progress line); Home with the
//                                                               recording moment, and with the short-ride Undo bar
//   -voltRender settings-about                                Settings › About & permissions
//   -voltRender phone-sensors-on | phone-sensors-off | phone-sensors-refused | phone-sensors-recording
//                                                               Ride › Recording settings' Phone sensors: the defaults with
//                                                               location allowed, both switches off, location refused,
//                                                               and while a ride records (Next ride); a stand-in for the
//                                                               phone's sensors (RenderPhoneHardware), no real location
//   -voltRender service | service-off | maintenance | maintenance-off | maintenance-detail | maintenance-done |
//               maintenance-add | maintenance-add-manual        Service and Maintenance with made-up reminders
//   -voltRender maintenance-manual                            Maintenance on with no reminders: the manual's intervals
//   -voltSettingsSheet appearance | textSize | language       with -voltRender settings: that sheet open over Settings
//   -units mi | km | dual, -temperature_unit c | f            the unit settings (UserDefaults' argument domain); likewise
//   -theme, -text_scale, -time_format, -app_language          Settings' choices (renders pass -theme system)
//   -voltRender battery[-idle|-disconnected|-scheduled|-doneby|-doneby-sheet|-measuring|-result]   Battery & charging
//                                                               (BatteryRenders)
//   -dashboardLook volt | ios                                 the dashboard's look (also the DEBUG switch's setting)

#if DEBUG
import Foundation
import VoltKit

struct RenderSetup {
    let screen: String

    static let current: RenderSetup? = {
        guard let screen = UserDefaults.standard.string(forKey: "voltRender"), !screen.isEmpty else { return nil }
        return RenderSetup(screen: screen)
    }()

    /// The key the "key" render types (ProtocolTest's identity, ParityExport.TEST_IDENTITY: no real scooter's).
    static let demoKey = "8600 1234 5678"
    /// The "replace" render's key waiting for the owner check (made up).
    static let waitingKey = "ABCD EF01 2345"

    func makeModel() -> AppModel {
        // Renders keep their settings (the active scooter, auto_connect) off the real ones.
        let settings = UserDefaults(suiteName: "volt-render")!
        settings.removePersistentDomain(forName: "volt-render")
        let rides = screen.hasPrefix("rides-") || screen.hasPrefix("ride-") || screen.hasPrefix("phone-sensors")
            || ["home-recording", "home-undo"].contains(screen)
        let ridesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-rides", isDirectory: true)
        if rides { try? FileManager.default.removeItem(at: ridesRoot) }
        let phone = screen.hasPrefix("phone-sensors") ? RenderPhoneHardware(refused: screen == "phone-sensors-refused") : nil
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: rides ? ridesRoot : nil, phoneHardware: phone)
        if screen.hasPrefix("phone-sensors") {
            // The page's switches read the app's defaults (@AppStorage), the recorder the model's: both, every scene.
            let on = screen != "phone-sensors-off"
            for defaults in [settings, UserDefaults.standard] {
                defaults.set(on, forKey: PrefsRegistry.App.phoneGps.name)
                defaults.set(on, forKey: PrefsRegistry.App.phoneMotion.name)
            }
        }
        if rides {
            if screen == "rides-three" || screen == "rides-loading" { RenderRides.seed(ridesRoot) }
            if screen == "rides-all" || screen.hasPrefix("ride-") { RenderRides.seedHistory(ridesRoot) }
            if screen == "rides-loading" { model.rides.beforeEachRead = { Thread.sleep(forTimeInterval: 1.2) } }
        }
        if rides || ["scooters", "forget", "home-offline", "home-connecting", "settings", "settings-sim",
            "bluetooth-off", "bluetooth-denied", "bluetooth-unsupported", "home-paused", "home-note"].contains(screen)
            || screen.hasPrefix("service") || screen.hasPrefix("maintenance") {
            model.store.put(SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                         advertisedPid: "25382", serial: "N2538000US0000001"))
            model.store.put(SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "23452"))
            if let first = model.store.scooters.first {
                try? model.keys.save(RenderSetup.demoKey, for: first.id)
            }
        }
        return model
    }

    func prepare(model: AppModel, router: Router) {
        switch screen {
        case "add":
            model.bluetooth.showDemoSightings()
            router.path = [.add]
        case "key":
            model.bluetooth.showDemoSightings()
            router.path = [.add, .addKey(model.bluetooth.sightings[0].id)]
        case "replace":
            // A saved scooter with a new key still waiting for its owner check; the key screen then saves another key.
            model.bluetooth.showDemoSightings()
            let s = model.bluetooth.sightings[0]
            let saved = SavedScooter(name: "Commuter", peripheralID: s.id, hardwareAddress: s.address?.text, advertisedPid: s.advertisedPid ?? "")
            model.store.put(saved)
            try? model.keys.save(RenderSetup.demoKey, for: saved.id)
            try? model.keys.savePending(RenderSetup.waitingKey, for: saved.id)
            router.path = [.add, .addKey(s.id)]
        case "dashboard", "lock-locked":
            model.startSimulation()
            router.path = []
        case "charging-early", "charging-mid", "charging-top", "charging-mid-note":
            let charge = screen == "charging-early" ? SimulationScene.Charge(startPercent: 22.3, limit: 100)
                : screen.hasPrefix("charging-mid") ? SimulationScene.Charge(startPercent: 55.4, limit: 80)
                : SimulationScene.Charge(startPercent: 96.5, limit: 100)
            model.startSimulation(charge: charge)
            router.path = []
        case "more":
            model.startSimulation()
            router.path = [.moreReadings]
        case "units":
            router.path = [.settings, .units]
        case "scooters":
            router.path = [.settings, .scooters]
        case "settings":
            router.path = [.settings]
        case "settings-about":
            router.path = [.settings, .about]
        case "settings-sim":
            model.startSimulation()
            router.path = [.settings]
        case "developer":
            model.startSimulation()
            router.path = [.settings, .developer]
        case "bluetooth-off", "bluetooth-denied", "bluetooth-unsupported":
            let why: BluetoothAvailability = screen == "bluetooth-off" ? .off : screen == "bluetooth-denied" ? .unauthorized : .unsupported
            model.makeTransport = { _, _ in UnavailableTransport(why) }
            if let id = model.activeScooter?.id { model.connect(id) }
        case "home-paused", "home-note":
            // A saved scooter answered by a simulated one. home-paused: connected, then the background stop's pause.
            // home-note: the first attempt finds another scooter (no key, a note), the next one connects.
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { break }
            var transport: RenderSimulatedTransport?
            model.makeTransport = { _, scheduler in
                let t = RenderSimulatedTransport(scheduler: scheduler, peripheral: screen == "home-note" ? UUID() : peripheral)
                transport = t
                return t
            }
            let c = model.connect(saved.id)
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            if screen == "home-paused" {
                at(3) { c?.pause() }
            } else {
                at(2) { transport?.peripheral = peripheral; model.connect(saved.id) }
            }
        case "home-connecting":
            // Bluetooth in the Simulator never finds the scooter: the connection stays in its first, busy phase.
            if let id = model.activeScooter?.id { model.connect(id) }
        case "stale", "more-stale", "lock-disconnected":
            // The simulation's link ends after a few seconds: last-known values, "Disconnected · last seen".
            let c = model.startSimulation()
            router.path = screen == "more-stale" ? [.moreReadings] : []
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.close() }
        case let s where s == "controls" || s.hasPrefix("controls@"):
            model.startSimulation()
            router.path = [.controls]
        case let s where s.hasPrefix("controls-lastknown@") || s.hasPrefix("controls-lastknown-speed@"):
            // A status too short for Low Battery Mode's field (offset 32), or (-speed) for every field from Maximum
            // speed's (offset 25), after one that had them: their last known values.
            let c = model.startSimulation()
            router.path = [.controls]
            let keep = s.hasPrefix("controls-lastknown-speed@") ? 26 : 33
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let scene = c.simulationScene, let status = scene.scooter.replies[.vehicle] {
                    scene.scooter.replies[.vehicle] = Array(status.prefix(keep))
                }
            }
        case "lock-unlocked", "lock-pending", "lock-refused", "lock-notconfirmed":
            // The lock bar's states, through the real gated path on the simulated scooter.
            let c = model.startSimulation()
            router.path = []
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            switch screen {
            case "lock-unlocked": at(2) { c.lock(false) }
            case "lock-pending":
                // The scooter never answers the write: the bar waits (and would end "not confirmed" after 6.5 s).
                at(2) { c.simulationScene?.scooter.acknowledgesChanges = false; c.lock(false) }
            case "lock-refused":
                at(1.5) { c.lock(false) }
                at(3) { c.simulationScene?.speedRaw = 120 }
                at(4.5) { c.lock(true) }
            default:
                at(1.5) { c.simulationScene?.scooter.acknowledgesChanges = false; c.lock(false) }
            }
        case let s where s.hasPrefix("service") || s.hasPrefix("maintenance"):
            // Service and Maintenance with made-up reminders (MaintenanceRenderSeed); "-off" with reminders off.
            MaintenanceRenderSeed.seed(model, on: !s.hasSuffix("-off"), reminders: s != "maintenance-manual")
            router.path = s.hasPrefix("service") ? [.service] : [.service, .maintenance]
            if s == "maintenance-detail" { router.maintenanceSheet = .detail("brakes") }
            if s == "maintenance-done" { router.maintenanceSheet = .markDone("brakes") }
            if s == "maintenance-add" { router.maintenanceSheet = .add(nil) }
            if s == "maintenance-add-manual" { router.maintenanceSheet = .add(MaintenanceDefaults.brakes) }
        case let s where s == "rides-all" || s.hasPrefix("ride-"):
            // All rides & compare's scenes (RenderRides.seedHistory): the list, a ride's details and chart, a comparison.
            model.rides.open()
            UserDefaults.standard.set(s == "ride-graph" ? "power_w,speed_kmh,voltage_v" : "power_w,speed_kmh", forKey: "ride_chart_series")
            if s == "ride-compare" { model.rides.comparisonChoice = Array(RenderRides.historyIds.prefix(2)); RenderRides.openComparison = true }
            let detail = s == "ride-detail" || s == "ride-graph"
            router.path = detail ? [.ride, .rides, .rideDetail(RenderRides.historyIds.first ?? "")] : [.ride, .rides]
        case "phone-sensors-on", "phone-sensors-off", "phone-sensors-refused":
            model.rides.open()
            router.path = [.ride, .recording]
        case let s where s.hasPrefix("rides-") || s == "home-recording" || s == "home-undo" || s == "phone-sensors-recording":
            // A saved scooter answered by a simulated one, riding: its speed and odometer pushed every second.
            guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { break }
            var transport: RenderSimulatedTransport?
            model.makeTransport = { _, scheduler in
                let t = RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral)
                transport = t
                return t
            }
            model.connect(saved.id)
            model.rides.open()
            router.path = s.hasPrefix("rides-") ? [.ride] : s == "phone-sensors-recording" ? [.ride, .recording] : []
            var odometer = 12_340
            let pushes = Timer(timeInterval: 1, repeats: true) { _ in
                odometer += 1
                transport?.ride(speedTenths: s == "home-undo" ? 0 : 184, odometerTenths: odometer)
                model.rides.linkChanged()
            }
            RunLoop.main.add(pushes, forMode: .common)
            func at(_ seconds: Double, _ work: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work) }
            if s == "rides-recording" || s == "home-recording" || s == "home-undo" || s == "phone-sensors-recording" { at(1.5) { model.rides.start() } }
            if s == "home-undo" { at(3) { model.rides.stop() } }
        case "forget":
            router.path = [.settings, .scooters]
            #if DEBUG
            router.renderForget = model.store.scooters.first?.id
            #endif
        case let s where s.hasPrefix("battery"):
            BatteryRenders.prepare(s, model: model, router: router)
        default:
            break
        }
    }
}
/// Renders only: a saved scooter's transport answered by a simulated scooter (the demo key), as if over Bluetooth.
final class RenderSimulatedTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    var peripheral: UUID
    private var scooter: SimulatedScooter?
    init(scheduler: SessionScheduler, peripheral: UUID) { self.scheduler = scheduler; self.peripheral = peripheral }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral) }
    var advertisedPid: String? { "25382" }
    func open() {
        scooter = SimulatedScooter(owner: RenderSetup.demoKey.replacingOccurrences(of: " ", with: ""), style: .aes,
                                   serial: "N2538000US0000001", scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
    /// A 0x92 ride report: speed (0.1 km/h) and odometer (0.1 km).
    func ride(speedTenths: Int, odometerTenths: Int) {
        var d = [UInt8](repeating: 0, count: 19)
        d[1] = 67
        d[2] = speedTenths > 0 ? 1 : 0
        d[3] = UInt8(speedTenths & 255)
        d[4] = UInt8((speedTenths >> 8) & 255)
        let odo = UInt32(odometerTenths)
        d[13] = UInt8(odo & 255)
        d[14] = UInt8((odo >> 8) & 255)
        for i in 0..<4 {
            let shift = UInt32(8 * i)
            d[15 + i] = UInt8((odo >> shift) & 255)
        }
        scooter?.push(0x92, d)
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
    static func seedHistory(_ root: URL) {
        guard let library = try? RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                             heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true)) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let day: Int64 = 86_400_000
        let starts: [Int64] = [now - 12 * day, now - 5 * day, now - 3 * day, now - day - 5 * 3_600_000, now - 2 * 3_600_000]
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
                try? library.sample(wallMs: start + ms, monoMs: ms, readings: readings)
                t += 2
            }
            _ = try? library.stop(wallMs: start + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
            if !names[i].isEmpty { try? library.rename(id: id, name: names[i]) }
            ids.append(id)
        }
        historyIds = ids.reversed()
    }
}

/// Renders only: a transport whose Bluetooth is off, not allowed or missing (what CoreBluetooth reports).
final class UnavailableTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let why: BluetoothAvailability
    init(_ why: BluetoothAvailability) { self.why = why }
    var link: ScooterLink { fatalError("never ready") }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { nil }
    var advertisedPid: String? { nil }
    func open() { DispatchQueue.main.async { [weak self] in guard let self else { return }; self.events?.transportUnavailable(self.why) } }
    func attach(_ session: Session) {}
    func shutdown() {}
}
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
    func stop() {}
}
#endif
