// Renders of Home's chart widgets (Live trend, History chart, Reported health) and of a Live trend in each colour, on
// the simulated UT5 MAX, as cards the grid's sizes, light and dark, default and the largest text size. Written only
// when RENDER_DIR is set (TEST_RUNNER_RENDER_DIR for xcodebuild); remote-test.sh --renders brings them back.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class WidgetChartRenderTests: XCTestCase {
    private var suite: String!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-widget-chart-renders-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        c.simulationScene?.pluggedIn = false
        let state = DashboardState(c)
        var cards: [(String, DashboardConfig.Widget, CGSize)] = []
        for (type, metric) in [("live", "power_w"), ("history", "speed_kmh"), ("health", "")] {
            let w = DashboardConfig.Widget(id: type, type: type)
            if !metric.isEmpty { w.metric = metric }
            cards.append((type, w, CGSize(width: 361, height: type == "health" ? 310 : 246)))
            cards.append((type + "-narrow", w, CGSize(width: 175, height: type == "health" ? 310 : 246)))
        }
        let absolute = DashboardConfig.Widget(id: "abs", type: "history")
        absolute.metric = "battery_percent"; absolute.absoluteAxis = true; absolute.color = 1
        cards.append(("history-absolute-blue", absolute, CGSize(width: 361, height: 246)))
        for (name, widget, size) in cards {
            for scheme in [ColorScheme.light, .dark] {
                for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                    let card = WidgetCard(widget: widget, state: state, connection: c, actions: WidgetActions(), size: size)
                        .frame(width: size.width, height: size.height)
                        .padding(12)
                        .background(scheme == .dark ? Color(white: 0.07) : Color(white: 0.95))
                        .environmentObject(model)
                        .environment(\.colorScheme, scheme)
                        .environment(\.dynamicTypeSize, type)
                    let renderer = ImageRenderer(content: card)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage)
                    let file = URL(fileURLWithPath: dir).appendingPathComponent("widget-chart-\(name)-\(scheme == .dark ? "dark" : "light")-\(tag).png")
                    try XCTUnwrap(image.pngData()).write(to: file)
                }
            }
        }
    }
}
