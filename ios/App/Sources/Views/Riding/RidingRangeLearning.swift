// Range at this pace while Volt is still learning (RangeLearning; owner, Dec 7 2026), as RidingScreen draws it: a hollow
// blue circle with a blue "?" at the name's upper right (LearningCue) and, until the rider first opens it, two rings that
// grow out of it and fade with the odometer carry-over cue's timing (only while stopped, never with Reduce Motion, only
// while Volt is in front). A tap on the reading while stopped opens a sheet that says what's still missing
// (learningTap, learningLines); riding off closes it.

import SwiftUI
import VoltKit

extension RidingColors {
    /// Ui.blue.
    static let blue = dynamic(0x2F6DB5, 0x8FC2FF)
}

/// What riding mode's readings need for the "?": whether its rings pulse now, and the tap.
struct RidingLearningHook {
    /// RangeLearning.rings' inputs: opened once, the stopped controls showing, motion allowed, Volt in front.
    var seen = false, stopped = false, motion = true, onScreen = true
    var open: (RangeLearning.Why, String?) -> Void = { _, _ in }
}

private struct RidingLearningKey: EnvironmentKey {
    static let defaultValue: RidingLearningHook? = nil
}

extension EnvironmentValues {
    /// Riding mode's "?" hook (RidingView sets it); nil outside riding mode, where the "?" never shows.
    var ridingLearning: RidingLearningHook? {
        get { self[RidingLearningKey.self] }
        set { self[RidingLearningKey.self] = newValue }
    }
}

/// The circle and its "?", as wide as the name's text size (the radius half of it), with the rings drawn over whatever
/// is around it so nothing moves as they grow.
struct RidingLearningCue: View {
    /// The name's text size, points: the circle's diameter.
    let size: CGFloat
    let ringing: Bool

    /// The rings reach this many radii: a little short of the odometer cue's, so they stay off most of the name.
    static let ringReach: Float = 2.4

    var body: some View {
        let radius = size / 2
        ZStack {
            Circle().stroke(RidingColors.blue, lineWidth: max(1, 1.5))
            RidingQuestionMark()
                .stroke(RidingColors.blue, style: StrokeStyle(lineWidth: 2.6 * radius * 1.75 / 24, lineCap: .round, lineJoin: .round))
            RidingQuestionDot().fill(RidingColors.blue)
        }
        .frame(width: size, height: size)
        .overlay {
            if ringing {
                TimelineView(.animation) { context in
                    let ms = Int64(context.date.timeIntervalSinceReferenceDate * 1000)
                    let p = OdometerAttention.ring(ms)
                    ZStack {
                        ForEach([p, (p + 0.5).truncatingRemainder(dividingBy: 1)], id: \.self) { q in
                            let r = CGFloat(OdometerAttention.ringRadius(dot: Float(radius), reach: Float(radius) * RidingLearningCue.ringReach, progress: q))
                            Circle().stroke(RidingColors.blue, lineWidth: 1.5).frame(width: r * 2, height: r * 2)
                                .opacity(Double(0.8 * OdometerAttention.ringAlpha(q)))
                        }
                    }
                }
                .frame(width: size, height: size)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .accessibilityIdentifier("riding-range-learning-cue")
    }
}

/// The question mark's hook and stem, drawn in a 24-unit square scaled to 1.75 radii (no text, so no font or language
/// decides its shape): an arc from the left round the top to the lower right, then down to the stem's foot.
struct RidingQuestionMark: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width * 1.75 / 2 / 24
        let ox = rect.midX - 12 * unit, oy = rect.midY - 12 * unit
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * unit, y: oy + y * unit) }
        var p = Path()
        // Android's addArc(8.2, 4.6, 15.8, 12.2; from 180°, 225° clockwise on screen).
        let steps = 30
        for i in 0...steps {
            let a = (180 + 225 * Double(i) / Double(steps)) * .pi / 180
            let point = at(12 + 3.8 * CGFloat(cos(a)), 8.4 + 3.8 * CGFloat(sin(a)))
            if i == 0 { p.move(to: point) } else { p.addLine(to: point) }
        }
        p.addQuadCurve(to: at(12, 14.6), control: at(12, 12.4))
        return p
    }
}

/// The question mark's dot.
struct RidingQuestionDot: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width * 1.75 / 2 / 24
        let c = CGPoint(x: rect.midX, y: rect.midY - 12 * unit + 18.6 * unit)
        let r = 1.6 * unit
        return Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }
}

extension View {
    /// A reading that carries the "?": a tap (and VoiceOver's "About this range") opens the sheet, while stopped.
    @ViewBuilder func ridingLearningTap(_ shown: RidingShown?, hook: RidingLearningHook?) -> some View {
        if let shown, shown.learning != .NONE, let hook {
            let why = shown.learning, title = shown.rungs.first
            self.contentShape(Rectangle())
                .onTapGesture { hook.open(why, title) }
                .accessibilityAction { hook.open(why, title) }
                .accessibilityAction(named: Text(TextCatalog.string("riding_range_learning_open"))) { hook.open(why, title) }
        } else {
            self
        }
    }
}

/// The sheet (learningTap): the title is the reading's name; the lines say why there's no Range at this pace yet,
/// what's missing (in the text colour), and the 90-day window when rides aged out.
struct RidingRangeLearningSheet: View {
    let sheet: RidingModel.LearningSheet

    var body: some View {
        VoltSheet(title: sheet.title) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(sheet.lines.enumerated()), id: \.offset) { i, line in
                    Text(line)
                        .font(VoltType.body.font)
                        .lineSpacing(3)
                        .foregroundStyle(i == 1 && sheet.why == .LEARNING ? VoltPalette.text : VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityIdentifier("riding_range_learning")
        } bottom: {
            EmptyView()
        }
    }
}
