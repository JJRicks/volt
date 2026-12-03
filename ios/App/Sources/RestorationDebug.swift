// DEBUG builds only: testing Bluetooth state restoration on the real iPhone.
//
//   -VoltRestoreKill <seconds>   once Volt has been out of sight that long, it ends its own process the way iOS ends a
//                                background app under memory pressure (SIGKILL: not a force quit, which would stop
//                                iOS relaunching it). Once per launch; never carried into a relaunch.
//
// iOS relaunches the app with no launch arguments, so the wake log's arguments (-VoltWakeLog, -VoltWakeQuiet; never
// -VoltWakeHold) given to a launch from the Mac are kept (DEBUG settings only) and reused by a launch in the background;
// a foreground launch without them clears them. The wake log then records the relaunch: the launch line (foreground or
// background, and whether iOS named Volt's central), what was restored and the plan, the link's lines (time to
// reconnect, from the ms column) and the recording ride's samples and gaps. Nothing here is in a Release build.

#if DEBUG
import Combine
import Darwin
import UIKit
import VoltKit

enum RestorationDebug {
    /// Where the wake log's arguments are kept for a relaunch.
    static let wakeArgumentsKey = "debug.wake-arguments"
    private static var watches: [AnyCancellable] = []
    private static var killTimer: Timer?
    private static var lastRideLine: (samples: Int64, gaps: Int64, atMs: Int64)?

    /// The wake log's arguments for this launch: its own; or, launched in the background with none, the last ones given.
    static func wakeArguments(_ own: [String], background: Bool, defaults: UserDefaults) -> [String] {
        // -VoltWakeHold is this launch's only: a relaunch keeps the link by its own reasons (a ride, the Background
        // connection) or ends it after ten seconds, which is what a relaunch test looks at.
        let o = WakeLogOptions.parse(own)
        var mine: [String] = o.log ? ["-VoltWakeLog"] : []
        if o.quietSeconds > 0 { mine += ["-VoltWakeQuiet", String(o.quietSeconds)] }
        if !mine.isEmpty { defaults.set(mine, forKey: wakeArgumentsKey); return own }
        if background, let kept = defaults.stringArray(forKey: wakeArgumentsKey) { return kept }
        if !background { defaults.removeObject(forKey: wakeArgumentsKey) }
        return own
    }

    static func launched(_ model: AppModel, forBluetooth: Bool, state: UIApplication.State) {
        let arguments = ProcessInfo.processInfo.arguments
        let background = state == .background
        WakeLogHook.install(model, arguments: wakeArguments(arguments, background: background, defaults: model.settings))
        if let hook = WakeLogHook.current {
            hook.log.note("launch \(background ? "background" : "foreground")" + (forBluetooth ? " bluetooth" : ""))
            model.restoration.onRelaunch = { restored, plan in
                hook.log.note("relaunch restored \(restored.count) mine \(plan.adopt == nil ? 0 : 1) other \(plan.release.count) "
                              + "connect \(plan.connect ? 1 : 0) recording \(model.rides.recording ? 1 : 0)")
                rideLine(model, hook.log, force: true)
            }
            watches.append(model.rides.$active.sink { _ in DispatchQueue.main.async { rideLine(model, hook.log, force: false) } })
        }
        armKill(arguments)
    }

    /// The recording ride's samples and gaps: at a relaunch, at a new gap, and at most every 30 s otherwise.
    private static func rideLine(_ model: AppModel, _ log: WakeLog, force: Bool) {
        guard let ride = model.rides.active else { return }
        let now = SessionClock.continuousMs()
        if !force, let last = lastRideLine, last.gaps == ride.gapCount, now - last.atMs < 30_000 { return }
        lastRideLine = (ride.sampleCount, ride.gapCount, now)
        log.note("ride samples \(ride.sampleCount) gaps \(ride.gapCount)")
    }

    /// -VoltRestoreKill <seconds>: this launch's own argument only.
    private static func armKill(_ arguments: [String]) {
        guard let at = arguments.firstIndex(of: "-VoltRestoreKill"), at + 1 < arguments.count,
              let seconds = Int64(arguments[at + 1]), seconds > 0 else { return }
        var leftAt: Int64?
        let center = NotificationCenter.default
        watches.append(center.publisher(for: UIApplication.didEnterBackgroundNotification).sink { _ in leftAt = SessionClock.continuousMs() })
        watches.append(center.publisher(for: UIApplication.willEnterForegroundNotification).sink { _ in leftAt = nil })
        // A timer: it runs while Volt is awake out of sight (the scooter's reports wake it every second).
        killTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            guard let leftAt, SessionClock.continuousMs() - leftAt >= seconds * 1000 else { return }
            WakeLogHook.current?.log.note("kill")
            kill(getpid(), SIGKILL)
        }
    }
}
#endif
