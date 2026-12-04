// The one owner of what riding mode changes on the phone itself: the screen's brightness and the idle timer (both
// phone-wide on iOS, unlike Android's per-window brightness and FLAG_KEEP_SCREEN_ON), and the orientation lock.
// Riding mode asks; this decides and always puts the phone back: on leaving, on the app going to the background, before
// a scene is torn down, and at the next launch after a run that ended without leaving (a crash). Two scenes or a rebuilt
// scene share the one owner, so neither can leave the other's change behind.
//
// The phone itself is behind `RidingPhoneControls` (UIScreen, UIApplication and the window scene in the app; a recorder
// in tests). Pure logic: no clock, no UIKit.
import Foundation

public protocol RidingPhoneControls: AnyObject {
    /// The screen's brightness, 0...1 (UIScreen.main.brightness).
    var brightness: Double { get set }
    /// UIApplication.isIdleTimerDisabled.
    func setIdleTimerDisabled(_ disabled: Bool)
    /// Holds the interface in its current orientation (true) or lets it follow the phone again (false).
    func holdOrientation(_ hold: Bool)
}

/// Where a brightness to put back is kept across a crash (an iPhone-only key outside Android's settings).
public protocol RidingPhoneMemory: AnyObject {
    var savedBrightness: Double? { get set }
}

public final class RidingPhone {
    public static let shared = RidingPhone()

    private weak var controls: RidingPhoneControls?
    private var memory: RidingPhoneMemory?
    /// The brightness before riding mode first changed it; nil while riding mode has changed nothing.
    public private(set) var original: Double?
    /// What riding mode wants while it is in front.
    private var wantedLevel: Double?
    private var wantAwake = false, wantHold = false
    /// Outside riding mode: a ride records, Volt is in front and Keep screen awake is on (KeepScreenOn.wanted's first
    /// half; the app works it out and hands it here, so the idle timer has this one owner).
    public private(set) var recordingAwake = false
    /// Riding mode is open (owner of the changes), and the app is in front.
    public private(set) var open = false
    public private(set) var foreground = true
    /// What this owner last applied (for tests and for a second scene).
    public private(set) var awakeApplied = false, holdApplied = false

    public init() {}

    /// The app's phone and memory, once at launch. A brightness left by a run that ended inside riding mode is put back.
    public func attach(_ controls: RidingPhoneControls, memory: RidingPhoneMemory?) {
        self.controls = controls
        self.memory = memory
        if let left = memory?.savedBrightness, !open {
            controls.brightness = left
            memory?.savedBrightness = nil
        }
    }

    /// Riding mode opened (or was rebuilt: a second call while open changes nothing it already holds).
    public func enter() {
        open = true
        apply()
    }

    /// Riding mode's wishes at each refresh: a brightness level (nil: the phone's own), keep awake, hold the orientation.
    public func want(level: Double?, awake: Bool, holdOrientation: Bool) {
        wantedLevel = level
        wantAwake = awake
        wantHold = holdOrientation
        apply()
    }

    /// Keep the screen awake for a recording outside riding mode (MainActivity's keep-awake look, every refresh).
    public func setRecordingAwake(_ awake: Bool) {
        recordingAwake = awake
        guard let controls else { return }
        let want = (open && foreground && wantAwake) || awake
        if want != awakeApplied { awakeApplied = want; controls.setIdleTimerDisabled(want) }
    }

    /// The app went to the background (true: came back).
    public func setForeground(_ inFront: Bool) {
        foreground = inFront
        apply()
    }

    /// Riding mode left, by any path: everything is put back.
    public func leave() {
        open = false
        // The next riding mode starts from the scene's state it's given (RidingHost.open), never from this one's.
        foreground = true
        wantedLevel = nil
        wantAwake = false
        wantHold = false
        apply()
        // Cleared on every way out, whatever was applied before, unless a recording outside riding mode keeps it.
        controls?.setIdleTimerDisabled(recordingAwake)
        awakeApplied = recordingAwake
    }

    private func apply() {
        guard let controls else { return }
        let active = open && foreground
        // Brightness: remember the phone's own before the first change; put it back whenever riding mode isn't in front
        // or wants the phone's own.
        if active, let level = wantedLevel {
            if original == nil {
                original = controls.brightness
                memory?.savedBrightness = original
            }
            if controls.brightness != level { controls.brightness = level }
        } else if let back = original {
            controls.brightness = back
            original = nil
            memory?.savedBrightness = nil
        }
        let awake = active && wantAwake || recordingAwake
        if awake != awakeApplied { awakeApplied = awake; controls.setIdleTimerDisabled(awake) }
        let hold = open && wantHold
        if hold != holdApplied { holdApplied = hold; controls.holdOrientation(hold) }
    }
}
