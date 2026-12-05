// Renders of two Widgets setting tiles side by side holding the UT5 MAX speed caps, in both units: the value shrinks to
// fit, then falls back to the rider's first unit alone ("12.4 mph"), never a cut word or tiny text (#929 r1 F04). At
// 344 and 390 pt, light and dark, default and the largest text. The simulator is the only scooter involved: the caps
// are set by its own plain changes. Written only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class SettingTileLadderRenderTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-tile-ladder-renders-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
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
        let c = model.startSimulation()
        clock.advance(4_000)
        XCTAssertTrue(c.tryValue("speed_limit", to: 32))
        clock.advance(2_000)
        XCTAssertTrue(c.tryValue("drive_speed_limit", to: 20))
        clock.advance(2_000)
        for units in ["dual", "mi", "km"] {
            settings.set(units, forKey: UnitPreferences.unitsKey)
            for width in [CGFloat(344), 390] {
                for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                    for scheme in [ColorScheme.light, .dark] {
                        let height = (64 * max(1, WidgetsGrid.textScale(type))).rounded() - WidgetsGrid.gap
                        let image = render(c, size: CGSize(width: width, height: height), type: type, scheme: scheme)
                        let file = "tile-ladder-\(units)-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)"
                        try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file + ".png"))
                    }
                }
            }
        }
        c.close()
    }

    @MainActor
    private func render(_ c: ScooterConnection, size: CGSize, type: DynamicTypeSize, scheme: ColorScheme) -> UIImage {
        let tiles = SettingTilesWidget(ids: ["feature:speed_limit", "feature:drive_speed_limit"], connection: c, actions: WidgetActions())
            .frame(width: size.width, height: size.height)
            .padding(16)
            .background(scheme == .dark ? Color(white: 0.07) : Color(white: 0.95))
            .environmentObject(model)
            .defaultAppStorage(settings)
            .environment(\.dynamicTypeSize, type)
        let host = UIHostingController(rootView: tiles)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let bounds = CGSize(width: size.width + 32, height: size.height + 32)
        let window = UIWindow(frame: CGRect(origin: .zero, size: bounds))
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
