// The large-text audit's six rows (census a11y-large-text, group A): at AX3 and AX5 on 375 and 440 pt phones no word
// is broken mid-way. Each row is drawn as its page draws it and read back with Vision (no language correction, so a
// split word stays split): every long word of its text is found whole, and no line holds a piece of one. The Record
// tile may instead show its icon alone (RideRecordTile.rung). With RENDER_DIR set the renders are written there.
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

    override func setUpWithError() throws {
        suite = "volt-whole-words-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
    }

    override func tearDownWithError() throws {
        model = nil
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    /// The view at this width and text size, light, at 2x.
    private func render<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize, page: Bool = false) -> UIImage {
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
        let bounds = CGRect(x: 0, y: 0, width: width, height: page ? 2600 : 1400)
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
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return (request.results ?? []).flatMap { o -> [String] in
            let line = (o.topCandidates(1).first?.string ?? "").lowercased().replacingOccurrences(of: "ı", with: "i")
            return line.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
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
    /// piece of one (3 letters or more, at its start or end, shorter than it by two or more).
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

    private let sizes: [(String, DynamicTypeSize)] = [("ax3", .accessibility3), ("ax5", .accessibility5)]
    private let widths: [CGFloat] = [375, 440]

    func testLightsHeadlightRow() {
        for width in widths { for (tag, size) in sizes {
            let image = render(HeadlightInfoRow(), width: width, size: size)
            save(image, "headlight-\(Int(width))-\(tag)")
            assertWhole(image, [TextCatalog.string("main_row_headlight"), TextCatalog.string("main_row_headlight_value")], "Headlight \(width) \(tag)")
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

    func testAboutRows() {
        for width in widths { for (tag, size) in sizes {
            let rows = VStack(spacing: 0) {
                SettingsActionRow(title: L.aboutNotifications, subtitle: L.aboutNotificationsSubIos, value: "Off", style: .more, icon: "sound") {}
                SettingsActionRow(title: TextCatalog.string("more_about_activity"), style: .more, icon: "stats") {}
            }
            let image = render(rows, width: width, size: size)
            save(image, "about-\(Int(width))-\(tag)")
            assertWhole(image, [L.aboutNotifications, L.aboutNotificationsSubIos, TextCatalog.string("more_about_activity")], "About \(width) \(tag)")
        } }
    }

    func testDeveloperCompatibilityRow() {
        for width in widths { for (tag, size) in sizes {
            let row = SettingsLinkRow(title: TextCatalog.string("more_dev_compat"), subtitle: TextCatalog.string("more_dev_compat_sub"),
                                      route: .service)
            let image = render(row, width: width, size: size)
            save(image, "developer-\(Int(width))-\(tag)")
            assertWhole(image, [TextCatalog.string("more_dev_compat"), TextCatalog.string("more_dev_compat_sub")], "Developer \(width) \(tag)")
        } }
    }

    func testDataHistoryTiers() {
        for width in widths { for (tag, size) in sizes {
            let image = render(DataStorageView(), width: width, size: size, page: true)
            save(image, "data-history-\(Int(width))-\(tag)")
            assertWhole(image, [L.historyMinutes, TextCatalog.string("more_history_daily")], "Data & history \(width) \(tag)")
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

    /// The step-down list: nothing below the accessibility sizes, then each smaller accessibility size and xxxLarge.
    func testWholeWordTextStepsDown() {
        XCTAssertEqual(WholeWordText.smaller(than: .large), [])
        XCTAssertEqual(WholeWordText.smaller(than: .accessibility5), [.accessibility4, .accessibility3, .accessibility2, .accessibility1, .xxxLarge])
        XCTAssertEqual(WholeWordText.smaller(than: .accessibility1), [.xxxLarge])
    }
}
