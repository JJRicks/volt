// The route map's legend and its Route color selector (RidesScreen.LegendView, and mapPanel's SegmentedSelector with
// compact padding and wrapped choices).
//
// The legend: the colouring's title (or its short title when the bar wouldn't fit beside the long one), the "missing"
// key with its dashed grey swatch at the right, and the gradient bar with its end labels (and middle with three
// colours). On a narrow screen the bar takes its own row; narrower still, each label its own line. Mirrored right to
// left. VoiceOver reads the legend in words (mapLegend).

import SwiftUI
import UIKit
import VoltKit

struct RouteLegendView: View {
    let legend: RouteMapText.Legend
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @State private var width: CGFloat = 0

    var body: some View {
        let font = RouteLegendView.font(typeSize)
        let layout = RouteLegendLayout(legend: legend, width: width, font: font)
        Canvas { context, size in
            draw(layout, font: font, in: &context, width: size.width)
        }
        .frame(height: layout.height)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement()
        .accessibilityLabel(legend.description)
        .accessibilityIdentifier("route-legend")
    }

    /// LegendView's text: 11.5 sp regular.
    static func font(_ typeSize: DynamicTypeSize) -> UIFont { VoltType.routeLegend.uiFont(typeSize) }

    private func draw(_ l: RouteLegendLayout, font: UIFont, in context: inout GraphicsContext, width: CGFloat) {
        let rtl = direction == .rightToLeft
        func x(_ value: CGFloat) -> CGFloat { rtl ? width - value : value }
        let muted = VoltPalette.muted
        let missing = L.routeLegendMissing
        let missingWidth = RouteLegendLayout.measure(missing, font)
        text(l.shownTitle, font, muted, at: x(l.left), baseline: l.baseline, anchor: rtl ? .trailing : .leading, in: &context)
        text(missing, font, muted, at: x(l.right - missingWidth), baseline: l.baseline, anchor: rtl ? .trailing : .leading, in: &context)
        var dash = Path()
        dash.move(to: CGPoint(x: x(l.right - missingWidth - 6 - 18), y: l.headerCenter))
        dash.addLine(to: CGPoint(x: x(l.right - missingWidth - 6), y: l.headerCenter))
        context.stroke(dash, with: .color(Color(uiColor: UIColor(hex: 0x808080))), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        guard l.barRight > l.barLeft else { return }
        let left = rtl ? x(l.barRight) : l.barLeft, right = rtl ? x(l.barLeft) : l.barRight
        let bar = CGRect(x: left, y: l.barCenter - 4, width: right - left, height: 8)
        let stops: [Color] = legend.colors.map { Color(uiColor: UIColor(hex: $0)) }
        let start = CGPoint(x: x(l.barLeft), y: l.barCenter), end = CGPoint(x: x(l.barRight), y: l.barCenter)
        context.fill(Path(roundedRect: bar, cornerRadius: 4), with: .linearGradient(Gradient(colors: stops), startPoint: start, endPoint: end))
        let labels = legend.labels
        for (i, label) in labels.enumerated() {
            let last = i == labels.count - 1
            let at: CGFloat = i == 0 ? l.barLeft : last ? l.barRight : (l.barLeft + l.barRight) / 2
            let anchor: RouteLegendAnchor = i == 0 ? .leading : last ? .trailing : .center
            let line: CGFloat = l.separateLabels ? CGFloat(i) * (l.line + 3) : 0
            text(label, font, muted, at: x(at), baseline: l.labelBaseline + line, anchor: rtl ? anchor.mirrored : anchor, in: &context)
        }
    }

    private func text(_ s: String, _ font: UIFont, _ color: Color, at x: CGFloat, baseline: CGFloat, anchor: RouteLegendAnchor,
                      in context: inout GraphicsContext) {
        guard !s.isEmpty else { return }
        let w = RouteLegendLayout.measure(s, font)
        let left: CGFloat = anchor == .leading ? x : anchor == .trailing ? x - w : x - w / 2
        let resolved = context.resolve(Text(s).font(Font(font as CTFont)).foregroundStyle(color))
        context.draw(resolved, at: CGPoint(x: left, y: baseline - font.ascender), anchor: .topLeading)
    }
}

enum RouteLegendAnchor {
    case leading, center, trailing
    var mirrored: RouteLegendAnchor { self == .leading ? .trailing : self == .trailing ? .leading : .center }
}

/// LegendView.layoutFor: where everything goes at a width (points; Android's ascent is −ascender, descent −descender).
struct RouteLegendLayout {
    var shownTitle = ""
    var stacked = false, separateLabels = false
    var left: CGFloat = 0, right: CGFloat = 0, barLeft: CGFloat = 0, barRight: CGFloat = 0
    var headerCenter: CGFloat = 0, barCenter: CGFloat = 0, baseline: CGFloat = 0, labelBaseline: CGFloat = 0
    var line: CGFloat = 0, height: CGFloat = 0

    static let padding: (horizontal: CGFloat, vertical: CGFloat) = (4, 8)

    static func measure(_ s: String, _ font: UIFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }

    init(legend: RouteMapText.Legend, width: CGFloat, font: UIFont) {
        let ascent: CGFloat = -font.ascender, descent: CGFloat = -font.descender
        line = descent - ascent
        left = Self.padding.horizontal
        right = width - Self.padding.horizontal
        let gap: CGFloat = 10, row: CGFloat = max(line, 8)
        let labels = legend.labels
        let first = Self.measure(labels.first ?? "", font), last = Self.measure(labels.last ?? "", font)
        // Reserve the actual end texts, with both units and the rider's text size.
        var minimumBar: CGFloat = first + last + gap
        if labels.count == 3 {
            let middle = Self.measure(labels[1], font)
            minimumBar = max(minimumBar, 2 * (max(first, last) + middle / 2 + gap))
        }
        barRight = right - Self.measure(L.routeLegendMissing, font) - (6 + 18 + 14)
        shownTitle = legend.title
        if let short = legend.shortTitle, barRight - left - Self.measure(legend.title, font) - gap < minimumBar { shownTitle = short }
        barLeft = left + max(Self.measure(L.routeLegendPowerTitle, font), Self.measure(shownTitle, font)) + gap
        stacked = barRight - barLeft < minimumBar
        headerCenter = Self.padding.vertical + row / 2
        barCenter = headerCenter
        if stacked {
            // On narrow screens the gradient takes its own full-width row; the source title stays whenever it fits
            // beside the missing-data key.
            if Self.measure(legend.title, font) <= barRight - left { shownTitle = legend.title }
            barLeft = left
            barRight = right
            barCenter = Self.padding.vertical + row + 8 + 4
        }
        baseline = headerCenter - (ascent + descent) / 2
        let below: CGFloat = stacked ? 4 : row / 2
        labelBaseline = barCenter + below + 3 - ascent
        // Unusually narrow containers keep each end label readable on its own line.
        separateLabels = barRight - barLeft < minimumBar
        let extra: CGFloat = separateLabels ? CGFloat(labels.count - 1) * (line + 3) : 0
        height = (labelBaseline + descent + Self.padding.vertical + extra).rounded(.up)
    }
}

/// Route color: a SegmentedSelector with compact padding whose choices stay on one row while they fit at their natural
/// widths, else wrap into rows of equal columns as many as the widest word allows (SelectorWrap), never cutting a name.
struct RouteColorSelector: View {
    let choice: Int
    let select: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill

    /// SegmentedSelector's choice padding with useCompactPadding: 4 pt at the sides, 10 pt above and below.
    static let sidePadding: CGFloat = 4

    var body: some View {
        let track = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let labels = L.routeColorChoices
        RouteWrapLayout(wordMinimum: wordMinimum(labels)) {
            ForEach(labels.indices, id: \.self) { i in chip(i, labels[i]) }
        }
        .padding(4)
        .background(track.fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
        .overlay(track.strokeBorder(VoltPalette.outline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("route-colors")
    }

    /// The widest word with a choice's padding, never under the 48 pt target.
    private func wordMinimum(_ labels: [String]) -> CGFloat {
        let font = VoltType.rideChip.uiFont(typeSize)
        var widest: CGFloat = 48
        for label in labels {
            for word in label.split(whereSeparator: { $0.isWhitespace }) {
                widest = max(widest, RouteLegendLayout.measure(String(word), font).rounded(.up) + 2 * Self.sidePadding)
            }
        }
        return widest
    }

    private func chip(_ i: Int, _ label: String) -> some View {
        let chosen = i == choice
        return Button {
            // SegmentedSelector (:155-160): a new choice ticks (C12); the chosen one again does nothing.
            SelectorTick.choose(i, chosen: choice) { i in
                if reduceMotion { select(i) } else { withAnimation(.timingCurve(0.2, 0, 0, 1, duration: 0.19)) { select(i) } }
            }
        } label: {
            Text(label)
                .font(VoltType.rideChip.font)
                .multilineTextAlignment(.center)
                .foregroundStyle(chosen ? Color.white : VoltPalette.text)
                .padding(.horizontal, Self.sidePadding).padding(.vertical, 10)
                .frame(minWidth: 48, maxWidth: .infinity, minHeight: 48)
                .background {
                    if chosen {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.accent)
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltSegment)
        .accessibilityLabel(L.selectorChoice(L.routeColor, label))
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("route-color-" + RouteMapModel.metrics[i])
    }
}

/// SegmentedSelector.Track.onMeasure with wrapped choices: one row at natural widths (the spare room shared out) while
/// they fit, else equal columns (SelectorWrap.columns), each row as tall as its tallest choice.
struct RouteWrapLayout: Layout {
    let wordMinimum: CGFloat

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        let available = max(1, Int(width))
        let natural: [Int] = subviews.map { Int($0.sizeThatFits(.unspecified).width.rounded(.up)) }
        let total = natural.reduce(0, +)
        let single = SelectorWrap.oneRow(total, available)
        let columns = SelectorWrap.columns(subviews.count, total, available, Int(wordMinimum.rounded(.up)))
        var frames: [CGRect] = Array(repeating: .zero, count: subviews.count)
        var y: CGFloat = 0
        var first = 0
        while first < subviews.count {
            let count = min(columns, subviews.count - first)
            let extra = single ? available - total : 0
            var x = 0
            var widths: [Int] = []
            for col in 0..<count {
                let w: Int = single ? natural[first + col] + extra / count + (col < extra % count ? 1 : 0)
                    : available / count + (col < available % count ? 1 : 0)
                widths.append(w)
            }
            var rowHeight: CGFloat = 0
            for col in 0..<count {
                let h = subviews[first + col].sizeThatFits(ProposedViewSize(width: CGFloat(widths[col]), height: nil)).height
                rowHeight = max(rowHeight, h)
            }
            for col in 0..<count {
                frames[first + col] = CGRect(x: CGFloat(x), y: y, width: CGFloat(widths[col]), height: rowHeight)
                x += widths[col]
            }
            y += rowHeight
            first += count
        }
        return (frames, y)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: arrange(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(bounds.width, subviews).frames
        for (i, frame) in frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                              proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

extension VoltType {
    /// LegendView's text: 11.5 sp.
    static let routeLegend = VoltTypeSpec(.regular, 11.5, .caption)
}
