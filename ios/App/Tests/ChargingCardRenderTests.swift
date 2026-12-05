// Renders of Widgets Home's Charging card (two InfoTiles) inside WidgetCard, at a 375 pt and a 440 pt phone's full
// width (339 and 404 pt) and the 375 pt phone's half (165 pt): the simulation charging to an 80% limit, charging with
// no limit, and parked (not charging). Light and dark, default and the largest text size. Written only when
// RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class ChargingCardRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-charging-card-renders-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let scenes: [(String, () -> ScooterConnection)] = [
            ("limit", { let c = self.model.startSimulation(charge: SimulationScene.Charge(startPercent: 74, limit: 80)); self.clock.advance(6_000); return c }),
            ("full", { let c = self.model.startSimulation(charge: SimulationScene.Charge(startPercent: 41.5, limit: 100)); self.clock.advance(6_000); return c }),
            ("idle", { let c = self.model.startSimulation(charge: .start); self.clock.advance(6_000); return c }),
        ]
        let widget = DashboardConfig.Widget(id: "charging", type: "charging")
        for (scene, make) in scenes {
            let c = make()
            for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                let row = 64 * max(1, WidgetsGrid.textScale(type))
                let height = (CGFloat(widget.defaultHeight()) * row).rounded() - WidgetsGrid.gap
                for (width, widthTag) in [(CGFloat(339), "375full"), (CGFloat(404), "440full"), (CGFloat(165), "375half")] {
                    for scheme in [ColorScheme.light, .dark] {
                        let image = render(widget, c, size: CGSize(width: width, height: height), type: type, scheme: scheme)
                        let name = "charging-card-\(scene)-\(widthTag)-\(scheme == .dark ? "dark" : "light")-\(tag)"
                        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                    }
                }
            }
            c.close()
        }
    }

    @MainActor
    private func render(_ widget: DashboardConfig.Widget, _ c: ScooterConnection, size: CGSize, type: DynamicTypeSize,
                        scheme: ColorScheme) -> UIImage {
        let card = WidgetCard(widget: widget, state: DashboardState(c), connection: c, actions: WidgetActions(), size: size)
            .frame(width: size.width, height: size.height)
            .background(scheme == .dark ? Color(white: 0.07) : Color(white: 0.95))
            .environmentObject(model)
            .environment(\.dynamicTypeSize, type)
        let host = UIHostingController(rootView: card)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.4)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
