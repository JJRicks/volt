// Renders of Widgets Home's Battery overview card (BatteryCell and its strips) inside WidgetCard, in a window at the
// grid's cell sizes (full width and half, the default six rows and the minimum four): the simulation at 78% and at 9%,
// charging at 41%, and a saved scooter with no reading. Light and dark, default and the largest text size. Written
// only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class BatteryCardRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-battery-card-renders-\(UUID().uuidString)"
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
        var scenes: [(String, () -> ScooterConnection)] = []
        for (name, start, plugged) in [("78", 78.0, false), ("low", 9.0, false), ("charging", 41.5, true)] {
            scenes.append((name, {
                let c = self.model.startSimulation(charge: SimulationScene.Charge(startPercent: start, limit: 100))
                c.simulationScene?.pluggedIn = plugged
                self.clock.advance(6_000)
                return c
            }))
        }
        scenes.append(("unknown", {
            let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
            self.model.store.put(scooter)
            return self.model.makeConnection(scooter.id, addPick: nil)
        }))
        let widget = DashboardConfig.Widget(id: "battery", type: "battery")
        for (scene, make) in scenes {
            let c = make()
            for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                let row = 64 * max(1, WidgetsGrid.textScale(type))
                for (rows, rowsTag) in [(widget.defaultHeight(), "default"), (widget.minimumHeight(), "min")] {
                    let height = (CGFloat(rows) * row).rounded() - WidgetsGrid.gap
                    for (width, widthTag) in [(CGFloat(361), "full"), (CGFloat(175), "half")] {
                        for scheme in [ColorScheme.light, .dark] {
                            let image = render(widget, c, size: CGSize(width: width, height: height), type: type, scheme: scheme)
                            let name = "battery-card-\(scene)-\(widthTag)-\(rowsTag)-\(scheme == .dark ? "dark" : "light")-\(tag)"
                            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                        }
                    }
                }
            }
            c.close()
        }
        // #860 r1: a last-known range beside a live level, inside the fill (78%) and above it (9%): full ink after a
        // clock inside, muted above.
        for (percent, tag) in [(78.0, "inside"), (9.0, "above")] {
            for (width, widthTag) in [(CGFloat(361), "full"), (CGFloat(175), "half")] {
                for scheme in [ColorScheme.light, .dark] {
                    let cell = BatteryCellView(percent: percent, detail: [UnitWords.about("20 mi")], charging: false, live: true,
                                               detailLive: false)
                    let image = render(cell, size: CGSize(width: width, height: 150), type: .large, scheme: scheme)
                    let name = "battery-cell-old-range-\(tag)-\(widthTag)-\(scheme == .dark ? "dark" : "light")"
                    try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                }
            }
        }
    }

    @MainActor
    private func render(_ widget: DashboardConfig.Widget, _ c: ScooterConnection, size: CGSize, type: DynamicTypeSize,
                        scheme: ColorScheme) -> UIImage {
        render(WidgetCard(widget: widget, state: DashboardState(c), connection: c, actions: WidgetActions(), size: size),
               size: size, type: type, scheme: scheme)
    }

    @MainActor
    private func render<V: View>(_ view: V, size: CGSize, type: DynamicTypeSize, scheme: ColorScheme) -> UIImage {
        let card = view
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
