// Widgets Home's All sheet as Android's DragSheet moves it (the owner's request on the dock, Nov 15, and its follow-up
// "it should move the actual dock"): an upward swipe on the dock pulls the sheet up under the finger, and the dock's own
// surface grows into it (SheetMorph); let go, it springs open with one small bounce or back into the dock (SheetSpring:
// a quarter of the way or a fling decides); open, a drag on its header, or down on its list once the list is at its top,
// moves it again, and a swipe down closes it. All's tap, the close button, a tap on the dim and VoiceOver's escape use
// the same settles. The rules and the clock-driven state are VoltKit's DockSheetMotion; this file draws it and feeds it
// every touch.
//
// One surface: while the sheet shows, the dock is hidden and the sheet draws it (its surface, then its buttons fading out
// where they are), both from the same state in the same frame, so the two are never drawn at once, and never neither.
// The overlay covers Home edge to edge and keeps every touch while it shows: nothing under it is ever touched, and while
// it settles closed a finger on it catches it (it carries on closing unless dragged back up a quarter) and its rows take
// no tap. Reduce Motion: it still follows the finger, but every settle jumps to its end.

import QuartzCore
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import VoltKit

/// A row of the All sheet opens its page through this (the sheet closes first), not a NavigationLink: the sheet is drawn
/// over Home, and a row of a closing sheet must not open anything.
private struct SheetRowOpenKey: EnvironmentKey { static let defaultValue: ((Route) -> Void)? = nil }

extension EnvironmentValues {
    var sheetRowOpen: ((Route) -> Void)? {
        get { self[SheetRowOpenKey.self] }
        set { self[SheetRowOpenKey.self] = newValue }
    }
}

/// The dock and its sheet's shared state: what the sheet is doing (DockSheetMotion), where the dock and the open sheet
/// are, and the touches that move it. Owned by Home (VoltDashboard), which draws the dock and, over everything, the sheet.
@MainActor
final class WidgetsDockSheet: ObservableObject {
    /// The open sheet's top corners and outline (showSheet's), the dim at fully open (the dialog theme's), and how far the
    /// sheet's surface reaches below the screen (the cap and 6 more), all as DragSheet.
    static let cornerPt: CGFloat = 24, dim = 0.6, extensionPt: CGFloat = CGFloat(SheetSpring.CAP_PT) + 6
    /// The dock's own shadow (WidgetsDock), which the surface carries at the dock and lets go of on the way.
    static let dockCorner: CGFloat = 26

    /// The sheet now, nil before the first; a new one each time it shows (a gone sheet is never shown again).
    private(set) var motion: DockSheetMotion?
    /// Which sheet the views draw: its list starts at the top each time.
    private(set) var sheetID = 0

    /// Geometry, in the screen's points: the dock's place (its items' frame; its surface runs on to the screen's bottom),
    /// the overlay's frame (the whole screen) and the safe area, and the sheet's content: its natural height and the
    /// bottom of its header (the grab handle and title row: a drag there always moves the sheet).
    private(set) var dockFrame: CGRect = .zero
    private(set) var layerFrame: CGRect = .zero
    private(set) var safe = EdgeInsets()
    private(set) var bodyHeight: CGFloat = 0
    var headerBottom: CGFloat = 0

    /// The clock (seconds) and whether a display link drives the frames; renders and tests set both.
    var clock: () -> Double = { CACurrentMediaTime() }
    var drivesFrames = true
    var reduceMotion: () -> Bool = { UIAccessibility.isReduceMotionEnabled }

    private var link: CADisplayLink?
    /// The dock's touch: its pull's token, whether this touch swiped, when it went down, where the swipe was recognised.
    private var dockPull = -1, dockSwiped = false, dockDown: Date?, dockFromY: CGFloat = 0, dockSwipeEnded = Date.distantPast
    /// The catcher's touch (over a closing sheet): its drag's token, when it went down, and where it last was.
    private var catchDrag = -1, catchDown: Date?, catchLastY: CGFloat = 0
    /// VoiceOver was told of the sheet opening (its sheetID), and of it going.
    private var announcedOpen = 0, announcedGone = 0
    private(set) var catching = false
    /// Whether the sheet showed at the last change (HomeSheets is told when that flips).
    private var wasHanded = false
    let listPan: DockSheetListPan

    init() {
        listPan = DockSheetListPan()
        listPan.sheet = self
        HomeSheets.shared.add(self)
    }

    #if DEBUG
    /// Renders: draws this sheet (moved by hand on the scripted clock) as if the dock had pulled it.
    func adoptForRender(_ m: DockSheetMotion) {
        motion = m
        sheetID += 1
    }
    #endif

    // MARK: What the views read

    /// The sheet shows (the dock is handed over to it).
    var handed: Bool { motion?.showing ?? false }

    /// How far the sheet shows now (0 at the dock, 1 open): the dim's strength, over Home and above its stack.
    var dimShown: Double { frame(dockFill: 0, sheetFill: 0, sheetStroke: 0)?.showing ?? 0 }

    /// The dock's surface (its items' frame, run on to the screen's bottom), in the overlay's coordinates, with its 1 pt
    /// hairline (HubDock's Source.stroke and strokeWidth). Its bottom edge lies 1 pt past the screen, and so do its sides
    /// where the dock spans the window (a phone), as the dock draws itself (WidgetsDockEdge).
    func dockBox(fill: UInt32, stroke: UInt32 = 0) -> SheetMorph.Box {
        let spans = dockFrame.width >= layerFrame.width - 0.5
        let left = Double(dockFrame.minX - layerFrame.minX) - (spans ? 1 : 0), top = Double(dockFrame.minY - layerFrame.minY)
        let r = Double(WidgetsDockSheet.dockCorner)
        return SheetMorph.Box(left: left, top: top, right: left + Double(dockFrame.width) + (spans ? 2 : 0),
                              bottom: Double(layerFrame.height) + 1, radii: [r, r, 0, 0], fill: fill, stroke: stroke,
                              strokeWidth: 1, elevation: 1)
    }

    /// The open sheet's top: its content's height above the home indicator, below the status bar at most.
    var openTop: CGFloat { max(safe.top, layerFrame.height - safe.bottom - bodyHeight) }

    /// The open sheet's surface: Home's width less side insets, its top at openTop, reaching below the screen.
    func openBox(fill: UInt32, stroke: UInt32) -> SheetMorph.Box? {
        guard bodyHeight > 0, layerFrame.height > 0 else { return nil }
        let r = Double(WidgetsDockSheet.cornerPt)
        return SheetMorph.Box(left: Double(safe.leading), top: Double(openTop), right: Double(layerFrame.width - safe.trailing),
                              bottom: Double(layerFrame.height + WidgetsDockSheet.extensionPt), radii: [r, r, 0, 0], fill: fill,
                              stroke: stroke, strokeWidth: 1, elevation: 0)
    }

    /// The frame the overlay draws now.
    func frame(dockFill: UInt32, dockStroke: UInt32 = 0, sheetFill: UInt32, sheetStroke: UInt32) -> SheetMorph.Frame? {
        guard let motion, motion.showing, dockFrame != .zero else { return nil }
        return SheetMorph.frame(dock: dockBox(fill: dockFill, stroke: dockStroke), open: openBox(fill: sheetFill, stroke: sheetStroke),
                                offset: motion.offset, travel: motion.travel, lift: motion.lift)
    }

    /// The catcher (a layer over the whole sheet) holds touches while the sheet settles closed or is let go, while the
    /// dock's finger pulls it (a second finger settles the pull), and for the rest of a touch it caught.
    var catcherShown: Bool {
        guard let m = motion, m.showing else { return false }
        return catching || m.state == .closing || m.state == .pulled || m.letGo
    }

    // MARK: Geometry

    func dockMoved(_ frame: CGRect) { if frame != dockFrame { dockFrame = frame; remeasure() } }
    func layerMoved(_ frame: CGRect, safe insets: EdgeInsets) {
        if frame != layerFrame || insets != safe { layerFrame = frame; safe = insets; remeasure() }
    }
    func bodyMeasured(_ height: CGFloat) { if abs(height - bodyHeight) > 0.25 { bodyHeight = height; remeasure() } }

    /// Both ends laid out: the travel (the dock's top less the open sheet's) may have changed.
    private func remeasure() {
        guard let m = motion, m.showing, dockFrame != .zero, layerFrame != .zero, bodyHeight > 0 else { return }
        let travel = max(1, ((dockFrame.minY - layerFrame.minY - openTop) * 2).rounded() / 2)
        m.measured(travel: Double(travel), at: clock())
        // A first travel settles a release or a tap that came before it: its frames start here.
        settled()
    }

    // MARK: Touches and taps

    private func freshSheet() -> DockSheetMotion {
        if let m = motion, m.showing { return m }
        forgetCatch()
        motion?.dismissNow()
        let m = DockSheetMotion()
        motion = m
        sheetID += 1
        return m
    }

    /// Every move of a touch on the dock (from its touch down): the swipe is recognised, then the sheet follows it.
    func dockChanged(_ v: DragGesture.Value) { dockChanged(DockTouch(v)) }
    func dockEnded(_ v: DragGesture.Value) { dockEnded(DockTouch(v)) }
    func catcherChanged(_ v: DragGesture.Value) { catcherChanged(DockTouch(v)) }
    func catcherEnded(_ v: DragGesture.Value) { catcherEnded(DockTouch(v)) }

    func dockChanged(_ v: DockTouch) {
        if dockDown == nil { dockDown = v.time; dockSwiped = false; dockPull = -1 }
        if !dockSwiped {
            let up = Double(v.startLocation.y - v.location.y), across = Double(abs(v.location.x - v.startLocation.x))
            guard DockSheetMotion.dockSwipe(up: up, across: across) else { return }
            dockSwiped = true
            let m = freshSheet()
            m.motion = !reduceMotion()
            dockPull = m.pull()
            dockFromY = v.location.y
            remeasure()
            changed()
            return
        }
        motion?.follow(dockPull, distance: Double(dockFromY - v.location.y))
        changed()
    }

    func dockEnded(_ v: DockTouch) {
        let down = dockDown
        dockDown = nil
        guard dockSwiped, let m = motion else { return }
        dockSwipeEnded = Date()
        m.motion = !reduceMotion()
        m.follow(dockPull, distance: Double(dockFromY - v.location.y))
        m.release(dockPull, velocity: Double(v.velocity.height), gestureMs: WidgetsDockSheet.millis(down, v.time), now: clock())
        dockPull = -1
        settled()
    }

    /// The dock's touch ended without its end (the system took it): the pull settles by where it is, as ACTION_CANCEL
    /// does. Looked at after the end's own handling, which comes first when there is one.
    func dockTouchGone() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.dockDown != nil else { return }
            self.dockDown = nil
            guard self.dockSwiped, let m = self.motion else { return }
            self.dockSwipeEnded = Date()
            m.release(self.dockPull, velocity: 0, gestureMs: -1, now: self.clock())
            self.dockPull = -1
            self.settled()
        }
    }

    /// A dock item's tap acts only when no swipe took this touch (Android: the swipe takes it from the item) and no sheet shows.
    var dockTapsAllowed: Bool {
        if handed { return false }
        return !(dockSwiped && (dockDown != nil || Date().timeIntervalSince(dockSwipeEnded) < 0.3))
    }

    /// All's tap: the sheet springs open from the dock.
    func openAll() {
        guard dockTapsAllowed else { return }
        let m = freshSheet()
        m.motion = !reduceMotion()
        m.open(now: clock())
        remeasure()
        settled()
    }

    /// The close button, a tap on the dim, VoiceOver's escape.
    func close() {
        guard let m = motion else { return }
        m.motion = !reduceMotion()
        m.close(now: clock())
        settled()
    }

    func tapDim() {
        guard let m = motion, m.state == .open || m.state == .opening else { return }
        close()
    }

    /// Home leaves (a row's page opened over it) or the dock goes: a closing sheet finishes its close, let go; any other
    /// goes at once.
    func leave() {
        guard let m = motion, m.showing else { return }
        m.leave()
        settled()
    }

    /// A row's page: the sheet closes, and the page opens on Home's stack (WidgetsDockRule.openFromAll); nothing while
    /// the sheet closes, is let go or isn't readable yet.
    func openRow(_ route: Route, router: Router) {
        guard let m = motion, m.rowsTake else { return }
        WidgetsDockRule.openFromAll(route, router: router) { close() }
    }

    /// A dock item's tap: its page on Home's stack.
    func openItem(_ route: Route, router: Router) {
        guard dockTapsAllowed else { return }
        router.path.append(route)
    }

    /// A touch on the catcher: the first move is its touch down.
    func catcherChanged(_ v: DockTouch) {
        // A gone sheet's catcher is gone with it: a move that still arrives starts nothing.
        guard let m = motion, m.showing else { return }
        catchLastY = v.location.y
        if catchDown == nil {
            catchDown = v.time
            catching = true
            catchDrag = -1
            if m.state == .pulled {
                m.secondFinger(now: clock())
                settled()
                return
            }
            if let f = currentBox(), f.contains(CGPoint(x: v.startLocation.x - layerFrame.minX, y: v.startLocation.y - layerFrame.minY)) {
                catchDrag = m.catchAt(y: Double(v.location.y))
            }
            changed()
            return
        }
        guard catchDrag >= 0 else { return }
        m.drag(catchDrag, y: Double(v.location.y))
        changed()
    }

    func catcherEnded(_ v: DockTouch) {
        let down = catchDown
        catchDown = nil
        catching = false
        if let m = motion, catchDrag >= 0 {
            m.motion = !reduceMotion()
            m.drop(catchDrag, y: Double(v.location.y), velocity: Double(v.velocity.height),
                   gestureMs: WidgetsDockSheet.millis(down, v.time), now: clock())
        }
        catchDrag = -1
        settled()
    }

    /// The catcher's touch ended without its end: a caught sheet settles by where it is.
    func catcherTouchGone() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.catchDown != nil else { return }
            self.catchDown = nil
            self.catching = false
            if let m = self.motion, self.catchDrag >= 0 {
                m.drop(self.catchDrag, y: Double(self.catchLastY), velocity: 0, gestureMs: -1, now: self.clock())
            }
            self.catchDrag = -1
            self.settled()
        }
    }

    /// The catcher's touch is forgotten: its sheet went (the catcher's views went with it, so that touch's end never
    /// comes), or a new sheet starts. Otherwise the next sheet's catcher would cover it and swallow its first tap.
    private func forgetCatch() {
        catchDown = nil
        catching = false
        catchDrag = -1
    }

    /// The surface's rectangle now (the catcher's "on the sheet"), in the overlay's coordinates.
    private func currentBox() -> CGRect? {
        guard let f = frame(dockFill: 0, sheetFill: 0, sheetStroke: 0) else { return nil }
        return CGRect(x: f.box.left, y: f.box.top, width: f.box.width, height: f.box.height)
    }

    static func millis(_ down: Date?, _ up: Date) -> Int64 {
        guard let down else { return -1 }
        return Int64((up.timeIntervalSince(down) * 1000).rounded())
    }

    // MARK: Frames

    /// Something changed: redraw, and run the frames while a settle runs.
    func settled() {
        changed()
        guard let m = motion, m.settling else { stopFrames(); return }
        if drivesFrames && link == nil {
            let link = CADisplayLink(target: DockSheetFrames(self), selector: #selector(DockSheetFrames.tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        // Its end comes even without frames (Home covered by a page): the settle's own clock decides, as it does here.
        if let ends = m.settleEnds {
            let wait = max(0, ends - clock()) + 0.05
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in self?.tick() }
        }
    }

    /// A frame: the running settle moves the sheet, and ends it at its end.
    func tick() {
        guard let m = motion else { stopFrames(); return }
        m.tick(now: clock())
        changed()
        if !m.settling { stopFrames() }
    }

    private func stopFrames() {
        link?.invalidate()
        link = nil
    }

    func changed() {
        if !handed { forgetCatch() }
        objectWillChange.send()
        if handed != wasHanded {
            wasHanded = handed
            HomeSheets.shared.shownChanged()
        }
        announce()
    }

    /// VoiceOver moves into the sheet once it is open, and back to the page once it has gone (a dialog's window would).
    private func announce() {
        guard UIAccessibility.isVoiceOverRunning, let m = motion else { return }
        if m.state == .open && announcedOpen != sheetID {
            announcedOpen = sheetID
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        } else if m.state == .gone && announcedOpen == sheetID && announcedGone != sheetID {
            announcedGone = sheetID
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }
}

/// Home's dock sheets (weakly), for what lies outside Home's page while one shows, as Android's sheetShowing() is asked
/// over the whole window: auto ride mode's covered look (RidingHost.pageCovered) and the simulation band above Home's
/// stack, which the sheet's own dim doesn't reach (UnderHomeSheet).
@MainActor
final class HomeSheets: ObservableObject {
    static let shared = HomeSheets()

    private final class Entry {
        weak var sheet: WidgetsDockSheet?
        init(_ sheet: WidgetsDockSheet) { self.sheet = sheet }
    }
    private var live: [Entry] = []

    /// The sheet that shows now (pulled, opening, open, dragged, closing or let go: anything but gone), the newest if more
    /// than one does.
    var shown: WidgetsDockSheet? { live.reversed().lazy.compactMap(\.sheet).first { $0.handed } }

    func add(_ sheet: WidgetsDockSheet) {
        live.removeAll { $0.sheet == nil }
        live.append(Entry(sheet))
    }

    /// A sheet showed or went: what reads `shown` looks again.
    func shownChanged() { objectWillChange.send() }
}

/// The simulation band (RootView: above Home's stack, outside the page the sheet is drawn in) under Home's dock sheet.
/// The sheet is modal over the whole window, as main's system sheet was and Android's DragSheet (on the window's decor
/// view) is: while one shows, its dim carries on over the band and the status bar's strip above it at the sheet's
/// strength, a touch there is the dim's (it closes an open sheet and never ends the simulation), and VoiceOver leaves the
/// band out (#1039 r1 F03).
struct UnderHomeSheet: ViewModifier {
    @ObservedObject private var sheets = HomeSheets.shared

    func body(content: Content) -> some View {
        let sheet = sheets.shown
        content
            .accessibilityHidden(sheet != nil)
            .overlay { if let sheet { HomeSheetDim(sheet: sheet).ignoresSafeArea(edges: .top) } }
    }
}

/// Home's dock sheet's dim beyond Home's page, following the sheet frame by frame.
private struct HomeSheetDim: View {
    @ObservedObject var sheet: WidgetsDockSheet

    var body: some View {
        Color.black.opacity(WidgetsDockSheet.dim * sheet.dimShown)
            .contentShape(Rectangle())
            .onTapGesture { sheet.tapDim() }
            .accessibilityHidden(true)
    }
}

extension View {
    func underHomeSheet() -> some View { modifier(UnderHomeSheet()) }
}

/// A touch's moment as the dock and the catcher read it (a DragGesture's value, or a test's).
struct DockTouch {
    var startLocation: CGPoint, location: CGPoint, time: Date, velocity: CGSize
    init(start: CGPoint, at location: CGPoint, time: Date, velocity: CGSize = .zero) {
        startLocation = start; self.location = location; self.time = time; self.velocity = velocity
    }
    init(_ v: DragGesture.Value) { self.init(start: v.startLocation, at: v.location, time: v.time, velocity: v.velocity) }
}

/// The display link's target (it holds its target strongly; the sheet holds the link).
@MainActor
private final class DockSheetFrames: NSObject {
    weak var sheet: WidgetsDockSheet?
    init(_ sheet: WidgetsDockSheet) { self.sheet = sheet }
    @objc func tick() { sheet?.tick() }
}

/// The sheet's own drag on its list (DragSheet.Frame): the list is SwiftUI's ScrollView, and this reads its pan. A drag on
/// the header moves the sheet; on the list, down moves it only once the list is at its top (the list scrolls first and
/// hands over as it comes back to its top), and a list too short to scroll moves it either way; while the rows aren't
/// readable yet any vertical move takes it. While the sheet holds the drag the list stays where it was.
@MainActor
final class DockSheetListPan: NSObject {
    weak var sheet: WidgetsDockSheet?
    private weak var scroll: UIScrollView?
    private let stamp = TouchDownStamp()
    private enum Mode { case none, views, drag, ignore }
    private var mode = Mode.none, head = false, down = CGPoint.zero, lastY: CGFloat = 0, drag = -1, pinned: CGFloat = 0

    func attach(_ view: UIScrollView) {
        guard view !== scroll else { return }
        scroll?.panGestureRecognizer.removeTarget(self, action: #selector(pan(_:)))
        scroll?.removeGestureRecognizer(stamp)
        scroll = view
        view.panGestureRecognizer.addTarget(self, action: #selector(pan(_:)))
        view.addGestureRecognizer(stamp)
    }

    private var top: CGFloat { -(scroll?.adjustedContentInset.top ?? 0) }

    private var atTop: Bool { (scroll?.contentOffset.y ?? 0) <= top + 0.5 }

    private var atBottom: Bool {
        guard let s = scroll else { return true }
        let most = max(top, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height)
        return s.contentOffset.y >= most - 0.5
    }

    private func pin() {
        guard let s = scroll, s.contentOffset.y != pinned else { return }
        s.contentOffset = CGPoint(x: s.contentOffset.x, y: pinned)
    }

    @objc private func pan(_ g: UIPanGestureRecognizer) {
        guard let s = scroll else { return }
        let p = g.location(in: nil), t = g.translation(in: nil)
        panned(g.state, at: p, from: CGPoint(x: p.x - t.x, y: p.y - t.y), listY: g.location(in: s).y - g.translation(in: s).y,
               velocity: g.velocity(in: nil).y)
    }

    /// The pan's moment (the list's recognizer's, or a test's): where the finger is and where it went down, in the
    /// window's points, where it went down in the list's content (the header's test), and its speed down.
    func panned(_ state: UIGestureRecognizer.State, at p: CGPoint, from start: CGPoint, listY: CGFloat, velocity: CGFloat) {
        guard let sheet, let s = scroll, let m = sheet.motion else { return }
        switch state {
        case .began:
            down = start
            lastY = down.y
            head = listY < sheet.headerBottom
            mode = .none
            moved(p, m)
        case .changed:
            moved(p, m)
        case .ended:
            if mode == .drag && m.holds(drag) {
                pin()
                m.motion = !sheet.reduceMotion()
                m.drop(drag, y: Double(p.y), velocity: Double(velocity), gestureMs: stamp.millis(), now: sheet.clock())
                sheet.settled()
            }
            if mode == .drag || mode == .ignore { s.setContentOffset(CGPoint(x: s.contentOffset.x, y: pinned), animated: false) }
            mode = .none
        case .cancelled, .failed:
            if mode == .drag && m.holds(drag) {
                m.drop(drag, y: Double(lastY), velocity: 0, gestureMs: -1, now: sheet.clock())
                sheet.settled()
            }
            mode = .none
        default:
            break
        }
    }

    private func moved(_ p: CGPoint, _ m: DockSheetMotion) {
        let live = (m.state == .open || m.state == .opening) && !m.letGo
        switch mode {
        case .drag:
            pin()
            // The sheet moved on without this touch (the close button, a dismiss): the rest of it does nothing.
            guard m.holds(drag) else { mode = .ignore; return }
            m.drag(drag, y: Double(p.y))
            sheet?.changed()
        case .ignore:
            pin()
        case .none:
            guard live else { take(false, p, m); return }
            let dy = p.y - down.y, dx = p.x - down.x
            let slop = CGFloat(SheetSpring.SLOP_PT)
            if abs(dy) > slop && abs(dy) > abs(dx) {
                let takes = head || !m.readable || (dy > 0 ? atTop : atTop && atBottom)
                if takes { take(true, p, m) } else { mode = .views }
            } else if abs(dx) > slop {
                mode = .views
            }
        case .views:
            if !live { take(false, p, m) }
            // The list came back to its top under the finger: the rest of the way down moves the sheet, while the touch is
            // mostly vertical since it went down (a sideways flick with a little downward speed stays the list's: #1039
            // r1 F04; the first take above and the dock's swipe ask the same).
            else if p.y > lastY && atTop && abs(p.y - down.y) > abs(p.x - down.x) { take(true, p, m) }
        }
        lastY = p.y
    }

    /// The sheet takes the drag from here (no jump), or (false) the rest of the touch does nothing; the list stays put.
    private func take(_ sheetTakes: Bool, _ p: CGPoint, _ m: DockSheetMotion) {
        guard let s = scroll else { return }
        pinned = min(max(s.contentOffset.y, top), max(top, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height))
        pin()
        if !sheetTakes { mode = .ignore; return }
        drag = m.take(y: Double(p.y))
        mode = drag >= 0 ? .drag : .ignore
        sheet?.changed()
    }
}

/// When the touch on the list went down (a quick flick's length): it fails at once and never delays a touch.
private final class TouchDownStamp: UIGestureRecognizer {
    private var downAt: TimeInterval?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    convenience init() { self.init(target: nil, action: nil) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if numberOfTouches <= 1 { downAt = event.timestamp }
        state = .failed
    }

    func millis() -> Int64 {
        guard let downAt else { return -1 }
        return Int64(((ProcessInfo.processInfo.systemUptime - downAt) * 1000).rounded())
    }
}

/// Finds the UIScrollView a SwiftUI ScrollView is drawn with, from inside its content.
private struct EnclosingScrollView: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> Finder {
        let view = Finder()
        view.found = found
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Finder, context: Context) { view.found = found; view.look() }

    final class Finder: UIView {
        var found: ((UIScrollView) -> Void)?
        override func didMoveToWindow() { super.didMoveToWindow(); look() }
        func look() {
            var next = superview
            while let view = next {
                if let scroll = view as? UIScrollView { found?(scroll); return }
                next = view.superview
            }
        }
    }
}

// MARK: - The overlay

/// The sheet over Home, edge to edge, while it shows: the dim, the surface (the dock's, growing into the sheet's), the
/// dock's buttons fading out where they were, the sheet's content fading in, and the catcher while it closes.
struct WidgetsDockSheetLayer: View {
    @ObservedObject var sheet: WidgetsDockSheet
    @EnvironmentObject private var router: Router
    @Environment(\.colorScheme) private var scheme
    @GestureState private var catcherTouching = false

    var body: some View {
        Color.clear
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets in
                sheet.layerMoved(sheet.layerFrame, safe: insets)
            }
            .overlay {
                // Measured inside the safe-area-ignoring frame (ignoresSafeArea doesn't change the frame its parent sees).
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        sheet.layerMoved(frame, safe: sheet.safe)
                    }
                    .overlay(alignment: .topLeading) { layers }
                    .ignoresSafeArea()
            }
            .allowsHitTesting(sheet.handed)
    }

    @ViewBuilder private var layers: some View {
        let colours = WidgetsDockColours(scheme: scheme)
        if let f = sheet.frame(dockFill: colours.dock, dockStroke: colours.hair, sheetFill: colours.sheet, sheetStroke: colours.stroke), let m = sheet.motion {
            ZStack(alignment: .topLeading) {
                Color.black.opacity(WidgetsDockSheet.dim * f.showing)
                    .contentShape(Rectangle())
                    .onTapGesture { sheet.tapDim() }
                    .accessibilityHidden(true)
                WidgetsDockSurface(box: f.box, shadow: WidgetsDockRule.shadow(dark: scheme == .dark))
                // The dock's buttons, fading out where they are (drawn as the dock draws them, without its surface).
                WidgetsDockFace(sheet: sheet, ghost: true, room: sheet.dockFrame.width)
                    .frame(width: sheet.dockFrame.width, height: sheet.dockFrame.height)
                    .offset(x: sheet.dockFrame.minX - sheet.layerFrame.minX, y: sheet.dockFrame.minY - sheet.layerFrame.minY)
                    .opacity(f.buttons)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                panel(f, m)
                if sheet.catcherShown {
                    Color.clear
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                            .updating($catcherTouching) { _, touching, _ in touching = true }
                            .onChanged { sheet.catcherChanged($0) }
                            .onEnded { sheet.catcherEnded($0) })
                        .accessibilityHidden(true)
                }
            }
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape) { sheet.close() }
            .onChange(of: catcherTouching) { _, touching in if !touching { sheet.catcherTouchGone() } }
        }
    }

    private func panel(_ f: SheetMorph.Frame, _ m: DockSheetMotion) -> some View {
        let open = sheet.openBox(fill: 0, stroke: 0)
        let left = CGFloat(open?.left ?? 0), width = CGFloat(open?.width ?? Double(sheet.layerFrame.width))
        let top = sheet.openTop + CGFloat(f.panelY)
        let list = max(0, sheet.layerFrame.height - sheet.safe.bottom - sheet.openTop)
        let clip = CGRect(x: CGFloat(f.box.left) - left, y: CGFloat(f.box.top) - top, width: CGFloat(f.box.width), height: CGFloat(f.box.height))
        // The content fades (DragSheet's panel alpha) inside the list, which stays hit-testable: early in the opening a
        // touch there reaches no row, but a vertical move still takes the sheet, and a tap there doesn't reach the dim.
        return WidgetsAllSheetList(sheet: sheet, opacity: f.content, close: { sheet.close() }, open: { sheet.openRow($0, router: router) })
            .id(sheet.sheetID)
            .frame(width: width, height: list, alignment: .top)
            .mask(alignment: .topLeading) { Rectangle().frame(width: max(0, clip.width), height: max(0, clip.height)).offset(x: clip.minX, y: clip.minY) }
            .offset(x: left, y: top)
            .allowsHitTesting(m.state == .open || m.state == .opening || m.state == .dragged)
            .accessibilityHidden(!m.readable)
    }
}

/// The dock's and the sheet's colours as ARGB for the morph's blend (SheetMorph.mix, Android's channel by channel).
struct WidgetsDockColours {
    let dock: UInt32, sheet: UInt32, stroke: UInt32
    /// The dock's hairline: the text colour over its surface (HubDock: SheetMorph.mix(fill, text, HAIR_LIGHT/HAIR_DARK)).
    let hair: UInt32

    init(scheme: ColorScheme) {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        dock = WidgetsDockColours.argb(VoltPalette.surface, traits)
        sheet = WidgetsDockColours.argb(VoltPalette.background, traits)
        stroke = WidgetsDockColours.argb(VoltPalette.raised, traits)
        hair = SheetMorph.mix(dock, WidgetsDockColours.argb(VoltPalette.text, traits), WidgetsDockRule.hairStrength(dark: scheme == .dark))
    }

    static func argb(_ colour: Color, _ traits: UITraitCollection) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(colour).resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(a) << 24 | byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    static func colour(_ argb: UInt32) -> Color {
        Color(.sRGB, red: Double((argb >> 16) & 255) / 255, green: Double((argb >> 8) & 255) / 255,
              blue: Double(argb & 255) / 255, opacity: Double(argb >> 24) / 255)
    }
}

/// The one surface: the dock's shape, fill and shadow at the dock, the open sheet's at open.
private struct WidgetsDockSurface: View {
    let box: SheetMorph.Box
    let shadow: (ambient: Double, spot: Double)

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: CGFloat(box.radii[0]), bottomLeadingRadius: CGFloat(box.radii[3]),
                                           bottomTrailingRadius: CGFloat(box.radii[2]), topTrailingRadius: CGFloat(box.radii[1]),
                                           style: .continuous)
        shape
            .fill(WidgetsDockColours.colour(box.fill))
            .overlay(shape.strokeBorder(WidgetsDockColours.colour(box.stroke), lineWidth: CGFloat(box.strokeWidth)))
            .shadow(color: .black.opacity(shadow.ambient * box.elevation), radius: 8, y: 0)
            .shadow(color: .black.opacity(shadow.spot * box.elevation), radius: 8, y: 4)
            .frame(width: max(0, CGFloat(box.width)), height: max(0, CGFloat(box.height)))
            // The sheet's own ground (under its list, by the home indicator): a tap there is the sheet's, not the dim's.
            .contentShape(shape)
            .onTapGesture {}
            .offset(x: CGFloat(box.left), y: CGFloat(box.top))
            .accessibilityHidden(true)
    }
}

/// The All sheet's content (HubDock.allSheet in ScreenHost.sheetContent): the grab handle, the title with its round
/// close, then Search and Settings, then every subject. Its header (handle and title) moves the sheet whenever dragged.
private struct WidgetsAllSheetList: View {
    @ObservedObject var sheet: WidgetsDockSheet
    let opacity: Double
    let close: () -> Void
    let open: (Route) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    // sheetContent's grab: 36 x 4, the outline colour, 8 under it.
                    Capsule().fill(VoltPalette.outline).frame(width: 36, height: 4).padding(.bottom, 8)
                        .accessibilityHidden(true)
                    HStack(spacing: 10) {
                        Text(TextCatalog.string("hub_dock_all"))
                            .font(VoltType.sheetTitle.font)
                            .foregroundStyle(VoltPalette.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                        Button(action: close) {
                            VoltLineIcon(key: "close", size: 16, fallback: "xmark")
                                .foregroundStyle(VoltPalette.text)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(VoltPalette.surface))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.voltDisc)
                        .accessibilityLabel(L.close)
                        .accessibilityIdentifier("sheet-close")
                    }
                }
                .padding(.top, 8)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("dock-sheet-list")).maxY } action: { sheet.headerBottom = $0 }
                Color.clear.frame(height: 10)
                VStack(spacing: 12) {
                    WidgetsAllPages()
                    CleanSubjectsList()
                }
                .allowsHitTesting(sheet.motion?.rowsTake ?? false)
                .environment(\.sheetRowOpen, open)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
            .coordinateSpace(.named("dock-sheet-list"))
            .opacity(opacity)
            .background(EnclosingScrollView { sheet.listPan.attach($0) })
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { sheet.bodyMeasured($0) }
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("widgets-dock-sheet")
    }
}
