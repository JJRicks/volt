// The Layout sheet's Export and Import (MainActivity.exportDashboardLayouts / importDashboardLayouts) over the editor:
// an export opens on another scooter unchanged, an import replaces the dashboard and all three slots and ends this
// session's undo history, and a refused file or a file over 1 MiB changes nothing. Synthetic data only.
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
        let text = try XCTUnwrap(LayoutFileDocument.read(bad))
        XCTAssertEqual(text, "{\u{FFFD}}", "malformed bytes read as Java's replacement character")
        XCTAssertThrowsError(try DashboardConfig.inspectLayouts(text))
        XCTAssertEqual(LayoutFileDocument.name, "volt-dashboards.json")
    }
}
