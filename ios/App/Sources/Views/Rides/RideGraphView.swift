// The ride's readings chart (RidesScreen.ChartPanel with RideChartView): "Readings", the series chips (power, wheel
// speed, GPS speed, voltage, battery, elevation, GPS acceleration and energy per distance from RideChartData.build,
// the phone's three from the ride's phone recording, "no data" without one), each chosen series on its own scale with Android's line pattern, no line
// across a gap (Series.connects), a cursor that reads the real samples under it, and −, Fit and +. The chosen series
// persist (ride_chart_series), shared with the full chart (RideChartFullView) that Expand opens.

import SwiftUI
import VoltKit

struct RideChartPanel: View {
    /// The ride's preview points (RideStore.trend); nil while they're read (the placeholder shows).
    let points: [RideStore.Point]?
    /// The ride's phone recording, when it has one (GPS speed, elevation, GPS acceleration).
    var phone: PhoneTrack? = nil
    let ride: RideStore.Summary
    let units: String
    /// Where ride_chart_series lives (the app's settings: a string set, as Android's and the registry's).
    let settings: UserDefaults
    /// Opens the full chart (RidesScreen's Expand); nil hides the button.
    var expand: (() -> Void)? = nil
    /// Changed when the full chart closes: the choice made there is read again.
    var reread = 0
    /// The Battery temperature line's points once read (RideStore.trendWithTemperatures); nil uses `points` (#969).
    var temperaturePoints: [RideStore.Point]? = nil
    /// The Units setting's temperature_unit, as the charge graph reads it (DisplayTemperature).
    var temperatureUnit: String? = nil
    /// Asked whenever the answer may change: whether this panel wants its ride's temperatures read now
    /// (RideChartData.replayTemperatures). Nil never reads them.
    var wantTemperatures: ((Bool) -> Void)? = nil
    @State private var onScreen = false
    /// The pages open over riding details when this panel appeared (RideChartCover): more later covers it (#987).
    @State private var ownDepth = 0
    @ObservedObject private var cover = RideChartCover.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var chosen: Set<String> = []
    /// The span shown and the cursor (RideChartView's state): the whole ride, no cursor, until the rider moves them.
    @State private var viewport: RideChartViewport?
    @Environment(\.dynamicTypeSize) private var typeSize

    static let choiceKey = "ride_chart_series"
    /// The chosen series: the stored set; an older iPhone build's comma-joined string is read once and rewritten as the set.
    static func readChoice(_ settings: UserDefaults) -> Set<String> {
        if let set = settings.stringArray(forKey: choiceKey) { return Set(set) }
        if let text = settings.string(forKey: choiceKey) {
            let set = Set(text.split(separator: ",").map(String.init))
            settings.set(set.sorted(), forKey: choiceKey)
            return set
        }
        return Set(RideChartData.defaults())
    }
    /// The legend name, with Android's direction note when inferred braking is plotted (Series.notedLabel).
    static func notedLabel(_ s: RideChartData.Series) -> String {
        let label = L.chartLabel(s.label)
        return s.directionInferred ? label + " · " + TextCatalog.string("rides_direction_chip_unconfirmed") : label
    }


    var body: some View {
        let miles = units != "km"
        // An unsigned-current ride (the GT3 Max) plots inferred braking below zero, and Power says its direction is unconfirmed.
        let series: [RideChartData.Series] = points.map {
            // RidesScreen.java:1349: forRide, build()'s eight then GPS accuracy, Battery temperature (from the points read
            // for it, #969) and the distance line (those three off unless chosen).
            RideChartData.withTemperature(RideChartData.forRide($0, phone: phone, miles: miles, inferRegen: ride.unsignedCurrent, ride: ride),
                                          temperaturePoints ?? $0, temperatureUnit: temperatureUnit)
        } ?? []
        let selected = series.filter { chosen.contains($0.key) && $0.available }
        // What VoiceOver reads: every chosen line, one without data too ("No reading"), as RideChartView's series.
        let spokenSeries = series.filter { chosen.contains($0.key) }
        let duration = max(1, Double(series.map(\.endTime).max() ?? 1))
        let span = Self.span(viewport, duration: duration)
        // Energy per distance chosen: the floor hatches where the wheel speed is under 3 km/h (RideChartView.set).
        let hatch = RideChartPlot.hatchSpans(chosen: chosen, all: series)
        VStack(alignment: .leading, spacing: 8) {
            // The narrow-label ladder: Expand with its word while the title fits whole beside it, else its icon alone
            // (the title never breaks mid-word to make room).
            ViewThatFits(in: .horizontal) {
                header(labelled: true)
                header(labelled: false)
            }
            if points == nil {
                RoundedRectangle(cornerRadius: 12).fill(VoltPalette.raised).frame(height: 280)
                    .overlay(Text(L.ridesLoading).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted))
                    .accessibilityElement(children: .ignore).accessibilityLabel(L.ridesLoading)
            } else {
                // A ride that recorded temperatures not read yet offers Battery temperature with data: choosing it reads
                // them (RideChartData.offersData, #987).
                RideChartChips(series: series, chosen: $chosen, settings: settings, miles: miles) {
                    RideChartData.offersData($0, recordedMaximumC: ride.maximumTemperatureC, temperaturesRead: temperaturePoints != nil)
                }
                // RideChartView's layout, inline as in the full chart: each chosen line's own axis column (whole
                // columns within a third of the width, the rest a drag away), then the plot with its time labels
                // under it (0:00 … the end, thinned to fit: ChartTimeline).
                GeometryReader { geo in
                    let timeline = max(ChartTimeline.height, RideChartAxes.below)
                    let plotHeight = max(1, geo.size.height - RideChartAxes.above - timeline)
                    let columns = RideChartAxes.columns(selected, typeSize: typeSize)
                    let strip = RideChartAxes.strip(columns, chartWidth: geo.size.width)
                    let gap: CGFloat = selected.isEmpty ? 0 : 8
                    let plotWidth = max(1, geo.size.width - strip - gap)
                    HStack(alignment: .top, spacing: gap) {
                        RideChartAxes(selected: selected, columns: columns, strip: strip, height: plotHeight, background: VoltPalette.surface)
                        VStack(alignment: .leading, spacing: 0) {
                            plot(selected, spokenSeries: spokenSeries, hatch: hatch, span: span, duration: duration)
                                .frame(height: plotHeight)
                            ChartTimeline(from: span.from, to: span.to, width: plotWidth)
                        }
                        // RideChartView.onTouchEvent, as the charge chart's (C08): a finger on the plot inspects there and
                        // a sideways drag on it follows; a drag that starts under it, on the time axis, pans; two fingers
                        // pan and pinch to zoom about their middle; a double tap fits the ride; an up or down drag scrolls.
                        .overlay {
                            ChartTouchSurface(plot: CGRect(x: 0, y: 0, width: plotWidth, height: plotHeight),
                                              inspect: { x in update(duration) { $0.inspect(at: Double(x / plotWidth)) } },
                                              pan: { fraction in update(duration) { $0.pan(fraction) } },
                                              pinch: { amount, focus in update(duration) { $0.zoom(amount, focus: focus) } },
                                              fit: { update(duration) { $0.reset() } })
                                .accessibilityHidden(true)
                        }
                        .padding(.top, RideChartAxes.above)
                    }
                }
                .frame(height: 280)
                readout(selected, at: cursor(selected, span))
                zoomButtons(duration: duration)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface))
        .accessibilityIdentifier("ride-chart")
        .onChange(of: points?.count) { _, _ in viewport = nil; askTemperatures() }
        .onAppear { chosen = Self.readChoice(settings); ownDepth = cover.depth; onScreen = true; askTemperatures() }
        .onChange(of: cover.depth) { _, _ in askTemperatures() }
        .onChange(of: scenePhase) { _, _ in askTemperatures() }
        .onDisappear { onScreen = false; askTemperatures() }
        .onChange(of: reread) { _, _ in chosen = Self.readChoice(settings) }
        .onChange(of: chosen) { _, _ in askTemperatures() }
    }

    /// RidesScreen.ChartPanel.loadTemperatures: the inline panel wants the ride's temperatures read while the line is
    /// chosen, the panel on screen, and the preview (the saved index's) has none of a ride that recorded some.
    private func askTemperatures() {
        guard let wantTemperatures else { return }
        let wanted = points != nil && temperaturePoints == nil
            && RideChartData.replayTemperatures(chosen: chosen.contains(RideChartData.temperatureKey), expandedPanel: false,
                                                // On screen: shown, the app not in the background, and no page opened
                                                // over it (the comparison; #987 RidesScreen.coveredByPage).
                                                onScreen: onScreen && scenePhase != .background
                                                    && !RideChartCover.covered(depth: cover.depth, own: ownDepth),
                                                previewHasTemperatures: RideChartData.anyTemperature(points),
                                                recordedMaximumC: ride.maximumTemperatureC)
        wantTemperatures(wanted)
    }

    private func header(labelled: Bool) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(L.readingsTitle).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: labelled, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let expand, points != nil {
                Button(action: expand) {
                    if labelled { Label(L.ridesExpand, systemImage: "arrow.up.left.and.arrow.down.right") }
                    else { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                }
                .buttonStyle(VoltSecondaryButtonStyle()).fixedSize()
                .accessibilityLabel(L.ridesExpand)
                .accessibilityIdentifier("ride-chart-expand")
            }
        }
    }

    // MARK: chips

    static func mark(_ index: Int) -> String { index % 3 == 0 ? "━ " : index % 3 == 1 ? "┄ " : "⋯ " }

    // MARK: plot

    private func plot(_ selected: [RideChartData.Series], spokenSeries: [RideChartData.Series], hatch: [Double], span: RideChartViewport,
                      duration: Double) -> some View {
        let start = span.from, end = span.to, inspected = span.inspectedTime
        return ZStack {
            Canvas { context, size in
                // RideChartView.onDraw: the gridlines, the hatching, each series on its own scale, the cursor and its dots.
                RideChartPlot.grid(&context, size: size)
                if !selected.isEmpty { RideChartPlot.hatches(hatch, in: &context, size: size, start: start, end: end) }
                for s in selected {
                    RideChartPlot.line(s, in: &context, size: size, start: start, end: end, colour: Color(hex: s.color), dashes: ([7, 4], [2, 4]))
                }
                RideChartPlot.cursor(selected, at: inspected, in: &context, size: size, start: start, end: end,
                                     surface: VoltPalette.surface) { Color(hex: $0.color) }
            }
            if selected.isEmpty {
                Text(L.chartChooseReadings).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chartRide)
        .accessibilityValue(Self.spoken(spokenSeries, at: inspected))
        .accessibilityAdjustableAction { direction in
            let step = (end - start) / 20
            let base = inspected.isFinite ? inspected : end
            let next = min(end, max(start, base + (direction == .increment ? step : -step)))
            update(duration) { $0.inspectedTime = next }
        }
    }

    /// The chart's span and cursor: the whole ride until the rider moves it, held inside the ride's length.
    static func span(_ v: RideChartViewport?, duration: Double) -> RideChartViewport {
        guard var v else { return RideChartViewport(duration: duration) }
        if v.duration != max(1, duration) { v.setDuration(duration) }
        return v
    }

    private func update(_ duration: Double, _ change: (inout RideChartViewport) -> Void) {
        var v = Self.span(viewport, duration: duration)
        change(&v)
        viewport = v
    }

    /// Which samples draw as connected lines (runs of two or more) and which as lone dots: a finite sample that
    /// connects to neither neighbour (Series.connects), including one between two missing values.
    static func strokes(_ s: RideChartData.Series, _ first: Int, _ last: Int) -> (runs: [[Int]], lone: [Int]) {
        var runs: [[Int]] = [], lone: [Int] = [], current: [Int] = []
        func close() {
            if current.count == 1 { lone.append(current[0]) } else if current.count > 1 { runs.append(current) }
            current = []
        }
        var previous: RideChartData.Value?
        for i in first..<last {
            let v = s.values[i]
            guard let value = v.value, value.isFinite else { close(); previous = nil; continue }
            if let previous, s.connects(previous, v) { current.append(i) } else { close(); current = [i] }
            previous = v
        }
        close()
        return (runs, lone)
    }

    // MARK: readout

    /// Where the readout reads: the rider's cursor, else the latest time every chosen series has a real reading
    /// (RideChartView.lastSampleTime), else the ride's end.
    private func cursor(_ selected: [RideChartData.Series], _ span: RideChartViewport) -> Double {
        if span.inspectedTime.isFinite { return span.inspectedTime }
        let start = RideChartData.lastSampleTime(selected)
        return start.isFinite ? start : span.duration
    }

    private func readout(_ selected: [RideChartData.Series], at time: Double) -> some View {
        RideChartReadout(selected: selected, time: time)
    }

    /// The chart's spoken value, shared with the full chart: RideChartView.updateAccessibilityDescription's sentences
    /// after the chart's name (the label): "No readings selected", "No recorded samples", or "At 1:05.250" and each
    /// chosen line's value there ("No reading", or the value with its nearest sample's time when that isn't the
    /// cursor's). Where GPS accuracy's scale is clipped, that its top is a floor (#801 r1 F02: the "≥40" axis mark is
    /// hidden from VoiceOver with the rest of the axes).
    /// `selected` is every CHOSEN line, one without data included (Android's series list: it reads "No reading", and
    /// a chart of only such lines "No recorded samples", never "No readings selected"). `cursor` is the rider's
    /// inspected time; with none yet, the time the readout shows: the latest sample every chosen line has
    /// (RideChartView.set starts inspectedTime at lastSampleTime), so a chart drawing lines never says "No recorded
    /// samples" (#975 F05).
    static func spoken(_ selected: [RideChartData.Series], at cursor: Double) -> String {
        let time = cursor.isFinite ? cursor : RideChartData.lastSampleTime(selected)
        var text: String
        if selected.isEmpty { text = TextCatalog.string("maps_chart_desc_no_readings") }
        else if !time.isFinite {
            text = TextCatalog.string("maps_chart_desc_no_samples")
            for clipped in selected.compactMap(clippedSpoken) { text += ", " + clipped }
        }
        else {
            text = TextCatalog.string("maps_chart_desc_at") + sampleTime(javaLong(time))
            for s in selected {
                let value = s.sampleAt(time)
                text += TextCatalog.string("maps_chart_desc_reading", notedLabel(s))
                if let v = value, let number = v.value, number.isFinite {
                    text += sampleValue(s, v)
                    if Double(v.time) != time { text += TextCatalog.string("maps_chart_desc_value_at") + sampleTime(v.time) }
                } else {
                    text += TextCatalog.string("maps_chart_desc_no_reading")
                }
                if let clipped = clippedSpoken(s) { text += ", " + clipped }
            }
        }
        // The label already says the chart's name: the value starts at the first sentence, without its ". ".
        return text.hasPrefix(". ") ? String(text.dropFirst(2)) : text
    }

    /// "the scale stops at 40 ft; higher readings are drawn at its top" for a clipped GPS accuracy line, else nil.
    static func clippedSpoken(_ s: RideChartData.Series) -> String? {
        guard s.key == GpsAccuracy.key, s.clipsAbove else { return nil }
        let top = TextCatalog.string("fmt_quantity", String(GpsAccuracy.whole(s.scale.max)), s.unit)
        return TextCatalog.string("ios_chart_scale_clipped_spoken", top)
    }

    // MARK: zoom

    private func zoomButtons(duration: Double) -> some View {
        HStack(spacing: 6) {
            // RideChartView.zoomBy: about the plot's middle, down to a second (C18).
            Button("−") { update(duration) { $0.zoomBy(0.5) } }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartZoomOut)
            Button(L.chartFit) { update(duration) { $0.reset() } }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartFitDescription)
            Button("+") { update(duration) { $0.zoomBy(2) } }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartZoomIn)
        }
    }

    // MARK: words (RideChartView)

    /// RideChartView.sampleValue: one decimal for a speed, two otherwise, with the unit; "—" for no sample.
    static func sampleValue(_ s: RideChartData.Series, _ value: RideChartData.Value?) -> String {
        guard let v = value?.value, v.isFinite else { return "—" }
        // GPS accuracy reads "±12 ft": whole numbers, lower is better.
        if s.key == GpsAccuracy.key { return GpsAccuracy.sampleText(v, unit: s.unit) }
        let places = s.unit == "mph" || s.unit == "km/h" ? 1 : 2
        let raw = abs(v) < pow(10, -Double(places)) / 2 ? 0 : v
        return TextCatalog.string("fmt_quantity", Fmt.decimal(.us, raw, places), s.unit)
    }

    /// RideChartView's axis mark: GPS accuracy's whole numbers ("≥40" on top when worse fixes draw at the edge), else
    /// RideChartLabels.axisNumber.
    static func axisText(_ s: RideChartData.Series, _ value: Double) -> String {
        s.key == GpsAccuracy.key ? GpsAccuracy.axisText(s, value) : RideChartLabels.axisNumber(unit: s.unit, value)
    }

    /// Java's (long) cast: toward zero, NaN as 0, saturating at Long's ends, so an absurd restored time never traps
    /// (Int64(Double) does at 2^63; #975 F06).
    static func javaLong(_ x: Double) -> Int64 {
        if x.isNaN { return 0 }
        if x >= 9.223372036854775807e18 { return Int64.max }
        if x <= -9.223372036854775808e18 { return Int64.min }
        return Int64(x.rounded(.towardZero))
    }

    /// RideChartView.sampleTime: "m:ss.mmm" from the ride's start.
    static func sampleTime(_ ms: Int64) -> String {
        let seconds = max(0, ms) / 1000
        let rest = String(max(0, ms) % 1000)
        let secs = String(seconds % 60)
        return String(seconds / 60) + ":" + (seconds % 60 < 10 ? "0" + secs : secs) + "." + String(repeating: "0", count: 3 - rest.count) + rest
    }
}

/// The series chips (RidesScreen.ChartPanel's): one per series the chart offers, toggling it in the stored choice
/// (ride_chart_series). Shared by the ride's chart and the full chart, so a choice made in either is the other's.
struct RideChartChips: View {
    let series: [RideChartData.Series]
    @Binding var chosen: Set<String>
    let settings: UserDefaults
    let miles: Bool
    /// Whether a line's chip offers it with data (no "· no data"); the line's own values unless the panel says more.
    var offered: (RideChartData.Series) -> Bool = { $0.available }

    var body: some View {
        ChipFlow(spacing: 6) {
            ForEach(series, id: \.key) { s in
                let on = chosen.contains(s.key)
                let label = RideChartPanel.notedLabel(s)
                let limit: String = s.key == "wh_per_distance" ? L.chartChipFrom(miles: miles) : ""
                let data = offered(s)
                let words: String = RideChartPanel.mark(s.index) + label + limit + (data ? "" : L.chartChipNoData)
                let tint: Color = Color(hex: s.color)
                let fill: Color = on ? tint.opacity(0.2) : VoltPalette.raised
                let edge: Color = on ? tint : VoltPalette.outline
                Button {
                    var next = chosen
                    if on { next.remove(s.key) } else { next.insert(s.key) }
                    chosen = next
                    settings.set(next.sorted(), forKey: RideChartPanel.choiceKey)
                } label: {
                    Text(words)
                        .font(VoltType.caption.weight(.semibold).font)
                        .foregroundStyle(on ? VoltPalette.text : VoltPalette.muted)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(minHeight: ChartChip.minHeight)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fill))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(edge, lineWidth: 1))
                }
                .buttonStyle(.voltChip(radius: 12))
                .accessibilityLabel(s.key == "wh_per_distance" ? L.chartSeriesOnlyAt(label, miles: miles, available: data)
                                    : L.chartSeries(label, available: data))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The charts' series chips (RidesScreen.ChartPanel's and ChargeHistoryDialog's CheckBox: setMinHeight 48 dp).
enum ChartChip {
    static let minHeight: CGFloat = 48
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

/// RideChartView's axes, shared by the inline graph and the full chart: each chosen line's own column in its colour, its
/// unit above, five numbers down its scale (GPS accuracy's whole numbers, its top "≥40" when worse fixes draw at the
/// edge: RideChartPanel.axisText) and its axis line. (RideChartData.axes merges only lines that share one Range object;
/// a ride's lines each build their own, so a ride has one column per line.) Each column is fitted to its labels and the
/// strip shows whole columns within a third of the chart (ChartAxisLayout); the rest are a drag away, settling on a
/// column, behind a fade at the edge that hides more (RideChartView.drawScaleFades).
struct RideChartAxes: View {
    /// The room above the plot (each unit) and below it (the lowest number), never clipped.
    static let above: CGFloat = 36
    static let below: CGFloat = 12

    let selected: [RideChartData.Series]
    /// Each column's width (columns(_:typeSize:)), one per selected line.
    let columns: [CGFloat]
    /// The strip's width (strip(_:chartWidth:)).
    let strip: CGFloat
    let height: CGFloat
    /// The surface under the chart, which the fades blend into.
    let background: Color
    /// A column's unit and five marks (labels(_:) unless the chart formats its own: the charge chart's clock times).
    var labelsFor: ((RideChartData.Series) -> [String])? = nil
    /// The columns drawn muted: a scale two chosen lines share belongs to neither's colour (RideChartView.onDraw).
    var shared: Set<String> = []
    @Environment(\.colorScheme) private var scheme
    @State private var offset: CGFloat = 0

    /// The labels a column shows: its unit and five marks down its scale.
    static func labels(_ s: RideChartData.Series) -> [String] {
        [s.unit] + (0..<5).map { tick in s.available ? RideChartPanel.axisText(s, s.scale.at(1 - Double(tick) / 4)) : "—" }
    }

    /// Each line's column fitted to its widest label at the labels' own size (ChartAxisLayout.column, 30–48).
    static func columns(_ selected: [RideChartData.Series], typeSize: DynamicTypeSize) -> [CGFloat] {
        let font = labelFont(typeSize)
        return selected.map { s in
            let widest = labels(s).map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            return CGFloat(ChartAxisLayout.column(Double(ceil(widest))))
        }
    }

    /// The strip: whole columns within a third of the chart's width, never narrower than the widest.
    static func strip(_ columns: [CGFloat], chartWidth: CGFloat) -> CGFloat {
        CGFloat(ChartAxisLayout.strip(columns.map(Double.init), budget: ChartAxisLayout.budget(Double(chartWidth))))
    }

    /// The labels' font: the caption (footnote-relative) at the capped type size, tabular digits, as drawn below.
    private static func labelFont(_ typeSize: DynamicTypeSize) -> UIFont {
        let spec = VoltType.caption
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(min(typeSize, .xxLarge)))
        let size = UIFontMetrics(forTextStyle: .footnote).scaledValue(for: spec.size * VoltTextScale.factor(for: spec.style),
                                                                      compatibleWith: traits)
        let base = UIFont(name: spec.weight.rawValue, size: size) ?? .systemFont(ofSize: size)
        let tabular = base.fontDescriptor.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType,
                                                                                 UIFontDescriptor.FeatureKey.selector: kMonospacedNumbersSelector]]])
        return UIFont(descriptor: tabular, size: size)
    }

    var body: some View {
        let total = columns.reduce(0, +), overflow = total - strip, fade = min(10, strip / 3)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(selected.enumerated()), id: \.element.key) { index, s in
                    column(s, width: index < columns.count ? columns[index] : CGFloat(ChartAxisLayout.maxColumn))
                }
            }
            .background(GeometryReader { g in
                Color.clear.preference(key: AxisScrollOffset.self, value: -g.frame(in: .named(Self.space)).minX)
            })
        }
        .coordinateSpace(.named(Self.space))
        .scrollTargetBehavior(AxisSnap(columns: columns.map(Double.init), strip: Double(strip)))
        .onPreferenceChange(AxisScrollOffset.self) { offset = $0 }
        .frame(width: strip, height: height + Self.above + Self.below)
        .overlay {
            if overflow > 1 {
                HStack(spacing: 0) {
                    if offset > 1 {
                        LinearGradient(colors: [background, background.opacity(0)], startPoint: .leading, endPoint: .trailing).frame(width: fade)
                    }
                    Spacer(minLength: 0)
                    if offset < overflow - 1 {
                        LinearGradient(colors: [background.opacity(0), background], startPoint: .leading, endPoint: .trailing).frame(width: fade)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .accessibilityHidden(true)
    }

    private static let space = "ride-chart-axes"

    /// One axis: its labels right-aligned 6 points short of the column's edge in room of the column less 12 (Android
    /// shrinks them past that), and its line 3 points past them, down the plot's height.
    private func column(_ s: RideChartData.Series, width: CGFloat) -> some View {
        let labels = labelsFor?(s) ?? Self.labels(s)
        return ZStack(alignment: .topTrailing) {
            Text(labels[0])
            ForEach(0..<5, id: \.self) { tick in
                Text(labels[tick + 1]).offset(y: Self.above + height * CGFloat(tick) / 4 - 9)
            }
        }
        .font(VoltType.caption.font).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
        // The chart's own labels grow to a point, as Android's axis text shrinks to its column: past it they'd
        // overlap their neighbours (the readout below keeps the rider's full size).
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(color(s))
        .frame(width: max(1, width - 12), height: height + Self.above + Self.below, alignment: .topTrailing)
        .padding(.horizontal, 6)
        .overlay(alignment: .topTrailing) {
            Rectangle().fill(color(s)).frame(width: 1, height: height).padding(.top, Self.above).padding(.trailing, 2.5)
        }
    }

    /// RideChartView: the series' colour, darkened by a third on a light page so the numbers stay readable.
    private func color(_ s: RideChartData.Series) -> Color {
        if shared.contains(s.key) { return VoltPalette.muted }
        if scheme == .dark { return Color(hex: s.color) }
        let r = Double((s.color >> 16) & 0xFF) * 0.65, g = Double((s.color >> 8) & 0xFF) * 0.65, b = Double(s.color & 0xFF) * 0.65
        return Color(red: r.rounded(.towardZero) / 255, green: g.rounded(.towardZero) / 255, blue: b.rounded(.towardZero) / 255)
    }
}

/// The axis strip's scroll offset, read from its content's place in the scroll view.
private struct AxisScrollOffset: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

/// RideChartView.snapAxisScroll: a drag settles on the column boundary nearest where it would stop, held to the end.
private struct AxisSnap: ScrollTargetBehavior {
    let columns: [Double]
    let strip: Double
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = CGFloat(ChartAxisLayout.snap(Double(target.rect.origin.x), columns: columns, strip: strip))
    }
}

/// The readings under the cursor (RidesScreen.ChartPanel.inspect), shared by the inline and full ride charts: one
/// sideways-scrolling row of cells at least 124 pt wide, its edges fading over 16 pt where there's more (C17), each the
/// line's mark and name, its value and its sample's time; the same height before and after a touch, so scrubbing never
/// moves the plot.
struct RideChartReadout: View {
    let selected: [RideChartData.Series]
    let time: Double
    /// Android's cell: at least 124 pt wide, its 10 pt sides included.
    static let cellWidth: CGFloat = 124

    var body: some View {
        FadingEdgeScroll {
            HStack(alignment: .top, spacing: 0) {
                ForEach(selected, id: \.key) { s in cell(s) }
            }
        }
        .frame(minHeight: 68, alignment: .topLeading)
    }

    private func cell(_ s: RideChartData.Series) -> some View {
        let value = time.isFinite ? s.sampleAt(time) : nil
        let shown = RideChartPanel.sampleValue(s, value)
        let available = value?.value.map(\.isFinite) ?? false
        let stamp = available ? L.chartCursorAt(RideChartPanel.sampleTime(value!.time)) : "—"
        return VStack(alignment: .leading, spacing: 2) {
            Text(RideChartPanel.mark(s.index) + RideChartPanel.notedLabel(s)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
            Text(shown).font(VoltType.readingValue.font).foregroundStyle(VoltPalette.text).lineLimit(1)
            Text(stamp).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(minWidth: Self.cellWidth, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chartCellDescription(RideChartPanel.notedLabel(s), available ? shown + ", " + stamp : L.chartNoSample))
    }
}
