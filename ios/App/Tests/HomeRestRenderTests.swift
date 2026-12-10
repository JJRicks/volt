// RA1b renders (RENDER_DIR only; remote-test.sh --renders): Clean Home while connecting, its status line ending in
// Volt's spinner (A14), and live with every press held (the quick actions' ripple, A16; the header's discs), at 375, 393
// and 440 pt, dark and light, default and the largest text; Widgets Home without the header's gear (A4); on the iPhone
// Duo open (951 x 669) both Homes with 24 pt sides (A23). ra1b-<scene>-<width>-<scheme>-<text>.png

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HomeRestRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-ra1b-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: UserDefaults(suiteName: suite)!,
                         makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        var shots: [(CGFloat, CGFloat, String, DynamicTypeSize)] = []
        for width: CGFloat in [375, 393, 440] {
            shots.append((width, 852, "default", .large))
            shots.append((width, 852, "largest", .accessibility5))
        }
        shots.append((951, 669, "duo", .large))
        for (width, height, tag, type) in shots {
            for scheme in [ColorScheme.dark, .light] {
                let name = "\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)"
                model.setWidgetsHome(false)
                let c = model.startSimulation(charge: SimulationScene.Charge(pluggedIn: false))
                // Not yet connected: "Connecting…" and the spinner.
                try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: false), out, "ra1b-clean-connecting-" + name)
                clock.advance(6_000)
                try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: true), out, "ra1b-clean-held-" + name)
                model.setWidgetsHome(true)
                try write(drawPage(width: width, height: height, type: type, scheme: scheme, held: false), out, "ra1b-widgets-" + name)
                c.close()
            }
        }
    }

    private func write(_ image: UIImage, _ dir: URL, _ name: String) throws {
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(name + ".png"))
    }

    @MainActor
    private func drawPage(width: CGFloat, height: CGFloat, type: DynamicTypeSize, scheme: ColorScheme, held: Bool) -> UIImage {
        let page = NavigationStack { HomeScreen() }
            .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
            .environment(\.dynamicTypeSize, type)
            .environment(\.voltPressHeld, held)
        return draw(page, size: CGSize(width: width, height: height), scheme: scheme, type: type)
    }

    @MainActor
    private func draw<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, type: DynamicTypeSize) -> UIImage {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = PageHeaderRenderTests.sceneWindow(width: size.width, height: size.height)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(1.0)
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
