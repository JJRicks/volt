// RideTotalsView's distance text (parity lane P4): its numbers in the value's size and colour, and everything else (the
// unit, the space before it, the partial sum's mark) smaller and muted (RideTotalsView.styled: 11.5 sp, ui.muted).

import Foundation

extension RideFormatted {
    /// The UTF-16 ranges outside the numbers, in text order (RideTotalsView.styled's spans).
    public var outsideNumbers: [Range<Int>] {
        var spans: [Range<Int>] = []
        var from = 0
        let count = numberRanges.count / 2
        let length = text.utf16.count
        for i in 0...count {
            let to = i < count ? numberRanges[2 * i] : length
            if to > from { spans.append(from..<to) }
            if i < count { from = numberRanges[2 * i + 1] }
        }
        return spans
    }
}

extension RideTotals {
    /// RideTotalsView.styled's size for the parts outside the numbers, in sp.
    public static let unitTextSp = 11.5

    /// RideTotalsView.show's distance for a period in these units: the distance (one decimal; "0.0 mi" for a period with
    /// no rides, as Android shows it), marked as at least the sum for a partly measured period ("≥26.7 mi"); nil for an
    /// unmeasured period (its one dash, unstyled).
    public static func shownDistance(_ p: Period, units: String) -> RideFormatted? {
        switch distance(p) {
        case .UNMEASURED: return nil
        case .NO_RIDES: return RideText.distance(p.km, units: units, decimals: 1)
        case .PARTIAL: return RideFormatted.compose(TextCatalog.template("rides_totals_distance_partial"), RideText.distance(p.km, units: units, decimals: 1))
        case .MEASURED: return RideText.distance(p.km, units: units, decimals: 1)
        }
    }
}
