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
        r.scene(["verify-page", "verify-sheet"]) { s, model, router in
            // Help verify on the simulator answering as the first model whose official app offers a control Volt hasn't
            // verified there (no scooter is involved): the page, and that control's try sheet.
            // Preferably one with few tries, so the Help verify group shows on the first screen.
            let candidates = SimulatorModels.entries.filter { !ModelRegistry.verifiable($0.descriptor).isEmpty
                && ModelRegistry.resolve($0.descriptor).layer == .oemGroup }
            guard let entry = candidates.min(by: { ModelRegistry.experimental($0.descriptor).count < ModelRegistry.experimental($1.descriptor).count })
            else { return }
            model.chooseSimulatedModel(entry)
            if s == "verify-sheet", let key = ModelRegistry.verifiable(entry.descriptor).first {
                MainActor.assumeIsolated { SearchLanding.shared.askInspect(key) }
            }
            router.path = [.service, .experimental]
            _ = model.startSimulation()
        }
        r.scene(where: { $0.hasPrefix("review-") }, savedScooters: true) { s, model, router in
            // The review of an unfinished try, offline (no scooter involved): "review-banner" the Scooter page's banner,
            // "review-page" the review route with the unfinished try's card, "review-none" the route with nothing left.
            guard s != "review-none", let saved = model.activeScooter else { router.path = [.service, .compatibilityReview]; return }
            ExperimentalArea.unfinishedRenderTry(model, saved)
            router.path = s == "review-banner" ? [.controls] : [.service, .compatibilityReview]
        }
        r.scene(["verify-offline", "verify-offline-unfinished", "verify-offline-sheet"], savedScooters: true) { s, model, router in
            // Experimental controls disconnected with a saved UT5 MAX (no scooter involved, nothing connects): the page is
            // that model's (#908 r1 F03); "verify-offline-unfinished" has its prompt sound try (the first row) cut short
            // (F05), and "verify-offline-sheet" opens that try's sheet, which opens with no connection (F01).
            model.autoConnect = false
            if s != "verify-offline", let saved = model.activeScooter {
                ExperimentalArea.unfinishedRenderTry(model, saved, feature: "prompt_tone", baseline: 1, target: 0)
            }
            if s == "verify-offline-sheet" { MainActor.assumeIsolated { SearchLanding.shared.askInspect("prompt_tone") } }
            router.path = [.service, .experimental]
        }
        #endif
    }

    #if DEBUG
    /// A synthetic unfinished try for the renders (by default kick-start 3 → 1 km/h) cut short, in the render's own
    /// temporary journal.
    private static func unfinishedRenderTry(_ model: AppModel, _ saved: SavedScooter, feature: String = "start_speed",
                                            baseline: Int32 = 3, target: Int32 = 1) {
        var e = TestJournal.Entry()
        e.testId = "0123456789abcdef"; e.profileId = saved.id.uuidString; e.feature = feature; e.kind = TestJournal.experimental
        e.variantId = feature + ".render"; e.pidPrefix = "2538"; e.pidSource = "advertised"; e.phase = GuidedTest.Phase.outstanding.rawValue
        e.baseline = baseline; e.target = target; e.outcomes = [GuidedTest.Outcome.interrupted.token(0)]; e.elapsedMs = [800]
        e.createdWall = Int64(Date().timeIntervalSince1970 * 1000) - 60_000; e.updatedWall = e.createdWall
        try? model.testJournal.commit(e)
    }
    #endif
}
