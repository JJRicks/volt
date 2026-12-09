// A sideways scroll whose edges fade where there is more to scroll to (Android's HorizontalScrollView with
// setHorizontalFadingEdgeEnabled and a 16 dp fading edge: ChargeHistoryDialog.java:403-404, RidesScreen.java:1238-1239).
// A cell running past the edge reads as more to scroll to, not as cut off (G06). Content that fits shows no fade.

import SwiftUI

struct FadingEdgeScroll<Content: View>: View {
    var fade: CGFloat = 16
    @ViewBuilder let content: Content
    /// The visible width, and the content's left edge and width in the scroll view's space.
    @State private var visible: CGFloat = 0
    @State private var left: CGFloat = 0
    @State private var wide: CGFloat = 0

    private static var space: String { "fading-edge-scroll" }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frame in
                    left = frame.minX
                    wide = frame.width
                }
        }
        .coordinateSpace(.named(Self.space))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { visible = $0 }
        .mask {
            let edges = FadingEdgeScroll.edges(left: left, contentWidth: wide, visible: visible)
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: edges.leading ? fade : 0)
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: edges.trailing ? fade : 0)
            }
        }
    }

    /// Which edges fade: the leading one once scrolled from the start, the trailing one while more lies past it.
    static func edges(left: CGFloat, contentWidth: CGFloat, visible: CGFloat) -> (leading: Bool, trailing: Bool) {
        guard visible > 0, contentWidth > 0 else { return (false, false) }
        return (left < -0.5, left + contentWidth > visible + 0.5)
    }
}
