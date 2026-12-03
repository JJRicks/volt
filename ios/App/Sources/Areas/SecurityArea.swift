// Security (HubPages.SECURITY), as MainActivity.scooterPage builds it: the Lock bar, its rows (Lock duration), then
// MoreScreen's Security section (Views/Security/SecuritySection.swift: Handlebar PIN, Proximity unlock, Unlock without
// phone). Release this scooter is where Android has it: My scooters, above Forget.

import SwiftUI
import VoltKit

final class SecurityArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(HubPages.security) { _ in ControlsView(page: HubPages.security) }
        r.subject(HubPages.security, opens: Route(HubPages.security), summary: { $0.securitySummary() })
        // A release that went out unconfirmed asks its question over whatever is in front (MainActivity.showReleaseHold).
        r.root { content in ReleaseHeldRoot(content: content) }
        #if DEBUG
        SecurityRenderScenes.register(r)
        #endif
    }
}
