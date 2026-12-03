// Port of RidingChipRows.java and RidingChipPlace.java: Focus's chips in rows under its big number, every row at one
// shared rung, chosen before the chips are split; a chip that misses the last row the height allows hides with every chip
// after it, so the chip that hides is always the last. Widths are each chip's widest value, so the split never changes
// while riding. And where the chips go: the unit line on a wide screen when all fit in one row there, else the rows.

public struct RidingChipRows: Equatable, Sendable {
    /// Each chip's row (-1: hidden), its name step and whether it shows its compact form.
    public let row: [Int], step: [Int]
    public let compact: [Bool]
    /// The rung every row uses.
    public let rung: Int
    /// How many rows hold a chip.
    public let rows: Int

    /// Splits the chips (marks, contents in slot order) into at most `most` rows of `room`.
    public static func split(_ marks: RidingChipFit.Marks, _ contents: [String?], full: @escaping RidingChipFit.Widths,
                             compact: @escaping RidingChipFit.Widths, canStep: [Bool]?, gap: Int, room: Int, most: Int) -> RidingChipRows {
        var best: RidingChipRows?
        for rung in RidingChipFit.FULL..<RidingChipFit.RUNGS {
            let at = at(marks, contents, full, compact, canStep, gap, room, most, rung)
            if best == nil || better(at, best!) { best = at }
        }
        return best!
    }

    /// The rows' height, from the split alone.
    public func height(rowHeight: Int, gap: Int) -> Int { rows == 0 ? 0 : rows * rowHeight + (rows - 1) * gap }

    /// Each chip's left edge in its row, or -1 for one that doesn't show.
    public func lefts(_ widths: [Int], _ showing: [Bool], gap: Int) -> [Int] {
        var left = [Int](repeating: -1, count: row.count)
        var end = [Int](repeating: 0, count: Swift.max(1, rows)), started = [Bool](repeating: false, count: Swift.max(1, rows))
        for i in 0..<row.count {
            if row[i] < 0 || !showing[i] { continue }
            let r = row[i]
            left[i] = started[r] ? end[r] + gap : 0
            end[r] = left[i] + widths[i]
            started[r] = true
        }
        return left
    }

    /// The widest row of the chips showing, chips and gaps.
    public func across(_ widths: [Int], _ showing: [Bool], gap: Int) -> Int {
        let left = lefts(widths, showing, gap: gap)
        var most = 0
        for i in 0..<row.count where left[i] >= 0 { most = Swift.max(most, left[i] + widths[i]) }
        return most
    }

    /// The chips that show at the widths they draw at now: each row's last chips step aside while it's wider than room.
    public func fitting(_ widths: [Int], _ showing: [Bool], gap: Int, room: Int) -> [Bool] {
        var out = showing
        for r in 0..<rows {
            while true {
                var used = 0, count = 0, last = -1
                for i in 0..<row.count where row[i] == r && out[i] {
                    used += (count > 0 ? gap : 0) + widths[i]
                    count += 1
                    last = i
                }
                if used <= room || count <= 1 { break }
                out[last] = false
            }
        }
        return out
    }

    private static func better(_ a: RidingChipRows, _ b: RidingChipRows) -> Bool {
        for i in 0..<a.row.count where (a.row[i] >= 0) != (b.row[i] >= 0) { return a.row[i] >= 0 }
        let ca = RidingChipFit.count(a.compact), cb = RidingChipFit.count(b.compact)
        if ca != cb { return ca < cb }
        return a.rows < b.rows
    }

    private static func shown(_ r: RidingChipRows) -> Int { r.row.filter { $0 >= 0 }.count }

    private static func at(_ marks: RidingChipFit.Marks, _ contents: [String?], _ full: RidingChipFit.Widths, _ compact: RidingChipFit.Widths,
                           _ canStep: [Bool]?, _ gap: Int, _ room: Int, _ most: Int, _ rung: Int) -> RidingChipRows {
        let plain = at(marks, contents, full, compact, canStep, gap, room, most, rung, false)
        guard let canStep, shown(plain) != marks.count else { return plain }
        var any = false
        for i in 0..<marks.count where canStep[i] && !plain.compact[i] { any = true }
        if !any { return plain }
        let small = at(marks, contents, full, compact, canStep, gap, room, most, rung, true)
        return shown(small) > shown(plain) ? small : plain
    }

    private static func at(_ marks: RidingChipFit.Marks, _ contents: [String?], _ full: RidingChipFit.Widths, _ compact: RidingChipFit.Widths,
                           _ canStep: [Bool]?, _ gap: Int, _ room: Int, _ most: Int, _ rung: Int, _ everyCompact: Bool) -> RidingChipRows {
        let of = marks.count
        var set = [Bool](repeating: false, count: of)
        var small = [Bool](repeating: false, count: of)
        for i in 0..<of {
            set[i] = true
            if !alone(marks, contents, full, compact, canStep, room, rung, everyCompact, set, &small) { set[i] = false }
        }
        _ = alone(marks, contents, full, compact, canStep, room, rung, everyCompact, set, &small)
        var inRows = [Bool](repeating: false, count: of)
        var row = [Int](repeating: -1, count: of)
        var rows = 0
        for i in 0..<of {
            if !set[i] { continue }
            inRows[i] = true
            var tried = [Int](repeating: 0, count: of)
            let count = pack(marks, contents, full, compact, small, inRows, gap, room, most, rung, &tried)
            if count < 0 { inRows[i] = false; break }
            row = tried
            rows = count
        }
        let step = RidingChipFit.steps(marks, contents, inRows, rung)
        for i in 0..<of where !inRows[i] { small[i] = false }
        return RidingChipRows(row: row, step: step, compact: small, rung: rung, rows: rows)
    }

    private static func pack(_ marks: RidingChipFit.Marks, _ contents: [String?], _ full: RidingChipFit.Widths, _ compact: RidingChipFit.Widths,
                             _ small: [Bool], _ set: [Bool], _ gap: Int, _ room: Int, _ most: Int, _ rung: Int, _ row: inout [Int]) -> Int {
        let steps = RidingChipFit.steps(marks, contents, set, rung)
        for i in row.indices { row[i] = -1 }
        var rows = 0
        var used: Int64 = 0
        for i in 0..<set.count {
            if !set[i] { continue }
            let width = Int64(small[i] ? compact(i, rung, steps[i]) : full(i, rung, steps[i]))
            if rows == 0 || used + Int64(gap) + width > Int64(room) {
                if rows == most { return -1 }
                rows += 1
                used = width
            } else {
                used += Int64(gap) + width
            }
            row[i] = rows - 1
        }
        return rows
    }

    /// Whether a chip in its row steps aside: only while the value on show doesn't fit the row either.
    public static func stepsAside(keptWidth: Int, nowWidth: Int, room: Int) -> Bool { keptWidth > room && nowWidth > room }

    /// One chip's width at a rung, name step and form.
    public typealias FormWidths = (_ rung: Int, _ step: Int, _ compact: Bool) -> Int

    /// A chip's form once it draws wider than its row: {rung, step, compact (1 or 0)} (see the Java).
    public static func narrowed(_ marks: RidingChipFit.Marks, _ contents: [String?], _ shown: [Bool], chip: Int, rung: Int, step: Int,
                                compactNow: Bool, canStep: Bool, widths: FormWidths, room: Int) -> [Int] {
        if widths(rung, step, compactNow) <= room { return [rung, step, compactNow ? 1 : 0] }
        var last = [rung, step, compactNow ? 1 : 0]
        var form = compactNow ? 1 : 0
        while form <= (canStep ? 1 : 0) {
            for r in rung..<RidingChipFit.RUNGS {
                let s = RidingChipFit.nameStep(marks, contents, shown, chip, r)
                last = [r, s, form]
                if widths(r, s, form == 1) <= room { return last }
            }
            form += 1
        }
        return last
    }

    private static func alone(_ marks: RidingChipFit.Marks, _ contents: [String?], _ full: RidingChipFit.Widths, _ compact: RidingChipFit.Widths,
                              _ canStep: [Bool]?, _ room: Int, _ rung: Int, _ everyCompact: Bool, _ set: [Bool], _ small: inout [Bool]) -> Bool {
        let steps = RidingChipFit.steps(marks, contents, set, rung)
        var all = true
        for i in 0..<marks.count {
            small[i] = false
            if !set[i] { continue }
            let shrinks = canStep != nil && canStep![i]
            let fitsFull = full(i, rung, steps[i]) <= room
            let fitsSmall = shrinks && compact(i, rung, steps[i]) <= room
            if fitsSmall && (everyCompact || !fitsFull) { small[i] = true }
            else if !fitsFull { all = false }
        }
        return all
    }
}

/// RidingChipPlace.java: where Focus's chips go.
public enum RidingChipPlace {
    /// The least smallest-side width, dp (pt on iOS), of a wide screen.
    public static let WIDE_MIN_DP = 600
    public static func wide(_ smallestWidthDp: Int) -> Bool { smallestWidthDp >= WIDE_MIN_DP }

    /// True when the chips go on the unit line: a wide screen, a number with its unit under it, room right of the unit,
    /// and every chip picked shown in one row of that room.
    public static func onUnitLine(wide: Bool, unitBelow: Bool, hasUnit: Bool, room: Int, oneRow: RidingChipRows?) -> Bool {
        guard wide, unitBelow, hasUnit, room > 0, let oneRow else { return false }
        for r in oneRow.row where r < 0 { return false }
        return oneRow.rows <= 1
    }

    /// Holds the choice for each layout (size and units), so nothing that changes while riding moves the chips.
    public final class Latch {
        public static let KEPT = 32
        private var keys: [String] = []
        private var chosen: [String: Bool] = [:]
        public init() {}
        public func choose(width: Int, height: Int, units: String?, _ choice: () -> Bool) -> Bool {
            // Units nil and "" stay apart: a present unit is marked with "=", an absent one is NUL alone.
            let unitsPart: String = units.map { "=" + $0 } ?? "\u{0}"
            let key: String = String(width) + "|" + String(height) + "|" + unitsPart
            if let was = chosen[key] { return was }
            let now = choice()
            chosen[key] = now; keys.append(key)
            if keys.count > Latch.KEPT { chosen[keys.removeFirst()] = nil }
            return now
        }
    }
}
