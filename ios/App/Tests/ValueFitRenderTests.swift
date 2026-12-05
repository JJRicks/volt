// Renders of the cards whose values fit as Android's FittedValue does (#891's batch 3): the Trip card's strip (92 pt
// cells, at most three columns, value over name), a single reading and the scooter card (values on up to two lines),
// a long card title on a half-width card (the title's ladder) and the Readings card (InfoTiles). The simulation's Parked scene, at
// full width and half, the default height and the minimum, light and dark, default and the largest text size. Written
// only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class ValueFitRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-value-fit-renders-\(UUID().uuidString)"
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

    private func widgets() -> [(String, DashboardConfig.Widget)] {
        var metric = DashboardConfig.Widget(id: "metric", type: "metric")
        metric.metric = "remaining_range_km"
        // #900 r1: a long custom title on a note (rendered at 375 half too: two lines with "…", never empty).
        let note = DashboardConfig.Widget(id: "note", type: "note")
        note.title = "Weekly charging checklist for the commute"
        note.note = "Tyres, lights, brakes"
        return [("trip", DashboardConfig.Widget(id: "trip", type: "trip")), ("metric", metric),
                ("scooter", DashboardConfig.Widget(id: "scooter", type: "scooter")),
                ("charging", DashboardConfig.Widget(id: "charging", type: "charging")),
                ("readings", DashboardConfig.Widget(id: "readings", type: "readings")), ("note", note)]
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let c = model.startSimulation(charge: .start)
        clock.advance(6_000)
        for (name, widget) in widgets() {
            for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                let row = 64 * max(1, WidgetsGrid.textScale(type))
                for (rows, rowsTag) in [(widget.defaultHeight(), "default"), (widget.minimumHeight(), "min")] {
                    let height = (CGFloat(rows) * row).rounded() - WidgetsGrid.gap
                    for (width, widthTag) in [(CGFloat(343), "375full"), (CGFloat(404), "440full"), (CGFloat(165), "375half")] {
                        for scheme in [ColorScheme.light, .dark] {
                            let image = render(widget, c, size: CGSize(width: width, height: height), type: type, scheme: scheme)
                            let file = "value-fit-\(name)-\(widthTag)-\(rowsTag)-\(scheme == .dark ? "dark" : "light")-\(tag)"
                            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(file + ".png"))
                        }
                    }
                }
            }
        }
        c.close()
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
