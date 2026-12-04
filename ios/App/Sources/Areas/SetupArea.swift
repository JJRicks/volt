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
        for step in [SetupStep.path, .qr, .identity, .newKey, .ownerFile, .connect, .done, .accountNumber] {
            r.page(Route.setup(step).page) { _ in SetupScreen(step: step) }
        }
        // Add a scooter's account number page for the picked scooter (Route.addAccount).
        r.page("settings.scooters.add.account") { route in
            if let id = route.item.flatMap(UUID.init(uuidString:)) { SetupAccountNumberView(sightingID: id) }
        }
        r.page("setup.find") { route in
            if let id = route.item.flatMap(UUID.init(uuidString:)) { SetupScreen(step: .find(id)) }
        }
        // The made-key popup, once its scooter accepted the key, over any page.
        r.root { content in content.modifier(MadeKeyPromptHost()) }
        #if DEBUG
        r.scene(where: { $0.hasPrefix("setup-") }) { s, model, router in SetupRenders.prepare(s, model: model, router: router) }
        #endif
    }
}
