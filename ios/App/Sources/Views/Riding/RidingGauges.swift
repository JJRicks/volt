// Riding mode's gauges as Android draws them (RidingScreen.PowerBar, Ring and Segments): the tall power bar with its zero
// line on the big watt number, Halo's ring with its scale ticks, Max tick and Average dot, and Focus's battery segments
// beside the number. The bar and the ring glide to each new reading (GaugeSmoother), tuned to the reading's interval and
// never ahead of the latest one. Every size here is Android's dp as points; each drawing's geometry is a pure function
// the tests pin.

import SwiftUI
import UIKit
import VoltKit

/// The gauges' colours beyond VoltPalette's (Ui.java and PowerBar.lighter).
enum RidingGaugeColors {
    /// Ui.accentDeep.
    static let accentDeep = RidingColors.dynamic(0xA8161C, 0xB81B22)
    /// PowerBar.lighter(ui.accent): red +40, green and blue +70.
    static let accentLight = RidingColors.dynamic(lighter(0xD3252A), lighter(0xE32B2F))
    /// The bar's pill: surface in Dark, raised in Light.
    static let barTrack = RidingColors.dynamic(0xECECE8, 0x1F201E)
    /// An unlit battery segment: raised in Dark, outline in Light.
    static let segmentOff = RidingColors.dynamic(0xDADAD5, 0x2A2B28)

    static func lighter(_ rgb: UInt32) -> UInt32 {
        let r = Swift.min(255, (rgb >> 16 & 255) + 40), g = Swift.min(255, (rgb >> 8 & 255) + 70), b = Swift.min(255, (rgb & 255) + 70)
        return r << 16 | g << 8 | b
    }
}

// MARK: the glide

/// Android's SystemClock.elapsedRealtime for the glide: a monotonic clock in ms, read when a reading arrives and at each
/// frame, as PowerBar.set and onDraw read theirs.
enum GaugeClock {
    static func nowMs() -> Int64 { Int64((ProcessInfo.processInfo.systemUptime * 1000).rounded(.down)) }
}

/// What a gauge glides to, from the snapshot: the reading (nil-free; `present` false for none), its sample's time and the
/// reading's interval. `follows`: power, which can change sign and be corrected in place (GaugeSmoother.follow); else a
/// new sample's time sets a new target.
struct GaugeInput: Equatable {
    var present: Bool
    var value: Double
    var sampleMs: Int64?
    var intervalMs: Int64
    var follows: Bool
}

/// One gauge's GaugeSmoother and the sample it last took (PowerBar.set's powerSampleMs, Ring.show's sampleMs). Feeding the
/// same input again changes nothing, as Android's refresh with an unchanged reading changes nothing, so the view may feed
/// it on every pass. With Reduce Motion on, each reading shows at once (as Android's ChargeBar does with animations off).
final class GaugeGlide {
    let smoother = GaugeSmoother()
    let tolerance: Double
    private var sampleMs: Int64 = -1
    private var last: GaugeInput?

    init(tolerance: Double) { self.tolerance = tolerance }

    func feed(_ input: GaugeInput, now: Int64, reduceMotion: Bool) {
        if input == last { return }
        last = input
        // No reading: the gauge drops to empty at once (PowerBar.set(null), Ring.show's !present).
        if !input.present { smoother.snap(0, now); return }
        if reduceMotion {
            if let s = input.sampleMs { sampleMs = s }
            smoother.snap(input.value, now)
            return
        }
        let interval = Swift.max(1, input.intervalMs)
        if input.follows {
            // A new measurement glides there; the latest one corrected (a 0x79 re-sign) moves it too.
            let fresh = input.sampleMs.map { $0 != sampleMs } ?? false
            if let s = input.sampleMs { sampleMs = s }
            smoother.follow(input.value, interval, fresh, now)
        } else if let s = input.sampleMs, s != sampleMs {
            sampleMs = s
            smoother.setTarget(input.value, interval, now)
        } else if !smoother.started {
            smoother.snap(input.value, now)
        }
    }

    /// The value to draw (0 before the first reading).
    func value(_ now: Int64) -> Double { smoother.started ? smoother.value(now) : 0 }

    /// Nothing left to animate: no reading, or the motion within tolerance (the views' postInvalidateOnAnimation stop).
    func settled(_ now: Int64) -> Bool { !(last?.present ?? false) || smoother.settled(now, tolerance) }
}

/// Draws its content at the glide's value each frame while the glide moves, and stops the frames once it settles.
struct RidingGlide<Content: View>: View {
    let input: GaugeInput
    @ViewBuilder let content: (Double) -> Content
    @State private var glide: GaugeGlide
    /// Bumped once the glide settles, so the frames pause until the next reading.
    @State private var pass = 0

    init(input: GaugeInput, tolerance: Double, @ViewBuilder content: @escaping (Double) -> Content) {
        self.input = input
        self.content = content
        _glide = State(initialValue: GaugeGlide(tolerance: tolerance))
    }

    var body: some View {
        let running = take(GaugeClock.nowMs())
        TimelineView(.animation(minimumInterval: nil, paused: !running)) { _ in frame(running: running) }
    }

    /// Feeds the reading (a repeat changes nothing) and says whether the frames run.
    private func take(_ now: Int64) -> Bool {
        glide.feed(input, now: now, reduceMotion: RidingModel.reduceMotion())
        return pass >= 0 && !glide.settled(now)
    }

    private func frame(running: Bool) -> Content {
        let now = GaugeClock.nowMs()
        if running && glide.settled(now) { DispatchQueue.main.async { pass &+= 1 } }
        return content(glide.value(now))
    }
}

// MARK: the power bar

/// The power readout's number tells the bar where its digits' middle lies (NumberView.baselineY), in RidingBody's space.
struct RidingWattsZeroKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}

extension View {
    /// The watt number reports its zero line (the power readout's number: unit beside, top-aligned).
    func ridingWattsZero(_ shown: RidingShown, maxSize: CGFloat) -> some View {
        background(GeometryReader { g in
            Color.clear.preference(key: RidingWattsZeroKey.self,
                                   value: g.frame(in: .named(RidingPowerBar.space)).minY + RidingPowerBar.digitsMiddle(shown, maxSize: maxSize, box: g.size))
        })
    }
}

/// The power bar beside the frame, its zero line on the big watt number's digits wherever the frame puts the readout
/// (RidingScreen.alignZero, on every layout).
struct RidingBody: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    let short: Bool
    @State private var zero: CGFloat?
    private var s: RidingSnapshot { model.snapshot }

    var body: some View {
        HStack(spacing: 16) {
            if s.powerBarOn {
                RidingPowerBar(watts: s.barWatts, direction: s.barDirection, drawW: s.scaleDrawW, regenW: s.scaleRegenW, peakW: s.barPeakW,
                               sampleMs: s.barSampleMs, intervalMs: s.barIntervalMs, zero: zero)
                    .frame(width: side ? 40 : 44)
            }
            RidingFrameView(model: model, side: side, short: short)
        }
        .coordinateSpace(.named(RidingPowerBar.space))
        .onPreferenceChange(RidingWattsZeroKey.self) { y in
            // setZeroY: a move under half a pixel is no move.
            if let y, let was = zero, Swift.abs(y - was) < 0.25 { return }
            zero = y
        }
    }
}

/// The tall power bar (PowerBar): a pill with scale ticks, its zero line on the big watt number. Draw fills up from it in
/// a red gradient, regen down in green only when the scooter confirmed the direction (0x79), and a reading with an
/// unknown direction in grey. A stale reading leaves an outline at zero. A tick in the text colour marks this ride's
/// highest draw. Each new reading glides in (GaugeSmoother), and a change of sign starts from the zero line.
struct RidingPowerBar: View {
    static let space = "ridingBody"
    let watts: Double?
    let direction: RidingValues.Direction
    let drawW: Double
    let regenW: Double
    var peakW = 0.0
    /// The reading it glides to: its sample's time (nil for none) and interval (PowerBar.set).
    var sampleMs: Int64? = nil
    var intervalMs: Int64 = 1000
    /// The watt number's digits' middle in RidingBody's space (nil before the readout is laid out).
    var zero: CGFloat? = nil

    enum Fill: Equatable { case draw, regen, unknown }
    /// The bar's colour (PowerBar.onDraw): draw in the accent, muted when the direction is unknown; below zero, green
    /// only for regen the scooter confirmed, muted for inferred regen (it keeps its side, not the colour).
    static func fill(watts: Double, direction: RidingValues.Direction) -> Fill {
        if watts >= 0 || !direction.regen { return direction == .UNKNOWN ? .unknown : .draw }
        return direction == .REGEN ? .regen : .unknown
    }

    /// NumberView.baselineY for the readout's number in a box: its baseline (cap + 2 from the top) less half the digits'
    /// height; the box's middle with nothing drawn.
    static func digitsMiddle(_ shown: RidingShown, maxSize: CGFloat, box: CGSize) -> CGFloat {
        guard !shown.main.isEmpty, box.width > 0, box.height > 0 else { return box.height / 2 }
        let size = RidingNumberView.fit(shown, maxSize: maxSize, unitBelow: false, in: box)
        let cap = RidingNumberView.cap(RidingNumberView.fonts(size, unitBelow: false).big)
        return cap + 2 - cap / 2
    }

    /// Everything PowerBar.onDraw draws, in the bar's own points.
    struct Geometry: Equatable {
        var radius: CGFloat
        var zero: CGFloat
        var ticks: [CGRect]
        var fill: CGRect?
        var fillRadius: CGFloat
        var stale: CGRect?
        var zeroLine: CGRect
        var peak: CGRect?
    }
    static let INSET: CGFloat = 3, TICK: CGFloat = 1.5, STALE_HALF: CGFloat = 6, PEAK_HALF: CGFloat = 1.5
    /// The fallback zero line before the readout is laid out (h x .89).
    static let FALLBACK_ZERO: CGFloat = 0.89

    /// - Parameters: zeroY: the zero line in the bar (nil or outside it: the fallback); value: the glide's value now.
    static func geometry(_ size: CGSize, zeroY: CGFloat?, present: Bool, value: Double, direction: RidingValues.Direction,
                         drawW: Double, regenW: Double, peakW: Double) -> Geometry {
        let w = size.width, h = size.height
        let zero: CGFloat = zeroY.map { $0 > 0 && $0 < h ? $0 : h * FALLBACK_ZERO } ?? h * FALLBACK_ZERO
        let radius = w / 2
        // Scale ticks: seven above the zero line, one below it.
        var ticks: [CGRect] = []
        for i in 1..<8 {
            let y = zero - CGFloat(i) * (zero - radius) / 8
            ticks.append(CGRect(x: w * 0.22, y: y - TICK / 2, width: w * 0.56, height: TICK))
        }
        let below = zero + (h - zero) / 2
        ticks.append(CGRect(x: w * 0.22, y: below - TICK / 2, width: w * 0.56, height: TICK))
        var g = Geometry(radius: radius, zero: zero, ticks: ticks, fill: nil, fillRadius: radius - INSET, stale: nil,
                         zeroLine: CGRect(x: 0, y: zero - TICK / 2, width: w, height: TICK), peak: nil)
        if !present {
            g.stale = CGRect(x: INSET, y: zero - STALE_HALF, width: w - 2 * INSET, height: 2 * STALE_HALF)
        } else if value >= 0 || !direction.regen {
            let share = CGFloat(Swift.min(1, Swift.abs(value) / Swift.max(1, drawW)))
            let top = zero - (zero - INSET) * share
            if zero - top > 1 { g.fill = CGRect(x: INSET, y: top, width: w - 2 * INSET, height: zero - top) }
        } else {
            let share = CGFloat(Swift.min(1, -value / Swift.max(1, regenW)))
            let bottom = zero + (h - INSET - zero) * share
            if bottom - zero > 1 { g.fill = CGRect(x: INSET, y: zero, width: w - 2 * INSET, height: bottom - zero) }
        }
        if peakW > 0 {
            let y = zero - (zero - INSET) * CGFloat(Swift.min(1, peakW / Swift.max(1, drawW)))
            g.peak = CGRect(x: -1, y: y - PEAK_HALF, width: w + 2, height: 2 * PEAK_HALF)
        }
        return g
    }

    var body: some View {
        let input = GaugeInput(present: watts != nil, value: watts ?? 0, sampleMs: sampleMs, intervalMs: sampleMs == nil ? 1000 : intervalMs,
                               follows: true)
        GeometryReader { box in
            let top = box.frame(in: .named(RidingPowerBar.space)).minY
            RidingGlide(input: input, tolerance: 1) { value in
                Canvas { ctx, size in draw(ctx, size, value: value, zeroY: zero.map { $0 - top }) }
                    .clipped()
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, value: Double, zeroY: CGFloat?) {
        guard size.width > 0, size.height > 0 else { return }
        let present = watts != nil
        let g = RidingPowerBar.geometry(size, zeroY: zeroY, present: present, value: value, direction: direction, drawW: drawW, regenW: regenW,
                                        peakW: peakW)
        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: g.radius), with: .color(RidingGaugeColors.barTrack))
        for t in g.ticks { ctx.fill(Path(t), with: .color(VoltPalette.outline)) }
        if let stale = g.stale {
            ctx.stroke(Path(roundedRect: stale, cornerRadius: RidingPowerBar.STALE_HALF), with: .color(RidingColors.dim),
                       lineWidth: RidingPowerBar.TICK)
        } else if let fill = g.fill {
            let path = Path(roundedRect: fill, cornerRadius: Swift.max(0, Swift.min(g.fillRadius, fill.width / 2, fill.height / 2)))
            switch RidingPowerBar.fill(watts: value, direction: direction) {
            case .unknown: ctx.fill(path, with: .color(VoltPalette.muted))
            case .regen: ctx.fill(path, with: .color(VoltPalette.ok))
            case .draw:
                ctx.fill(path, with: .linearGradient(Gradient(colors: [RidingGaugeColors.accentDeep, RidingGaugeColors.accentLight]),
                                                     startPoint: CGPoint(x: 0, y: g.zero), endPoint: CGPoint(x: 0, y: RidingPowerBar.INSET)))
            }
        }
        ctx.fill(Path(g.zeroLine), with: .color(VoltPalette.muted))
        if let peak = g.peak {
            ctx.fill(Path(roundedRect: peak, cornerRadius: RidingPowerBar.PEAK_HALF), with: .color(VoltPalette.text))
        }
    }
}

// MARK: Halo's ring

/// Halo's ring (Ring.onDraw): a 270° track from 135°, scale ticks inside it at each sixth, the reading's arc (the accent as
/// a gradient, deep at the bottom, else the tone's colour), this ride's max as a tick across the track and its average as a
/// dot on it, both in the text colour so they hold in Light. The stroke is .065 of the ring's size. The arc glides to each
/// reading (GaugeSmoother): regen power is followed as a negative share, so a change of sign restarts from empty.
struct RidingRing: View {
    let share: Float
    var maxShare: Float = -1
    var averageShare: Float = -1
    var color: Color = VoltPalette.accent
    /// The accent's gradient (Ring.onDraw: colour == ui.accent).
    var gradient = false
    var input: GaugeInput? = nil

    struct Line: Equatable { var from: CGPoint; var to: CGPoint }
    struct Geometry: Equatable {
        var center: CGPoint
        var radius: CGFloat
        var stroke: CGFloat
        var ticks: [Line]
        var maxTick: Line?
        var averageDot: CGRect?
    }
    static let TICK_WIDTH: CGFloat = 2, MAX_WIDTH: CGFloat = 3

    static func point(_ center: CGPoint, _ degrees: Double, _ r: CGFloat) -> CGPoint {
        let a = degrees * .pi / 180
        return CGPoint(x: center.x + CGFloat(cos(a)) * r, y: center.y + CGFloat(sin(a)) * r)
    }

    static func geometry(_ size: CGSize, maxShare: Float, averageShare: Float) -> Geometry {
        let s = Swift.min(size.width, size.height)
        let stroke = s * 0.065
        let center = CGPoint(x: size.width / 2, y: (size.height - s) / 2 + s / 2)
        let radius = s / 2 - stroke
        var ticks: [Line] = []
        let start = Double(RidingFrames.RING_START_DEG), sweep = Double(RidingFrames.RING_SWEEP_DEG)
        for i in 0...6 {
            let a = start + sweep * Double(i) / 6
            let r1 = radius - stroke * 1.25, r2 = r1 - stroke * 0.55
            ticks.append(Line(from: point(center, a, r1), to: point(center, a, r2)))
        }
        var g = Geometry(center: center, radius: radius, stroke: stroke, ticks: ticks, maxTick: nil, averageDot: nil)
        if maxShare >= 0 {
            let a = Double(RidingFrames.ringAngle(maxShare))
            g.maxTick = Line(from: point(center, a, radius + stroke * 0.85), to: point(center, a, radius - stroke * 0.85))
        }
        if averageShare >= 0 {
            let c = point(center, Double(RidingFrames.ringAngle(averageShare)), radius)
            let r = stroke * 0.2
            g.averageDot = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        }
        return g
    }

    var body: some View {
        RidingGlide(input: input ?? GaugeInput(present: share > 0, value: Double(share), sampleMs: nil, intervalMs: 1000, follows: false),
                    tolerance: 0.002) { value in
            Canvas { ctx, size in draw(ctx, size, value: value) }
        }
        .accessibilityHidden(true)
    }

    private func arc(_ g: Geometry, to degrees: Double) -> Path {
        var p = Path()
        p.addArc(center: g.center, radius: g.radius, startAngle: .degrees(Double(RidingFrames.RING_START_DEG)), endAngle: .degrees(degrees),
                 clockwise: false)
        return p
    }

    private func draw(_ ctx: GraphicsContext, _ size: CGSize, value: Double) {
        guard Swift.min(size.width, size.height) > 0 else { return }
        let g = RidingRing.geometry(size, maxShare: maxShare, averageShare: averageShare)
        let full = Double(RidingFrames.RING_START_DEG + RidingFrames.RING_SWEEP_DEG)
        let round = StrokeStyle(lineWidth: g.stroke, lineCap: .round)
        ctx.stroke(arc(g, to: full), with: .color(RidingColors.card), style: round)
        for t in g.ticks {
            var p = Path(); p.move(to: t.from); p.addLine(to: t.to)
            ctx.stroke(p, with: .color(VoltPalette.outline), style: StrokeStyle(lineWidth: RidingRing.TICK_WIDTH, lineCap: .round))
        }
        let present = input?.present ?? (share > 0)
        let shown = present ? Swift.min(1, Swift.abs(value)) : 0
        if present && shown > 0.002 {
            let end = Double(RidingFrames.RING_START_DEG) + Double(RidingFrames.RING_SWEEP_DEG) * shown
            if gradient {
                ctx.stroke(arc(g, to: end), with: .linearGradient(Gradient(colors: [RidingGaugeColors.accentDeep, VoltPalette.accent]),
                                                                  startPoint: CGPoint(x: 0, y: g.center.y + g.radius),
                                                                  endPoint: CGPoint(x: 0, y: g.center.y - g.radius)), style: round)
            } else {
                ctx.stroke(arc(g, to: end), with: .color(color), style: round)
            }
        }
        if let t = g.maxTick {
            var p = Path(); p.move(to: t.from); p.addLine(to: t.to)
            ctx.stroke(p, with: .color(VoltPalette.text), style: StrokeStyle(lineWidth: RidingRing.MAX_WIDTH, lineCap: .round))
        }
        if let dot = g.averageDot { ctx.fill(Path(ellipseIn: dot), with: .color(VoltPalette.text)) }
    }
}

// MARK: Focus's battery segments

/// A battery reading with its segments beside the number (Cell.addBeside): the name above, then the number (weight 1) and,
/// 14 pt after it, the segments (weight 1.15, 34 pt tall, centred on the line), shown only while the number keeps 60 pt
/// (RidingFocus.gaugeFits, BESIDE).
struct RidingBesideCell: View {
    let shown: RidingShown
    let maxSize: CGFloat
    /// The highlight's growth into spare room (Cell.grows: RidingHighlightSize); nil for the battery row.
    var grow: RidingGrow? = nil
    @Environment(\.ridingLearning) private var learningHook

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            RidingLadder(rungs: shown.rungs, size: RidingMetrics.labelSize, color: VoltPalette.muted, icon: shown.icon,
                         cue: shown.inferredWatts != nil, learning: shown.learning)
            GeometryReader { g in
                let fits = RidingBesideCell.fits(shown, maxSize: maxSize, line: g.size)
                let number = fits ? RidingBesideCell.numberWidth(g.size.width) : g.size.width
                HStack(spacing: 0) {
                    RidingNumber(shown: shown, maxSize: maxSize, grow: grow).frame(width: number, height: g.size.height)
                    if fits {
                        RidingSegments(shown: shown)
                            .frame(width: Swift.max(0, g.size.width - number - CGFloat(RidingFocus.BESIDE_GAP_DP)),
                                   height: CGFloat(RidingFocus.SEGMENTS_HEIGHT_DP))
                            .padding(.leading, CGFloat(RidingFocus.BESIDE_GAP_DP))
                    }
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown.spokenReading)
        .ridingLearningTap(shown, hook: learningHook)
    }

    /// The number's share of the line beside the segments: (width - 14) / (1 + 1.15).
    static func numberWidth(_ line: CGFloat) -> CGFloat {
        Swift.max(0, (line - CGFloat(RidingFocus.BESIDE_GAP_DP)) / (1 + CGFloat(RidingFocus.SEGMENTS_WEIGHT)))
    }

    /// NumberView.referenceEms: "88%" (Fmt.percent of 88, never the value on show) at size 100: its width and its height
    /// per point of size, the unit beside, or under it (its width counted alone, its cap height 1.9 times below).
    static func referenceEms(unitBelow: Bool = false) -> (width: Float, height: Float) {
        let f = RidingNumberView.fonts(100, unitBelow: unitBelow)
        let full = TextCatalog.string("fmt_percent", "88")
        let at = full.range(of: "88")
        let prefix = at.map { String(full[..<$0.lowerBound]) } ?? ""
        let suffix = at.map { String(full[$0.upperBound...]) } ?? ""
        let unit = RidingNumberView.width(suffix, f.small)
        var width = RidingNumberView.width(prefix, f.small) + RidingNumberView.width("88", f.big) + (unitBelow ? 0 : unit)
        var height = RidingNumberView.cap(f.big)
        if unitBelow {
            width = Swift.max(width, unit)
            height += RidingNumberView.cap(f.small) * 1.9
        }
        return (Float(width / 100), Float(height / 100))
    }

    /// Cell.onMeasure's rule for the segments beside: the line's size against the number's 60 pt floor.
    static func fits(_ shown: RidingShown, maxSize: CGFloat, line: CGSize) -> Bool {
        let ems = referenceEms()
        return RidingFocus.gaugeFits(.BESIDE, boxWidth: Float(line.width), boxHeight: Float(line.height), maxDp: Float(maxSize),
                                     widthEm: ems.width, heightEm: ems.height)
    }
}

/// The battery's ten segments, coloured by its band (Segments.onDraw): 5 pt apart, corners min(6, each / 2), unlit ones in
/// raised (Dark) or outline (Light).
struct RidingSegments: View {
    let shown: RidingShown
    static let GAP: CGFloat = 5

    /// The lit colour (Segments.set, Meter's bandColor): the band's (red, amber, else ok), dim while stale.
    static func color(_ shown: RidingShown) -> Color {
        RidingColors.tone(shown.tone == .dim ? .dim : shown.tone == .text ? .ok : shown.tone)
    }

    /// Each segment's rect and corner radius for a width and height; none when there's no room.
    static func layout(_ size: CGSize) -> (rects: [CGRect], radius: CGFloat) {
        let n = CGFloat(RidingFocus.SEGMENTS)
        let each = (size.width - GAP * (n - 1)) / n
        guard each > 0 else { return ([], 0) }
        let rects = (0..<RidingFocus.SEGMENTS).map { CGRect(x: CGFloat($0) * (each + GAP), y: 0, width: each, height: size.height) }
        return (rects, Swift.min(6, each / 2))
    }

    var body: some View {
        let lit = shown.percent.isNaN ? 0 : RidingFocus.segments(shown.percent)
        let on = RidingSegments.color(shown)
        Canvas { ctx, size in
            let l = RidingSegments.layout(size)
            for (i, r) in l.rects.enumerated() {
                ctx.fill(Path(roundedRect: r, cornerRadius: l.radius), with: .color(i < lit ? on : RidingGaugeColors.segmentOff))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The highlight's growth (Cell.grows, NumberView.growWith): its number may grow past its designed size into room its spot
/// has spare, to the size at which the widest of `samples` fits (RidingHighlightSize.px), never past the big number's
/// largest size (`cap`) nor 1.3 times its own. The samples are the reading's widest values, never the value on show.
struct RidingGrow: Equatable {
    var samples: [RidingShown]
    var cap: CGFloat
}

/// Cell.fitGauge for a spot a battery was moved to, under the number (RidingFocus.gaugeFor: the segments as an 18 pt strip
/// under the big number, a meter of 8 pt under the bottom row's tiles and the range): 6 pt under the number, only while
/// the number keeps 90% of its size beside it (RidingFocus.gaugeFits on "88%"); otherwise the number has the room alone.
struct RidingGaugedNumber: View {
    let shown: RidingShown
    let maxSize: CGFloat
    let gauge: RidingFocus.Gauge
    var unitBelow = false
    var centered = false
    var grow: RidingGrow? = nil

    var body: some View {
        GeometryReader { g in
            let fits = RidingGaugedNumber.fits(gauge, maxSize: maxSize, unitBelow: unitBelow, box: g.size)
            let below = CGFloat(RidingFocus.belowDp(gauge))
            VStack(alignment: .leading, spacing: 0) {
                RidingNumber(shown: shown, maxSize: maxSize, unitBelow: unitBelow, centered: centered, grow: grow)
                    .frame(width: g.size.width, height: fits ? Swift.max(0, g.size.height - below) : g.size.height)
                if fits {
                    bar.frame(width: g.size.width, height: below - CGFloat(RidingFocus.BELOW_GAP_DP))
                        .padding(.top, CGFloat(RidingFocus.BELOW_GAP_DP))
                }
            }
        }
    }

    @ViewBuilder private var bar: some View {
        if gauge == .STRIP_BELOW { RidingSegments(shown: shown) } else { RidingMeter(shown: shown) }
    }

    /// Cell.onMeasure for a gauge under the number: the number's box with the gauge's room in it, against the number's
    /// size there alone.
    static func fits(_ gauge: RidingFocus.Gauge, maxSize: CGFloat, unitBelow: Bool, box: CGSize) -> Bool {
        let ems = RidingBesideCell.referenceEms(unitBelow: unitBelow)
        return RidingFocus.gaugeFits(gauge, boxWidth: Float(box.width), boxHeight: Float(box.height), maxDp: Float(maxSize),
                                     widthEm: ems.width, heightEm: ems.height)
    }
}

