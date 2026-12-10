// Android's own tooltip (View.setTooltipText, drawn by the framework's TooltipPopup with Theme.Material's tooltip
// style), for the places the owner asked to match it rather than show an iPhone popover (Dec 9 2026: the charging
// hero's time tile; also the estimate tip's icon-alone rung). A long press shows the text in a small 2 pt-rounded
// bubble, 90% grey with white words on a light page and 90% white with black words on a dark one, 14 pt, wrapping at
// 256 pt with 16 pt sides and 6.5 pt above and below, inside an 8 pt margin. From a touch it sits 16 pt above the view
// (above the touch point on a view 96 pt or taller), centred on the touch on a view 96 pt or wider, kept on what shows
// of the window (Android's popup window keeps to the screen; here the bubble draws inside the page, so it keeps to the
// part of the scroll view around it that shows, which clips it: #1043 r1 F01), and below the view only when there's no
// room above. It takes no touches, and it goes 1.5 s after the finger lifts (ViewConfiguration.getLongPressTooltipHideTimeout).

import SwiftUI
import UIKit

enum AndroidTooltip {
    /// tooltip_y_offset_touch, tooltip_margin, tooltip_precise_anchor_threshold, tooltip_precise_anchor_extra_offset.
    static let offset: CGFloat = 16, margin: CGFloat = 8, precise: CGFloat = 96, extra: CGFloat = 8
    /// tooltip_horizontal_padding, tooltip_vertical_padding, the message's maxWidth, its corner radius.
    static let sides: CGFloat = 16, above: CGFloat = 6.5, widest: CGFloat = 256, corner: CGFloat = 2
    /// How long it stays after the finger lifts.
    static let hideAfter: TimeInterval = 1.5
    /// TextAppearance.Tooltip: 14 sp, growing with the text size.
    static var font: UIFont { .systemFont(ofSize: UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 14)) }

    /// The words' width: their own on one line, up to the message's widest less its sides (then they wrap).
    static func textWidth(_ text: String, font: UIFont = font) -> CGFloat {
        let one = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return min(one, widest - 2 * sides)
    }

    /// The bubble's left edge in the anchor's space (its margin included): centred on the touch on a wide anchor, else
    /// on the anchor, then kept within what shows (`anchorMinX` and `visible` in the window's space).
    static func left(touchX: CGFloat, bubble: CGFloat, anchorWidth: CGFloat, anchorMinX: CGFloat, visible: ClosedRange<CGFloat>) -> CGFloat {
        let centre = anchorWidth >= precise ? touchX : anchorWidth / 2
        let x = anchorMinX + centre - bubble / 2
        let kept = max(visible.lowerBound, min(x, visible.upperBound - bubble))
        return kept - anchorMinX
    }

    /// The bubble's top in the anchor's space (its margin included): above the anchor (above the touch on a tall one),
    /// else below it when that would pass the top of what shows (`anchorMinY` and `visibleTop` in the window's space).
    static func top(touchY: CGFloat, bubble: CGFloat, anchorHeight: CGFloat, anchorMinY: CGFloat, visibleTop: CGFloat = 0) -> CGFloat {
        let tall = anchorHeight >= precise
        let aboveEdge = tall ? touchY - extra : 0, belowEdge = tall ? touchY + extra : anchorHeight
        let above = aboveEdge - offset - bubble
        return anchorMinY + above >= visibleTop ? above : belowEdge + offset
    }

    /// What shows around the anchor, in the window's space: the window, within the innermost scroll view's bounds when
    /// there is one (`viewport`, GeometryProxy.bounds(of: .scrollView), comes in the anchor's own space).
    static func visible(anchor: CGRect, window: CGSize, viewport: CGRect?) -> CGRect {
        let whole = CGRect(origin: .zero, size: window)
        guard let viewport else { return whole }
        let shown = viewport.offsetBy(dx: anchor.minX, dy: anchor.minY).intersection(whole)
        return shown.isNull || shown.isEmpty ? whole : shown
    }
}

/// The bubble itself, its margin included.
struct AndroidTooltipBubble: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let font = AndroidTooltip.font
        Text(text)
            .font(Font(font as CTFont))
            .foregroundStyle(scheme == .dark ? Color.black : Color.white)
            .frame(width: AndroidTooltip.textWidth(text, font: font), alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, AndroidTooltip.sides).padding(.vertical, AndroidTooltip.above)
            .background(RoundedRectangle(cornerRadius: AndroidTooltip.corner)
                .fill(scheme == .dark ? Color.white.opacity(0.9) : Color(red: 0x61 / 255, green: 0x61 / 255, blue: 0x61 / 255).opacity(0.9)))
            .padding(AndroidTooltip.margin)
            .accessibilityHidden(true)
            .accessibilityIdentifier("android-tooltip")
    }
}

/// Shows `text` over the view while `touch` (the long press's point in the view's space) is set. The bubble is measured,
/// then placed by offset from the view's top-left corner (TooltipPopup.computePosition); it shows once measured.
private struct AndroidTooltipAnchor: ViewModifier {
    let text: String
    let touch: CGPoint?
    /// Where the view is: its frame in the window, and the scroll view around it (its bounds in the view's space; nil
    /// outside one), which clips the bubble.
    private struct Seen: Equatable {
        var frame: CGRect = .zero
        var viewport: CGRect?
    }
    @State private var seen = Seen()
    /// The bubble's size, its margin included.
    @State private var bubble: CGSize = .zero
    /// The window (on the iPhone Duo open, the inner display's: never UIScreen.main), to keep the bubble on it.
    @Environment(\.voltWindow) private var window

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: Seen.self) { Seen(frame: $0.frame(in: .global), viewport: $0.bounds(of: .scrollView)) } action: { seen = $0 }
            .overlay(alignment: .topLeading) {
                if let touch {
                    let frame = seen.frame
                    let shown = AndroidTooltip.visible(anchor: frame, window: VoltScene.window(window), viewport: seen.viewport)
                    AndroidTooltipBubble(text: text)
                        .fixedSize()
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { bubble = $0 }
                        .offset(x: AndroidTooltip.left(touchX: touch.x, bubble: bubble.width, anchorWidth: frame.width,
                                                       anchorMinX: frame.minX, visible: shown.minX...shown.maxX),
                                y: AndroidTooltip.top(touchY: touch.y, bubble: bubble.height, anchorHeight: frame.height,
                                                      anchorMinY: frame.minY, visibleTop: shown.minY))
                        .opacity(bubble == .zero ? 0 : 1)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .voltAnimation(.easeOut(duration: 0.15), value: touch != nil)
    }
}

extension View {
    /// Android's tooltip over this view while `touch` is set (AndroidTooltip).
    func androidTooltip(_ text: String, at touch: CGPoint?) -> some View {
        modifier(AndroidTooltipAnchor(text: text, touch: touch))
    }
}
