// Ported from Volt's src/com/jjricks/volt/DashboardLayout.java: Widgets Home's small, resizable card grid. Cells are
// placed in row/column order, a priority card keeps its rectangle, a collision searches the same row at the nearest
// column (left on ties) then later rows. Integer rules exactly as the Java (64-bit here, so no overflow where the Java
// widens to long); the width floors in Float and Double exactly as the Java's float and double arithmetic.
// Parity: ios/Parity/dashboard-v1.json ("layouts", "rescale", "overlaps", "maximumColumns", "minimumWidth",
// "gridWidth", "minimumSpan", "editorAtEnd") and DashboardLayoutTest ported (DashboardLayoutTests).

import Foundation

public enum DashboardLayout {
    public static let maxColumns = 6
    static let maxRequestedRow = 300
    static let maxHeight = 16
    static let javaIntMax = Int(Int32.max)

    public struct Cell: Equatable, Sendable {
        public let id: String
        public var x: Int, y: Int, w: Int, h: Int
        public init(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
            self.id = id; self.x = x; self.y = y; self.w = w; self.h = h
        }
    }

    public enum LayoutError: Error, Equatable { case missingCells, missingId, duplicateId, tooManyRows, missingCell }

    /// settle: independent cells in input order (see the Java's comment for the rules).
    public static func settle(_ source: [Cell?]?, _ columns: Int, _ priorityId: String?) throws -> [Cell] {
        guard let source else { throw LayoutError.missingCells }
        let columnCount = clamp(columns, 1, maxColumns)
        let maximumSavedRow: Int = min(javaIntMax - maxHeight, maxRequestedRow + source.count * maxHeight)
        var result: [Cell] = []
        var ids = Set<String>()
        var priority: Int? = nil
        for original in source {
            guard let original, !JavaText.trim(original.id).isEmpty else { throw LayoutError.missingId }
            if !ids.insert(original.id).inserted { throw LayoutError.duplicateId }
            var cell = original
            cell.w = clamp(cell.w, 1, columnCount)
            cell.h = clamp(cell.h, 1, maxHeight)
            cell.x = clamp(cell.x, 0, columnCount - cell.w)
            cell.y = clamp(cell.y, 0, maximumSavedRow)
            if cell.id == priorityId { priority = result.count }
            result.append(cell)
        }
        // A stable sort by row, then column (Collections.sort is stable).
        var ordered: [Int] = Array(result.indices)
        ordered = stableSorted(ordered) { a, b in
            result[a].y != result[b].y ? result[a].y < result[b].y : result[a].x < result[b].x
        }
        if let priority {
            ordered.removeAll { $0 == priority }
            ordered.insert(priority, at: 0)
        }
        var placed: [Int] = []
        for index in ordered {
            let desiredX = result[index].x
            var row = result[index].y
            var found = false
            while !found {
                result[index].y = row
                var distance = 0
                while distance < columnCount {
                    let left = desiredX - distance
                    if left >= 0 && fits(&result, index, left, placed) { found = true; break }
                    let right = desiredX + distance
                    if distance != 0 && right <= columnCount - result[index].w && fits(&result, index, right, placed) { found = true; break }
                    distance += 1
                }
                if !found {
                    if row == javaIntMax - maxHeight { throw LayoutError.tooManyRows }
                    row += 1
                }
            }
            placed.append(index)
        }
        return result
    }

    /// preview: settle, then every card but the priority one moves up to the earliest free row in row/column order.
    public static func preview(_ source: [Cell?]?, _ columns: Int, _ priorityId: String?) throws -> [Cell] {
        var result = try settle(source, columns, priorityId)
        var ordered: [Int] = stableSorted(Array(result.indices)) { a, b in
            result[a].y != result[b].y ? result[a].y < result[b].y : result[a].x < result[b].x
        }
        var placed: [Int] = []
        if let p = result.firstIndex(where: { $0.id == priorityId }) {
            placed.append(p)
            ordered.removeAll { $0 == p }
        }
        for index in ordered {
            let settledRow = result[index].y
            var row = 0
            while row <= settledRow {
                result[index].y = row
                if fits(&result, index, result[index].x, placed) { break }
                row += 1
            }
            placed.append(index)
        }
        return result
    }

    /// withoutLeadingRows: only empty leading rows go; the spacing between cards stays.
    public static func withoutLeadingRows(_ source: [Cell]) -> [Cell] {
        var first = javaIntMax
        for c in source { first = min(first, c.y) }
        // Java's int subtraction, wrapping as it does.
        return source.map { var c = $0; c.y = Int(Int32(truncatingIfNeeded: c.y - first)); return c }
    }

    /// The narrowest a card may be (dp, its padding included): Shortcuts 58, Usable ride energy 152, others 144, the
    /// content part growing with text above 1x.
    public static func minimumWidgetWidthDp(_ type: String, _ textScale: Float) -> Float {
        if type == "quick" { return 58 }
        let width: Int = type == "capacity" ? 152 : 144
        let scale: Float = textScale.isFinite ? max(1, textScale) : 1
        let content: Float = Float(width - 32) * scale
        return 32 + content
    }

    /// The columns a widget needs at this measured grid width (the whole width when even that can't meet the floor).
    public static func minimumSpan(_ type: String, _ columns: Int, _ availableWidthDp: Float, _ gapDp: Float, _ textScale: Float) -> Int {
        let count = clamp(columns, 1, maxColumns)
        if !availableWidthDp.isFinite || availableWidthDp <= 0 { return count }
        let gap: Float = gapDp.isFinite ? max(0, gapDp) : 0
        let minimum: Float = minimumGridWidthDp(type, count, availableWidthDp, textScale)
        let floor: Double = Double(minimum) - 0.0001
        var span = 1
        while span < count {
            let step: Double = Double(availableWidthDp) + Double(gap)
            let width: Double = Double(span) * step / Double(count) - Double(gap)
            if width >= floor { return span }
            span += 1
        }
        return count
    }

    /// Five-column cover-screen layouts trade some whitespace for keeping placement.
    public static func minimumGridWidthDp(_ type: String, _ columns: Int, _ availableWidthDp: Float, _ textScale: Float) -> Float {
        let normal = minimumWidgetWidthDp(type, textScale)
        if columns < 5 || !availableWidthDp.isFinite || availableWidthDp >= 400 || type == "quick" { return normal }
        let share: Float = javaMax(0.7, availableWidthDp / 400)
        return javaMax(104, normal * share)
    }

    /// The largest explicit column choice at this width.
    public static func maximumColumns(_ availableWidthDp: Float) -> Int {
        if !availableWidthDp.isFinite || availableWidthDp <= 0 { return 1 }
        if availableWidthDp >= 480 { return maxColumns }
        if availableWidthDp >= 280 { return 5 }
        let fit = Int((availableWidthDp / 150).rounded(.towardZero))
        return max(1, min(4, fit))
    }

    /// rescale: a rectangle copied into another grid by proportional left and right edges (shared edges floored).
    public static func rescale(_ source: Cell, _ sourceColumns: Int, _ targetColumns: Int) -> Cell {
        let from = clamp(sourceColumns, 1, maxColumns)
        let to = clamp(targetColumns, 1, maxColumns)
        let width = clamp(source.w, 1, from)
        let x = clamp(source.x, 0, from - width)
        let left = x * to / from
        let right = (x + width) * to / from
        var result = source
        result.x = min(to - 1, left)
        result.w = clamp(right - left, 1, to - result.x)
        return result
    }

    /// Touching edges don't overlap; rectangles with no area don't overlap.
    public static func overlaps(_ a: Cell, _ b: Cell) -> Bool {
        a.w > 0 && a.h > 0 && b.w > 0 && b.h > 0 && a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
    }

    /// Whether edit mode's four controls sit at the card's end (px): only on one row of four, leaving titleRoom.
    public static func editorAtEnd(_ available: Int, _ target: Int, _ columns: Int, _ titleRoom: Int) -> Bool {
        columns == 4 && target > 0 && available - 4 * target >= titleRoom
    }

    static func fits(_ cells: inout [Cell], _ index: Int, _ x: Int, _ placed: [Int]) -> Bool {
        cells[index].x = x
        for other in placed where overlaps(cells[index], cells[other]) { return false }
        return true
    }

    static func clamp(_ value: Int, _ minimum: Int, _ maximum: Int) -> Int { max(minimum, min(maximum, value)) }

    /// Java's Math.max for floats: NaN wins.
    static func javaMax(_ a: Float, _ b: Float) -> Float { a.isNaN || b.isNaN ? .nan : max(a, b) }

    static func stableSorted(_ items: [Int], _ less: (Int, Int) -> Bool) -> [Int] {
        let indexed = items.enumerated().map { ($0.offset, $0.element) }
        return indexed.sorted { l, r in
            if less(l.1, r.1) { return true }
            if less(r.1, l.1) { return false }
            return l.0 < r.0
        }.map { $0.1 }
    }
}
