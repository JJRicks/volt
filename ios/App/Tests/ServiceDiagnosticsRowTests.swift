// Service's Diagnostics & connection activity row (HubSubjects.DIAGNOSTICS, MainActivity.openDiagnostics): it opens Data
// on its Diagnostics section above Service, even after a long time away from Data, and Hub search finds it under Service
// by its name (HubText.pageRowTitles).
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class ServiceDiagnosticsRowTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!

    override func setUpWithError() throws {
        suite = "volt-service-diag-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The row opens Data above Service on Diagnostics. A Data clock that would expire (another boot) is judged and cleared
    /// first, so Data's own return check (DataChoices.returned) keeps Diagnostics instead of going back to Overview.
    func testTheRowOpensDataOnDiagnosticsAboveService() {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        _ = prefs.set(PrefsRegistry.App.statsSection, "Charts")
        DataChoices.markAway(settings, nowMs: 1_000, boot: DataChoices.bootID - 1)
        let router = Router()
        router.path = [.service]
        ServiceDiagnosticsRow.open(settings, router)
        XCTAssertEqual(router.path, [.service, .moreReadings], "Data opens above Service, so Back returns to Service")
        XCTAssertFalse(PageTop.shared.take(HubPages.data), "a new Data starts at its top anyway: nothing asked")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsSection), StatsKeys.diagnostics)
        XCTAssertEqual(StatsKeys.diagnostics, "Diagnostics", "StatsScreen.SECTIONS' stored id")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsAwayElapsed), -1, "the away clock is cleared")
        let choices = DataChoices(settings: settings)
        choices.returned()
        XCTAssertEqual(choices.section, "Diagnostics", "Data shows Diagnostics, not Overview")
    }

    /// HubNav.open: a Data already in the stack closes the pages above it rather than opening a second Data.
    func testADataAlreadyInTheStackIsReused() {
        let router = Router()
        router.path = [.moreReadings, .dataStorage, .service]
        ServiceDiagnosticsRow.open(settings, router)
        XCTAssertEqual(router.path, [.moreReadings])
        XCTAssertEqual(Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.statsSection), "Diagnostics")
        // #879 r1 P3: Android resets Data's scroll first (MainActivity.openDiagnostics), so the Data brought back asks
        // to show from its top; the ask is taken once.
        XCTAssertTrue(PageTop.shared.take(HubPages.data))
        XCTAssertFalse(PageTop.shared.take(HubPages.data))
    }

    /// A page brought back from under another (Back, or a link to a page already in the stack) keeps its scroll; asked
    /// for its top (PageTop), it shows from its top, as Android's open(DATA) after scrollPositions.put(DATA, 0).
    func testAPageBroughtBackAskedForItsTopShowsIt() throws {
        final class Stack: ObservableObject { @Published var path: [String] = [] }
        struct Host: View {
            @ObservedObject var stack: Stack
            var body: some View {
                NavigationStack(path: $stack.path) {
                    Text("root").navigationDestination(for: String.self) { page in
                        VoltPage(title: page, page: nil) {
                            ForEach(0..<80, id: \.self) { Text("Row \($0)").frame(height: 44).searchAnchor($0 == 79 ? "audit-last-row" : nil) }
                        }
                        .environment(\.searchPage, page)
                    }
                }
            }
        }
        let stack = Stack()
        let host = UIHostingController(rootView: Host(stack: stack))
        // A window in the test host's scene: a frame-only window has no scene and never draws pushed pages.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = host
        window.makeKeyAndVisible()
        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
        func scrollers(_ v: UIView) -> [UIScrollView] {
            ((v as? UIScrollView).map { $0.contentSize.height > 1000 && $0.window != nil ? [$0] : [] } ?? []) + v.subviews.flatMap(scrollers)
        }
        func allScrolls(_ v: UIView) -> [String] { ((v as? UIScrollView).map { ["\(type(of: $0)) \($0.contentSize.height) w\($0.window != nil)"] } ?? []) + v.subviews.flatMap(allScrolls) }
        /// The visible page's scroll, measured from its top (0 at the top).
        func down() -> CGFloat { scrollers(window).last.map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? .nan }
        func wait(_ done: () -> Bool) { let end = Date().addingTimeInterval(5); while Date() < end && !done() { spin(0.05) } }
        defer { window.isHidden = true; window.rootViewController = nil }
        host.view.layoutIfNeeded()
        spin(0.5)
        // Data, scrolled to its last row the way SwiftUI scrolls (a search landing).
        SearchLanding.shared.ask(page: HubPages.data, anchor: "audit-last-row")
        stack.path = [HubPages.data]
        spin(1)
        if !(down() > 1000) { print("PAGETOP-DEBUG scrollers", scrollers(window).map { "\($0.contentSize.height):\($0.contentOffset.y)" }, "all", allScrolls(window)) }
        wait { down() > 1000 }
        XCTAssertGreaterThan(down(), 1000, "Data scrolled down")
        // Service over it, then Back: Data keeps its scroll.
        stack.path = [HubPages.data, HubPages.service]
        spin(1)
        stack.path = [HubPages.data]
        spin(1)
        XCTAssertGreaterThan(down(), 1000, "Back keeps Data's scroll")
        // Service over it again, then the row's way back (asked for its top): Data shows its top.
        stack.path = [HubPages.data, HubPages.service]
        spin(1)
        PageTop.shared.ask(HubPages.data)
        stack.path = [HubPages.data]
        // Let the popped Service page leave first: while it lingers it is the last scroll view, at 0, and passes alone.
        spin(1)
        wait { down() < 10 }
        XCTAssertLessThan(down(), 10, "back at Data's top")
        XCTAssertFalse(PageTop.shared.take(HubPages.data), "taken as Data showed")
    }

    /// Hub search finds the row by its name under Service (Android's page entry with HubText.pageRowTitles' words), and
    /// the result opens Service, where the row is drawn now.
    func testSearchFindsTheRowUnderService() {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: root)
        let index = model.searchIndex(units: "mi", temperature: "c")
        XCTAssertEqual(L.serviceDiagnostics, "Diagnostics & connection activity")
        for query in ["connection activity", "diagnostics"] {
            let found = HubSearch.search(index, query).filter { $0.kind == .page && $0.page == HubPages.service }
            XCTAssertEqual(found.count, 1, query)
            XCTAssertEqual(found.first.flatMap { SearchDestination.place($0) }?.route, .service, query)
        }
    }
}
