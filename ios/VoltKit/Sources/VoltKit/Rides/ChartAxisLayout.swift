// The value axes' strip at the left of a ride chart (Android's ChartAxisLayout): each axis column fitted to its labels
// between 30 and the set width, and a strip of whole columns within about a third of the chart, never narrower than the
// widest column, so any axis scrolls fully into view. Widths are pixels; density is pixels per point (1 on the iPhone).
import Foundation

public enum ChartAxisLayout {
    /// The share of the chart's width the strip may take: the plot always keeps two thirds.
    public static let share = 0.34
    /// The narrowest column, so a one-digit axis keeps room for its unit and line.
    public static let minColumn = 30.0
    /// Room around a column's labels: the gap from the axis to its left and the axis line's own place.
    public static let labelRoom = 14.0
    /// RideChartView's set axis width (axisWidthDp), the widest a fitted column grows.
    public static let maxColumn = 48.0

    /// The strip's budget: a third of the chart's width, however wide, so a wide window shows more axes.
    public static func budget(_ chartWidth: Double) -> Double {
        chartWidth.isFinite && chartWidth > 0 ? chartWidth * share : 0
    }

    /// A column's width for its widest label (the five marks and the unit), between minColumn and max.
    public static func column(_ widestLabel: Double, density: Double = 1, max: Double = maxColumn) -> Double {
        let wanted = (widestLabel.isFinite ? Swift.max(0, widestLabel) : 0) + labelRoom * density
        return Swift.min(max, Swift.max(minColumn * density, wanted))
    }

    /// The strip's width: the whole columns that fit the budget, from the first; never less than the widest column;
    /// never more than all of them.
    public static func strip(_ columns: [Double], budget: Double) -> Double {
        var total = 0.0, widest = 0.0, complete = 0.0
        for width in columns {
            total += width; widest = Swift.max(widest, width)
            if total <= budget + 0.5 { complete = total }
        }
        return Swift.min(total, Swift.max(widest, complete))
    }

    /// How many whole columns the strip shows before any dragging.
    public static func shown(_ columns: [Double], strip: Double) -> Int {
        var total = 0.0, count = 0
        for width in columns { total += width; if total > strip + 0.5 { break }; count += 1 }
        return count
    }

    /// Where the strip settles after a drag (RideChartView.snapAxisScroll): the column boundary nearest the offset,
    /// held to the strip's end.
    public static func snap(_ offset: Double, columns: [Double], strip: Double) -> Double {
        let limit = Swift.max(0, columns.reduce(0, +) - strip)
        var closest = 0.0, distance = abs(offset), edge = 0.0
        for width in columns {
            edge += width
            let candidate = Swift.min(limit, edge), delta = abs(candidate - offset)
            if delta < distance { closest = candidate; distance = delta }
        }
        return closest
    }
}
