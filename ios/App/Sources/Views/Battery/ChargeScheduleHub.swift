// Android's ScooterService composition of ChargeScheduleController (schedules(), chargeScheduleContext, the measuring
// paths and chargeDoneNotice) for the Battery & charging page. One controller for the app, its record kept per scooter
// (charge_schedule_owned_<scope>, never for a simulation's "simulation:" scope); every write goes through the open
// session's gated writer (Session.syncClock, Session.setChargeStart, Session.change("timed_charging")), so
// MutationGate decides each frame again and the readback confirms it. Nothing here writes at launch or at connect:
// observe() only reconciles the saved record with what the scooter reports.

import Combine
import Foundation
import UIKit
import VoltKit

final class ChargeScheduleHub: ObservableObject {
    /// The controller's view now, for the page (nil before the first look).
    @Published private(set) var view: ChargeScheduleController.View?
    /// The last answer to show (Android's toast): set by an action's completion, cleared by the page four seconds after
    /// the page is seen with it. It belongs to the scooter selected when it was said (messageScope).
    @Published var message: String? { didSet { messageScope = scope() } }
    private(set) var messageScope = ""
    /// The answer for the page now: only the selected scooter's.
    var pageMessage: String? { message != nil && messageScope == scope() ? message : nil }
    /// Charge done by's measuring window: open, arming, whole minutes left.
    @Published private(set) var measuring = false
    @Published private(set) var arming = false
    @Published private(set) var measureMinutes = 0
    /// A Volt-armed start that passed without charging, offered once per start while Volt is on screen
    /// (MainActivity.maybeShowMissedStart, from the app's root), with the scope of the scooter it belongs to.
    @Published private(set) var missed: ChargeScheduleController.Missed?
    private(set) var missedScope = ""
    /// The scooter and start whose alert was already offered (MainActivity.missedStartOffered), until Volt next comes
    /// to the front.
    private var missedOffered: (scope: String, start: Int64)?
    /// The schedule test's last result, to show once (maybeShowScheduleTestResult).
    @Published var testResult: ChargeScheduleController.TestResult?

    let controller: ChargeScheduleController
    private(set) var measure: ChargeDoneByMeasure!
    /// Internal for tests (the frame-leaves hook).
    let driver: Driver
    private let environment: MeasureEnvironment
    private weak var model: AppModel?
    private var connectionWatch: AnyCancellable?, modelWatch: AnyCancellable?
    private var tickQueued = false
    /// holding() as the work policy last saw it: a change runs the policy (Android applies it the moment a reason ends).
    private var lastHolding = false
    /// A kept "start sent / safe to disconnect" answer, withdrawn when the plan it speaks for changes (retireStartSentNotice).
    /// Saved under Android's charge_start_sent_notice and charge_start_sent_scope (noteStartSentNotice): the notice
    /// outlives the process, so a relaunch still takes it back once its plan is off or replaced (#721 r1 gate 8).
    private var keptStart: (scope: String, start: Int64)? {
        get {
            let prefs = Prefs(UserDefaultsPrefStorage(defaults))
            let start = prefs.get(PrefsRegistry.App.chargeStartSentNotice) ?? 0
            guard start > 0 else { return nil }
            return (prefs.get(PrefsRegistry.App.chargeStartSentScope) ?? "", start)
        }
        set {
            let prefs = Prefs(UserDefaultsPrefStorage(defaults))
            if let newValue, newValue.start > 0 {
                _ = prefs.set(PrefsRegistry.App.chargeStartSentNotice, newValue.start)
                _ = prefs.set(PrefsRegistry.App.chargeStartSentScope, newValue.scope)
            } else {
                _ = prefs.remove(PrefsRegistry.App.chargeStartSentNotice)
                _ = prefs.remove(PrefsRegistry.App.chargeStartSentScope)
            }
        }
    }
    private let defaults: UserDefaults
    /// The scooter the schedule test's result is about (#721 r1 gate 9): its notice is taken back for that scooter, and
    /// the dialog shows on that scooter's page only.
    private(set) var testScope = ""
    /// A test result rebuilt from its notice's own words, after iOS ended Volt (#721 r1 gate 3).
    @Published var testNoticeDialog: Opened?
    typealias Opened = Notices.Opened
    /// Each new simulation gets its own scope, so it never shows the last one's schedule.
    private var simulationRun = 0
    private weak var lastSimulation: ScooterConnection?
    private var timer: Timer?
    /// Tests: stands in for "Volt is on screen" (UIApplication's active state otherwise).
    var visibleSource: (() -> Bool)?
    /// Tests: the wall clock and zone the controller reads (the phone's otherwise).
    var wallSource: (() -> Int64)?
    var zoneSource: (() -> TimeZone)?
    /// Tests: whether the estimate follows the stock pack model (the simulated UT5 MAX's follows its charger reference).
    var stockPackModelSource: (() -> Bool)?

    init(model: AppModel, defaults: UserDefaults) {
        self.model = model
        self.defaults = defaults
        let driver = Driver()
        self.driver = driver
        controller = ChargeScheduleController(Store(defaults), driver)
        environment = MeasureEnvironment()
        driver.hub = self
        environment.hub = self
        measure = ChargeDoneByMeasure(controller: controller, driver: driver, environment: environment)
        measure.notice = { [weak self] notice in self?.heard(notice) }
        modelWatch = model.$connection.sink { [weak self] next in
            DispatchQueue.main.async { self?.attach(next) }
        }
    }

    // MARK: what the page and the work policy read

    /// Android's holding(): measuring or testing keeps the connection out of sight.
    var holding: Bool { measure.measuring() || controller.testing() }
    var connection: ScooterConnection? { model?.connection }
    var visible: Bool { visibleSource?() ?? (UIApplication.shared.applicationState == .active) }

    /// Charge done by is offered with both of its writes on this model (MainActivity.chargeDoneOffered: shown with no
    /// scooter too, held back by its reason).
    var doneByOffered: Bool {
        guard let d = connection?.session?.descriptor else { return true }
        return ControlsPages.rowOffered("timed_charging", d) && ControlsPages.rowOffered("charge_start", d)
    }
    /// The Scheduled charging test: both writes, on the UT5 MAX (ScooterService.scheduleTestOffered).
    var testOffered: Bool {
        guard let s = connection?.session else { return false }
        let d = s.descriptor
        return ControlsPages.rowOffered("timed_charging", d) && ControlsPages.rowOffered("charge_start", d)
            && s.decision("charge_start").layer == .ut5Max
    }

    // MARK: actions (each answer is shown in Android's words)

    /// - Parameter say: also given the answer's words (Home's scheduled-charging tile shows them, as MainActivity.scheduleResult).
    func setManual(_ on: Bool, say: ((String) -> Void)? = nil) {
        controller.setManualEnabled(on, { [weak self] in self?.answered($0, say: say) }, confirmed: { [weak self] in self?.startSent($0, doneBy: false) })
        tick()
    }
    func setManualStart(_ wallMs: Int64) {
        // A new manual start: a missed start's notice for this scooter is old news (Android's setManualChargeStart path).
        notices?.withdraw(.missedStart, scope())
        controller.setManualStart(wallMs, { [weak self] in self?.answered($0) }, confirmed: { [weak self] in self?.startSent($0, doneBy: false) })
        tick()
    }
    /// Charge done by's switch without the measuring offer (the offer is the page's dialog, from offerMeasure).
    func setDoneBy(_ on: Bool) {
        controller.setDoneEnabled(on, { [weak self] in self?.answered($0) }, confirmed: { [weak self] in self?.doneByStartSent($0) })
        tick()
    }
    /// savedNext: Charge done by is on but the scooter isn't ready, so the time waits for the next connection
    /// (mainScheduleSavedNext).
    func setDoneTime(hour: Int, minute: Int, savedNext: Bool = false) {
        controller.setDoneTime(hour, minute, { [weak self] result in
            guard let self else { return }
            // A finish time edited while measuring: the window can only end sooner (retarget after the answer).
            if result == nil { self.measure.retarget(hour * 60 + minute) }
            if result == nil && savedNext { self.message = L.scheduleSavedNext }
            self.answered(result)
        }, confirmed: { [weak self] in self?.doneByStartSent($0) })
        tick()
    }
    /// Whether turning Charge done by on should first offer to measure (MainActivity.offerChargeMeasure).
    var offerMeasure: Bool { measure.offered() }
    func startMeasuring() -> Bool {
        let started = measure.start()
        // A new window: the last window's notice goes (Android's startChargeMeasure: cancelChargeDoneNotice).
        if started { notices?.withdraw(.chargeDone, scope()) }
        tick()
        return started
    }
    func stopMeasuring() { measure.cancel(); tick() }
    func scheduleNow() { measure.scheduleNow(); tick() }
    func startTest() -> String? {
        // ScooterService.startScheduleTest: never while Charge done by is measuring (the test pauses that charge).
        if measure.measuring() { return L.waitMeasuring }
        let here = scope()
        let refused = controller.startTest { [weak self] result in
            guard let self else { return }
            self.testResult = result
            self.testScope = here
            // Out of sight, a result other than a clean cancel is a notice (ScooterService.scheduleTestFinished).
            let clean = result.outcome == .cancelled && result.scheduleOff && result.cleanup == nil
            if !clean && !self.visible {
                self.notices?.post(NoticeRequest(kind: .scheduleTest, scope: here, title: L.testResultTitle(result),
                                                 body: L.testResultText(result)))
            }
            self.tick()
        }
        // A new test: the last result's notice goes.
        if refused == nil { notices?.withdraw(.scheduleTest, here) }
        tick()
        return refused
    }
    func cancelTest() { controller.cancelTest(); tick() }
    /// The alert's Turn off schedule: only for the scooter the alert is about; never sent to another one.
    func turnOffMissed() {
        guard missed != nil else { return }
        missed = nil
        guard missedScope == scope() else { return }
        // Failure keeps the controller's alert, so the next time Volt comes to the front offers it again.
        controller.turnOffMissed { [weak self] result in
            guard let self else { return }
            self.message = result.map { ChargeScheduleText.shown($0) ?? $0 } ?? L.scheduleOff
            if result == nil { self.notices?.withdraw(.missedStart, self.missedScope) }
            self.tick()
        }
        tick()
    }
    /// The alert's OK: acknowledged for its own scooter only.
    func acknowledgeMissed() {
        guard missed != nil else { return }
        missed = nil
        if missedScope == scope() { controller.acknowledgeMissed(); notices?.withdraw(.missedStart, missedScope) }
        tick()
    }
    /// The alert is on screen now (Android's missedStartShown right after dialog.show()): called from the presentation's
    /// completion only, so an alert a sheet kept from appearing is not marked shown.
    func missedPresented(_ m: ChargeScheduleController.Missed) {
        if missed?.startWallMs == m.startWallMs, missedScope == scope() {
            controller.missedShown()
            notices?.withdraw(.missedStart, missedScope)
        }
        tick()
    }
    /// Volt came to the front: an unanswered missed start is offered again (MainActivity.onResume clears
    /// missedStartOffered at every return).
    func cameToFront() { if missed == nil { missedOffered = nil }; tick() }

    /// The finish time's picker for Charge done by (MainActivity.showChargeDoneTime), or nil with the reason shown.
    func doneByTimePick() -> TimePick? {
        guard connection != nil, let v = view ?? Optional(controller.view()) else { message = L.scheduleSelectScooter; return nil }
        if let blocked = v.timeBlockedReason { message = ChargeScheduleText.shown(blocked); return nil }
        return TimePick(kind: .doneBy, scope: scope(), minute: v.doneByMinuteOfDay, wholeHours: false, title: L.doneBy, zone: zone())
    }

    /// A picker answered: the start or the finish time, for the scooter it was opened for only.
    func picked(_ pick: TimePick, hour: Int, minute: Int) {
        // The selected scooter changed while the picker was open: nothing is sent (mainScheduleScooterChanged).
        guard scope() == pick.scope else { message = L.scheduleScooterChanged; return }
        switch pick.kind {
        case .start:
            guard let chosen = try? ChargeScheduleController.nextOccurrence(nowWall(), hour * 60 + (pick.wholeHours ? 0 : minute), zone()) else {
                message = TextCatalog.string("charging_schedule_choose_valid_time"); return
            }
            setManualStart(chosen)
        case .doneBy:
            let deferred = view?.doneByEnabled == true && liveSession() == nil
            setDoneTime(hour: hour, minute: minute, savedNext: deferred)
        }
    }

    #if DEBUG
    /// Renders only: the measuring row's look (the simulation never measures: Android's measuring needs a real charge).
    func renderMeasuring(_ minutes: Int) { measuring = true; measureMinutes = minutes; renderOnly = true }
    private var renderOnly = false
    #endif

    private func answered(_ result: String?, say: ((String) -> Void)? = nil) {
        if let result {
            message = ChargeScheduleText.shown(result)
            if let say, let message { say(message) }
        }
        tick()
    }

    // MARK: following the connection

    private func attach(_ next: ScooterConnection?) {
        if let next, next.isSimulated, next !== lastSimulation { simulationRun += 1; lastSimulation = next }
        driver.connectionChanged()
        next?.onChangeSent = { [weak self] session, frame in self?.driver.sent(session, frame) }
        connectionWatch = next?.objectWillChange.sink { [weak self] _ in self?.queueTick() }
        next?.onChangeFinished = { [weak self] session, outcome in self?.driver.finished(session, outcome) }
        timer?.invalidate()
        timer = next == nil ? nil : Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    private func queueTick() {
        guard !tickQueued else { return }
        tickQueued = true
        DispatchQueue.main.async { [weak self] in self?.tickQueued = false; self?.tick() }
    }

    /// Android runs these with each reading: the record against the scooter's report (never a write), the measuring
    /// window, then what the page shows.
    func tick() {
        controller.observe()
        if !waitingForFreshReadings() { measure.update() }
        let next = controller.view()
        view = next
        var follows = true
        #if DEBUG
        follows = !renderOnly
        #endif
        if follows {
            if measuring != measure.measuring() { measuring = measure.measuring() }
            if arming != measure.arming() { arming = measure.arming() }
            let minutes = measure.measuring() ? measure.minutesLeft() : 0
            if measureMinutes != minutes { measureMinutes = minutes }
        }
        // The missed-start alert: offered once per start while Volt is on screen; the root presents it and marks it shown.
        let here = scope()
        if missed == nil, let m = next.missed, !next.busy, visible, missedOffered.map({ $0.scope != here || $0.start != m.startWallMs }) ?? true {
            missedOffered = (here, m.startWallMs)
            missedScope = here
            missed = m
        } else if missed != nil, missedScope != here || next.missed == nil {
            // Another scooter now, or answered elsewhere: the alert goes (it stays for its own scooter's next visit).
            missed = nil
            missedOffered = nil
        }
        // Out of sight, a missed start is a notice, once per intention, for the scooter it belongs to (noticeMissedStart);
        // never for a simulation.
        if !visible, connection?.isSimulated != true, let taken = controller.takeUnshownMissedScoped(), !Notices.simulated(taken.scope) {
            notices?.post(NoticeRequest(kind: .missedStart, scope: taken.scope, title: L.missedTitle(taken.missed),
                                        body: L.missedNotice(taken.missed, zone: zone())))
        }
        // A kept "start sent" answer, and its notice, are withdrawn once its plan has changed (retireStartSentNotice).
        if let kept = keptStart, !controller.startStillPlanned(kept.scope, kept.start) {
            keptStart = nil
            if messageScope == kept.scope { message = nil }
            notices?.withdraw(.chargeDone, kept.scope)
        }
        // The work policy hears the hold as it changes, so a window or test ending out of sight lets the link go.
        let holdingNow = holding
        if holdingNow != lastHolding { lastHolding = holdingNow; model?.applyWorkPolicy() }
    }

    /// Volt woke after a sleep (no tick for longer than a reading stays fresh) with a measuring window open and its
    /// charging reading stale only because Volt was asleep: ask the scooter for fresh readings and judge the window on
    /// those, not at once on the stale ones (which would end it as "readings stopped"). Bounded: a window whose readings
    /// don't come back within readingFreshMs is judged as it would have been.
    private var wokeAtMono: Int64?
    private var lastTickMono: Int64?
    private func waitingForFreshReadings() -> Bool {
        let mono = nowMono(), previous = lastTickMono
        lastTickMono = mono
        guard measure.measuring(), !measure.arming(), let s = liveSession() else { wokeAtMono = nil; return false }
        let readAt = s.telemetry.metric("charging_state")?.updatedMs ?? 0
        let now = s.runtime.nowMs
        if wokeAtMono == nil, let previous, mono - previous > ChargeScheduleHub.readingFreshMs,
           now - readAt > ChargeScheduleHub.readingFreshMs {
            wokeAtMono = now
            s.readStatusNow()
        }
        guard let woke = wokeAtMono else { return false }
        if readAt < woke && now - woke <= ChargeScheduleHub.readingFreshMs { return true }
        wokeAtMono = nil
        return false
    }

    /// The measuring window's end, as Android's chargeDoneNotice words it (a toast on screen; held for Volt's return
    /// out of sight: the iPhone posts no notifications yet).
    private func heard(_ notice: ChargeDoneByMeasure.Notice) {
        let text: String
        // Out of sight Android posts the window's end as a notice (chargeDoneNotice): its title and line.
        var posted: (set: Bool, line: String)?
        switch notice {
        case .startSent(let start):
            text = L.doneStartSent(L.clock(start, zone: zone()))
            keptStart = (scope(), start)
        case .armed(let measured, let start, let doneBy, let confirmed):
            let a = L.clock(start, zone: zone()), b = L.clock(doneBy, zone: zone())
            var line = measured ? L.measureMeasured(a, b) : L.measurePlanned(a, b)
            if confirmed > 0 && !visible { line = L.doneSafeToDisconnect(line); keptStart = (scope(), confirmed) }
            text = L.doneToastSet(line)
            posted = (true, line)
        case .off: text = L.doneToastNotSet(L.measureOff); posted = (false, L.measureOff)
        case .result(let words): text = L.doneToastNotSet(L.measureResult(words)); posted = (false, L.measureResult(words))
        case .notSet(let reason): text = L.doneToastNotSet(L.measureNotSet(reason)); posted = (false, L.measureNotSet(reason))
        case .closed: text = L.measureClosed; posted = (false, L.measureClosed)
        }
        // The page keeps the line for the owner's return as well (its four seconds start when it is seen).
        message = text
        if let posted, !visible {
            notices?.post(NoticeRequest(kind: .chargeDone, scope: scope(), title: posted.set ? L.doneTitleSet : L.doneTitleNotSet,
                                        body: posted.line))
        }
        tick()
    }

    /// The scooter confirmed a start Volt sent (Android's startSent): a line in sight, a notice out of sight, kept until
    /// its plan changes. Charge done by's own start says so only outside a measuring window (doneByStartSent).
    private func doneByStartSent(_ start: Int64) { if !measure.measuring() { startSent(start, doneBy: true) } }
    private func startSent(_ start: Int64, doneBy: Bool) {
        let text = L.doneStartSent(L.clock(start, zone: zone()))
        guard !visible else { message = text; return }
        keptStart = (scope(), start)
        // Manual Scheduled charging has no title of its own; the line says what happened either way.
        notices?.post(NoticeRequest(kind: .chargeDone, scope: scope(), title: doneBy ? L.doneTitleSet : "", body: text))
    }

    /// The schedule test's result dialog is on screen (scheduleTestShown): its notice goes.
    func testResultShown() { notices?.withdraw(.scheduleTest, testScope.isEmpty ? scope() : testScope) }
    /// The result dialog for the scooter on screen: the result if it is this scooter's, else one rebuilt from a tapped
    /// notice for this scooter.
    var testDialog: (title: String, text: String)? {
        if let r = testResult, testScope == scope() { return (L.testResultTitle(r), L.testResultText(r)) }
        if let n = testNoticeDialog, n.scope == scope() { return (n.title, n.body) }
        return nil
    }
    func testDialogDone() {
        if testDialog != nil, testResult != nil, testScope == scope() { testResult = nil } else { testNoticeDialog = nil }
    }
    func testDialogShown() {
        if let n = testNoticeDialog, testResult == nil || testScope != scope() { notices?.withdraw(.scheduleTest, n.scope) }
        else { testResultShown() }
    }
    /// A tapped schedule-test notice: its words show as the dialog when this process has no result for it.
    func testNoticeTapped(_ opened: Notices.Opened) {
        if testResult != nil && testScope == opened.scope { return }
        testNoticeDialog = opened
    }

    var notices: Notices? { model?.notices }

    // MARK: the context (ScooterService.chargeScheduleContext)

    func zone() -> TimeZone { zoneSource?() ?? TimeZone.current }
    func nowWall() -> Int64 { wallSource?() ?? Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
    /// The session clock: the readings' updatedMs and the estimator's progress use it.
    func nowMono() -> Int64 { connection?.nowMs ?? SessionClock.continuousMs() }

    /// The open session of the selected scooter's connection (or the simulation's), nil otherwise.
    func liveSession() -> Session? {
        guard let c = connection, c.phase == .ready, let s = c.session, s.state == .ready, sameScooter(c, s) else { return nil }
        return s
    }

    /// Whose record: the selected scooter's, or the simulation's (never stored).
    func scope() -> String {
        if let c = connection, c.isSimulated {
            let pid = c.session?.descriptor.advertisedPid ?? ""
            return "simulation:" + String(simulationRun) + ":" + pid
        }
        return model?.activeScooter?.id.uuidString ?? ""
    }

    /// The connection is the selected scooter's, with its saved serial (Android: active == transport profile, serials equal).
    private func sameScooter(_ c: ScooterConnection, _ s: Session) -> Bool {
        if c.isSimulated { return true }
        guard let active = model?.activeScooter, c.scooterID == active.id else { return false }
        guard let saved = active.serial, !saved.isEmpty else { return true }
        return s.serial == saved
    }

    static let readingFreshMs: Int64 = 10_000

    /// A minute of the day as today's wall time in the zone (the finish time's clock text).
    static func todayAt(_ minute: Int, zone: TimeZone) -> Int64 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.startOfDay(for: Date())
        let at = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day) ?? day
        return Int64(at.timeIntervalSince1970 * 1000)
    }

    /// The minute of the day of a wall time in the zone.
    static func minuteOfDay(_ wallMs: Int64, zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: Double(wallMs) / 1000))
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    private func fresh(_ metric: Metric?, _ now: Int64) -> Double? {
        guard let metric, let v = metric.numericValue, v.isFinite, metric.updatedMs > 0,
              now - metric.updatedMs <= ChargeScheduleHub.readingFreshMs else { return nil }
        return v
    }

    func context() -> ChargeScheduleController.Context {
        var c = ChargeScheduleController.Context()
        c.now = nowWall()
        c.mono = nowMono()
        c.zone = zone()
        c.scope = scope()
        c.generation = driver.generation
        guard let conn = connection, let s = conn.session else { return c }
        let simulation = conn.isSimulated
        c.linked = liveSession() != nil
        c.ready = c.linked
        let toggle = s.decision("timed_charging"), time = s.decision("charge_start")
        // English ids (the controller keeps them in its saved status); the catalog shows English only for now.
        c.toggleReason = toggle.available ? nil : CapabilityResolver.text(toggle.reason)
        c.timeReason = time.available ? nil : CapabilityResolver.text(time.reason)
        c.wholeHours = time.layer != .ut5Max
        guard c.linked else { return c }
        let now = s.runtime.nowMs
        let status = s.status
        let statusAge = status.observedMs < 0 ? Int64.max : now - status.observedMs
        let statusFresh = statusAge <= ChargeScheduleHub.readingFreshMs
        c.enabled = simulation || statusFresh ? toggle.current : nil
        c.statusStale = !simulation && !statusFresh
        let t = s.telemetry
        let charging = t.metric("charging_state")
        let chargingValue = fresh(charging, now)
        c.charging = chargingValue.flatMap { $0 == 0 || $0 == 1 ? Int($0) : nil }
        c.sampleMs = charging?.updatedMs ?? 0
        c.soc = fresh(t.metric("battery_percent"), now)
        c.target = fresh(t.metric("charge_limit_percent"), now)
        let limit = t.metric("charge_limit_percent")
        c.settingsLive = simulation || statusFresh && (c.target != nil || limit == nil || limit!.updatedMs <= 0)
        if let raw = fresh(t.metric("scheduled_charge_time_raw"), now), raw >= 0, raw <= 4_294_967_295 { c.wireStart = Int64(raw) }
        if c.charging == 1 {
            c.estimateMinutes = conn.planningEstimate?.planningMinutesToLimit
            // The UT5 MAX stock reference with no charger known yet (Automatic still identifying) plans nothing.
            if ModelRegistry.chargeReferenceProduct(s.descriptor) == Ut5MaxStockChargeReference.PRODUCT_ID,
               conn.chargeEstimator?.charger(now) == nil {
                c.estimateUnavailableReason = L.chargerDetectionEnglish
            }
        }
        return c
    }

    // MARK: the record, per scooter

    final class Store: ChargeScheduleController.Store {
        private let defaults: UserDefaults
        init(_ defaults: UserDefaults) { self.defaults = defaults }
        static func key(_ scope: String) -> String { "charge_schedule_owned_" + scope }
        func read(_ scope: String) -> String? {
            scope.hasPrefix("simulation:") ? nil : defaults.string(forKey: Store.key(scope))
        }
        func write(_ scope: String, _ value: String) {
            if !scope.hasPrefix("simulation:") { defaults.set(value, forKey: Store.key(scope)) }
        }
    }

    // MARK: the writes

    /// The controller's scooter: each write through the session's gate, its completion true only for a confirmed write
    /// (Android's finishMutation: the readback, or the clock's accepted reply), always on a later main-queue turn.
    final class Driver: ChargeScheduleController.Driver {
        weak var hub: ChargeScheduleHub?
        /// The connection's generation (Android's connectionGeneration): a new session or connection counts up.
        private(set) var generation = 0
        private weak var lastSession: Session?
        private struct Waiting {
            let session: Session
            let feature: String
            var sent: (() -> Void)?
            let done: (Bool) -> Void
        }
        private var waiting: Waiting?

        func context() -> ChargeScheduleController.Context {
            noteSession()
            return hub?.context() ?? ChargeScheduleController.Context()
        }

        func clock(_ completion: @escaping (Bool) -> Void) {
            guard let hub else { return later(completion, false) }
            let now = hub.nowWall(), offset = hub.zone().secondsFromGMT(for: Date(timeIntervalSince1970: Double(now) / 1000))
            send("clock_sync", nil, completion) { $0.syncClock(unixSeconds: now / 1000, tzOffsetSeconds: offset) }
        }

        func time(_ wallMs: Int64, _ offsetSeconds: Int, _ completion: @escaping (Bool) -> Void) {
            time(wallMs, offsetSeconds, sent: {}, completion)
        }

        func time(_ wallMs: Int64, _ offsetSeconds: Int, sent: @escaping () -> Void, _ completion: @escaping (Bool) -> Void) {
            guard let hub else { return later(completion, false) }
            let now = hub.nowWall() / 1000
            send("charge_start", sent, completion) { $0.setChargeStart(unixSeconds: wallMs / 1000, tzOffsetSeconds: offsetSeconds, nowUnixSeconds: now) }
        }

        func enabled(_ enabled: Bool, _ completion: @escaping (Bool) -> Void) {
            send("timed_charging", nil, completion) { $0.change("timed_charging", to: enabled ? 1 : 0) }
        }

        /// The write is waiting before it is made: on an idle link the session sends its frame (sessionChangeSent) inside
        /// the request itself, so `sent` must already know what it is waiting for.
        private func send(_ feature: String, _ sent: (() -> Void)?, _ done: @escaping (Bool) -> Void, _ write: (Session) -> ChangeRequest) {
            guard waiting == nil, let s = hub?.liveSession() else { return later(done, false) }
            waiting = Waiting(session: s, feature: feature, sent: sent, done: done)
            switch write(s) {
            case .sent: break
            case .alreadySet: if waiting?.session === s { waiting = nil }; later(done, true)
            case .refused, .invalid: if waiting?.session === s { waiting = nil }; later(done, false)
            }
        }

        /// The frame is going out (Session.sessionChangeSent): `sent` runs now, as the Java driver's contract says.
        func sent(_ s: Session, _ frame: MutationFrame) {
            guard var w = waiting, w.session === s, frame.request.feature == w.feature, let run = w.sent else { return }
            w.sent = nil
            waiting = w
            run()
        }

        /// ScooterConnection passes every finished change of its sessions here first.
        func finished(_ s: Session, _ outcome: ChangeOutcome) {
            guard let w = waiting, w.session === s else { return }
            let ok: Bool
            switch outcome {
            case .confirmed(let f, _): guard f == w.feature else { return }; ok = true
            case .clockAccepted: guard w.feature == "clock_sync" else { return }; ok = true
            case .rejected(let f, _), .acceptedUnreadable(let f), .notConfirmed(let f, _, _): guard f == w.feature else { return }; ok = false
            case .cancelled(let f, _): guard f == w.feature else { return }; ok = false
            case .release: return
            }
            waiting = nil
            // A cancelled change never went out; any other did (sent already ran when the frame left, if it was seen).
            if case .cancelled = outcome {} else { w.sent?() }
            later(w.done, ok)
        }

        /// A connection replaced: a write still waiting on a session that has ended is answered false (its session's
        /// close normally answers it first).
        func connectionChanged() {
            noteSession()
            if let w = waiting, w.session.state.isTerminal || hub?.connection?.session !== w.session {
                waiting = nil
                w.sent?()
                later(w.done, false)
            }
        }

        private func noteSession() {
            let current = hub?.connection?.session
            if current !== lastSession { generation += 1; lastSession = current }
        }

        private func later(_ done: @escaping (Bool) -> Void, _ ok: Bool) {
            DispatchQueue.main.async { done(ok) }
        }
    }

    // MARK: the measuring window's surroundings

    final class MeasureEnvironment: ChargeDoneByMeasure.Environment {
        weak var hub: ChargeScheduleHub?
        var usable: Bool { hub?.connection.map { !$0.isSimulated } ?? false }
        var profileId: String { hub?.connection?.isSimulated == true ? "" : hub?.scope() ?? "" }
        /// Offered whatever the phone's answer (an iPhone difference): out of sight the result is a notice when
        /// notifications are on, and the page shows it on Volt's return either way (ChargeScheduleHub.heard).
        var notificationsAllowed: Bool { true }
        var visible: Bool { hub?.visible ?? false }
        func progress(_ profile: String, _ mono: Int64) -> ChargeProgressTracker.Progress? {
            hub?.connection?.chargeEstimator?.chargeProgress(mono)
        }
        var stockPackModel: Bool { hub?.stockPackModelSource?() ?? hub?.connection?.planningEstimate?.stockPackModel ?? false }
        var nowWall: Int64 { hub?.nowWall() ?? 0 }
        var nowMono: Int64 { hub?.nowMono() ?? 0 }
        func measured(_ op: ChargeScheduleController.Op) {}
    }
}
