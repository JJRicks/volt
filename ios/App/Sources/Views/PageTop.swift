// A page asked to show from its top (Android's scrollPositions.put(page, 0)). Each page keeps its own scroll while it
// stays in the stack, as on Android. Android resets Data's to 0 in these places only, and the iPhone asks here in the same
// places:
//   - MainActivity.openDiagnostics: Service's Diagnostics & connection activity row (ServiceDiagnosticsRow.open);
//   - expireStatsSection, whenever it finds Live Stats' return expired: Data opened again, or Volt back in front over
//     Data or Data & history, after its ten seconds away (DataChoices.expireSection);
//   - openSearchResult's reading: the iPhone's search opens a new Data, which starts at its top anyway.
// VoltPage draws its scroll view afresh, at its top, when its page was asked for: at once while it is in the stack, or as
// it shows again. A page drawn for the first time is at its top already, so it only takes the ask.

import SwiftUI

@MainActor
final class PageTop: ObservableObject {
    static let shared = PageTop()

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

/// VoltPage's part: the page's scroll view drawn afresh (so at its top) when PageTop asks for this page.
struct PageTopReset: ViewModifier {
    let page: String?
    @ObservedObject private var top = PageTop.shared
    /// The scroll view's identity: a new one starts at its top.
    @State private var fresh = 0
    /// Whether the page has shown before. A first showing is at its top already.
    @State private var shown = false

    init(page: String?) { self.page = page }

    func body(content: Content) -> some View {
        content
            .id(fresh)
            // In the stack, under another page: reset at once.
            .onChange(of: top.pending) { if shown, top.take(page) { fresh += 1 } }
            // Shown (again): an ask left for it is taken here.
            .onAppear {
                if top.take(page), shown { fresh += 1 }
                shown = true
            }
    }
}
