// Where a search result lands (MainActivity.revealAnchor and HubSearchScreen.flash): the page it opens brings the
// result's row on screen, a third of the way down, and the row flashes once with the accent (900 ms; none with Reduce
// Motion, the row is already on screen). A row is found by its search anchor (.searchAnchor), the id Android's view tag
// is (HubSearchTables, a control's feature key, a reading's key). Nothing happens when the page doesn't show the row.
//
// Pages built on VoltPage get this for free: AreaRegistry tells each page its id (\.searchPage), and VoltPage scrolls
// to an anchor asked for that page.

import SwiftUI
import VoltKit

@MainActor
final class SearchLanding: ObservableObject {
    static let shared = SearchLanding()

    struct Landing: Equatable {
        let page: String
        let anchor: String
    }

    /// The row a result asked its page to bring on screen, until that page has done it.
    @Published private(set) var pending: Landing?
    /// The row flashing now.
    @Published private(set) var flashing: String?
    /// What Search's field holds, kept here so a rebuilt page stack (Text size, Language, Time format) keeps the query,
    /// as Back from a result does; every fresh open starts empty (startFresh).
    var query = ""
    private var flashRun = 0

    /// MainActivity.revealAnchor's duration and delay: one soft 900 ms flash, once the page has been laid out.
    static let flashSeconds = 0.9
    static let settleSeconds = 0.35

    /// A fresh open of Search (Home's button, the All sheet's row, the Search settings shortcut): an empty field with the
    /// keyboard up, as MainActivity.openSearch's focusPageSearch (round 1 F01, round 2 F01).
    func startFresh() { query = "" }

    func ask(page: String, anchor: String?) { pending = anchor.map { Landing(page: page, anchor: $0) } }

    /// The control whose try sheet Experimental controls opens once it is on screen (HubNav.Args.inspect: a Scooter
    /// page's Experimental entry, a Home tile, a search result); taken once.
    private(set) var inspect: String?
    func askInspect(_ key: String) { inspect = key }
    func takeInspect() -> String? { defer { inspect = nil }; return inspect }

    /// A reading result's key, for Data to show that row alone (HubNav.Args.reading); taken once.
    private(set) var reading: String?
    func askReading(_ key: String) { reading = key }
    func takeReading() -> String? { defer { reading = nil }; return reading }

    /// The anchor asked for this page, now taken (each landing happens once).
    func take(_ page: String?) -> String? {
        guard let page, let pending, pending.page == page else { return nil }
        self.pending = nil
        return pending.anchor
    }

    func flash(_ anchor: String, reduceMotion: Bool) {
        guard !reduceMotion else { return }
        flashRun += 1
        let run = flashRun
        flashing = anchor
        DispatchQueue.main.asyncAfter(deadline: .now() + SearchLanding.flashSeconds) { [weak self] in
            guard let self, self.flashRun == run else { return }
            self.flashing = nil
        }
    }

    /// The anchors drawn now, by page (tests: every index entry's row is on its page).
    private(set) var drawn: [String: Set<String>] = [:]
    func appeared(_ page: String?, _ anchor: String) { drawn[page ?? "", default: []].insert(anchor) }
    func gone(_ page: String?, _ anchor: String) { drawn[page ?? ""]?.remove(anchor) }
    func forgetDrawnForTests() { drawn = [:] }
}

private struct SearchPageKey: EnvironmentKey { static let defaultValue: String? = nil }

extension EnvironmentValues {
    /// The page (its Route's page id) a view is drawn in: AreaRegistry.view(for:) sets it.
    var searchPage: String? {
        get { self[SearchPageKey.self] }
        set { self[SearchPageKey.self] = newValue }
    }
}

extension View {
    /// Marks a row as the place a search result lands on (its Android view tag or key); nil marks nothing.
    func searchAnchor(_ id: String?) -> some View { modifier(SearchAnchorMark(id: id)) }
}

private struct SearchAnchorMark: ViewModifier {
    let id: String?
    init(id: String?) { self.id = id }
    @ObservedObject private var landing = SearchLanding.shared
    @Environment(\.searchPage) private var page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let id {
            content
                .overlay {
                    // HubSearchScreen.flash: the accent at alpha 70 over the row, 10 pt corners, in and out.
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(VoltPalette.accent.opacity(70.0 / 255))
                        .opacity(landing.flashing == id ? 1 : 0)
                        .animation(.easeInOut(duration: SearchLanding.flashSeconds / 2), value: landing.flashing == id)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .id(id)
                .onAppear { landing.appeared(page, id) }
                .onDisappear { landing.gone(page, id) }
        } else {
            content
        }
    }
}

/// VoltPage's part: once the page is laid out, scroll the row asked for to a third of the way down and flash it.
struct SearchLandingScroll: ViewModifier {
    let proxy: ScrollViewProxy
    init(proxy: ScrollViewProxy) { self.proxy = proxy }
    @ObservedObject private var landing = SearchLanding.shared
    @Environment(\.searchPage) private var page
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.task(id: landing.pending) {
            guard landing.pending?.page == page, page != nil else { return }
            try? await Task.sleep(for: .seconds(SearchLanding.settleSeconds))
            guard let anchor = landing.take(page) else { return }
            guard landing.drawn[page ?? ""]?.contains(anchor) == true else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { proxy.scrollTo(anchor, anchor: UnitPoint(x: 0.5, y: 1.0 / 3)) }
            try? await Task.sleep(for: .seconds(reduceMotion ? 0 : 0.3))
            landing.flash(anchor, reduceMotion: reduceMotion)
        }
    }
}
