// DEBUG builds only: launch arguments that open one screen with made-up data, for simulator renders and UI checks
// (the Simulator has no Bluetooth). Nothing here reaches a Release build, the Keychain or the saved-scooter list:
// a render runs on in-memory storage.
//
//   -voltRender scooters | add | key | dashboard | more      the screen to open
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

    func makeModel() -> AppModel {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend())
        if screen == "scooters" {
            model.store.put(SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                         advertisedPid: "25382", serial: "N25380000US000001"))
            model.store.put(SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "23452"))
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
        case "dashboard":
            model.startSimulation()
            router.path = [.simulation]
        case "more":
            model.startSimulation()
            router.path = [.simulation, .moreReadings]
        default:
            break
        }
    }
}
#endif
