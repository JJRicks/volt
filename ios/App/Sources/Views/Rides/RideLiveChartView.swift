// The live recording card's chart (RidesScreen.activeCard): the "Live recording chart" chips (Power, Speed, Voltage,
// Battery %; the choice saved as ride_chart_key) over a 180 dp ChartView in live mode drawing the recording's preview
// points, "Waiting for readings" until the chosen reading has one. Its line breaks only where the recording does
// (RideLiveChart.points, #969), never on the time between points: a long ride's thinned preview stays one line.

import SwiftUI
import VoltKit

struct RideLiveChartView: View {
    let trend: [RideStore.Point]
    let units: String
    @AppStorage(PrefsRegistry.App.rideChartKey.name) private var saved: String?

    var body: some View {
        let key = RideLiveChart.key(saved)
        VStack(alignment: .leading, spacing: 0) {
            RideLiveChartChips(choice: RideLiveChart.choice(saved)) { saved = RideLiveChart.keys[$0] }
            DataChartCanvas(series: RideLiveChart.series(trend, key: key, units: units), color: RideLiveChartView.color(key),
                            empty: TextCatalog.string("rides_chart_waiting"), loading: false, live: true, height: 180,
                            gapThresholdMs: Int64.max)
                .accessibilityIdentifier("ride-live-chart")
        }
    }

    /// RidesScreen.chartColor: voltage blue, speed orange, the rest the accent.
    static func color(_ key: String) -> Color {
        key == "voltage_v" ? RideColors.blue : key == "speed_kmh" ? RideColors.orange : VoltPalette.accent
    }
}

/// Android's SegmentedSelector as the live card uses it: one rounded track (the page colour in dark, raised in light,
/// an outline, 14 dp corners, 4 dp inside) with the four choices (13 sp bold, 48 dp at least, 12 / 10 dp inside) sharing
/// its width, the chosen one on a sliding accent pill in white; a track too wide for the card scrolls sideways rather
/// than shrinking a word. Each choice is spoken as "Live recording chart, Power".
struct RideLiveChartChips: View {
    let choice: Int
    let select: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill
    @State private var width: CGFloat = 0

    var body: some View {
        let track = RoundedRectangle(cornerRadius: 14, style: .continuous)
        // The choices share the card's width while their words fit it; else the track keeps their natural widths and
        // scrolls sideways (SegmentedSelector's fill-viewport scroll).
        ScrollView(.horizontal, showsIndicators: false) {
            row.frame(minWidth: width)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(track.fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
        .overlay(track.strokeBorder(VoltPalette.outline, lineWidth: 1))
        .clipShape(track)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ride-chart-chips")
    }

    private var row: some View {
        HStack(spacing: 0) {
            ForEach(RideLiveChart.keys.indices, id: \.self) { i in chip(i) }
        }
        .padding(4)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ i: Int) -> some View {
        let chosen = i == choice
        let label = TextCatalog.string(RideLiveChart.labelKeys[i])
        return Button {
            // SegmentedSelector (:155-160): a new choice ticks (C12); the chosen one again does nothing.
            SelectorTick.choose(i, chosen: choice) { i in
                if reduceMotion { select(i) } else { withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.19)) { select(i) } }
            }
        } label: {
            Text(label)
                .font(VoltType.rideChip.font)
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(chosen ? Color.white : VoltPalette.text)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 48)
                .frame(minWidth: 48)
                .background {
                    if chosen {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.accent)
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltSegment)
        .accessibilityLabel(TextCatalog.string("ui_selector_choice", TextCatalog.string("rides_live_chart_title"), label))
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("ride-chart-" + RideLiveChart.keys[i])
    }
}

extension VoltType {
    /// SegmentedSelector's choices: 13 sp bold.
    static let rideChip = VoltTypeSpec(.bold, 13, .subheadline)
}
