// A page's fixed header, as Android's (MainActivity.makeCompactHeader, :1936): above the page's scroll, never in it, a
// back link naming the page under it ("‹ Home", or the parent's name: backLink, :2027) and, from VoltPage, the
// connection line and the page's title. The owner's call (Dec 9, D1): this replaces iOS's glass back circle and the title
// that scrolled away. The push between pages and the edge swipe back stay iOS's own (IOS-ANDROID-DIFFERENCES.md).

import SwiftUI
import VoltKit

/// The rules behind the header's back link.
enum PageHeader {
    /// The page a routed page goes back to: the one under it in the stack, Home for the first. Nil once the route has
    /// left the stack (the page is on its way out).
    static func parent(of route: Route, in path: [Route]) -> String? {
        guard let at = path.lastIndex(of: route) else { return nil }
        return at == 0 ? HubPages.home : path[at - 1].page
    }

    /// The back link's words for a parent page: its title as that page shows it (HubText.title on Android); the iPhone's
    /// own pages under Add a scooter and Battery's history give theirs here.
    static func title(_ page: String) -> String {
        if let title = HubPages.title(page) { return title }
        switch page {
        case Route.add.page: return L.findTitle
        case Route.addKeyPage: return L.enterOwnerKey
        case Route.addAccountPage: return SetupText.accountTitle
        case Route.chargeRecordingsPage: return L.chargeHistoryTitle
        case Route.chargeRecordingPage: return L.chargeRecordingTitle
        default: return HubPages.title(HubPages.home) ?? ""
        }
    }

    /// The back link's narrow label ladder (#1051 r1 P3a; the owner's rule): the parent's full name on one line, else
    /// its short name (Home's subjects have one, HubText.shortTitle) when that differs, else the arrow alone. Never a
    /// name cut short or broken mid-word; VoiceOver always hears the full name.
    static func rungs(_ page: String) -> [String] {
        let full = title(page)
        var rungs = [full]
        if let short = HubPages.shortTitle(page), !short.isEmpty, short != full { rungs.append(short) }
        rungs.append("")
        return rungs
    }

    /// What VoiceOver reads for the link: "Back to <page>" (HubText.backTo).
    static func spoken(_ title: String) -> String { TextCatalog.string("hub_back_to", title) }

    /// Back from a routed page: it and anything above it leave the stack (Android's navigateBack).
    static func back(from route: Route, path: inout [Route]) {
        guard let at = path.lastIndex(of: route) else { return }
        path.removeSubrange(at...)
    }

    /// The back row's sizes (MainActivity.makeCompactHeader and backLink): 10 above it, a 48 tall row, a 16 glyph and
    /// 4 before the words, 10 after them.
    static let top: CGFloat = 10
    static let rowHeight: CGFloat = 48
    static let glyph: CGFloat = 16
    static let glyphGap: CGFloat = 4
    static let trailing: CGFloat = 10
}

/// A routed page's frame (AreaRegistry.view(for:)): the back link fixed above it, the navigation bar hidden (its glass
/// back circle goes), and the edge swipe back kept (iOS turns it off with the bar hidden).
struct PageHeaderChrome: ViewModifier {
    let route: Route

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) { PageBackLink(route: route) }
            .toolbar(.hidden, for: .navigationBar)
            .background(SetupSwipeBack(enabled: true).frame(width: 0, height: 0))
    }
}

/// "‹ Home": Android's back link, in the accent, 13.5 pt medium after its 16 pt arrow, in a 48 pt row.
struct PageBackLink: View {
    let route: Route
    @EnvironmentObject private var router: Router
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The parent while the route was in the stack, so the words stay put while the page leaves.
    @State private var shown: String?

    var body: some View {
        let found = PageHeader.parent(of: route, in: router.path)
        let parent = found ?? shown ?? HubPages.home
        let title = PageHeader.title(parent)
        Button { PageHeader.back(from: route, path: &router.path) } label: {
            // The first rung that fits on one line, whole (PageHeader.rungs).
            ViewThatFits(in: .horizontal) {
                ForEach(Array(PageHeader.rungs(parent).enumerated()), id: \.offset) { _, words in
                    rung(words)
                }
            }
            .foregroundStyle(VoltPalette.accent)
            .frame(minHeight: PageHeader.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PageHeader.spoken(title))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("hub-back")
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, PageHeader.top)
        .padding(.horizontal, VoltMetrics.pageSide)
        .pageColumn(VoltPageColumn.maxWidth(page: route.page, typeSize: typeSize))
        // Opaque, up through the status bar: the page scrolls under the header, never through it.
        .background(VoltPalette.background.ignoresSafeArea(edges: .top))
        .onAppear { if let found { shown = found } }
        .onChange(of: found) { _, now in if let now { shown = now } }
    }

    /// One rung: the arrow, and the words (none: the arrow alone, with its 48 pt target) at their own width.
    private func rung(_ words: String) -> some View {
        HStack(spacing: 0) {
            VoltLineIcon(key: "back", size: PageHeader.glyph, fallback: "chevron.left")
            if !words.isEmpty {
                Text(words)
                    .font(VoltType.backLink.font)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, PageHeader.glyphGap)
                    .padding(.trailing, PageHeader.trailing)
            }
        }
        .frame(minWidth: words.isEmpty ? PageHeader.rowHeight : nil, alignment: .leading)
    }
}
