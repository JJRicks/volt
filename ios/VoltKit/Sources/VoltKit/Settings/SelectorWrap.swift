// SelectorWrap.java, line for line: a segmented selector that wraps its choices (SegmentedSelector.setWrapChoices; the
// ride map's Route color): one row at the choices' natural widths while they all fit, else rows of equal columns, as
// many as the widest word (with the choice's padding) allows, so every choice shows its whole name with a full-size
// touch target, and nothing scrolls.

public enum SelectorWrap {
    /// Whether the choices fit on one row at their natural widths.
    public static func oneRow(_ naturalTotal: Int, _ available: Int) -> Bool { naturalTotal <= available }

    /// The columns per row: every choice when they fit on one row, else as many columns of available / columns as are
    /// at least wordMinimum wide; at least one, at most count.
    public static func columns(_ count: Int, _ naturalTotal: Int, _ available: Int, _ wordMinimum: Int) -> Int {
        if count <= 0 { return 1 }
        if oneRow(naturalTotal, available) { return count }
        return Swift.max(1, Swift.min(count, available / Swift.max(1, wordMinimum)))
    }

    /// As columns, then balanced: the fewest columns that still need no more rows.
    public static func balancedColumns(_ count: Int, _ naturalTotal: Int, _ available: Int, _ wordMinimum: Int) -> Int {
        let most = columns(count, naturalTotal, available, wordMinimum)
        let rows = rows(count, most)
        return Swift.max(1, (Swift.max(1, count) + rows - 1) / rows)
    }

    /// The rows those columns make.
    public static func rows(_ count: Int, _ columns: Int) -> Int {
        count <= 0 ? 1 : (count + Swift.max(1, columns) - 1) / Swift.max(1, columns)
    }
}
