// Android's NumberView and its rows of weights, for the riding view.
//
// RidingNumberView: the number at its largest (maxSize, points like Android's dp: a riding number doesn't grow with the
// text size), or less until it fits its box. The fraction draws at .46 of it, and the text before and after at .42 (.30
// when the unit sits on its own line under the number, as "mph" under Focus's speed). Fitted on cap heights and measured
// widths as NumberView.fitSize does, and drawn on one baseline. A number is the one thing allowed to draw smaller than its
// largest; labels never shrink.
//
// RidingWeights: a column or row giving each child its share of the room by weight (LinearLayout's weights), less the
// children without one.

import SwiftUI
import UIKit
import VoltKit

struct RidingNumberView: View {
    let shown: RidingShown
    let maxSize: CGFloat
    var unitBelow = false
    var centered = false
    /// Set at the box's vertical middle (a strip's one line) rather than its top.
    var middle = false
    /// Range at this pace still learning, where the name is hidden (Halo's and Trace's big reading): the "?" sits at the
    /// upper right of the value as drawn (LearningCue.placeByValue, council 2.0.8 P3).
    var learning: RangeLearning.Why = .NONE
    @Environment(\.ridingLearning) private var learningHook
    @Environment(\.dynamicTypeSize) private var typeSize

    struct Fit: Equatable {
        var size: CGFloat
        var cap: CGFloat
        var smallCap: CGFloat
    }

    static func fonts(_ size: CGFloat, unitBelow: Bool) -> (big: UIFont, fraction: UIFont, small: UIFont) {
        let big = UIFont(name: Saira.Weight.bold.rawValue, size: size) ?? .boldSystemFont(ofSize: size)
        let fraction = UIFont(name: Saira.Weight.bold.rawValue, size: size * 0.46) ?? .boldSystemFont(ofSize: size * 0.46)
        let share: CGFloat = unitBelow ? 0.30 : 0.42
        let small = UIFont(name: Saira.Weight.semibold.rawValue, size: size * share) ?? .systemFont(ofSize: size * share, weight: .semibold)
        return (big, fraction, small)
    }

    static func width(_ text: String, _ font: UIFont) -> CGFloat {
        text.isEmpty ? 0 : (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// Height of an "8" at this font: NumberView.capHeight.
    static func cap(_ font: UIFont) -> CGFloat {
        let line = NSAttributedString(string: "8", attributes: [.font: font])
        let bounds = line.boundingRect(with: CGSize(width: 1000, height: 1000), options: [.usesDeviceMetrics], context: nil)
        return bounds.height > 0 ? bounds.height : font.capHeight
    }

    static func gap(_ suffix: String, _ small: UIFont) -> CGFloat {
        guard let first = suffix.first, !first.isWhitespace, first.isLetter else { return 0 }
        return small.pointSize * 0.3
    }

    /// NumberView.fitSize: the largest size up to maxSize whose line fits the box.
    static func fit(_ s: RidingShown, maxSize: CGFloat, unitBelow: Bool, in box: CGSize) -> CGFloat {
        var size = s.main == RidingShownFormat.noValue ? maxSize * 0.5 : maxSize
        for _ in 0..<2 {
            let f = fonts(size, unitBelow: unitBelow)
            let suffix = width(s.suffix, f.small)
            var w = width(s.prefix, f.small) + width(s.main, f.big) + width(s.fraction, f.fraction)
                + (unitBelow ? 0 : gap(s.suffix, f.small) + suffix)
            if unitBelow { w = max(w, suffix) }
            let h = cap(f.big) + (unitBelow && !s.suffix.isEmpty ? cap(f.small) * 1.9 : 0) + 4
            let scale = min(1, min((box.width - 2) / max(1, w), box.height / max(1, h)))
            if scale >= 0.999 { break }
            size *= scale
        }
        return max(1, size)
    }

    /// Where the value's line ends and its glyphs' top, in the box, as body draws it (NumberView.noteDrawn): the unit
    /// counts only when it's beside the value. Nil with nothing drawn.
    static func drawn(_ shown: RidingShown, maxSize: CGFloat, unitBelow: Bool, centered: Bool, middle: Bool, in box: CGSize) -> (right: CGFloat, top: CGFloat)? {
        guard !shown.main.isEmpty, box.width > 0, box.height > 0 else { return nil }
        let size = fit(shown, maxSize: maxSize, unitBelow: unitBelow, in: box)
        let f = fonts(size, unitBelow: unitBelow)
        let capHeight = cap(f.big)
        let baseline = middle ? (box.height + capHeight) / 2 : capHeight + 2
        let beside = unitBelow || shown.suffix.isEmpty ? 0 : gap(shown.suffix, f.small) + width(shown.suffix, f.small)
        let line = width(shown.prefix, f.small) + width(shown.main, f.big) + width(shown.fraction, f.fraction) + beside
        let x: CGFloat = centered ? max(0, (box.width - line) / 2) : 0
        let glyphs = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(NSAttributedString(string: shown.main, attributes: [.font: f.big])),
                                                .useGlyphPathBounds)
        return (x + line, baseline - glyphs.maxY)
    }

    var body: some View {
        canvas.overlay { cue }
    }

    /// The "?" beside the value (radius half the name's text size, as LearningCue's), with its rings while owed.
    @ViewBuilder private var cue: some View {
        if learning != .NONE, let hook = learningHook {
            GeometryReader { g in
                if let at = Self.drawn(shown, maxSize: maxSize, unitBelow: unitBelow, centered: centered, middle: middle, in: g.size) {
                    let diameter = RidingType.size(RidingMetrics.labelSize, typeSize)
                    let radius = diameter / 2
                    RidingLearningCue(size: diameter, ringing: RangeLearning.rings(learning, seen: hook.seen, stopped: hook.stopped,
                                                                                    motion: hook.motion, onScreen: hook.onScreen))
                        .position(x: at.right + 6 + radius, y: at.top - radius * 0.35)
                }
            }
        }
    }

    private var canvas: some View {
        Canvas { ctx, box in
            guard !shown.main.isEmpty else { return }
            let size = Self.fit(shown, maxSize: maxSize, unitBelow: unitBelow, in: box)
            let f = Self.fonts(size, unitBelow: unitBelow)
            let cap = Self.cap(f.big)
            let baseline = middle ? (box.height + cap) / 2 : cap + 2
            let mainColor = RidingColors.tone(shown.tone), unitColor = RidingColors.tone(shown.unitTone)
            func draw(_ text: String, _ font: UIFont, _ weight: Saira.Weight, _ color: Color, x: CGFloat, baseline: CGFloat) -> CGFloat {
                guard !text.isEmpty else { return 0 }
                let resolved = ctx.resolve(Text(text).font(.custom(weight.rawValue, fixedSize: font.pointSize)).foregroundColor(color))
                let measured = resolved.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
                let first = resolved.firstBaseline(in: measured)
                ctx.draw(resolved, in: CGRect(x: x, y: baseline - first, width: measured.width, height: measured.height))
                return Self.width(text, font)
            }
            let line = Self.width(shown.prefix, f.small) + Self.width(shown.main, f.big) + Self.width(shown.fraction, f.fraction)
                + (unitBelow ? 0 : Self.gap(shown.suffix, f.small) + Self.width(shown.suffix, f.small))
            var x: CGFloat = centered ? max(0, (box.width - line) / 2) : 0
            x += draw(shown.prefix, f.small, .semibold, unitColor, x: x, baseline: baseline)
            x += draw(shown.main, f.big, .bold, mainColor, x: x, baseline: baseline)
            x += draw(shown.fraction, f.fraction, .bold, mainColor, x: x, baseline: baseline)
            if !shown.suffix.isEmpty {
                if unitBelow {
                    let unitX = centered ? max(0, (box.width - Self.width(shown.suffix, f.small)) / 2) : 0
                    _ = draw(shown.suffix, f.small, .semibold, unitColor, x: unitX, baseline: baseline + Self.cap(f.small) * 1.9)
                } else {
                    _ = draw(shown.suffix, f.small, .semibold, unitColor, x: x + Self.gap(shown.suffix, f.small), baseline: baseline)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A child's weight in a RidingWeights stack (LinearLayout.LayoutParams' weight); a child without one takes its own size.
struct RidingWeight: LayoutValueKey {
    static let defaultValue: CGFloat? = nil
}

/// The room before a child in a RidingWeights stack (its LayoutParams' leading margin) where it isn't the stack's spacing.
struct RidingGap: LayoutValueKey {
    static let defaultValue: CGFloat? = nil
}

extension View {
    func ridingWeight(_ weight: CGFloat) -> some View { layoutValue(key: RidingWeight.self, value: weight) }
    func ridingGap(_ gap: CGFloat) -> some View { layoutValue(key: RidingGap.self, value: gap) }
}

/// LinearLayout with weights: the room left after the unweighted children and the gaps, shared by weight. Each child after
/// the first has `spacing` before it, or its own `ridingGap`.
struct RidingWeights: Layout {
    var axis: Axis = .vertical
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 480))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let vertical = axis == .vertical
        let total = vertical ? bounds.height : bounds.width
        let across = vertical ? bounds.width : bounds.height
        var fixed: CGFloat = 0
        for (i, v) in subviews.enumerated() where i > 0 { fixed += v[RidingGap.self] ?? spacing }
        var weights: CGFloat = 0
        var sizes = [CGFloat](repeating: 0, count: subviews.count)
        for (i, v) in subviews.enumerated() {
            if let w = v[RidingWeight.self] { weights += w } else {
                let s = v.sizeThatFits(vertical ? ProposedViewSize(width: across, height: nil) : ProposedViewSize(width: nil, height: across))
                sizes[i] = vertical ? s.height : s.width
                fixed += sizes[i]
            }
        }
        let room = max(0, total - fixed)
        var at = vertical ? bounds.minY : bounds.minX
        for (i, v) in subviews.enumerated() {
            if i > 0 { at += v[RidingGap.self] ?? spacing }
            let length = v[RidingWeight.self].map { weights > 0 ? room * $0 / weights : 0 } ?? sizes[i]
            if vertical {
                v.place(at: CGPoint(x: bounds.minX, y: at), anchor: .topLeading, proposal: ProposedViewSize(width: across, height: length))
            } else {
                v.place(at: CGPoint(x: at, y: bounds.minY), anchor: .topLeading, proposal: ProposedViewSize(width: length, height: across))
            }
            at += length
        }
    }
}

/// Riding mode's words (labels, the pill, chips): Android's labelSp, the size times the phone's text size and Volt's own,
/// capped at RidingFocus.LABEL_CAP times the designed size so a label never crowds out the number it names.
enum RidingType {
    static func size(_ base: CGFloat, _ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: base, compatibleWith: traits) * VoltTextScale.factor
        return min(scaled, base * CGFloat(RidingFocus.LABEL_CAP))
    }
    static func font(_ weight: Saira.Weight, _ base: CGFloat, _ typeSize: DynamicTypeSize) -> Font {
        .custom(weight.rawValue, fixedSize: size(base, typeSize))
    }
    static func uiFont(_ weight: Saira.Weight, _ base: CGFloat, _ typeSize: DynamicTypeSize) -> UIFont {
        let points = size(base, typeSize)
        return UIFont(name: weight.rawValue, size: points) ?? .systemFont(ofSize: points)
    }
}
