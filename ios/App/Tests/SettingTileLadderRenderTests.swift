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

    /// #933 F05: the ladder's last rung never draws under its 13.5 pt floor. A value too long for its line even there
    /// draws its first words exactly as the floor size does with room to spare (only cut at its end), where a scaled
    /// rung would draw them smaller.
    @MainActor
    func testTheLastRungKeepsItsFloorSize() throws {
        let words = "Kilometers per hour, then more words than any tile holds"
        let floor = try XCTUnwrap(SettingTile.valueSizes.last)
        XCTAssertEqual(floor, 13.5)
        let narrow = try pixels(SettingTileValue(full: words, short: nil), width: 90)
        let roomy = try pixels(Text(words).font(VoltTypeSpec(.bold, floor, .title3).font).lineLimit(1).fixedSize(), width: 900)
        // The first 60 pt (120 px at 2x), well before the narrow line's ellipsis.
        var ink = 0, differ = 0
        for y in 0..<narrow.height {
            for x in 0..<120 {
                let a = narrow.alpha(x, y), b = roomy.alpha(x, y)
                if b > 0 { ink += 1 }
                if abs(Int(a) - Int(b)) > 8 { differ += 1 }
            }
        }
        XCTAssertGreaterThan(ink, 200, "the words are drawn there")
        XCTAssertLessThan(differ, ink / 50, "the same glyphs at the same size: \(differ) of \(ink) differ")
    }

    private struct Pixels {
        let width: Int, height: Int, bytes: [UInt8]
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
    }

    /// A view's coverage at 2x on a clear background, leading-aligned in a line `width` pt wide and 40 pt high.
    @MainActor
    private func pixels<V: View>(_ view: V, width: CGFloat) throws -> Pixels {
        let host = UIHostingController(rootView: view.foregroundStyle(Color.black)
            .frame(width: width, height: 40, alignment: .leading).environment(\.dynamicTypeSize, .large))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 40))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.2)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let w = Int(width) * 2, h = 80
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.translateBy(x: 0, y: CGFloat(h))
            context.scaleBy(x: 2, y: -2)
            UIGraphicsPushContext(context)
            let ok = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            UIGraphicsPopContext()
            return ok
        }
        window.isHidden = true
        window.rootViewController = nil
        XCTAssertTrue(drawn)
        return Pixels(width: w, height: h, bytes: bytes)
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
