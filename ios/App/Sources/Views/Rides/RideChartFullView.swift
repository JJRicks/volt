// The full chart (RidesScreen's expanded ChartPanel over RideChartView, in its dialog): "Ride readings", the preview at
// once, crossfading into every kept point of the ride ("All samples"), each chosen series on its own coloured axis
// (RideChartLabels), the timeline below, the series chips (shared with the ride's chart through ride_chart_series), the
// readings row, − Fit + and Done at the foot. Touches as RideChartView's (ChartTouchSurface): touch the plot to inspect
// the nearest real sample at or before it, drag the timeline or two fingers to pan, pinch about the fingers, double
// tap to fit; VoiceOver's actions zoom, fit and step to the previous and next sample. View state is
// RideChartViewport, kept through the series' reload.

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
    /// The Battery temperature line's points the details' chart read (RideStore.trendWithTemperatures), for the preview
    /// until the full load answers; nil uses the preview's own (#969).
    var temperaturePoints: [RideStore.Point]? = nil
    /// The Units setting's temperature_unit (DisplayTemperature).
    var temperatureUnit: String? = nil
    @State private var chosen: Set<String>
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var full: [RideChartData.Series]?
    @State private var failed = false
    @State private var load: RideController.TrendLoad?
    @State private var viewport = RideChartViewport(duration: 1)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(id: String, ride: RideStore.Summary, preview: [RideStore.Point], phone: PhoneTrack? = nil, units: String, settings: UserDefaults,
         rides: RideController, temperaturePoints: [RideStore.Point]? = nil, temperatureUnit: String? = nil) {
        self.id = id; self.ride = ride; self.preview = preview; self.phone = phone; self.units = units; self.settings = settings
        self.temperaturePoints = temperaturePoints; self.temperatureUnit = temperatureUnit
        _rides = ObservedObject(wrappedValue: rides)
        _chosen = State(initialValue: RideChartPanel.readChoice(settings))
    }

    private var miles: Bool { units != "km" }
    /// The preview's series: the ride's preview points and its phone recording's preview, until the full load answers.
    private var previewSeries: [RideChartData.Series] {
        RideChartFullView.previewSeries(preview, phone: phone, miles: miles, inferRegen: ride.unsignedCurrent, ride: ride,
                                        temperaturePoints: temperaturePoints, temperatureUnit: temperatureUnit)
    }
    /// The preview's lines, Battery temperature joined from the points the details' chart read (else the preview's own).
    static func previewSeries(_ preview: [RideStore.Point], phone: PhoneTrack?, miles: Bool, inferRegen: Bool,
                              ride: RideStore.Summary? = nil, temperaturePoints: [RideStore.Point]? = nil,
                              temperatureUnit: String? = nil) -> [RideChartData.Series] {
        RideChartData.withTemperature(RideChartData.forRide(preview, phone: phone, miles: miles, inferRegen: inferRegen, ride: ride),
                                      temperaturePoints ?? preview, temperatureUnit: temperatureUnit)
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
        VStack(spacing: 0) {
            // The page as it is when it fits (the chart takes whatever the rest leaves); else, at any text size or screen,
            // it scrolls with the chart at a fixed height, so the controls are always reachable. It keeps its identity
            // when all samples arrive (only the chart's drawing crossfades), so a scrolled page stays where it is.
            ViewThatFits(in: .vertical) {
                page(selected, chartHeight: nil)
                ScrollView(.vertical) { page(selected, chartHeight: typeSize.isAccessibilitySize ? 360 : 320) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            foot
        }
        .padding(.top, 8)
        .background(VoltPalette.background.ignoresSafeArea())
        .accessibilityIdentifier("ride-chart-full")
        // VoiceOver's escape (two-finger Z) closes the full chart as its Done does, as VoltSheet's (#1077 F01).
        .accessibilityAction(.escape) { dismiss() }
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

    /// The dialog's foot: Done at the end (the positive button: 14 pt semibold in the accent, a 48 pt target).
    private var foot: some View {
        HStack {
            Spacer(minLength: 0)
            Button(L.commonDone) { dismiss() }
                .font(VoltTypeSpec(.semibold, 14, .subheadline).font)
                .foregroundStyle(VoltPalette.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
                .buttonStyle(.voltRow)
                .accessibilityIdentifier("ride-chart-full-done")
        }
        .padding(.horizontal, VoltMetrics.pageSide - 8).padding(.bottom, 4)
    }

    /// Android's heading for the panel, inline and full: "Ride readings" (rides_readings_title).
    private var title: some View {
        Text(L.readingsTitle).font(VoltType.scooterName.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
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

    /// ChartPanel's loadStatus (RidesScreen.java:1379): plain 12 pt text in the text colour, 6 pt at its sides, centred in
    /// a 48 pt target, no background. Loading…, then All samples once every kept point is drawn, or Preview · Retry
    /// (tappable: it loads again) when the ride or its phone journal couldn't be read.
    private var status: some View {
        let text = full != nil ? L.ridesAllSamples : failed ? L.ridesPreviewRetry : L.ridesFullLoading
        let spoken = full != nil ? L.ridesAllSamplesDescription : failed ? L.ridesPreviewRetryDescription : L.ridesFullLoading
        return Button(action: loadFull) {
            Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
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
        load = rides.loadFullChart(id, miles: miles, inferRegen: ride.unsignedCurrent, ride: ride, temperatureUnit: temperatureUnit) { loaded in
            load = nil
            // The full ride can run past its preview's last point: the timeline takes its whole length (RideChartView.set).
            if let loaded {
                VoltMotion.animate(reduce: reduceMotion, .timingCurve(0.2, 0, 0, 1, duration: 0.22)) {
                    full = loaded; viewport.setDuration(duration); anchor()
                }
            } else { failed = true }
        }
    }

    // MARK: the chart

    private static let timeStrip: CGFloat = 32
    private static let axisAbove = RideChartAxes.above
    private static let axisBelow = RideChartAxes.below

    private func chart(_ selected: [RideChartData.Series], size: CGSize) -> some View {
        let columns = RideChartAxes.columns(selected, typeSize: typeSize)
        let axesWidth = RideChartAxes.strip(columns, chartWidth: size.width)
        let plotWidth = max(1, size.width - axesWidth - 8)
        let plotHeight = max(1, size.height - Self.timeStrip - Self.axisAbove - Self.axisBelow)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                // The axes reach above the plot (each unit) and a little below it (the lowest number), never clipped.
                // They crossfade into the full ride's with the plot's lines.
                ZStack {
                    RideChartAxes(selected: selected, columns: columns, strip: axesWidth, height: plotHeight, background: VoltPalette.background)
                        .id(full != nil)
                        .transition(.opacity)
                }
                VStack(alignment: .leading, spacing: 0) {
                    plot(selected, width: plotWidth, height: plotHeight)
                    timeline(width: plotWidth)
                }
                // RideChartView.onTouchEvent (ChartTouchSurface): a touch on the plot inspects; a drag under it, on the
                // time axis, pans; two fingers pan by their middle while they pinch (C19); a double tap fits the ride.
                .overlay {
                    ChartTouchSurface(plot: CGRect(x: 0, y: 0, width: plotWidth, height: plotHeight),
                                      inspect: { x in viewport.inspect(at: Double(x / plotWidth)) },
                                      pan: { viewport.pan($0) }, pinch: { viewport.zoom($0, focus: $1) }, fit: { viewport.reset() })
                        .accessibilityHidden(true)
                }
                .padding(.top, Self.axisAbove)
            }
        }
    }

    private func plot(_ selected: [RideChartData.Series], width: CGFloat, height: CGFloat) -> some View {
        let start = viewport.from, end = viewport.to, t = viewport.inspectedTime
        // Energy per distance chosen: the floor hatches where the wheel speed is under 3 km/h (C20, RideChartView.set).
        let hatch = RideChartPlot.hatchSpans(chosen: chosen, all: offered)
        return ZStack {
            Canvas { context, size in
                RideChartPlot.grid(&context, size: size)
                if !selected.isEmpty { RideChartPlot.hatches(hatch, in: &context, size: size, start: start, end: end) }
                for s in selected {
                    RideChartPlot.line(s, in: &context, size: size, start: start, end: end, colour: Color(hex: s.color), dashes: ([7, 4], [2, 4]))
                }
                RideChartPlot.cursor(selected, at: t, in: &context, size: size, start: start, end: end,
                                     surface: VoltPalette.background) { Color(hex: $0.color) }
            }
            // The preview sharpens into the full ride rather than swapping in one frame (Motion.page's crossfade). Only the
            // drawing crossfades: the page, its scroll view and the touch surface over the plot stay, so a pinch in
            // progress goes on and a scrolled page stays where it is (#1043 r1 F06).
            .id(full != nil)
            .transition(.opacity)
            if selected.isEmpty { Text(L.chartChooseReadings).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.chartRide)
        .accessibilityValue(spoken())
        .accessibilityAdjustableAction { direction in viewport.step(forward: direction == .increment, selected) }
        // RideChartView's own actions: Zoom in, Zoom out, Fit whole ride (the buttons keep their ride-chart words).
        .accessibilityAction(named: TextCatalog.string("maps_chart_zoom_in")) { viewport.zoomBy(2) }
        .accessibilityAction(named: TextCatalog.string("maps_chart_zoom_out")) { viewport.zoomBy(0.5) }
        .accessibilityAction(named: TextCatalog.string("maps_chart_fit_ride")) { viewport.reset() }
        .accessibilityIdentifier("ride-chart-full-plot")
    }

    /// The timeline: its ticks (RideChartLabels.tickTime); a drag here pans (ChartTouchSurface).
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
        .accessibilityHidden(true)
    }

    // MARK: readout and controls

    private func readout(_ selected: [RideChartData.Series]) -> some View {
        let t = viewport.inspectedTime.isFinite ? viewport.inspectedTime : RideChartData.lastSampleTime(selected)
        return RideChartReadout(selected: selected, time: t)
    }

    /// − Fit + as Android's (no sample-step buttons: stepping is VoiceOver's, as TalkBack's actions; C13).
    private func controls(_ selected: [RideChartData.Series]) -> some View {
        HStack(spacing: 6) {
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
        }
    }

    /// Every chosen line, one without data included (#975 F04), with the readout's last-sample fallback (F05).
    private func spoken() -> String {
        RideChartPanel.spoken(offered.filter { chosen.contains($0.key) }, at: viewport.inspectedTime)
    }
}
