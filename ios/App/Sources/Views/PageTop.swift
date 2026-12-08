// A page asked to show from its top (Android's scrollPositions.put(page, 0)). Each page keeps its own scroll while it
// stays in the stack, as on Android. Android resets Data's to 0 in these places only, and the iPhone asks here in the same
// places:
//   - MainActivity.openDiagnostics: Service's Diagnostics & connection activity row (ServiceDiagnosticsRow.open);
//   - expireStatsSection, whenever it finds Live Stats' return expired: Data opened again, or Volt back in front over
//     Data or Data & history, after its ten seconds away (DataChoices.expireSection);
//   - openSearchResult's reading: the iPhone's search opens a new Data, which starts at its top anyway.
// VoltPage scrolls to its top when its page is asked for, keeping everything on it (Android only scrolls): at once while
// it is on screen, or as it shows again. A page drawn for the first time is at its top already, so it only takes the ask.

import SwiftUI

@MainActor
final class PageTop: ObservableObject {
    static let shared = PageTop()

    /// VoltPage's top: the id PageTopReset scrolls to.
    nonisolated static let topAnchor = "volt-page-top"

    /// The page (its HubPages id) to show from its top, until that page takes it.
    @Published private(set) var pending: String?

    func ask(_ page: String) { pending = page }

    /// The same ask from code that isn't on the main actor (DataChoices.expireSection): at once on the main thread,
    /// else queued to it.
    nonisolated static func ask(_ page: String) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { PageTop.shared.ask(page) }
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated { PageTop.shared.ask(page) } }
        }
    }

    /// Whether this page was asked for; the ask is taken (once).
    func take(_ page: String?) -> Bool {
        guard let page, pending == page else { return false }
        pending = nil
        return true
    }
}

/// VoltPage's part: the page scrolled to its top, nothing rebuilt (Android only scrolls: scrollTo(0,0), resetScroll),
/// when PageTop asks for this page. On screen, at once. Under another page, the ask waits for the page to show again: a
/// scroll view out of sight isn't scrolled reliably.
struct PageTopReset: ViewModifier {
    let page: String?
    let proxy: ScrollViewProxy
    @ObservedObject private var top = PageTop.shared
    /// Whether the page has shown before. A first showing is at its top already.
    @State private var shown = false
    /// Whether the page is on screen now (between its onAppear and onDisappear).
    @State private var onScreen = false

    init(page: String?, proxy: ScrollViewProxy) {
        self.page = page
        self.proxy = proxy
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: top.pending) { if onScreen, top.take(page) { toTop() } }
            .onAppear {
                if top.take(page), shown { toTop() }
                shown = true
                onScreen = true
            }
            .onDisappear { onScreen = false }
    }

    private func toTop() {
        proxy.scrollTo(PageTop.topAnchor, anchor: .top)
    }
}
