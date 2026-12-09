// Widgets Home's dock swipe-up (WidgetsDockSheet over VoltKit's DockSheetMotion): All's tap and the dock's pull, a row
// picked (the sheet closes and the page opens once, never from a closing sheet), the dock's taps while a swipe took the
// touch, Reduce Motion, and the owner leaving. With RENDER_DIR set (remote-test.sh --renders) it also draws the frame
// sequence of a pull, its spring open, a drag down with its snap-back, and a close, at 375 x 812 (dark, and light at key
// frames) and on the iPhone Duo open (951 x 669), on a scripted clock.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetsDockSheetTests: XCTestCase {
    private var suite: String!
    private var model: AppModel!
    private var now = 0.0

    override func setUp() {
        suite = "volt-dock-sheet-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, policyClock: clock)
        now = 0
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    /// A sheet on the scripted clock at 375 x 812 (safe area 50 / 34), the dock 96 pt tall, the All list 560 pt.
    @MainActor
    private func scripted(width: CGFloat = 375, height: CGFloat = 812, body: CGFloat = 560, reduce: Bool = false) -> WidgetsDockSheet {
        let sheet = WidgetsDockSheet()
        sheet.drivesFrames = false
        sheet.clock = { [unowned self] in self.now }
        sheet.reduceMotion = { reduce }
        sheet.layerMoved(CGRect(x: 0, y: 0, width: width, height: height), safe: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0))
        sheet.dockMoved(CGRect(x: 0, y: height - 34 - 96, width: width, height: 96))
        sheet.bodyMeasured(body)
        return sheet
    }

    @MainActor
    private func runSettle(_ sheet: WidgetsDockSheet) {
        for _ in 0..<120 where sheet.motion?.settling == true { now += 1.0 / 60; sheet.tick() }
    }

    /// dockTouchGone looks at the touch on the main queue's next turn. Run the queue up to a marker queued after it (the
    /// queue keeps its order), so that look has happened however long the run loop takes to get there. A fixed 50 ms spin
    /// could end first on a loaded Mac (the merge train's full runs, Dec 9), leaving the pull as it was.
    @MainActor
    private func runMainQueue() {
        let reached = expectation(description: "the main queue ran up to here")
        DispatchQueue.main.async { reached.fulfill() }
        wait(for: [reached], timeout: 5)
    }

    @MainActor
    func testAllsTapSpringsTheSheetOpenAndARowOpensItsPageOnce() {
        let sheet = scripted()
        XCTAssertFalse(sheet.handed)
        sheet.openAll()
        XCTAssertTrue(sheet.handed, "the dock hands over in the same frame")
        XCTAssertEqual(sheet.motion?.state, .opening)
        XCTAssertEqual(sheet.motion?.travel, Double(812 - 34 - 96) - Double(812 - 34 - 560), "the dock's top to the open sheet's")
        XCTAssertFalse(sheet.dockTapsAllowed, "the dock takes no tap while the sheet shows")
        runSettle(sheet)
        XCTAssertEqual(sheet.motion?.state, .open)
        let router = Router()
        let battery = AreaRegistry.shared.subjects[HubPages.battery]!.route
        sheet.openRow(battery, router: router)
        XCTAssertEqual(router.path, [battery], "the page opens on Home's stack")
        XCTAssertEqual(sheet.motion?.state, .closing, "and the sheet closes")
        sheet.openRow(Route(HubPages.settings), router: router)
        XCTAssertEqual(router.path, [battery], "a closing sheet's row opens nothing")
        sheet.leave()
        XCTAssertEqual(sheet.motion?.letGo, true, "Home left for the page: the close finishes, let go")
        sheet.openAll()
        XCTAssertEqual(sheet.motion?.state, .closing, "a let-go sheet never reopens")
        runSettle(sheet)
        XCTAssertFalse(sheet.handed, "gone: the dock shows again")
        XCTAssertTrue(sheet.dockTapsAllowed)
    }

    @MainActor
    func testATapOnTheDimClosesAndTheCatcherHoldsAClosingSheet() {
        let sheet = scripted()
        sheet.openAll()
        XCTAssertFalse(sheet.catcherShown)
        runSettle(sheet)
        sheet.tapDim()
        XCTAssertEqual(sheet.motion?.state, .closing)
        XCTAssertTrue(sheet.catcherShown, "while it closes every touch goes to the catcher, none to its rows or the page")
        XCTAssertFalse(sheet.motion?.rowsTake ?? true)
        runSettle(sheet)
        XCTAssertFalse(sheet.catcherShown)
        XCTAssertFalse(sheet.handed)
    }

    @MainActor
    func testReduceMotionOpensAndClosesAtOnce() {
        let sheet = scripted(reduce: true)
        sheet.openAll()
        XCTAssertEqual(sheet.motion?.state, .open)
        XCTAssertEqual(sheet.motion?.offset, 0)
        sheet.close()
        XCTAssertFalse(sheet.handed, "closed at once")
    }

    @MainActor
    func testADockItemsTapOpensItsPageOnlyWhenNoSheetShows() {
        let sheet = scripted()
        let router = Router()
        let battery = AreaRegistry.shared.subjects[HubPages.battery]!.route
        sheet.openItem(battery, router: router)
        XCTAssertEqual(router.path, [battery])
        router.path = []
        sheet.openAll()
        sheet.openItem(battery, router: router)
        XCTAssertEqual(router.path, [], "covered by the sheet: nothing")
    }

    /// The dock's touch: a swipe up past 16 pt shows the sheet at the dock exactly, then the sheet follows 1:1; a quick
    /// flick opens it, and the swipe took the touch from the item under it.
    @MainActor
    func testTheDocksSwipePullsTheSheetAndTakesTheTouchFromTheItem() {
        let sheet = scripted()
        let t0 = Date()
        let start = CGPoint(x: 100, y: 740)
        sheet.dockChanged(DockTouch(start: start, at: start, time: t0))
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 104, y: 726), time: t0.addingTimeInterval(0.02)))
        XCTAssertFalse(sheet.handed, "14 pt up: not a swipe yet")
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 104, y: 720), time: t0.addingTimeInterval(0.04)))
        XCTAssertTrue(sheet.handed, "past twice the slop: the sheet shows")
        XCTAssertEqual(sheet.motion?.state, .pulled)
        let travel = sheet.motion!.travel
        XCTAssertEqual(sheet.motion?.offset, travel, "at the dock exactly: no jump by the slop")
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 104, y: 690), time: t0.addingTimeInterval(0.08)))
        XCTAssertEqual(sheet.motion!.offset, travel - 30, accuracy: 1e-9, "then 1:1 with the finger")
        let router = Router()
        sheet.openItem(Route(HubPages.battery), router: router)
        XCTAssertEqual(router.path, [], "the swipe took the touch: the item under it opens nothing")
        sheet.dockEnded(DockTouch(start: start, at: CGPoint(x: 104, y: 680), time: t0.addingTimeInterval(0.12), velocity: CGSize(width: 0, height: -400)))
        XCTAssertEqual(sheet.motion?.state, .opening, "a 120 ms flick at 400 pt/s opens it")
    }

    /// A dock touch the system takes (no end): the pull settles by where it is, as Android's ACTION_CANCEL.
    @MainActor
    func testADockTouchTakenBySystemSettlesByPosition() {
        let sheet = scripted()
        let t0 = Date(), start = CGPoint(x: 100, y: 740)
        sheet.dockChanged(DockTouch(start: start, at: start, time: t0))
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 100, y: 700), time: t0.addingTimeInterval(0.1)))
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 100, y: 600), time: t0.addingTimeInterval(0.3)))
        XCTAssertEqual(sheet.motion?.state, .pulled)
        sheet.dockTouchGone()
        runMainQueue()
        XCTAssertEqual(sheet.motion?.state, .closing, "100 of \(sheet.motion!.travel) pt shown, under a quarter: back to the dock")
        // An ordinary end first: the later notice changes nothing.
        runSettle(sheet)
        sheet.dockChanged(DockTouch(start: start, at: start, time: t0))
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 100, y: 720), time: t0.addingTimeInterval(0.1)))
        sheet.dockChanged(DockTouch(start: start, at: CGPoint(x: 100, y: 400), time: t0.addingTimeInterval(0.5)))
        sheet.dockEnded(DockTouch(start: start, at: CGPoint(x: 100, y: 400), time: t0.addingTimeInterval(0.6)))
        XCTAssertEqual(sheet.motion?.state, .opening)
        sheet.dockTouchGone()
        runMainQueue()
        XCTAssertEqual(sheet.motion?.state, .opening)
    }

    /// A finger on a closing sheet catches it; a plain tap lets it carry on, and a touch on the dim is swallowed.
    @MainActor
    func testTheCatcher() {
        let sheet = scripted()
        sheet.openAll()
        runSettle(sheet)
        sheet.close()
        now += 0.05
        sheet.tick()
        let t0 = Date()
        let onSheet = CGPoint(x: 180, y: 700)
        sheet.catcherChanged(DockTouch(start: onSheet, at: onSheet, time: t0))
        XCTAssertEqual(sheet.motion?.state, .dragged, "caught where it is")
        sheet.catcherEnded(DockTouch(start: onSheet, at: onSheet, time: t0.addingTimeInterval(0.08)))
        XCTAssertEqual(sheet.motion?.state, .closing, "a plain tap: carries on closing")
        let onDim = CGPoint(x: 180, y: 100)
        sheet.catcherChanged(DockTouch(start: onDim, at: onDim, time: t0))
        XCTAssertEqual(sheet.motion?.state, .closing, "the dim swallows it")
        XCTAssertTrue(sheet.catcherShown)
        sheet.catcherEnded(DockTouch(start: onDim, at: onDim, time: t0.addingTimeInterval(0.1)))
        runSettle(sheet)
        XCTAssertFalse(sheet.handed)
    }

    /// #1039 r1 F05: a finger held on the dim through the end of a close (the catcher went with the sheet, so the touch's
    /// end never came) leaves nothing behind: the next sheet's rows take their first tap, and its own close catches anew.
    @MainActor
    func testAFingerHeldThroughACloseLeavesNothingForTheNextSheet() {
        let sheet = scripted()
        sheet.openAll()
        runSettle(sheet)
        sheet.tapDim()
        let t0 = Date(), onDim = CGPoint(x: 180, y: 100)
        sheet.catcherChanged(DockTouch(start: onDim, at: onDim, time: t0))
        XCTAssertTrue(sheet.catching)
        runSettle(sheet)
        XCTAssertFalse(sheet.handed, "gone, the finger still down")
        XCTAssertFalse(sheet.catching, "its catch went with the sheet")
        sheet.openAll()
        runSettle(sheet)
        XCTAssertEqual(sheet.motion?.state, .open)
        XCTAssertFalse(sheet.catcherShown, "no catcher over the next sheet: its rows take the first tap")
        XCTAssertTrue(sheet.motion?.rowsTake ?? false)
        sheet.close()
        now += 0.05
        sheet.tick()
        let onSheet = CGPoint(x: 180, y: 700)
        sheet.catcherChanged(DockTouch(start: onSheet, at: onSheet, time: t0.addingTimeInterval(1)))
        XCTAssertEqual(sheet.motion?.state, .dragged, "a new finger on the closing sheet catches it")
        sheet.catcherEnded(DockTouch(start: onSheet, at: onSheet, time: t0.addingTimeInterval(1.08)))
        runSettle(sheet)
        XCTAssertFalse(sheet.handed)
    }

    /// The list the sheet's pan reads: 526 pt under the open sheet's top (812 - 34 - 560 + 8), its content 1400 pt.
    @MainActor
    private func attachList(_ sheet: WidgetsDockSheet) -> UIScrollView {
        let list = UIScrollView(frame: CGRect(x: 0, y: 226, width: 375, height: 552))
        list.contentSize = CGSize(width: 375, height: 1400)
        sheet.headerBottom = 70
        sheet.listPan.attach(list)
        return list
    }

    /// #1039 r1 F04: at the list's top, a mostly sideways flick with a little downward motion stays the list's: the sheet
    /// takes a drag only while it is mostly vertical (as the dock's swipe and Android's Frame ask), so it doesn't close.
    /// A drag down that brings the list back to its top still hands the rest of the way down to the sheet.
    @MainActor
    func testASidewaysFlickAtTheListsTopLeavesTheSheetOpen() {
        let sheet = scripted()
        sheet.openAll()
        runSettle(sheet)
        let list = attachList(sheet)
        let pan = sheet.listPan
        let start = CGPoint(x: 100, y: 500)
        // Past the slop sideways, a point down: the list's.
        pan.panned(.began, at: CGPoint(x: 112, y: 501), from: start, listY: 274, velocity: 0)
        pan.panned(.changed, at: CGPoint(x: 170, y: 506), from: start, listY: 274, velocity: 0)
        XCTAssertEqual(sheet.motion?.state, .open, "mostly sideways at the list's top: the sheet doesn't take it")
        pan.panned(.changed, at: CGPoint(x: 230, y: 512), from: start, listY: 274, velocity: 0)
        pan.panned(.ended, at: CGPoint(x: 260, y: 515), from: start, listY: 274, velocity: 900)
        XCTAssertEqual(sheet.motion?.state, .open, "and its downward speed closes nothing")
        // Down from further along the list: the list scrolls back to its top, then the rest of the way down is the sheet's.
        list.contentOffset.y = 300
        let from = CGPoint(x: 100, y: 400)
        pan.panned(.began, at: CGPoint(x: 101, y: 412), from: from, listY: 474, velocity: 0)
        XCTAssertEqual(sheet.motion?.state, .open, "the list scrolls first")
        list.contentOffset.y = 0
        pan.panned(.changed, at: CGPoint(x: 102, y: 700), from: from, listY: 474, velocity: 0)
        XCTAssertEqual(sheet.motion?.state, .dragged, "back at its top, mostly down: the sheet's")
        pan.panned(.ended, at: CGPoint(x: 102, y: 720), from: from, listY: 474, velocity: 900)
        XCTAssertEqual(sheet.motion?.state, .closing, "a fling down closes it")
        runSettle(sheet)
    }

    /// #1039 r1 F03: the simulation band sits above Home's stack, outside the page the sheet's dim covers. While a sheet
    /// shows the dim carries on over it at the sheet's strength (a touch there is the dim's, and VoiceOver leaves it out),
    /// as main's system sheet covered it; once the sheet has gone the band is as it was.
    @MainActor
    func testTheSimulationBandIsCoveredWhileTheSheetShows() throws {
        let band = SimulationBand(exit: {}).underHomeSheet().frame(width: 375)
        func edge() throws -> [Int] {
            let renderer = ImageRenderer(content: band)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            let w = image.width, h = image.height
            var data = [UInt8](repeating: 0, count: w * h * 4)
            let ctx = try XCTUnwrap(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            // The band's own colour by its left edge, clear of its text.
            let o = ((h / 2) * w + 3) * 4
            return [Int(data[o]), Int(data[o + 1]), Int(data[o + 2])]
        }
        let sheet = scripted()
        XCTAssertNil(HomeSheets.shared.shown, "no other sheet shows")
        let plain = try edge()
        XCTAssertGreaterThan(plain.max() ?? 0, 60, "the band's accent: \(plain)")
        sheet.openAll()
        XCTAssertTrue(HomeSheets.shared.shown === sheet, "a showing sheet is Home's sheet")
        runSettle(sheet)
        XCTAssertEqual(sheet.dimShown, 1, accuracy: 1e-9)
        let covered = try edge()
        for (c, p) in zip(covered, plain) {
            XCTAssertEqual(Double(c), Double(p) * (1 - WidgetsDockSheet.dim), accuracy: max(3, Double(p) / 10), "dimmed as the page is: \(covered) from \(plain)")
        }
        sheet.close()
        runSettle(sheet)
        XCTAssertNil(HomeSheets.shared.shown)
        XCTAssertEqual(try edge(), plain, "gone: the band as it was")
    }

    @MainActor
    func testTheMorphsColoursAreTheDocksAndTheSheets() {
        for scheme in [ColorScheme.dark, .light] {
            let c = WidgetsDockColours(scheme: scheme)
            XCTAssertEqual(c.dock >> 24, 255)
            XCTAssertEqual(c.sheet >> 24, 255)
            XCTAssertEqual(c.dock & 0xffffff, scheme == .dark ? 0x1F201E : 0xFFFFFF, "the dock's surface")
            XCTAssertEqual(c.sheet & 0xffffff, scheme == .dark ? 0x111211 : 0xF3F3F0, "Volt's background")
        }
    }

    // MARK: Renders

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        try sequence(dir: dir, tag: "375", size: CGSize(width: 375, height: 812), safe: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0),
                     scheme: .dark, full: true)
        try sequence(dir: dir, tag: "375", size: CGSize(width: 375, height: 812), safe: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0),
                     scheme: .light, full: false)
        try sequence(dir: dir, tag: "duo", size: CGSize(width: 951, height: 669), safe: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 0),
                     scheme: .dark, full: false)
    }

    /// The frames: the dock, a pull at 10 to 75%, a release at 30% springing open (its bounce), a drag down 15% and its
    /// snap-back, a drag down 30% and its close back into the dock. Key frames only when not full.
    @MainActor
    private func sequence(dir: String, tag: String, size: CGSize, safe: UIEdgeInsets, scheme: ColorScheme, full: Bool) throws {
        let sheet = WidgetsDockSheet()
        sheet.drivesFrames = false
        sheet.clock = { [unowned self] in self.now }
        sheet.reduceMotion = { false }
        now = 100
        let router = Router()
        let stage = DockStage(sheet: sheet).environmentObject(model).environmentObject(router)
        let host = UIHostingController(rootView: stage)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        spin(0.4)
        let inherited = host.view.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(top: max(0, safe.top - inherited.top), left: 0,
                                                     bottom: max(0, safe.bottom - inherited.bottom), right: 0)
        spin(0.4)
        let name = "dock-swipe-\(tag)-\(scheme == .dark ? "dark" : "light")"
        func shot(_ frame: String) throws {
            spin(0.3)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name)-\(frame).png"))
        }
        try shot("00-dock")
        // The pull: shown from the swipe's recognition, then 1:1 with the finger. The first frames lay the sheet out.
        let m = DockSheetMotion()
        sheet.adoptForRender(m)
        let pull = m.pull()
        sheet.settled()
        spin(0.4)
        let travel = m.travel
        XCTAssertGreaterThan(travel, 0, "the travel is known once the sheet is laid out")
        XCTAssertEqual(sheet.layerFrame, CGRect(origin: .zero, size: size), "the sheet covers the screen edge to edge")
        // The safe area the page has (the test window's own, raised toward the phone's where it is less).
        XCTAssertEqual(sheet.safe.top, host.view.safeAreaInsets.top, accuracy: 0.5)
        XCTAssertEqual(sheet.safe.bottom, host.view.safeAreaInsets.bottom, accuracy: 0.5)
        XCTAssertEqual(sheet.dockFrame.maxY, size.height - sheet.safe.bottom, accuracy: 0.5, "the dock sits on the home indicator's inset")
        for share in (full ? [0.1, 0.2, 0.3, 0.5, 0.75] : [0.2, 0.5]) {
            m.follow(pull, distance: share * travel)
            sheet.changed()
            try shot(String(format: "01-pull-%02d", Int(share * 100)))
        }
        // Let go at 30%, at rest: the spring open with its one bounce.
        m.follow(pull, distance: 0.3 * travel)
        m.release(pull, velocity: 0, gestureMs: 900, now: now)
        let start = now
        for t in (full ? [0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4] : [0.25]) {
            now = start + t
            sheet.tick()
            try shot(String(format: "02-spring-%03dms", Int(t * 1000)))
        }
        now = start + 2
        sheet.tick()
        XCTAssertEqual(m.state, .open)
        try shot("03-open")
        guard full else {
            // The open sheet goes with its window, so no later test finds it showing (HomeSheets).
            sheet.leave()
            window.isHidden = true
            window.rootViewController = nil
            return
        }
        // A drag down on the header by 15%: back open (the snap-back up).
        var drag = m.take(y: 300)
        m.drag(drag, y: 300 + 0.15 * travel)
        sheet.changed()
        try shot("04-drag-down-15")
        m.drop(drag, y: 300 + 0.15 * travel, velocity: 0, gestureMs: 900, now: now)
        let back = now
        for t in [0.1, 0.2] { now = back + t; sheet.tick(); try shot(String(format: "05-snap-back-%03dms", Int(t * 1000))) }
        now = back + 2
        sheet.tick()
        // A drag down by 30%: past the commit point, it closes back into the dock.
        drag = m.take(y: 300)
        m.drag(drag, y: 300 + 0.3 * travel)
        sheet.changed()
        try shot("06-drag-down-30")
        m.drop(drag, y: 300 + 0.3 * travel, velocity: 0, gestureMs: 900, now: now)
        let closing = now
        for t in [0.08, 0.16, 0.24] { now = closing + t; sheet.tick(); try shot(String(format: "07-close-%03dms", Int(t * 1000))) }
        now = closing + 2
        sheet.tick()
        XCTAssertEqual(m.state, .gone)
        try shot("08-dock-again")
        window.isHidden = true
        window.rootViewController = nil
    }

    private func spin(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}

/// Home's bottom for the renders: the page's background with stand-in cards, the dock in the bottom safe area as Home
/// puts it, and the sheet over everything.
private struct DockStage: View {
    @ObservedObject var sheet: WidgetsDockSheet

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface).frame(height: 132)
                }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { WidgetsDock(sheet: sheet) }
        .overlay { WidgetsDockSheetLayer(sheet: sheet) }
        .background(VoltPalette.background.ignoresSafeArea())
    }
}
