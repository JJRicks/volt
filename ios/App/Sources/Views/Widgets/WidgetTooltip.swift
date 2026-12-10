// Android's tooltips on Widgets Home (View.setTooltipText): a long press on a reading (the scooter card's items, the
// Scooter overview's readings, each Reading tile, a Single reading's, Gauge's and chart's caption) shows its full name in
// a small popover, as Charging's time tile does on the iPhone; Reported health's title and value say the controller
// reports it (its chart doesn't: Android's ChartView shows no tooltip on touch, and a long press there would end a held
// scrub; #921 r1 F02). Cards take no touches while the dashboard is edited, so the long press never meets the grid's
// drag; the editor's own controls (Undo, Redo, Add widget, the editor bar's squares) take a tap and a long press as one
// view's two gestures (WidgetTooltipControl).

import SwiftUI
import UIKit

struct WidgetTooltip: ViewModifier {
    let text: String
    /// A shorter name for when a word of `text` can't fit the popover even scaled (the narrow-label ladder; #856 r1).
    var short: String? = nil
    @State private var shown = false

    /// The popover's tallest: a long tooltip (the charging time's whole estimate status at accessibility sizes on an
    /// SE-sized phone) scrolls within it (#874 r1).
    static let tallest: CGFloat = 320

    /// The popover's text width and the tooltip's type (rowValue: Saira 14, relative to subheadline).
    static let room: CGFloat = 290
    static let smallest: CGFloat = 0.8

    /// The narrow-label ladder for the tooltip: the text at its size, then scaled down, then the short name, so a long
    /// word (German "Durchschnittsgeschwindigkeit" at a large text size) never breaks mid-word. `width(word, scale)`
    /// measures a word at the tooltip's type times `scale`.
    static func rung(_ text: String, short: String?, room: CGFloat = room,
                     width: (String, CGFloat) -> CGFloat) -> (text: String, scale: CGFloat) {
        // The widest word measured, each word in turn (a letter count misjudges it: #907 r1 F03).
        func widest(_ s: String, _ scale: CGFloat) -> CGFloat {
            (WholeWordText.words(s).isEmpty ? [s] : WholeWordText.words(s)).map { width($0, scale) }.max() ?? 0
        }
        func fits(_ s: String, _ scale: CGFloat) -> Bool { widest(s, scale) <= room }
        /// Past 80%, as small as its longest word needs (#874 r2: a not-reported sentence has no short form, and at
        /// about 1.87× text a German reading name broke inside the word). Only the largest text sizes get here, where
        /// even half the size is larger than the default.
        func squeezed(_ s: String) -> (text: String, scale: CGFloat) {
            (s, max(0.5, min(smallest, room / max(1, widest(s, 1)))))
        }
        if fits(text, 1) { return (text, 1) }
        if fits(text, smallest) { return (text, smallest) }
        guard let short, short != text else { return squeezed(text) }
        if fits(short, 1) { return (short, 1) }
        return fits(short, smallest) ? (short, smallest) : squeezed(short)
    }

    /// The popover's height for its text: all of it, up to `tallest`, past which it scrolls.
    static func height(_ text: CGFloat) -> CGFloat { min(max(text, 1), tallest) }

    /// A word's width in the tooltip's type at Volt's and Dynamic Type's text size, times `scale`.
    static func wordWidth(_ word: String, _ scale: CGFloat) -> CGFloat {
        let spec = VoltType.rowValue
        let size = UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: spec.size * VoltTextScale.factor(for: spec.style)) * scale
        let font = UIFont(name: spec.weight.rawValue, size: size) ?? .systemFont(ofSize: size)
        return ceil((word as NSString).size(withAttributes: [.font: font]).width)
    }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onLongPressGesture { shown = true }
            .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                WidgetTooltipBubble(text: text, short: short)
            }
    }
}

/// The tooltip's popover: the text on the narrow-label ladder, Volt's type, scrolling past `WidgetTooltip.tallest`.
struct WidgetTooltipBubble: View {
    let text: String
    var short: String? = nil
    @State private var textHeight: CGFloat = 0

    var body: some View {
        let shownRung = WidgetTooltip.rung(text, short: short, width: WidgetTooltip.wordWidth)
        ScrollView(.vertical) {
            Text(shownRung.text)
                // Volt's type spec, so the tooltip follows Settings › Text size as well as Dynamic Type (#839 r1).
                .font(VoltTypeSpec(VoltType.rowValue.weight, VoltType.rowValue.size * shownRung.scale, VoltType.rowValue.style).font)
                .foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 290, alignment: .leading)
                .padding(16)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: WidgetTooltip.height(textHeight))
        .presentationCompactAdaptation(.popover)
        .accessibilityIdentifier("widget-tooltip")
    }
}

/// A control with Android's tooltip (a clickable View with setTooltipText): a tap acts, a long press shows `tooltip`
/// (none: no long press). The tap and the long press are one view's two gestures, as Home's quick actions are
/// (CleanQuickActions), rather than a Button carrying a long press of its own. VoiceOver hears a button named `label`,
/// dimmed when off; a tap while off does nothing (`tapShowsTooltip`: it shows the tooltip, as Android's Add widget at the
/// limit does).
struct WidgetTooltipControl: ViewModifier {
    let label: String
    let tooltip: String?
    var enabled = true
    var tapShowsTooltip = false
    let action: () -> Void
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
            .disabled(!enabled)
            .contentShape(Rectangle())
            .onTapGesture(perform: tap)
            .onLongPressGesture { if tooltip != nil { shown = true } }
            .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
                WidgetTooltipBubble(text: tooltip ?? "")
            }
    }

    private func tap() {
        if tapShowsTooltip, tooltip != nil { shown = true } else if enabled { action() }
    }
}

extension View {
    /// The reading's name on a long press (Android's tooltip).
    func widgetTooltip(_ text: String, short: String? = nil) -> some View {
        modifier(WidgetTooltip(text: text, short: short))
    }

    /// `text` on a long press where there is one, else the view as it is.
    @ViewBuilder func widgetTooltip(optional text: String?, short: String? = nil) -> some View {
        if let text { widgetTooltip(text, short: short) } else { self }
    }

    /// A tap that acts and a long press that shows `tooltip` (WidgetTooltipControl).
    func widgetTooltipControl(_ label: String, tooltip: String?, enabled: Bool = true, tapShowsTooltip: Bool = false,
                              action: @escaping () -> Void) -> some View {
        modifier(WidgetTooltipControl(label: label, tooltip: tooltip, enabled: enabled, tapShowsTooltip: tapShowsTooltip, action: action))
    }
}

// MARK: Buttons with a tooltip (parity A19)

/// What a long press does to the tap that ends it: Android's long click shows the tooltip and the lift then clicks
/// nothing. `began` at each touch, `longPressed` when the hold completes, and `tap` (on the lift) says whether to act.
struct TooltipTap: Equatable {
    /// Android's long-press time as the other tooltips here take it (onLongPressGesture's default).
    static let hold: Double = 0.5
    private(set) var held = false
    mutating func began() { held = false }
    mutating func longPressed() { held = true }
    /// Whether this lift acts: not after a long press, which it ends.
    mutating func tap() -> Bool {
        defer { held = false }
        return !held
    }
}

/// A Button with Android's tooltip (View.setTooltipText on a clickable view): a tap acts with the button's own press
/// look (its ButtonStyle, set around it as usual); a long press shows `tooltip` in the Widgets popover and doesn't act.
/// VoiceOver hears the button named `name` (else its label's own words) and, where the tooltip says more than that
/// name, the tooltip as its hint (the status line: "Connection details"; #1062 r1).
struct TooltipButton<Label: View>: View {
    let tooltip: String
    /// The button's spoken name, where the caller has one; a tooltip that only repeats it isn't spoken again.
    var name: String? = nil
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var shown = false
    @State private var tap = TooltipTap()
    @GestureState private var down = false

    var body: some View {
        Button {
            if tap.tap() { action() }
        } label: {
            label()
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: TooltipTap.hold)
            .updating($down) { _, state, _ in state = true }
            .onEnded { _ in
                tap.longPressed()
                shown = true
            })
        .onChange(of: down) { (_: Bool, now: Bool) in if now { tap.began() } }
        .popover(isPresented: $shown, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            WidgetTooltipBubble(text: tooltip)
        }
        .modifier(TooltipSpoken(name: name, hint: TooltipButton.hint(tooltip: tooltip, name: name)))
    }

    /// The hint VoiceOver hears: the tooltip, unless the button's name already says it ("Service, maintenance due" with
    /// the tooltip "Service" is heard once).
    static func hint(tooltip: String, name: String?) -> String? {
        tooltip.isEmpty || name?.hasPrefix(tooltip) == true ? nil : tooltip
    }
}

/// TooltipButton's spoken name and hint, each only where there is one.
private struct TooltipSpoken: ViewModifier {
    let name: String?
    let hint: String?

    func body(content: Content) -> some View {
        switch (name, hint) {
        case let (name?, hint?): content.accessibilityLabel(name).accessibilityHint(hint)
        case let (name?, nil): content.accessibilityLabel(name)
        case let (nil, hint?): content.accessibilityHint(hint)
        case (nil, nil): content
        }
    }
}
