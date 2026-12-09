// Search (HubPages.SEARCH): Home's search button opens it (Views/Search). Its render scenes: the empty page and a query's
// results on the simulated UT5 MAX with the render rides (synthetic, no GPS).

import SwiftUI
import VoltKit

extension Route {
    /// HubPages.SEARCH: the search page.
    static let search = Route(HubPages.search)
}

final class SearchArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        // Search has its own field and Cancel at the top (HubSearch), no page header.
        r.page(Route.search.page, ownHeader: true) { _ in SearchPage() }
        #if DEBUG
        let ridesRoot = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-search-rides", isDirectory: true)
        r.scene(where: { $0 == "search" || $0.hasPrefix("search@") }, savedScooters: true, options: { _ in
            try? FileManager.default.removeItem(at: ridesRoot)
            return AreaRegistry.ModelOptions(ridesRoot: ridesRoot) { _ in RenderRides.seedHistory(ridesRoot) }
        }) { s, model, router in
            // search@<query>: the results for that query, the simulation connected; "search": the empty page.
            SearchPage.renderQuery = s.contains("@") ? String(s[s.index(after: s.firstIndex(of: "@")!)...]) : ""
            model.rides.open()
            model.startSimulation()
            router.path = [.search]
        }
        #endif
    }
}

/// The page: the search screen, watching the rides so their list joins the results once read.
struct SearchPage: View {
    @EnvironmentObject private var model: AppModel
    #if DEBUG
    nonisolated(unsafe) static var renderQuery = ""
    #endif

    var body: some View {
        #if DEBUG
        HubSearchScreen(rides: model.rides, initialQuery: SearchPage.renderQuery, focusOnOpen: RenderSetup.current == nil)
        #else
        HubSearchScreen(rides: model.rides)
        #endif
    }
}
