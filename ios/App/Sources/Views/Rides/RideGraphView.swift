// The ride's readings chart (RidesScreen.ChartPanel with RideChartView): "Readings", the series chips (power, wheel
// speed, voltage, battery and energy per distance from RideChartData.build; the phone's GPS speed, elevation and GPS
// acceleration wait for the phone sensors), each chosen series on its own scale with Android's line pattern, no line
// across a gap (Series.connects), a cursor that reads the real samples under it, and −, Fit and +. The chosen series
// persist (ride_chart_series). Expand to full screen and pinch zoom are not on the iPhone yet.

import SwiftUI
import VoltKit

struct RideChartPanel: View {
    /// The ride's preview points (RideStore.trend); nil while they're read (the placeholder shows).
    let points: [RideStore.Point]?
    let ride: RideStore.Summary
    let units: String
    @AppStorage("ride_chart_series") private var chosenText = RideChartData.defaults().joined(separator: ",")
    @State private var from = 0.0
    @State private var to = 1.0
    @State private var inspected = Double.nan
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The series this chart offers: the scooter's (RideChartData.build without the phone's).
    static let shownKeys: Set<String> = ["power_w", "speed_kmh", "voltage_v", "battery_percent", "wh_per_distance"]

    var body: some View {
        let miles = units != "km"
        let series: [RideChartData.Series] = points.map { RideChartData.build($0, miles: miles).filter { Self.shownKeys.contains($0.key) } } ?? []
        let chosen = Set(chosenText.split(separator: ",").map(String.init))
        let selected = series.filter { chosen.contains($0.key) && $0.available }
        let duration = max(1, Double(series.map(\.endTime).max() ?? 1))
        VStack(alignment: .leading, spacing: 8) {
            Text(L.readingsTitle).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
            if points == nil {
                RoundedRectangle(cornerRadius: 12).fill(VoltPalette.raised).frame(height: 280)
                    .overlay(Text(L.ridesLoading).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted))
                    .accessibilityElement(children: .ignore).accessibilityLabel(L.ridesLoading)
            } else {
                chips(series, chosen: chosen, miles: miles)
                plot(selected, duration: duration)
                    .frame(height: 280)
                readout(selected, at: cursor(duration))
                zoomButtons(duration: duration)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface))
        .accessibilityIdentifier("ride-chart")
        .onChange(of: points?.count) { _, _ in from = 0; to = 1; inspected = .nan }
    }

    // MARK: chips

    private func chips(_ series: [RideChartData.Series], chosen: Set<String>, miles: Bool) -> some View {
        ChipFlow(spacing: 6) {
            ForEach(series, id: \.key) { s in
                let on = chosen.contains(s.key)
                let label = L.chartLabel(s.key)
                let limit = s.key == "wh_per_distance" ? L.chartChipFrom(miles: miles) : ""
                Button {
                    var next = chosen
                    if on { next.remove(s.key) } else { next.insert(s.key) }
                    chosenText = RideChartData.keys.filter { next.contains($0) }.joined(separator: ",")
                } label: {
                    Text(Self.mark(s.index) + label + limit + (s.available ? "" : L.chartChipNoData))
                        .font(VoltType.caption.weight(.semibold).font)
                        .foregroundStyle(on ? VoltPalette.text : VoltPalette.muted)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(minHeight: 44)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(on ? Color(hex: s.color).opacity(0.2) : VoltPalette.raised))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(on ? Color(hex: s.color) : VoltPalette.outline, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.key == "wh_per_distance" ? L.chartSeriesOnlyAt(label, miles: miles, available: s.available)
                                    : L.chartSeries(label, available: s.available))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    static func mark(_ index: Int) -> String { index % 3 == 0 ? "━ " : index % 3 == 1 ? "┄ " : "⋯ " }

    // MARK: plot

    private func plot(_ selected: [RideChartData.Series], duration: Double) -> some View {
        GeometryReader { geo in
            let size = geo.size
            let start = from * duration, end = to * duration
            ZStack {
                Canvas { context, size in
                    // Gridlines, then each series on its own scale.
                    for i in 0...4 {
                        let y = size.height * Double(i) / 4
                        context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                       with: .color(VoltPalette.outline), lineWidth: 0.5)
                    }
                    for s in selected { draw(s, in: &context, size: size, start: start, end: end) }
                    if inspected.isFinite, inspected >= start, inspected <= end {
                        let x = (inspected - start) / max(1, end - start) * size.width
                        context.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                                       with: .color(VoltPalette.muted), lineWidth: 1)
                    }
                }
                if selected.isEmpty {
                    Text(L.chartChooseReadings).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let fraction = min(1, max(0, g.location.x / max(1, size.width)))
                inspected = start + fraction * (end - start)
            })
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chartRide)
        .accessibilityValue(spoken(selected))
        .accessibilityAdjustableAction { direction in
            let step = (to - from) * duration / 20
            let base = inspected.isFinite ? inspected : to * duration
            inspected = min(to * duration, max(from * duration, base + (direction == .increment ? step : -step)))
        }
    }

    /// One series: its connected runs as lines (solid, dashed or dotted as Android marks them), lone samples as dots.
    private func draw(_ s: RideChartData.Series, in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
        let span = max(1, end - start)
        func point(_ v: RideChartData.Value) -> CGPoint? {
            guard let value = v.value, value.isFinite else { return nil }
            let x = (Double(v.time) - start) / span * size.width
            let y = (1 - s.scale.fraction(value)) * size.height
            return CGPoint(x: x, y: y)
        }
        let (first, last) = s.visibleRange(start, end)
        var path = Path()
        var previous: RideChartData.Value?
        var runLength = 0
        var lone: [CGPoint] = []
        for i in first..<last {
            let v = s.values[i]
            guard let p = point(v) else { previous = nil; continue }
            if let previous, s.connects(previous, v) {
                path.addLine(to: p); runLength += 1
            } else {
                if runLength == 0, let prev = previous, let q = point(prev) { lone.append(q) }
                path.move(to: p); runLength = 0
            }
            previous = v
        }
        if runLength == 0, let previous, let q = point(previous) { lone.append(q) }
        let color = Color(hex: s.color)
        let dash: [CGFloat] = s.index % 3 == 0 ? [] : s.index % 3 == 1 ? [7, 4] : [2, 4]
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dash))
        for q in lone { context.fill(Path(ellipseIn: CGRect(x: q.x - 2.5, y: q.y - 2.5, width: 5, height: 5)), with: .color(color)) }
    }

    // MARK: readout

    /// Where the readout reads: the rider's cursor, else the ride's last sample (as RideChartView starts).
    private func cursor(_ duration: Double) -> Double { inspected.isFinite ? inspected : duration }

    private func readout(_ selected: [RideChartData.Series], at time: Double) -> some View {
        // Wraps rather than scrolls sideways, so no chosen series' reading is ever half off the card.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 140), spacing: 0, alignment: .topLeading)], alignment: .leading, spacing: 4) {
            Group {
                ForEach(selected, id: \.key) { s in
                    let value = s.sampleAt(time) ?? (inspected.isFinite ? nil : s.values.last { $0.value?.isFinite == true })
                    let shown = Self.sampleValue(s, value)
                    let available = value?.value.map(\.isFinite) ?? false
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.mark(s.index) + L.chartLabel(s.key)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
                        Text(shown).font(VoltType.readingValue.font).foregroundStyle(VoltPalette.text).lineLimit(1)
                        Text(available ? L.chartCursorAt(Self.sampleTime(value!.time)) : "—").font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L.chartCellDescription(L.chartLabel(s.key),
                                                               available ? shown + ", " + L.chartCursorAt(Self.sampleTime(value!.time)) : L.chartNoSample))
                }
            }
        }
        // The same height before and after a touch, so scrubbing never moves the plot.
        .frame(minHeight: 68)
    }

    private func spoken(_ selected: [RideChartData.Series]) -> String {
        guard inspected.isFinite else { return selected.map { L.chartLabel($0.key) }.joined(separator: ", ") }
        return selected.map { s in L.chartLabel(s.key) + ": " + Self.sampleValue(s, s.sampleAt(inspected)) }.joined(separator: ", ")
    }

    // MARK: zoom

    private func zoomButtons(duration: Double) -> some View {
        HStack(spacing: 6) {
            Button("−") { zoom(0.5, duration) }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartZoomOut)
            Button(L.chartFit) { from = 0; to = 1 }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartFitDescription)
            Button("+") { zoom(2, duration) }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartZoomIn)
        }
    }

    /// RideChartView.zoomBy: about the cursor, else the middle, within the whole ride.
    private func zoom(_ factor: Double, _ duration: Double) {
        let width = min(1, max(0.02, (to - from) / factor))
        let centre = inspected.isFinite ? inspected / duration : (from + to) / 2
        let start = min(1 - width, max(0, centre - width / 2))
        from = start; to = start + width
    }

    // MARK: words (RideChartView)

    /// RideChartView.sampleValue: one decimal for a speed, two otherwise, with the unit; "—" for no sample.
    static func sampleValue(_ s: RideChartData.Series, _ value: RideChartData.Value?) -> String {
        guard let v = value?.value, v.isFinite else { return "—" }
        let places = s.unit == "mph" || s.unit == "km/h" ? 1 : 2
        let raw = abs(v) < pow(10, -Double(places)) / 2 ? 0 : v
        return TextCatalog.string("fmt_quantity", JavaFormat.fixed(raw, places), s.unit)
    }

    /// RideChartView.sampleTime: "m:ss.mmm" from the ride's start.
    static func sampleTime(_ ms: Int64) -> String {
        let seconds = max(0, ms) / 1000
        let rest = String(max(0, ms) % 1000)
        let secs = String(seconds % 60)
        return String(seconds / 60) + ":" + (seconds % 60 < 10 ? "0" + secs : secs) + "." + String(repeating: "0", count: 3 - rest.count) + rest
    }
}

/// A wrapping row of chips (Android's Flow).
private struct ChipFlow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing; row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: min(s.width, bounds.width), height: s.height))
            x += s.width + spacing; row = max(row, s.height)
        }
    }
}

extension Color {
    /// An Android ARGB colour (0xAARRGGBB).
    init(hex argb: UInt32) {
        self.init(red: Double((argb >> 16) & 255) / 255, green: Double((argb >> 8) & 255) / 255, blue: Double(argb & 255) / 255)
    }
}
