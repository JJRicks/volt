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
//   -voltBarHold <percent>                                     with a charging scene: the track's mark held at that value
//   -voltRender home-plug-in | home-plug-out | home-plug-in-photo   Plug in: the charger plugged in on the parked
//                                                               simulation at 4 s (or pulled out while it charges);
//                                                               -voltPlugAt 0.5 holds the change half way (with
//                                                               -voltPlugLeaving YES, only a leaving: home-plug-out)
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
//   -voltRender rides-empty | rides-three | rides-recording | rides-loading | home-recording | home-undo | home-just-back | home-fade-close | home-fade-ride | home-fade-handoff
//                                                               the Ride page with no rides, with four synthetic rides
//                                                               (three shown), while recording, while a slow library loads
//                                                               (placeholder rows, then the progress line); Home with the
//                                                               recording moment, and with the short-ride Undo bar
//   -voltRender rides-all | ride-detail | ride-graph | ride-compare
//                                                               All rides & compare over five synthetic rides, the newest's
//                                                               details (ride-graph: three series chosen), a comparison
//   -voltRender settings-about                                Settings › About & permissions
//   -voltRender phone-sensors-on | phone-sensors-off | phone-sensors-refused | phone-sensors-recording
//                                                               Ride › Recording settings' Phone sensors (RidesArea; a
//                                                               stand-in for the phone's sensors, no real location)
//   -voltRender auto-save-off | auto-save-choose | auto-save-saving | auto-save-folder | auto-save-save
//                                                               Recording settings' Ride auto-save in each row state
//   -voltRender service | service-off | maintenance | maintenance-off | maintenance-detail | maintenance-done |
//               maintenance-add | maintenance-add-manual        Service and Maintenance with made-up reminders
//   -voltRender maintenance-manual                            Maintenance on with no reminders: the manual's intervals
//   -voltSettingsSheet appearance | textSize | language       with -voltRender settings: that sheet open over Settings
//   -units mi | km | dual, -temperature_unit c | f            the unit settings (UserDefaults' argument domain); likewise
//   -theme, -text_scale, -time_format, -app_language          Settings' choices (renders pass -theme system)
//   -voltRender forget-saved                                  Forget's sheet with a saved backup holding the key
//   -voltRender backup-<step>                                 Back up & restore at one step (BackupRenders)
//   -voltRender battery[-idle|-disconnected|-scheduled|-doneby|-doneby-sheet|-measuring|-result|-invite|-invite-sheet]
//                                                               Battery & charging (BatteryRenders)
//   -voltRender home-edit | home-edit-picker | home-due | page@<HubPages id>   Edit Home, its picker, a check due, a page
//   -voltRender home-find-nearby | connect-report-offer | connect-report-picker   Find it nearby's card, Couldn't connect
//   -voltSimKey <photo key>                                   the simulation answers as a model with that picture (e.g. gt3max)
//   -dashboardLook volt | ios                                 the dashboard's look (also the DEBUG switch's setting)
//   Sheets and dialogs (Dec 5 2026, the sheets parity pass; each opens by itself over its page, nothing answered):
//   -voltRender data-readings-details | widgets-edit-actions@<type> | widgets-capacity-details | widgets-edit-layout-restore
//               home-find-nearby-sheet (-voltFindConfirm YES: its confirmation) | data-backup-ask | controls-caution@<key>
//               battery-test-intro | battery-test-running | battery-measure-offer | battery-missed-start
//               ride-delete | home-odometer-carry-undo | data-storage-clear | charging-page-clear | lab-clear
//               maintenance-delete | maintenance-snooze | maintenance-edit | backup-close
//   -voltRender data-scroll-reset                             Data scrolled down, Service over it, then Service's
//                                                               Diagnostics row (Data's scroll reset, MainActivity.openDiagnostics)

#if DEBUG
import Foundation
import SwiftUI
import VoltKit

extension View {
    /// Renders only: when this launch's -voltRender is one of `screens`, `open` runs once, `after` seconds after the view
    /// first shows (a sheet or a dialog opened as a tap would open it; nothing in it is answered).
    func renderAsk(_ screens: String..., after: Double = 1.5, _ open: @escaping () -> Void) -> some View {
        modifier(RenderAsk(screens: screens, after: after, open: open))
    }
}

private struct RenderAsk: ViewModifier {
    let screens: [String]
    let after: Double
    let open: () -> Void
    @State private var asked = false

    func body(content: Content) -> some View {
        content.onAppear {
            guard !asked, let screen = RenderSetup.current?.screen, screens.contains(screen) else { return }
            asked = true
            DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: open)
        }
    }
}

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

    /// The area's scene for this render (AreaRegistry: each area registers its own), if any.
    var scene: AreaRegistry.Scene? { AreaRegistry.shared.scene(named: screen) }

    func makeModel() -> AppModel {
        // Renders keep their settings (the active scooter, auto_connect) off the real ones.
        let settings = UserDefaults(suiteName: "volt-render")!
        settings.removePersistentDomain(forName: "volt-render")
        let options = scene?.options(screen) ?? AreaRegistry.ModelOptions()
        // Every scene's rides and charges in a temporary root: a scene without its own never opens (or recovers into) the
        // app's real rides and charge recordings (#730 r2 F01).
        let model = AppModel(storage: InMemoryScooterListStorage(options.scooterList), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: options.ridesRoot ?? RenderSetup.defaultRoot())
        options.prepareModel?(model)
        // -voltSimKey <photo key>: the simulation answers as the first simulator model with that picture (ModelRegistry.photo),
        // so a render shows its pictures (store art's photo and drawing pairs).
        if let key = UserDefaults.standard.string(forKey: "voltSimKey"),
           let entry = SimulatorModels.entries.first(where: { ModelRegistry.photo($0.descriptor) == key }) {
            model.chooseSimulatedModel(entry)
        }
        if scene?.savedScooters == true {
            model.store.put(SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                         advertisedPid: "25382", serial: "N2538000US0000001"))
            model.store.put(SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "23452"))
            if let first = model.store.scooters.first {
                try? model.keys.save(RenderSetup.demoKey, for: first.id)
            }
        }
        return model
    }

    /// #738 r2 F01: a render whose scene names no folder of its own (Home's, Settings'...) still keeps its rides, charges
    /// and readings history out of the install's real ones: a temporary folder, emptied for each render.
    static func defaultRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-default", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        return root
    }

    func prepare(model: AppModel, router: Router) {
        scene?.prepare(screen, model, router)
    }
}
/// Renders only: a saved scooter's transport answered by a simulated scooter (the demo key), as if over Bluetooth.
final class RenderSimulatedTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    var peripheral: UUID
    /// The address it advertises (Find it nearby's pick is judged by it), nil for none.
    var address: HardwareAddress?
    private var scooter: SimulatedScooter?
    init(scheduler: SessionScheduler, peripheral: UUID, address: HardwareAddress? = nil) {
        self.scheduler = scheduler; self.peripheral = peripheral; self.address = address
    }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral, hardwareAddress: address) }
    var advertisedPid: String? { "25382" }
    func open() {
        scooter = SimulatedScooter(owner: RenderSetup.demoKey.replacingOccurrences(of: " ", with: ""), style: .aes,
                                   serial: "N2538000US0000001", scheduler: scheduler)
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in self?.events?.transportReady() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { scooter?.close() }
    /// A 0x90 status report (SimulationScene.homeReport's layout): battery (%), the scooter's remaining range (km), unlocked.
    func home(batteryPercent: Int, rangeKm: Int) {
        var d = [UInt8](repeating: 0, count: 19)
        d[2] = 3
        d[3] = UInt8(batteryPercent)
        d[7] = UInt8(rangeKm)
        d[8] = 1
        scooter?.push(0x90, d)
    }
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
