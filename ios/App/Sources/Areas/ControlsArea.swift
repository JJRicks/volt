// Controls (HubPages.CONTROLS): the controls CapabilityResolver offers this model, in Android's page order.

import SwiftUI
import VoltKit

extension Route {
    static let controls = Route(HubPages.controls)
}

final class ControlsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.controls.page) { _ in ControlsView() }
        for sub in [HubPages.controlsAssists, HubPages.controlsLimits] { r.page(sub) { _ in ControlsView(page: sub) } }
        r.subject(HubPages.controls, opens: .controls, summary: { $0.controlsSummary() })
        #if DEBUG
        r.scene(where: { $0 == "controls" || $0.hasPrefix("controls@") }) { s, model, router in
            // controls@<page>: that page of the tree (Controls, its sub-pages, Lights & sound and its, Security).
            let page = s.contains("@") ? String(s[s.index(after: s.firstIndex(of: "@")!)...]) : HubPages.controls
            model.startSimulation()
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        }
        r.scene(where: { $0.hasPrefix("controls-lastknown@") || $0.hasPrefix("controls-lastknown-speed@") }) { s, model, router in
            // A status too short for Low Battery Mode's field (offset 32), or (-speed) for every field from Maximum
            // speed's (offset 25), after one that had them: their last known values.
            let c = model.startSimulation()
            let page = String(s[s.index(after: s.firstIndex(of: "@")!)...])
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
            let keep = s.hasPrefix("controls-lastknown-speed@") ? 26 : 33
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                if let scene = c.simulationScene, let status = scene.scooter.replies[.vehicle] {
                    scene.scooter.replies[.vehicle] = Array(status.prefix(keep))
                }
            }
        }
        // Lane P6's states: controls-off@<page> (the connection closed: the Last seen banner over the last values),
        // controls-wait@<key> (a change that hasn't confirmed: its spinner after a second), controls-sheet@<key> (that
        // row's choice or slider sheet open).
        r.scene(where: { $0.hasPrefix("controls-off@") || $0.hasPrefix("controls-wait@") || $0.hasPrefix("controls-sheet@") }) { s, model, router in
            let c = model.startSimulation()
            let arg = String(s[s.index(after: s.firstIndex(of: "@")!)...])
            let page = s.hasPrefix("controls-off@") ? arg : ControlsPages.pageOf(arg) ?? HubPages.controls
            router.path = HubPages.path(page).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
            if s.hasPrefix("controls-sheet@") { ControlRenders.sheetKey = arg }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                if s.hasPrefix("controls-off@") { c.close(); return }
                guard s.hasPrefix("controls-wait@"),
                      let row = c.controls.sections.flatMap(\.rows).first(where: { $0.key == arg }),
                      let value = row.options.first(where: { $0.value != row.current })?.value else { return }
                c.simulationScene?.scooter.appliesChanges = false
                c.change(arg, to: value)
            }
        }
        #endif
    }
}

#if DEBUG
/// Renders: the row whose sheet opens by itself (controls-sheet@<key>).
enum ControlRenders {
    static var sheetKey: String?
}
#endif
