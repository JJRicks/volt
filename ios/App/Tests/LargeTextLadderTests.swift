// The large-text parity fixes (F2: G02–G06, G08–G10, G12–G16) where they are rules: the charts' time marks
// (RideChartView.onDraw's tick loop), the reading tiles' columns (ReadingTiles.onMeasure), Data's section widths
// (SegmentedSelector's one row), the readings row's fading edges, and file names' break points. Then the words that
// must never break, read back with Vision at AX5 on a 375-point phone: the Experimental tag, a sheet's title and an
// export file name; and the Experimental tag beside its name at default text, under it at AX5.
import SwiftUI
import UIKit
import Vision
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class LargeTextLadderTests: XCTestCase {
    private var savedFactor: CGFloat = 1

    override func setUp() {
        // Volt's own text size at 100%: another test's kept 75% or 140% would change every width here.
        savedFactor = VoltTextScale.factor
        VoltTextScale.factor = 1
    }

    override func tearDown() {
        VoltTextScale.factor = savedFactor
        VoltTextScale.contentSize = .large
    }

    // MARK: Time marks (G05, G15)

    /// Each label as wide as 6 points a character: a stand-in measure, so the rule is tested apart from the font.
    private func marks(_ to: Double, width: CGFloat, perLetter: CGFloat = 6) -> [ChartTimeline.Mark] {
        ChartTimeline.marks(from: 0, to: to, width: width, label: { RideChartLabels.tickTime($0, spacingMs: $1) }) {
            CGFloat($0.count) * perLetter
        }
    }

    /// As many marks as 60-point steps fit, 2 to 7: the first starts at the plot's left, the last ends at its right.
    func testMarksFollowTheWidth() {
        let ride: Double = 838_000 // 13:58
        let five = marks(ride, width: 300)
        XCTAssertEqual(five.map(\.text), ["0:00", "2:47", "5:35", "8:22", "11:10", "13:58"])
        XCTAssertEqual(five.first?.left, 0)
        XCTAssertEqual(five.last.map { $0.left + CGFloat($0.text.count) * 6 }, 300, "the end mark ends at the right edge")
        XCTAssertEqual(marks(ride, width: 100).count, 3, "never fewer than 2 steps")
        XCTAssertEqual(marks(ride, width: 1000).count, 8, "never more than 7 steps")
    }

    /// Wider text: a label that would come within 4 points of the one before is left out, so none overlap; the start
    /// always shows.
    func testWideLabelsThinOutAndNeverOverlap() {
        for perLetter in [8, 14, 20, 30] as [CGFloat] {
            let shown = marks(9_000_000, width: 300, perLetter: perLetter)
            XCTAssertEqual(shown.first?.text, "0:00")
            for (a, b) in zip(shown, shown.dropFirst()) {
                let right = a.left + CGFloat(a.text.count) * perLetter
                XCTAssertGreaterThanOrEqual(b.left, right + 4, "\(perLetter) pt letters: «\(a.text)» and «\(b.text)» overlap")
            }
            XCTAssertLessThanOrEqual(shown.count, 6)
        }
        XCTAssertLessThan(marks(9_000_000, width: 300, perLetter: 30).count, marks(9_000_000, width: 300, perLetter: 8).count,
                          "fewer labels as the text grows")
    }

    /// Labels drawn in from the plot's edges (the charge chart's axis labels): the first starts at the inset and the next
    /// label is placed against where it really ends, so "0 min" and "45 min" never touch (r1's 393 xxxLarge render).
    func testInsetLabelsNeverTouch() {
        let label: (Double, Double) -> String = { ms, _ in ChargeHistoryText.duration(Int64(ms)) }
        for inset in [0, 4, 5] as [CGFloat] {
            let shown = ChartTimeline.marks(from: 0, to: 182 * 60000, width: 279, inset: inset, label: label) { CGFloat($0.count) * 9 }
            XCTAssertEqual(shown.first?.left, inset)
            XCTAssertEqual(shown.last.map { $0.left + CGFloat($0.text.count) * 9 }, 279 - inset)
            for (a, b) in zip(shown, shown.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.left, a.left + CGFloat(a.text.count) * 9 + 4, "inset \(inset): «\(a.text)» and «\(b.text)» touch")
            }
        }
        // 8 points a letter at 279 points: "46 min" starts at 45.75, 5.75 after "0 min" drawn from the edge, but only
        // 0.75 after it drawn 5 points in; there it's left out.
        let flush = ChartTimeline.marks(from: 0, to: 182 * 60000, width: 279, inset: 0, label: label) { CGFloat($0.count) * 8 }
        let inset = ChartTimeline.marks(from: 0, to: 182 * 60000, width: 279, inset: 5, label: label) { CGFloat($0.count) * 8 }
        XCTAssertEqual(Array(flush.map(\.text).prefix(2)), ["0 min", "46 min"])
        XCTAssertFalse(inset.map(\.text).contains("46 min"), "\(inset.map(\.text))")
    }

    /// A label equal to the one before (a short zoomed span in whole minutes) shows once.
    func testRepeatedLabelsShowOnce() {
        let shown = ChartTimeline.marks(from: 0, to: 4 * 60000, width: 420, label: { ms, _ in "\(Int(ms / 60000)) min" }) { _ in 10 }
        XCTAssertEqual(shown.map(\.text), ["0 min", "1 min", "2 min", "3 min", "4 min"])
    }

    // MARK: Reading tiles (G14)

    /// Android's own results on a 375-point phone (the Widgets Home renders): three across at 1.0 in a 118 dp card; at
    /// 1.3 (a 157 dp card) and 2.0 (246 dp) two across, the third tile wide under them.
    func testTilesDropColumnsAsAndroid() {
        XCTAssertEqual(ReadingTilesLayout.columns(count: 3, width: 339, budget: 118, gap: 10, factor: 1), 3)
        XCTAssertEqual(ReadingTilesLayout.columns(count: 3, width: 339, budget: 157, gap: 10, factor: 1.3), 2)
        XCTAssertEqual(ReadingTilesLayout.columns(count: 3, width: 339, budget: 246, gap: 10, factor: 2), 2)
        XCTAssertEqual(ReadingSpan.last(count: 3, columns: 2), 2, "the third tile takes both cells")
    }

    /// ReadingTiles' cramped: one cell narrower than the text's minimum (a one-row card the height can't wrap), never
    /// the last tile's span; such tiles start at values only.
    func testCrampedFollowsOneCell() {
        XCTAssertFalse(ReadingTilesLayout.cramped(count: 3, room: CGSize(width: 339, height: 100), factor: 1), "three 106-point cells, minimum 88")
        XCTAssertTrue(ReadingTilesLayout.cramped(count: 3, room: CGSize(width: 339, height: 100), factor: 1.3), "one row, 106 < 114")
        XCTAssertFalse(ReadingTilesLayout.cramped(count: 3, room: CGSize(width: 339, height: 300), factor: 1.3), "2 + 1 wraps, 164-point cells")
        XCTAssertFalse(ReadingTilesLayout.cramped(count: 3, room: .zero, factor: 2), "not measured yet")
    }

    /// Only into rows the card's height holds: a card one row tall keeps every tile across; four drop to two, never
    /// three; a tall narrow card goes to one per row.
    func testTilesWrapOnlyIntoRowsTheHeightHolds() {
        XCTAssertEqual(ReadingTilesLayout.columns(count: 3, width: 339, budget: 100, gap: 10, factor: 1.3), 3, "one row's height")
        XCTAssertEqual(ReadingTilesLayout.columns(count: 4, width: 339, budget: 300, gap: 10, factor: 1.3), 2)
        XCTAssertEqual(ReadingTilesLayout.columns(count: 3, width: 339, budget: 1000, gap: 10, factor: 3.1), 1)
        XCTAssertEqual(ReadingTilesLayout.columns(count: 1, width: 100, budget: 50, gap: 10, factor: 3), 1)
    }

    // MARK: Data's sections (G12)

    /// One row: each name its own width plus an equal share of the spare room; past the room, equal widths.
    func testSectionWidths() {
        XCTAssertEqual(SelectorRowLayout.widths([60, 70, 50, 80], room: 300, natural: true), [70, 80, 60, 90])
        XCTAssertEqual(SelectorRowLayout.widths([60, 70], room: 200, natural: false), [100, 100])
        XCTAssertEqual(SelectorRowLayout.widths([100, 120, 90, 110], room: 400, natural: true), [100, 100, 100, 100])
    }

    /// The room a strip needs: one row, the names together; wrapped rows, the widest name in each equal cell
    /// (SelectorWrap.balancedColumns), so two rows of two are chosen only where the widest fits half the room.
    func testWrappedRowsNeedTheWidestTwice() {
        XCTAssertEqual(SelectorRowLayout.needed([60, 70, 50, 80], natural: true), 260)
        XCTAssertEqual(SelectorRowLayout.needed([60, 150], natural: false), 300, "150 in each half, not 60 + 150")
        XCTAssertEqual(SelectorRowLayout.needed([150], natural: false), 150)
    }

    /// The four names at default text keep one row on a 375-point phone, as Android's do (it wrapped 2 x 2 before).
    func testSectionsKeepOneRowAt375() {
        let row = render(DataSectionTabs(selection: .constant(StatsKeys.sections[0])), width: 375 - 2 * VoltMetrics.pageSide, size: .large)
        let one = render(DataSectionTabs(selection: .constant(StatsKeys.sections[0])), width: 2000, size: .large)
        XCTAssertEqual(row.height, one.height, accuracy: 0.5, "one row at 375: \(row) against \(one)")
    }

    // MARK: Fading edges (G06) and break points (G13)

    func testFadingEdges() {
        XCTAssertTrue(FadingEdgeScroll<EmptyView>.edges(left: 0, contentWidth: 500, visible: 300) == (false, true))
        XCTAssertTrue(FadingEdgeScroll<EmptyView>.edges(left: -100, contentWidth: 500, visible: 300) == (true, true))
        XCTAssertTrue(FadingEdgeScroll<EmptyView>.edges(left: -200, contentWidth: 500, visible: 300) == (true, false))
        XCTAssertTrue(FadingEdgeScroll<EmptyView>.edges(left: 0, contentWidth: 280, visible: 300) == (false, false))
    }

    func testFileNamesBreakOnlyAtTheirBreakPoints() {
        let shown = RideExportSheet.shown(RideExportFiles.shownName(.EVERYTHING_JSON, "ride-2026-12-02-1430-abcdef12"), wide: true)
        let parts = WholeWordText.words(shown)
        XCTAssertTrue(parts.contains("everything.json"), "the ending is one part: \(parts)")
        XCTAssertEqual(parts.joined(), shown.replacingOccurrences(of: "\u{200B}", with: ""))
    }

    // MARK: The Experimental tag (G02, G16) and the words that never break (G02, G04, G13)

    /// SettingLine.tag: beside the name at default text, as one line; under it at AX5 on a 375-point phone, never wider
    /// than the row.
    func testTagBesideTheNameWhereItFits() {
        let name = DashboardScreenText.usableEnergyTitle
        let width: CGFloat = 375 - 2 * VoltMetrics.pageSide - 2 * VoltMetrics.groupCardPaddingHorizontal
        let plain = render(Text(name).font(VoltType.rowTitle.font), width: width, size: .large)
        let tagged = render(ExperimentalTagged(name: name), width: width, size: .large)
        XCTAssertLessThan(tagged.height, plain.height * 1.6, "one line at default: \(tagged) against \(plain)")
        let big = render(ExperimentalTagged(name: name), width: width, size: .accessibility5)
        XCTAssertLessThanOrEqual(big.width, width + 0.5, "inside the row at AX5: \(big)")
        let bigName = render(Text(name).font(VoltType.rowTitle.font), width: width, size: .accessibility5)
        XCTAssertGreaterThan(big.height, bigName.height + 10, "the tag under the name at AX5")
    }

    /// Vision reads each whole at AX5 on a 375-point phone: "EXPERIMENTAL" (it broke as EXPERIMENT|AL), the Acceleration
    /// profile sheet's title (Acceleratio|n), an export file's name (everything.jso|n), the Add widget chip.
    func testWordsStayWholeAtAX5() {
        let row: CGFloat = 375 - 2 * VoltMetrics.pageSide - 2 * VoltMetrics.groupCardPaddingHorizontal
        let cases: [(String, AnyView, CGFloat, [String])] = [
            ("tag", AnyView(VStack(alignment: .leading) { ExperimentalTag() }), row - 60, ["experimental"]),
            ("title", AnyView(VoltSheetHeader(title: "Acceleration profile", close: {})), 375, ["acceleration", "profile"]),
            ("file", AnyView(WholeWordText(text: RideExportSheet.shown(RideExportFiles.shownName(.EVERYTHING_JSON, "ride-2026-12-02-1430-abcdef12"), wide: true))
                .font(VoltType.caption.font)), row - 32, ["everything"]),
        ]
        for (what, view, width, words) in cases {
            let image = image(view, width: width, size: .accessibility5)
            save(image, "large-text-\(what)")
            let read = self.words(image)
            for word in words {
                XCTAssertTrue(read.contains(word), "\(what): «\(word)» whole, read \(read)")
                let pieces = read.filter { $0.count >= 3 && $0.count < word.count && word.hasPrefix($0) }
                XCTAssertEqual(pieces, [], "\(what): «\(word)» broken, read \(read)")
            }
        }
    }

    /// Forget's and Release's titles carry the scooter's name: a long name without spaces wraps inside itself, every
    /// letter shown, at default text and at AX5 on a 375-point phone, rather than being cut to one line (r1, F04).
    func testSheetTitleNeverCutsALongName() {
        let name = "VOLTSCOOTERWITHAVERYLONGNAMEXQZ"
        let title = L.forgetTitle(name)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let long = render(VoltSheetHeader(title: title, close: nil), width: 375, size: size)
            let short = render(VoltSheetHeader(title: L.forgetTitle("Volt"), close: nil), width: 375, size: size)
            let wrapped = render(Text(title).font(VoltType.sheetTitle.font).fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(WholeWordText.smaller(than: size).last ?? size),
                                 width: 375 - 2 * VoltMetrics.pageSide, size: size)
            XCTAssertGreaterThan(long.height, short.height, "\(size): the name takes more lines, not one cut line")
            XCTAssertEqual(long.height, wrapped.height + 18, accuracy: 1, "\(size): every line of the wrapped title")
        }
        let image = image(VoltSheetHeader(title: title, close: nil), width: 375, size: .accessibility5)
        save(image, "large-text-forget-long-name")
        let read = words(image).joined()
        XCTAssertTrue(read.contains("namexqz"), "the name's end shows: read \(read)")
    }

    // MARK: helpers

    private func render<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize) -> CGSize {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        defer { VoltTextScale.contentSize = .large }
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: width, height: 4000))
    }

    private func image<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize) -> UIImage {
        VoltTextScale.contentSize = UIContentSizeCategory(size)
        defer { VoltTextScale.contentSize = .large }
        let content = view.frame(width: width, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
            .padding(20).background(Color.white).environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: content)
        host.overrideUserInterfaceStyle = .light
        let bounds = CGRect(x: 0, y: 0, width: width + 40, height: 900)
        let window = UIWindow(frame: bounds)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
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

    /// The words Vision reads, lowercased, letters only (no language correction, so a split word stays split).
    private func words(_ image: UIImage) -> [String] {
        guard let cg = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return (request.results ?? []).flatMap { o -> [String] in
            let line = (o.topCandidates(1).first?.string ?? "").lowercased().replacingOccurrences(of: "ı", with: "i")
            return line.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        }
    }
}
