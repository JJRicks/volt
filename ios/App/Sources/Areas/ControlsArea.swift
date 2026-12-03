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
        #endif
    }
}
