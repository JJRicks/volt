import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// Renders (RENDER_DIR, remote-test.sh --renders): Settings, My scooters and the Ride page as routed pages on the
/// simulation, at 320 and 375 pt, dark and light, at rest and with every Volt press held (a still can't hold a finger, so
/// the render-only voltPressHeld draws each control's pressed look at once: rows tinted, buttons and tiles tinted at 98%).
/// feel-<page>-<width>-<scheme>-<rest|held>.png
final class VoltFeelRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-feel-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!, makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private struct Stack: View {
        @ObservedObject var router: Router
        let held: Bool
        var body: some View {
            NavigationStack(path: $router.path) {
                Color.clear.navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
            .environment(\.voltPressHeld, held)
        }
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        _ = model.startSimulation()
        clock.advance(6_000)
        let pages: [(String, Route)] = [("settings", .settings), ("scooters", .scooters), ("ride", .ride)]
        for (name, route) in pages {
            for width: CGFloat in [320, 375] {
                for scheme in [UIUserInterfaceStyle.dark, .light] {
                    for held in [false, true] {
                        let router = Router()
                        router.path = [route]
                        let host = UIHostingController(rootView: Stack(router: router, held: held)
                            .environmentObject(model!).environmentObject(model.bluetooth).environmentObject(router))
                        host.overrideUserInterfaceStyle = scheme
                        let window = PageHeaderRenderTests.sceneWindow(width: width, height: 667)
                        window.overrideUserInterfaceStyle = scheme
                        window.rootViewController = host
                        window.makeKeyAndVisible()
                        settle(0.6)
                        let file = "feel-\(name)-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(held ? "held" : "rest").png"
                        try draw(host, to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                        window.isHidden = true
                        window.rootViewController = nil
                    }
                }
            }
        }
    }

    /// #1052 r1 F03: Home's round and pill buttons at rest and held: the RIDE pill and the editor's Done in Android's
    /// white pill tint, the pencil, Search and Settings discs in a circle. feel-round-375-<scheme>-<rest|held>.png
    private struct RoundSites: View {
        let viewing: WidgetsEditor
        let editing: WidgetsEditor
        var body: some View {
            VStack(alignment: .trailing, spacing: 24) {
                WidgetsHeaderActions(editor: viewing, openRide: {}, rideInline: true)
                WidgetsHeaderActions(editor: editing, openRide: {}, rideInline: true)
                HStack(spacing: 8) {
                    WidgetsRenamePencil {}
                    CleanHeaderButton(icon: "search", spoken: "Search") {}
                    CleanHeaderButton(icon: "gear", spoken: "Settings") {}
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .background(VoltPalette.background)
        }
    }

    @MainActor
    func testRoundAndPillRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        for scheme in [UIUserInterfaceStyle.dark, .light] {
            for held in [false, true] {
                let viewing = WidgetsEditor(config: DashboardConfig(store: MemoryDashboardStore(), profileId: "a"))
                let editing = WidgetsEditor(config: DashboardConfig(store: MemoryDashboardStore(), profileId: "b"), editing: true)
                let host = UIHostingController(rootView: RoundSites(viewing: viewing, editing: editing).environment(\.voltPressHeld, held))
                host.overrideUserInterfaceStyle = scheme
                let window = PageHeaderRenderTests.sceneWindow(width: 375, height: 300)
                window.overrideUserInterfaceStyle = scheme
                window.rootViewController = host
                window.makeKeyAndVisible()
                settle(0.4)
                let file = "feel-round-375-\(scheme == .dark ? "dark" : "light")-\(held ? "held" : "rest").png"
                try draw(host, to: URL(fileURLWithPath: dir).appendingPathComponent(file))
                window.isHidden = true
                window.rootViewController = nil
            }
        }
    }

    @MainActor
    private func draw(_ host: UIViewController, to url: URL) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: url)
    }

    private func settle(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
