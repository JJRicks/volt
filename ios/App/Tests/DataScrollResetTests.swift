// Data's scroll reset (PHASE53 F5). Android keeps each page's scroll while it stays in the stack and puts Data's back to
// 0 (scrollPositions.put(DATA, 0)) in MainActivity.openDiagnostics and in expireStatsSection when Live Stats' return has
// expired. The iPhone asks PageTop in the same places, and VoltPage draws Data afresh at its top.
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class DataScrollResetTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!

    override func setUp() {
        suite = "volt-data-scroll-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        _ = PageTop.shared.take(HubPages.data)
        Sentinel.made = 0
    }

    override func tearDown() {
        _ = PageTop.shared.take(HubPages.data)
        settings.removePersistentDomain(forName: suite)
    }

    // MARK: Where the reset is asked for

    /// openDiagnostics: scrollPositions.put(DATA, 0) before open(DATA), whether Data is already in the stack (brought back)
    /// or not (opened above Service); the ask is taken once.
    func testServicesDiagnosticsRowAsksDataForItsTop() {
        for stack: [Route] in [[.moreReadings, .service], [.moreReadings, .dataStorage, .service], [.service]] {
            let router = Router()
            router.path = stack
            ServiceDiagnosticsRow.open(settings, router)
            XCTAssertEqual(PageTop.shared.pending, HubPages.data, "\(stack)")
            XCTAssertFalse(PageTop.shared.take(HubPages.service), "only Data's page takes it")
            XCTAssertTrue(PageTop.shared.take(HubPages.data))
            XCTAssertFalse(PageTop.shared.take(HubPages.data), "taken once")
        }
    }

    /// expireStatsSection resets Data's scroll whenever it finds the return expired (the section already Overview too),
    /// and never inside the ten seconds.
    func testAnExpiredReturnAsksDataForItsTopAndAKeptOneDoesNot() {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        _ = prefs.set(PrefsRegistry.App.statsSection, "Readings")
        DataChoices.markAway(settings, nowMs: 1_000, boot: 7)
        XCTAssertFalse(DataChoices.expireSection(settings, retainActive: true, nowMs: 10_999, boot: 7))
        XCTAssertNil(PageTop.shared.pending, "back within ten seconds: Data keeps its section and its scroll")

        XCTAssertTrue(DataChoices.expireSection(settings, retainActive: true, nowMs: 11_000, boot: 7))
        XCTAssertTrue(PageTop.shared.take(HubPages.data), "ten seconds away: Overview, from the top")

        DataChoices.markAway(settings, nowMs: 20_000, boot: 7)
        XCTAssertFalse(DataChoices.expireSection(settings, retainActive: true, nowMs: 40_000, boot: 7), "already Overview")
        XCTAssertTrue(PageTop.shared.take(HubPages.data), "the scroll is reset even when the section stays Overview")

        DataChoices.markAway(settings, nowMs: 50_000, boot: 7)
        DataChoices.expireSection(settings, retainActive: true, nowMs: 50_500, boot: 8)
        XCTAssertTrue(PageTop.shared.take(HubPages.data), "another boot")

        let choices = DataChoices(settings: settings)
        DataChoices.markAway(settings, nowMs: 60_000, boot: 7)
        choices.returned(nowMs: 61_000, boot: 7)
        XCTAssertNil(PageTop.shared.pending, "Data shown again within ten seconds: nothing asked")
        DataChoices.markAway(settings, nowMs: 70_000, boot: 7)
        choices.returned(nowMs: 80_000, boot: 7)
        XCTAssertTrue(PageTop.shared.take(HubPages.data), "Data shown again (or Volt back in front over it) after ten")
    }

    // MARK: What the page does with it

    /// The real path: Data scrolled down, a page over it, then back. Plain Back keeps Data's scroll (Android's
    /// captureScroll / restore); back with Data asked for its top (the row's open path) shows Data from its top, and the
    /// ask is taken as Data shows.
    func testDataUnderAnotherPageKeepsItsScrollUnlessAskedForItsTop() throws {
        let stack = Stack()
        let window = try hostedWindow(Host(stack: stack))
        defer { window.isHidden = true; window.rootViewController = nil }
        stack.path = [HubPages.data]
        waitFor("Data drawn") { dataScroll(window) != nil }

        scrollDown(window)
        stack.path = [HubPages.data, HubPages.service]
        waitFor("Service over Data") { serviceScroll(window) != nil }
        stack.path = [HubPages.data]
        waitFor("Service gone") { serviceScroll(window) == nil }
        XCTAssertGreaterThan(down(window), 1000, "plain Back keeps Data's scroll")

        stack.path = [HubPages.data, HubPages.service]
        waitFor("Service over Data again") { serviceScroll(window) != nil }
        PageTop.shared.ask(HubPages.data)
        stack.path = [HubPages.data]
        waitFor("Service gone again") { serviceScroll(window) == nil }
        waitFor("Data at its top") { down(window) < 1 }
        XCTAssertLessThan(down(window), 1, "Data brought back shows its top")
        XCTAssertNil(PageTop.shared.pending, "taken")
        XCTAssertEqual(Sentinel.made, 1, "scrolled, not rebuilt: the page's state is kept")
    }

    /// Data on screen (Volt back in front over it after its ten seconds): it goes to its top at once, keeping its contents'
    /// state (Android only scrolls). An ask for another page changes nothing.
    func testDataOnScreenGoesToItsTopWhenAsked() throws {
        let stack = Stack()
        let window = try hostedWindow(Host(stack: stack))
        defer { window.isHidden = true; window.rootViewController = nil }
        stack.path = [HubPages.data]
        waitFor("Data drawn") { dataScroll(window) != nil }
        scrollDown(window)

        PageTop.shared.ask(HubPages.service)
        spinBriefly()
        XCTAssertGreaterThan(down(window), 1000, "another page's ask")
        XCTAssertEqual(PageTop.shared.pending, HubPages.service, "left for that page")
        _ = PageTop.shared.take(HubPages.service)

        PageTop.shared.ask(HubPages.data)
        waitFor("Data at its top") { down(window) < 1 }
        XCTAssertLessThan(down(window), 1)
        XCTAssertNil(PageTop.shared.pending)
        XCTAssertEqual(Sentinel.made, 1, "scrolled, not rebuilt: the page's state is kept")
    }

    /// A Data drawn for the first time takes an ask left for it (Volt's launch expiry, the row opening a new Data) and
    /// starts at its top.
    func testANewDataTakesTheAsk() throws {
        let stack = Stack()
        let window = try hostedWindow(Host(stack: stack))
        defer { window.isHidden = true; window.rootViewController = nil }
        PageTop.shared.ask(HubPages.data)
        stack.path = [HubPages.data]
        waitFor("Data drawn") { dataScroll(window) != nil }
        waitFor("taken") { PageTop.shared.pending == nil }
        XCTAssertNil(PageTop.shared.pending)
        XCTAssertLessThan(down(window), 1)
    }

    // MARK: A stack of VoltPages, hosted

    private final class Stack: ObservableObject { @Published var path: [String] = [] }

    /// Stands in for state a page's contents hold (DataChartState's live samples, a sheet's binding): counts how often
    /// SwiftUI makes it. A reset that rebuilt the page would make a second one.
    private final class Sentinel: ObservableObject {
        @MainActor static var made = 0
        @MainActor init() { Sentinel.made += 1 }
    }
    private struct SentinelView: View {
        @StateObject private var sentinel = Sentinel()
        var body: some View { Text("sentinel").frame(height: 44) }
    }

    /// Data's page has 80 rows, Service's 30, so each page's scroll view is known by its height.
    private struct Host: View {
        @ObservedObject var stack: Stack
        var body: some View {
            NavigationStack(path: $stack.path) {
                Text("root").navigationDestination(for: String.self) { page in
                    // The page id from the route (\.searchPage), as AreaRegistry gives it; no `page`, so no connection line.
                    VoltPage(title: page) {
                        if page == HubPages.data { SentinelView() }
                        ForEach(0..<(page == HubPages.data ? 80 : 30), id: \.self) { Text("Row \($0)").frame(height: 44) }
                    }
                    .environment(\.searchPage, page)
                }
            }
        }
    }

    /// A window in the test host's scene: a frame-only window never draws pushed pages.
    private func hostedWindow<V: View>(_ view: V) throws -> UIWindow {
        func findScene() -> UIWindowScene? { UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first }
        waitFor("the test host's scene") { findScene() != nil }
        let scene = try XCTUnwrap(findScene())
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }

    private func scrolls(_ v: UIView) -> [UIScrollView] {
        let own: [UIScrollView] = (v as? UIScrollView).map { $0.window != nil ? [$0] : [] } ?? []
        return own + v.subviews.flatMap(scrolls)
    }
    private func dataScroll(_ w: UIWindow) -> UIScrollView? { scrolls(w).first { $0.contentSize.height > 3000 } }
    private func serviceScroll(_ w: UIWindow) -> UIScrollView? { scrolls(w).first { $0.contentSize.height > 1000 && $0.contentSize.height < 2000 } }

    /// Data's scroll, measured from its top (0 there); infinity while it isn't drawn.
    private func down(_ w: UIWindow) -> CGFloat {
        dataScroll(w).map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? .infinity
    }

    /// Data scrolled 2000 pt down, as a finger leaves it.
    private func scrollDown(_ w: UIWindow) {
        guard let s = dataScroll(w) else { return XCTFail("no Data scroll view") }
        s.setContentOffset(CGPoint(x: 0, y: 2000 - s.adjustedContentInset.top), animated: false)
        waitFor("Data scrolled") { down(w) > 1900 }
    }

    /// UI work only: waits for drawing, never for a clock the code reads.
    private func waitFor(_ what: String, _ done: () -> Bool) {
        let end = Date().addingTimeInterval(10)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(done(), what)
    }

    private func spinBriefly() { for _ in 0..<10 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
}
