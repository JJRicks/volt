// First-run setup (Android's OnboardingScreen) and Find it nearby: their pages, the made-key popup over the whole app,
// and their render scenes (Views/Setup).

import SwiftUI
import VoltKit

extension Route {
    /// A setup page (an iPhone page id per step; Find it nearby's page carries the scooter's id).
    static func setup(_ step: SetupStep) -> Route {
        switch step {
        case .find(let id): return Route("setup.find", item: id.uuidString)
        default: return Route("setup." + step.id)
        }
    }
}

final class SetupArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        // Every setup page but Find it nearby's (its own below): a step left out here opens an empty page
        // (SetupPagesReachTests, #1016 r1).
        // Setup draws its own header and back (SetupHeader; IOS-ANDROID-DIFFERENCES.md), so no page header.
        for step in SetupStep.pages {
            r.page(Route.setup(step).page, ownHeader: true) { _ in SetupScreen(step: step) }
        }
        // Add a scooter's account number page for the picked scooter (Route.addAccount).
        r.page(Route.addAccountPage) { route in
            if let id = route.item.flatMap(UUID.init(uuidString:)) { SetupAccountNumberView(sightingID: id) }
        }
        r.page("setup.find", ownHeader: true) { route in
            if let id = route.item.flatMap(UUID.init(uuidString:)) { SetupScreen(step: .find(id)) }
        }
        // The made-key popup, once its scooter accepted the key, over any page.
        r.root { content in content.modifier(MadeKeyPromptHost()) }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("setup-") }) { s, model, router in SetupRenders.prepare(s, model: model, router: router) }
        // Setup's last step scrolled to its Home style choice: onboarding-style (a new installation: Clean), and
        // onboarding-style-widgets (Widgets picked on the step).
        r.scene(["onboarding-style", "onboarding-style-widgets"]) { s, model, router in
            let session = SetupSession.shared
            session.reset()
            let scooter = SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                       advertisedPid: "25382", serial: "N2538000US0000001")
            model.store.put(scooter)
            try? model.keys.save(RenderSetup.demoKey, for: scooter.id)
            model.select(scooter.id)
            session.scooterID = scooter.id
            session.homeStylePick = s == "onboarding-style-widgets" ? HomeStyleChoice.widgets : nil
            router.path = [.setup(.done)]
        }
        #endif
    }
}
