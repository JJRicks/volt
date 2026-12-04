// The full chart (RidesScreen's expanded ChartPanel over RideChartView): the preview at once, sharpening into every
// kept point of the ride ("All samples"), each chosen series on its own coloured axis (RideChartLabels), the timeline
// below, the series chips (shared with the ride's chart through ride_chart_series); pinch to zoom about the fingers, drag the timeline to pan, touch the plot to inspect the nearest real sample at
// or before it, double tap to fit; buttons and VoiceOver actions for zoom, fit and the previous and next sample. View
// state is RideChartViewport, kept through the series' reload.

import SwiftUI
import VoltKit

struct RideChartFullView: View {
    let id: String
    let ride: RideStore.Summary
    let preview: [RideStore.Point]
    /// The ride's phone recording as the details read it (its preview drawn at once; the full load reads it whole).
    let phone: PhoneTrack?
    let units: String
    let settings: UserDefaults
    @ObservedObject var rides: RideController
    @State private var chosen: Set<String>
    @State private var phoneLeftOut = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State private var full: [RideChartData.Series]?
    @State private var failed = false
    @State private var load: RideController.TrendLoad?
    @State private var viewport = RideChartViewport(duration: 1)
    @State private var pinchBase: RideChartViewport?
    @State private var panLast: CGFloat?

    init(id: String, ride: RideStore.Summary, preview: [RideStore.Point], phone: PhoneTrack? = nil, units: String, settings: UserDefaults,
         rides: RideController) {
        self.id = id; self.ride = ride; self.preview = preview; self.phone = phone; self.units = units; self.settings = settings
        _rides = ObservedObject(wrappedValue: rides)
        _chosen = State(initialValue: RideChartPanel.readChoice(settings))
    }

    private var miles: Bool { units != "km" }
    /// The preview's series: the ride's preview points and its phone recording's preview, until the full load answers.
    private var previewSeries: [RideChartData.Series] {
        RideChartFullView.previewSeries(preview, phone: phone, miles: miles, inferRegen: ride.unsignedCurrent, ride: ride)
    }
    static func previewSeries(_ preview: [RideStore.Point], phone: PhoneTrack?, miles: Bool, inferRegen: Bool,
                              ride: RideStore.Summary? = nil) -> [RideChartData.Series] {
        RideChartData.forRide(preview, phone: phone, miles: miles, inferRegen: inferRegen, ride: ride)
    }
    /// Every series the chart offers (the chips).
    private var offered: [RideChartData.Series] { full ?? previewSeries }
    private var series: [RideChartData.Series] { offered.filter { chosen.contains($0.key) && $0.available } }
    private var duration: Double {
        let all = full ?? previewSeries
        return max(1, Double(all.map(\.endTime).max() ?? 1))
    }

    var body: some View {
        let selected = series
        NavigationStack {
            // The page as it is when it fits (the chart takes whatever the rest leaves); else, at any text size or screen,
            // it scrolls with the chart at a fixed height, so the controls are always reachable.
            ViewThatFits(in: .vertical) {
                page(selected, chartHeight: nil)
                ScrollView(.vertical) { page(selected, chartHeight: typeSize.isAccessibilitySize ? 360 : 320) }
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.commonDone) { dismiss() } } }
        }
        .accessibilityIdentifier("ride-chart-full")
        .onAppear {
            if viewport.duration <= 1 { viewport = RideChartViewport(duration: duration) }
            anchor()
            if RideExportRender.chartZoomed { viewport.zoomBy(4); viewport.inspect(at: 0.3) }
            loadFull()
        }
        .onChange(of: chosen) { _, _ in anchor() }
        .onDisappear { load?.cancel(); load = nil }
    }

    private func page(_ selected: [RideChartData.Series], chartHeight: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    title
                    Spacer()
                    status
                }
                VStack(alignment: .leading, spacing: 8) {
                    title
                    status
                }
            }
            RideChartChips(series: offered, chosen: $chosen, settings: settings, miles: miles)
            GeometryReader { geo in chart(selected, size: geo.size) }
                .frame(minHeight: 280)
                .frame(height: chartHeight)
            readout(selected)
            controls(selected)
        }
        .padding(.horizontal, VoltMetrics.pageSide).padding(.bottom, 12)
    }

    private var title: some View {
        Text(L.chartRide).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: loading

    /// The readout's sample is the one Previous and Next step from: with no cursor yet, the latest sample every chosen
    /// series has (Java's lastSampleTime), set as the cursor.
    private func anchor() {
        guard !viewport.inspectedTime.isFinite else { return }
        let t = RideChartData.lastSampleTime(series)
        if t.isFinite { viewport.inspectedTime = t }
    }

    /// "All samples" once every kept point is drawn; nothing then when the ride's phone journal (GPS lines) is left out.
    @ViewBuilder private var status: some View {
        if full == nil || !phoneLeftOut { statusPill }
    }

    private var statusPill: some View {
        let text = full != nil ? L.ridesAllSamples : failed ? L.ridesPreviewRetry : L.ridesFullLoading
        let spoken = full != nil ? L.ridesAllSamplesDescription : failed ? L.ridesPreviewRetryDescription : L.ridesFullLoading
        return Button(action: loadFull) {
            Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(VoltPalette.raised))
        }
        .buttonStyle(.plain)
        .disabled(!failed)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("ride-chart-full-status")
    }

    /// RidesScreen.loadFull: the full journal off the main thread; the preview stays until it arrives, then the same
    /// view state (span and cursor) carries over.
    private func loadFull() {
        guard full == nil else { return }
        failed = false
        load?.cancel()
        load = rides.loadFullChart(id, miles: miles, inferRegen: ride.unsignedCurrent, ride: ride) { loaded, leftOut in
            load = nil
            phoneLeftOut = leftOut
            // The full ride can run past its preview's last point: the timeline takes its whole length (RideChartView.set).
            if let loaded { full = loaded; viewport.setDuration(duration); anchor() } else { failed = true }
        }
    }

    // MARK: the chart

    private static let axisColumn: CGFloat = 52
    private static let timeStrip: CGFloat = 32
    private static let axisAbove: CGFloat = 36
    private static let axisBelow: CGFloat = 12

    private func chart(_ selected: [RideChartData.Series], size: CGSize) -> some View {
        let axesWidth = min(CGFloat(selected.count) * Self.axisColumn, size.width / 3)
        let plotWidth = max(1, size.width - axesWidth - 8)
        let plotHeight = max(1, size.height - Self.timeStrip - Self.axisAbove - Self.axisBelow)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                // The axes reach above the plot (each unit) and a little below it (the lowest number), never clipped.
                ScrollView(.horizontal, showsIndicators: false) { axes(selected, height: plotHeight) }
                    .frame(width: axesWidth, height: plotHeight + Self.axisAbove + Self.axisBelow)
                plot(selected, width: plotWidth, height: plotHeight).padding(.top, Self.axisAbove)
            }
            timeline(width: plotWidth).padding(.leading, axesWidth + 8)
        }
    }

    /// Each series' own axis, in its colour: its unit above, five numbers down its scale.
    private func axes(_ selected: [RideChartData.Series], height: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(selected, id: \.key) { s in
                ZStack(alignment: .topTrailing) {
                    Text(s.unit)
                    ForEach(0..<5, id: \.self) { tick in
                        Text(s.available ? RideChartPanel.axisText(s, s.scale.at(1 - Double(tick) / 4)) : "—")
                            .offset(y: Self.axisAbove + height * CGFloat(tick) / 4 - 9)
                    }
                }
                .font(VoltType.caption.font).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                // The chart's own labels grow to a point, as Android's axis text shrinks to its column: past it they'd
                // overlap their neighbours (the readout below keeps the rider's full size).
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(axisColor(s, selected))
                .frame(width: Self.axisColumn - 6, height: height + Self.axisAbove + Self.axisBelow, alignment: .topTrailing)
                .padding(.trailing, 6)
            }
        }
        .accessibilityHidden(true)
    }

    /// RideChartView: the series' colour, darkened by a third on a light page so the numbers stay readable. (Android
    /// mutes a scale two series share: only wheel and GPS speed do, and the phone's lines aren't here yet.)
    private func axisColor(_ s: RideChartData.Series, _ selected: [RideChartData.Series]) -> Color {
        if scheme == .dark { return Color(hex: s.color) }
        let r = Double((s.color >> 16) & 0xFF) * 0.65, g = Double((s.color >> 8) & 0xFF) * 0.65, b = Double(s.color & 0xFF) * 0.65
        return Color(red: r.rounded(.towardZero) / 255, green: g.rounded(.towardZero) / 255, blue: b.rounded(.towardZero) / 255)
    }

    private func plot(_ selected: [RideChartData.Series], width: CGFloat, height: CGFloat) -> some View {
        let start = viewport.from, end = viewport.to
        return ZStack {
            Canvas { context, size in
                for i in 0...4 {
                    let y = size.height * Double(i) / 4
                    context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y)); $0.addLine(to: CGPoint(x: size.width, y: y)) },
                                   with: .color(VoltPalette.outline), lineWidth: 0.5)
                }
                for s in selected { RideChartFullView.draw(s, in: &context, size: size, start: start, end: end) }
                let t = viewport.inspectedTime
                if t.isFinite, t >= start, t <= end {
                    let x = (t - start) / max(1, end - start) * size.width
                    context.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) },
                                   with: .color(VoltPalette.muted), lineWidth: 1)
                }
            }
            if selected.isEmpty { Text(L.chartChooseReadings).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in viewport.inspect(at: Double(g.location.x / width)) })
        .simultaneousGesture(MagnifyGesture()
            .onChanged { g in
                let base = pinchBase ?? viewport
                if pinchBase == nil { pinchBase = base }
                var next = base
                next.zoom(Double(g.magnification), focus: Double(g.startLocation.x / width))
                next.inspectedTime = viewport.inspectedTime
                viewport = next
            }
            .onEnded { _ in pinchBase = nil })
        .onTapGesture(count: 2) { viewport.reset() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chartRide)
        .accessibilityValue(spoken(selected))
        .accessibilityAdjustableAction { direction in viewport.step(forward: direction == .increment, selected) }
        .accessibilityAction(named: L.chartZoomIn) { viewport.zoomBy(2) }
        .accessibilityAction(named: L.chartZoomOut) { viewport.zoomBy(0.5) }
        .accessibilityAction(named: L.chartFit) { viewport.reset() }
        .accessibilityIdentifier("ride-chart-full-plot")
    }

    /// The timeline: its ticks (RideChartLabels.tickTime), and a drag here pans.
    private func timeline(width: CGFloat) -> some View {
        let ticks = max(2, min(7, Int(width / (typeSize > .large ? 80 : 60))))
        let span = viewport.to - viewport.from
        let labels: [String] = (0...ticks).map { RideChartLabels.tickTime(viewport.from + span * Double($0) / Double(ticks), spacingMs: span / Double(ticks)) }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                let x = width * CGFloat(i) / CGFloat(ticks)
                Text(label).font(VoltType.caption.font).monospacedDigit().foregroundStyle(VoltPalette.muted).fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .position(x: i == 0 ? x + 18 : i == ticks ? x - 18 : x, y: 12)
            }
        }
        .frame(width: width, height: Self.timeStrip)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { g in
                let last = panLast ?? g.startLocation.x
                viewport.pan(Double((g.location.x - last) / width))
                panLast = g.location.x
            }
            .onEnded { _ in panLast = nil })
        .accessibilityHidden(true)
    }

    static func draw(_ s: RideChartData.Series, in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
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
        let color = Color(hex: s.color)
        let dash: [CGFloat] = s.index % 3 == 0 ? [] : s.index % 3 == 1 ? [7, 4] : [2, 4]
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dash))
        for i in loneIndices {
            if let q = point(s.values[i]) { context.fill(Path(ellipseIn: CGRect(x: q.x - 2.5, y: q.y - 2.5, width: 5, height: 5)), with: .color(color)) }
        }
    }

    // MARK: readout and controls

    private func readout(_ selected: [RideChartData.Series]) -> some View {
        let t = viewport.inspectedTime.isFinite ? viewport.inspectedTime : RideChartData.lastSampleTime(selected)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 280 : 140), spacing: 0, alignment: .topLeading)],
                         alignment: .leading, spacing: 4) {
            ForEach(selected, id: \.key) { s in
                let value = t.isFinite ? s.sampleAt(t) : nil
                let shown = RideChartPanel.sampleValue(s, value)
                VStack(alignment: .leading, spacing: 2) {
                    Text(RideChartPanel.mark(s.index) + RideChartPanel.notedLabel(s)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
                    Text(shown).font(VoltType.readingValue.font).foregroundStyle(VoltPalette.text).lineLimit(1)
                    Text(value?.value?.isFinite == true ? L.chartCursorAt(RideChartPanel.sampleTime(value!.time)) : "—")
                        .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(minHeight: 68)
    }

    private func controls(_ selected: [RideChartData.Series]) -> some View {
        HStack(spacing: 6) {
            Button { viewport.step(forward: false, selected) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartPreviousSample)
            Button("−") { viewport.zoomBy(0.5) }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartZoomOut)
            // The narrow-label ladder: the word, else an icon (never a word broken mid-way).
            Button { viewport.reset() } label: {
                ViewThatFits(in: .horizontal) {
                    Text(L.chartFit).lineLimit(1).fixedSize()
                    Image(systemName: "arrow.left.and.right")
                }
            }
            .buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartFitDescription)
            Button("+") { viewport.zoomBy(2) }.buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartZoomIn)
            Button { viewport.step(forward: true, selected) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(VoltSecondaryButtonStyle()).accessibilityLabel(L.chartNextSample)
        }
    }

    private func spoken(_ selected: [RideChartData.Series]) -> String {
        let t = viewport.inspectedTime
        guard t.isFinite else { return selected.map { RideChartPanel.notedLabel($0) }.joined(separator: ", ") }
        return selected.map { s in RideChartPanel.notedLabel(s) + ": " + RideChartPanel.sampleValue(s, s.sampleAt(t)) }.joined(separator: ", ")
    }
}
