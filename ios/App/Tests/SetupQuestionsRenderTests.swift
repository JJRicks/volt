// #994: setup's question pages and "Best ways for you", rendered at 320 and 375 pt, default and largest text, light
// (and dark at 375, default text), written only when RENDER_DIR is set (remote-test.sh --renders). Each page is reached
// as the app reaches it (#1016 r1): the router's stack of setup pages on the app's NavigationStack, every page from
// AreaRegistry. The riders are made up; no key is involved.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class SetupQuestionsRenderTests: XCTestCase {
    /// Each render: its name, the page, and the answers behind it.
    private static let states: [(String, SetupStep, (SetupSession) -> Void)] = [
        ("path", .path, { _ in }),
        ("path-given", .path, { $0.have = SetupWays.HAVE_NO }),
        ("keep", .keep, { $0.have = SetupWays.HAVE_NO }),
        ("keep-not-sure", .keep, { $0.have = SetupWays.HAVE_NO; $0.navee = SetupWays.NAVEE_NOT_SURE }),
        ("ways-keep", .ways, { SetupRenders.questions("setup-ways-keep", session: $0) }),
        ("ways-volt-only", .ways, { SetupRenders.questions("setup-ways-volt-only", session: $0) }),
        ("ways-key", .ways, { SetupRenders.questions("setup-ways-key", session: $0) }),
        ("ways-refused", .ways, { SetupRenders.questions("setup-ways-refused", session: $0) }),
        ("ways-none", .ways, { $0.path = .ownerFile }),
        ("identity", .identity, { $0.have = SetupWays.HAVE_YES; $0.path = .identity }),
    ]

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let suite = "volt-setup-questions-render-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let session = SetupSession.shared
        defer { session.reset(); settings.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
        let shots: [(Double, String, DynamicTypeSize, UIUserInterfaceStyle, Double)] = [
            (320, "default", .large, .light, 1000), (320, "largest", .accessibility5, .light, 2400),
            (375, "default", .large, .light, 1000), (375, "largest", .accessibility5, .light, 2400),
            (375, "default", .large, .dark, 1000),
        ]
        for (name, step, answers) in Self.states {
            session.reset()
            answers(session)
            if step == .ways, session.path == .account, name != "ways-none" {
                if let first = SetupFlow.Path(rawValue: session.ranking.first) { session.path = first }
            }
            for (width, label, type, style, height) in shots {
                SetupScreen.appeared = []
                let router = Router()
                router.path = Self.stack(step, session)
                let image = render(RoutedPages(router: router), model: model, width: width, type: type, style: style, height: height)
                XCTAssertEqual(SetupScreen.appeared.last, step.id, "\(name): the page drawn through the registry")
                let theme = style == .dark ? "dark" : "light"
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("setup-\(name)-\(Int(width))-\(label)-\(theme).png"))
            }
        }
    }

    /// The pages behind a step as setup's answers stack them (SetupSession.questionStack), the step on top.
    @MainActor
    private static func stack(_ step: SetupStep, _ session: SetupSession) -> [Route] {
        switch step {
        case .path: return [.setup(.path)]
        case .keep: return [.setup(.path), .setup(.keep)]
        case .ways: return session.questionStack
        default: return session.questionStack + [.setup(step)]
        }
    }

    /// RootView's page stack: Home under the router's pages, each page from AreaRegistry.
    private struct RoutedPages: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                HomeScreen().navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
            .environmentObject(router)
        }
    }

    @MainActor
    private func render<V: View>(_ view: V, model: AppModel, width: Double, type: DynamicTypeSize, style: UIUserInterfaceStyle,
                                 height: Double) -> UIImage {
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let page = view
            .environment(\.dynamicTypeSize, type)
            .environmentObject(model).environmentObject(model.bluetooth)
        let host = UIHostingController(rootView: page)
        host.overrideUserInterfaceStyle = style
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = UIWindow(frame: frame)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.4)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        // Tall largest-text pages at 1x: drawHierarchy drew nothing at 2x past about 6,000 px.
        format.scale = height > 1500 ? 1 : 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
