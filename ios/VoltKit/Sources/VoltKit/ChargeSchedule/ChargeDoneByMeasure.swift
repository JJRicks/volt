// Port of ScooterService.java's Charge done by measuring paths (chargeMeasureOffered, bufferedChargeStart,
// startChargeMeasure, cancelChargeMeasure, scheduleChargeNow, updateChargeMeasure, retargetChargeMeasure, armMeasured,
// endChargeMeasure): before a one-shot arming, Charge done by may first measure for up to about ten minutes, only when the
// pack model would otherwise plan for a fresh charge because Volt did not see this one begin. ChargeMeasureWindow (already
// ported) keeps the window; this drives it and arms through ChargeScheduleController. It returns what to tell the owner
// as data (Notice); the app shows it (a toast on screen, a notification out of sight, as Android does) and keeps the
// connection while measuring() or arming.
import Foundation

public final class ChargeDoneByMeasure {
    /// What the service reads around the window (ScooterService's own fields), supplied by the app.
    public protocol Environment: AnyObject {
        /// Not shutting down and not simulating (Android: !destroyed && !simulating()).
        var usable: Bool { get }
        /// The selected scooter's profile id, "" for none.
        var profileId: String { get }
        /// Notifications are allowed (the window's result is posted when Volt is out of sight).
        var notificationsAllowed: Bool { get }
        /// Volt is on screen.
        var visible: Bool { get }
        /// ChargeProgressTracker.progress for the profile at this elapsed time.
        func progress(_ profile: String, _ mono: Int64) -> ChargeProgressTracker.Progress?
        /// The current charging estimate follows the stock pack model (ChargingEstimate.Result.stockPackModel).
        var stockPackModel: Bool { get }
        var nowWall: Int64 { get }
        var nowMono: Int64 { get }
        /// Report diagnostics: a measuring step (MEASURE_START, MEASURE_CANCEL, MEASURE_ARM, MEASURE_NOT_SET).
        func measured(_ op: ChargeScheduleController.Op)
    }
    /// What the owner hears when the window ends (Android's chargeDoneNotice / doneByStartSent).
    public enum Notice: Equatable {
        /// Armed while on screen with its start confirmed: the short "start sent" line for startWallMs.
        case startSent(startWallMs: Int64)
        /// Armed: measured (the charge's age known) or planned cautiously, with the start and the finish. confirmedStart:
        /// the start the scooter confirmed in time (Android's measuredStartSent), 0 when none; with it, Volt out of sight
        /// adds "Safe to disconnect" (service_done_safe_to_disconnect), and the app can withdraw the notice if the plan changes.
        case armed(measured: Bool, startWallMs: Int64, doneByWallMs: Int64, confirmedStart: Int64)
        /// The arming answered nothing but Charge done by is not on (service_measure_off).
        case off
        /// The arming was refused: its answer, already shown text (service_measure_result).
        case result(String)
        /// The window ended without arming: why (service_measure_not_set with ChargeMeasureWindow's reason).
        case notSet(ChargeMeasureWindow.Reason?)
        /// Volt closed with a window open or arming (service_measure_closed): nothing more will arm.
        case closed
    }

    public let window = ChargeMeasureWindow()
    private let controller: ChargeScheduleController
    private let driver: ChargeScheduleController.Driver
    private let env: Environment
    private var measuredStartSent: Int64 = 0
    /// Hears how each window ended.
    public var notice: ((Notice) -> Void)?

    public init(controller: ChargeScheduleController, driver: ChargeScheduleController.Driver, environment: Environment) {
        self.controller = controller; self.driver = driver; env = environment
    }

    public func measuring() -> Bool { window.active() }
    public func arming() -> Bool { window.arming() }
    /// Whole minutes left, rounded up.
    public func minutesLeft() -> Int { Int((window.remainingMs(env.nowMono) + 59_999) / 60_000) }

    public func offered() -> Bool {
        if !env.usable || window.active() || env.profileId.isEmpty || !env.notificationsAllowed { return false }
        let plan = controller.view()
        if plan.busy || plan.doneByEnabled || plan.doneByBlockedReason != nil { return false }
        guard let progress = env.progress(env.profileId, env.nowMono), !progress.startObserved, !progress.ageInferred, env.stockPackModel else { return false }
        guard let start = bufferedStart(plan.doneByMinuteOfDay) else { return false }
        return ChargeMeasureWindow.useful(env.nowWall, start)
    }
    /// Start of today's buffered plan; nil when it would charge now or has no estimate.
    func bufferedStart(_ minute: Int) -> Int64? {
        let c = driver.context()
        // A plan computed from live readings: the live connection is enough; arming asks ready.
        guard c.linked, let estimate = c.estimateMinutes, estimate.isFinite, estimate > 0 else { return nil }
        guard let plan = try? ChargeScheduleController.plan(c.now, minute, estimate, c.zone, c.wholeHours) else { return nil }
        return plan.startNow ? nil : plan.startWallMs
    }
    @discardableResult
    public func start() -> Bool {
        if !offered() { return false }
        let minute = controller.view().doneByMinuteOfDay
        guard let start = bufferedStart(minute) else { return false }
        if !env.usable || window.active() || env.profileId.isEmpty || !ChargeMeasureWindow.useful(env.nowWall, start) { return false }
        guard window.start(env.profileId, minute, env.nowMono, env.nowWall, start) else { return false }
        env.measured(.measureStart)
        return true
    }
    /// The owner's Stop measuring: an explicit choice, so nothing is armed and nothing is said.
    public func cancel() {
        if !window.active() || window.arming() { return }
        env.measured(.measureCancel); window.finish()
    }
    /// The owner's Schedule now: arm with what is known, the cautious fresh-charge plan if age is not.
    public func scheduleNow() {
        if !window.active() || window.arming() { return }
        let progress = env.progress(window.profile, env.nowMono)
        arm(progress != nil && (progress!.startObserved || progress!.ageInferred))
    }
    /// One tick (Android runs it with each reading).
    public func update() {
        if !window.active() || window.arming() { return }
        let c = driver.context(), mono = env.nowMono
        let progress = env.progress(window.profile, mono)
        let known = progress != nil && (progress!.startObserved || progress!.ageInferred) && controller.view().doneByBlockedReason == nil
        let decision = window.evaluate(mono, env.profileId, c.linked, c.ready, c.charging, known)
        if decision.step == .arm { arm(decision.measured) }
        else if decision.step == .notSet { end(decision.message) }
    }
    /// A finish time edited while measuring (call after setDoneTime answered nil): the window can only end sooner, and a
    /// plan that must already start arms at once.
    public func retarget(_ minute: Int) {
        if !window.active() || window.arming() { return }
        let nowMono = env.nowMono, nowWall = env.nowWall
        if let start = bufferedStart(minute), ChargeMeasureWindow.useful(nowWall, start) { window.retarget(minute, nowMono, nowWall, start); return }
        let progress = env.progress(window.profile, nowMono)
        arm(progress != nil && (progress!.startObserved || progress!.ageInferred))
    }
    private func arm(_ measured: Bool) {
        window.arm(); env.measured(.measureArm); measuredStartSent = 0
        controller.setDoneEnabled(true, { [self] result in
            if !window.active() { return }
            let plan = controller.view(); let armed = result == nil && plan.doneByEnabled
            window.finish()
            // Consumed here: this arm's confirmed start, for this notice only (chargeDoneNotice).
            let safeStart = armed ? measuredStartSent : 0; measuredStartSent = 0
            if armed && env.visible && safeStart > 0 { notice?(.startSent(startWallMs: plan.startWallMs)); return }
            notice?(armed ? .armed(measured: measured, startWallMs: plan.startWallMs, doneByWallMs: plan.doneByWallMs, confirmedStart: safeStart)
                    : result == nil ? .off : .result(ChargeScheduleText.shown(result) ?? ""))
        }, confirmed: { [self] start in measuredStartSent = start })
    }
    /// Volt is closing (ScooterService.onDestroy): cancel the controller first (controller.cancel(.serviceEnded), which
    /// answers no completion, so an arming in flight never reports), then this: a window open or arming is finished and
    /// the owner is told measuring was closed.
    public func close() {
        if !window.active() { return }
        window.finish(); measuredStartSent = 0; notice?(.closed)
    }
    /// A window that cannot finish is never silent: the owner hears why nothing was armed.
    private func end(_ reason: ChargeMeasureWindow.Reason?) {
        if !window.active() { return }
        env.measured(.measureNotSet); window.finish(); notice?(.notSet(reason))
    }
}
