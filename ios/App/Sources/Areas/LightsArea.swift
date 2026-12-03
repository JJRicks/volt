// Lights & sound (HubPages.LIGHTS) and its Line lights and Star lights pages: the rows ControlsPages puts there, moved
// from the one Controls page (ControlsView with the page).

import SwiftUI
import VoltKit

final class LightsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        for page in [HubPages.lights, HubPages.lightsLine, HubPages.lightsStar] { r.page(page) { _ in ControlsView(page: page) } }
        r.subject(HubPages.lights, opens: Route(HubPages.lights), summary: { $0.lightsSummary() })
    }
}
