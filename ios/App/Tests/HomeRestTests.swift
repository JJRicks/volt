// RA1b (parity A4, A13-A16, A19, A21, A23): the rest of Home as Android draws it. Rules here, renders in
// HomeRestRenderTests (RENDER_DIR only).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HomeRestTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/Views/" + path).standardized, encoding: .utf8)
    }

    // MARK: A4 Widgets header

    /// Android's Widgets header has no Settings gear: Search and Settings are the dock's All sheet's first rows.
    func testWidgetsHeaderHasNoGear() throws {
        let text = try source("VoltDashboard.swift")
        XCTAssertFalse(text.contains("Image(systemName: \"gearshape\")"))
        XCTAssertEqual(WidgetsDockRule.allPages, [HubPages.search, HubPages.settings])
    }

    // MARK: A13 the lock's speed trail (LockSliderTrailTest, line for line)

    func testTheLockTrailIsAndroids() {
        var trail = LockSliderTrail()
        let w = LockSliderTrail.windowMs
        XCTAssertEqual(trail.tail(1000, current: 0.3), 0.3)
        XCTAssertTrue(trail.isEmpty, "an empty trail has no length")
        // Steady motion: one unit per window, sampled every 8 ms.
        for t in stride(from: Int64(0), through: 400, by: 8) { trail.record(Float(t) / Float(w), t) }
        XCTAssertEqual(trail.tail(400, current: 400 / Float(w)), 344 / Float(w), accuracy: 1e-4, "a window behind steady motion")
        XCTAssertEqual(trail.tail(404, current: 400 / Float(w)), 348 / Float(w), accuracy: 1e-4, "interpolated between samples")
        // Motion stops: the tail catches up within one window and stays on the thumb.
        let rest: Float = 400 / Float(w)
        XCTAssertLessThan(trail.tail(400 + w / 2, current: rest), rest, "still visible just after stopping")
        XCTAssertEqual(trail.tail(400 + w, current: rest), rest)
        XCTAssertEqual(trail.tail(400 + 3 * w, current: rest), rest, "collapsed after a window")
        // Faster motion, a longer trail.
        var slow = LockSliderTrail(), fast = LockSliderTrail()
        for t in stride(from: Int64(0), through: 200, by: 8) { slow.record(Float(t) * 0.001, t); fast.record(Float(t) * 0.004, t) }
        XCTAssertLessThan(0.2 - slow.tail(200, current: 0.2), 0.8 - fast.tail(200, current: 0.8))
        // A reversal trails back along the path.
        var reverse = LockSliderTrail()
        for t in stride(from: Int64(0), through: 80, by: 8) { reverse.record(Float(t) * 0.01, t) }
        for t in stride(from: Int64(88), through: 160, by: 8) { reverse.record(0.8 - Float(t - 80) * 0.01, t) }
        XCTAssertGreaterThan(reverse.tail(160, current: 0), 0)
        // A short history is bounded by its oldest sample.
        var sparse = LockSliderTrail()
        sparse.record(0.5, 1000)
        XCTAssertEqual(sparse.tail(1010, current: 0.6), 0.5)
        // The capacity keeps only recent samples.
        var bounded = LockSliderTrail()
        for t in Int64(0)..<100 { bounded.record(Float(t), t) }
        XCTAssertEqual(bounded.tail(99, current: 99), Float(99 - LockSliderTrail.capacity + 1))
        // A repeated time replaces its sample.
        var same = LockSliderTrail()
        same.record(0.1, 50)
        same.record(0.4, 50)
        XCTAssertEqual(same.tail(50 + w, current: 0.4), 0.4)
        // A clock going back, and clear, leave no ghost.
        var rollback = LockSliderTrail()
        rollback.record(0, 500)
        rollback.record(1, 520)
        XCTAssertEqual(rollback.tail(100, current: 1), 1)
        XCTAssertTrue(rollback.isEmpty)
        rollback.record(0, 600)
        rollback.record(1, 610)
        rollback.clear()
        XCTAssertEqual(rollback.tail(612, current: 1), 1)
        rollback.record(0, 600)
        rollback.record(1, 610)
        rollback.record(0.5, 400)
        XCTAssertEqual(rollback.tail(400, current: 0.5), 0.5, "a sample from the past starts a fresh trail")
    }

    /// MainActivity's trail discs: none under half a point of lag; the lag held within 1.5 thumbs; 5 to 12 discs a third
    /// of a radius apart, smaller and fainter toward the tail.
    func testTheLockTrailsDiscs() {
        XCTAssertEqual(LockSliderTrail.discs(lag: 0.4, knob: 20, diameter: 40, cx: 100), [])
        let short = LockSliderTrail.discs(lag: 10, knob: 20, diameter: 40, cx: 100)
        XCTAssertEqual(short.count, 5, "at least five")
        XCTAssertEqual(short.first?.x ?? 0, 100 - 10 * 5 / 6, accuracy: 1e-9, "the farthest first, drawn under the rest")
        XCTAssertEqual(short.first?.radius ?? 0, 20 * (1 - 0.15 * 5 / 6), accuracy: 1e-9)
        XCTAssertEqual(short.last?.alpha ?? 0, (56 * 0.25 * (1 - 1.0 / 6) * 5 / 5).rounded() / 255, accuracy: 1e-9)
        let long = LockSliderTrail.discs(lag: 500, knob: 20, diameter: 40, cx: 100)
        XCTAssertEqual(long.count, 9, "60 pt held lag / 7 pt apart")
        XCTAssertEqual(long.last?.x ?? 0, 100 - 60 / 10, accuracy: 1e-9, "held to 1.5 thumbs")
        XCTAssertEqual(LockSliderTrail.discs(lag: -500, knob: 20, diameter: 40, cx: 100).last?.x ?? 0, 106, accuracy: 1e-9)
        XCTAssertEqual(LockSliderTrail.discs(lag: 30, knob: 2, diameter: 4, cx: 0).count, 6, "held to 6, a radius of 2 => 6 steps")
    }

    /// #1076 F01: the full switch's trail draws only while the switch can be used on an enabled card, so a disabled card
    /// (Widgets' edit mode) draws none when a readback moves its knob; an unused trail draws no discs and is cleared.
    func testTheFullSwitchsTrailSkipsADisabledCard() throws {
        XCTAssertTrue(LockBarView.fullTrailShown(enabled: true, target: true, pending: false))
        XCTAssertTrue(LockBarView.fullTrailShown(enabled: true, target: false, pending: true), "a change waiting")
        XCTAssertFalse(LockBarView.fullTrailShown(enabled: true, target: false, pending: false), "unavailable")
        XCTAssertFalse(LockBarView.fullTrailShown(enabled: false, target: true, pending: false), "edit mode")
        XCTAssertFalse(LockBarView.fullTrailShown(enabled: false, target: false, pending: true), "edit mode, a change waiting")
        let geometry = LockSliderGeometry(width: 343, height: 58, maximumDiameter: 58, inset: 5)
        let box = LockTrailBox()
        box.nowMs = { 10_000 }
        box.trail.record(0, 10_000 - 30)
        let cx = CGFloat(geometry.centerFor(0.75))
        XCTAssertTrue(box.discs(position: 0.75, geometry: geometry, cx: cx, show: false).isEmpty)
        XCTAssertTrue(box.trail.isEmpty, "cleared")
        XCTAssertTrue(try source("LockBar.swift").contains(
            "available: LockBarView.fullTrailShown(enabled: isEnabled, target: bar.target != nil, pending: bar.pending)"))
    }

    // MARK: A14 the status line's spinner

    /// DashboardScreen.connectingLabel: one turn a second; still at the top with Reduce Motion; no system spinner.
    func testTheSpinnerIsVolts() throws {
        XCTAssertEqual(VoltSpinner.start(ms: 0, moving: true), 0)
        XCTAssertEqual(VoltSpinner.start(ms: 250, moving: true), 90, accuracy: 1e-9)
        XCTAssertEqual(VoltSpinner.start(ms: 1_250, moving: true), 90, accuracy: 1e-9)
        XCTAssertEqual(VoltSpinner.start(ms: 250, moving: false), -90)
        XCTAssertFalse(try source("Home/HomeStatusText.swift").contains("ProgressView()"))
        // The lock thumb's waiting spinner too (PendingSpinner): a UIKit ProgressView inside riding mode's night-vision
        // shader draws as SwiftUI's yellow placeholder.
        XCTAssertFalse(try source("LockBar.swift").contains("ProgressView("))
    }

    // MARK: A15 no scroll bar

    func testHomeShowsNoScrollBar() throws {
        XCTAssertTrue(try source("VoltDashboard.swift").contains(".scrollIndicators(.hidden)"))
    }

    // MARK: A16 the quick actions' press

    /// QuickAccessGrid.updateBackground (Clean): the accent at 40/255 over the whole item, 12 pt corners.
    func testTheQuickActionsPress() throws {
        XCTAssertEqual(CleanQuickActions.pressShape, .rounded(12))
        let traits = UITraitCollection(userInterfaceStyle: .light)
        var a: CGFloat = 0
        UIColor(CleanQuickActions.pressTint).resolvedColor(with: traits).getRed(nil, green: nil, blue: nil, alpha: &a)
        XCTAssertEqual(a, 40.0 / 255, accuracy: 0.002)
        XCTAssertTrue(try source("Home/CleanQuickActions.swift").contains("onPressingChanged: { pressed = $0 }"))
    }

    // MARK: A19 long-press names

    /// A long press shows the tooltip and its lift acts on nothing; a tap acts; the next touch starts fresh.
    func testATooltipsLongPressDoesntAct() {
        var tap = TooltipTap()
        tap.began()
        XCTAssertTrue(tap.tap(), "a tap acts")
        tap.began()
        tap.longPressed()
        XCTAssertFalse(tap.tap(), "the lift after a long press doesn't")
        XCTAssertTrue(tap.tap(), "only that once")
        tap.longPressed()
        tap.began()
        XCTAssertTrue(tap.tap(), "a new touch starts fresh")
    }

    /// Every control the row names carries its Android tooltip.
    func testTheTooltipsAreWhereAndroidsAre() throws {
        let sites: [(String, String)] = [
            ("Home/CleanHomeHeader.swift", "TooltipButton(tooltip: spoken, name: spoken, action: action)"),
            ("VoltDashboard.swift", "TooltipButton(tooltip: TextCatalog.string(\"dashboard_connection_details\")"),
            ("Home/CleanHomeHeader.swift", "TooltipButton(tooltip: TextCatalog.string(\"dashboard_connection_details\")"),
            ("Widgets/WidgetsDock.swift", "TooltipButton(tooltip: name, name: SubjectRow.spokenName(name, due: due), action:"),
            ("Widgets/WidgetsDock.swift", "let allName = TextCatalog.string(\"hub_dock_all\")"),
            ("Widgets/WidgetsDock.swift", "TooltipButton(tooltip: allName, name: SubjectRow.spokenName(allName, due: allDue)"),
            ("Home/JustBackView.swift", "TooltipButton(tooltip: L.justBackClose, name: L.justBackClose, action: close)"),
            ("Home/JustBackRoutePanel.swift", "TooltipButton(tooltip: L.mapsBasemap, name: L.mapsBasemap, action: flip)"),
            ("Rides/RecordingMomentView.swift", "TooltipButton(tooltip: words, name: words, action: openRiding)"),
        ]
        for (file, snippet) in sites { XCTAssertTrue(try source(file).contains(snippet), file + ": " + snippet) }
    }

    // MARK: A21 Search's back

    /// HubSearchScreen.back: a query clears first; an empty field leaves.
    func testSearchsBackClearsFirst() {
        XCTAssertTrue(HubSearchScreen.backClears("bat"))
        XCTAssertTrue(HubSearchScreen.backClears(" "))
        XCTAssertFalse(HubSearchScreen.backClears(""))
    }

    /// The edge swipe: while the page holds (a query typed), the stack's pop is refused and nothing clears as a swipe
    /// starts; the step's own swipe clears it only when it completes (#1062 r1: a swipe taken back keeps the query). From
    /// an empty field the pop goes back. Never on the stack's root or while turned off.
    @MainActor
    func testTheEdgeSwipeClearsAtItsEnd() {
        let swipe = SetupSwipeBack.Controller()
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(swipe, animated: false)
        let pop = UIScreenEdgePanGestureRecognizer()
        var query = "bat"
        swipe.holds = { HubSearchScreen.backClears(query) }
        swipe.step = { query = "" }
        XCTAssertFalse(swipe.gestureRecognizerShouldBegin(pop), "the pop waits while a query is typed")
        XCTAssertTrue(swipe.gestureRecognizerShouldBegin(swipe.stepSwipe))
        XCTAssertEqual(query, "bat", "nothing clears as the swipe starts")
        swipe.stepEnded(translation: 120, velocity: -300, width: 390)
        XCTAssertEqual(query, "bat", "a swipe taken back keeps the query")
        swipe.stepEnded(translation: -10, velocity: 900, width: 390)
        XCTAssertEqual(query, "bat", "a swipe back past its start keeps it too")
        swipe.stepEnded(translation: 200, velocity: 0, width: 390)
        XCTAssertEqual(query, "", "past half the width: cleared at the swipe's end")
        XCTAssertTrue(swipe.gestureRecognizerShouldBegin(pop), "the next one goes back")
        XCTAssertFalse(swipe.gestureRecognizerShouldBegin(swipe.stepSwipe))
        query = "x"
        swipe.stepEnded(translation: 40, velocity: 800, width: 390)
        XCTAssertEqual(query, "", "a fling completes it")
        swipe.enabled = false
        query = "x"
        XCTAssertFalse(swipe.gestureRecognizerShouldBegin(pop))
        XCTAssertFalse(swipe.gestureRecognizerShouldBegin(swipe.stepSwipe))
        XCTAssertEqual(query, "x", "off: nothing cleared")
        let root = SetupSwipeBack.Controller()
        _ = UINavigationController(rootViewController: root)
        root.holds = { true }
        root.step = { XCTFail("the root never clears") }
        XCTAssertFalse(root.gestureRecognizerShouldBegin(pop))
        XCTAssertFalse(root.gestureRecognizerShouldBegin(root.stepSwipe))
    }

    func testASwipeCompletesAsTheStacksPop() {
        typealias C = SetupSwipeBack.Controller
        XCTAssertTrue(C.completes(translation: 196, velocity: 0, width: 390))
        XCTAssertFalse(C.completes(translation: 195, velocity: 0, width: 390))
        XCTAssertTrue(C.completes(translation: 20, velocity: 501, width: 390))
        XCTAssertFalse(C.completes(translation: 20, velocity: 500, width: 390))
        XCTAssertFalse(C.completes(translation: 0, velocity: 2000, width: 390))
    }

    // MARK: A23 page sides

    /// MainActivity: the page's sides are 24 on a wide window (the Duo open), 18 on a phone and with large text.
    func testHomesSidesOnAWideWindow() {
        XCTAssertEqual(VoltDashboard.pageSide(windowWidth: 951, textScale: 1), 24)
        XCTAssertEqual(VoltDashboard.pageSide(windowWidth: 440, textScale: 1), 18)
        XCTAssertEqual(VoltDashboard.pageSide(windowWidth: 951, textScale: 1.5), 18)
        XCTAssertEqual(VoltDashboard.pageSide(windowWidth: 0, textScale: 1), 18)
    }
}
