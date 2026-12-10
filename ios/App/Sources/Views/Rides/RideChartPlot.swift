// RideChartView.onDraw's plot pieces, shared by a ride's inline chart, its full chart and the charge recording chart
// (Android draws all three with RideChartView): the five horizontal gridlines (no vertical ones), each line on its own
// scale, the energy-per-distance hatching along the floor where the speed is under 3 km/h (drawHatches), and the cursor:
// a 1 pt line with a dot on each line at the sample it reads (a 5.5 pt surface ring under a 3.5 pt dot in the line's
// colour), clipped to the plot.

import SwiftUI
import VoltKit

enum RideChartPlot {
    /// The gridlines' y, top to bottom: five, a quarter of the height apart.
    static func gridlines(height: CGFloat) -> [CGFloat] { (0...4).map { height * CGFloat($0) / 4 } }

    static func grid(_ context: inout GraphicsContext, size: CGSize) {
        for y in gridlines(height: size.height) {
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                           with: .color(VoltPalette.outline), lineWidth: 1)
        }
    }

    /// A time's x across the plot showing `start`...`end`.
    static func x(_ time: Double, width: CGFloat, start: Double, end: Double) -> CGFloat {
        CGFloat((time - start) / max(1, end - start)) * width
    }

    /// Where each line's cursor dot sits: its nearest real sample to the cursor (RideChartData.sampleAt, the readout's),
    /// at that sample's own time; none for a line with no reading there. Dots outside the plot are left for the clip.
    static func cursorDots(_ selected: [RideChartData.Series], at time: Double, size: CGSize, start: Double,
                           end: Double) -> [(key: String, point: CGPoint)] {
        guard time.isFinite else { return [] }
        return selected.compactMap { s in
            guard let v = s.sampleAt(time), let value = v.value, value.isFinite else { return nil }
            let point = CGPoint(x: x(Double(v.time), width: size.width, start: start, end: end),
                                y: (1 - CGFloat(s.scale.fraction(value))) * size.height)
            return (s.key, point)
        }
    }

    /// The cursor line and its dots, when the cursor is inside the span.
    static func cursor(_ selected: [RideChartData.Series], at time: Double, in context: inout GraphicsContext, size: CGSize,
                       start: Double, end: Double, surface: Color, colour: (RideChartData.Series) -> Color) {
        guard time.isFinite, time >= start, time <= end else { return }
        let cx = x(time, width: size.width, start: start, end: end)
        context.stroke(Path { $0.move(to: CGPoint(x: cx, y: 0)); $0.addLine(to: CGPoint(x: cx, y: size.height)) },
                       with: .color(VoltPalette.muted), lineWidth: 1)
        var clipped = context
        clipped.clip(to: Path(CGRect(origin: .zero, size: size)))
        let lines = Dictionary(selected.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        for dot in cursorDots(selected, at: time, size: size, start: start, end: end) {
            guard let s = lines[dot.key] else { continue }
            clipped.fill(Path(ellipseIn: CGRect(x: dot.point.x - 5.5, y: dot.point.y - 5.5, width: 11, height: 11)), with: .color(surface))
            clipped.fill(Path(ellipseIn: CGRect(x: dot.point.x - 3.5, y: dot.point.y - 3.5, width: 7, height: 7)), with: .color(colour(s)))
        }
    }

    /// RideChartView.set: the low-speed spans hatch only while energy per distance is chosen, from the wheel speed line
    /// whether or not it's chosen itself.
    static func hatchSpans(chosen: Set<String>, all: [RideChartData.Series]) -> [Double] {
        guard chosen.contains("wh_per_distance") else { return [] }
        return all.filter { $0.key == "speed_kmh" }.flatMap { RideChartData.lowSpeedSpans($0) }
    }

    /// The hatched stretches' x ranges (drawHatches): each span inside the shown time, skipped under 2 pt wide.
    static func hatchRanges(_ spans: [Double], width: CGFloat, start: Double, end: Double) -> [ClosedRange<CGFloat>] {
        var out: [ClosedRange<CGFloat>] = []
        var i = 0
        while i + 1 < spans.count {
            defer { i += 2 }
            if spans[i + 1] < start || spans[i] > end { continue }
            let left = x(max(start, spans[i]), width: width, start: start, end: end)
            let right = x(min(end, spans[i + 1]), width: width, start: start, end: end)
            if right - left < 2 { continue }
            out.append(left...right)
        }
        return out
    }

    /// Light diagonal hatching 10 pt up from the floor, a line every 5 pt, 1 pt in the muted colour at 110/255.
    static func hatches(_ spans: [Double], in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
        let band: CGFloat = 10, step: CGFloat = 5
        for range in hatchRanges(spans, width: size.width, start: start, end: end) {
            var c = context
            c.clip(to: Path(CGRect(x: range.lowerBound, y: size.height - band, width: range.upperBound - range.lowerBound, height: band)))
            var path = Path()
            var x = range.lowerBound - band
            while x < range.upperBound {
                path.move(to: CGPoint(x: x, y: size.height)); path.addLine(to: CGPoint(x: x + band, y: size.height - band))
                x += step
            }
            c.stroke(path, with: .color(VoltPalette.muted.opacity(110.0 / 255)), lineWidth: 1)
        }
    }

    /// One line: its connected runs (solid, dashed or dotted by its index), lone samples as dots (RideChartPanel.strokes).
    static func line(_ s: RideChartData.Series, in context: inout GraphicsContext, size: CGSize, start: Double, end: Double,
                     colour: Color, dashes: (dash: [CGFloat], dot: [CGFloat])) {
        let span = max(1, end - start)
        func point(_ v: RideChartData.Value) -> CGPoint? {
            guard let value = v.value, value.isFinite else { return nil }
            return CGPoint(x: (Double(v.time) - start) / span * size.width, y: (1 - s.scale.fraction(value)) * size.height)
        }
        let (first, last) = s.visibleRange(start, end)
        let (runs, loneIndices) = RideChartPanel.strokes(s, first, last)
        var path = Path()
        for run in runs {
            guard let head = point(s.values[run[0]]) else { continue }
            path.move(to: head)
            for i in run.dropFirst() { if let p = point(s.values[i]) { path.addLine(to: p) } }
        }
        let dash: [CGFloat] = s.index % 3 == 0 ? [] : s.index % 3 == 1 ? dashes.dash : dashes.dot
        context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dash))
        for i in loneIndices {
            if let q = point(s.values[i]) { context.fill(Path(ellipseIn: CGRect(x: q.x - 2.5, y: q.y - 2.5, width: 5, height: 5)), with: .color(colour)) }
        }
    }
}
