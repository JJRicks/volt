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
            // Wraps only between words: a word wider than the room ("Acceleration" at AX5 on a 375-point phone) steps
            // the title down a text size rather than breaking (the narrow-label ladder). A word wider than the room even
            // then (a long scooter name without spaces in Forget's or Release's title) wraps inside itself, as the title
            // always did: never cut, at any size.
            WholeWordText(text: title, breaksLongWords: true)
                .font(VoltType.sheetTitle.font)
                .foregroundStyle(VoltPalette.text)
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
                .buttonStyle(.voltDisc)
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
    @State private var safeBottom: CGFloat = 0
    /// What the sheet's own foot takes from a height detent (VoltSheetFit.pad).
    @State private var pad: CGFloat = 0

    /// Everything at its own height: the sheet asks for this much.
    private var wanted: CGFloat { headerHeight + contentHeight + bottomHeight }
    /// More than the sheet can show: the title scrolls with the words, so it is never squeezed over them.
    private var tight: Bool { VoltSheetFit.tight(wanted: wanted, available: available, safeBottom: safeBottom, pad: pad) }
    /// ...and the footer follows the words too, unless the keyboard is up (VoltSheetFit.flows).
    private var flows: Bool { VoltSheetFit.flows(wanted: wanted, available: available, safeBottom: safeBottom, pad: pad) }

    var body: some View {
        VStack(spacing: 0) {
            if !tight { header.fixedSize(horizontal: false, vertical: true).layoutPriority(1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if tight { header }
                    VStack(alignment: .leading, spacing: VoltMetrics.cardGap) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                        .padding(.bottom, 14)
                        .padding(.horizontal, VoltMetrics.pageSide)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                    if flows { footer.padding(.horizontal, VoltMetrics.pageSide) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            if !flows { footer.padding(.horizontal, VoltMetrics.pageSide) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { inset in
            safeBottom = inset
            pad = VoltSheetFit.pad(wanted: wanted, available: available, safeBottom: inset, pad: pad)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            available = height
            pad = VoltSheetFit.pad(wanted: wanted, available: height, safeBottom: safeBottom, pad: pad)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .presentationDetents([.height(wanted + pad), .large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        VoltSheetHeader(title: title, close: roundClose ? close ?? { dismiss() } : nil)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeight = $0 }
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

/// The hugging height's two rules, apart from the view so they can be tested.
///
/// - The foot: a height detent doesn't always give the content the height asked for. On iOS 26 a short sheet floats
///   above the screen's foot and its rounded foot (a bottom inset of about 25 pt) comes out of the detent, while a taller
///   one keeps the whole height (Dec 5 2026, iPhone 16 renders: Charge limit asked 131 and got 105 with a 25 pt inset;
///   Forget asked 372 and got 372 with 34). So when the sheet comes up short by no more than its own bottom inset, the
///   shortfall is added to the detent. It only ever grows, so the two shapes can't take turns.
/// - The footer: pinned to the sheet's foot while everything fits; it follows the content in the scroll only when the
///   sheet is short by more than that (the largest text, a short screen), so the buttons never sit over the words
///   (G12). With the keyboard up the buttons stay pinned above it: Set PIN's Next must stay in reach.
/// - The title: short like that (keyboard or not), the title scrolls with the words too. A title that is five lines at
///   the largest text on an iPhone SE was otherwise squeezed into what the scroll left it and drawn over the words.
enum VoltSheetFit {
    /// A bottom inset taller than any phone's own (home indicator 34 pt, a floating sheet's foot 25): the keyboard.
    static let keyboardInset: CGFloat = 100

    static func keyboardUp(_ safeBottom: CGFloat) -> Bool { safeBottom > keyboardInset }

    /// The most the sheet's foot can take from the detent: its bottom inset, and 2 pt for rounding.
    static func footRoom(_ safeBottom: CGFloat) -> CGFloat { max(0, safeBottom) + 2 }

    /// The detent's extra height once the sheet has measured `available` for what it `wanted`.
    static func pad(wanted: CGFloat, available: CGFloat, safeBottom: CGFloat, pad: CGFloat) -> CGFloat {
        guard available > 0, !keyboardUp(safeBottom) else { return pad }
        let short = wanted - available
        return short > 1 && short <= footRoom(safeBottom) - pad ? pad + short : pad
    }

    /// Short by more than the foot can explain (keyboard or not): the title scrolls with the words.
    static func tight(wanted: CGFloat, available: CGFloat, safeBottom: CGFloat, pad: CGFloat) -> Bool {
        guard available > 0 else { return false }
        let short = wanted - available
        return short > 1 && short > footRoom(min(safeBottom, keyboardInset)) - pad
    }

    /// The footer follows the content: tight, and no keyboard.
    static func flows(wanted: CGFloat, available: CGFloat, safeBottom: CGFloat, pad: CGFloat) -> Bool {
        !keyboardUp(safeBottom) && tight(wanted: wanted, available: available, safeBottom: safeBottom, pad: pad)
    }
}

