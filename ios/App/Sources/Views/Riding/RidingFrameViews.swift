// The three frames (RidingScreen.focus, halo, trace) and their cells, chips, ring and chart, drawn from the snapshot.

import SwiftUI
import VoltKit

struct RidingFrameView: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    private var s: RidingSnapshot { model.snapshot }

    var body: some View {
        switch s.frame {
        case RidingLayout.HALO: RidingHalo(model: model, side: side)
        case RidingLayout.TRACE: RidingTrace(model: model, side: side)
        default: RidingFocusFrame(model: model, side: side)
        }
    }
}

/// A reading's cell: its name on the ladder above, the number filling the box below (Android's Cell).
struct RidingCell: View {
    let shown: RidingShown?
    /// The largest number size, points (Android's maxSp).
    let maxSize: CGFloat
    var showLabel = true
    var centered = false
    var below: String? = nil

    var body: some View {
        let s = shown ?? RidingShown()
        VStack(alignment: centered ? .center : .leading, spacing: 2) {
            if showLabel {
                RidingLadder(rungs: s.rungs + (s.icon.map { _ in [] } ?? []), size: RidingMetrics.labelSize, color: VoltPalette.muted)
            }
            RidingNumber(shown: s, maxSize: maxSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: centered ? .center : .leading)
            if let below {
                Text(below).font(Saira.font(.regular, RidingMetrics.labelSize, relativeTo: .body)).foregroundStyle(RidingColors.dim)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.spokenReading)
    }
}

/// The number large, the text before and after it small and muted (Android's NumberView): fills its box up to maxSize.
struct RidingNumber: View {
    let shown: RidingShown
    let maxSize: CGFloat
    var body: some View {
        let main = Text(shown.main + shown.fraction)
            .font(Saira.font(.bold, maxSize, relativeTo: .largeTitle))
            .foregroundColor(RidingColors.tone(shown.tone))
        let unit = Text(shown.suffix)
            .font(Saira.font(.medium, max(14, maxSize * 0.3), relativeTo: .title))
            .foregroundColor(RidingColors.tone(shown.unitTone))
        let prefix = Text(shown.prefix)
            .font(Saira.font(.medium, max(14, maxSize * 0.3), relativeTo: .title))
            .foregroundColor(RidingColors.tone(shown.unitTone))
        (prefix + main + unit)
            .lineLimit(1)
            .minimumScaleFactor(0.2)
            .monospacedDigit()
    }
}

/// Lock and Record over the power readout while stopped (StoppedControls), each 56 pt.
struct RidingStoppedOver<Content: View>: View {
    @ObservedObject var model: RidingModel
    @ViewBuilder let content: () -> Content
    private var s: RidingSnapshot { model.snapshot }

    var body: some View {
        ZStack {
            content().opacity(s.stoppedShown ? 0 : 1)
            if s.stoppedShown {
                HStack(spacing: 16) {
                    RidingRecordDisc(model: model)
                }
                .opacity(Double(s.chromeAlpha))
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(RidingModel.reduceMotion() ? nil : .easeInOut(duration: 0.25), value: s.stoppedShown)
    }
}

/// Home's record disc: the ring and dot to start, the rounded square to stop.
struct RidingRecordDisc: View {
    @ObservedObject var model: RidingModel
    private var s: RidingSnapshot { model.snapshot }
    var body: some View {
        Button { model.recordTap() } label: {
            ZStack {
                Circle().fill(s.recordEnabled ? VoltPalette.accent : VoltPalette.raised)
                if s.recording {
                    RoundedRectangle(cornerRadius: 4).fill(s.recordEnabled ? Color.white : RidingColors.dim).frame(width: 20, height: 20)
                } else {
                    Circle().stroke(s.recordEnabled ? Color.white : RidingColors.dim, lineWidth: 2.5).frame(width: 24, height: 24)
                    Circle().fill(s.recordEnabled ? Color.white : RidingColors.dim).frame(width: 12, height: 12)
                }
            }
            .frame(width: RidingMetrics.touch, height: RidingMetrics.touch)
        }
        .buttonStyle(.plain)
        .disabled(!s.recordEnabled)
        .accessibilityLabel(s.recordSpoken)
    }
}

/// The power readout: watts with its caption.
struct RidingPowerReadout: View {
    let snapshot: RidingSnapshot
    var maxSize: CGFloat = 64
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            RidingNumber(shown: snapshot.power, maxSize: maxSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            RidingLadder(rungs: [snapshot.powerCaption], size: RidingMetrics.labelSize, color: VoltPalette.muted)
                .opacity(Double(snapshot.chromeAlpha))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.power.spokenReading)
    }
}

struct RidingDivider: View {
    var body: some View { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.vertical, 4) }
}

// MARK: Focus

struct RidingFocusFrame: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    private var s: RidingSnapshot { model.snapshot }
    private var large: Bool { typeSize >= .xxxLarge }

    private func shown(_ spot: String) -> RidingShown? { s.spots[spot].flatMap { s.readings[$0] } }

    var body: some View {
        if side {
            HStack(spacing: 24) {
                VStack(spacing: 0) {
                    head.layoutPriority(2.3)
                    RidingDivider()
                    RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.layoutPriority(1)
                }
                VStack(spacing: 0) {
                    RidingCell(shown: shown("highlight"), maxSize: 84)
                    RidingDivider()
                    RidingCell(shown: shown(RidingFocus.BATTERY_ROW), maxSize: 84)
                    RidingDivider()
                    bottomRow
                }
            }
        } else {
            VStack(spacing: 0) {
                head.frame(maxHeight: .infinity).layoutPriority(3.4)
                RidingDivider()
                RidingCell(shown: shown("highlight"), maxSize: 84).frame(maxHeight: .infinity).layoutPriority(1.5)
                RidingDivider()
                batteryRow.frame(maxHeight: .infinity).layoutPriority(1.35)
                RidingDivider()
                bottomRow.frame(maxHeight: .infinity).layoutPriority(1.25)
                RidingDivider()
                RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.frame(maxHeight: .infinity).layoutPriority(1.3)
            }
        }
    }

    private var head: some View {
        VStack(spacing: 0) {
            RidingCell(shown: shown("big"), maxSize: 200, below: s.speedLast)
            RidingChipRow(model: model, spots: RidingFrames.FOCUS_CHIPS)
        }
    }

    private var batteryRow: some View {
        HStack(spacing: 14) {
            RidingCell(shown: shown(RidingFocus.BATTERY_ROW), maxSize: 84)
            if let b = shown(RidingFocus.BATTERY_ROW), b.content == RidingLayout.BATTERY { RidingSegments(shown: b) }
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 14) {
            ForEach(RidingFocus.bottomRow(largeText: large), id: \.self) { spot in
                RidingCell(shown: shown(spot), maxSize: 60)
            }
        }
    }
}

extension RidingShown {
    /// Which content this is (from its first rung), for the battery's segments.
    var content: String? { percent.isNaN ? nil : RidingLayout.BATTERY }
}

/// The battery's ten segments, coloured by its band (Android's Segments).
struct RidingSegments: View {
    let shown: RidingShown
    var body: some View {
        let lit = shown.percent.isNaN ? 0 : RidingFocus.segments(shown.percent)
        HStack(spacing: 3) {
            ForEach(0..<RidingFocus.SEGMENTS, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i < lit ? RidingColors.tone(shown.tone == .dim ? .dim : shown.tone == .text ? .ok : shown.tone) : VoltPalette.track)
            }
        }
        .frame(height: CGFloat(RidingFocus.SEGMENTS_HEIGHT_DP))
        .frame(maxWidth: 220)
        .accessibilityHidden(true)
    }
}

// MARK: Halo

struct RidingHalo: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    private var s: RidingSnapshot { model.snapshot }
    private func shown(_ spot: String) -> RidingShown? { s.spots[spot].flatMap { s.readings[$0] } }

    var body: some View {
        if side {
            HStack(spacing: 16) {
                RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }
                ring
                VStack(spacing: 10) {
                    RidingCell(shown: shown("highlight"), maxSize: 96)
                    tiles
                    if s.chipsOn { RidingChipRow(model: model, spots: RidingFrames.HALO_CHIPS) }
                }
            }
        } else {
            VStack(spacing: 8) {
                ring.frame(maxHeight: .infinity).layoutPriority(3.3)
                RidingCell(shown: shown("highlight"), maxSize: 76).frame(maxHeight: .infinity).layoutPriority(1.25)
                tiles.frame(maxHeight: .infinity).layoutPriority(1.25)
                RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.frame(maxHeight: .infinity).layoutPriority(1.05)
                if s.chipsOn { RidingChipRow(model: model, spots: RidingFrames.HALO_CHIPS) }
            }
        }
    }

    private var ring: some View {
        ZStack {
            RidingRing(share: s.ringShare)
            RidingCell(shown: shown("big"), maxSize: 150, showLabel: false, centered: true, below: s.speedLast)
                .padding(40)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private var tiles: some View {
        HStack(spacing: 14) {
            ForEach(RidingFrames.TILES, id: \.self) { spot in RidingCell(shown: shown(spot), maxSize: 56) }
        }
    }
}

/// Halo's ring: a 270° track from 135°, filled to the speed's share of the ring's top (RidingFrames.ringAngle).
struct RidingRing: View {
    let share: Float
    var body: some View {
        let start = Double(RidingFrames.RING_START_DEG), end = Double(RidingFrames.ringAngle(share))
        let full = Double(RidingFrames.RING_START_DEG + RidingFrames.RING_SWEEP_DEG)
        ZStack {
            RidingArc(from: start, to: full).stroke(VoltPalette.track, style: StrokeStyle(lineWidth: 14, lineCap: .round))
            RidingArc(from: start, to: end).stroke(VoltPalette.accent, style: StrokeStyle(lineWidth: 14, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}

struct RidingArc: Shape {
    let from: Double, to: Double
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) / 2 - 8
        p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: r, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
        return p
    }
}

// MARK: Trace

struct RidingTrace: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    private var s: RidingSnapshot { model.snapshot }
    private func shown(_ spot: String) -> RidingShown? { s.spots[spot].flatMap { s.readings[$0] } }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                RidingCell(shown: shown("big"), maxSize: 150, below: s.speedLast)
                if s.chipsOn { RidingChipColumn(model: model, spots: RidingFrames.TRACE_COLUMN) }
            }
            .frame(maxHeight: .infinity).layoutPriority(2)
            RidingChart(snapshot: s, content: s.spots["trace"] ?? RidingLayout.TRACE_SPEED_POWER)
                .frame(maxHeight: .infinity).layoutPriority(2)
            HStack(spacing: 14) {
                ForEach(RidingFrames.TILES, id: \.self) { spot in RidingCell(shown: shown(spot), maxSize: 52) }
            }
            .frame(maxHeight: .infinity).layoutPriority(1)
            RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.frame(maxHeight: .infinity).layoutPriority(1)
        }
    }
}

/// Trace's chart: the last minute of speed and power, each unbroken run drawn as a line, a gap left as a gap.
struct RidingChart: View {
    let snapshot: RidingSnapshot
    let content: String
    var body: some View {
        Canvas { context, size in
            let now = snapshot.nowMs
            func runs(_ points: [RidingValues.TracePoint], y: (RidingValues.TracePoint) -> Float, color: Color) {
                for run in RidingFrames.runs(points) {
                    var path = Path()
                    for (i, p) in run.enumerated() {
                        let pt = CGPoint(x: CGFloat(RidingFrames.x(p.t, now)) * size.width, y: CGFloat(y(p)) * size.height)
                        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    if run.count == 1, let p = run.first {
                        let c = CGPoint(x: CGFloat(RidingFrames.x(p.t, now)) * size.width, y: CGFloat(y(p)) * size.height)
                        context.fill(Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)), with: .color(color))
                    } else {
                        context.stroke(path, with: .color(color), lineWidth: 3)
                    }
                }
            }
            let zero = CGFloat(RidingFrames.TRACE_ZERO) * size.height
            context.fill(Path(CGRect(x: 0, y: zero, width: size.width, height: 1)), with: .color(VoltPalette.outline))
            if content != RidingLayout.TRACE_SPEED {
                let scale = RidingValues.PowerScale(drawW: snapshot.scaleDrawW, regenW: snapshot.scaleRegenW)
                runs(snapshot.powerTrace, y: { RidingFrames.powerY($0.value, scale) }, color: VoltPalette.accent)
            }
            if content != RidingLayout.TRACE_POWER {
                let units = UnitPreferences.units()
                runs(snapshot.speedTrace, y: { RidingFrames.speedY($0.value, snapshot.ringTop, units) }, color: VoltPalette.text)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(VoltPalette.surface))
        .accessibilityHidden(true)
    }
}
