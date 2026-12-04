// DEBUG only: the Security page's renders (-voltRender security-…), on RenderSetup's in-memory model. A saved UT5 MAX
// answered by a simulated scooter behind a stand-in transport (no radio); every key and PIN is made up.
//
//   security-unread                  connected, the PIN not read yet (step 1 red, Read PIN state)
//   security-pin-off | security-pin-on                       the PIN read: set but off, or on (step 1 green)
//   security-proximity-on            PIN on and proximity unlock reading on (the pairing-unknown note, Off allowed)
//   security-changing                a PIN change waiting for the scooter (the spinner, "Applying pin…")
//   security-refused                 a tap refused before a motion report: Android's words on the page
//   security-offline                 not connected (the lock bar's Connect, rows dimmed)
//   security-sim                     the simulation: a tap's "unavailable in simulation" words
//   security-setpin | security-setpin-repeat | security-setpin-mismatch    Set handlebar PIN: step 1 with two digits,
//                                    step 2 with four, back at step 1 after a mismatch
//   security-guide | security-pair   Unlock without phone; the iPhone's pairing note
//   security-release | security-release-saved   My scooters' Release sheet: backup first, then with a saved backup
//   security-held                    the held-release sheet over Home (a release that went out unconfirmed)

#if DEBUG
import Foundation
import VoltKit

enum SecurityRenderScenes {
    static func register(_ r: AreaRegistry) {
        r.scene(where: { $0.hasPrefix("security-") }) { s, model, router in prepare(s, model: model, router: router) }
    }

    /// Launch arguments the page's views read (the sheet or alert a render opens).
    static func sheet(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard arguments.contains("-voltRender"), let at = arguments.firstIndex(of: "-voltSecuritySheet"), at + 1 < arguments.count else { return nil }
        return arguments[at + 1]
    }

    private static func prepare(_ screen: String, model: AppModel, router: Router) {
        if screen == "security-sim" {
            model.startSimulation()
            router.path = AreaRegistry.shared.stack(to: HubPages.security) ?? []
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.connection?.readPin() }
            return
        }
        let s = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                             advertisedPid: "25382", serial: "N2538000US0000001")
        model.store.put(s)
        model.select(s.id)
        try? model.keys.save(RenderSetup.demoKey.replacingOccurrences(of: " ", with: ""), for: s.id)
        if screen.hasPrefix("security-release") || screen == "security-held" {
            if screen == "security-release-saved" { AppBackup.recordSaved(settings: model.settings, keys: model.keys, s.id) }
            if screen == "security-held" { model.releaseHolds.ended(s.id.uuidString, releaseSent: true); router.path = []; return }
            model.makeTransport = { _, scheduler in SecurityRenderTransport(scheduler: scheduler, peripheral: s.peripheralID!, screen: screen) }
            model.connect(s.id)
            router.path = [Route(HubPages.settings), Route(HubPages.settingsScooters)]
            return
        }
        if screen == "security-offline" {
            model.showIdle(s.id)
            router.path = AreaRegistry.shared.stack(to: HubPages.security) ?? []
            return
        }
        model.makeTransport = { _, scheduler in SecurityRenderTransport(scheduler: scheduler, peripheral: s.peripheralID!, screen: screen) }
        model.connect(s.id)
        router.path = AreaRegistry.shared.stack(to: HubPages.security) ?? []
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            guard let c = model.connection else { return }
            switch screen {
            case "security-pin-off", "security-pin-on", "security-proximity-on", "security-changing", "security-setpin",
                 "security-setpin-repeat", "security-setpin-mismatch", "security-pair":
                c.readPin()
            case "security-refused": c.enablePin(true)
            default: break
            }
            if screen == "security-changing" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { _ = c.setPin("2580") }
            }
        }
    }
}

/// The render's scooter: a simulated UT5 MAX, parked (a motion report every second), its PIN and proximity as the scene
/// asks; a change waiting never gets its answer in security-changing, so the spinner stays.
final class SecurityRenderTransport: ConnectionTransport {
    weak var events: TransportEvents?
    private let scheduler: SessionScheduler
    private let peripheral: UUID
    private let screen: String
    private var scooter: SimulatedScooter?
    private var running = false
    init(scheduler: SessionScheduler, peripheral: UUID, screen: String) { self.scheduler = scheduler; self.peripheral = peripheral; self.screen = screen }
    var link: ScooterLink { scooter! }
    var isSimulated: Bool { false }
    var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral) }
    var advertisedPid: String? { "25382" }
    func open() {
        let sim = SimulatedScooter(owner: RenderSetup.demoKey.replacingOccurrences(of: " ", with: ""), style: .aes,
                                   serial: "N2538000US0000001", scheduler: scheduler)
        switch screen {
        case "security-pin-off": sim.pinReply = [0, 0, 1, 2, 3, 4]
        case "security-pin-on", "security-pair": sim.pinReply = [0, 1, 1, 2, 3, 4]
        case "security-proximity-on":
            sim.pinReply = [0, 1, 1, 2, 3, 4]
            var status = sim.replies[.vehicle]!
            status[14] = 1
            sim.replies[.vehicle] = status
        case "security-changing": sim.acknowledgesChanges = false
        default: break
        }
        scooter = sim
        running = screen != "security-refused"
        events?.transportConnecting()
        scheduler.after(300) { [weak self] in self?.events?.transportReady(); self?.tick() }
    }
    func attach(_ session: Session) { scooter?.session = session }
    func shutdown() { running = false; scooter?.close() }
    private func tick() {
        scheduler.after(1_000) { [weak self] in
            guard let self, self.running, let scooter = self.scooter else { return }
            scooter.push(0x92, [0, 0, 0, 0, 0])
            self.tick()
        }
    }
}
#endif
