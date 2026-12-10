// RD1a, Settings pages' polish (parity D6-D11, D16-D19, and the owner's About icon nitpick of Dec 9): the rules as
// numbers and source checks, the speaker icon drawn whole, and (only with RENDER_DIR, remote-test.sh --renders) the
// pages and parts at 320, 375 and 440 pt, dark and light, default and largest text.

import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

@MainActor
final class SettingsPagesPolishTests: XCTestCase {
    // MARK: The owner's nitpick: About's icons drawn whole

    /// Every drawn line icon, strokes included (1.8 units, round), stays inside the room VoltLineIcon draws in: its
    /// 24-unit square plus `bleed` on each side. Before RD1a the canvas was the square, so the speaker's outer wave
    /// (Ui.drawSymbol's arc to x = 25) lost its right edge.
    func testEveryLineIconFitsTheRoomItIsDrawnIn() {
        let keys = VoltLineIcon.drawn.union(VoltLineIcon.drawnForSetup).union(VoltLineIcon.drawnForRiding).union(VoltLineIcon.drawnForEdit)
        let room = CGRect(x: -VoltLineIcon.bleed, y: -VoltLineIcon.bleed, width: 24 + 2 * VoltLineIcon.bleed, height: 24 + 2 * VoltLineIcon.bleed)
        for key in keys.sorted() {
            let (strokes, fills) = VoltLineIcon.paths(key)
            let inked = strokes.strokedPath(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)).boundingRect
                .union(fills.isEmpty ? .null : fills.boundingRect)
            XCTAssertTrue(room.contains(inked), "\(key) reaches \(inked)")
        }
        let speaker = VoltLineIcon.paths("sound").strokes.strokedPath(StrokeStyle(lineWidth: 1.8, lineCap: .round)).boundingRect
        XCTAssertGreaterThan(speaker.maxX, 24, "the speaker's outer wave is the one that needs the room")
    }

    /// The speaker drawn at 10 px a unit inside a bigger white square: ink right of the 24-unit square (its outer wave's
    /// rightmost point is at x = 25), which the old canvas cut off.
    func testTheSpeakersOuterWaveIsDrawnWhole() throws {
        let scale: CGFloat = 10
        let view = VoltLineIcon(key: "sound", size: 24 * scale)
            .foregroundStyle(Color.black)
            .frame(width: 30 * scale, height: 30 * scale)
            .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let w = image.width, h = image.height
        XCTAssertEqual(w, 300)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let row = ctx.bytesPerRow
        let bytes = try XCTUnwrap(ctx.data).assumingMemoryBound(to: UInt8.self)
        // The icon's square starts 3 units in (the 30-unit frame centres the 24-unit square).
        func ink(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let px = Int((x + 3) * scale), py = Int((y + 3) * scale)
            return bytes[py * row + px * 4] < 128
        }
        XCTAssertTrue(ink(25, 12), "the outer wave's rightmost point, past the square")
        XCTAssertTrue(ink(24.5, 12), "just past the square's edge")
        XCTAssertTrue(ink(3, 12), "the speaker's back")
    }

    // MARK: D6 chips, D7 secondary, D18 danger

    func testMaintenanceChipsAreUiChips() {
        XCTAssertEqual(MaintenanceChips.font.size, 12.5)
        XCTAssertEqual(MaintenanceChips.font.weight, .regular)
        XCTAssertEqual(MaintenanceChips.minHeight, 36)
        XCTAssertEqual(MaintenanceChips.minWidth, 48)
        XCTAssertEqual(MaintenanceChips.paddingH, 14)
        XCTAssertEqual(MaintenanceChips.paddingV, 6)
        XCTAssertEqual([MaintenanceChips.gap, MaintenanceChips.above, MaintenanceChips.below], [6, 8, 2])
    }

    func testTheDangerButtonIsOutlinedAt110() {
        XCTAssertEqual(VoltDangerButtonStyle.outlineAlpha, 110.0 / 255, accuracy: 1e-9)
    }

    /// D7, D9, D18 in the sources: the secondary style draws its own outline (no hand-made one after it), the listed cards
    /// use Ui.divider's raised line rather than the system hairline, and Delete reminder isn't iOS's bordered style.
    func testSourcesUseTheSharedLooks() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        func text(_ path: String) throws -> String { try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8) }
        for path in ["Views/ScootersView.swift", "Views/Service/MaintenanceScreen.swift", "Views/Service/MaintenanceSheets.swift",
                     "Views/Setup/SetupChecklistCard.swift", "Views/Setup/SetupConnect.swift", "Views/Service/ExperimentalView.swift",
                     "Views/Security/SecuritySection.swift"] {
            let t = try text(path)
            // SwiftUI's own Divider() (the system hairline), not Volt's SettingsDivider(), VoltDivider() or SecurityDivider().
            XCTAssertNil(t.range(of: "(?<![A-Za-z])Divider\\(\\)", options: .regularExpression), "\(path): a system Divider")
            XCTAssertFalse(t.contains("fill(VoltPalette.outline).frame(height: 1)"), "\(path): an outline-coloured divider")
        }
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let t = try String(contentsOf: url, encoding: .utf8)
            let lines = t.components(separatedBy: "\n")
            for (i, line) in lines.enumerated() where line.contains(".buttonStyle(VoltSecondaryButtonStyle())") && i + 1 < lines.count {
                XCTAssertFalse(lines[i + 1].contains(".overlay(RoundedRectangle"), "\(url.lastPathComponent):\(i + 2): the style has the outline")
            }
        }
        XCTAssertFalse(try text("Views/Service/MaintenanceSheets.swift").contains(".buttonStyle(.bordered)"))
    }

    // MARK: D8, D10, D16 My scooters

    func testMyScootersSpacing() {
        XCTAssertEqual(ScootersView.addGap, 18, "MoreScreen.profiles: Add a scooter's bottom margin")
        XCTAssertEqual(ScooterCard.pencilGap, 8, "the pencil's left margin")
        XCTAssertEqual(VoltMetrics.scooterMenu, 48)
        XCTAssertEqual(ScooterAccountRow.pillHeight, 48, "Show / Copy drawn 48 tall")
    }

    // MARK: D11 words

    func testTheConfirmationSaysWhatTheIPhoneDoes() {
        for words in [L.importPauseBody, L.importRestoreBody] {
            XCTAssertFalse(words.localizedCaseInsensitiveContains("reopen"), words)
            XCTAssertTrue(words.hasSuffix("Volt pauses until you close Back up & restore."), words)
        }
        XCTAssertTrue(L.importRestoreBody.hasPrefix(TextCatalog.string("main_import_restore_body").components(separatedBy: " Volt pauses")[0]),
                      "the restore's first sentences are Android's")
    }

    // MARK: D17 the connect checklist's dot

    func testTheStateDotIsAndroids() {
        XCTAssertEqual(SetupStateDot.ringStroke, 2.2)
        XCTAssertEqual(SetupStateDot.checkStroke, 2.8)
        XCTAssertEqual(SetupStateDot.arcSweep, 100)
        XCTAssertEqual(SetupStateDot.arcStart(ms: 0, moving: true), 0)
        XCTAssertEqual(SetupStateDot.arcStart(ms: 250, moving: true), 90, accuracy: 1e-9)
        XCTAssertEqual(SetupStateDot.arcStart(ms: 1_250, moving: true), 90, accuracy: 1e-9, "once a second")
        XCTAssertEqual(SetupStateDot.arcStart(ms: 250, moving: false), 0, "still with Reduce Motion")
        XCTAssertEqual(SetupStateDot.check.map(\.x), [0.16, 0.4, 0.86])
        XCTAssertEqual(SetupStateDot.check.map(\.y), [0.52, 0.75, 0.27])
    }
}

/// Renders (RENDER_DIR): rd1a-<part>-<width>-<scheme>-<text>.png. Pages are routed (the fixed header and all) and drawn
/// with drawHierarchy, which leaves Canvas icons blank; the icon rows and the checklist dots are drawn with ImageRenderer
/// instead, at every text size for About's rows (the owner's nitpick).
@MainActor
final class SettingsPagesPolishRenderTests: XCTestCase {
    private var suite: String!
    private var model: AppModel!
    private static let widths: [CGFloat] = [320, 375, 440]
    private static let texts: [(String, DynamicTypeSize)] = [("default", .large), ("largest", .accessibility5)]

    override func setUp() {
        suite = "rd1a-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!, makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private struct Stack: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                Color.clear.navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
        }
    }

    private func dir() throws -> URL {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        return URL(fileURLWithPath: dir)
    }

    private func page(_ name: String, _ route: Route, sheet: MaintenanceSheet? = nil, prepare: ((UIView) -> Void)? = nil) throws {
        let out = try dir()
        for width in Self.widths {
            for (tag, type) in Self.texts {
                for scheme in [UIUserInterfaceStyle.dark, .light] {
                    let router = Router()
                    router.path = [route]
                    let root: AnyView = sheet.map { AnyView(MaintenanceSheetView(which: $0)) } ?? AnyView(Stack(router: router))
                    let host = UIHostingController(rootView: root.environment(\.dynamicTypeSize, type)
                        .environmentObject(model!).environmentObject(model.bluetooth).environmentObject(router))
                    host.overrideUserInterfaceStyle = scheme
                    host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
                    let window = PageHeaderRenderTests.sceneWindow(width: width, height: 760)
                    window.overrideUserInterfaceStyle = scheme
                    window.rootViewController = host
                    window.makeKeyAndVisible()
                    settle(0.7)
                    prepare?(host.view)
                    settle(0.2)
                    let file = "rd1a-\(name)-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag).png"
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 2
                    let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                        host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
                    }
                    try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(file))
                    window.isHidden = true
                    window.rootViewController = nil
                }
            }
        }
    }

    /// The owner's nitpick: About's icon rows (Permissions, Your data, and the last group) at every text size.
    func testAboutIconRowsAtEveryTextSize() throws {
        let out = try dir()
        let rows: [(String, String)] = [("bluetooth", "Bluetooth"), ("route", "Location"), ("sound", "Notifications"),
                                        ("map", "Online map"), ("shield", "Privacy policy"), ("stats", "Connection activity"),
                                        ("copy", "Licenses & attribution"), ("bluetooth", "Connect selected scooter")]
        for width in Self.widths {
            for type in DynamicTypeSize.allCases {
                for scheme in [ColorScheme.dark, .light] {
                    let view = VStack(spacing: 0) {
                        SettingsGroup {
                            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                                if i > 0 { SettingsDivider() }
                                SettingsActionRow(title: row.1, value: i < 3 ? "Allowed" : nil, valueColor: VoltPalette.ok, valueBold: true,
                                                  style: .more, icon: row.0) {}
                            }
                        }
                    }
                    .padding(.horizontal, VoltMetrics.pageSide).padding(.vertical, 12)
                    .frame(width: width)
                    .background(VoltPalette.background)
                    .environment(\.dynamicTypeSize, type)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage, "\(width) \(type)")
                    let file = "rd1a-about-icons-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(String(describing: type)).png"
                    try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(file))
                }
            }
        }
    }

    /// The parts drawn with Canvas or new styles: the connect checklist's three dots (D17), the secondary, Apply-sheet
    /// secondary and danger buttons (D7, D18), the maintenance chips with one chosen (D6) and Lab's danger row (D19).
    func testParts() throws {
        let out = try dir()
        for width in Self.widths {
            for (tag, type) in Self.texts {
                for scheme in [ColorScheme.dark, .light] {
                    let view = VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 0) {
                            SetupChecklistRow(title: "Found your scooter", state: .done)
                            VoltDivider()
                            SetupChecklistRow(title: "Bluetooth connected", state: .inProgress)
                            VoltDivider()
                            SetupChecklistRow(title: "Checking owner key", state: .notYet)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 20).fill(VoltPalette.surface))
                        Button("Cancel") {}.buttonStyle(VoltSecondaryButtonStyle())
                        Button("Set back") {}.buttonStyle(ControlSecondaryButtonStyle())
                        Button("Delete reminder") {}.buttonStyle(VoltDangerButtonStyle())
                        MaintenanceChips(items: [("0", "Distance"), ("1", "Time"), ("2", "Either")], selected: "1") { _ in }
                        SettingsGroup {
                            SettingsActionRow(title: "Command evidence", style: .more, icon: "stats") {}
                            SettingsDivider()
                            SettingsActionRow(title: "Clear try results", style: .more, icon: "trash", danger: true) {}
                        }
                    }
                    .padding(VoltMetrics.pageSide)
                    .frame(width: width)
                    .background(VoltPalette.background)
                    .environment(\.dynamicTypeSize, type)
                    .environment(\.colorScheme, scheme)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    let image = try XCTUnwrap(renderer.uiImage)
                    let file = "rd1a-parts-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag).png"
                    try XCTUnwrap(image.pngData()).write(to: out.appendingPathComponent(file))
                }
            }
        }
    }

    /// My scooters with two saved scooters, the current one with an account number shown: the 18 pt gap under Add a
    /// scooter (D8), the pencil centred on the picture row (D10), Show / Copy 48 tall (D16), Use's outline (D7) and the
    /// Connection & recording dividers (D9).
    func testMyScooters() throws {
        model.store.put(SavedScooter(name: "Commuter", peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01",
                                     advertisedPid: "25382", serial: "N2538000US0000001"))
        model.store.put(SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "23452"))
        if let first = model.store.scooters.first { try model.keys.save("880000BC614E", for: first.id) }
        ScooterCardsRenders.seed(model)
        ScooterCard.renderAccountShown = true
        defer { ScooterCard.renderAccountShown = false }
        try page("scooters", .scooters)
    }

    /// Settings with no scooter: the setup checklist card's dividers (D9).
    func testSettingsChecklist() throws {
        try page("settings", .settings)
    }

    /// Maintenance: the page's Coming up and manual dividers (D9), a reminder's sheet (dividers, Delete reminder D18) and
    /// the add form's chips (D6).
    func testMaintenance() throws {
        _ = model.startSimulation()
        MaintenanceRenderSeed.seed(model)
        try page("maintenance", .maintenance)
        try page("maintenance-detail", .maintenance, sheet: .detail("brakes"))
        try page("maintenance-add", .maintenance, sheet: .add(nil))
    }

    /// Lab with the simulation: Clear try results' trash tile (D19).
    func testLab() throws {
        _ = model.startSimulation()
        try page("lab", .experimental) { view in
            if let scroll = Self.scrollView(in: view) {
                scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height
                                                            + scroll.adjustedContentInset.bottom)), animated: false)
            }
        }
    }

    private static func scrollView(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        func walk(_ v: UIView) {
            if let s = v as? UIScrollView, s.bounds.height > (best?.bounds.height ?? 0) { best = s }
            v.subviews.forEach(walk)
        }
        walk(view)
        return best
    }

    private func settle(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
