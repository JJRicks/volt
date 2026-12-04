// WideLayout.java: whether a window is wide enough for the expanded layouts (the dashboard's expanded bank among them):
// at least MIN_TEXT_DP of width at this text scale.

import Foundation

public enum WideLayout {
    public static let minTextDp = 650

    /// True when widthDp at this text scale leaves at least minTextDp of room for text.
    public static func wide(widthDp: Int, textScale: Float) -> Bool {
        let scale: Float = textScale.isFinite ? max(1, textScale) : 1
        // In thousandths, so 650 × 1.4 is exactly 910, not one float step above it.
        return Int64(widthDp) * 1000 >= Int64(minTextDp) * Int64((scale * 1000).rounded())
    }
}
