// Volt's sheets as Android's bottom sheet draws them (DashboardScreen.showSheet): the title bold on the left with a round
// close on the right, the content scrolling under it, the footer's buttons after it, and the whole sheet only as tall as
// what it holds (WRAP_CONTENT), up to the screen.
//
// One iPhone rule for the footer (the sheets parity pass, G12): pinned to the sheet's foot while everything fits; when it
// doesn't (the largest text sizes, a short screen) the buttons follow the text in the scroll instead, so they never sit
// over the words.

import SwiftUI
import VoltKit

extension VoltType {
    /// The sheet's title (showSheet's heading: 20 sp bold), growing with the text size.
    static let sheetTitle = VoltTypeSpec(.bold, 20, .title3)
}

/// The sheet's header: the title on the left (wrapping, a heading) and the round close (roundAction "close": a 34 pt disc
/// in a 48 pt target). A sheet that stands for Android's dialog (its own Cancel or Close among the buttons) has no round
/// close, as the dialog has none.
struct VoltSheetHeader: View {
    let title: String
    /// nil: no round close.
    let close: (() -> Void)?

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(VoltType.sheetTitle.font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let close {
                Button(action: close) {
                    VoltLineIcon(key: "close", size: 14, fallback: "xmark")
                        .foregroundStyle(VoltPalette.text)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(VoltPalette.raised))
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.close)
                .accessibilityIdentifier("sheet-close")
            }
        }
        .frame(minHeight: 48)
        .padding(.leading, VoltMetrics.pageSide)
        .padding(.trailing, close == nil ? VoltMetrics.pageSide : VoltMetrics.pageSide - 7)
        .padding(.top, 14)
        .padding(.bottom, 4)
    }
}

/// A sheet: header, scrolling content, footer. `roundClose` false: a dialog's sheet, closed by its own buttons (and a
/// swipe); `close` defaults to dismissing the sheet.
struct VoltSheet<Content: View, Bottom: View>: View {
    let title: String
    var roundClose = true
    var close: (() -> Void)? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom
    @Environment(\.dismiss) private var dismiss
    @State private var headerHeight: CGFloat = 70
    @State private var contentHeight: CGFloat = 200
    @State private var bottomHeight: CGFloat = 0
    @State private var available: CGFloat = 0

    /// Everything at its own height: the sheet asks for this much.
    private var wanted: CGFloat { headerHeight + contentHeight + bottomHeight }
    /// More than the sheet can show: the footer follows the content.
    private var flows: Bool { available > 0 && wanted > available + 1 }

    var body: some View {
        VStack(spacing: 0) {
            VoltSheetHeader(title: title, close: roundClose ? close ?? { dismiss() } : nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: VoltMetrics.cardGap) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                    if flows { footer }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            if !flows { footer.padding(.horizontal, VoltMetrics.pageSide) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { available = $0 }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDetents([.height(wanted), .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var footer: some View {
        if Bottom.self != EmptyView.self {
            bottom
                .padding(.top, 4)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 }
        }
    }
}

extension VoltSheet where Bottom == EmptyView {
    init(title: String, roundClose: Bool = true, close: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.roundClose = roundClose
        self.close = close
        self.content = content()
        self.bottom = EmptyView()
    }
}
