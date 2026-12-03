// Security (HubPages.SECURITY): the Lock bar above the rows the iPhone has (lock duration). PIN, proximity unlock and
// Release stay hidden until their lane; Forget is in Settings › My scooters.

import SwiftUI
import VoltKit

final class SecurityArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(HubPages.security) { _ in ControlsView(page: HubPages.security) }
        r.subject(HubPages.security, opens: Route(HubPages.security), summary: { $0.securitySummary() })
    }
}
