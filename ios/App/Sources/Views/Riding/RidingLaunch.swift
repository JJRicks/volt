// DEBUG builds only: open riding mode straight away on a simulated ride, for renders and the coordinator's checks.
//
//   -VoltOpenRiding focus | halo | trace         riding mode in that frame, on the simulation (not charging)
//   -VoltRidingScene moving | stopped | night | gone
//                                               moving: a ride at ~18 mph; stopped: parked (the stopped controls show);
//                                               night: stopped with night vision on; gone: the link drops after the
//                                               first readings (stale, then gone)
//   -VoltRidingRotate landscape                  turns riding mode sideways once open (the simulator has no hand to turn it)
//   -VoltRidingSheet editor                      the tune menu (editor and settings) open over it
//   -VoltRidingAlert low | charge | full | sounding
//                                               a battery alert firing in riding mode (its banner): silent, or the
//                                               charge alert with the alarm sounding (no sound in a render)
//   -VoltRidingNightAmount <0...1>               night vision held part way through its fade

#if DEBUG
import Foundation
import UIKit
import VoltKit

enum RidingLaunch {
    static func openIfAsked(_ app: AppModel, _ host: RidingHost) {
        let args = UserDefaults.standard
        guard let frame = args.string(forKey: "VoltOpenRiding"), RidingLayout.FRAMES.contains(frame) else { return }
        let scene = args.string(forKey: "VoltRidingScene") ?? "moving"
        app.settings.set(scene == "night" ? NightSchedule.ON : NightSchedule.OFF, forKey: NightSchedule.MODE_KEY)
        if let amount = args.object(forKey: "VoltRidingNightAmount") as? String, let value = Float(amount) { RidingModel.nightAmountOverride = value }
        let c = app.startSimulation(charge: SimulationScene.Charge(startPercent: 64, limit: 50))
        let config = RidingConfig(UserDefaultsPrefStorage(app.settings), profileId: c.scooterID?.uuidString ?? app.activeScooter?.id.uuidString ?? "simulation")
        let layout = config.layout()
        if layout.setFrame(frame) { config.save(layout) }
        c.simulationScene?.speedRaw = scene == "moving" ? 290 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            let model = host.open(app, active: UIApplication.shared.applicationState == .active)
            if args.string(forKey: "VoltRidingRotate") == "landscape" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
                    for w in scene.windows {
                        w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                        w.rootViewController?.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                    }
                    scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                        NSLog("riding render rotate: %@", String(describing: error))
                    }
                }
            }
            if args.string(forKey: "VoltRidingSheet") == "editor" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { model?.showEditorForRender() }
            }
            if scene == "gone" { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { app.disconnect() } }
            if let alert = args.string(forKey: "VoltRidingAlert") {
                let event: ChargeAlertPolicy.Event = alert == "low" ? .low : alert == "full" ? .full : .charge
                let level = event == .low ? 20 : event == .full ? 100 : 80
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    app.chargeAlerts.renderRidingAlert(event, level: level, sounding: alert == "sounding")
                    model?.refresh()
                }
            }
        }
    }
}
#endif
