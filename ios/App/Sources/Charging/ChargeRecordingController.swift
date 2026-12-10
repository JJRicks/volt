// The app's charge recording (Android's ScooterService charge paths): VoltKit's ChargeLibrary, ChargeRecorder and
// ChargeCapture driven by the connection's readings and the app's clocks. Start by hand (Record this charge, with the
// charger asked first) and Stop with Android's refusals and words; Record charges automatically with its switch (off by
// default), its label and its hold after a stop by hand; every end Android has (charged to full, unplugged, ridden off,
// the link lost for longer than recovery allows, the readings stopping, another scooter, Stop); a recording an earlier
// run left open closed INTERRUPTED as of its last row when the library opens; what the saved charges teach (the
// snapshot) handed to the live estimate; Charge history's lists, Clear and Export.
//
// Threads: the library, the recorder and the capture live on one serial queue (`queue`, utility priority) and are
// touched nowhere else. The main thread gathers the link's facts (the connection is main-thread state) and hands them
// over; Start, Stop and each step wait for the queue (queue.sync), as the ride controller's do, so each answers at once
// with one outcome. History reads one scooter's summaries (no points but the newest few) on the queue, and a charge's
// points when it is opened.
//
// When it steps: on every change of the link (each message from the scooter, about two a second while it charges, wakes
// a suspended Volt), and once a second by a timer while the app runs (Android's service tick). A suspended Volt has no
// timer: a stretch with no message is judged when the next one arrives, by its own monotonic times (the recorder's 30 s
// readings rule and the recovery deadline read the clock, never a count of ticks).
//
// Where charges live: Application Support/charge-recordings (Android's files/charge-recordings), Android's journal
// format byte for byte (ChargeRecorder).

import Combine
import Foundation
import UIKit
import VoltKit

final class ChargeRecordingController: ObservableObject {
    typealias Store = ChargeSessionStore

    // MARK: what the screens show (main thread)

    /// The library opened (Android's chargeStore != null).
    @Published private(set) var storageReady = false
    /// Release this scooter waits for the scooter's reply (AppModel+Release).
    var releaseWaiting: () -> Bool = { false }
    @Published private(set) var storageFailed = false
    /// The running recording as of the last step, or nil.
    @Published private(set) var active: Active? {
        // Every start or end of a charge recording: BleController's recording flag follows at once.
        didSet { if (oldValue == nil) != (active == nil) { onRecordingFlag?() } }
    }
    var recording: Bool { active != nil }
    /// A charge recording began or ended (any path); see active.
    var onRecordingFlag: (() -> Void)?
    struct Active: Equatable {
        let id: String
        let profile: String
        let charger: Store.Charger
        let labelSource: Store.LabelSource?
        let samples: Int
        let paused: Bool
        let chargerPaused: Bool
        let recovering: Bool
        let recoveryLeftMs: Int64
        let startedMono: Int64
        var automatic: Bool { labelSource != nil }
    }
    /// Android's chargeStatus: the last outcome or refusal, in words; and whether it is the outcome of the recording that
    /// just ended (chargeStatusIsOutcome). Before either, "No charge recording yet", worded when read so it follows a
    /// language switch (#1036 r2 sweep).
    var statusText: String { statusWords ?? L.chargeNone }
    @Published private var statusWords: String?
    @Published private(set) var statusIsOutcome = false
    /// What the saved charges teach (Android's chargeSnapshot), and a count that moves whenever it is replaced.
    @Published private(set) var snapshot: Store.Snapshot?
    @Published private(set) var snapshotRevision = 0
    /// Android's chargeModelLoading: the snapshot is being made again (a stop, Clear, the first open).
    @Published private(set) var loading = false
    @Published private(set) var exporting = false
    /// Changes every time a recording is saved, cleared or restored: History reloads.
    @Published private(set) var historyRevision = 0

    // MARK: setup

    let clock: SessionScheduler
    let settings: UserDefaults
    private let queue = DispatchQueue(label: "com.jjricks.volt.charges", qos: .utility)
    let root: URL
    /// The wall clock rows are stamped with (tests replace it).
    var wall: () -> Int64
    private let makeLibrary: (URL) throws -> ChargeLibrary
    /// Queue-only.
    private var library: ChargeLibrary?
    private var recorder: ChargeRecorder?
    private var capture: ChargeCapture?
    /// Main-thread: scooters whose automatic start failed until they stop charging (autoChargeLatched).
    private var latched: Set<String> = []
    private var autoBusy = false
    private var opening = false
    private var tickTimer: Timer?
    /// The link's facts, gathered on the main thread (AppModel gives them).
    var facts: () -> Facts = { Facts() }
    /// Called on the main thread when recording starts or ends (the work policy, the scooter list).
    var onRecordingChanged: (() -> Void)?
    /// Called on the main thread with every new snapshot (the live estimate learns from it).
    var onSnapshot: ((Store.Snapshot) -> Void)?
    /// A recording on this scooter started, was relabelled or filed (the estimate's reference gate resets).
    var onReferenceReset: (() -> Void)?
    /// Tests: replaces the new recording's id.
    var newId: (() -> String)?
    /// Tests: no once-a-second timer (the test steps by hand).
    var timerTicks = true
    /// Tests: this process has ended (Volt ended mid-charge): nothing steps or writes any more.
    var endedForTests = false

    /// `root` holds charge-recordings (the app passes Application Support).
    init(root: URL, settings: UserDefaults, clock: SessionScheduler, wall: @escaping () -> Int64 = ChargeRecordingController.wallMs,
         makeLibrary: ((URL) throws -> ChargeLibrary)? = nil) {
        self.root = root
        self.settings = settings
        self.clock = clock
        self.wall = wall
        self.makeLibrary = makeLibrary ?? { root in
            try ChargeLibrary(directory: root.appendingPathComponent("charge-recordings", isDirectory: true), rules: ChargeAutoRecordPolicy.keep)
        }
    }

    /// The wall clock this controller stamps rows with.
    func wallNow() -> Int64 { wall() }

    static func wallMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }

    /// Opens the library once (recovering a recording an earlier run left open, INTERRUPTED as of its last row), then
    /// learns from the saved charges and makes room (refreshChargeCurves).
    func open(then: (() -> Void)? = nil) {
        if storageReady || opening { then?(); return }
        opening = true
        let make = makeLibrary, root = root
        queue.async { [weak self] in
            var opened: ChargeLibrary?
            do { opened = try make(root) } catch { opened = nil }
            if let opened {
                let recorder = ChargeRecorder(library: opened)
                self?.library = opened; self?.recorder = recorder; self?.capture = ChargeCapture(recorder: recorder)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.opening = false
                self.storageReady = opened != nil
                self.storageFailed = opened == nil
                if opened != nil { self.historyRevision += 1; self.refreshCurves() }
                then?()
            }
        }
    }

    /// Waits for the queue (tests).
    func drain() { queue.sync {} }

    // MARK: the link's facts

    /// What a step reads from the connection (ScooterService's ble.* reads), gathered on the main thread.
    struct Facts {
        /// The selected (active) scooter's id and saved serial.
        var profile: String?
        var serial: String?
        var simulating = false
        /// A ride records (isRecording() || phoneSaving()).
        var riding = false
        /// ble.ready() and the bound scooter is the selected one.
        var linkedToActive = false
        /// The battery readings as the recording takes them (ScooterService.chargeFrame), at `mono`.
        var frame: Store.Frame?
        var mono: Int64 = 0
        /// The recovery policy's link facts.
        var link = ChargeCapture.Link(selectedProfile: nil, savedSerial: nil, transportSerial: nil, boundProfile: nil, intentionalDisconnects: 0,
                                      permissions: true, bluetoothOn: true, connected: false, ready: false, recoverable: true)
        /// Volt's own schedule holds current off now (scheduledChargePause).
        var scheduledPause = false
        /// The connection is up and the selected scooter is bound to it (observeAutoCharge's `selected`, before linked()).
        var selected = false
        /// A fresh speed reading says the scooter moved off (ChargeAutoRecordPolicy.movedAway).
        var movedAway = false
        /// The connection is up (not simulated).
        var connected = false
        /// The charging state, live by the recording's 5 s rule, else nil.
        var liveCharging: Bool?
        /// The owner's saved Charger for estimates (nil: Automatic).
        var setting: Store.Charger?
        /// Detection's label (labelDetectedCharger) and its family alone (physicalDetectedCharger).
        var labelDetected: Store.Charger?
        var physicalDetected: Store.Charger?
        /// The model has no charger detection (a stock baseline is possible).
        var baselineModel = false
        /// A guided test, a restore's write-back or a compatibility check runs (ChargeAutoRecordPolicy.waits).
        var waits = false
        /// What the estimator computed now, for the sample (chargeRecordingEstimate).
        var estimate: Store.Estimate?
    }

    // MARK: Start and Stop (the page's Record this charge, Stop charge recording)

    /// Why a recording can't start now, in words (chargeCaptureBlocked), or nil.
    func blocked(_ f: Facts) -> String? {
        if !storageReady { return L.chargeStorageUnavailable }
        // Release this scooter waits for its reply: a release that works ends the link, so nothing starts meanwhile.
        if releaseWaiting() { return TextCatalog.string("ble_wait_current_change") }
        if f.simulating { return L.chargeSimulation }
        if f.riding { return L.chargeFinishRide }
        if exporting { return L.chargePreparingExport }
        if loading { return L.chargeLoading }
        if !f.linkedToActive || f.profile == nil { return L.chargeConnectScooter }
        guard let frame = f.frame, frame.usable() else { return L.chargeWaitReadings }
        if frame.soc!.value! >= 100 { return L.chargeBatteryFull }
        return nil
    }
    /// The page's line under Record this charge (chargeCaptureUnavailable), nil when one can start.
    func unavailable() -> String? { blocked(facts()) }

    /// A recording the owner starts with the charger they named. False with the reason as the status.
    @discardableResult
    func start(charger: Store.Charger?) -> Bool {
        start(charger, label: nil, detected: nil, f: facts())
    }

    private func start(_ charger: Store.Charger?, label: ChargeAutoRecordPolicy.Label?, detected: Store.Charger?, f: Facts) -> Bool {
        if recording { return false }
        let why = blocked(f)
        guard why == nil, let charger, let profile = f.profile, let frame = f.frame else {
            setStatus(why ?? L.chargeChooseCharger)
            return false
        }
        let mono = f.mono, now = wall()
        let ids = newId
        let result: Result<Bool, Error> = queue.sync {
            guard let capture else { return .success(false) }
            if let ids { capture.recorder.newId = ids }
            return Result { try capture.start(profile: profile, serial: f.link.transportSerial ?? f.serial ?? "", charger: charger, automatic: label,
                                              detected: detected, frame: frame, wall: now, mono: mono,
                                              disconnectSequence: f.link.intentionalDisconnects, estimate: f.estimate,
                                              simulating: f.simulating, riding: f.riding, linkedToActive: f.linkedToActive) }
        }
        switch result {
        case .success(true):
            onReferenceReset?()
            setStatus(L.chargeStarted)
            publishActive()
            startTicking()
            onRecordingChanged?()
            return true
        case .success(false):
            setStatus(L.chargeWaitReadings)
            return false
        case .failure:
            setStatus(L.chargeStartFailed)
            return false
        }
    }

    /// The owner's Stop. It holds the scooter (holdAutoChargeAfterHandStop) before it ends the recording STOPPED.
    func stop() {
        guard let a = active else { return }
        if ChargeAutoRecordPolicy.holdsAfterHandStop(autoEnabled, a.automatic) {
            var holds = ChargeAutoRecordPolicy.holds(settings.string(forKey: ChargeAutoRecordPolicy.HOLD_KEY))
            if !holds.contains(a.profile) {
                holds.append(a.profile)
                settings.set(ChargeAutoRecordPolicy.store(holds), forKey: ChargeAutoRecordPolicy.HOLD_KEY)
            }
        }
        finish(.stopped)
    }

    /// Record charges automatically (charge_auto_record), off by default. Turning it on looks at once.
    var autoEnabled: Bool {
        get { settings.object(forKey: ChargeAutoRecordPolicy.KEY) as? Bool ?? ChargeAutoRecordPolicy.DEFAULT_ENABLED }
        set {
            settings.set(newValue, forKey: ChargeAutoRecordPolicy.KEY)
            objectWillChange.send()
            linkChanged()
        }
    }

    /// The scooters a stop by hand holds until they stop charging (charge_auto_record_hold).
    var holds: [String] { ChargeAutoRecordPolicy.holds(settings.string(forKey: ChargeAutoRecordPolicy.HOLD_KEY)) }

    private func clearHold(_ profile: String) {
        latched.remove(profile)
        var holds = self.holds
        guard let index = holds.firstIndex(of: profile) else { return }
        holds.remove(at: index)
        settings.set(ChargeAutoRecordPolicy.store(holds), forKey: ChargeAutoRecordPolicy.HOLD_KEY)
    }

    // MARK: each step (ScooterService.changed's updateChargeCapture, then observeAutoCharge)

    /// Every change on the link, and the timer's tick.
    func linkChanged() {
        guard storageReady, !endedForTests else { return }
        let f = facts()
        step(f)
        observeAuto(f)
    }

    /// updateChargeCapture: one step of the running recording.
    private func step(_ f: Facts) {
        guard recording else { return }
        let now = wall()
        let frame = f.frame ?? Store.Frame(wall: now, mono: f.mono, state: nil, soc: nil, voltage: nil, current: nil, temperature: nil)
        let events: [ChargeCapture.Event] = queue.sync {
            guard let capture else { return [] }
            return capture.update(mono: f.mono, wall: now, frame: frame, link: f.link, simulating: f.simulating,
                                  scheduledPause: f.scheduledPause, estimate: f.estimate)
        }
        for event in events {
            if case .stopped(let reason, let kept) = event { stopped(reason, kept: kept) }
        }
        if recording { publishActive() }
    }

    /// observeAutoCharge: an automatic start, an automatic recording's end on moving off and its relabel, and the hold's end.
    private func observeAuto(_ f: Facts) {
        if autoBusy { return }
        autoBusy = true
        defer { autoBusy = false }
        let enabled = autoEnabled
        let live = f.selected ? f.liveCharging : nil
        if f.selected, let profile = f.profile,
           ChargeAutoRecordPolicy.clearsHold(live != nil, live == nil ? -1 : (live! ? 1 : 0), f.scheduledPause) {
            clearHold(profile)
        }
        if let a = active {
            guard a.automatic else { return }
            if f.movedAway { finish(.chargingEnded); return }
            let relabelled: Bool = queue.sync {
                guard let recorder else { return false }
                recorder.noteDetected(f.physicalDetected)
                guard let to = ChargeAutoRecordPolicy.relabel(recorder.labelSource, recorder.charger, f.labelDetected) else { return false }
                let changes = to != recorder.charger
                let done = (try? recorder.relabel(to, .detected, auditDetection: to == f.physicalDetected)) ?? false
                return done && changes
            }
            if relabelled { onReferenceReset?() }
            publishActive()
            return
        }
        guard let profile = f.profile else { return }
        let held = latched.contains(profile) || holds.contains(profile)
        let charging = live == true
        if !ChargeAutoRecordPolicy.shouldStart(enabled, f.selected, charging, f.simulating, false, recording, held, f.movedAway) { return }
        if f.waits { return }
        if !ChargeAutoRecordPolicy.shouldStart(enabled, f.selected, charging, f.simulating, blocked(f) != nil, recording, held, f.movedAway) { return }
        let snapshot = self.snapshot
        let label = ChargeAutoRecordPolicy.label(f.setting, f.labelDetected, snapshot?.qualifiedRecordings(profile, .stock) ?? 0,
                                                 snapshot?.qualifiedRecordings(profile, .highSpeed) ?? 0, baseline: snapshot != nil && f.baselineModel)
        if !start(label.charger, label: label, detected: f.physicalDetected, f: f) && !recording { latched.insert(profile) }
    }

    /// ScooterService.chargerChoosable: no recording, or an automatic one on `profile` whose label the owner didn't choose.
    func chargerChoosable(profile: String?) -> Bool {
        guard let a = active else { return true }
        return a.profile == profile && ChargeAutoRecordPolicy.choiceAllowed(true, a.labelSource)
    }

    /// setChargeCharger's recording side, before the setting is saved: refused when the choice isn't open now; an automatic
    /// recording the owner didn't label takes a family chosen now as its label (CHOSEN), so it's the charger in effect
    /// from then on and its file learns under it. Automatic (nil) leaves the recording's label as it is.
    func chooseCharger(_ charger: Store.Charger?, profile: String?) -> Bool {
        guard chargerChoosable(profile: profile) else { return false }
        guard recording, let charger else { return true }
        let done: Bool = queue.sync { (try? recorder?.relabel(charger, .chosen)) ?? false }
        guard done else { return false }
        onReferenceReset?()
        publishActive()
        return true
    }

    /// ScooterService.fileChargeRecordingAs: the charger tip's action on a running automatic recording still labelled a
    /// guess: filed under `charger` as the owner's choice (CHOSEN), so it teaches that charger's curve; the saved setting
    /// is left as it is. `offered`: the recording the tip's sheet offered (its start); one that has ended or was labelled
    /// since is left alone. False when there is no such recording or the relabel fails.
    func fileAs(_ charger: Store.Charger, profile: String?, offered: Int64? = nil) -> Bool {
        guard let a = active, a.profile == profile, a.automatic, a.labelSource == .guess else { return false }
        if let offered, offered != a.startedMono { return false }
        let done: Bool = queue.sync { (try? recorder?.relabel(charger, .chosen)) ?? false }
        guard done else { return false }
        onReferenceReset?()
        publishActive()
        return true
    }

    /// The running recording's label for `profile` while it is the charger in effect (chargerBasis RECORDING), or nil.
    func estimateLabel(profile: String?) -> ChargeEstimator.Setup.Recording? {
        guard let a = active, a.profile == profile, ChargeAutoRecordPolicy.countsAsCharger(a.labelSource) else { return nil }
        return ChargeEstimator.Setup.Recording(charger: a.charger, source: a.labelSource)
    }

    /// finishChargeCapture.
    private func finish(_ reason: Store.Stop) {
        let event: ChargeCapture.Event? = queue.sync { capture?.finish(reason) }
        if case .stopped(let r, let kept)? = event { stopped(r, kept: kept) }
    }

    private func stopped(_ reason: Store.Stop, kept: Bool) {
        tickTimer?.invalidate(); tickTimer = nil
        let words: String
        if !kept { words = reason == .error ? L.chargeNotFinalized : L.chargeNotKept }
        else if reason == .complete { words = L.chargeSavedFull }
        else if reason == .stopped { words = L.chargeSaved }
        else if reason == .error { words = L.chargeStorageError }
        else if reason == .limit { words = L.chargeLimitReached }
        else { words = L.chargeStoppedReason(L.chargeStopLabel(reason)) }
        statusWords = words
        statusIsOutcome = true
        active = nil
        historyRevision += 1
        refreshCurves()
        onRecordingChanged?()
    }

    private func setStatus(_ words: String) { statusWords = words; statusIsOutcome = false }

    /// ScooterService.chargeCaptureStatus: the running recording's line, else the last status.
    func statusLine() -> String {
        guard let a = active else { return statusText }
        if a.recovering { return L.chargeReconnecting(Swift.max(1, (a.recoveryLeftMs + 999) / 1000)) }
        let stock = a.charger == .stock
        let line: String
        if a.chargerPaused { line = stock ? L.chargeStockChargerPaused : L.chargeFastChargerPaused }
        else if a.paused { line = stock ? L.chargeStockSchedulePaused : L.chargeFastSchedulePaused }
        else { line = stock ? L.chargeStockSamples(a.samples) : L.chargeFastSamples(a.samples) }
        return a.labelSource == .guess ? L.chargeChargerGuessed(line) : line
    }

    /// chargeOutcomeOverReason: the outcome stays over a reason that follows from the charge having ended.
    func outcomeOverReason(_ why: String?) -> Bool {
        guard statusIsOutcome else { return false }
        return why == nil || why == L.chargeWaitReadings || why == L.chargeBatteryFull
    }

    private func publishActive() {
        let now = clock.nowMs
        let next: Active? = queue.sync {
            guard let capture, capture.recorder.isActive, let recorder = Optional(capture.recorder),
                  let id = recorder.activeId, let profile = recorder.profile, let charger = recorder.charger else { return nil }
            let recovery = capture.recovery
            return Active(id: id, profile: profile, charger: charger, labelSource: recorder.labelSource, samples: recorder.sampleCount,
                          paused: recorder.paused, chargerPaused: recorder.chargerPaused, recovering: recovery?.recovering ?? false,
                          recoveryLeftMs: recovery?.remainingMs(now) ?? 0, startedMono: recorder.startedMono)
        }
        if next != active { active = next }
    }

    private func startTicking() {
        guard timerTicks, tickTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// The service's once-a-second tick (updateChargeCapture alone).
    func tick() {
        guard recording, !endedForTests else { tickTimer?.invalidate(); tickTimer = nil; return }
        step(facts())
    }

    // MARK: what the saved charges teach (refreshChargeCurves)

    /// Learns on the queue, then compresses finished recordings and rotates the folder to its budget; a rotation that
    /// removed any learns once more.
    func refreshCurves() {
        guard storageReady, !loading else { return }
        loading = true
        queue.async { [weak self] in
            let made = try? self?.library?.snapshot()
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                if let made { self.publish(made) }
            }
            let removed = (try? self?.library?.maintain()) ?? 0
            if removed > 0 { DispatchQueue.main.async { self?.historyRevision += 1; self?.refreshCurves() } }
        }
    }

    private func publish(_ made: Store.Snapshot) {
        snapshot = made
        snapshotRevision += 1
        onSnapshot?(made)
    }

    /// One scooter's learned curves, one summary per charger that has one (learnedChargeSummaries); nil while loading.
    func learnedSummaries(_ profile: String?) -> [Store.Summary]? {
        guard let profile, !loading, let snapshot else { return loading || snapshot == nil ? nil : [] }
        return Store.Charger.allCases.compactMap { snapshot.curve(profile, $0)?.summary() }
    }

    // MARK: Charge history (loadChargeRecordings, loadChargeRecording)

    /// This scooter's saved recordings, newest first: the newest `full` with their points, the rest as summaries. Nil to
    /// the completion when the folder can't be read. Main-thread completion.
    func loadHistory(profile: String, full: Int, completion: @escaping ([Store.HistorySession]?) -> Void) {
        open { [weak self] in
            guard let self else { return }
            self.queue.async { [weak self] in
                let list = try? self?.library?.history(profile, full: full)
                DispatchQueue.main.async { completion(list) }
            }
        }
    }

    /// One saved recording in full, or nil when it is gone or unreadable.
    func loadRecording(profile: String, id: String, completion: @escaping (Store.HistorySession?) -> Void) {
        queue.async { [weak self] in
            let one = self?.library?.recording(profile, id: id)
            DispatchQueue.main.async { completion(one) }
        }
    }

    // MARK: Clear and Export

    /// Clear this scooter's charge recordings (clearChargeRecordings): never while a charge records or the snapshot is
    /// being made. The snapshot is made again from what is left on disk, whether the delete finished or not.
    @discardableResult
    func clear(profile: String?, completion: (() -> Void)? = nil) -> Bool {
        guard storageReady, !recording, !loading, let profile, !profile.isEmpty else { return false }
        loading = true
        queue.async { [weak self] in
            var failed = false
            do { try self?.library?.clear(profile) } catch { failed = true }
            let made = try? self?.library?.snapshot()
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading = false
                if let made { self.publish(made) }
                self.setStatus(failed || made == nil ? L.chargeClearFailed : L.chargeCleared)
                self.historyRevision += 1
                completion?()
            }
        }
        return true
    }

    /// Export charge recordings (exportChargeRecordings): this scooter's journals as Android's JSON, in a temporary file
    /// the completion hands to the share sheet and must remove. Nil to the completion with the reason as the status.
    /// `prepare` (Email to Volt's rename and compression) runs off the main thread before the completion, with the export
    /// still in progress, so no second export can clear the folder under it; nil from it is a failed export.
    @discardableResult
    func export(profile: String?, prepare: ((URL) -> URL?)? = nil, completion: @escaping (URL?) -> Void) -> Bool {
        guard storageReady, !recording, !exporting, let profile, !profile.isEmpty else { return false }
        exporting = true
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("charge-exports", isDirectory: true)
        queue.async { [weak self] in
            var file: URL?, refusal: String?
            do {
                guard let library = self?.library else { throw ChargeLibraryError.unavailable("closed") }
                let (json, count) = try library.exportJson(profile)
                if count == 0 { refusal = L.chargeExportEmpty }
                else {
                    try? FileManager.default.removeItem(at: folder)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let out = folder.appendingPathComponent("charge-recordings.json")
                    try Data(json.utf8).write(to: out, options: .atomic)
                    file = out
                }
            } catch {
                if let file { try? FileManager.default.removeItem(at: file) }
                file = nil; refusal = L.chargeExportFailed
            }
            let finish = { (file: URL?, refusal: String?) in
                DispatchQueue.main.async {
                    guard let self else { Self.removeExport(file); return }
                    self.exporting = false
                    if let refusal { self.setStatus(refusal) }
                    completion(file)
                }
            }
            guard let prepare, let written = file else { finish(file, refusal); return }
            DispatchQueue.global(qos: .userInitiated).async {
                let ready = prepare(written)
                if ready == nil { Self.removeExport(written) }
                finish(ready, ready == nil ? L.chargeExportFailed : nil)
            }
        }
        return true
    }

    /// The share sheet closed (or never opened): the export's temporary file goes.
    static func removeExport(_ file: URL?) {
        guard let file else { return }
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    #if DEBUG
    /// Renders: the seeded charges are read again.
    func reloadForRenders() {
        if loading { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.reloadForRenders() }; return }
        historyRevision += 1; refreshCurves()
    }
    #endif

    // MARK: Volt ending

    /// iOS ending Volt in sight sends willTerminate; out of sight it sends nothing. Either way the journal stays open on
    /// disk, and the next launch's open closes it INTERRUPTED as of its last row (ChargeLibrary.recover), as Android's
    /// restart does: never as of now.
}
