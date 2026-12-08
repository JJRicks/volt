// Widgets Home (Settings › Home style: Widgets): its render scenes. The grid, cards and dock are Views/Widgets; the
// dashboards' storage is Home/AppModel+Widgets.swift.
//
//   -voltRender widgets-default            the simulated UT5 MAX parked at 78%, the release's default dashboard
//   -voltRender widgets-charging           the same while charging from 41% (-76: from 76%; -limit: 74% to an 80% limit)
//   -voltRender widgets-stale              the simulation's link ended: last-known readings
//   -voltRender widgets-plug-in|-plug-out  the charging takeover opening or closing (-voltPlugAt holds it part way)
//   -voltRender widgets-charging-tip       a saved scooter with no recording, charging: the estimate tip under the readings
//   -voltRender widgets-gt3                a saved GT3 Max not connected: its default dashboard, its Setting tiles, dashes
//   -voltRender widgets-all@<type>         the shipped "All widgets" example (slot 3) restored, scrolled to that card
//   -voltRender widgets-dock-all           the dock's All sheet opens and Battery is picked: Battery's page on Home's stack
//   -voltRender widgets-edit               the default dashboard being edited (pencil tapped): handles, tools, Undo/Redo/Done
//   -voltRender widgets-edit-move          editing, the Reading tiles card lifted and held over the top-left cell
//   -voltRender widgets-edit-undo          editing after a move (Undo lit)
//   -voltRender widgets-edit-add           editing, Add widget's list open
//   -voltRender widgets-edit-layout        editing, the Layout sheet open (Home style, columns, saved layouts, defaults)
//   -voltRender widgets-edit-layout-files  the Layout sheet scrolled to Export and Import
//   -voltRender widgets-edit-layout-import the Layout sheet's import confirmation, for this dashboard's own export
//   -voltRender widgets-edit-layout-refused the Layout sheet at Export and Import, a refused file's words under them
//   -voltRender widgets-edit-options@<type> editing, the options of that type's card open (one added if none)
//   -voltRender widgets-edit-actions@ride  editing, five columns, the recorder at its smallest: its grip's actions (Move,
//                                          Edit, Duplicate, Remove); a card whose bar isn't the grip alone: the position picker
//   -voltRender widgets-edit-layout-restore the Layout sheet's Restore question for the first saved layout
//   -voltRender widgets-capacity-details   the "All widgets" example at the capacity card, its Estimate details open
//   -voltRender widgets-dock-open          the dock's All sheet open: Search and Settings, then the subjects
//   -voltRender widgets-long-name          a saved scooter with a ten-letter name, not connected: the header's room
//                                          (-voltHomeName <name> names it; -voltHomeSideways YES turns Home sideways)
//   -voltRender clean-long-name            the same on Clean Home
//   -voltRender widgets-named-edit         a saved scooter, not connected, being edited, an empty note card moved to the
//                                          top-left: the rename pencil after the name, the note's tap target
//   -voltRender widgets-named-edit-long    the same with a long name (the pencil never pushed off)
//   -voltRender widgets-named-edit-rename  the same, the pencil's Scooter name sheet open
//   -voltRender widgets-named-edit-note    the same, the note's editor open (a tap on the note while editing)

import SwiftUI
import VoltKit

final class WidgetsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        #if DEBUG
        r.scene(["widgets-default", "widgets-charging", "widgets-stale", "widgets-dock-all", "widgets-dock-open", "widgets-charging-76",
                 "widgets-charging-limit"]) { screen, model, router in
            model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            // The parity shots' charges (ParityScreens' widgets group): 76% with no limit, 74% to an 80% limit.
            let charge = screen == "widgets-charging" ? SimulationScene.Charge(startPercent: 41.5, limit: 100)
                : screen == "widgets-charging-76" ? SimulationScene.Charge(startPercent: 76, limit: 100)
                : screen == "widgets-charging-limit" ? SimulationScene.Charge(startPercent: 74, limit: 80)
                : SimulationScene.Charge(startPercent: 78, limit: 100)
            let c = model.startSimulation(charge: charge)
            if !screen.hasPrefix("widgets-charging") { c.simulationScene?.pluggedIn = false }
            if screen == "widgets-stale" { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.close() } }
            router.path = []
        }
        r.scene(["widgets-plug-in", "widgets-plug-out", "widgets-charging-tip"]) { screen, model, router in
            // The charging takeover opening (the charger plugged in on the parked simulation) or closing (pulled out while
            // it charges); -voltPlugAt holds it part way. widgets-charging-tip: a saved scooter with no recording, charging
            // (Improve this estimate under the readings).
            model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            if screen == "widgets-charging-tip" {
                let saved = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                         advertisedPid: SimulationScene.advertisedPid, serial: SimulationScene.serial)
                model.store.put(saved)
                model.select(saved.id)
                model.startSimulation(charge: SimulationScene.Charge(startPercent: 41.5, limit: 100))
                router.path = []
                return
            }
            let out = screen == "widgets-plug-out"
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 55.4, limit: 80, pluggedIn: out))
            router.path = []
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { c.simulationScene?.pluggedIn = !out }
        }
        // widgets-capacity-details: the same dashboard at the capacity card, its Estimate details open.
        r.scene(where: { $0.hasPrefix("widgets-all") || $0 == "widgets-capacity-details" }) { _, model, router in
            model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
            c.simulationScene?.pluggedIn = false
            _ = model.dashboard(for: c).restoreSlot(2)
            router.path = []
        }
        r.scene(where: { $0.hasPrefix("widgets-edit") }) { screen, model, router in
            model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
            c.simulationScene?.pluggedIn = false
            let editor = model.widgetsEditor(for: c)
            if !editor.editing { editor.toggleEditing() }
            router.path = []
            if let at = screen.firstIndex(of: "@"), screen.hasPrefix("widgets-edit-options@") || screen.hasPrefix("widgets-edit-actions@") {
                let type = String(screen[screen.index(after: at)...])
                if !editor.config.widgets.contains(where: { $0.type == type }) { editor.add(type) }
            }
            guard let tile = editor.config.widgets.first(where: { $0.type == "tiles" }) ?? editor.config.widgets.last else { return }
            if screen == "widgets-edit-move" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { editor.begin(tile, resize: false); editor.drag(column: 0, row: 0) }
            }
            if screen == "widgets-edit-undo" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { editor.move(tile, column: 0, row: 0) }
            }
        }
        r.scene(where: { $0.hasPrefix("widgets-named-edit") }, options: { screen in
            AreaRegistry.ModelOptions(prepareModel: { model in
                let name = screen == "widgets-named-edit-long" ? "Wanderlust Commuter Express" : "Wanderlust"
                let saved = SavedScooter(name: name, peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:05", advertisedPid: "25382")
                model.store.put(saved)
                model.settings.set(HomeStyleChoice.widgets, forKey: HomeStyleChoice.key)
            })
        }) { _, model, router in
            router.path = []
            // Once Home has made the scooter's (idle) connection: edit, with an empty note card at the top-left.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                guard let c = model.connection else { return }
                let editor = model.widgetsEditor(for: c)
                if !editor.editing { editor.toggleEditing() }
                let note = editor.config.widgets.first { $0.type == "note" } ?? editor.add("note")
                if let note { editor.move(note, column: 0, row: 0) }
            }
        }
        r.scene(["widgets-gt3", "widgets-long-name", "clean-long-name"], options: { screen in
            AreaRegistry.ModelOptions(prepareModel: { model in
                // A made-up ten-letter name (round 2 F01 on #769: the name's room beside RIDE and the gear), or the one
                // -voltHomeName gives (the header name's cases: one long word, words, the longest a rename allows).
                let given = UserDefaults.standard.string(forKey: "voltHomeName")
                let name = screen == "widgets-gt3" ? "GT3 Max" : given ?? "Wanderlust"
                let gt3 = SavedScooter(name: name, peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: "24431")
                model.store.put(gt3)
                let style = screen == "clean-long-name" ? HomeStyleChoice.clean : HomeStyleChoice.widgets
                model.settings.set(style, forKey: HomeStyleChoice.key)
            })
        }) { _, model, router in
            router.path = []
            // -voltHomeSideways YES: Home turned sideways (the landscape the iPhone's Home turns to with Duo P5, #948).
            if UserDefaults.standard.bool(forKey: "voltHomeSideways") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    RidingOrientation.allowed = .landscapeRight
                    RidingOrientation.apply(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                }
            }
        }
        #endif
    }
}
