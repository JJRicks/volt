// Widgets Home's gaps between its stacked cards (owner, Dec 9 2026: "padding missing between the lock bar, reading
// tiles, setting tiles, and ride scooter widget"). Android's Grid gives every card its cells less a 10 dp gap
// (DashboardScreen.Grid.onMeasure: h * rowHeight - 10), and the frameless cards (lock bar, reading tiles, setting tiles)
// draw inside that frame with no padding of their own (Tile.onMeasure: frameless, pad 0), so the page shows 10 dp of
// background between any two of them, and between reading-tile rows (ReadingTiles' gap). These tests draw the
// simulation's default dashboard (parked, live) at 320 and 375 pt, default and the largest text, dark and light, and
// measure the background between the cards in the drawing itself: what the owner sees, not what a frame says.
// With RENDER_DIR set (remote-test.sh --renders) the drawings, and the whole Home page around them (and the iPhone Duo's
// 951 pt open width), are written as PNGs too.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetsHomeSpacingTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-widgets-spacing-\(UUID().uuidString)"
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

    /// The stacked cards the owner named, top to bottom, in the default dashboard.
    static let stack = ["lockbar", "tiles", "shortcuts", "ride"]

    /// The page's sides (MainActivity: the page scroll's 18 dp padding on a phone; VoltMetrics.pageSide).
    static let side: CGFloat = VoltMetrics.pageSide

    /// The measures behind the gaps, as Android's: the grid's 10 pt between cards and the page's 18 pt sides; a one-row
    /// card is 54 pt at the default text (64 less the gap), the lock bar exactly that; a setting tile in it can't keep
    /// 8 pt above and below its name and value, so it takes 3 and its value steps down to the room left
    /// (QuickAccessGrid.measureTile: 12.5 sp name, 18 sp value, 3 dp in 54 dp), and so stays inside its card.
    func testTheGridsMeasuresAsAndroids() throws {
        XCTAssertEqual(WidgetsGrid.gap, 10)
        XCTAssertEqual(VoltMetrics.pageSide, 18)
        let row = (64 * max(1, WidgetsGrid.textScale(.large))).rounded() - WidgetsGrid.gap
        XCTAssertEqual(row, 54)
        XCTAssertEqual(CGFloat(HomeLockBarFit.heightDp(scale: 1)), row)
        XCTAssertEqual(SettingTile.verticalPadding, 8)
        XCTAssertEqual(SettingTile.compactVerticalPadding, 3)
        let label = VoltType.readingLabel.uiFont(.large).lineHeight
        XCTAssertEqual(VoltType.readingLabel.size, 12.5)
        func value(_ size: CGFloat) -> CGFloat { VoltTypeSpec(.bold, size, .title3).uiFont(.large).lineHeight }
        let largest = try XCTUnwrap(SettingTile.valueSizes.first)
        XCTAssertGreaterThan(2 * SettingTile.verticalPadding + label + value(largest), row, "8 pt doesn't fit a one-row card")
        XCTAssertGreaterThan(2 * SettingTile.compactVerticalPadding + label + value(largest), row, "nor 3 at the largest value")
        let fitted = SettingTile.valueSizes.first { 2 * SettingTile.compactVerticalPadding + label + value($0) <= row }
        XCTAssertEqual(fitted, 17.5, "the largest rung under Android's 18 sp")
        // The largest text: a one-row card is tall enough for 8 pt and the largest value.
        let tall = (64 * max(1, WidgetsGrid.textScale(.accessibility5))).rounded() - WidgetsGrid.gap
        let big = VoltType.readingLabel.uiFont(.accessibility5).lineHeight + VoltTypeSpec(.bold, largest, .title3).uiFont(.accessibility5).lineHeight
        XCTAssertLessThanOrEqual(2 * SettingTile.verticalPadding + big, tall)
        // There a row is 64 × 53/17 = 199.5 pt: a card's foot is rounded as its top is, so the card under it starts the
        // grid's 10 pt below at any row and span (rounding the height on its own left 9 pt under the setting tiles).
        let rowAtLargest = 64 * max(1, WidgetsGrid.textScale(.accessibility5))
        XCTAssertNotEqual(rowAtLargest, rowAtLargest.rounded(), "a row isn't a whole number of points at the largest text")
        for y in 0..<12 {
            for h in 1...3 {
                let upper = WidgetsGrid.frame(DashboardLayout.Cell("upper", 0, y, 1, h), columnWidth: 100, rowHeight: rowAtLargest)
                let lower = WidgetsGrid.frame(DashboardLayout.Cell("lower", 0, y + h, 1, 1), columnWidth: 100, rowHeight: rowAtLargest)
                XCTAssertEqual(lower.minY - upper.maxY, WidgetsGrid.gap, "a \(h)-row card at row \(y)")
            }
        }
    }

    @MainActor
    func testTheStackedCardsKeepTheGridsGap() throws {
        let c = parked()
        let dir = ProcessInfo.processInfo.environment["RENDER_DIR"]
        for width in [CGFloat(320), 375] {
            for (tag, type) in [("default", DynamicTypeSize.large), ("largest", DynamicTypeSize.accessibility5)] {
                for scheme in [ColorScheme.dark, .light] {
                    let name = "widgets-spacing-grid-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)"
                    let drawn = try drawGrid(c, width: width, type: type, scheme: scheme)
                    if let dir { try XCTUnwrap(drawn.image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")) }
                    let gaps = WidgetsHomeSpacingTests.gaps(drawn)
                    print("widgets-spacing \(name): " + gaps.map { "\($0.what) \($0.points)" }.joined(separator: ", "))
                    XCTAssertEqual(gaps.filter { $0.what.contains("|") }.count, 3, name)
                    for gap in gaps {
                        // At least the grid's 10 pt everywhere (half a point of edge smoothing at 2x, a point at 1x).
                        XCTAssertGreaterThanOrEqual(gap.points, WidgetsGrid.gap - drawn.slack, "\(name): \(gap.what)")
                        // At the default size every card fills its cell, so the gap is exactly the grid's.
                        if type == .large { XCTAssertEqual(gap.points, WidgetsGrid.gap, accuracy: drawn.slack, "\(name): \(gap.what)") }
                    }
                }
            }
        }
        c.close()
    }

    /// The page around the grid, for the owner: the whole Home (header, cards, dock) at the phone widths and the Duo's open
    /// width. Renders only.
    @MainActor
    func testHomePageRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        model.setWidgetsHome(true)
        let c = parked()
        var shots: [(CGFloat, String, DynamicTypeSize, CGFloat)] = []
        for width in [CGFloat(320), 375] {
            shots.append((width, "default", .large, 1_250))
            shots.append((width, "largest", .accessibility5, 3_600))
        }
        shots.append((951, "default", .large, 1_000))
        for (width, tag, type, height) in shots {
            for scheme in [ColorScheme.dark, .light] {
                let image = drawPage(width: width, height: height, type: type, scheme: scheme)
                let name = "widgets-spacing-home-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)"
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            }
        }
        c.close()
    }

    // MARK: drawing

    /// The simulation parked (not charging) and live, its readings in.
    @MainActor
    private func parked() -> ScooterConnection {
        let c = model.startSimulation(charge: SimulationScene.Charge(pluggedIn: false))
        clock.advance(6_000)
        return c
    }

    struct Drawn {
        let image: UIImage
        let pixels: Pixels
        /// Each named card's frame in the drawing (points), the grid placed at the page's side.
        let frames: [String: CGRect]
        /// The reading tiles' row count, for the gaps inside that card.
        let tileRows: Int
        /// Edge smoothing allowed on a measured gap (points): one pixel each side.
        var slack: CGFloat { 1 / pixels.scale }
    }

    /// The grid alone (as VoltDashboard places it: the page's sides, the page's background), from the top of its first
    /// row to below the Ride recorder card.
    @MainActor
    private func drawGrid(_ c: ScooterConnection, width: CGFloat, type: DynamicTypeSize, scheme: ColorScheme) throws -> Drawn {
        let editor = model.widgetsEditor(for: c)
        let inner = width - 2 * WidgetsHomeSpacingTests.side
        let scale = WidgetsGrid.textScale(type)
        // The cells as WidgetsGrid lays them out for this width and text size (cells(scale:)).
        let columns = WidgetsGrid.columns(requested: max(0, editor.config.columnPreference()), width: inner)
        let cells = editor.config.layout(columns, nil, availableWidthDp: Float(inner), gapDp: Float(WidgetsGrid.gap), textScale: Float(scale))
        let columnWidth = max(1, (inner + WidgetsGrid.gap) / CGFloat(columns))
        let rowHeight = 64 * max(1, scale)
        var frames: [String: CGRect] = [:]
        for widget in editor.config.widgets where WidgetsHomeSpacingTests.stack.contains(widget.type) {
            let cell = try XCTUnwrap(cells.first { $0.id == widget.id }, widget.type)
            frames[widget.type] = WidgetsGrid.frame(cell, columnWidth: columnWidth, rowHeight: rowHeight)
                .offsetBy(dx: WidgetsHomeSpacingTests.side, dy: 0)
        }
        let bottom = (frames.values.map(\.maxY).max() ?? 0) + 2 * WidgetsGrid.gap
        let size = CGSize(width: width, height: bottom.rounded(.up))
        let grid = VStack(spacing: 0) {
            WidgetsGrid(editor: editor, state: DashboardState(c), connection: c, actions: WidgetActions())
            Spacer(minLength: 0)
        }
        .padding(.horizontal, WidgetsHomeSpacingTests.side)
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(VoltPalette.background)
        .environmentObject(model)
        .environmentObject(Router())
        .environment(\.dynamicTypeSize, type)
        let image = draw(grid, size: size, scheme: scheme, safeArea: false, contentSize: type)
        // The drawn grid is the one measured here (its columns and cells).
        XCTAssertEqual(editor.grid.columns, columns)
        XCTAssertEqual(editor.displayed, cells)
        let tiles = try XCTUnwrap(frames["tiles"])
        let keys = try XCTUnwrap(editor.config.widgets.first { $0.type == "tiles" }).keys.count
        let tileColumns = ReadingTilesLayout.columns(count: keys, width: Int(tiles.width), budget: Int(tiles.height),
                                                     gap: Int(WidgetsGrid.gap), factor: max(1, scale))
        return Drawn(image: image, pixels: Pixels(image), frames: frames, tileRows: (keys + tileColumns - 1) / max(1, tileColumns))
    }

    /// The whole Home page: Widgets Home of the parked simulation, in its navigation stack.
    @MainActor
    private func drawPage(width: CGFloat, height: CGFloat, type: DynamicTypeSize, scheme: ColorScheme) -> UIImage {
        let page = NavigationStack { HomeScreen() }
            .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
            .environment(\.dynamicTypeSize, type)
        return draw(page, size: CGSize(width: width, height: height), scheme: scheme, safeArea: true, contentSize: type)
    }

    @MainActor
    private func draw<V: View>(_ view: V, size: CGSize, scheme: ColorScheme, safeArea: Bool, contentSize: DynamicTypeSize? = nil) -> UIImage {
        let host = UIHostingController(rootView: view)
        if !safeArea { host.safeAreaRegions = [] }
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        if let contentSize {
            host.traitOverrides.preferredContentSizeCategory = contentSize == .large ? .large : .accessibilityExtraExtraExtraLarge
        }
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.8)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        // Tall drawings at 1x: drawHierarchy drew nothing at 2x past about 6,000 px (SetupQuestionsRenderTests).
        format.scale = size.height * 2 > 5_600 ? 1 : 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    // MARK: measuring

    /// The background between the stacked cards, top to bottom, measured 24 pt in from the cards' leading edge (past their
    /// 20 pt corners): between each pair of cards ("lockbar|tiles"), and between the reading tiles' rows ("tiles row").
    static func gaps(_ d: Drawn) -> [(what: String, points: CGFloat)] {
        let p = d.pixels
        guard let first = d.frames[stack[0]] else { return [] }
        let x = first.minX + 24
        // The page's own background, from its side margin beside the first card.
        let background = p.rgb(x: 4, y: first.midY)
        var result: [(String, CGFloat)] = []
        for (upper, lower) in zip(stack, stack.dropFirst()) {
            guard let a = d.frames[upper], let b = d.frames[lower] else { continue }
            result.append(("\(upper)|\(lower)", p.run(x: x, through: (a.maxY + b.minY) / 2, like: background)))
        }
        // Inside the reading tiles: each background run from just inside its top to just inside its bottom.
        if d.tileRows > 1, let tiles = d.frames["tiles"] {
            for run in p.runs(x: x, from: tiles.minY + 2, to: tiles.maxY - 2, like: background) { result.append(("tiles row", run)) }
        }
        return result
    }

    /// A drawing's pixels as 8-bit sRGB, top row first.
    struct Pixels {
        let width: Int, height: Int
        let scale: CGFloat
        private let bytes: [UInt8]

        init(_ image: UIImage) {
            let cg = image.cgImage!
            width = cg.width
            height = cg.height
            scale = image.scale
            var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                        bytesPerRow: cg.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            }
            bytes = data
        }

        /// The colour at a point (points).
        func rgb(x: CGFloat, y: CGFloat) -> [Int] { rgb(px: Int(x * scale), py: Int(y * scale)) }

        private func rgb(px: Int, py: Int) -> [Int] {
            let i = (min(max(py, 0), height - 1) * width + min(max(px, 0), width - 1)) * 4
            return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
        }

        private func matches(px: Int, py: Int, _ colour: [Int]) -> Bool {
            zip(rgb(px: px, py: py), colour).allSatisfy { abs($0 - $1) <= 3 }
        }

        /// The run of `colour` through the point (points), up and down; 0 when the point isn't that colour.
        func run(x: CGFloat, through y: CGFloat, like colour: [Int]) -> CGFloat {
            let px = Int(x * scale), py = Int(y * scale)
            guard matches(px: px, py: py, colour) else { return 0 }
            var top = py, end = py
            while top > 0 && matches(px: px, py: top - 1, colour) { top -= 1 }
            while end < height - 1 && matches(px: px, py: end + 1, colour) { end += 1 }
            return CGFloat(end - top + 1) / scale
        }

        /// Every run of `colour` between two heights (points).
        func runs(x: CGFloat, from top: CGFloat, to bottom: CGFloat, like colour: [Int]) -> [CGFloat] {
            let px = Int(x * scale)
            var result: [CGFloat] = []
            var start: Int?
            for py in Int(top * scale)...Int(bottom * scale) {
                if matches(px: px, py: py, colour) {
                    if start == nil { start = py }
                } else if let s = start {
                    result.append(CGFloat(py - s) / scale)
                    start = nil
                }
            }
            return result
        }
    }
}
