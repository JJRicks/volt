// Home's chart widgets (Live trend, History chart, Reported health) drawn INSIDE WidgetCard at the grid's real cell
// sizes (a column of a 393 pt phone, full width and half, the default and the minimum rows), in a window so the card's
// scrolling body draws as on Home: with saved points, with none, and in the simulation (#819 r1 F01). Every card must
// draw something in its chart band (a blank band was the bug); PNGs, light and dark at the default and the largest
// text size, are written only when RENDER_DIR is set (TEST_RUNNER_RENDER_DIR; remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetChartRenderTests: XCTestCase {
    private var suite: String!
    private var root: URL!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-widget-chart-renders-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-widget-charts-" + UUID().uuidString, isDirectory: true)
        let settings = UserDefaults(suiteName: suite)!
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, policyClock: clock, ridesRoot: root)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private static let width: CGFloat = 361

    /// The grid's cells: full width or half (two columns), at a type's default and minimum rows.
    private func cells(_ widget: DashboardConfig.Widget, textScale: CGFloat) -> [(String, CGSize)] {
        let row = 64 * max(1, textScale)
        let half = ((WidgetChartRenderTests.width + WidgetsGrid.gap) / 2).rounded(.down) - WidgetsGrid.gap
        var out: [(String, CGSize)] = []
        for (tag, rows) in [("default", widget.defaultHeight()), ("min", widget.minimumHeight())] {
            let height = (CGFloat(rows) * row).rounded() - WidgetsGrid.gap
            out.append(("full-\(tag)", CGSize(width: WidgetChartRenderTests.width, height: height)))
            out.append(("half-\(tag)", CGSize(width: half, height: height)))
        }
        return out
    }

    private func widgets(_ metric: String) -> [DashboardConfig.Widget] {
        ["live", "history", "health"].map { type in
            let w = DashboardConfig.Widget(id: type, type: type)
            if type != "health" { w.metric = metric }
            return w
        }
    }

    private func reading(_ key: String, _ number: Double, unit: String, at wall: Int64) -> HistoryReading {
        HistoryReading(key: key, label: key, group: "Battery", value: JavaFormat.fixed(number, 0) + " " + unit, unit: unit,
                       number: number, capturedWallMs: wall, live: true)
    }

    /// A saved scooter whose history holds the last 14 minutes of battery, health and charges, shown idle.
    private func savedWithPoints() throws -> ScooterConnection {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for i in 0..<28 {
            let wall = now - Int64(28 - i) * 30_000
            var readings = OrderedMap<HistoryReading>()
            readings.put("battery_percent", reading("battery_percent", 80 - Double(i) * 0.7, unit: "%", at: wall))
            readings.put("battery_health_percent", reading("battery_health_percent", 97 - Double(i % 3), unit: "%", at: wall))
            readings.put("charge_cycles", reading("charge_cycles", 41, unit: "", at: wall))
            model.history.record(scooter.id.uuidString, HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall),
                                 session: 1, enabled: true)
        }
        model.history.drain()
        model.select(scooter.id)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.scooterID, scooter.id)
        return c
    }

    @MainActor
    func testChartsDrawInsideTheirCards() throws {
        let dir = ProcessInfo.processInfo.environment["RENDER_DIR"]
        var scenes: [(String, () throws -> (ScooterConnection, String))] = []
        scenes.append(("points", { (try self.savedWithPoints(), "battery_percent") }))
        scenes.append(("empty", {
            let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
            self.model.store.put(scooter)
            self.model.select(scooter.id)
            self.model.showIdle(scooter.id)
            let c = try XCTUnwrap(self.model.connection)
            XCTAssertEqual(c.scooterID, scooter.id, "the scooter with no history, not the first one")
            return (c, "battery_percent")
        }))
        scenes.append(("sim", {
            let c = self.model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
            c.simulationScene?.pluggedIn = false
            self.clock.advance(3_000)
            return (c, "power_w")
        }))
        // Without RENDER_DIR, only light at the default size (the band check); with it, dark and the largest text too.
        let sizes: [(String, DynamicTypeSize)] = dir == nil ? [("default", .large)] : [("default", .large), ("ax5", .accessibility5)]
        let schemes: [ColorScheme] = dir == nil ? [.light] : [.light, .dark]
        for (scene, make) in scenes {
            let (c, metric) = try make()
            for widget in widgets(metric) {
                for (tag, type) in sizes {
                    let scale = WidgetsGrid.textScale(type)
                    for (cellName, size) in cells(widget, textScale: scale) {
                        for scheme in schemes {
                            let image = render(widget, c, size: size, type: type, scheme: scheme)
                            let name = "widget-chart-\(scene)-\(widget.type)-\(cellName)-\(scheme == .dark ? "dark" : "light")-\(tag)"
                            if tag == "default" {
                                XCTAssertGreaterThan(WidgetChartRenderTests.inked(image, from: 46, to: 46 + 100), 150,
                                                     "\(name): the chart band is blank")
                            }
                            if let dir {
                                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                            }
                        }
                    }
                }
            }
            c.close()
        }
    }

    /// The card at its cell's size in a window (the card's ScrollView draws only there), after the history answers.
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
        let end = Date().addingTimeInterval(0.5)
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

    /// Pixels (at the image's scale) in the band between two heights (pt) that differ from the card's own surface,
    /// read at the band's left inside the card's padding.
    static func inked(_ image: UIImage, from top: CGFloat, to bottom: CGFloat) -> Int {
        guard let cg = image.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let perRow = cg.bytesPerRow, perPixel = cg.bitsPerPixel / 8, scale = image.scale
        let y0 = Int(top * scale), y1 = min(cg.height, Int(bottom * scale))
        guard y0 < y1, perPixel >= 3 else { return 0 }
        let base = y0 * perRow + Int(6 * scale) * perPixel
        let surface = (0..<3).map { Int(bytes[base + $0]) }
        var count = 0
        for y in y0..<y1 {
            for x in Int(14 * scale)..<(cg.width - Int(14 * scale)) {
                let i = y * perRow + x * perPixel
                if (0..<3).contains(where: { abs(Int(bytes[i + $0]) - surface[$0]) > 24 }) { count += 1 }
            }
        }
        return count
    }
}
