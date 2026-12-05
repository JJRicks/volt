// Renders of Widgets Home's Ride recorder card inside WidgetCard: ready (the simulation, parked), recording with its
// distance and energy, recording before either is measured, saving the last ride, and a saved scooter offline (the grey
// disc that connects). At 375 pt (full 343, half 165) and 440 pt (full 404), the type's default height and its minimum
// (the compact recorder), default and the largest text size, dark (and the recording card light). Written only when
// RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class RecorderCardRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-recorder-card-renders-\(UUID().uuidString)"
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

    private static func actions(recording: Bool = false, parts: [String] = [], saving: Bool = false) -> WidgetActions {
        var a = WidgetActions()
        a.recording = recording
        a.recordingClock = recording ? "12:34" : nil
        a.recordingParts = parts
        a.saving = saving
        return a
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let widget = DashboardConfig.Widget(id: "ride", type: "ride")
        let parts = RecorderCardLook.parts(distanceKm: 3.9, measuredWh: 60.6, units: "mi")
        let live = model.startSimulation(charge: .start)
        clock.advance(6_000)
        var scenes: [(String, ScooterConnection, WidgetActions)] = [
            ("ready", live, RecorderCardRenderTests.actions()),
            ("recording", live, RecorderCardRenderTests.actions(recording: true, parts: parts)),
            ("measuring", live, RecorderCardRenderTests.actions(recording: true)),
            ("saving", live, RecorderCardRenderTests.actions(saving: true)),
        ]
        try render(scenes, widget, dir)
        live.close()
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        let offline = model.makeConnection(scooter.id, addPick: nil)
        scenes = [("offline", offline, RecorderCardRenderTests.actions())]
        try render(scenes, widget, dir)
        offline.close()
    }

    @MainActor
    private func render(_ scenes: [(String, ScooterConnection, WidgetActions)], _ widget: DashboardConfig.Widget, _ dir: String) throws {
        for (scene, c, actions) in scenes {
            for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                let row = 64 * max(1, WidgetsGrid.textScale(type))
                for (rows, rowsTag) in [(widget.defaultHeight(), "default"), (widget.minimumHeight(), "min")] {
                    let height = (CGFloat(rows) * row).rounded() - WidgetsGrid.gap
                    for (width, widthTag) in [(CGFloat(343), "375full"), (CGFloat(165), "375half"), (CGFloat(404), "440full")] {
                        var schemes: [ColorScheme] = [.dark]
                        if scene == "recording" && widthTag == "375full" && rowsTag == "default" { schemes.append(.light) }
                        for scheme in schemes {
                            let image = draw(widget, c, actions, size: CGSize(width: width, height: height), type: type, scheme: scheme)
                            let name = "recorder-\(scene)-\(widthTag)-\(rowsTag)-\(scheme == .dark ? "dark" : "light")-\(tag)"
                            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
                        }
                    }
                }
            }
        }
    }

    @MainActor
    private func draw(_ widget: DashboardConfig.Widget, _ c: ScooterConnection, _ actions: WidgetActions, size: CGSize,
                      type: DynamicTypeSize, scheme: ColorScheme) -> UIImage {
        let card = WidgetCard(widget: widget, state: DashboardState(c), connection: c, actions: actions, size: size)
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
