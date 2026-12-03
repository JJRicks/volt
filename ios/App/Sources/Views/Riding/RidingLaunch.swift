// DEBUG builds only: open riding mode straight away on a simulated ride, for renders and the coordinator's checks.
//
//   -VoltOpenRiding focus | halo | trace         riding mode in that frame, on the simulation (not charging)
//   -VoltRidingScene moving | stopped | night | gone
//                                               moving: a ride at ~18 mph; stopped: parked (the stopped controls show);
//                                               night: stopped with night vision on; gone: the link drops after the
//                                               first readings (stale, then gone)

#if DEBUG
import Foundation
import VoltKit

enum RidingLaunch {
    static func openIfAsked(_ app: AppModel, _ host: RidingHost) {
        let args = UserDefaults.standard
        guard let frame = args.string(forKey: "VoltOpenRiding"), RidingLayout.FRAMES.contains(frame) else { return }
        let scene = args.string(forKey: "VoltRidingScene") ?? "moving"
        app.settings.set(scene == "night" ? NightSchedule.ON : NightSchedule.OFF, forKey: NightSchedule.MODE_KEY)
        let c = app.startSimulation(charge: SimulationScene.Charge(startPercent: 64, limit: 50))
        let config = RidingConfig(UserDefaultsPrefStorage(app.settings), profileId: c.scooterID?.uuidString ?? app.activeScooter?.id.uuidString ?? "simulation")
        let layout = config.layout()
        if layout.setFrame(frame) { config.save(layout) }
        c.simulationScene?.speedRaw = scene == "moving" ? 290 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            host.open(app)
            if scene == "gone" { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { app.disconnect() } }
        }
    }
}
#endif
