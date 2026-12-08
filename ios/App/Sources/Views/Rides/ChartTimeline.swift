// A chart's time labels under its plot, as RideChartView.onDraw draws them (RideChartView.java:274-285): as many marks
// as 60-point steps fit (2 to 7), the first label starting at the plot's left edge, the last ending at its right, the
// others centred on their mark; a label equal to the one before it, or one that would come within 4 points of it, is
// left out. So the labels thin out as the text grows and never run into each other (G05, G15).

import SwiftUI
import VoltKit

struct ChartTimeline: View {
    /// The span shown, ms from the start.
    let from: Double
    let to: Double
    /// The plot's width, which the labels share.
    let width: CGFloat
    /// A mark's words at a time (ms) with this spacing between marks (ms): RideChartLabels.tickTime by default.
    var label: (Double, Double) -> String = { RideChartLabels.tickTime($0, spacingMs: $1) }
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The strip under the plot: Android draws the labels' baseline 24 dp under it.
    static let height: CGFloat = 28
    /// The labels grow to a point, as the chart's axes (RideChartAxes): past it they'd crowd the plot.
    static let largest = DynamicTypeSize.xxLarge

    var body: some View {
        let marks = Self.marks(from: from, to: to, width: width, typeSize: typeSize, label: label)
        ZStack(alignment: .topLeading) {
            ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
                Text(mark.text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .lineLimit(1).fixedSize()
                    .offset(x: mark.left, y: 6)
            }
        }
        .dynamicTypeSize(...Self.largest)
        .frame(width: max(0, width), height: Self.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    struct Mark: Equatable {
        let text: String
        /// The label's left edge, from the plot's left.
        let left: CGFloat
        /// The mark's place (0...width): where a grid line would go.
        let x: CGFloat
        /// The time at the mark, ms.
        let time: Double
        /// The first mark (its label starts at the plot's left) or the last (it ends at the right).
        let first: Bool
        let last: Bool
    }

    /// The marks for a plot `width` wide at this text size, measured in the font they're drawn in. `inset`: how far a
    /// drawing in from the plot's edges sets the first and last labels (a Swift Charts axis label's spacing).
    static func marks(from: Double, to: Double, width: CGFloat, typeSize: DynamicTypeSize, inset: CGFloat = 0,
                      label: (Double, Double) -> String) -> [Mark] {
        let font = VoltType.caption.uiFont(min(typeSize, largest))
        return marks(from: from, to: to, width: width, inset: inset, label: label) { text in
            (text as NSString).size(withAttributes: [.font: font]).width
        }
    }

    /// RideChartView.onDraw's tick loop: ticks = max(2, min(7, width / 60)); each label measured by `measure`. The
    /// first label starts `inset` in from the plot's left, the last ends `inset` in from its right, so a label that would
    /// come within 4 points of where the one before is really drawn is left out.
    static func marks(from: Double, to: Double, width: CGFloat, inset: CGFloat = 0, label: (Double, Double) -> String,
                      measure: (String) -> CGFloat) -> [Mark] {
        guard width > 0, to.isFinite, from.isFinite else { return [] }
        let ticks: Int = max(2, min(7, Int(width / 60)))
        let spacing: Double = (to - from) / Double(ticks)
        var out: [Mark] = []
        var previousTick = ""
        var previousRight = -CGFloat.infinity
        for i in 0...ticks {
            let time: Double = from + (to - from) * Double(i) / Double(ticks)
            let text = label(time, spacing)
            if text == previousTick { continue }
            let x: CGFloat = width * CGFloat(i) / CGFloat(ticks)
            let w: CGFloat = measure(text)
            let left: CGFloat = i == 0 ? x + inset : i == ticks ? x - w - inset : x - w / 2
            if left < previousRight + 4 { continue }
            previousTick = text
            previousRight = left + w
            out.append(Mark(text: text, left: left, x: x, time: time, first: i == 0, last: i == ticks))
        }
        return out
    }
}
