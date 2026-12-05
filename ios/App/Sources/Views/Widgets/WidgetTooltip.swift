// Android's tooltips on Widgets Home's readings (View.setTooltipText: the scooter card's items, the Scooter overview's
// readings, each Reading tile): a long press shows the reading's name in a small popover, as Charging's time tile does
// on the iPhone. Cards take no touches while the dashboard is edited, so the long press never meets the grid's drag.

import SwiftUI

struct WidgetTooltip: ViewModifier {
    let text: String
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onLongPressGesture { shown = true }
            .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                Text(text)
                    // Volt's type spec, so the tooltip follows Settings › Text size as well as Dynamic Type (#839 r1).
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 290, alignment: .leading)
                    .padding(16)
                    .presentationCompactAdaptation(.popover)
                    .accessibilityIdentifier("widget-tooltip")
            }
    }
}

extension View {
    /// The reading's name on a long press (Android's tooltip).
    func widgetTooltip(_ text: String) -> some View { modifier(WidgetTooltip(text: text)) }
}
