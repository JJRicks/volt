// The Layout sheet's Export and Import (MainActivity.exportDashboardLayouts / importDashboardLayouts) over the editor:
// an export opens on another scooter unchanged, an import replaces the dashboard and all three slots and ends this
// session's undo history, and a refused file or a file over 1 MiB changes nothing. Synthetic data only.
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetsLayoutFileTests: XCTestCase {
    private func editor(_ profile: String, _ store: MemoryDashboardStore = MemoryDashboardStore(), editing: Bool = true) -> WidgetsEditor {
        WidgetsEditor(config: DashboardConfig(store: store, profileId: profile), editing: editing)
    }

    func testAnExportImportsOntoAnotherScooter() throws {
        let source = editor("a")
        XCTAssertTrue(source.saveSlot(0, typed: "Commute", shown: "Slot 1"))
        let file = try source.exportLayouts()
        let targetStore = MemoryDashboardStore()
        let target = editor("b", targetStore)
        let first = try XCTUnwrap(target.config.widgets.first)
        target.remove(first)
        XCTAssertTrue(target.history.canUndo, "an edit this session")
        XCTAssertTrue(target.importLayouts(file))
        XCTAssertFalse(target.history.canUndo, "the import ends this session's undo history")
        XCTAssertTrue(target.editing, "editing stays as it was")
        XCTAssertEqual(target.config.widgetsJson(), source.config.widgetsJson())
        XCTAssertEqual(target.config.slot(0)?.name, "Commute")
        XCTAssertEqual(try target.exportLayouts(), file)
        XCTAssertEqual(target.config.profileId, "b")
    }

    /// #973 F04: the options sheet's Save writes only a new card. With an unreadable stored dashboard kept, Save on a card
    /// with nothing changed leaves the stored form; a new card is a change, so its Save saves.
    func testOptionsSaveWritesOnlyANewCard() throws {
        let unreadable = "{not a dashboard"
        let store = MemoryDashboardStore()
        store.values["dashboard_v1_u"] = .string(unreadable)
        store.values[DashboardConfig.columnKey] = .int(3)
        store.values["dashboard_empty_example_v1_u"] = .bool(true)
        let editor = editor("u", store)
        XCTAssertTrue(editor.config.keepingUnreadable, "fixture: the unreadable dashboard is kept")
        let widget = try XCTUnwrap(editor.config.widgets.first)
        let before = store.values
        XCTAssertFalse(editor.optionsSave(widget, adding: false))
        XCTAssertEqual(store.values, before, "an unchanged Save writes nothing: the stored form stays")
        let added = try XCTUnwrap(editor.draft("note"))
        XCTAssertTrue(editor.optionsSave(added, adding: true))
        XCTAssertNotEqual(store.values["dashboard_v1_u"], .string(unreadable), "a new card's Save saves")
    }

    func testARefusedFileChangesNothing() throws {
        let store = MemoryDashboardStore()
        let target = editor("b", store)
        let before = store.values
        let file = try editor("a").exportLayouts()
        XCTAssertFalse(target.importLayouts(file.replacingOccurrences(of: "\"volt-dashboard-layouts\"", with: "\"volt-dashboards\"")))
        XCTAssertEqual(store.values, before)
        store.failCommits = true
        XCTAssertFalse(target.importLayouts(file), "a failed save")
        XCTAssertEqual(store.values, before)
    }

    func testAPickedFileIsReadUpToOneMebibyte() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("layout-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try editor("a").exportLayouts()
        let ok = folder.appendingPathComponent("volt-dashboards.json")
        try Data(file.utf8).write(to: ok)
        XCTAssertEqual(LayoutFileDocument.read(ok), file)
        let big = folder.appendingPathComponent("big.json")
        try Data(repeating: 0x20, count: 1_048_577).write(to: big)
        XCTAssertNil(LayoutFileDocument.read(big), "over 1 MiB: no layout file")
        let bad = folder.appendingPathComponent("bad.json")
        try Data([0x7B, 0xFF, 0x7D]).write(to: bad)
        XCTAssertNil(LayoutFileDocument.read(bad), "malformed UTF-8: refused whole, as the restore path reads it")
        let title = folder.appendingPathComponent("title.json")
        var cut = Data(file.utf8)
        cut.insert(contentsOf: [0xC3], at: try XCTUnwrap(cut.firstIndex(of: 0x22)) + 1)   // a lone lead byte inside the first quoted text
        try cut.write(to: title)
        XCTAssertNil(LayoutFileDocument.read(title), "even inside quoted text, where Android's picker would read U+FFFD")
        let limit = folder.appendingPathComponent("limit.json")
        try Data(repeating: 0x20, count: 1_048_576).write(to: limit)
        XCTAssertEqual(LayoutFileDocument.read(limit)?.utf16.count, 1_048_576, "exactly 1 MiB is read")
        XCTAssertEqual(LayoutFileDocument.name, "volt-dashboards.json")
    }

    /// Export and Import stack before either name would be cut (#830 review: German at large text on a 375 pt phone).
    /// The buttons are measured as drawn, not estimated.
    /// The row on an iPhone SE is about 303 pt wide (375 less the inset list's margins and the row's padding).
    @MainActor func testTheTransferButtonsStackBeforeANameIsCut() {
        func ideal(_ key: String, _ symbol: String, _ size: DynamicTypeSize) -> CGFloat {
            let host = UIHostingController(rootView: WidgetsLayoutSheet.transferButtonFace(key, symbol).fixedSize()
                .environment(\.dynamicTypeSize, size))
            return host.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)).width
        }
        func stacks(_ size: DynamicTypeSize) -> Bool {
            WidgetsLayoutSheet.transfersStack(ideal: [ideal("dashboard_export", "square.and.arrow.down", size),
                                                      ideal("dashboard_import", "arrow.counterclockwise", size)], width: 303)
        }
        XCTAssertFalse(stacks(.large), "side by side at the default size, as Android's row")
        XCTAssertTrue(stacks(.accessibility5), "the largest text stacks")
        // Wherever they stay side by side, each button fits its half whole.
        for size in DynamicTypeSize.allCases where !stacks(size) {
            XCTAssertLessThanOrEqual(ideal("dashboard_export", "square.and.arrow.down", size), (303 - 10) / 2, "\(size)")
            XCTAssertLessThanOrEqual(ideal("dashboard_import", "arrow.counterclockwise", size), (303 - 10) / 2, "\(size)")
        }
        // The rule itself: either button wider than its half.
        XCTAssertFalse(WidgetsLayoutSheet.transfersStack(ideal: [146, 100], width: 303))
        XCTAssertTrue(WidgetsLayoutSheet.transfersStack(ideal: [100, 147], width: 303))
    }

    /// #855 r1 F01: opening and closing the real options sheet, note page and name page with a value over the field's
    /// limit (an earlier build's) keeps it whole: the field is seeded before the length filter can see a change, so
    /// nothing is cut and closing saves nothing.
    @MainActor func testOpeningAnOverLimitValueNeverCutsIt() throws {
        let suite = "volt-widget-options-\(UUID().uuidString)"
        let settings = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { settings.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
        /// Shows a view in a window, hands back what its text field holds, then closes it (its onDisappear runs).
        func openAndClose<V: View>(_ view: V) -> String? {
            let host = UIHostingController(rootView: view.environmentObject(model).environmentObject(Router()))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            // The field's text, from whichever UIKit text view draws it.
            func field(_ v: UIView) -> String? {
                if let f = v as? UITextField { return f.text }
                if let t = v as? UITextView { return t.text }
                if let input = v as? UITextInput, let all = input.textRange(from: input.beginningOfDocument, to: input.endOfDocument) {
                    return input.text(in: all)
                }
                for sub in v.subviews { if let found = field(sub) { return found } }
                return nil
            }
            // Drawn within three seconds (the field's UIKit view comes with the first render passes).
            var shown: String?
            for _ in 0..<30 where shown == nil {
                spin(0.1)
                window.layoutIfNeeded()
                shown = field(window)
            }
            // Read again once the first changes have settled, so a cut made on appear would show.
            spin(0.5)
            window.layoutIfNeeded()
            shown = field(window) ?? shown
            window.isHidden = true
            window.rootViewController = nil
            spin(0.3)
            return shown
        }

        // The options sheet's title: 100 units, over the 80 a new title may reach.
        let store = MemoryDashboardStore()
        let editor = editor("a", store, editing: false)
        let widget = try XCTUnwrap(editor.config.widgets.first)
        let title = String(repeating: "t", count: WidgetOptions.titleLimit + 20)
        widget.title = title
        let before = store.values
        XCTAssertEqual(openAndClose(WidgetOptionsSheet(editor: editor, widget: widget, adding: false)), title, "the field shows it whole")
        XCTAssertEqual(widget.title, title, "closing keeps the title whole")
        XCTAssertEqual(store.values, before, "and saves nothing")

        // The note and name pages: the field holds the whole value, and opening and closing saves nothing.
        for (limit, multiline) in [(WidgetOptions.noteLimit, true), (48, false)] {
            let long = String(repeating: "n", count: limit + 100)
            var saved: String?
            let page = NavigationStack {
                WidgetTextPage(title: "t", initial: long, limit: limit, multiline: multiline, save: "Save") { saved = $0; return nil }
            }
            XCTAssertEqual(openAndClose(page), long, "limit \(limit): the field holds it whole")
            XCTAssertNil(saved, "nothing is saved by opening and closing")
        }
    }
}
