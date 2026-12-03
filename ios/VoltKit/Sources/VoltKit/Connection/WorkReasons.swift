// When the scooter's connection is kept with Volt out of sight: Android's WorkReasons (pure, every answer held to the
// Java by ios/Parity/connection-v1.json), and ScooterService's ten-second background stop around it (BackgroundStop).

import Foundation

/// Android's WorkReasons: the work that keeps Volt connected out of sight, in one place.
public struct WorkReasons: Equatable {
    public var recording, chargeRecording, holding, chargeAlertHold, chargeLiveHold, phoneSaving: Bool

    public init(recording: Bool = false, chargeRecording: Bool = false, holding: Bool = false, chargeAlertHold: Bool = false,
                chargeLiveHold: Bool = false, phoneSaving: Bool = false) {
        self.recording = recording; self.chargeRecording = chargeRecording; self.holding = holding
        self.chargeAlertHold = chargeAlertHold; self.chargeLiveHold = chargeLiveHold; self.phoneSaving = phoneSaving
    }

    /// No work at all.
    public static let none = WorkReasons()

    #if DEBUG
    /// DEBUG only: -VoltWakeHold keeps the link out of sight for one launch (WakeLog), like the Background connection.
    public var debugHold = false
    private var debug: Bool { debugHold }
    #else
    private var debug: Bool { false }
    #endif

    /// Keeps the CPU awake, asks Android to show the foreground notice at once, and keeps that notice ongoing.
    public var keepsWorking: Bool {
        recording || chargeRecording || holding || chargeAlertHold || chargeLiveHold || phoneSaving || debug
    }

    /// The connection notice can't be swiped away: active work, or a connected scooter.
    public func ongoing(connected: Bool) -> Bool { keepsWorking || connected }

    /// The service keeps going and no ten-second stop is pending: Volt is on screen, work is running, or the owner turned
    /// on the background connection.
    public func keepsServiceUp(visible: Bool, backgroundConnection: Bool) -> Bool {
        visible || keepsWorking || backgroundConnection
    }

    /// The ten-second stop's question. The simulator does no work out of sight, so it keeps going only while Volt is on
    /// screen; otherwise as above.
    public func keepsServiceUp(visible: Bool, backgroundConnection: Bool, simulating: Bool) -> Bool {
        simulating ? visible : keepsServiceUp(visible: visible, backgroundConnection: backgroundConnection)
    }

    /// Leaving Volt (or showing it again) arms no ten-second stop. The live hold counts only on leaving. Saving a phone
    /// ride was never on this list: the stop itself waits for the save (keepsServiceUp counts it).
    public func skipsTenSecondStop(leaving: Bool, backgroundConnection: Bool) -> Bool {
        recording || chargeRecording || holding || chargeAlertHold || (leaving && chargeLiveHold) || backgroundConnection || debug
    }
}

/// ScooterService's visibility and background deadline, for the connection: leaving Volt with no work and the
/// Background connection off arms a ten-second stop (applyVisibility); when it comes due with still nothing keeping
/// the connection (backgroundStop), the link ends as BleController.suspend ends it. Showing Volt again cancels it.
/// Times are SessionScheduler.nowMs (Android's elapsedRealtime). Decisions only: the app owns the timer.
public struct BackgroundStop: Equatable {
    /// ScooterService.applyVisibility's ten seconds.
    public static let delayMs: Int64 = 10_000

    /// Volt is on screen (MainActivity's onResume to onPause; the iPhone's scene is active).
    public private(set) var visible = true
    /// When the pending stop comes due (Android's backgroundDeadlineMs), 0 for none.
    public private(set) var deadlineMs: Int64 = 0

    public init(visible: Bool = true) { self.visible = visible }

    /// What a change of visibility asks of the app.
    public enum Shown: Equatable {
        /// Nothing new: no stop pending (it was cancelled, or skipped because something keeps the connection).
        case none
        /// A stop is pending: check again at `deadlineMs` (backgroundStop).
        case armed(deadlineMs: Int64)
        /// Volt came back to the front: no stop pending, and auto_connect may connect (applyWorkPolicy(true)).
        case returned
    }

    /// Android's applyVisibility(value): returning cancels the deadline; leaving arms ten seconds unless a reason or the
    /// Background connection skips it.
    public mutating func setVisible(_ value: Bool, nowMs: Int64, reasons: WorkReasons, backgroundConnection: Bool) -> Shown {
        let wasVisible = visible
        visible = value
        if value {
            deadlineMs = 0
            return wasVisible ? .none : .returned
        }
        guard wasVisible else { return deadlineMs > 0 ? .armed(deadlineMs: deadlineMs) : .none }
        if reasons.skipsTenSecondStop(leaving: true, backgroundConnection: backgroundConnection) {
            deadlineMs = 0
            return .none
        }
        deadlineMs = nowMs + BackgroundStop.delayMs
        return .armed(deadlineMs: deadlineMs)
    }

    /// What backgroundStop decides when its timer runs.
    public enum Due: Equatable {
        /// Something keeps the connection now (Volt shown, work, the Background connection): the deadline is cancelled.
        case keep
        /// No deadline pending: nothing to do.
        case none
        /// Not due yet (a timer ran early): check again after this many ms.
        case wait(ms: Int64)
        /// End the connection now (stopIdleWork: BleController.suspend).
        case stop
    }

    /// Android's backgroundStop.run (keep-on's wait and the automatic ride copy aren't on the iPhone yet).
    public mutating func due(nowMs: Int64, reasons: WorkReasons, backgroundConnection: Bool, simulating: Bool) -> Due {
        if reasons.keepsServiceUp(visible: visible, backgroundConnection: backgroundConnection, simulating: simulating) {
            deadlineMs = 0
            return .keep
        }
        if deadlineMs == 0 { return .none }
        let remaining = deadlineMs - nowMs
        if remaining > 0 { return .wait(ms: remaining) }
        deadlineMs = 0
        return .stop
    }

    /// Android's applyWorkPolicy(false) after a reason or the Background connection changed: whatever keeps the service
    /// up cancels a pending stop (cancelBackgroundDeadline); out of sight with nothing keeping it and no deadline still
    /// running, the connection ends at once (`if(!workAllowed())stopIdleWork()`).
    public mutating func reconsider(nowMs: Int64, reasons: WorkReasons, backgroundConnection: Bool) -> Due {
        if reasons.keepsServiceUp(visible: visible, backgroundConnection: backgroundConnection) {
            deadlineMs = 0
            return .keep
        }
        if deadlineMs > nowMs { return .wait(ms: deadlineMs - nowMs) }
        deadlineMs = 0
        return .stop
    }
}
