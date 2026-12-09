// What Widgets Home's All sheet is doing (DragSheet.java's state and rules, without its views): pulled up from the dock
// by a finger, dragged by its own, settling open with one small bounce or closed with none, open, or gone. The iPhone's
// views (WidgetsDockSheet) draw it from offset and travel and hand it every touch; the clock is the caller's (seconds),
// so tests move it by hand.
//
// Deferred work and its token: nothing done later acts on a sheet that has moved on since. epoch goes up with every
// change of what the sheet is doing (stop(): every settle, catch, pull, take, finish and dismiss; the end of a settle; a
// let go). The dock's pull and the sheet's own drag act only in the epoch they began in, so anything else that moves the
// sheet ends the rest of that touch. A let-go sheet never moves toward open again.
//
// States and what each ignores (anything not listed acts as its method says):
//   new      open and pull show it; close and leave make it gone with nothing shown.
//   pulled   follow and release from that pull only (its token); a second finger settles the pull where it is; open,
//            close settle it, and the pull's later moves are ignored; leave goes at once.
//   dragged  open and pull are ignored; close settles it closed and the rest of that touch does nothing; leave goes at once.
//   opening  open is ignored; close settles closed from where it is; a finger may take it (dragged); until the content
//            is readable its rows take no touch; a new travel restarts the opening; leave goes at once.
//   open     open is ignored; close settles closed; leave goes at once.
//   closing  close is ignored; open springs back open; a finger on the sheet catches it (dragged), on the dim is
//            swallowed; its rows take nothing; a new travel restarts the close; leave lets it go (below).
//   closing, let go: open, close, pull and leave are ignored, every touch is swallowed, a settle toward open is refused;
//            it only finishes its close and goes.
//   gone     everything is ignored; a gone sheet is never shown again.

import Foundation

public final class DockSheetMotion {
    public enum State: Int, Sendable { case new, pulled, dragged, opening, open, closing, gone }
    enum Wait { case none, release, open }

    /// The most past open, the rest tolerance, a fling, the minimum fling and the content's lift, all in points.
    public let cap: Double, tolerance: Double, fling: Double, minFling: Double, lift: Double
    /// False with Reduce Motion on: it still follows the finger, but every settle jumps to its end (Android's animator
    /// scale 0).
    public var motion = true

    public private(set) var state: State = .new
    /// The sheet's travel (0 until both ends are laid out) and where it is (points below open).
    public private(set) var travel = 0.0
    public private(set) var offset = 0.0
    /// The token of every deferred action and touch.
    public private(set) var epoch = 0
    /// What opened it let go of it while it settled closed: it only finishes that close and goes.
    public private(set) var letGo = false
    /// False while it settles closed: its rows take no taps and VoiceOver's escape goes to the page.
    public private(set) var focusable = true

    private var pulled = 0.0, pullBase = 0.0
    private var waiting = Wait.none, waitVelocity = 0.0, waitMs: Int64 = -1
    private var plan: SheetSpring.Plan?
    private var planStart = 0.0
    private var caughtAt = Double.nan, caughtClosing = false
    private var gesture = -1, dragY = 0.0, lastY = 0.0, dragRaw = 0.0

    public init(cap: Double = SheetSpring.CAP_PT, tolerance: Double = SheetSpring.REST_PT, fling: Double = SheetSpring.FLING_PT,
                minFling: Double = SheetSpring.MIN_FLING_PT, lift: Double = SheetMorph.LIFT_PT) {
        self.cap = cap; self.tolerance = tolerance; self.minFling = minFling
        self.fling = max(minFling, fling); self.lift = lift
    }

    /// HubPages.dockSwipe: a touch on the dock pulls the sheet once it went up more than twice the touch slop, and more up
    /// than across (taps and sideways moves stay the dock's).
    public static func dockSwipe(up: Double, across: Double, slop: Double = SheetSpring.SLOP_PT) -> Bool {
        up > slop * 2 && up > across
    }

    /// Shown (the dock handed over to it), and not yet gone.
    public var showing: Bool { state != .new && state != .gone }
    /// A settle runs (the caller draws frames until it ends).
    public var settling: Bool { plan != nil }
    /// How far from the dock (0) to open (1) it is.
    public var progress: Double { SheetMorph.progress(offset, travel: travel) }
    /// The content's rows are readable: open, or faded in to READABLE.
    public var readable: Bool { state == .open || (travel > 0 && SheetMorph.content(progress) >= SheetMorph.READABLE) }
    /// A row's tap acts: open (or opening and readable), its owner still holds it, and it isn't closing.
    public var rowsTake: Bool { (state == .open || state == .opening) && readable && focusable && !letGo }

    // MARK: Taps and the owner

    /// Opens it from closed (All's tap) with the opening spring; one settling closed springs back open from where it is.
    public func open(now: Double) {
        if state == .gone || letGo { return }
        if state == .new {
            // At the dock until the travel is known; then it springs open.
            state = .pulled; pulled = 0; pullBase = 0; waiting = .open
            return
        }
        if state == .open || state == .opening || state == .dragged { return }
        if travel == 0 { waiting = .open; return }
        settle(open: true, velocity: state == .closing ? velocityNow(now) : 0, now: now)
    }

    /// Closes it with the closing settle, then it goes (the close button, a row, a tap on the dim, VoiceOver's escape).
    public func close(now: Double) {
        if letGo || state == .gone || state == .closing { return }
        if state == .new { state = .gone; return }
        if travel == 0 { dismissNow(); return }
        settle(open: false, velocity: state == .pulled || state == .dragged ? 0 : velocityNow(now), now: now)
    }

    /// What opened it goes (Home leaves for a page a row opened, the dock goes): a sheet already settling closed finishes
    /// its close, let go; any other goes at once.
    public func leave() {
        if letGo && state == .closing { return }
        if state == .closing && plan != nil {
            letGo = true
            // Its running close carries on (tick); anything posted for it, and any touch on it, is dropped.
            epoch += 1
            return
        }
        dismissNow()
    }

    /// Gone at once, with no animation.
    public func dismissNow() {
        stop()
        state = .gone
    }

    // MARK: A pull from the dock

    /// A finger on the dock starts pulling it up: shown now if it is new, or caught where it is if it was settling.
    /// Returns the pull's token for follow and release, or -1 when it cannot be pulled.
    public func pull() -> Int {
        if state == .gone || letGo || state == .dragged { return -1 }
        if state == .new {
            pullBase = 0
            epoch += 1
        } else {
            caught()
            stop()
            pullBase = travel > 0 ? max(0, travel - offset) : 0
        }
        waiting = .none
        pulled = pullBase
        state = .pulled
        place()
        return epoch
    }

    /// The pull (its token) has gone up by distance since its swipe was recognised.
    public func follow(_ pull: Int, distance: Double) {
        guard pull == epoch, state == .pulled else { return }
        pulled = pullBase + distance
        place()
    }

    /// The pull (its token) let go: velocity downward positive, gestureMs from its touch down (-1: settle by position).
    public func release(_ pull: Int, velocity: Double, gestureMs: Int64, now: Double) {
        guard pull == epoch, state == .pulled else { return }
        letPull(velocity: velocity, gestureMs: gestureMs, now: now)
    }

    /// A second finger on the sheet while the dock's finger pulls it: the pull settles where it is.
    public func secondFinger(now: Double) {
        if state == .pulled { letPull(velocity: 0, gestureMs: -1, now: now) }
    }

    private func letPull(velocity: Double, gestureMs: Int64, now: Double) {
        if travel == 0 {
            if waiting != .open { waiting = .release; waitVelocity = velocity; waitMs = gestureMs }
            return
        }
        let raw = travel - pulled
        let opens = decide(startedOpen: false, moved: pulled - pullBase, velocity: velocity, gestureMs: gestureMs)
        settle(open: opens, velocity: velocity * SheetSpring.dragSlope(raw, cap: cap), now: now)
    }

    private func caught() {
        let settles = state == .opening || state == .closing
        caughtAt = settles ? offset : .nan
        caughtClosing = state == .closing
    }

    private func decide(startedOpen: Bool, moved: Double, velocity: Double, gestureMs: Int64) -> Bool {
        let at = caughtAt
        caughtAt = .nan
        if !at.isNaN {
            return SheetSpring.caughtOpens(closing: caughtClosing, caughtAt: at, offset: offset, moved: moved, travel: travel,
                                           velocity: velocity, fling: fling, minFling: minFling, gestureMs: gestureMs)
        }
        return SheetSpring.opens(startedOpen: startedOpen, offset: offset, travel: travel, velocity: velocity, fling: fling,
                                 minFling: minFling, gestureMs: gestureMs)
    }

    // MARK: Its own finger

    /// The sheet's own drag starts at y (screen points; a drag on its header, or on a list that can't scroll that way):
    /// it moves from where it is, with no jump. Only open or opening. Returns the drag's token, or -1.
    public func take(y: Double) -> Int {
        guard (state == .open || state == .opening) && !letGo else { return -1 }
        caught()
        stop()
        return startDrag(y: y)
    }

    /// A finger down on the sheet settling closed: it stops where it is and follows the finger from there. -1 when it
    /// can't be caught (let go, or not closing): the touch is swallowed.
    public func catchAt(y: Double) -> Int {
        guard state == .closing && !letGo else { return -1 }
        caught()
        stop()
        focusable = true
        return startDrag(y: y)
    }

    private func startDrag(y: Double) -> Int {
        gesture = epoch
        dragY = y; lastY = y
        dragRaw = SheetSpring.undragged(offset, cap: cap)
        state = .dragged
        return gesture
    }

    /// Whether the drag with this token still holds the sheet (anything else that moved it ends the rest of that touch).
    public func holds(_ drag: Int) -> Bool { state == .dragged && drag == epoch && drag == gesture }

    public func drag(_ drag: Int, y: Double) {
        guard holds(drag) else { return }
        offset = SheetSpring.dragged(dragRaw + (y - dragY), travel: travel, cap: cap)
        lastY = y
    }

    /// The sheet's own drag let go at y (velocity downward positive; gestureMs -1 for a cancel, settling by position).
    public func drop(_ drag: Int, y: Double, velocity: Double, gestureMs: Int64, now: Double) {
        guard holds(drag) else { return }
        self.drag(drag, y: y)
        let raw = dragRaw + (lastY - dragY)
        let opens = decide(startedOpen: true, moved: dragY - lastY, velocity: velocity, gestureMs: gestureMs)
        settle(open: opens, velocity: velocity * SheetSpring.dragSlope(raw, cap: cap), now: now)
    }

    // MARK: Layout and frames

    /// Both ends were laid out: the travel (the dock's top less the open sheet's) may have changed. A first travel
    /// settles a release or a tap that came before it; a new one mid-settle restarts that settle from where it is, at
    /// the speed it had.
    public func measured(travel now: Double, at time: Double) {
        if state == .new || state == .gone { return }
        let next = max(0, now)
        if next == travel { return }
        let first = travel == 0
        travel = next
        if travel == 0 { return }
        if first && waiting != .none {
            offset = SheetSpring.dragged(travel - pulled, travel: travel, cap: cap)
            let opens = waiting == .open || SheetSpring.opens(startedOpen: false, offset: offset, travel: travel,
                                                               velocity: waitVelocity, fling: fling, minFling: minFling,
                                                               gestureMs: waitMs)
            let velocity = waiting == .open ? 0 : waitVelocity
            waiting = .none
            if state == .pulled { settle(open: opens, velocity: velocity, now: time) }
        } else if !first, let running = plan {
            settle(open: running.open, velocity: velocityNow(time), now: time)
        } else {
            place()
        }
    }

    /// A frame: the running settle moves the sheet, and ends it at its end (open, or gone).
    public func tick(now: Double) {
        guard let running = plan else { return }
        let t = now - planStart
        if t >= running.seconds {
            stop()
            if running.open { offset = 0; state = .open } else { finish() }
        } else {
            offset = running.offset(t)
        }
    }

    /// When the running settle ends (the caller's clock), nil at rest.
    public var settleEnds: Double? { plan.map { planStart + $0.seconds } }

    private func place() {
        if state == .pulled && travel > 0 { offset = SheetSpring.dragged(travel - pulled, travel: travel, cap: cap) }
    }

    private func settle(open: Bool, velocity: Double, now: Double) {
        if state == .gone || (open && letGo) { return }
        stop()
        focusable = open
        if travel == 0 || !motion {
            if open { offset = 0; state = .open } else { finish() }
            return
        }
        let next = open ? SheetSpring.Plan.open(offset: offset, velocity: velocity, travel: travel, cap: cap, tolerance: tolerance)
            : SheetSpring.Plan.close(offset: offset, velocity: velocity, travel: travel)
        if next.seconds <= 0 {
            if open { offset = 0; state = .open } else { finish() }
            return
        }
        state = open ? .opening : .closing
        plan = next
        planStart = now
    }

    private func velocityNow(_ now: Double) -> Double {
        guard let running = plan else { return 0 }
        return running.velocity(now - planStart)
    }

    /// Stops a settle where it is and moves the epoch on: whatever was waiting for the old motion, and the rest of a
    /// touch that drove it, now does nothing.
    private func stop() {
        plan = nil
        waiting = .none
        epoch += 1
    }

    /// Closed: at the dock exactly, and gone (the dock shows again in the same frame).
    private func finish() {
        stop()
        offset = travel
        state = .gone
    }
}
