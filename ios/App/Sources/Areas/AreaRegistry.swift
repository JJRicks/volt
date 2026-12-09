// Registration points (PHASE19, item 1): each area of the app (Settings, Service, Controls, Data, a subject's pages)
// declares its pages, its Home subject, its root sheets and its render scenes in its own file, as a subclass of
// VoltArea. AreaRegistry finds every subclass when the app starts, so a new area adds files and touches no shared one
// (VoltApp.swift, RenderSetup.swift, the Home screen). An area's model state lives in an AppModel+<Area>.swift
// extension (AppModel.areaObject for state of its own).

import ObjectiveC
import SwiftUI
import VoltKit

/// One area of the app. Subclass it (a final class in the area's own file) and override register.
class VoltArea: NSObject {
    class func register(_ r: AreaRegistry) {}
}

/// A page in the navigation stack: its HubPages id (or an iPhone page's own id) and, for pages about one item, its id.
struct Route: Hashable {
    let page: String
    let item: String?

    init(_ page: String, item: String? = nil) {
        self.page = page
        self.item = item
    }
}

final class AreaRegistry {
    static let shared: AreaRegistry = {
        let r = AreaRegistry()
        for area in AreaRegistry.areas() { area.register(r) }
        return r
    }()

    /// What Home's subject list shows for a subject (HubPages.SUBJECTS): the page it opens, its summary, its dot.
    struct Subject {
        let route: Route
        let summary: (AppModel) -> String?
        let dot: (AppModel) -> Bool
    }

    private var pages: [String: (Route) -> AnyView] = [:]
    /// Pages that draw their own header and back (setup's steps, Search): no PageHeaderChrome.
    private var ownHeaders: Set<String> = []
    private(set) var subjects: [String: Subject] = [:]
    private var roots: [(AnyView) -> AnyView] = []

    /// A page: the view a Route with this page id opens. Every page gets Android's fixed header (PageHeaderChrome: the
    /// back link above it, no navigation bar) unless it draws its own (`ownHeader`: setup's steps, Search).
    func page<V: View>(_ id: String, ownHeader: Bool = false, @ViewBuilder _ view: @escaping (Route) -> V) {
        precondition(pages[id] == nil, "Two areas register the page " + id)
        pages[id] = { AnyView(view($0)) }
        if ownHeader { ownHeaders.insert(id) }
    }

    /// Whether a page gets the fixed header and back link (PageHeaderChrome).
    func hasPageHeader(_ id: String) -> Bool { hasPage(id) && !ownHeaders.contains(id) }

    /// Every registered page id (tests: each one's back link has words).
    var pageIDs: [String] { pages.keys.sorted() }

    /// A Home subject (a HubPages subject id): where its row leads, its one-line summary (nil: none) and its dot.
    func subject(_ id: String, opens route: Route, summary: @escaping (AppModel) -> String? = { _ in nil },
                 dot: @escaping (AppModel) -> Bool = { _ in false }) {
        precondition(subjects[id] == nil, "Two areas register the subject " + id)
        subjects[id] = Subject(route: route, summary: summary, dot: dot)
    }

    /// Something presented over the whole app (a sheet the page stack's rebuilds mustn't close).
    func root<V: View>(@ViewBuilder _ wrap: @escaping (AnyView) -> V) {
        roots.append { AnyView(wrap($0)) }
    }

    func view(for route: Route) -> AnyView {
        guard let make = pages[route.page] else { return AnyView(EmptyView()) }
        let page = ownHeaders.contains(route.page) ? make(route) : AnyView(make(route).modifier(PageHeaderChrome(route: route)))
        // The page's id, for the rows a search result lands on (SearchLanding).
        return AnyView(page.environment(\.searchPage, route.page))
    }

    func hasPage(_ id: String) -> Bool { pages[id] != nil }

    /// The stack a tap reaches a page by: each page from Home down to it that the iPhone has. Nil for Home, an unknown
    /// id, or a page the iPhone doesn't have.
    func stack(to page: String) -> [Route]? {
        guard page != HubPages.home, HubPages.known(page), hasPage(page) else { return nil }
        return HubPages.path(page).dropFirst().filter { hasPage($0) }.map { Route($0) }
    }

    func wrapRoot(_ content: AnyView) -> AnyView { roots.reduce(content) { $1($0) } }

    #if DEBUG
    /// -VoltOpen <HubPages id> (DEBUG only): the page to push once the app is up, on its real connection, for screenshots
    /// from a Mac (devicectl) without a tap. Ignored in a render (-voltRender) and a sweep (-VoltHardwareSweep) launch;
    /// it only navigates: nothing is sent, changed, started or dismissed. An unknown or hidden page leaves Home.
    static func openOnLaunch(_ arguments: [String] = ProcessInfo.processInfo.arguments) -> String? {
        guard !arguments.contains("-voltRender"), !arguments.contains("-VoltHardwareSweep"),
              let at = arguments.firstIndex(of: "-VoltOpen"), at + 1 < arguments.count else { return nil }
        return arguments[at + 1]
    }

    /// What a render's model starts with besides its settings (RenderSetup.makeModel): where its rides are kept, and
    /// what to do to the model once it exists (before any page opens).
    struct ModelOptions {
        var ridesRoot: URL? = nil
        var prepareModel: ((AppModel) -> Void)? = nil
        /// The saved list's stored bytes the model starts with (nil: none), such as a held list's.
        var scooterList: Data? = nil
    }

    /// A render scene (RenderSetup): which -voltRender names it takes, whether the model starts with the render's two
    /// saved scooters, the model's options, and what it opens.
    struct Scene {
        let matches: (String) -> Bool
        let savedScooters: Bool
        let options: (String) -> ModelOptions
        let prepare: (String, AppModel, Router) -> Void
    }
    private(set) var scenes: [Scene] = []

    func scene(_ names: [String], savedScooters: Bool = false, options: @escaping (String) -> ModelOptions = { _ in ModelOptions() },
               _ prepare: @escaping (String, AppModel, Router) -> Void) {
        scenes.append(Scene(matches: { names.contains($0) }, savedScooters: savedScooters, options: options, prepare: prepare))
    }

    func scene(where matches: @escaping (String) -> Bool, savedScooters: Bool = false,
               options: @escaping (String) -> ModelOptions = { _ in ModelOptions() }, _ prepare: @escaping (String, AppModel, Router) -> Void) {
        scenes.append(Scene(matches: matches, savedScooters: savedScooters, options: options, prepare: prepare))
    }

    func scene(named screen: String) -> Scene? {
        let found = scenes.filter { $0.matches(screen) }
        precondition(found.count <= 1, "Two render scenes take " + screen)
        return found.first
    }
    #endif

    /// Every VoltArea subclass in the app, by class name (so registration runs in the same order every launch).
    static func areas() -> [VoltArea.Type] {
        var found: [VoltArea.Type] = []
        // The runtime's own walk of this image's subclasses of VoltArea: no class of anyone else's is touched (copying the
        // whole class list retains every class, which some system classes don't allow).
        for cls in objc_enumerateClasses(subclassing: VoltArea.self) where cls != VoltArea.self {
            if let area = cls as? VoltArea.Type { found.append(area) }
        }
        return found.sorted { NSStringFromClass($0) < NSStringFromClass($1) }
    }
}
