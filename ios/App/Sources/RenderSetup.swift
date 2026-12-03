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
//   -voltRender settings-about                                Settings › About & permissions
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
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
        if ["scooters", "forget", "home-offline", "home-connecting", "settings", "settings-sim",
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
#endif
