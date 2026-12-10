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

    /// #933 F05: the ladder's last rung never draws under its floor, Android's 12 sp (12.67 pt at the tile's 19 pt;
    /// #941 F03). A value too long for its line even there draws its first letters ("Kilom", the first 40 pt, before
    /// any cut) as tall as the floor size does with room to spare; a rung scaled down to 0.8 of the floor draws them
    /// visibly shorter, so the check can tell the two apart.
    @MainActor
    func testTheLastRungKeepsItsFloorSize() throws {
        let words = "Kilometers per hour, then more words than any tile holds"
        let floor = try XCTUnwrap(SettingTile.valueSizes.last)
        XCTAssertEqual(floor, 19 * 12 / 18, accuracy: 0.001)
        let font = VoltTypeSpec(.bold, floor, .title3).font
        // The first 40 pt only: "Kilom" at the floor, a few more letters when scaled, never the descender of "per".
        let narrow = try XCTUnwrap(try pixels(SettingTileValue(full: words, short: nil), width: 90).inkHeight(columns: 80))
        let roomy = try XCTUnwrap(try pixels(Text(words).font(font).lineLimit(1).fixedSize(), width: 900).inkHeight(columns: 80))
        let scaled = try XCTUnwrap(try pixels(Text(words).font(font).lineLimit(1).minimumScaleFactor(0.8), width: 90).inkHeight(columns: 80))
        XCTAssertLessThanOrEqual(abs(narrow - roomy), 1, "the floor size: \(narrow) px against \(roomy) px")
        XCTAssertGreaterThanOrEqual(roomy - scaled, 2, "the check sees a scaled rung: \(scaled) px against \(roomy) px")
    }

    /// #941 F03: "Dual motor" in a toggle tile too narrow for it beside the power cue at the floor size. The cue gives
    /// way (QuickAccessGrid.measureTile), and in the room that leaves the value draws whole: as wide as with room to
    /// spare, never "Dual mo…". A tile with room for both keeps its cue; a chevron tile 110 pt or wider keeps its chevron.
    @MainActor
    func testATogglesCueGivesWayBeforeItsValueIsCut() throws {
        let words = "Dual motor"
        let font = VoltTypeSpec(.bold, try XCTUnwrap(SettingTile.valueSizes.last), .title3).uiFont(.large)
        let need = ceil((words as NSString).size(withAttributes: [.font: font]).width)
        // With the cue the line has need - 26 pt (too little); without it, need + 10.
        let tile = need + 2 * 14 + 10
        XCTAssertFalse(SettingTile.showsCue(width: tile, toggle: true, full: words, short: nil, type: .large))
        XCTAssertTrue(SettingTile.showsCue(width: tile + 36, toggle: true, full: words, short: nil, type: .large))
        XCTAssertTrue(SettingTile.showsCue(width: max(tile, SettingTile.cueMinWidth), toggle: false, full: words, short: nil, type: .large))
        XCTAssertTrue(SettingTile.showsCue(width: 0, toggle: true, full: words, short: nil, type: .large), "not yet measured")
        let room = tile - 2 * 14
        // The value whole at each of the ladder's sizes; the ladder draws the largest that fits.
        var wholes: [Int] = []
        for size in SettingTile.valueSizes {
            let text = Text(words).font(VoltTypeSpec(.bold, size, .title3).font).lineLimit(1).fixedSize()
            wholes.append(try XCTUnwrap(try pixels(text, width: 400).inkWidth()))
        }
        let fitted = try XCTUnwrap(try pixels(SettingTileValue(full: words, short: nil), width: room).inkWidth())
        XCTAssertTrue(wholes.contains { abs($0 - fitted) <= 1 }, "drawn whole: \(fitted) px, whole \(wholes)")
        // The control: beside the cue (need - 26 pt) the same value is cut, narrower than it is whole at any size.
        let cut = try XCTUnwrap(try pixels(SettingTileValue(full: words, short: nil), width: room - 36).inkWidth())
        XCTAssertFalse(wholes.contains { abs($0 - cut) <= 1 }, "the check sees a cut value: \(cut) px, whole \(wholes)")
    }

    private struct Pixels {
        let width: Int, height: Int, bytes: [UInt8]
        func alpha(_ x: Int, _ y: Int) -> UInt8 { bytes[(y * width + x) * 4 + 3] }
        /// The rows from the first to the last with any ink in the first `columns` px, nil when nothing is drawn there.
        func inkHeight(columns: Int) -> Int? {
            let span: Int = min(columns, width)
            let rows: [Int] = (0..<height).filter { (y: Int) -> Bool in (0..<span).contains { alpha($0, y) > 40 } }
            guard let top = rows.first, let bottom = rows.last else { return nil }
            return bottom - top + 1
        }
        /// The columns from the first to the last with any ink, nil when nothing is drawn.
        func inkWidth() -> Int? {
            let columns: [Int] = (0..<width).filter { (x: Int) -> Bool in (0..<height).contains { alpha(x, $0) > 40 } }
            guard let first = columns.first, let last = columns.last else { return nil }
            return last - first + 1
        }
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

    /// P4 (port I): QuickAccessGrid.measureTile shows a tile's cue, chevron or power, only from 110 dp wide (times the
    /// text scale, at least 1). At 320 pt four tiles are about 70 pt wide: no chevron, so the charge limit's short "80%"
    /// fits whole instead of ending in "…". Wider tiles keep theirs; the toggle rule still applies above the width.
    @MainActor
    func testANarrowTileHasNoCue() {
        let saved = VoltTextScale.factor
        defer { VoltTextScale.factor = saved }
        VoltTextScale.factor = 1
        XCTAssertFalse(SettingTile.showsCue(width: 70, toggle: false, full: "Default (80%)", short: "80%", type: .large), "a narrow chevron tile")
        XCTAssertFalse(SettingTile.showsCue(width: 70, toggle: true, full: "Off", short: nil, type: .large), "a narrow toggle tile")
        XCTAssertFalse(SettingTile.showsCue(width: SettingTile.cueMinWidth - 1, toggle: false, full: "80%", short: nil, type: .large))
        XCTAssertTrue(SettingTile.showsCue(width: SettingTile.cueMinWidth, toggle: false, full: "80%", short: nil, type: .large))
        XCTAssertTrue(SettingTile.showsCue(width: SettingTile.cueMinWidth, toggle: true, full: "Off", short: nil, type: .large))
        // With larger text the line moves up with it, as Android's factor: Volt's 140% needs 154 pt.
        VoltTextScale.factor = 1.4
        let scale = WidgetsGrid.textScale(.large)
        XCTAssertGreaterThan(scale, 1.3)
        XCTAssertFalse(SettingTile.showsCue(width: SettingTile.cueMinWidth * scale - 1, toggle: false, full: "80%", short: nil, type: .large))
        XCTAssertTrue(SettingTile.showsCue(width: SettingTile.cueMinWidth * scale + 1, toggle: false, full: "80%", short: nil, type: .large))
    }
}
