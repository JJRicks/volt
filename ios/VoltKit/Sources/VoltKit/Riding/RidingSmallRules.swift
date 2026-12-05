// The riding mode's small rules, ported from Android's Java one for one (RidingClockSeconds, RidingAlert,
// RecordingPill, RidingDisc, RidingPowerCue, RidingBurnIn, RidingBars, RidingRotation, ReadingSpan). Only the logic:
// anything that builds words goes through the text catalog on the screen side, and nothing here sends a scooter
// command. Float and Double follow the Java types so the golden cases (riding-night-v1.json, "small") match bit for bit.
import Foundation

/// The clock's seconds: on only when the saved switch is exactly true; the next tick lands 15 ms after the wall
/// clock's next whole second.
public enum RidingClockSeconds {
    public static let KEY = "riding_clock_seconds"
    public static let LATE_MS: Int64 = 15
    public static let MARKER_MIN_DP: Float = 32

    public static func on(_ stored: Any?) -> Bool { (stored as? Bool) == true }

    /// Java's 1000 - floorMod(wall, 1000) + 15, negative times included.
    public static func delayMs(_ wallMs: Int64) -> Int64 {
        let mod = ((wallMs % 1000) + 1000) % 1000
        return 1000 - mod + LATE_MS
    }

    public static func keepsMarker(fullPx: Float, maxPx: Float, minPx: Float) -> Bool {
        fullPx >= RidingFocus.javaMin(maxPx, minPx)
    }

    public protocol Timer: AnyObject {
        func post(_ delayMs: Int64)
        func cancel()
    }

    /// One pending tick at most, only while the seconds are on, the clock is shown, the screen is resumed and not closed.
    public final class Tick {
        private let wanted: Bool
        private let timer: Timer
        private var resumed: Bool, closed = false
        public private(set) var posted = false

        public init(secondsOn: Bool, clockShown: Bool, resumed: Bool, timer: Timer) {
            wanted = secondsOn && clockShown
            self.resumed = resumed
            self.timer = timer
        }

        public var live: Bool { wanted && resumed && !closed }

        public func resumed(_ resumed: Bool, wallMs: Int64) {
            self.resumed = resumed
            sync(wallMs)
        }

        public func close() {
            closed = true
            sync(0)
        }

        @discardableResult
        public func fired(_ wallMs: Int64) -> Bool {
            posted = false
            if !live { return false }
            sync(wallMs)
            return true
        }

        public func sync(_ wallMs: Int64) {
            if live {
                if posted { return }
                posted = true
                timer.post(RidingClockSeconds.delayMs(wallMs))
            } else if posted {
                posted = false
                timer.cancel()
            }
        }
    }
}

/// A charge alert shown over the riding mode. Titles and the spoken line come from the text catalog (Android's
/// titles()/spoken()/stopLabels()); this holds when it shows, how long it stays silent and what leaving does.
public struct RidingAlert: Equatable, Sendable {
    public static let SILENT_MS: Int64 = 10_000

    public let event: ChargeAlertPolicy.Event
    public let level: Int
    public let id: Int64
    public let seenMs: Int64
    public let sounded: Bool
    public let text: String

    public init(event: ChargeAlertPolicy.Event, level: Int, id: Int64, seenMs: Int64, sounded: Bool, text: String?) {
        self.event = event
        self.level = level
        self.id = id
        self.seenMs = seenMs
        self.sounded = sounded
        self.text = text ?? ""
    }

    public func shown(sounding: Bool) -> Bool {
        if sounding { return true }
        return !sounded && seenMs < Self.SILENT_MS
    }

    public var silentLeft: Int64 { sounded || seenMs >= Self.SILENT_MS ? 0 : Self.SILENT_MS - seenMs }

    public static func waits(sounding: Bool, covered: Bool) -> Bool { !sounding && covered }

    /// Time the alert has been in view, summed across glances.
    public final class Seen {
        private var ms: Int64 = 0, lastMs: Int64 = -1
        public init() {}
        public func tick(_ nowMs: Int64, inView: Bool) -> Int64 {
            if !inView { lastMs = -1 } else {
                if lastMs >= 0 && nowMs > lastMs { ms += nowMs - lastMs }
                lastMs = nowMs
            }
            return ms
        }
    }

    public enum Leave: String, Sendable { case NOTHING, NOTICE, STOP, DIALOG, POST }

    public static func leave(held: Bool, unseen: Bool, sounding: Bool, visible: Bool, notify: Bool,
                             noticesAllowed: Bool) -> Leave {
        if !held { return .NOTHING }
        if sounding { return noticesAllowed ? .NOTICE : .STOP }
        if !unseen { return .NOTHING }
        return !visible && notify && noticesAllowed ? .POST : .DIALOG
    }

    public static func inline(connected: Bool, room: Int, needed: Int) -> Bool { connected && room >= needed }
}

/// The recording pill's look and timing. The rung texts (Android's rungs/offRungs/savedRungs/spoken) are built on the
/// screen side from the text catalog with `clockText`; which rung shows is chosen here.
public enum RecordingPill {
    public enum Look: String, Sendable { case STATUS, RECORDING, RECORDING_PROBLEM, SAVED }

    public static let SAVED_MS: Int64 = 4000
    public static let SAVED_AUTO_MS: Int64 = 10_000
    public static let ALTERNATE_MS: Int64 = 3000

    public static func look(_ recordingMs: Int64?, _ link: RidingFocus.Link) -> Look {
        if recordingMs == nil { return .STATUS }
        return link == .CONNECTED ? .RECORDING : .RECORDING_PROBLEM
    }

    public static func look(_ recordingMs: Int64?, _ link: RidingFocus.Link, savedAgoMs: Int64?, automatic: Bool) -> Look {
        if recordingMs != nil { return look(recordingMs, link) }
        guard let ago = savedAgoMs, ago >= 0, ago < (automatic ? SAVED_AUTO_MS : SAVED_MS) else { return .STATUS }
        return .SAVED
    }

    public static func look(_ recordingMs: Int64?, _ link: RidingFocus.Link, savedAgoMs: Int64?, automatic: Bool,
                            off: Bool) -> Look {
        let look = look(recordingMs, link, savedAgoMs: savedAgoMs, automatic: automatic)
        return off && look == .RECORDING ? .RECORDING_PROBLEM : look
    }

    /// An unset start (0, as the replay reads an impossible one) is unknown: the recorded time alone (#867 r2).
    public static func elapsedMs(recordedElapsedMs: Int64, startWallMs: Int64, wallNowMs: Int64) -> Int64 {
        guard DisplayTime.shows(startWallMs) else { return max(0, recordedElapsedMs) }
        return max(0, max(recordedElapsedMs, wallNowMs &- startWallMs))
    }

    /// The half of the 6 s cycle that shows the recording time instead of the problem (Java's floorMod(now / 3000, 2)).
    public static func timeHalf(_ nowMs: Int64) -> Bool {
        let q = nowMs / ALTERNATE_MS   // Java's division truncates too
        return ((q % 2) + 2) % 2 == 0
    }

    /// Which of Android's rungs() a not-connected pill shows: both texts, the recording time, or the short problem.
    public enum Rung: String, Sendable { case RECORDING, BOTH, PROBLEM }

    public static func rung(_ link: RidingFocus.Link, roomForBoth: Bool, nowMs: Int64, motionEnabled: Bool) -> Rung {
        if link == .CONNECTED { return .RECORDING }
        if roomForBoth { return .BOTH }
        if motionEnabled && timeHalf(nowMs) { return .RECORDING }
        return .PROBLEM
    }

    /// Android's offRungs(): the recording time in the time half, otherwise "scooter off".
    public static func offShowsTime(nowMs: Int64, motionEnabled: Bool) -> Bool { motionEnabled && timeHalf(nowMs) }

    /// The spoken time's unit: whole seconds under a minute, whole minutes after.
    public static func spokenTime(_ recordingMs: Int64) -> (seconds: Int64?, minutes: Int64?) {
        let seconds = max(0, recordingMs) / 1000
        return seconds < 60 ? (seconds, nil) : (nil, seconds / 60)
    }

    public static func pulses(_ look: Look, motionEnabled: Bool) -> Bool { look == .RECORDING && motionEnabled }
}

/// The stopped controls' and the record disc's show/hide progress (Android's RidingDisc; the view parts of
/// RidingStoppedMotion and RidingDiscMotion apply these curves to views).
public final class RidingDisc {
    public private(set) var target = false
    public private(set) var progress: Float = 0

    public init() {}

    @discardableResult
    public func want(_ shown: Bool) -> Bool {
        if shown == target { return false }
        target = shown
        return true
    }

    public var takesTaps: Bool { target }
    public func at(_ value: Float) { progress = RidingFocus.javaMax(0, RidingFocus.javaMin(1, value)) }
    public func finish() { progress = target ? 1 : 0 }
    public var visible: Bool { progress > 0 }

    public static func duration(fullMs: Int64, from: Float, target: Bool, animationsOn: Bool) -> Int64 {
        if !animationsOn { return 0 }
        let left: Float = target ? 1 - from : from
        let clamped = RidingFocus.javaMax(0, RidingFocus.javaMin(1, left))
        return Int64(RidingFocus.round(Float(fullMs) * clamped))
    }

    public static func width(_ progress: Float) -> Float {
        let t = RidingFocus.javaMax(0, RidingFocus.javaMin(1, progress))
        let twice: Float = 2 * t
        return t * t * (3 - twice)
    }

    public static func alpha(_ progress: Float) -> Float { RidingFocus.javaMax(0, RidingFocus.javaMin(1, progress)) }
    public static func scale(_ progress: Float) -> Float { width(progress) }

    public static func readout(_ progress: Float) -> Float {
        let p = RidingFocus.javaMax(0, RidingFocus.javaMin(1, progress))
        let twice: Float = 2 * p
        return RidingFocus.javaMax(0, 1 - twice)
    }
}

/// The power reading's sign cue for an inferred regen (Live inference): full label, short cue, or none, and what the
/// readout's caption and spoken note show. Words come from the screen through `Captions`.
public enum RidingPowerCue {
    public static let FULL = 0, CUE = 1, NONE = 2

    public static func applies(_ direction: RidingValues.Direction) -> Bool { direction == .REGEN_INFERRED }

    public static func rung(fullPx: Float, cuePx: Float, room: Float) -> Int {
        if room <= 0 { return NONE }
        if fullPx <= room { return FULL }
        return cuePx <= room ? CUE : NONE
    }

    public static func rungOfLabel(_ picked: Int) -> Int { picked == FULL || picked == CUE ? picked : NONE }

    public static func shownWatts(_ watts: Double, _ direction: RidingValues.Direction, rung: Int) -> Double {
        applies(direction) && rung == NONE ? abs(watts) : watts
    }

    public static func spokenValue(_ shownWatts: String, note: String?) -> String {
        guard let note, !note.isEmpty else { return shownWatts }
        return shownWatts + ", " + note
    }

    public static func readoutNote(_ direction: RidingValues.Direction, unknown: String, caption: String?) -> String? {
        applies(direction) || direction == .UNKNOWN ? unknown : caption
    }

    public protocol Captions {
        func unknown() -> String
        func peak(regen: Bool, watts: Int64) -> String
    }

    public static func readoutCaption(_ p: RidingValues.Power, _ captions: Captions) -> String? {
        if applies(p.direction) || p.direction == .UNKNOWN { return captions.unknown() }
        let regen = p.direction == .REGEN && (p.watts.map { $0 < 0 } ?? false)
        let peak = abs(regen ? p.peakRegenW : p.peakDrawW)
        return peak < 1 ? nil : captions.peak(regen: regen, watts: RidingValues.round(peak))
    }
}

/// The slow drift that keeps a long ride from burning the screen, and the chrome's dim after three minutes.
public enum RidingBurnIn {
    public static let AMPLITUDE_DP: Float = 4
    public static let PERIOD_X_MS: Int64 = 11 * 60_000, PERIOD_Y_MS: Int64 = 7 * 60_000
    public static let CHROME_FULL_MS: Int64 = 3 * 60_000, CHROME_RAMP_MS: Int64 = 60_000
    public static let CHROME_DIM: Float = 0.8

    public static func offsetDp(_ elapsedMs: Int64) -> (x: Float, y: Float) {
        let t = Double(max(0, elapsedMs))
        let amp = Double(AMPLITUDE_DP)
        let twoPi: Double = 2 * Double.pi
        let x = amp * sin(twoPi * t / Double(PERIOD_X_MS))
        let y = amp * sin(twoPi * t / Double(PERIOD_Y_MS))
        return (Float(x), Float(y))
    }

    public static func chromeAlpha(_ elapsedMs: Int64) -> Float {
        if elapsedMs <= CHROME_FULL_MS { return 1 }
        let ramp = min(1, Double(elapsedMs - CHROME_FULL_MS) / Double(CHROME_RAMP_MS))
        let eased = ramp * ramp * (3 - 2 * ramp)
        let dim = Double(1 - CHROME_DIM)   // Java: (1 - 0.8f) in float, widened
        return Float(1 - dim * eased)
    }
}

/// Saved switches the screen reads; their meaning on iOS is in riding-logic-STATE.md (status bar, rotation lock).
public enum RidingBars {
    public static let HIDE_STATUS_BAR_KEY = "riding_hide_status_bar"
    public static func hidesStatusBar(_ stored: Bool?) -> Bool { stored == true }
}

public enum RidingRotation {
    public static let KEY = "riding_rotation", LOCK = "lock", FOLLOW = "follow"
    /// Anything but "follow" locks, a missing or unknown value included.
    public static func locks(_ stored: String?) -> Bool { stored != FOLLOW }
}

/// The Widgets/readings grid's span rules (Android's ReadingSpan).
public enum ReadingSpan {
    public static func last(count: Int, columns: Int) -> Int {
        if count <= 0 || columns <= 1 { return 1 }
        return columns - (count - 1) % columns
    }

    public static func splitThree(count: Int, columns: Int, width: Int, budget: Int, gap: Int, fullTile: Int) -> Bool {
        if count != 3 || columns != 3 || width <= 0 || budget <= 0 || fullTile <= 0 { return false }
        let across = javaDiv(width - 2 * gap, 3), half = javaDiv(width - gap, 2), rowHeight = javaDiv(budget - gap, 2)
        if across <= 0 || half <= 0 || rowHeight < fullTile { return false }
        return squareness(budget, across) > squareness(rowHeight, half)
    }

    private static func javaDiv(_ a: Int, _ b: Int) -> Int { Int(Int32(truncatingIfNeeded: a) / Int32(b)) }

    private static func squareness(_ height: Int, _ width: Int) -> Double { abs(log(Double(height) / Double(width))) }

    public static func width(span: Int, cellWidth: Int, gap: Int) -> Int {
        let cells = max(1, span)
        return cells * cellWidth + (cells - 1) * gap
    }

    public static func refit(sameSpace: Bool, natural: Int, perRow: Int, lastMode: Bool) -> Bool {
        !sameSpace || natural > perRow && !lastMode
    }
}

/// When the screen stays awake (Android's KeepScreenOn.wanted, from MainActivity): always while riding mode is shown,
/// otherwise while recording with the keep-awake setting on, and never in the background. On iOS the app's form of it
/// is UIApplication.isIdleTimerDisabled (see riding-logic-STATE.md).
public enum KeepScreenOn {
    public static let SETTING_KEY = "keep_screen_awake"
    public static func wanted(resumed: Bool, keepAwakeSetting: Bool, recording: Bool, ridingShown: Bool) -> Bool {
        resumed && keepAwakeSetting && recording || resumed && ridingShown
    }
}
