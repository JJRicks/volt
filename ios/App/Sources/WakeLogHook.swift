// DEBUG builds only: the wake log's app side (VoltKit's WakeLog holds the rules). Installed at launch (RestorationDebug,
// which also hands a background relaunch the last launch's arguments) and from the hardware sweep's DEBUG hook; does
// nothing unless launched with one of:
//
//   -VoltWakeLog               write Documents/wake-log-<UTC>.txt (state, link, rx/tx by command and kind, timer,
//                              bg-left), appended and flushed line by line, capped at 5 MB
//   -VoltWakeHold              keep the link when Volt leaves the screen, this launch only (a DEBUG work reason; the
//                              saved "Stay connected in background" setting is untouched)
//   -VoltWakeQuiet <seconds>   once Volt has been in the background for 20 s, withhold polls for that long, then resume
//
// Ignored in a render launch (-voltRender) and a sweep launch (-VoltHardwareSweep). Nothing here is in a Release build.

#if DEBUG
import Combine
import UIKit
import VoltKit

final class WakeLogHook {
    private(set) static var current: WakeLogHook?

    let log: WakeLog
    let options: WakeLogOptions
    private weak var model: AppModel?
    private var watches: [AnyCancellable] = []
    private var phaseWatch: AnyCancellable?
    private var lastPhase: ScooterConnection.Phase?
    private var timer: Timer?
    /// The saved scooter the last identity line named (the header's at launch), and whether a simulated session was marked.
    private var identity: UUID?
    /// The last identity line (or the header) had no serial yet: it is written again once the session reads one.
    private var identityLacksSerial = false
    private weak var identified: ScooterConnection?
    private var identityWatch: AnyCancellable?

    /// The app's one call (HardwareSweepHook's onAppear): once per launch.
    static func install(_ model: AppModel, arguments: [String] = ProcessInfo.processInfo.arguments) {
        guard current == nil else { return }
        let options = WakeLogOptions.parse(arguments)
        guard options.any else { return }
        // The sleep-inclusive clock (Android's elapsedRealtime): time asleep counts, in the ms column, the 20 s wait
        // and the quiet window.
        let launch = SessionClock.continuousMs()
        let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let nowWall = Int64(Date().timeIntervalSince1970 * 1000)
        let file = options.log ? folder.flatMap { WakeLogFile(folder: $0, startedAtMs: nowWall) } : nil
        let hook = WakeLogHook(model: model, options: options, sink: file,
                               monoMs: { SessionClock.continuousMs() - launch },
                               wallMs: { Int64(Date().timeIntervalSince1970 * 1000) },
                               backgroundLeft: { UIApplication.shared.backgroundTimeRemaining })
        hook.start(state: WakeLogHook.state(UIApplication.shared.applicationState))
        current = hook
    }

    init(model: AppModel, options: WakeLogOptions, sink: WakeLogSink?, monoMs: @escaping () -> Int64,
         wallMs: @escaping () -> Int64, backgroundLeft: @escaping () -> Double) {
        self.model = model
        self.options = options
        log = WakeLog(options: options, sink: sink, monoMs: monoMs, wallMs: wallMs, backgroundLeft: backgroundLeft)
    }

    /// Taps every new session, follows the connection's phases and the app's state, and (-VoltWakeHold) adds the
    /// DEBUG work reason. Tests call it without the notifications' timer.
    func start(state: WakeLog.AppState, notifications: Bool = true) {
        guard let model else { return }
        let build = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") + " ("
            + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?") + ")"
        let scooter = model.activeScooter
        log.header(build: build, model: scooter?.modelName ?? "", serial: scooter?.serial)
        identity = scooter?.id
        identityLacksSerial = scooter != nil && scooter?.serial == nil
        log.setState(state)
        log.onFailure = { [weak self] in self?.failed() }
        ScooterConnection.debugSessionStarted = { [weak self] session, connection in
            guard let self else { return }
            self.identify(connection)
            session.wakeTap = self.log
        }
        if let session = model.connection?.session { session.wakeTap = log }
        watches.append(model.$connection.sink { [weak self] c in self?.follow(c) })
        if options.hold { holdOutOfSight(model) }
        guard notifications else { return }
        let center = NotificationCenter.default
        let states: [(Notification.Name, WakeLog.AppState)] = [
            (UIApplication.didBecomeActiveNotification, .active), (UIApplication.willResignActiveNotification, .inactive),
            (UIApplication.didEnterBackgroundNotification, .background), (UIApplication.willEnterForegroundNotification, .inactive),
        ]
        for (name, new) in states {
            watches.append(center.publisher(for: name).sink { [weak self] _ in self?.log.setState(new) })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.log.tick() }
    }

    /// The link lines from the connection's phase: connecting (a pending connect to the saved scooter's peripheral),
    /// searching (a scan for it, its peripheral not known yet), ready, lost (the session's failure, else the phase), and
    /// cancelled (a pending connect or search closed before it was ready, with the close's cause).
    private func follow(_ connection: ScooterConnection?) {
        lastPhase = nil
        followed = connection
        phaseWatch = connection?.$phase.sink { [weak self] phase in self?.phase(phase) }
    }

    /// The connection whose phases are followed (for a cancel's cause).
    private weak var followed: ScooterConnection?

    func phase(_ new: ScooterConnection.Phase) {
        let old = lastPhase
        lastPhase = new
        guard old != new else { return }
        switch new {
        case .connecting, .reconnecting:
            if old != .connecting && old != .reconnecting && old != .ready { log.lastFailure = nil; log.link("connecting") }
            if old == .ready { lost(new); log.link("connecting") }
        case .searching:
            if old == .ready { lost(new) }
            log.link("searching")
        case .ready:
            log.lastFailure = nil
            log.link("ready")
        case .closed:
            if old == .ready { lost(new) } else if let old, WakeLogHook.attempting(old) { cancelled() }
        default: if old == .ready { lost(new) }
        }
    }

    /// A connect or search under way, not yet ready: what a close cancels.
    private static func attempting(_ p: ScooterConnection.Phase) -> Bool {
        switch p {
        case .searching, .connecting, .reconnecting, .checkingOwner, .opening, .waitingForBluetooth: return true
        default: return false
        }
    }

    /// The pending connect (or search, or wait for Bluetooth) was cancelled: by the ten-second background stop, the
    /// off-reconnect hold, the owner, or a replacing connection.
    private func cancelled() {
        log.lastFailure = nil
        log.link("cancelled: " + (followed?.closeCause?.rawValue ?? "closed"))
    }

    /// A session about to start: a simulated one is marked; another saved scooter gets an identity line (model, the
    /// serial's last 4).
    private func identify(_ connection: ScooterConnection) {
        if connection.isSimulated {
            // Back on a real scooter after this, its identity line is written again.
            identity = nil
            identityLacksSerial = false
            log.note("session simulated")
            return
        }
        guard let id = connection.scooterID, let s = model?.store.scooter(id) else { return }
        if id != identity {
            identity = id
            identityLacksSerial = s.serial == nil
            writeIdentity(s.modelName, s.serial)
        }
        guard identityLacksSerial else { return }
        // Named again once this connection's session has read the serial (set just before its phase reaches ready).
        identified = connection
        identityWatch = connection.$phase.sink { [weak self] p in if p == .ready { self?.completeIdentity() } }
    }

    /// The scooter named without a serial (new on this phone): named again once its session has read one.
    private func completeIdentity() {
        guard identityLacksSerial, let id = identity, let c = identified, c.scooterID == id, let serial = c.serial,
              let s = model?.store.scooter(id) else { return }
        identityLacksSerial = false
        identityWatch = nil
        // The saved record takes the serial just after this phase: the model's name comes from the session's serial.
        writeIdentity(ModelNames.modelName(DeviceIdentity(serial: serial, advertisedPid: s.advertisedPid)), serial)
    }

    private func writeIdentity(_ modelName: String, _ serial: String?) {
        let model = modelName.isEmpty ? "?" : modelName
        log.note("scooter \(model) …" + (serial.map { String($0.suffix(4)) } ?? "?"))
    }

    /// A session failure while the link isn't ready (an owner check, a connect) gets its own line now; one that ends a
    /// ready link is named by the next "link lost" line.
    private func failed() {
        guard lastPhase != .ready, let name = log.lastFailure else { return }
        log.lastFailure = nil
        log.link("failed: " + name)
    }

    private func lost(_ new: ScooterConnection.Phase) {
        log.link("lost: " + (log.lastFailure ?? WakeLogHook.name(new)))
        log.lastFailure = nil
    }

    /// -VoltWakeHold: the app's own reasons, plus the DEBUG one, through the policy's usual path.
    private func holdOutOfSight(_ model: AppModel) {
        model.workReasonsSource = { [weak model] in
            guard let model else { return .none }
            let mine = model.workReasonsSource
            model.workReasonsSource = nil
            var reasons = model.workReasons
            model.workReasonsSource = mine
            reasons.debugHold = true
            return reasons
        }
        model.applyWorkPolicy()
    }

    static func state(_ s: UIApplication.State) -> WakeLog.AppState {
        switch s {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        @unknown default: return .inactive
        }
    }

    static func name(_ p: ScooterConnection.Phase) -> String {
        switch p {
        case .idle: return "idle"
        case .closed: return "closed"
        case .stopped: return "stopped"
        case .waitingForBluetooth: return "waiting-for-bluetooth"
        case .searching: return "searching"
        case .connecting: return "connecting"
        case .reconnecting: return "reconnecting"
        case .checkingOwner: return "checking-owner"
        case .opening: return "opening"
        case .ready: return "ready"
        }
    }
}
#endif
