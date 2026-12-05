// Whether a window gets Volt's wide layout (WideLayout.java and Ui.wideLayout, line for line), how wide a one-column
// page may grow on it (PageColumn.java), and the text scale both rules divide by. Points on the iPhone stand for
// Android's dp. The iPhone Duo's displays (466 × 678 folded, 951 × 669 open, 669 × 951 open upright) are the first
// iPhone windows past the threshold (work/ios-port/IPHONE-DUO-RESEARCH.md; the owner chose Android's rule, Dec 5 2026).

import Foundation

/// Whether Volt uses its wide layout or the phone layout (WideLayout.java). The rule is the room the text gets, not the
/// raw window width: the window's width divided by the text scale (Volt's own Text size times the system's text scale)
/// must reach MIN_TEXT_DP. A scale under 1 counts as 1, so smaller text never turns a phone-width window wide.
public enum WideLayout {
    /// The wide layout's threshold, in dp (points) at 1x text.
    public static let MIN_TEXT_DP = 650

    /// True when widthDp at this text scale leaves at least MIN_TEXT_DP of room for text. Compared in thousandths, as
    /// the Java does, so 650 × 1.4 is exactly 910, not one float step above it.
    public static func wide(widthDp: Int, textScale: Float) -> Bool {
        let scale: Float = textScale.isFinite ? max(1, textScale) : 1
        return Int64(widthDp) * 1000 >= Int64(MIN_TEXT_DP) * Int64(javaRound(scale * 1000))
    }

    /// Java's Math.round(float): floor(x + 0.5), 0 for NaN, the int range's ends beyond it.
    static func javaRound(_ x: Float) -> Int {
        if x.isNaN { return 0 }
        let r = (x + 0.5).rounded(.down)
        if r >= Float(Int32.max) { return Int(Int32.max) }
        if r <= Float(Int32.min) { return Int(Int32.min) }
        return Int(r)
    }
}

/// How wide a one-column page may grow on a wide window (PageColumn.java, hub layout plan 1.11). Settings and the list
/// pages keep to MAX_DP, grown with large text, centred with their header; Home and the pages with panes of their own
/// (Data, All rides, Maintenance reminders) keep the window.
public enum PageColumn {
    /// The column's widest at 1x text (dp), its own side padding included.
    public static let MAX_DP = 640

    /// Whether page keeps to the column: every page but Home and the pages with a wide layout of their own.
    public static func capped(_ page: String?) -> Bool {
        guard let page else { return false }
        switch page {
        case HubPages.home, HubPages.data, HubPages.rideRides, HubPages.serviceMaintenance: return false
        default: return true
        }
    }

    /// The column's widest (dp) at a text scale (Volt's Text size times the system's): larger text, wider.
    public static func maxDp(textScale: Float) -> Int {
        let scale: Float = textScale.isFinite ? max(1, min(2, textScale)) : 1
        return WideLayout.javaRound(Float(MAX_DP) * scale)
    }

    /// The space (dp) on each side of the column in a window widthDp wide; 0 when the window is no wider than it.
    public static func sideDp(widthDp: Int, textScale: Float) -> Int {
        let max = maxDp(textScale: textScale)
        return widthDp > max ? (widthDp - max) / 2 : 0
    }
}

/// The text scale the wide rules divide by (Ui.wideLayout: `textScale * configuration.fontScale`): Volt's own Text size
/// as the app draws it (TextSize.applied, Ui's 0.75…1.8 clamp) times the system's text scale (Android's fontScale; on
/// the iPhone, Dynamic Type's body scale, UIFontMetrics' scaledValue(for: 1)).
public enum TextScale {
    public static func combined(voltTextSize: Float, systemScale: Float) -> Float {
        let system: Float = systemScale.isFinite && systemScale > 0 ? systemScale : 1
        return TextSize.applied(voltTextSize) * system
    }
}
