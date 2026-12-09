// Port of RideAutoStopPolicy.java: when one ride recording should end on its own because the scooter went away or stopped
// moving. Every input carries the caller's monotonic clock; the policy never reads a clock or a sensor itself. The rules,
// in short (the Java's class comment has the full reasoning):
//
// 1. Parked: fresh motion pushes showed the scooter parked, then the link was lost; the ride ends 10 s after the loss.
// 2. Went quiet: any other loss starts a countdown from the last frame heard: 1 minute after walking pace or a stop,
//    5 minutes otherwise (riding speed, unknown speed, the phone's Bluetooth off, a restart while disconnected). A scooter
//    switched off while still answering counts as gone, timed from its last push.
// 3. No motion while connected for 10 minutes. A reconnect within 1 minute of the last frame keeps counting, but cannot
//    end the ride until a fresh distance reading from after the drop has been judged, or 30 s after the reconnect.
//
// Any other loss, reset() and a clock that moves backwards cancel everything.

public final class RideAutoStopPolicy {
    public static let stationarySamples = 2
    public static let stationarySpanMs: Int64 = 3000, motionFreshMs: Int64 = 6000, lossWindowMs: Int64 = 15000, disconnectGraceMs: Int64 = 10000
    public static let quietSlowMs: Int64 = 60_000, quietLongMs: Int64 = 300_000
    /// Walking pace or a stop, in the push's tenths of km/h: 6.4 km/h.
    public static let walkingRaw = 64
    public static let noMotionMs: Int64 = 600_000
    /// The longest countdown the policy can have armed (no motion; the parked grace and went-quiet ones are shorter).
    /// iPhone-only: a recovered ride whose last row is older than this would have ended on Android, whose service
    /// restarts at once.
    public static var longestCountdownMs: Int64 { Swift.max(noMotionMs, quietLongMs, quietSlowMs, disconnectGraceMs) }

    /// The longest countdown that could have been running when a recovered journal's tail was written (iPhone-only).
    /// With the link up, no motion (10 min); a gap Volt wrote as it went away with the link still up ("Service ended",
    /// gapKind RecoveredTail.serviceEnded) counts as up. With it already down, the countdown the live rule (arm) chose
    /// for that loss: the phone's Bluetooth switched off, the long one (5 min) whatever the speed; a loss the live rule
    /// doesn't count down (UNRECOVERABLE: it resets) gets the longest; otherwise from the speed, at walking speed or below
    /// the parked grace (10 s) or the slow one (1 min), the longer taken, and faster or unknown the long one (5 min).
    public static func recoveryBoundMs(linkDown: Bool, lastSpeedKmh: Double?, gapKind: String? = nil) -> Int64 {
        guard linkDown, gapKind != RideLibrary.RecoveredTail.serviceEnded else { return longestCountdownMs }
        if gapKind == Loss.PHONE_BLUETOOTH_OFF.rawValue { return quietLongMs }
        if gapKind == Loss.UNRECOVERABLE.rawValue { return longestCountdownMs }
        if let kmh = lastSpeedKmh, kmh >= 0, kmh * 10 <= Double(walkingRaw) { return Swift.max(quietSlowMs, disconnectGraceMs) }
        return quietLongMs
    }
    public static let reconnectCarryMs: Int64 = 60_000
    public static let carryEvidenceMs: Int64 = 30_000
    static let readingAgeMs: Int64 = 3_000

    /// How the authenticated connection went away.
    public enum Loss: String, Sendable, CaseIterable { case RECOVERABLE, PHONE_BLUETOOTH_OFF, UNRECOVERABLE }
    public static func loss(permissions: Bool, bluetoothEnabled: Bool, recoverable: Bool, adapterOffLast: Bool = false) -> Loss {
        if !permissions { return .UNRECOVERABLE }
        if !bluetoothEnabled { return .PHONE_BLUETOOTH_OFF }
        return recoverable || adapterOffLast ? .RECOVERABLE : .UNRECOVERABLE
    }
    /// Why the quiet countdown runs.
    public enum Quiet: String, Sendable { case NONE, SLOW, LONG, PHONE_BLUETOOTH_OFF, RESTART }
    /// Which rule ends the ride at a tick.
    public enum Stop: String, Sendable { case NONE, PARKED, QUIET, NO_MOTION }

    /// What the service sees of the link at one observation.
    public struct Link: Sendable {
        public let connected, switchedOff, awaitingPush: Bool
        let profile, serial: String?
        let transport, speedRaw, driving: Int
        let frameMono, motionMono, pushMono: Int64
        let loss: Loss?
        public static func up(profile: String?, serial: String?, transport: Int, frameMono: Int64, motionMono: Int64, speedRaw: Int, driving: Int,
                              switchedOff: Bool, awaitingPush: Bool = false, pushMono: Int64) -> Link {
            Link(connected: true, switchedOff: switchedOff, awaitingPush: awaitingPush && !switchedOff, profile: profile, serial: serial,
                 transport: transport, speedRaw: speedRaw, driving: driving, frameMono: frameMono, motionMono: motionMono, pushMono: pushMono, loss: nil)
        }
        public static func down(_ loss: Loss) -> Link {
            Link(connected: false, switchedOff: false, awaitingPush: false, profile: "", serial: "", transport: 0, speedRaw: -1, driving: -1,
                 frameMono: 0, motionMono: 0, pushMono: 0, loss: loss)
        }
        /// Whether the ride takes readings from this link: up, and showing the scooter on.
        public var recordsReadings: Bool { connected && !switchedOff && !awaitingPush }
    }

    public let rideId, profile, serial: String
    private var connection = 0
    private var bound = false, moved = false, fresh = true
    private var off = false
    private var offCountdown = false
    private var seenOff = false
    private var lastNow: Int64 = 0, lastMotion: Int64 = 0, lastFrame: Int64 = 0, runStart: Int64 = 0, runLast: Int64 = 0, lossMono: Int64 = 0
    private var runCount = 0
    private var speedRaw = -1
    private var speedMono: Int64 = 0
    private var lostFrame: Int64 = 0
    private var quietKind = Quiet.NONE
    private var quietFrom: Int64 = 0, quietMs: Int64 = 0
    private var stillFrom: Int64 = 0, stillPush: Int64 = 0
    private var stillOdometer = Double.nan, stillTrip = Double.nan
    private var heldFrom: Int64 = 0, heldFrame: Int64 = 0
    private var heldHold: Int64 = 0
    private var heldOdometer = Double.nan, heldTrip = Double.nan
    private var carryHold: Int64 = 0, carryAfter: Int64 = 0
    private var carryOdometer = Double.nan, carryTrip = Double.nan
    /// Rule 3 (no motion) applies: not on the iPhone's simulated rides, whose Parked scooter never moves while the phone
    /// records a walk (RideStore.simulationScooterId; council #1028 r1 F03). Rules 1 and 2 still apply, though the
    /// simulation's link stays up while it records.
    private let noMotionRule: Bool

    /// A ride on a verified scooter: nil when any of the three is missing.
    public init?(rideId: String, profile: String, serial: String) {
        guard !rideId.isEmpty, !profile.isEmpty, !serial.isEmpty else { return nil }
        self.rideId = rideId; self.profile = profile; self.serial = serial
        noMotionRule = !RideStore.simulated(profile)
    }

    public var armed: Bool { parkedArmed || quietArmed }
    public var parkedArmed: Bool { lossMono > 0 }
    public var quietArmed: Bool { quietKind != .NONE }
    public var quiet: Quiet { quietKind }
    public var quietSince: Int64 { quietKind == .NONE ? 0 : quietFrom }
    public var noMotionArmed: Bool { stillFrom > 0 }
    public var noMotionSince: Int64 { stillFrom }
    /// The earliest time a running countdown falls due (the parked grace, the went-quiet countdown or no motion), or nil
    /// with none running. A Volt the system suspended checks it on waking, so an overdue ride ends at its deadline
    /// (as the service's 1 s tick would have ended it) before anything newer is recorded. iPhone-only.
    public var nextDeadline: Int64? {
        var soonest: Int64?
        if parkedArmed { soonest = lossMono + Self.disconnectGraceMs }
        if quietArmed {
            let quietDue: Int64 = quietFrom + quietMs
            soonest = soonest.map { Swift.min($0, quietDue) } ?? quietDue
        }
        if noMotionRule && bound && stillFrom > 0 {
            let stillDue: Int64 = stillFrom + Self.noMotionMs
            soonest = soonest.map { Swift.min($0, stillDue) } ?? stillDue
        }
        return soonest
    }

    /// Which countdown nextDeadline is (the soonest; on a tie, in due(now:link:)'s order), .NONE with none running: the
    /// rule an announced end is saved by. iPhone-only.
    public var nextCountdown: Stop {
        var best: (due: Int64, stop: Stop)?
        if parkedArmed { best = (lossMono + Self.disconnectGraceMs, .PARKED) }
        if quietArmed, best.map({ quietFrom + quietMs < $0.due }) ?? true { best = (quietFrom + quietMs, .QUIET) }
        if noMotionRule && bound && stillFrom > 0, best.map({ stillFrom + Self.noMotionMs < $0.due }) ?? true { best = (stillFrom + Self.noMotionMs, .NO_MOTION) }
        return best?.stop ?? .NONE
    }

    public func remainingMs(_ now: Int64) -> Int64 {
        let parked = parkedArmed ? Swift.max(0, Self.disconnectGraceMs - (now - lossMono)) : Int64.max
        let q = quietArmed ? Swift.max(0, quietMs - (now - quietFrom)) : Int64.max
        let soonest = Swift.min(parked, q)
        return soonest == Int64.max ? 0 : soonest
    }

    /// Explicit stop, user disconnect, profile change, setting off or uncertain state: forget all evidence.
    public func reset() {
        bound = false; moved = false; fresh = false; off = false; offCountdown = false; seenOff = false
        lastMotion = 0; lastFrame = 0; lossMono = 0; lostFrame = 0
        clearRun(); clearSpeed(); clearQuiet(); clearStill(); clearHeld()
    }

    /// An authenticated connection is up, with the transport's own motion facts and the latest odometer and trip (NaN unknown).
    public func connected(now: Int64, boundProfile: String?, transportSerial: String?, transport: Int, frameMono: Int64, motionMono: Int64,
                          speedRaw: Int, driving: Int, odometerKm: Double = .nan, tripKm: Double = .nan) {
        if !clock(now) { return }
        lossMono = 0; lostFrame = 0; clearQuiet(); fresh = false; off = false; offCountdown = false; seenOff = false
        if profile != boundProfile || serial != transportSerial {
            if let transportSerial, !transportSerial.isEmpty { clearHeld() }
            bound = false; lastMotion = 0; lastFrame = 0; clearRun(); clearSpeed(); clearStill(); return
        }
        if !bound || transport != connection {
            bound = true; connection = transport; lastMotion = 0; lastFrame = 0; clearRun(); clearSpeed(); clearStill(); stillFrom = now
            if heldFrom > 0 && heldFrame > 0 && now >= heldFrame && now - heldFrame <= Self.reconnectCarryMs {
                stillFrom = heldFrom; stillOdometer = heldOdometer; stillTrip = heldTrip
                carryHold = heldHold > 0 ? heldHold : now + Self.carryEvidenceMs; carryAfter = heldFrame + Self.readingAgeMs
                carryOdometer = heldOdometer; carryTrip = heldTrip
            }
            clearHeld()
        }
        if frameMono > 0 && frameMono <= now && frameMono >= lastFrame { lastFrame = frameMono }
        if stillFrom > 0 { still(now, motionMono, speedRaw, driving); distance(now: now, odometerKm: odometerKm, tripKm: tripKm) }
        if motionMono <= 0 { clearRun(); clearSpeed(); return }
        if motionMono == lastMotion {
            if lastFrame - motionMono > Self.motionFreshMs || speedRaw < 0 || driving < 0 { clearRun() }
            return
        }
        if motionMono < lastMotion || motionMono > now { lastMotion = motionMono; clearRun(); clearSpeed(); return }
        if lastMotion > 0 && motionMono - lastMotion > Self.motionFreshMs { clearRun() }
        lastMotion = motionMono
        let freshPush = now - motionMono <= Self.motionFreshMs
        if freshPush && speedRaw >= 0 { self.speedRaw = speedRaw; speedMono = motionMono } else { clearSpeed() }
        if !freshPush || speedRaw < 0 || driving < 0 { clearRun(); return }
        if speedRaw > 0 || driving != 0 { moved = true; clearRun(); return }
        if !moved { return }
        if runCount == 0 { runStart = motionMono }
        runLast = motionMono; runCount += 1
    }

    /// The authenticated connection is gone. Only the first observation of a loss decides which countdown runs.
    public func disconnected(now: Int64, loss: Loss?) {
        if !clock(now) { return }
        guard let loss, loss != .UNRECOVERABLE else { reset(); return }
        if bound {
            bound = false
            let frame = lastFrame > 0 ? lastFrame : now
            if off { off = false } else { arm(now, loss) }
            if stillFrom > 0 {
                heldFrom = stillFrom; heldFrame = frame; heldOdometer = stillOdometer; heldTrip = stillTrip; heldHold = 0
                if carryHold > 0 { heldHold = carryHold; heldOdometer = carryOdometer; heldTrip = carryTrip }
            }
            clearRun(); clearSpeed(); clearStill(); lastMotion = 0; lastFrame = 0
            return
        }
        if fresh {
            fresh = false; lostFrame = now
            startQuiet(now, Self.quietLongMs, loss == .PHONE_BLUETOOTH_OFF ? .PHONE_BLUETOOTH_OFF : .RESTART)
            return
        }
        if loss == .PHONE_BLUETOOTH_OFF && !armed && lostFrame > 0 { startQuiet(lostFrame, Self.quietLongMs, .PHONE_BLUETOOTH_OFF) }
    }

    /// The link is still up but the scooter is switched off: it answers reads but pushes nothing.
    public func scooterOff(now: Int64, pushMono: Int64, frameMono: Int64 = 0) {
        seenOff = true
        if !bound {
            disconnected(now: now, loss: .RECOVERABLE)
            if armed { offCountdown = true }
            return
        }
        if !clock(now) { return }
        if !off {
            off = true
            if pushMono > 0 && pushMono <= now && pushMono < lastFrame { lastFrame = pushMono }
            arm(now, .RECOVERABLE)
            offCountdown = true
            clearRun(); clearSpeed()
        }
        if frameMono > 0 && frameMono <= now && frameMono >= lastFrame { lastFrame = frameMono }
    }

    private func arm(_ now: Int64, _ loss: Loss) {
        let frame = lastFrame > 0 ? lastFrame : now
        let parked = loss == .RECOVERABLE && runCount >= Self.stationarySamples && runLast - runStart >= Self.stationarySpanMs
            && lastFrame >= runLast && lastFrame - runLast <= Self.motionFreshMs
            && now >= lastFrame && now - lastFrame <= Self.lossWindowMs
        let slow = speedRaw >= 0 && speedRaw <= Self.walkingRaw && lastFrame > 0
            && lastFrame >= speedMono && lastFrame - speedMono <= Self.motionFreshMs
            && now - lastFrame <= Self.lossWindowMs
        lostFrame = frame
        if parked { lossMono = now }
        else if loss == .PHONE_BLUETOOTH_OFF { startQuiet(frame, Self.quietLongMs, .PHONE_BLUETOOTH_OFF) }
        else if slow { startQuiet(frame, Self.quietSlowMs, .SLOW) }
        else { startQuiet(frame, Self.quietLongMs, .LONG) }
    }

    /// One observation of the link.
    public func observe(now: Int64, link: Link?) {
        guard let link else { return }
        if !link.connected { disconnected(now: now, loss: link.loss) }
        else if link.switchedOff {
            if !bound && !armed {
                connected(now: now, boundProfile: link.profile, transportSerial: link.serial, transport: link.transport, frameMono: link.frameMono,
                          motionMono: link.motionMono, speedRaw: link.speedRaw, driving: link.driving)
            }
            scooterOff(now: now, pushMono: link.pushMono, frameMono: link.frameMono)
        } else if link.awaitingPush { awaitingPush(now: now) }
        else if offCountdown && link.pushMono <= 0 { awaitingPush(now: now) }
        else {
            connected(now: now, boundProfile: link.profile, transportSerial: link.serial, transport: link.transport, frameMono: link.frameMono,
                      motionMono: link.motionMono, speedRaw: link.speedRaw, driving: link.driving)
        }
    }

    /// Connected again, but the scooter has not pushed yet on this connection: not a reconnect.
    public func awaitingPush(now: Int64) { _ = clock(now) }

    /// Whether, since the scooter's last push, Volt saw it switched off on a live link.
    public var seenOffWhileLinked: Bool { seenOff }

    /// Whether rules 1 and 2 may end the ride with this link.
    public static func mayEnd(_ link: Link?) -> Bool {
        guard let link else { return true }
        return !link.connected || link.switchedOff || link.pushMono <= 0 && !link.awaitingPush
    }

    /// The service's tick, after this tick's observation: the rule that ends the ride now, once.
    public func due(now: Int64, link: Link?) -> Stop {
        if Self.mayEnd(link) {
            if due(now: now) { return .PARKED }
            if dueQuiet(now: now) { return .QUIET }
        }
        return dueNoMotion(now: now) ? .NO_MOTION : .NONE
    }

    /// Whether the countdown running (or just due) was started by a switch-off.
    public var switchedOffCountdown: Bool { offCountdown }

    /// True once when the parked grace has run out.
    public func due(now: Int64) -> Bool {
        if !clock(now) || !parkedArmed || now - lossMono < Self.disconnectGraceMs { return false }
        lossMono = 0; lostFrame = 0; return true
    }

    /// True once when the went-quiet countdown has run out.
    public func dueQuiet(now: Int64) -> Bool {
        if !clock(now) || !quietArmed || now - quietFrom < quietMs { return false }
        clearQuiet(); lostFrame = 0; return true
    }

    /// True once when this ride's scooter is connected and has not moved for noMotionMs.
    public func dueNoMotion(now: Int64) -> Bool {
        if !clock(now) || !noMotionRule || !bound || stillFrom <= 0 || lastFrame <= 0 || now - lastFrame > Self.lossWindowMs || now - stillFrom < Self.noMotionMs { return false }
        if carryHold > 0 && now < carryHold { return false }
        clearStill(); return true
    }

    /// True only for the policy instance that belongs to the ride still recording.
    public func owns(_ activeRideId: String?) -> Bool { rideId == activeRideId }

    private func clearRun() { runCount = 0; runStart = 0; runLast = 0 }
    private func clearSpeed() { speedRaw = -1; speedMono = 0 }
    private func clearStill() {
        stillFrom = 0; stillPush = 0; stillOdometer = .nan; stillTrip = .nan; carryHold = 0; carryAfter = 0; carryOdometer = .nan; carryTrip = .nan
    }
    private func clearHeld() { heldFrom = 0; heldFrame = 0; heldHold = 0; heldOdometer = .nan; heldTrip = .nan }
    private func still(_ now: Int64, _ pushMono: Int64, _ speedRaw: Int, _ driving: Int) {
        if pushMono > 0 && pushMono != stillPush && pushMono <= now && now - pushMono <= Self.motionFreshMs {
            stillPush = pushMono
            if speedRaw > 0 || driving == 1 { stillFrom = Swift.max(stillFrom, pushMono) }
        }
    }

    /// The scooter's latest odometer and trip in km (NaN when missing or stale): going up is rule 3 motion.
    public func distance(now: Int64, odometerKm: Double, tripKm: Double) {
        if !clock(now) || !bound || stillFrom <= 0 { return }
        if Self.rose(stillOdometer, odometerKm) || Self.rose(stillTrip, tripKm) { stillFrom = Swift.max(stillFrom, now) }
        if odometerKm >= 0 { stillOdometer = odometerKm }
        if tripKm >= 0 { stillTrip = tripKm }
        if carryHold > 0 && now > carryAfter {
            if Self.comparable(carryOdometer, odometerKm) || Self.comparable(carryTrip, tripKm) { carryHold = 0 }
            else {
                if odometerKm >= 0 && carryOdometer >= 0 { carryOdometer = .nan }
                if tripKm >= 0 && carryTrip >= 0 { carryTrip = .nan }
            }
        }
    }
    private static func comparable(_ before: Double, _ after: Double) -> Bool { before >= 0 && after >= 0 && after >= before - 1e-6 }
    private static func rose(_ before: Double, _ after: Double) -> Bool { before >= 0 && after >= 0 && after > before + 1e-6 }
    private func clearQuiet() { quietKind = .NONE; quietFrom = 0; quietMs = 0 }
    private func startQuiet(_ from: Int64, _ ms: Int64, _ why: Quiet) { quietKind = why; quietFrom = from; quietMs = ms }

    /// A clock that moves backwards can no longer measure the gap or the stop: fail closed.
    private func clock(_ now: Int64) -> Bool {
        if now <= 0 || now < lastNow { reset(); lastNow = Swift.max(0, now); return false }
        lastNow = now; return true
    }
}
