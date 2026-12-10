// Clean Home's recording moment, the Ride clock (RecordingView.java): top to bottom, the dot (pulsing gently while it
// records with a good link) and "Recording" with "Started 9:24 AM" at the right; the recording's time in large figures;
// this ride's speed so far on a rounded panel; Trip, Battery and the estimated range between hairlines; and a full-width
// Open riding mode button. RecordingFit.layout shares the top area's fixed height between them, so the Lock bar never
// moves. Sizes are Android's dp as points, the text at Android's sp times the text scale TopArea takes.

import SwiftUI
import UIKit
import VoltKit

/// The moment's measured parts: Saira's widths at a size, for the ladders and the readings row (Android measures its
/// paints the same way).
enum RecordingMeasure {
    static func font(_ weight: Saira.Weight, _ size: CGFloat, mono: Bool = false) -> UIFont {
        let base = UIFont(name: weight.rawValue, size: size) ?? .systemFont(ofSize: size)
        guard mono else { return base }
        let features: [[UIFontDescriptor.FeatureKey: Int]] = [[.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]]
        return UIFont(descriptor: base.fontDescriptor.addingAttributes([.featureSettings: features]), size: size)
    }

    static func width(_ text: String, _ weight: Saira.Weight, _ size: CGFloat, mono: Bool = false) -> Float {
        Float(ceil((text as NSString).size(withAttributes: [.font: font(weight, size, mono: mono)]).width))
    }

    /// A value's pieces: its numbers at the value's size, each unit (with the space before it) at UNIT_RATIO of it.
    static func pieces(_ value: RideFormatted) -> [(text: String, unit: Bool)] {
        let units = Array(value.text.utf16)
        var marks = [Bool](repeating: false, count: units.count)
        var i = 0
        while i + 1 < value.unitRanges.count {
            var from = max(0, min(units.count, value.unitRanges[i]))
            let to = max(from, min(units.count, value.unitRanges[i + 1]))
            while from > 0, let c = Unicode.Scalar(units[from - 1]), CharacterSet.whitespaces.contains(c) { from -= 1 }
            for k in from..<to { marks[k] = true }
            i += 2
        }
        var out: [(String, Bool)] = []
        guard !units.isEmpty else { return out }
        var start = 0
        for k in 1...units.count where k == units.count || marks[k] != marks[start] {
            out.append((String(utf16CodeUnits: Array(units[start..<k]), count: k - start), marks[start]))
            start = k
        }
        return out
    }

    /// RecordingView.Stats.widthAt: the value's width at `size` (+2, as Android's).
    static func valueWidth(_ value: RideFormatted?, _ size: CGFloat) -> Float {
        guard let value else { return width(RecordingFit.DASH, .bold, size) + 2 }
        var total: Float = 0
        for p in pieces(value) {
            total += p.unit ? width(p.text, .semibold, size * CGFloat(RecordingFit.UNIT_RATIO)) : width(p.text, .bold, size)
        }
        return total + 2
    }
}

/// One reading of the row: its value (nil: a muted dash), its short rung (both units: the first alone) and whether live.
struct RecordingReading {
    var value: RideFormatted?
    var shorter: RideFormatted?
    var live: Bool
}

/// The moment itself, for an area `area` high and `width` wide at `textScale`.
struct RecordingMomentBody: View {
    let ride: RideStore.Summary
    let area: CGFloat
    let width: CGFloat
    let textScale: Float
    let nowWall: Int64
    /// The link's problem or the paused words, full and short (nil while it records fine).
    let problem: String?
    let problemShort: String?
    let started: String
    let look: RecordingPill.Look
    let readings: [RecordingReading]
    let names: [[String]]
    let speedNow: String?
    let trace: RecordingFit.Trace?
    let spoken: String
    let openRide: () -> Void
    let openRiding: () -> Void
    /// When the shown ride stopped (wall ms), while Home holds it for the hand-off to Just back; -1 while it records.
    var stopWall: Int64 = -1
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var s: CGFloat { CGFloat(textScale.isFinite && textScale > 0 ? textScale : 1) }
    private func sp(_ v: Float) -> CGFloat { CGFloat(v) * s }

    var body: some View {
        let l = RecordingFit.layout(Int(area.rounded(.down)), Float(width), textScale)
        let spread = CGFloat(l.spread)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                head.frame(height: CGFloat(l.head))
                clock(l).frame(width: width, height: CGFloat(l.clock), alignment: .leading)
                    .padding(.top, CGFloat(l.gap) + spread)
                if l.ribbon > 0 {
                    RecordingRibbon(trace: trace, name: names[3], speedNow: speedNow, scale: s, panel: panel)
                        .frame(width: width, height: CGFloat(l.ribbon))
                        .padding(.top, CGFloat(l.ribbonGap) + spread)
                }
                if l.stats > 0 {
                    RecordingStats(readings: readings, names: Array(names.prefix(3)), scale: s, width: width,
                                   hairline: scheme == .dark ? VoltPalette.raised : VoltPalette.outline)
                        .frame(width: width, height: CGFloat(l.stats), alignment: .top)
                        .padding(.top, CGFloat(l.statsGap) + spread)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openRide() }
            .accessibilityIdentifier("home-recording")
            button.frame(width: width, height: CGFloat(l.button))
                .padding(.top, CGFloat(l.gap) + spread)
            Color.clear.frame(height: CGFloat(max(0, l.bottom)))
        }
        .frame(width: width, alignment: .topLeading)
        .contentShape(Rectangle())
        // RecordingView.java:102 (C06): Android's press ripple over the card while the finger is down, as Just back's.
        .voltPressArea(shape: .rounded(JustBackBody.pressRadius)) { _ in openRide() }
    }

    private var panel: Color { scheme == .dark ? VoltPalette.surface : VoltPalette.raised }

    // MARK: The head row

    private var head: some View {
        let label = look == .SAVED ? L.rideSaved : L.rideRecordingState
        let labelWidth = RecordingMeasure.width(label, .semibold, sp(RecordingFit.HEAD_SP))
        let recording: Float = Float(RecordingFit.DOT_DP + 8) + labelWidth
        let gap: Float = 12, room = Float(width)
        var withLabel = true
        var side: String? = nil
        var orange = false
        if let problem, let problemShort, look != .SAVED {
            let words = { (t: String) in RecordingMeasure.width(t, .regular, sp(RecordingFit.STARTED_SP)) + 2 }
            let step = RecordingFit.headLadder(dot: Float(RecordingFit.DOT_DP), label: recording - Float(RecordingFit.DOT_DP), gap: gap,
                                               full: words(problem), shorter: words(problemShort), width: room)
            withLabel = step < 2
            side = step == 0 || step == 2 ? problem : problemShort
            orange = true
        } else if RecordingFit.startedFits(recording, RecordingMeasure.width(started, .regular, sp(RecordingFit.STARTED_SP)), gap, room) {
            side = started
        }
        return HStack(spacing: 0) {
            RecordingDot(look: look, pulses: RecordingPill.pulses(look, motionEnabled: !reduceMotion))
            if withLabel {
                Text(label).font(Saira.fixed(.semibold, sp(RecordingFit.HEAD_SP))).foregroundStyle(VoltPalette.accentText)
                    .lineLimit(1).fixedSize().padding(.leading, 8)
            }
            Spacer(minLength: CGFloat(gap))
            if let side {
                Text(side).font(Saira.fixed(.regular, sp(RecordingFit.STARTED_SP)))
                    .foregroundStyle(orange ? RideColors.orange : VoltPalette.muted).lineLimit(1).truncationMode(.tail)
            }
        }
        .frame(width: width)
    }

    // MARK: The time

    private func clock(_ l: RecordingFit.Layout) -> some View {
        let text = RideFormat.clock(RecordingFit.shownElapsedMs(ride, stopWallMs: look == .SAVED ? stopWall : -1, wallNowMs: nowWall))
        let top = l.clockSize
        let wide = RecordingMeasure.width(text, .bold, CGFloat(top), mono: true)
        let size = RecordingFit.clockFit(top, min(top, RecordingFit.CLOCK_FLOOR_SP), wide, Float(width))
        return Text(text)
            .font(Saira.fixed(.bold, CGFloat(size)))
            .monospacedDigit()
            .tracking(-1.5 * CGFloat(size) / CGFloat(RecordingFit.CLOCK_SP))
            .foregroundStyle(VoltPalette.text)
            .lineLimit(1)
            .fixedSize()
    }

    // MARK: Open riding mode

    private var button: some View {
        let words = L.rideOpenRiding
        let wordsWidth = RecordingMeasure.width(words, .semibold, sp(RecordingFit.BUTTON_SP))
        let parts = RecordingFit.buttonParts(words: wordsWidth, room: Float(width) - 32, icon: 20, gap: 10, chevron: 18)
        // Its words on a long press (RecordingView's button: setTooltipText; parity A19).
        return TooltipButton(tooltip: words, action: openRiding) {
            HStack(spacing: 0) {
                if parts >= 1 { VoltLineIcon(key: "speed", size: 20).foregroundStyle(VoltPalette.accentText).padding(.trailing, 10) }
                Text(words).font(Saira.fixed(.semibold, sp(RecordingFit.BUTTON_SP))).foregroundStyle(VoltPalette.text)
                    .lineLimit(1).truncationMode(.tail)
                if parts == 2 { VoltLineIcon(key: "chevron", size: 18).foregroundStyle(VoltPalette.accentText).padding(.leading, 10) }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minHeight: 48)
            .background(Capsule().fill(VoltPalette.raised))
            .contentShape(Capsule())
        }
        .buttonStyle(.voltPill)
        .accessibilityLabel(words)
        .accessibilityIdentifier("home-recording-riding")
    }
}

/// The head row's dot, as riding mode's REC pill draws it: solid, pulsing gently (full to 30% and back over 1.6 s,
/// easing in and out) while it records with a good link and Reduce Motion is off; a hollow, still ring with a problem.
struct RecordingDot: View {
    let look: RecordingPill.Look
    let pulses: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !pulses)) { context in
            mark.opacity(pulses ? RecordingDot.alpha(context.date.timeIntervalSinceReferenceDate) : 1)
        }
        .frame(width: CGFloat(RecordingFit.DOT_DP), height: CGFloat(RecordingFit.DOT_DP))
    }

    @ViewBuilder private var mark: some View {
        if look == .RECORDING_PROBLEM {
            Circle().strokeBorder(VoltPalette.accent, lineWidth: 2)
        } else {
            Circle().fill(VoltPalette.accent)
        }
    }

    /// The pulse's alpha at a time (s): 1 → 0.3 over 0.8 s, easing in and out, then back (Android's ValueAnimator,
    /// AccelerateDecelerateInterpolator, REVERSE).
    static func alpha(_ seconds: Double) -> Double {
        let phase = seconds.truncatingRemainder(dividingBy: 1.6) / 0.8
        let t = phase <= 1 ? phase : 2 - phase
        let eased = (cos((t + 1) * .pi) / 2) + 0.5
        return 1 - 0.7 * eased
    }
}

/// The readings: three columns 8 apart, a 1 pt hairline at the start of the second and third with 12 before their words;
/// each a label (13, muted, its short rung where the full one is too wide) over a value (20 bold, its unit smaller and
/// muted), equal thirds where the values fit them, else wider where needed and smaller together (RecordingFit.row), else
/// the first unit alone.
struct RecordingStats: View {
    let readings: [RecordingReading]
    let names: [[String]]
    let scale: CGFloat
    let width: CGFloat
    let hairline: Color

    var body: some View {
        let top = CGFloat(RecordingFit.VALUE_SP) * scale
        let floor = min(top, 12 * scale)
        let labelSize = CGFloat(RecordingFit.LABEL_SP) * scale
        let labelMin: [Float] = names.map { rungs in rungs.map { RecordingMeasure.width($0, .regular, labelSize) }.min() ?? 0 }
        let pads: [Float] = [0, 13, 13]
        let room = Float(width) - 16
        let full: [Float] = readings.map { RecordingMeasure.valueWidth($0.value, top) }
        let short: [Float] = readings.map { RecordingMeasure.valueWidth($0.shorter ?? $0.value, top) }
        var fit = RecordingFit.row(labels: labelMin, values: full, pads: pads, room: room, top: Float(top), floor: Float(floor))
        let primary = fit == nil
        if primary { fit = RecordingFit.row(labels: labelMin, values: short, pads: pads, room: room, top: Float(top), floor: Float(floor)) }
        let row = fit ?? [Float(floor), room / 3, room / 3, room / 3]
        let labelBox = labelSize * CGFloat(RecordingFit.LABEL_LINE)
        let valueBox = top * CGFloat(RecordingFit.VALUE_LINE)
        return HStack(alignment: .top, spacing: 8) {
            ForEach(0..<3, id: \.self) { i in
                let column = CGFloat(row[i + 1].rounded())
                let pad = CGFloat(pads[i])
                let words = names[i].map { RecordingMeasure.width($0, .regular, labelSize) }
                let name = names[i][max(0, RecordingFit.rung(words, Float(column - pad)))]
                let reading = readings[i]
                let shown = primary && reading.shorter != nil ? reading.shorter : reading.value
                // The hairline runs the row's height; every column's words start at its top (RecordingView.Stats).
                HStack(alignment: .top, spacing: 0) {
                    if i > 0 { Rectangle().fill(hairline).frame(width: 1).frame(maxHeight: .infinity).padding(.trailing, 12) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(Saira.fixed(.regular, labelSize)).foregroundStyle(VoltPalette.muted)
                            .lineLimit(1).truncationMode(.tail).frame(height: labelBox)
                        value(shown, live: reading.live, size: CGFloat(row[0]))
                            .lineLimit(1).truncationMode(.tail).frame(height: valueBox)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: max(0, column), alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(width: width, alignment: .topLeading)
    }

    private func value(_ v: RideFormatted?, live: Bool, size: CGFloat) -> Text {
        guard let v else {
            return Text(RecordingFit.DASH).font(Saira.fixed(.bold, size)).foregroundColor(VoltPalette.text.opacity(0.6))
        }
        var out = Text("")
        for p in RecordingMeasure.pieces(v) {
            let piece = p.unit
                ? Text(p.text).font(Saira.fixed(.semibold, size * CGFloat(RecordingFit.UNIT_RATIO))).foregroundColor(VoltPalette.muted)
                : Text(p.text).font(Saira.fixed(.bold, size)).foregroundColor(live ? VoltPalette.text : VoltPalette.stale)
            out = out + piece
        }
        return out
    }
}

/// This recording's speed from its start to now on a rounded panel (Just back's route panel's colour): a 1.8 pt line in
/// the text colour with round joins over a faint fill, broken where readings stop, a 10 pt accent dot ringed in the
/// panel's colour at its end while the speed is live, "Speed, this ride" at the top left and the speed now at the top
/// right. With no reading yet, the label and a faint baseline. Decorative for VoiceOver (RecordingView.Ribbon).
struct RecordingRibbon: View {
    let trace: RecordingFit.Trace?
    let name: [String]
    let speedNow: String?
    let scale: CGFloat
    let panel: Color

    var body: some View {
        GeometryReader { g in
            let size = CGFloat(RecordingFit.RIBBON_LABEL_SP) * scale
            let side = CGFloat(RecordingFit.LABEL_SIDE_DP)
            let nowWidth = speedNow.map { RecordingMeasure.width($0, .semibold, size, mono: true) } ?? 0
            let room = Float(g.size.width - 2 * side - 12) - nowWidth
            let label = name[max(0, RecordingFit.rung(name.map { RecordingMeasure.width($0, .regular, size) }, room))]
            let labelBottom = CGFloat(RecordingFit.LABEL_TOP_DP) + size * CGFloat(RecordingFit.LINE_EM)
            ZStack(alignment: .top) {
                Canvas { context, canvas in draw(&context, canvas, labelBottom: labelBottom) }
                HStack(alignment: .top) {
                    Text(label).font(Saira.fixed(.regular, size)).foregroundStyle(VoltPalette.muted).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 12)
                    if let speedNow {
                        // Whole, as Android's: the label takes its short rung for it.
                        Text(speedNow).font(Saira.fixed(.semibold, size)).monospacedDigit().foregroundStyle(VoltPalette.text).lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, side)
                .padding(.top, CGFloat(RecordingFit.LABEL_TOP_DP))
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ canvas: CGSize, labelBottom: CGFloat) {
        let w = canvas.width, h = canvas.height
        guard w > 0, h > 0 else { return }
        let radius = CGFloat(RecordingFit.RIBBON_RADIUS_DP)
        let shape = Path(roundedRect: CGRect(origin: .zero, size: canvas), cornerRadius: radius, style: .circular)
        context.fill(shape, with: .color(panel))
        let right = w - CGFloat(RecordingFit.RIBBON_END_DP), baseline = h - CGFloat(RecordingFit.BASELINE_DP)
        let plotTop = min(baseline - 8, labelBottom + CGFloat(RecordingFit.PLOT_TOP_GAP_DP) - 1)
        var inner = context
        inner.clip(to: shape)
        guard let trace, !trace.isEmpty else {
            inner.fill(Path(CGRect(x: 0, y: baseline - 1, width: right, height: 1)), with: .color(VoltPalette.text.opacity(40.0 / 255)))
            return
        }
        var line = Path(), fill = Path()
        var startX: CGFloat = 0, lastX: CGFloat = 0, lastY = baseline
        for i in 0..<trace.count {
            let x = CGFloat(trace.x[i]) * right, y = baseline - CGFloat(trace.y[i]) * (baseline - plotTop)
            if trace.breaks[i] {
                if i > 0 { fill.addLine(to: CGPoint(x: lastX, y: h)); fill.addLine(to: CGPoint(x: startX, y: h)); fill.closeSubpath() }
                line.move(to: CGPoint(x: x, y: y))
                fill.move(to: CGPoint(x: x, y: h))
                fill.addLine(to: CGPoint(x: x, y: y))
                startX = x
            } else {
                line.addLine(to: CGPoint(x: x, y: y))
                fill.addLine(to: CGPoint(x: x, y: y))
            }
            lastX = x
            lastY = y
        }
        fill.addLine(to: CGPoint(x: lastX, y: h))
        fill.addLine(to: CGPoint(x: startX, y: h))
        fill.closeSubpath()
        inner.fill(fill, with: .color(VoltPalette.text.opacity(Double(RecordingFit.FILL_ALPHA) / 255)))
        inner.stroke(line, with: .color(VoltPalette.text),
                     style: StrokeStyle(lineWidth: CGFloat(RecordingFit.LINE_DP), lineCap: .round, lineJoin: .round))
        if speedNow != nil {
            let dot = CGFloat(RecordingFit.NOW_DOT_DP) / 2, ring = dot + CGFloat(RecordingFit.NOW_RING_DP)
            context.fill(Path(ellipseIn: CGRect(x: lastX - ring, y: lastY - ring, width: 2 * ring, height: 2 * ring)), with: .color(panel))
            context.fill(Path(ellipseIn: CGRect(x: lastX - dot, y: lastY - dot, width: 2 * dot, height: 2 * dot)), with: .color(VoltPalette.accent))
        }
    }
}

extension Saira {
    /// Saira at a fixed size: the moment sizes its text itself (Android's sp times the text scale), as its rows are sized.
    static func fixed(_ weight: Weight, _ size: CGFloat) -> Font { .custom(weight.rawValue, fixedSize: max(1, size)) }
}
