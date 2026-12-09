// DEBUG only: My scooters' cards and the connection details (-voltRender …), on RenderSetup's two saved scooters
// (made-up keys; a simulated scooter behind a stand-in transport, no radio).
//
//   scooters                   both offline: the current card's Connect, the other's "Use this scooter", Last connected
//   scooters-connected         the current card connected (Connected, Disconnect, no Last connected)
//   scooters-connecting        the current card connecting (Connecting…, Cancel)
//   scooters-account           the current card's key from the NAVEE app (synthetic 880000BC614E): its account number
//                              row, hidden; the other card shared (no row)
//   scooters-account-shown     the same with the digits shown (Hide and Copy)
//   home-connection-offline    the details over Home for the saved scooter offline: Connect in red, the full date
//   home-connection-refused    the details after the scooter refused the key: the red reason and "Check owner setup"

#if DEBUG
import Foundation
import VoltKit

enum ScooterCardsRenders {
    static func register(_ r: AreaRegistry) {
        r.scene(["scooters-account", "scooters-account-shown"], savedScooters: true) { screen, model, router in
            seed(model)
            if let first = model.store.scooters.first { try? model.keys.save("880000BC614E", for: first.id) }
            if model.store.scooters.count > 1 { AppBackupStorage.setNewProfileRole(defaults: model.settings, model.store.scooters[1].id, role: 1) }
            ScooterCard.renderAccountShown = screen == "scooters-account-shown"
            router.path = [.settings, .scooters]
        }
        r.scene(["scooters-connected", "scooters-connecting"], savedScooters: true) { screen, model, router in
            seed(model)
            connect(model, answers: screen == "scooters-connected")
            router.path = [.settings, .scooters]
        }
        r.scene(["home-connection-offline", "home-connection-refused", "home-connection-timedout"], savedScooters: true) { screen, model, router in
            seed(model)
            guard let saved = model.activeScooter else { return }
            if screen == "home-connection-timedout" {
                // F4: a pending connect that never answers; after Android's 18 s the details say "Timed out · retrying".
                connect(model, answers: false)
            } else if screen == "home-connection-refused" {
                // A made-up key the simulated scooter (the demo key's) refuses.
                try? model.keys.save("AAAAAAAAAAAA", for: saved.id)
                connect(model, answers: true)
            } else {
                model.showIdle(saved.id)
            }
            router.path = []
        }
    }

    /// Both saved scooters' last connection (the profile's lastConnected) and last-known readings: the first 5 minutes
    /// ago, the other 3 days ago.
    static func seed(_ model: AppModel) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let store = LastKnownStore(defaults: model.settings)
        for (i, s) in model.store.scooters.enumerated() {
            let ago: Int64 = i == 0 ? 5 * 60_000 : 3 * 86_400_000
            let battery = LastKnownReadings.Entry(key: "battery_percent", value: "67", number: 67, sourceCmd: 0x92)
            store.save(LastKnownReadings(capturedWallMs: now - ago, entries: [battery]), for: s.id)
            AppBackupStorage.markConnected(defaults: model.settings, s.id, nowMs: now - ago)
        }
    }

    private static func connect(_ model: AppModel, answers: Bool) {
        guard let saved = model.activeScooter, let peripheral = saved.peripheralID else { return }
        model.makeTransport = { _, scheduler in
            answers ? RenderSimulatedTransport(scheduler: scheduler, peripheral: peripheral) as ConnectionTransport
                : SilentTransport(peripheral: peripheral)
        }
        // AppModel.connect, not the card's button: a render doesn't wait for the ride library.
        _ = model.connect(saved.id)
    }

    /// A pending connect that never completes (the scooter out of range): the card stays "Connecting…".
    private final class SilentTransport: ConnectionTransport {
        weak var events: TransportEvents?
        let peripheral: UUID
        init(peripheral: UUID) { self.peripheral = peripheral }
        var link: ScooterLink { fatalError("never opened") }
        var isSimulated: Bool { false }
        var candidate: ScooterCandidate? { ScooterCandidate(peripheralID: peripheral) }
        var advertisedPid: String? { "25382" }
        func open() { events?.transportConnecting() }
        func attach(_ session: Session) {}
        func shutdown() {}
    }
}
#endif
