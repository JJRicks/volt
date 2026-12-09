// Every setup page is reached through the app's own navigation (#1016 r1 P1): the page registry (AreaRegistry, which
// RootView's navigationDestination asks) has a page for every SetupStep, and Get started and each answer to setup's
// questions open a drawn page, not the registry's empty view. The other setup tests build SetupScreen directly, which
// doesn't go through the registry. No key, scooter or record is involved.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SetupPagesReachTests: XCTestCase {
    private var suite = ""
    private var settings: UserDefaults!

    /// Every SetupStep with a page of its own (all but Find it nearby's, registered under "setup.find" with its
    /// scooter's id). Written out here rather than read from SetupStep.pages, so a step missing from that list fails.
    private static let steps: [SetupStep] = [.path, .keep, .ways, .qr, .identity, .newKey, .ownerFile, .connect, .done, .accountNumber]

    /// No default: a new SetupStep doesn't compile until it's sorted here (and listed in `steps` above).
    private static func hasOwnPage(_ step: SetupStep) -> Bool {
        switch step {
        case .path, .keep, .ways, .qr, .identity, .newKey, .ownerFile, .connect, .done, .accountNumber: return true
        case .find: return false
        }
    }

    override func setUp() {
        super.setUp()
        suite = "volt-setup-reach-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        SetupSession.shared.reset()
        SetupScreen.appeared = []
    }

    override func tearDown() {
        SetupSession.shared.reset()
        SetupScreen.appeared = []
        settings.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func model() -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
    }

    /// The app's page stack as RootView builds it: Home (Welcome, with no saved scooter) under the router's pages, each
    /// page from AreaRegistry.
    private struct AppStack: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                HomeScreen()
                    .navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
            .environmentObject(router)
        }
    }

    private func settle(_ seconds: TimeInterval = 0.5) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func show(_ router: Router, _ model: AppModel) -> UIWindow {
        let host = UIHostingController(rootView: AppStack(router: router).environmentObject(model).environmentObject(model.bluetooth))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        settle()
        return window
    }

    private func close(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
        settle(0.2)
    }

    func testEverySetupStepHasARegisteredPage() {
        XCTAssertEqual(Self.steps.filter(Self.hasOwnPage), Self.steps)
        XCTAssertEqual(Set(Self.steps.map(\.id)), Set(SetupStep.pages.map(\.id)), "SetupArea registers SetupStep.pages")
        for step in Self.steps {
            XCTAssertTrue(AreaRegistry.shared.hasPage(Route.setup(step).page), "no page registered for " + Route.setup(step).page)
        }
        XCTAssertTrue(AreaRegistry.shared.hasPage(Route.setup(.find(UUID())).page), "Find it nearby's page")
    }

    /// Each step's route pushed onto the app's stack draws that step's page.
    func testEverySetupStepOpensItsPageThroughTheRegistry() {
        let m = model()
        for step in Self.steps {
            SetupSession.shared.reset()
            SetupScreen.appeared = []
            let router = Router()
            router.path = [.setup(step)]
            let window = show(router, m)
            XCTAssertEqual(SetupScreen.appeared.last, step.id, "setup.\(step.id) opened an empty page")
            close(window)
        }
    }

    /// Get started, then every answer to each question: the next page is drawn.
    func testGetStartedAndEachAnswerOpenADrawnPage() {
        let m = model()
        // (first answer, second answer or nil, the pages each opens)
        let runs: [(String, String?, [String])] = [
            (SetupWays.HAVE_YES, nil, ["ways"]),
            (SetupWays.HAVE_NO, SetupWays.NAVEE_KEEP, ["keep", "ways"]),
            (SetupWays.HAVE_NO, SetupWays.NAVEE_VOLT_ONLY, ["keep", "ways"]),
            (SetupWays.HAVE_NO, SetupWays.NAVEE_NOT_SURE, ["keep", "ways"]),
        ]
        for (have, navee, pages) in runs {
            SetupScreen.appeared = []
            let router = Router()
            let window = show(router, m)
            // Welcome's Get started (setup-get-started).
            SetupSession.open(router: router, rerun: false)
            settle()
            XCTAssertEqual(SetupScreen.appeared.last, "path", "Get started")
            // The answer cards' taps.
            SetupSession.shared.answerHave(have, router: router)
            settle()
            XCTAssertEqual(SetupScreen.appeared.last, pages[0], "\(have): page drawn")
            if let navee {
                SetupSession.shared.answerNavee(navee, router: router)
                settle()
                XCTAssertEqual(SetupScreen.appeared.last, pages[1], "\(have), \(navee): page drawn")
            }
            close(window)
        }
    }
}
