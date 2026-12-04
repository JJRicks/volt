// Widgets Home (Settings › Home style: Widgets): its render scenes. The grid, cards and dock are Views/Widgets; the
// dashboards' storage is Home/AppModel+Widgets.swift.
//
//   -voltRender widgets-default            the simulated UT5 MAX parked at 78%, the release's default dashboard
//   -voltRender widgets-charging           the same while charging from 41%
//   -voltRender widgets-stale              the simulation's link ended: last-known readings
//   -voltRender widgets-gt3                a saved GT3 Max not connected: its default dashboard, its Setting tiles, dashes
//   -voltRender widgets-all@<type>         the shipped "All widgets" example (slot 3) restored, scrolled to that card
//   -voltRender widgets-dock-all           the dock's All sheet opens and Battery is picked: Battery's page on Home's stack
//   -voltRender widgets-dock-open          the dock's All sheet open: Search and Settings, then the subjects
//   -voltRender widgets-long-name          a saved scooter with a ten-letter name, not connected: the header's room

import SwiftUI
import VoltKit

final class WidgetsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        #if DEBUG
        r.scene(["widgets-default", "widgets-charging", "widgets-stale", "widgets-dock-all", "widgets-dock-open"]) { screen, model, router in
            model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            let charge = screen == "widgets-charging" ? SimulationScene.Charge(startPercent: 41.5, limit: 100)
                : SimulationScene.Charge(startPercent: 78, limit: 100)
            let c = model.startSimulation(charge: charge)
            if screen != "widgets-charging" { c.simulationScene?.pluggedIn = false }
            if screen == "widgets-stale" { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.close() } }
            router.path = []
        }
        r.scene(where: { $0.hasPrefix("widgets-all") }) { _, model, router in
            model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
            c.simulationScene?.pluggedIn = false
            _ = model.dashboard(for: c).restoreSlot(2)
            router.path = []
        }
        r.scene(["widgets-gt3", "widgets-long-name"], options: { screen in
            AreaRegistry.ModelOptions(prepareModel: { model in
                // A made-up ten-letter name (round 2 F01 on #769: the name's room beside RIDE and the gear).
                let name = screen == "widgets-long-name" ? "Wanderlust" : "GT3 Max"
                let gt3 = SavedScooter(name: name, peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: "24431")
                model.store.put(gt3)
                model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            })
        }) { _, model, router in
            router.path = []
        }
        #endif
    }
}
