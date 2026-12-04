// Keep the scooter on while charging (KeepOnHub, KeepOnViews): the row sits on the Battery page and the line and the
// suggestion in Home's charging view (one line each); this area holds their renders (KeepOnRenders).

import SwiftUI
import VoltKit

final class KeepOnArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        #if DEBUG
        // keepon-row: a saved UT5 MAX (offline: its saved model has the control) with the switch on, on the Battery page.
        r.scene(["keepon-row"]) { _, model, router in
            let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: SimulationScene.advertisedPid, serial: SimulationScene.serial)
            model.store.put(saved)
            model.select(saved.id)
            model.keepOn.setEnabled(true)
            router.path = [.battery]
        }
        // estimate-tip-record(-sheet): Home's charging view at 41% for a saved scooter with no recording saved, showing
        // Improve this estimate (and its sheet opened); estimate-tip-charger(-sheet) and estimate-tip-files(-sheet): the
        // charger tip as a far-off run would show it, suggesting high-speed (files: with an automatic guess running).
        r.scene(["estimate-tip-record", "estimate-tip-record-sheet", "estimate-tip-charger", "estimate-tip-charger-sheet",
                 "estimate-tip-files", "estimate-tip-files-sheet"]) { screen, model, router in
            let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: SimulationScene.advertisedPid, serial: SimulationScene.serial)
            model.store.put(saved)
            model.select(saved.id)
            if !screen.hasPrefix("estimate-tip-record") {
                model.estimateTips.chargerForTest = .highSpeed
                model.estimateTips.filesForTest = screen.hasPrefix("estimate-tip-files")
            }
            model.startSimulation(charge: SimulationScene.Charge(startPercent: 41.5, limit: 100))
            router.path = []
        }
        // keepon-home: Home's charging view at 41% with this charge's lock duration raised (back to 6 h after);
        // keepon-tip: the same with the one-time suggestion, its sheet opened.
        r.scene(["keepon-home", "keepon-tip"]) { screen, model, router in
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 41.5, limit: 100))
            if screen == "keepon-home", let pref = PrefsRegistry.App.keepOnRestore(KeepOnHub.simulationScope) {
                // Switched on, and the simulated scooter already holds the 24 h Volt set for this charge.
                model.keepOn.setEnabled(true)
                if let scene = c.simulationScene, let f = ScooterCommands.feature(KeepOnCharging.feature),
                   var status = scene.scooter.replies[.vehicle], status.count > f.payloadOffset + 1 {
                    let at = f.payloadOffset + 1
                    status[at] = UInt8((Int(status[at]) & ~f.readbackMask) | ((KeepOnCharging.raisedValue << f.readbackShift) & f.readbackMask))
                    scene.scooter.replies[.vehicle] = status
                }
                let wall = Int64(Date().timeIntervalSince1970 * 1000)
                let note = KeepOnCharging.Note(.raised, 1, KeepOnCharging.raisedValue, wall, 0, wall)
                Prefs(UserDefaultsPrefStorage(model.settings)).set(pref, Set(note.encode()))
            }
            router.path = []
        }
        #endif
    }
}

#if DEBUG
enum KeepOnRenders {
    /// keepon-tip: the suggestion shows (the simulated scooter's lock duration isn't set) and its sheet opens.
    static var showsTip: Bool { RenderSetup.current?.screen == "keepon-tip" }
    /// estimate-tip-*-sheet: the estimate tip's sheet opens.
    static var opensEstimateTip: Bool { RenderSetup.current?.screen.hasSuffix("-sheet") == true && RenderSetup.current?.screen.hasPrefix("estimate-tip") == true }
}
#endif
