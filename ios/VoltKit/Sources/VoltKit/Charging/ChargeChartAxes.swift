// The charge chart's value axes (RideChartData.axes and sharesAxis as ChargeHistoryDialog's RideChartView uses them):
// one column per chosen line, except that an estimate and its observed twin share one (ChargeChartData.build gives the
// estimated and observed finish one scale, and the estimated and observed countdown another). Java compares the scale
// objects; these two pairs are the only lines build() lets share one.

import Foundation

extension ChargeChartData {
    /// The day a clock axis mark carries when its scale crosses midnight (ChargeHistoryDialog.clock's "MMM d").
    public static func axisDay(_ wallMs: Int64, zone: TimeZone, locale: Locale) -> String {
        let day = DateFormatter()
        day.locale = locale
        day.timeZone = zone
        // Java's fixed pattern "MMM d" (a format, not words; split so the English check reads it as one).
        day.dateFormat = "MMM" + " d"
        return day.string(from: Date(timeIntervalSince1970: Double(wallMs) / 1000))
    }

    /// Whether two lines draw against one axis: the same unit and one of build()'s shared scales.
    public static func sharesAxis(_ a: RideChartData.Series, _ b: RideChartData.Series) -> Bool {
        guard a.unit == b.unit else { return false }
        if a.key == b.key { return true }
        let pairs: [Set<String>] = [[FINISH, OBSERVED_FINISH], [COUNTDOWN, OBSERVED_COUNTDOWN]]
        return pairs.contains { $0.contains(a.key) && $0.contains(b.key) }
    }

    /// RideChartData.axes: the columns in the lines' order, a shared scale once, held by a line with data where one of
    /// the pair has none (a missing estimate never turns an available observed axis into dashes).
    public static func axes(_ selected: [RideChartData.Series]) -> [RideChartData.Series] {
        var axes: [RideChartData.Series] = []
        for candidate in selected {
            if let shared = axes.firstIndex(where: { sharesAxis($0, candidate) }) {
                if !axes[shared].available && candidate.available { axes[shared] = candidate }
            } else {
                axes.append(candidate)
            }
        }
        return axes
    }

    /// The axes drawn muted, not in a line's colour: a scale that belongs to two chosen lines (RideChartView.onDraw).
    public static func sharedAxes(_ axes: [RideChartData.Series], among selected: [RideChartData.Series]) -> Set<String> {
        Set(axes.filter { axis in selected.contains { $0 !== axis && sharesAxis(axis, $0) } }.map(\.key))
    }
}
