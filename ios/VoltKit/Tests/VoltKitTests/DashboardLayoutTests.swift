// Ported from tests/DashboardLayoutTest.java: the named expectations and the refusals (the golden file replays every
// layout the Java test builds; this keeps its sentences).

import Foundation
import XCTest
@testable import VoltKit

final class DashboardLayoutTests: XCTestCase {
    private func cell(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> DashboardLayout.Cell { .init(id, x, y, w, h) }
    private func find(_ cells: [DashboardLayout.Cell], _ id: String) -> DashboardLayout.Cell { cells.first { $0.id == id }! }

    private func valid(_ cells: [DashboardLayout.Cell], _ columns: Int, file: StaticString = #filePath, line: UInt = #line) {
        for (i, a) in cells.enumerated() {
            XCTAssertTrue(a.x >= 0 && a.w >= 1 && a.x + a.w <= columns && a.y >= 0 && a.h >= 1, "in bounds", file: file, line: line)
            for b in cells[(i + 1)...] { XCTAssertFalse(DashboardLayout.overlaps(a, b), "\(a.id) and \(b.id) overlap", file: file, line: line) }
        }
    }

    func testMovingResizingAndNearestColumns() throws {
        let moved = try DashboardLayout.settle([cell("old-left", 0, 0, 2, 2), cell("old-right", 2, 0, 2, 2), cell("dragged", 0, 0, 2, 2)], 4, "dragged")
        XCTAssertEqual(find(moved, "dragged"), cell("dragged", 0, 0, 2, 2), "Dragged target remains pinned")
        XCTAssertEqual(find(moved, "old-left"), cell("old-left", 2, 0, 2, 2), "First collision fills same-row space")
        XCTAssertEqual(find(moved, "old-right"), cell("old-right", 2, 2, 2, 2), "Next collision moves below occupied rows")
        valid(moved, 4)
        let resized = try DashboardLayout.settle([cell("a", 0, 0, 4, 3), cell("b", 2, 0, 2, 1), cell("c", 0, 1, 2, 1), cell("d", 0, 5, 4, 1)], 4, "a")
        XCTAssertEqual(find(resized, "a"), cell("a", 0, 0, 4, 3))
        XCTAssertTrue(find(resized, "b").y == 3 && find(resized, "c").y == 3, "Full-width resize moves colliding cards below it")
        XCTAssertEqual(find(resized, "d").y, 5)
        XCTAssertEqual(try DashboardLayout.settle(resized, 4, "a"), resized, "Settled grid is stable")
        let nearest = try DashboardLayout.settle([cell("priority", 1, 0, 1, 1), cell("collision", 1, 0, 1, 1)], 4, "priority")
        XCTAssertEqual(find(nearest, "collision").x, 0, "Equal-distance columns prefer left")
    }

    func testBoundsAndTallLayouts() throws {
        let max = Int(Int32.max), min = Int(Int32.min)
        let extreme = try DashboardLayout.settle([cell("large", max, max, max, max), cell("small", min, min, min, min)], max, "large")
        XCTAssertEqual(find(extreme, "large"), cell("large", 0, 332, 6, 16))
        XCTAssertEqual(find(extreme, "small"), cell("small", 0, 0, 1, 1))
        var stacked: [DashboardLayout.Cell] = []
        for i in 0..<32 { stacked.append(cell("tall\(i)", 0, 300, 4, 16)) }
        let settled = try DashboardLayout.settle(stacked, 4, nil)
        XCTAssertEqual(settled.count, 32)
        XCTAssertEqual(settled[31].y, 300 + 31 * 16, "Displaced cards can extend below the requested-row clamp")
        XCTAssertEqual(try DashboardLayout.settle(settled, 4, nil), settled)
        valid(settled, 4)
    }

    func testRefusals() {
        XCTAssertEqual(try DashboardLayout.settle([], 2, nil), [])
        XCTAssertThrowsError(try DashboardLayout.settle(nil, 2, nil))
        XCTAssertThrowsError(try DashboardLayout.settle([nil], 2, nil))
        XCTAssertThrowsError(try DashboardLayout.settle([cell("  ", 0, 0, 1, 1)], 2, nil))
        XCTAssertThrowsError(try DashboardLayout.settle([cell("same", 0, 0, 1, 1), cell("same", 1, 0, 1, 1)], 2, nil))
        XCTAssertThrowsError(try DashboardLayout.preview(nil, 2, nil))
    }

    func testPreviewFillsVacatedRows() throws {
        let source = [cell("dragged", 0, 4, 2, 2), cell("next", 0, 2, 2, 2), cell("last", 0, 4, 2, 2)]
        let result = try DashboardLayout.preview(source, 2, "dragged")
        XCTAssertEqual(find(result, "dragged"), cell("dragged", 0, 4, 2, 2))
        XCTAssertEqual(find(result, "next"), cell("next", 0, 0, 2, 2), "Next card fills the vacated top rows")
        XCTAssertEqual(find(result, "last"), cell("last", 0, 2, 2, 2))
        XCTAssertEqual(find(try DashboardLayout.settle(source, 2, "dragged"), "next").y, 2, "Settling keeps deliberate gaps")
    }

    func testGridConversionAndWidths() {
        XCTAssertEqual(DashboardLayout.rescale(cell("scooter", 0, 0, 3, 4), 4, 6), cell("scooter", 0, 0, 4, 4))
        XCTAssertEqual(DashboardLayout.rescale(cell("lock", 3, 0, 1, 4), 4, 6), cell("lock", 4, 0, 2, 4))
        for screen: Float in [320, 344, 360, 390, 432] {
            let grid = screen - 36
            XCTAssertEqual(DashboardLayout.maximumColumns(grid), 5)
            XCTAssertEqual(DashboardLayout.minimumSpan("lock", 5, grid, 10, 1), 2)
            XCTAssertLessThanOrEqual(DashboardLayout.minimumSpan("scooter", 5, grid, 10, 1), 3)
        }
        XCTAssertEqual(DashboardLayout.maximumColumns(480), 6)
        XCTAssertEqual(DashboardLayout.maximumColumns(240), 1)
        XCTAssertEqual(DashboardLayout.maximumColumns(.nan), 1)
        XCTAssertEqual(DashboardLayout.minimumSpan("lock", 6, 462, 10, 1), 2, "An exactly matching width gains no extra column")
        XCTAssertEqual(DashboardLayout.minimumSpan("lock", 6, .nan, 10, 1), 6)
        XCTAssertEqual(DashboardLayout.minimumSpan("lock", 6, 600, .nan, 1), 2)
        XCTAssertEqual(DashboardLayout.minimumWidgetWidthDp("lock", .nan), DashboardLayout.minimumWidgetWidthDp("lock", 1))
        XCTAssertTrue(DashboardLayout.editorAtEnd(304, 52, 4, 96) && !DashboardLayout.editorAtEnd(303, 52, 4, 96))
    }
}
