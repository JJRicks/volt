import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// D1 (owner, Dec 9: match Android): every page has Android's fixed header (MainActivity.makeCompactHeader): a back link
/// naming the page under it ("‹ Home"), then the title, both fixed while the page scrolls; no navigation bar and no glass
/// back circle; iOS's push and edge swipe back stay.
@MainActor
final class PageHeaderTests: XCTestCase {
    private var savedFactor: CGFloat = 1

    override func setUp() {
        super.setUp()
        savedFactor = VoltTextScale.factor
        VoltTextScale.factor = 1
    }

    override func tearDown() {
        VoltTextScale.factor = savedFactor
        super.tearDown()
    }

    // MARK: The back link's words and action

    func testTheBackLinkNamesThePageUnderIt() {
        let path = [Route.settings, Route.units]
        XCTAssertEqual(PageHeader.parent(of: .units, in: path), HubPages.settings)
        XCTAssertEqual(PageHeader.parent(of: .settings, in: path), HubPages.home, "the first page goes back to Home")
        XCTAssertNil(PageHeader.parent(of: .battery, in: path), "a page that left the stack has no parent")
        XCTAssertEqual(PageHeader.title(HubPages.home), TextCatalog.string("main_nav_home"))
        XCTAssertEqual(PageHeader.title(HubPages.settings), L.settings)
        XCTAssertEqual(PageHeader.spoken(L.settings), TextCatalog.string("hub_back_to", L.settings))
    }

    /// Each page the iPhone has gives its own words to the back link of a page above it: Android's title for a Hub page
    /// (HubText.title), the page's own title for the iPhone's own pages. Never an empty link, never Home's name for
    /// another page. (Not a ride's details: nothing opens above them.)
    func testEveryPageThatCanBeAParentHasItsOwnBackWords() {
        let registry = AreaRegistry.shared
        let home = PageHeader.title(HubPages.home)
        for id in registry.pageIDs where registry.hasPageHeader(id) && id != Route.rideDetailPage {
            let words = PageHeader.title(id)
            XCTAssertFalse(words.isEmpty, id)
            XCTAssertNotEqual(words, home, "\(id) falls back to Home's name")
        }
        XCTAssertEqual(PageHeader.title(Route.add.page), L.findTitle)
        XCTAssertEqual(PageHeader.title(Route.addKeyPage), L.enterOwnerKey)
        XCTAssertEqual(PageHeader.title(Route.chargeRecordingPage), L.chargeRecordingTitle)
        XCTAssertEqual(Route.addKey(UUID()).page, Route.addKeyPage)
        XCTAssertEqual(Route.addAccount(UUID()).page, Route.addAccountPage)
    }

    func testBackLeavesThePageAndAnythingAboveIt() {
        var path = [Route.settings, Route.scooters, Route.add]
        PageHeader.back(from: .add, path: &path)
        XCTAssertEqual(path, [.settings, .scooters])
        PageHeader.back(from: .settings, path: &path)
        XCTAssertEqual(path, [], "Home")
        PageHeader.back(from: .units, path: &path)
        XCTAssertEqual(path, [], "a page not in the stack changes nothing")
    }

    /// Setup's steps and Search draw their own header and back (setup's own is a decided difference); every other page
    /// gets the fixed header.
    func testSetupAndSearchKeepTheirOwnHeaders() {
        let registry = AreaRegistry.shared
        for page in [HubPages.settings, HubPages.battery, HubPages.settingsScooters, HubPages.controls, HubPages.data,
                     Route.rideDetailPage, Route.add.page, Route.addKeyPage, Route.addAccountPage] {
            XCTAssertTrue(registry.hasPageHeader(page), page)
        }
        XCTAssertFalse(registry.hasPageHeader(HubPages.search))
        for step in SetupStep.pages { XCTAssertFalse(registry.hasPageHeader(Route.setup(step).page), step.id) }
        XCTAssertFalse(registry.hasPageHeader(Route.setup(.find(UUID())).page))
        XCTAssertFalse(registry.hasPageHeader("no.such.page"))
    }

    /// Android's sizes: the 13.5 sp medium link in a 48 dp row 10 dp down, its 16 dp arrow 4 dp before the words; the
    /// 24 sp title 2 dp down, 6 dp above the scroll, whose own top is 6 dp.
    func testTheHeaderKeepsAndroidsSizes() {
        XCTAssertEqual(VoltType.backLink, VoltTypeSpec(.medium, 13.5, .subheadline))
        XCTAssertEqual(PageHeader.top, 10)
        XCTAssertEqual(PageHeader.rowHeight, 48)
        XCTAssertEqual(PageHeader.glyph, 16)
        XCTAssertEqual(PageHeader.glyphGap, 4)
        XCTAssertEqual(PageHeader.trailing, 10)
        XCTAssertEqual(VoltType.pageTitle, VoltTypeSpec(.bold, 24, .largeTitle))
        XCTAssertEqual(VoltPageHeader.titleTop, 2)
        XCTAssertEqual(VoltPageHeader.bottom, 6)
        XCTAssertEqual(VoltPageHeader.scrollTop, 6)
        XCTAssertFalse(VoltPageHeader.shows(title: "", page: nil, titleView: nil), "a ride's details: no room")
        XCTAssertTrue(VoltPageHeader.shows(title: "Settings", page: nil, titleView: nil))
    }

    // MARK: Hosted: the title stays put while the page scrolls

    private final class Frames { var header: CGRect = .zero; var probe: CGRect = .zero }

    func testTheTitleStaysFixedWhileThePageScrolls() throws {
        try skipIfVoltIsInTheBackground()
        let frames = Frames()
        let page = VoltPage(title: "Settings") {
            Color.clear.frame(height: 10)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.probe = $0 }
            ForEach(0..<40, id: \.self) { i in Text("Row \(i)").frame(maxWidth: .infinity, minHeight: 48, alignment: .leading) }
        }
        .onPreferenceChange(PageHeaderFrameKey.self) { frames.header = $0 }
        .environment(\.dynamicTypeSize, .large)
        let window = host(page, width: 375) { frames.header != .zero && frames.probe != .zero }
        defer { window.isHidden = true }
        let header = frames.header, probe = frames.probe
        XCTAssertGreaterThan(header.height, 20, "the title is in the fixed header")
        XCTAssertEqual(probe.minY, header.maxY + VoltPageHeader.scrollTop, accuracy: 1, "the page starts under the header")
        let scroll = try XCTUnwrap(firstScrollView(in: window), "the page's scroll view")
        // With no bottom button there is no bottom bar: an empty one took all the room left under the fixed title, and
        // SwiftUI then drew none of the page (caught in this PR's renders).
        XCTAssertLessThan(scroll.adjustedContentInset.bottom, 60, "no empty bottom bar")
        XCTAssertGreaterThan(scroll.bounds.height - scroll.adjustedContentInset.top - scroll.adjustedContentInset.bottom, 400,
                             "the page has its room to show")
        scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentOffset.y + 300), animated: false)
        settle()
        XCTAssertEqual(frames.header.minY, header.minY, accuracy: 0.5, "the header didn't move")
        XCTAssertEqual(frames.probe.minY, probe.minY - 300, accuracy: 1, "the page scrolled under it")
    }

    // MARK: Hosted: no navigation bar, the edge swipe back kept

    private struct RoutedStack: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                Color.clear.navigationDestination(for: Route.self) { route in
                    VoltPage(title: PageHeader.title(route.page)) { Text("Content") }.modifier(PageHeaderChrome(route: route))
                }
            }
            .environmentObject(router)
        }
    }

    func testARoutedPageHasNoNavigationBarAndKeepsTheEdgeSwipe() throws {
        try skipIfVoltIsInTheBackground()
        let router = Router()
        router.path = [.settings, .units]
        let window = host(RoutedStack(router: router), width: 375) { navigationController(in: $0)?.viewControllers.count == 3 }
        defer { window.isHidden = true }
        let nav = try XCTUnwrap(navigationController(in: window))
        settle()
        XCTAssertTrue(nav.isNavigationBarHidden, "no bar: no glass back circle, no scrolling large title")
        let pop = try XCTUnwrap(nav.interactivePopGestureRecognizer)
        XCTAssertTrue(pop.delegate is SetupSwipeBack.Controller, "the page hands the edge swipe its delegate")
        XCTAssertEqual(pop.delegate?.gestureRecognizerShouldBegin?(pop), true, "the edge swipe goes back")
    }

    // MARK: Hosting

    /// In a full app suite, NotificationsTests' Allow test opens iOS's Settings and leaves Volt (the test host) in the
    /// background for the rest of the run (#1049 fixes that). In the background SwiftUI pushes no page and gives the scroll
    /// no content size, so these two hosted checks can't run there: they skip, saying why, rather than fail on the host's
    /// state. Run alone or in targeted runs (Volt in front) they run in full.
    private func skipIfVoltIsInTheBackground() throws {
        try XCTSkipIf(UIApplication.shared.applicationState == .background,
                      "Volt is in the background (an earlier test opened another app; #1049): pushed pages don't lay out there")
    }

    /// A window in the test host's scene (a frame-only window never draws pushed pages: DataScrollResetTests).
    @discardableResult
    private func host<V: View>(_ view: V, width: CGFloat, until ready: (UIWindow) -> Bool) -> UIWindow {
        let w = PageHeaderRenderTests.sceneWindow(width: width, height: 700)
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        for _ in 0..<100 where !ready(w) { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        settle()
        return w
    }

    private func host<V: View>(_ view: V, width: CGFloat, until ready: () -> Bool) -> UIWindow {
        host(view, width: width) { _ in ready() }
    }

    private func settle() { for _ in 0..<10 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
        for sub in view.subviews { if let found = firstScrollView(in: sub) { return found } }
        return nil
    }

    private func navigationController(in window: UIWindow) -> UINavigationController? {
        func find(_ vc: UIViewController?) -> UINavigationController? {
            guard let vc else { return nil }
            if let nav = vc as? UINavigationController { return nav }
            for child in vc.children { if let found = find(child) { return found } }
            return nil
        }
        return find(window.rootViewController)
    }
}

/// Renders (RENDER_DIR, remote-test.sh --renders): Settings, Battery & charging, My scooters and Controls as routed pages
/// (the back link, the fixed title, no bar) on the simulation, at 320 and 375 pt, dark and light, default and the
/// largest text, at the top and scrolled 360 pt (the header stays). header-<page>-<width>-<scheme>-<text>-<top|scrolled>.
final class PageHeaderRenderTests: XCTestCase {
    private var suite: String!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-page-header-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!, makeScheduler: { clock }, policyClock: clock)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    private struct Stack: View {
        @ObservedObject var router: Router
        var body: some View {
            NavigationStack(path: $router.path) {
                Color.clear.navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
        }
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        _ = model.startSimulation()
        clock.advance(6_000)
        let pages: [(String, Route)] = [("settings", .settings), ("battery", .battery), ("scooters", .scooters), ("controls", .controls)]
        for (name, route) in pages {
            for width: CGFloat in [320, 375] {
                for (typeTag, type) in [("default", DynamicTypeSize.large), ("largest", DynamicTypeSize.accessibility5)] {
                    for scheme in [UIUserInterfaceStyle.dark, .light] {
                        let router = Router()
                        router.path = [route]
                        let host = UIHostingController(rootView: Stack(router: router).environment(\.dynamicTypeSize, type)
                            .environmentObject(model!).environmentObject(model.bluetooth).environmentObject(router))
                        host.overrideUserInterfaceStyle = scheme
                        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
                        let window = Self.sceneWindow(width: width, height: 667)
                        window.overrideUserInterfaceStyle = scheme
                        window.rootViewController = host
                        window.makeKeyAndVisible()
                        settle(0.6)
                        let base = "header-\(name)-\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(typeTag)"
                        try draw(host, to: URL(fileURLWithPath: dir).appendingPathComponent(base + "-top.png"))
                        if let scroll = largestScrollView(in: host.view) {
                            let most = max(0, scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height)
                            let y = min(scroll.contentOffset.y + 360, most)
                            scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                            settle(0.3)
                        }
                        try draw(host, to: URL(fileURLWithPath: dir).appendingPathComponent(base + "-scrolled.png"))
                        window.isHidden = true
                        window.rootViewController = nil
                    }
                }
            }
        }
    }

    /// A window in the test host's scene: a frame-only window never draws pushed pages (DataScrollResetTests).
    @MainActor
    static func sceneWindow(width: CGFloat, height: CGFloat) -> UIWindow {
        func scene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        for _ in 0..<100 where scene() == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        let window = scene().map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return window
    }

    @MainActor
    private func draw(_ host: UIViewController, to url: URL) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: url)
    }

    private func settle(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func largestScrollView(in view: UIView) -> UIScrollView? {
        var best: UIScrollView?
        func walk(_ v: UIView) {
            if let s = v as? UIScrollView, s.bounds.height > (best?.bounds.height ?? 0) { best = s }
            v.subviews.forEach(walk)
        }
        walk(view)
        return best
    }
}
