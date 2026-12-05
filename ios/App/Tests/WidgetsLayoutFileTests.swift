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
}

