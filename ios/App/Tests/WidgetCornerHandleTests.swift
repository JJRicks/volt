// Widgets Home being edited: each card's resize corner (DashboardScreen's Tile.cornerHandle and CornerMark), a thin L in
// the card's lower-right corner as Android draws it, not a symbol. Its values and where every card shows it are pinned
// here, and renders of the simulated UT5 MAX's default dashboard in edit mode at 320 and 375 pt, default and largest
// text, dark and light, are written only when RENDER_DIR is set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetCornerHandleTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-widget-corner-\(UUID().uuidString)"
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

    /// CornerMark.onDraw and cornerHandle's values: a 48 dp target; the L's corner 9 dp in from its right and bottom,
    /// 13 dp arms, a 4 dp bend, a 2.5 dp round-capped line; white at 220/255 dark, the text colour light.
    @MainActor
    func testTheCornerIsAndroidsCornerMark() {
        XCTAssertEqual(WidgetCornerHandle.target, 48)
        XCTAssertEqual(WidgetCornerHandle.inset, 9)
        XCTAssertEqual(WidgetCornerHandle.arm, 13)
        XCTAssertEqual(WidgetCornerHandle.bend, 4)
        XCTAssertEqual(WidgetCornerHandle.line, 2.5)
        let target = CGRect(x: 0, y: 0, width: 48, height: 48)
        XCTAssertEqual(WidgetCornerHandle.mark(in: target).boundingRect, CGRect(x: 26, y: 26, width: 13, height: 13),
                       "the L spans 13 pt to its corner at (39, 39)")
        XCTAssertEqual(WidgetCornerHandle.drawn(in: target), CGRect(x: 24.75, y: 24.75, width: 15.5, height: 15.5),
                       "drawn: the L with half its line on each side")
        XCTAssertEqual(WidgetCornerHandle.drawn(in: CGRect(x: 100, y: 200, width: 48, height: 48)).origin, CGPoint(x: 124.75, y: 224.75))
        let dark = UIColor(WidgetCornerHandle.ink).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        let light = UIColor(WidgetCornerHandle.ink).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var (r, g, b, a): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        XCTAssertTrue(dark.getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual([r, g, b], [1, 1, 1])
        XCTAssertEqual(a, 220 / 255, accuracy: 0.001)
        XCTAssertTrue(light.getRed(&r, green: &g, blue: &b, alpha: &a))
        XCTAssertEqual([Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())], [0x16, 0x17, 0x16], "Ui.text light")
        XCTAssertEqual(a, 1)
    }

    /// Where every card in sight shows it, at 320 and 375 pt, default and largest text, dark and light: the L's corner
    /// 9 pt in from the card's own right and bottom edges, both arms drawn and ending by 14.25 pt (13 pt and the round
    /// cap), nothing inside the L, and none of the round badge the iPhone drew before (a 26 pt disc 15 pt in).
    @MainActor
    func testEveryCardShowsTheLInItsLowerRightCorner() throws {
        let (editor, live) = editing()
        for (name, width, type) in TestRenderPNG.sizes {
            for scheme in [ColorScheme.dark, .light] {
                let pixels = try Pixels(TestRenderPNG.image(page(editor, live), width: width, type: type, scheme: scheme,
                                                            height: WidgetCornerHandleTests.tall))
                let columnWidth: CGFloat = (CGFloat(editor.grid.widthDp) + WidgetsGrid.gap) / CGFloat(editor.grid.columns)
                let rowHeight: CGFloat = 64 * max(1, CGFloat(editor.grid.textScale))
                XCTAssertEqual(CGFloat(editor.grid.widthDp), width - 2 * VoltMetrics.pageSide, "\(name): the grid's width")
                var checked = 0
                for cell in editor.displayed {
                    let card: CGRect = WidgetsGrid.frame(cell, columnWidth: columnWidth, rowHeight: rowHeight)
                        .offsetBy(dx: VoltMetrics.pageSide, dy: WidgetCornerHandleTests.top)
                    guard card.maxY < WidgetCornerHandleTests.tall - 2 else { continue }
                    let at = "\(name) \(scheme == .dark ? "dark" : "light") \(cell.id)"
                    let corner = CGPoint(x: card.maxX - 9, y: card.maxY - 9)
                    func ink(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
                        let c = pixels.rgb(CGPoint(x: corner.x + dx, y: corner.y + dy))
                        return scheme == .dark ? min(c.r, c.g, c.b) > 190 : max(c.r, c.g, c.b) < 80
                    }
                    XCTAssertTrue(ink(-7, 0), "the bottom arm: \(at)")
                    XCTAssertTrue(ink(-12, 0), "the bottom arm near its end: \(at)")
                    XCTAssertTrue(ink(0, -7), "the upright arm: \(at)")
                    XCTAssertTrue(ink(0, -12), "the upright arm near its end: \(at)")
                    XCTAssertFalse(ink(-17, 0), "past the bottom arm: \(at)")
                    XCTAssertFalse(ink(0, -17), "past the upright arm: \(at)")
                    XCTAssertFalse(ink(-7, -7), "inside the L: \(at)")
                    XCTAssertFalse(ink(5, 5), "between the L and the card's corner: \(at)")
                    XCTAssertFalse(ink(-27, -19), "where the old badge's disc was: \(at)")
                    checked += 1
                }
                XCTAssertGreaterThan(checked, 0, "\(name): a card's corner in sight")
            }
        }
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let (editor, live) = editing()
        for (name, width, type) in TestRenderPNG.sizes {
            for scheme in [ColorScheme.dark, .light] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(
                    "widgets-edit-corner-\(name)-\(scheme == .dark ? "dark" : "light").png")
                try TestRenderPNG.png(page(editor, live), width: width, type: type, to: url, scheme: scheme)
            }
        }
    }

    /// The simulation's default dashboard, being edited.
    @MainActor
    private func editing() -> (WidgetsEditor, ScooterConnection) {
        let live = model.startSimulation()
        clock.advance(6_000)
        let editor = model.widgetsEditor(for: live)
        if !editor.editing { editor.toggleEditing() }
        XCTAssertTrue(editor.editing)
        return (editor, live)
    }

    /// The grid's top in the drawing, and the pixel test's drawing's height (a few cards even at the largest text).
    static let top: CGFloat = 12
    static let tall: CGFloat = 1400

    /// Home's grid as the page shows it: the page's sides, 12 pt down, on the page's background, from the drawing's top
    /// left (safe areas ignored, and the frame never grows to a grid taller than the drawing, which the host would then
    /// centre: the cards are where the test expects them).
    @MainActor
    private func page(_ editor: WidgetsEditor, _ c: ScooterConnection) -> some View {
        WidgetsGrid(editor: editor, state: DashboardState(c), connection: c, actions: WidgetActions())
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.top, WidgetCornerHandleTests.top)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .background(VoltPalette.background)
            .ignoresSafeArea()
            .environmentObject(model)
    }

    /// A 2x drawing's pixels, read once: red, green and blue (0...255) at a point.
    private struct Pixels {
        let width: Int, height: Int
        let bytes: [UInt8]

        init(_ image: UIImage) throws {
            let cg = try XCTUnwrap(image.cgImage)
            width = cg.width
            height = cg.height
            var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let drawn: Bool = data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) -> Bool in
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                              bytesPerRow: cg.width * 4, space: space,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                return true
            }
            XCTAssertTrue(drawn, "the drawing's pixels")
            bytes = data
        }

        func rgb(_ point: CGPoint) -> (r: Int, g: Int, b: Int) {
            let x: Int = min(max(Int(point.x * 2), 0), width - 1)
            let y: Int = min(max(Int(point.y * 2), 0), height - 1)
            let i: Int = (y * width + x) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
    }
}
