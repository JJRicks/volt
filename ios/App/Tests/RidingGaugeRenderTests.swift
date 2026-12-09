// Renders of riding mode's gauges (the power bar, Halo's ring, Trace's chart, Focus's segments and dividers) on the
// simulation's ride loop, for side-by-side checks against Android's: Focus, Halo and Trace, moving (a minute and a half
// in, cruising after a stop) and stopped (after the loop's brake), at 375, 393 and 440 pt wide, Dark and Light. Written
// only when RENDER_DIR is set (remote-test.sh --renders). Synthetic data only.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

private final class GaugeRenderPhone: RidingPhoneControls, RidingPhoneMemory {
    var brightness = 0.5
    var savedBrightness: Double?
    func setIdleTimerDisabled(_ disabled: Bool) {}
    func holdOrientation(_ hold: Bool) {}
}

@MainActor
final class RidingGaugeRenderTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var app: AppModel!
    private var root: URL!

    override func setUp() {
        suite = "volt-riding-gauge-renders-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        settings.set(false, forKey: PrefsRegistry.App.phoneGps.name)
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        app = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                       makeScheduler: { [unowned self] in self.clock }, policyClock: clock, ridesRoot: root)
        app.rides.timerTicks = false
        RidingModel.reduceMotionOverride = true
    }

    override func tearDown() {
        app.connection?.close()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        RidingModel.reduceMotionOverride = nil
    }

    private func drain() {
        app.rides.drain()
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }

    /// Riding mode in a frame on the simulation, `seconds` into its ride loop. Unplugged and unlocked: a locked
    /// simulated scooter stands still (SimulationScene.riding), and Charge's defaults are plugged in and locked.
    private func open(_ frame: String, seconds: Int) -> RidingModel {
        let c = app.startSimulation(charge: SimulationScene.Charge(startPercent: 64, limit: 50, pluggedIn: false, locked: false))
        let config = RidingConfig(UserDefaultsPrefStorage(settings), profileId: c.scooterID?.uuidString ?? app.activeScooter?.id.uuidString ?? "simulation")
        let layout = config.layout()
        if layout.setFrame(frame) { config.save(layout) }
        clock.advance(4_000)
        drain()
        let owner = RidingPhone()
        let phone = GaugeRenderPhone()
        owner.attach(phone, memory: phone)
        let m = RidingModel(app: app, clock: clock, settings: settings, phone: owner, wall: { [unowned self] in 1_783_000_000_000 + self.clock.nowMs },
                            zone: { TimeZone(identifier: "America/Boise")! })
        m.start()
        drain()
        c.simulationScene?.scene = .riding
        for _ in 0..<seconds { clock.advance(1_000); drain() }
        return m
    }

    private func render(_ m: RidingModel, width: CGFloat, height: CGFloat, scheme: ColorScheme) -> UIImage {
        let host = UIHostingController(rootView: RidingView(model: m, leave: {}).environment(\.dynamicTypeSize, .large))
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let window = UIWindow(frame: bounds)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.5)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in host.view.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        // Moving: 90 s in (the last minute holds the loop's brake, stop and pull-away); stopped: 58 s in, after the brake.
        for frame in [RidingLayout.FOCUS, RidingLayout.HALO, RidingLayout.TRACE] {
            for (motion, seconds) in [("moving", 90), ("stopped", 58)] {
                let m = open(frame, seconds: seconds)
                XCTAssertEqual(m.snapshot.frame, frame)
                for (width, height) in [(CGFloat(375), CGFloat(667)), (393, 852), (440, 956)] {
                    for scheme in [ColorScheme.dark, .light] {
                        let image = render(m, width: width, height: height, scheme: scheme)
                        let name = "riding-gauges-\(frame)-\(motion)-\(scheme == .dark ? "dark" : "light")-w\(Int(width)).png"
                        try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(name))
                    }
                }
                m.close()
                app.connection?.close()
                drain()
            }
        }
    }
}
