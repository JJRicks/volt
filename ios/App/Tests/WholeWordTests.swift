// The large-text audit's six rows (census a11y-large-text, group A): at AX3 and AX5 on 375 and 440 pt phones no word
// is broken mid-way. Each row is drawn as its page draws it and read back with Vision (no language correction, so a
// split word stays split): every long word of its text is found whole, and no line holds a piece of one. The Record
// tile may instead show its icon alone (RideRecordTile.rung). At default text the short names sit on one line. With
// RENDER_DIR set the renders are written there.
import SwiftUI
import UIKit
import Vision
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class WholeWordTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!
    private var model: AppModel!
    private var savedFactor: CGFloat = 1

    override func setUpWithError() throws {
        // Volt's own text size at 100%: a kept 75% or 140% from another test would change every width here (#920 r1 F01).
        savedFactor = VoltTextScale.factor
        VoltTextScale.factor = 1
        suite = "volt-whole-words-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
    }

    override func tearDownWithError() throws {
        VoltTextScale.factor = savedFactor
        model = nil
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// The view at this width and text size, light, at 2x.
    private func render<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize, page: Bool = false, height: CGFloat? = nil) -> UIImage {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        defer { VoltTextScale.contentSize = .large }
        let content = Group {
            if page { AnyView(NavigationStack { view }) } else {
                // A row in its card: the page's sides and the card's (Ui.groupCard).
                AnyView(SettingsGroup { view }.padding(.horizontal, VoltMetrics.pageSide).frame(maxHeight: .infinity, alignment: .top))
            }
        }
        .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
        .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = .light
        // A page at default text fits in 1000 pt; a shorter render keeps its text large enough for Vision to read.
        let bounds = CGRect(x: 0, y: 0, width: width, height: height ?? (page ? (size.isAccessibilitySize ? 2600 : 1000) : 1400))
        let window = UIWindow(frame: bounds)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        spin(0.6)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    private func save(_ image: UIImage, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { return }
        try? image.pngData()?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
    }

    /// The words Vision reads, lowercased, letters only ("ı" read for "i" folded back).
    private func words(_ image: UIImage) -> [String] {
        guard let cg = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // Default-size text on a 2600 pt page is far under Vision's default floor (1/32 of the image's height).
        request.minimumTextHeight = 0.003
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return (request.results ?? []).flatMap { o -> [String] in
            let line = (o.topCandidates(1).first?.string ?? "").lowercased().replacingOccurrences(of: "ı", with: "i")
            return line.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        }
    }

    /// Each line Vision reads, lowercased, its letters' words joined by single spaces.
    private func lines(_ image: UIImage) -> [String] {
        guard let cg = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        // Default-size text on a 2600 pt page is far under Vision's default floor (1/32 of the image's height).
        request.minimumTextHeight = 0.003
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return (request.results ?? []).map { Self.plain($0.topCandidates(1).first?.string ?? "") }
    }

    private static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ı", with: "i").components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// At default text each of these names sits on one line, as Android's SettingLine draws it (a layout that measured
    /// its words one per line would split them over several).
    private func assertOneLine(_ image: UIImage, _ texts: [String], _ what: String) {
        let read = lines(image)
        for text in texts {
            XCTAssertTrue(read.contains { $0.contains(Self.plain(text)) }, "\(what): «\(text)» on one line, read \(read)")
        }
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var previous = row[0]; row[0] = i
            for j in 1...max(1, b.count) where !b.isEmpty {
                let current = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                previous = current
            }
        }
        return row[b.count]
    }

    /// Every word of 6 letters or more in `text`: found whole (Vision may misread one letter), and no word read is a
    /// piece of one (3 letters or more, at its start or end, shorter than it).
    private func assertWhole(_ image: UIImage, _ text: [String], whole: Bool = true, _ what: String) {
        let read = words(image)
        let all = Set(text.flatMap { $0.lowercased().components(separatedBy: CharacterSet.letters.inverted) })
        let long = all.filter { $0.count >= 6 }
        for word in long {
            if whole {
                XCTAssertTrue(read.contains { abs($0.count - word.count) <= 1 && Self.distance($0, word) <= 1 }, "\(what): «\(word)» whole, read \(read)")
            }
            // A word the row writes on its own ("check" beside "checker") isn't a piece. A piece one letter short counts:
            // "automaticall" over "y" is the commonest break, and it is within the misread allowance above.
            let pieces = read.filter { !all.contains($0) && $0.count >= 3 && $0.count < word.count && (word.hasPrefix($0) || word.hasSuffix($0)) }
            XCTAssertEqual(pieces, [], "\(what): «\(word)» broken")
        }
    }

    private let sizes: [(String, DynamicTypeSize)] = [("default", .large), ("ax3", .accessibility3), ("ax5", .accessibility5)]
    private let widths: [CGFloat] = [375, 440]

    func testLightsHeadlightRow() {
        for width in widths { for (tag, size) in sizes {
            let image = render(HeadlightInfoRow(), width: width, size: size)
            save(image, "headlight-\(Int(width))-\(tag)")
            assertWhole(image, [TextCatalog.string("main_row_headlight"), TextCatalog.string("main_row_headlight_value")], "Headlight \(width) \(tag)")
            if size == .large {
                assertOneLine(image, [TextCatalog.string("main_row_headlight"), TextCatalog.string("main_row_headlight_value")], "Headlight \(width)")
            }
        } }
    }

    /// The Record tile beside Riding mode (half the row, 10 apart): its name on one line, wrapped between words, or the
    /// icon alone; never a piece of a word.
    func testRecordTileSimulating() {
        for width in widths { for (tag, size) in sizes {
            let half = (width - 2 * VoltMetrics.pageSide - 10) / 2
            let tile = RecordTile(look: .simulating, storage: true, ready: true, tap: {}).frame(width: half, alignment: .leading)
            let image = render(tile.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, VoltMetrics.pageSide), width: width, size: size, page: true)
            save(image, "record-tile-\(Int(width))-\(tag)")
            assertWhole(image, [L.rideSimulatingExit, L.simulating], whole: false, "Record tile \(width) \(tag)")
        } }
    }

    /// The Record tile while recording (RidesScreen.recordRungs): "Recording", then the riding screen's "Rec.", before
    /// the icon alone; never a piece of a word.
    func testRecordTileRecording() {
        // English pinned: the rung asserted below is English's at each size; a longer translation correctly falls back to
        // the short rung sooner (Italian's "Registrazione in corso"; #926 F01).
        let chosen = TextCatalog.chosenLanguage
        TextCatalog.chosenLanguage = "en"
        defer { TextCatalog.chosenLanguage = chosen }
        XCTAssertEqual(TextCatalog.language, "en")
        for width in widths { for (tag, size) in sizes {
            let half = (width - 2 * VoltMetrics.pageSide - 10) / 2
            // A name is drawn, not the glyph alone: the tile stands taller than the same tile with no name (80 pt at least
            // either way; deterministic, where Vision on an iPhone 16e simulator reads nothing of a lone "Rec." on a
            // 2600 pt page though it is drawn).
            let named = tileHeight(RecordTile(look: .recording, storage: true, ready: true, tap: {}), width: half, size: size)
            let bare = tileHeight(RideTile(glyph: "record", glyphColor: .primary, fill: .clear) { Color.clear.frame(width: 0, height: 0) },
                                  width: half, size: size)
            XCTAssertGreaterThan(named, bare + 1, "Record tile recording \(width) \(tag): a name, not the glyph alone")
            // The right name: the rung Android's ladder picks for this room (RideRecordTile.rung over RidesScreen.recordRungs:
            // "Recording" on one line, else "Rec.", else the glyph alone), and the tile drawn pixel for pixel as a tile
            // showing just that name (#920 r1 F02; deterministic, no text reader).
            let rungs = [L.rideRecordingState, RidingShownFormat.recordingRungs()[1]]
            let room = half - 2 * CGFloat(RideTile<EmptyView>.padDp)
            let expected = rungs.first { lineWidth($0, size: size) <= room }
            if width == 375 && size == .accessibility5 { XCTAssertEqual(expected, rungs[1], "375 AX5 exercises the short rung") }
            if size == .large { XCTAssertEqual(expected, rungs[0], "default text: the full name") }
            let tile = RecordTile(look: .recording, storage: true, ready: true, tap: {}).frame(width: half, alignment: .leading)
            let image = render(tile.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, VoltMetrics.pageSide), width: width,
                               size: size, page: true, height: 400)
            save(image, "record-tile-recording-\(Int(width))-\(tag)")
            func drawn(_ name: String?) -> UIImage {
                // RecordTile's recording look: the accent glyph, the text colour, the surface fill, a plain button.
                let shown = Button(action: {}) {
                    RideTile(glyph: "record", glyphColor: VoltPalette.accent, fill: VoltPalette.surface) {
                        if let name { RideTileNames(names: [name], ink: VoltPalette.text) } else { Color.clear.frame(width: 0, height: 0) }
                    }
                }
                .buttonStyle(.plain).allowsHitTesting(false).frame(width: half, alignment: .leading)
                return render(shown.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, VoltMetrics.pageSide), width: width,
                              size: size, page: true, height: 400)
            }
            let reference = drawn(expected)
            XCTAssertEqual(image.pngData(), reference.pngData(), "Record tile recording \(width) \(tag): drawn as «\(expected ?? "glyph alone")»")
            XCTAssertNotNil(expected, "Record tile recording \(width) \(tag): a rung fits")
            XCTAssertNotEqual(image.pngData(), drawn(nil).pngData(), "Record tile recording \(width) \(tag): not the glyph alone")
            for other in rungs where other != expected {
                XCTAssertNotEqual(image.pngData(), drawn(other).pngData(), "Record tile recording \(width) \(tag): not «\(other)»")
            }
            // "Rec." is a rung of its own, not a piece of "Recording".
            assertWhole(image, [L.rideRecordingState, RidingShownFormat.recordingRungs()[1]], whole: false, "Record tile recording \(width) \(tag)")
        } }
    }

    /// A tile name's one-line width at this text size (RideRecordTile.rung's lines[i]).
    private func lineWidth(_ name: String, size: DynamicTypeSize) -> CGFloat {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        defer { VoltTextScale.contentSize = .large }
        let text = Text(name).font(VoltType.rideTileName.font).lineLimit(1).fixedSize().environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: 2000, height: 2000)).width
    }

    /// A tile's height at this width and text size, as its row lays it out.
    private func tileHeight<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        defer { VoltTextScale.contentSize = .large }
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size).fixedSize(horizontal: false, vertical: true))
        return host.sizeThatFits(in: CGSize(width: width, height: 2000)).height
    }

    func testAboutRows() {
        for width in widths { for (tag, size) in sizes {
            let rows = VStack(spacing: 0) {
                SettingsActionRow(title: L.aboutNotifications, subtitle: L.aboutNotificationsSubIos, value: "Off", style: .more, icon: "sound") {}
                SettingsActionRow(title: TextCatalog.string("more_about_activity"), style: .more, icon: "stats") {}
            }
            let image = render(rows, width: width, size: size)
            save(image, "about-\(Int(width))-\(tag)")
            assertWhole(image, [L.aboutNotifications, L.aboutNotificationsSubIos, TextCatalog.string("more_about_activity")], "About \(width) \(tag)")
            if size == .large { assertOneLine(image, [L.aboutNotifications, TextCatalog.string("more_about_activity")], "About \(width)") }
        } }
    }

    func testDeveloperCompatibilityRow() {
        for width in widths { for (tag, size) in sizes {
            let row = SettingsLinkRow(title: TextCatalog.string("more_dev_compat"), subtitle: TextCatalog.string("more_dev_compat_sub"),
                                      route: .service)
            let image = render(row, width: width, size: size)
            save(image, "developer-\(Int(width))-\(tag)")
            assertWhole(image, [TextCatalog.string("more_dev_compat"), TextCatalog.string("more_dev_compat_sub")], "Developer \(width) \(tag)")
            if size == .large { assertOneLine(image, [TextCatalog.string("more_dev_compat")], "Developer \(width)") }
        } }
    }

    func testDataHistoryTiers() {
        for width in widths { for (tag, size) in sizes {
            let image = render(DataStorageView(), width: width, size: size, page: true)
            save(image, "data-history-\(Int(width))-\(tag)")
            // "Detailed samples": Saira's "samples" is wider than "Detailed", though shorter in letters.
            // "Live Stats detail" above them writes "detail" as a word of its own.
            assertWhole(image, [L.historyDetailed, L.historyMinutes, L.historyDaily, L.statsDetail], "Data & history \(width) \(tag)")
            if size == .large {
                assertOneLine(image, [L.historyDetailed, L.historyMinutes, L.historyDaily, L.historyUpTo(L.history7Days),
                                      L.historyUpTo(L.history30Days), L.historyUpTo(L.history2Years)], "Data & history \(width)")
            }
        } }
    }

    func testChargeAutoRecordRow() {
        for width in widths { for (tag, size) in sizes {
            let image = render(AutoRecordRow(charges: model.charges).padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal),
                               width: width, size: size)
            save(image, "charge-auto-\(Int(width))-\(tag)")
            assertWhole(image, [L.autoRecord, L.autoRecordSub], "Charge auto-record \(width) \(tag)")
        } }
    }

    /// #902 r2 F01 (RideRecordTile.dotsLead): the space after " · " joins, so "Simulating · Exit" wraps before the dot;
    /// text without the dot is unchanged.
    func testSimulatingWrapsBeforeTheDot() {
        let led = RideTileNames.dotsLead("Simulating · Exit")
        XCTAssertEqual(led, "Simulating ·\u{00A0}Exit")
        XCTAssertEqual(WholeWordText.words(led), ["Simulating", "·\u{00A0}Exit"], "the dot travels with Exit")
        XCTAssertEqual(RideTileNames.dotsLead("Record ride"), "Record ride")
        // At a width where "Simulating ·" just fits and the whole name doesn't: as main drew it ("Simulating ·" /
        // "Exit") and as Android's dotsLead draws it ("Simulating" / "· Exit"). Renders, read by eye.
        let font = VoltType.rideTileName.font
        let lead = UIHostingController(rootView: Text("Simulating ·").font(font).fixedSize()).sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
        let full = UIHostingController(rootView: Text("Simulating · Exit").font(font).fixedSize()).sizeThatFits(in: CGSize(width: 1000, height: 1000)).width
        XCTAssertLessThan(lead + 4, full)
        for (tag, name) in [("before", "Simulating · Exit"), ("after", led)] {
            let names = RideTileNames(names: [name], ink: .primary, wrapsFirst: true).frame(width: lead + 4, alignment: .leading)
            save(render(names.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, VoltMetrics.pageSide), width: 375,
                        size: .large, page: true), "record-tile-dot-critical-\(tag)")
        }
        for width in widths { for (tag, size) in sizes {
            let half = (width - 2 * VoltMetrics.pageSide - 10) / 2
            let tile = RecordTile(look: .simulating, storage: true, ready: true, tap: {}).frame(width: half, alignment: .leading)
            save(render(tile.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, VoltMetrics.pageSide), width: width,
                        size: size, page: true), "record-tile-dot-\(Int(width))-\(tag)")
        } }
    }

    /// #902 r2 F03: a one-word scooter name wider than the row is cut on its own; My scooters' "· connected" stays.
    func testALongScooterNameKeepsTheStatus() {
        let name = String(repeating: "Navee", count: 9) + "UT5"
        XCTAssertEqual(name.count, 48)
        let line = ScootersIndexLine.text(none: false, name: name, link: .connected)
        let parts = WholeWordText.split(line, around: name)
        XCTAssertEqual(parts?.before, "")
        XCTAssertEqual(parts?.after, " · " + ScootersIndexLine.words(.connected))
        XCTAssertNil(WholeWordText.split(line, around: nil))
        XCTAssertNil(WholeWordText.split(line, around: "not in it"))
        // The control, as main drew it: without the name marked, the cut falls at the line's end and takes the status.
        let uncut = render(SettingsLinkRow(title: L.scooters, subtitle: line, style: .index, route: .scooters), width: 375, size: .large)
        save(uncut, "my-scooters-long-name-before-375-default")
        XCTAssertFalse(words(uncut).contains(ScootersIndexLine.words(.connected)), "control: the end cut hides the status")
        for width in widths { for (tag, size) in sizes {
            let row = SettingsLinkRow(title: L.scooters, subtitle: line, subtitleCuts: name, style: .index, route: .scooters)
            let image = render(row, width: width, size: size)
            save(image, "my-scooters-long-name-\(Int(width))-\(tag)")
            XCTAssertTrue(words(image).contains(ScootersIndexLine.words(.connected)), "My scooters \(width) \(tag): status shown, read \(words(image))")
        } }
    }

    /// The step-down list: nothing below the accessibility sizes, then each smaller accessibility size and xxxLarge.
    func testWholeWordTextStepsDown() {
        XCTAssertEqual(WholeWordText.smaller(than: .large), [])
        XCTAssertEqual(WholeWordText.smaller(than: .accessibility5), [.accessibility4, .accessibility3, .accessibility2, .accessibility1, .xxxLarge])
        XCTAssertEqual(WholeWordText.smaller(than: .accessibility1), [.xxxLarge])
    }

    /// #sheets G01: Connection details' "Last connected" (a row's label beside its date) and Add widget's "Lock &
    /// connection" never break a word ("connect-ed", "connecti-on" at AX5 on a 393 pt phone); at default text each
    /// stays on one line.
    func testConnectionDetailsRows() {
        for width in widths + [393] { for (tag, size) in sizes {
            let rows = VStack(spacing: 0) {
                ConnectionDetailRow(label: TextCatalog.string("main_connection_state"),
                                    shown: Text(TextCatalog.string("main_connection_simulated")).font(VoltType.body.weight(.semibold).font))
                ConnectionDetailRow(label: TextCatalog.string("main_connection_last_connected"),
                                    shown: Text("Dec 5, 2026 \u{00B7} 04:34").font(VoltType.body.weight(.semibold).font))
            }
            let image = render(rows, width: width, size: size)
            save(image, "connection-details-\(Int(width))-\(tag)")
            assertWhole(image, [TextCatalog.string("main_connection_last_connected"), TextCatalog.string("main_connection_simulated")],
                        "Connection details \(width) \(tag)")
            if size == .large { assertOneLine(image, [TextCatalog.string("main_connection_last_connected")], "Connection details \(width)") }
        } }
    }

    /// #934 r1 F01: Which charger is attached?'s rows at the accessibility sizes, in German's one-word names
    /// (Originalladegerät, Schnellladegerät), on the iPhone SE and wider: never broken mid-word.
    func testChargerRowsWholeWords() {
        let names = ["more_dev_stock", "more_dev_high_speed"].map { TextCatalog.render($0, language: "de") }
        XCTAssertTrue(names.allSatisfy { !$0.contains(" ") }, "the German names are single words: \(names)")
        for width in widths { for (tag, size) in sizes {
            let rows = VStack(spacing: 0) {
                ChargerChoiceRow(words: names[0], selected: false) {}
                ChargerChoiceRow(words: names[1], selected: true) {}
            }
            let image = render(rows, width: width, size: size)
            save(image, "charger-rows-de-\(Int(width))-\(tag)")
            assertWhole(image, names, "Charger rows \(width) \(tag)")
        } }
    }

    func testAddWidgetNames() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let editor = model.widgetsEditor(for: try XCTUnwrap(model.connection))
        // The list's first rows, all in sight in the render (the long ones are lower down); "Single reading" is here so
        // its "reading" counts as a word of its own, not a piece of "Readings".
        let names = ["lock", "scooter", "battery", "metric", "readings"].map(DashboardConfig.typeName)
        for width in widths + [393] { for (tag, size) in sizes {
            let image = render(WidgetsPaletteSheet(editor: editor, pick: { _ in }), width: width, size: size, page: true)
            save(image, "add-widget-\(Int(width))-\(tag)")
            assertWhole(image, names, "Add widget \(width) \(tag)")
            if size == .large { assertOneLine(image, names, "Add widget \(width)") }
        } }
    }
}
