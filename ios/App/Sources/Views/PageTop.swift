// A page asked to show from its top when it's opened again (MainActivity: scrollPositions.put(page, 0) before open).
// A page already in the stack keeps its scroll otherwise; one a link means to show fresh (Service's Diagnostics &
// connection activity row bringing back a Data page) asks here, and VoltPage draws its scroll view afresh, at its top,
// as it shows.

import SwiftUI

@MainActor
final class PageTop: ObservableObject {
    static let shared = PageTop()

    /// The page (its HubPages id) to show from the top the next time it appears.
    @Published private(set) var pending: String?

    func ask(_ page: String) { pending = page }

    /// Whether this page was asked for, now taken (once).
    func take(_ page: String?) -> Bool {
        guard let page, pending == page else { return false }
        pending = nil
        return true
    }
}
