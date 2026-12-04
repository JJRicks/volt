// RoutePopupPlacement.java, line for line: where the ride map's route-point popup sits. All values are in points:
// offset is the gap between the tapped point and the popup, headroom the band at the top of the map the popup avoids
// when it would open above the point, margin the popup's distance from the map's edges. Float, as the Java's.

public enum RoutePopupPlacement {
    /// The popup's top edge: above the point when it clears the headroom, otherwise below it, then kept inside the
    /// map. A popup with no room on either side is clamped and can cover the point.
    public static func top(_ py: Float, _ height: Float, _ mapHeight: Float, _ offset: Float, _ headroom: Float, _ margin: Float) -> Float {
        var top: Float = py - offset - height
        if top < headroom { top = py + offset }
        let lowest: Float = mapHeight - margin - height
        return Swift.max(margin, Swift.min(lowest, top))
    }

    /// Whether a popup this tall keeps clear of the point: it opens above it by the rule in `top`, or it opens below
    /// and still ends inside the map. The joined context line only breaks onto further lines when this holds.
    public static func clearOfPoint(_ py: Float, _ height: Float, _ mapHeight: Float, _ offset: Float, _ headroom: Float, _ margin: Float) -> Bool {
        let above: Float = py - offset - height
        let below: Float = py + offset + height
        return above >= headroom || below <= mapHeight - margin
    }
}
