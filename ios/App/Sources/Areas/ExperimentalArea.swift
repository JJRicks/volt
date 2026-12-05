// Service › Experimental controls (HubPages.SERVICE_EXPERIMENTAL, "more:Lab"): the page and its render scenes. Its
// rows open each control's try sheet (Views/Service/ExperimentalView.swift, ExperimentalTrySheet.swift).

import SwiftUI
import VoltKit

final class ExperimentalArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.experimental.page) { _ in ExperimentalView() }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("lab") }) { s, model, router in
            // Experimental controls on the simulated UT5 MAX (no scooter is involved): "lab-page", "lab-tried" after a
            // simulated try of Acceleration (Set back shows), "lab-sheet-slider" (Speed limit's Off or 8–32 km/h) and
            // "lab-sheet-choice" (Acceleration's radio rows); "lab-offline" with no connection.
            MainActor.assumeIsolated {
                if s == "lab-sheet-slider" { SearchLanding.shared.askInspect("speed_limit") }
                if s == "lab-sheet-choice" { SearchLanding.shared.askInspect("acceleration") }
            }
            router.path = [.service, .experimental]
            guard s != "lab-offline" else { return }
            let c = model.startSimulation()
            if s == "lab-tried" { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { _ = c.tryValue("acceleration", to: 5) } }
        }
        #endif
    }
}
