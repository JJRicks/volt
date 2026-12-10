// Building blocks for the Android look on every screen (Ui.java's tiles, buttons and type): a page with Volt's
// background and a Saira title fixed above its scroll, rounded surface cards, the red primary button, the icon square,
// the Simulation banner. The page header's back link is PageHeader's; the push between pages, sheets, safe areas,
// Dynamic Type and permission prompts stay iOS's own.

import SwiftUI
import UIKit
import VoltKit

/// A scrolling page in Volt's colours with a big Saira title, and an optional pinned bottom button (Android's
/// "Continue" / "Save and continue"). The title (and the connection line above it) stays fixed above the scroll while the
/// page scrolls, as Android's header does (MainActivity.makeCompactHeader: the header above `pageFrame`); the subtitle
/// scrolls with the page, as Android's page text does.
struct VoltPage<Content: View, Bottom: View>: View {
    let title: String
    var subtitle: String? = nil
    /// The page's HubPages id: its header shows the connection line while the scooter isn't connected
    /// (HubPages.headerConnectionLine; never on Settings). nil: no line (setup screens, sheets).
    var page: String? = nil
    /// A title drawn by the page itself (Data's Live Stats title with its live dot), fixed in place of `title`.
    var titleView: AnyView? = nil
    @ViewBuilder let content: Content
    @ViewBuilder let bottom: Bottom
    /// The routed page's id (AreaRegistry), for the column cap when `page` isn't given.
    @Environment(\.searchPage) private var routedPage
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The on-screen keyboard is up (a form's field has focus).
    @State private var keyboardUp = false

    /// PageColumn (hub layout plan 1.11): on a wide window a capped page keeps to a 640 pt column, grown with the text
    /// (Volt's Text size times the iPhone's), centred with its title; Home, Data, All rides and Maintenance keep the window.
    /// Nil: no cap. A phone is narrower than the column, so only the iPhone Duo open (and iPhone Mirroring) sees it.
    private var columnMax: CGFloat? { VoltPageColumn.maxWidth(page: page ?? routedPage, typeSize: typeSize) }

    var body: some View {
        let shows = VoltPageHeader.shows(title: title, page: page, titleView: titleView)
        let scrolls = shows && VoltPageHeader.scrolls(accessibilityText: typeSize.isAccessibilitySize, keyboardUp: keyboardUp)
        // A search result's row is brought on screen and flashed (SearchLanding).
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                if scrolls { VoltPageHeader(title: title, page: page, titleView: titleView) }
                if let subtitle {
                    Text(subtitle)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                        .padding(.bottom, 6)
                }
                content
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            // HubPages.PAGE_TOP_DP: the scroll's own room under the header.
            .padding(.top, VoltPageHeader.scrollTop)
            // The content keeps to the column, centred; the scroll view and the page's background keep the window.
            .pageColumn(columnMax)
            // The page's top, where PageTopReset scrolls (a background: it takes no room).
            .background(alignment: .top) { Color.clear.frame(height: 1).id(PageTop.topAnchor) }
            .padding(.bottom, 24)
        }
        .modifier(SearchLandingScroll(proxy: proxy))
        // Asked to show from its top (PageTop: Data from Service's Diagnostics row, or after Live Stats' return expired).
        .modifier(PageTopReset(page: page ?? routedPage, proxy: proxy))
        }
        .scrollDismissesKeyboard(.interactively)
        // Fixed above the scroll: the page scrolls under it, never moving it.
        .safeAreaInset(edge: .top, spacing: 0) {
            if shows && !scrolls {
                VoltPageHeader(title: title, page: page, titleView: titleView)
                    .padding(.horizontal, VoltMetrics.pageSide)
                    .pageColumn(columnMax)
                    .background(VoltPalette.background)
            }
        }
        // Only a page with a bottom button gets the inset: an empty one takes the whole height left under the header (an
        // EmptyView's padding and frame are greedy there), which leaves the scroll no visible room, and SwiftUI then
        // draws none of the page under a fixed title.
        .modifier(VoltPageBottom(shows: Bottom.self != EmptyView.self) {
            bottom
                .padding(.horizontal, VoltMetrics.pageSide)
                .pageColumn(columnMax)
                .padding(.bottom, 8)
                .background(VoltPalette.background)
        })
        .background(VoltPalette.background.ignoresSafeArea())
        .toolbarBackground(VoltPalette.background, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
    }
}

extension VoltPage where Bottom == EmptyView {
    init(title: String, subtitle: String? = nil, page: String? = nil, titleView: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.page = page
        self.titleView = titleView
        self.content = content()
        self.bottom = EmptyView()
    }
}

/// VoltPage's pinned bottom button (Android's "Continue"), when it has one.
private struct VoltPageBottom<Bar: View>: ViewModifier {
    let shows: Bool
    @ViewBuilder let bar: () -> Bar

    func body(content: Content) -> some View {
        if shows { content.safeAreaInset(edge: .bottom) { bar() } } else { content }
    }
}

/// VoltPage's fixed part (Android's header under its back link): the connection line, then the 24 pt title 2 pt down,
/// 6 pt above the scroll. Nothing to show (a ride's details, whose heading is its own): no room at all.
struct VoltPageHeader: View {
    let title: String
    let page: String?
    var titleView: AnyView? = nil

    /// MainActivity.addPageTitle's 2 dp over the title, the header's 6 dp under it, and the scroll's own 6 dp
    /// (HubPages.PAGE_TOP_DP).
    static let titleTop: CGFloat = 2
    static let bottom: CGFloat = 6
    static let scrollTop: CGFloat = 6

    /// Whether there is anything to fix above the page.
    static func shows(title: String, page: String?, titleView: AnyView?) -> Bool {
        page != nil || !title.isEmpty || titleView != nil
    }

    /// #1051 r1 P3b (iPhone only; Android pins its header at every size): at the accessibility text sizes with the
    /// keyboard up, the title scrolls with the page instead, so the pinned title, the keyboard and a pinned button
    /// don't leave a form's field (setup's account number, Add a scooter's owner key) a sliver. Any other time it's fixed.
    static func scrolls(accessibilityText: Bool, keyboardUp: Bool) -> Bool { accessibilityText && keyboardUp }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let page { PageConnectionLineView(page: page) }
            if let titleView {
                titleView.padding(.top, Self.titleTop)
            } else if !title.isEmpty {
                Text(title)
                    .font(VoltType.pageTitle.font)
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Self.titleTop)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, title.isEmpty && titleView == nil ? 0 : Self.bottom)
        .background(GeometryReader { g in
            Color.clear.preference(key: PageHeaderFrameKey.self, value: g.frame(in: .global))
        })
    }
}

/// Where VoltPage's fixed header sits on screen (tests: it stays put while the page scrolls).
struct PageHeaderFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

/// The text scale the page column grows with (Ui.wideLayout's textScale * fontScale): Volt's Text size times the
/// iPhone's text size, read as Dynamic Type's body scale.
enum VoltPageColumn {
    /// The column's widest for a page (PageColumn.maxDp at the text scale), nil for a page that keeps the window.
    static func maxWidth(page: String?, typeSize: DynamicTypeSize) -> CGFloat? {
        guard PageColumn.capped(page) else { return nil }
        return CGFloat(PageColumn.maxDp(textScale: textScale(typeSize)))
    }

    static func textScale(_ typeSize: DynamicTypeSize) -> Float {
        TextScale.combined(voltTextSize: Float(VoltTextScale.factor), systemScale: Float(systemScale(typeSize)))
    }

    /// The iPhone's text size as a scale (Android's fontScale): the body font's size against its default (17 pt), so
    /// 19/17 at xLarge and 21/17 at xxLarge. Not UIFontMetrics.scaledValue(for: 1), which rounds to the display's pixels
    /// (1 at xLarge, 1.33 at xxLarge and xxxLarge on a 3x screen).
    static func systemScale(_ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let body: CGFloat = UIFont.preferredFont(forTextStyle: .body, compatibleWith: traits).pointSize
        let base: CGFloat = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).pointSize
        return body / max(1, base)
    }
}

extension View {
    /// The page column (MainActivity's page side padding): this content keeps to `max`, centred, while the frame around
    /// it takes the window, so the scroll view, its background and the gutters (which scroll the page) stay full width.
    /// Nil: the window. On a phone, narrower than any column, nothing moves.
    func pageColumn(_ max: CGFloat?) -> some View {
        frame(maxWidth: max ?? .infinity).frame(maxWidth: .infinity)
    }
}

/// The red full-width button (disabled: raised grey, as Android's).
struct VoltPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(enabled ? Color.white : VoltPalette.muted)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .fill(enabled ? VoltPalette.accent : VoltPalette.raised))
            .voltPress(configuration.isPressed, tint: VoltPress.primaryTint)
    }
}

/// Android's destructive button (Ui.dangerButton, Ui.java:280-286): the danger red's words, no fill, a 1 dp outline in
/// the danger red at 110/255, 14 pt corners, the danger ripple; dim words while disabled.
struct VoltDangerButtonStyle: ButtonStyle {
    /// Ui.dangerButton's outline alpha, out of 255.
    static let outlineAlpha = 110.0 / 255
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(enabled ? VoltPalette.danger : VoltPalette.muted)
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .strokeBorder(VoltPalette.danger.opacity(VoltDangerButtonStyle.outlineAlpha), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous))
            .voltPress(configuration.isPressed, tint: VoltPress.dangerTint)
    }
}

/// A rounded card on Volt's surface colour; `outlined` draws Android's hairline. `clips` keeps edge-to-edge rows inside
/// the card's corners, so a first or last row's press tint follows the card's outline as Android's ripple does.
struct VoltCard<Content: View>: View {
    var padding: CGFloat = VoltMetrics.cardPadding
    var outlined = false
    var clips = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
            .modifier(VoltCardClip(on: clips))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
                .strokeBorder(outlined ? VoltPalette.outline : .clear, lineWidth: 1))
    }
}

/// VoltCard's `clips`: the card's corners clip its content only when asked, so other cards keep drawing as before.
private struct VoltCardClip: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.clipShape(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous))
        } else {
            content
        }
    }
}

/// Android's rounded icon square (Ui.iconSquare: a 17 dp glyph in a square of the page colour).
struct VoltIconSquare: View {
    let symbol: String
    var tint: Color = VoltPalette.accentText
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = VoltMetrics.rowIcon

    var body: some View {
        Image(systemName: symbol)
            .voltSymbol(17)
            .foregroundStyle(tint)
            .frame(width: side, height: side)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous).fill(VoltPalette.background))
            .accessibilityHidden(true)
    }
}

/// A small rounded label ("Current", "Recommended").
struct VoltPill: View {
    let text: String
    var tinted = false

    var body: some View {
        Text(text)
            .font(VoltType.pill.font)
            .padding(.horizontal, VoltMetrics.pillPaddingHorizontal).padding(.vertical, VoltMetrics.pillPaddingVertical)
            .foregroundStyle(tinted ? VoltPalette.accentText : VoltPalette.text)
            .background(Capsule().fill(tinted ? VoltPalette.accent.opacity(0.14) : VoltPalette.raised))
            .overlay(Capsule().strokeBorder(tinted ? .clear : VoltPalette.outline, lineWidth: 1))
    }
}

/// Android's "Simulation · Exit" band (MainActivity's simulationNotice): full width, fixed above every page (not in its
/// scroll), at least 48 pt tall, its 12 pt bold words centred in white on the accent; a tap leaves the simulation and the
/// page stays where it is.
struct SimulationBand: View {
    let exit: () -> Void

    var body: some View {
        Button(action: exit) {
            Text(L.simulationBanner)
                .font(VoltType.banner.font)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 48)
                // Under the status bar, not behind it: Android's band starts below the system bar.
                .background(VoltPalette.accent, ignoresSafeAreaEdges: [])
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(L.simulationBannerAccessibility)
        .accessibilityIdentifier("simulation-banner")
    }
}
