// The app's ride recording (Android's ScooterService ride paths, RideRecordingControl and RideRecordingApp): VoltKit's
// RideLibrary and RideRecorder driven by the connection's readings and the app's clocks, Start and Stop with Android's
// refusals, the once-a-second record step, the automatic ends, a charge ending the ride, the short-ride rule's Undo,
// recovery of an unfinished ride at launch, auto-record while Volt is on screen, and the Ride page's recent rides,
// loaded off the main thread.
//
// Threads: the library and the recorder live on one serial queue (`queue`, utility priority) and are touched nowhere
// else. The main thread gathers the link's facts (the connection is main-thread state) and hands them over; Start and
// Stop wait for the queue (queue.sync) so each answers at once with one outcome. The recent rides load one journal per
// queue turn, so a recording's tick never waits for more than one ride's replay.
//
// Where rides live: Application Support/rides (Android's files/rides), rides-held beside it (RideLibrary's default,
// Android's rides-held), and the saved summaries in Application Support/rides-index, excluded from device backups
// (Android's no_backup/rides-index). Nothing here sets a file protection: iOS's default (readable and writable once
// the phone has been unlocked since it was switched on) is what recording with the phone locked needs.

import Combine
import Foundation
import os
import UIKit
import VoltKit

final class RideController: ObservableObject {
    // MARK: what the screens show (main thread)

    /// The library opened (Android's `rides != null`).
    @Published private(set) var storageReady = false
    /// The library couldn't be opened: the Ride page says storage is unavailable.
    @Published private(set) var storageFailed = false
    /// A ride is recording (ScooterService.isRecording), and its summary as of the last tick.
    @Published private(set) var active: RideStore.Summary? {
        // Every start or end of a recording, a recovered ride's included (it has no start): BleController's recording
        // flag follows at once (AppModel syncs Session.recording).
        didSet { if (oldValue == nil) != (active == nil) { onRecordingFlag?() } }
    }
    var recording: Bool { active != nil }
    /// The recording ride is a simulated one (simulationScooterId).
    var recordingSimulation: Bool { active?.scooterId == RideController.simulationScooterId }
    /// A recording began or ended (any path); see active.
    var onRecordingFlag: (() -> Void)?
    /// The latest preview point's power, for the live card (RidesScreen.refreshActive's trend's last point).
    @Published private(set) var latestPoint: RideStore.Point?
    /// The recording's preview points (RideStore.trend, up to 600), for the live card's chart (refreshActive's trend).
    @Published private(set) var liveTrend: [RideStore.Point] = []
    /// Saving paused (a write failed): the live card's error line and End's Retry save (ScooterService.recordingError),
    /// and why (RecordingFit.Pause), for Home's head row.
    @Published private(set) var recordingError: String?
    enum Pause: Equatable { case none, storageFull, saveFailed }
    @Published private(set) var pause: Pause = .none
    /// A message for a moment (Android's toasts): the words and how long they stay.
    @Published private(set) var message: Message?
    struct Message: Equatable { let text: String; let long: Bool; let serial: Int }
    /// The short ride the last stop held for Undo (ScooterService.undoOffer): when it was offered (clock ms) and whether as
    /// the on-screen bar. Made out of sight, it stands for UNDO_NOTICE_MS (ten minutes) and the bar's own time starts
    /// when Volt comes back on screen (undoOfferOnScreen).
    @Published private(set) var undoOffer: UndoOffer?
    struct UndoOffer: Equatable { let rideId: String; let offeredMs: Int64; let onScreen: Bool }
    /// ScooterService.UNDO_NOTICE_MS.
    static let undoNoticeMs: Int64 = RideRecorder.undoNoticeMs
    /// ShortRideUndoBar.SHOW_MS.
    static let undoBarMs: Int64 = 8_000

    /// The recent rides' state: loading (never loaded yet), loaded, or the folder unreadable.
    enum History: Equatable { case loading, loaded, unreadable }
    @Published private(set) var history: History = .loading
    /// Saved rides (not the recording), newest first; every one (the page shows the first three).
    @Published private(set) var rides: [RideStore.Summary] = []
    /// The loader's progress: rides read so far and how many there are. The count never goes back within one load.
    @Published private(set) var loadProgress = LoadProgress(read: 0, total: 0)
    struct LoadProgress: Equatable { var read: Int; var total: Int }
    /// When the current load began (clock ms), -1 when none runs: the page's progress line waits 1.5 s from here.
    @Published private(set) var loadStartedMs: Int64 = -1
    /// The saved rides' size on disk (rides and phone-rides), measured after each load (RidesScreen.measureStorage); 0
    /// until known. RideController+List.
    @Published internal(set) var storedBytes: Int64 = 0
    /// All rides' route outlines by ride id, as loaded (RidesScreen's thumbs); absent while loading, empty for no route.
    @Published internal(set) var thumbnails: [String: [Float]] = [:]

    // MARK: setup

    let clock: SessionScheduler
    let settings: UserDefaults
    let queue = DispatchQueue(label: "com.jjricks.volt.rides", qos: .utility)
    let root: URL
    private let makeLibrary: (URL) throws -> RideLibrary
    /// Queue-only: the library and its recorder.
    private(set) var library: RideLibrary?
    private var recorder: RideRecorder?
    /// Queue-only: saving is paused, a frame's write (storage full) or a stop's (Retry save) failed: until a stop saves,
    /// ticks write nothing (no frame, gap, heartbeat or fast row) and the automatic ends rest (ScooterService's tick and
    /// observeRideAutoStop, both inside `recordingError == null`; #1082 r1).
    private var queueError: String?
    /// Queue-only: a write failed since the last good stop, so the journal's tail may be torn.
    /// Queue-only: the link as the automatic ends last observed it (for a countdown that fell due while suspended).
    private var lastLink: RideAutoStopPolicy.Link?
    private var opening = false
    private var loading = false, reloadAfter = false
    private var loadGeneration = 0
    private var lastTickMs: Int64 = -1
    private var tickTimer: Timer?
    private var messageSerial = 0
    /// Tests: runs on the queue before each journal is read (a slow library).
    var beforeEachRead: (() -> Void)?
    /// Tests and renders: runs on the warning codes' queue before each codes replay (a slow journal; #992).
    var beforeWarningRead: (() -> Void)?
    /// Tests: runs on the phone recordings' queue before a ride's (or a comparison's) phone journals are read (#1024 r1).
    var beforePhoneRead: (() -> Void)?
    /// Tests: runs on the queue as an overdue automatic end is about to save; a throw stands for its failed write.
    var overdueSaveFault: (() throws -> Void)?
    /// The link's facts, gathered on the main thread (AppModel gives them).
    var facts: () -> Facts = { Facts() }
    /// A charge recording's say on a ride started by hand (AppModel+Charging): nil lets it start, else the refusal's words.
    var chargeGate: (() -> String?)?
    /// Release this scooter waits for the scooter's reply (AppModel+Release): no ride starts, automatic ones included.
    var releaseWaiting: () -> Bool = { false }
    /// Faster readings in ride recordings (2.0.9; Session.fastRecording*, AppModel gives them): the link's confirmed fast
    /// samples for the frame at a mono time, dropping what it holds (a gap or heartbeat tick), and the tick that keeps the
    /// showing reads going with riding mode closed (owner, Dec 9 2026, Q1). Main thread.
    var fastDrain: (Int64) -> [RideStore.Fast] = { _ in [] }
    var fastClear: () -> Void = {}
    var fastTick: () -> Void = {}

    /// `root` holds rides, rides-held and rides-index (the app passes Application Support).
    init(root: URL, settings: UserDefaults, clock: SessionScheduler,
         makeLibrary: ((URL) throws -> RideLibrary)? = nil) {
        self.root = root
        self.settings = settings
        self.clock = clock
        self.makeLibrary = makeLibrary ?? { root in
            let index = root.appendingPathComponent("rides-index", isDirectory: true)
            try? FileManager.default.createDirectory(at: index, withIntermediateDirectories: true)
            RideController.excludeFromBackup(index)
            return try RideLibrary(directory: root.appendingPathComponent("rides", isDirectory: true),
                                   heldDirectory: root.appendingPathComponent("rides-held", isDirectory: true),
                                   summaryDirectory: index)
        }
        // Swiped away while recording (ScooterService.onDestroy): the "Service ended" gap. iOS ending a suspended Volt
        // sends nothing; the next launch recovers the ride either way.
        keepRiderHold()
        terminateWatch = NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.serviceEnded()
        }
    }
    private var terminateWatch: NSObjectProtocol?

    /// The app's own folder: Application Support (created if needed).
    static func applicationSupport() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
    }

    /// Opens the library off the main thread (recovering an unfinished ride, as Android's service start does), then
    /// warms the recent rides at low priority. Called when the app becomes active; later calls do nothing.
    /// `warmRecent` false (a background relaunch for Bluetooth: about ten seconds): only the library and the recovery,
    /// no recent rides; the next open with it (Volt on screen) warms them.
    func open(warmRecent: Bool = true, then: (() -> Void)? = nil) {
        // A failed open is tried again (the Ride page, the next time Volt comes up).
        // An open under way: its completion answers this one too (#731 r3 F05).
        // Recent rides asked while a background open runs (warmRecent false there): they load when it's done.
        if opening, !storageReady { if warmRecent { recentAsked = true }; if let then { openWaiters.append(then) }; return }
        guard !storageReady else {
            if warmRecent && storageReady && history == .loading && !loading { loadRecent() }
            then?()
            return
        }
        opening = true
        openAsked = true
        let wall = wallClock()
        let autoEnd = autoStopOn
        let announced = announcedEnd ?? { _ in nil }
        queue.async { [self] in
            // Nothing is being exported at launch: a staging folder left is from a run that was ended.
            RideController.removeLeftoverExports()
            do {
                let lib = try makeLibrary(root)
                library = lib
                let made = RideRecorder(library: lib, autoStart: autoStartPolicy)
                recorder = made
                // A ride recovered long after its last row ends as of that row (iPhone-only: see finishStaleRecovery),
                // only while End rides automatically is on (with it off Android resumes and leaves the end to the rider).
                var stale: RideRecorder.StopOutcome?
                var staleFailed = false
                // A simulated ride never resumes (its simulation, memory only, is gone): it ends as of its last row,
                // whatever End rides automatically says (iPhone-only, as simulated rides are).
                // Its phone GPS distance counts as a real ride's Stop does (#1028 r1 F05: a short walk isn't quiet).
                if lib.activeScooterId == RideController.simulationScooterId, let id = lib.activeId, let last = lib.activeLast {
                    repairPhoneTails(id)
                    let reason = RideStore.quietStopReason(disconnectCode: -1, phoneBluetoothOff: false)
                    do { stale = try made.stop(reason: reason, wallMs: last.wall, monoMs: last.mono, phoneKm: phoneSavedKm(), heldAtWallMs: wall) }
                    catch { made.repairBeforeStop = true; staleFailed = true }
                } else if autoEnd {
                    do { stale = try made.finishStaleRecovery(nowWallMs: wall) }
                    catch { made.repairBeforeStop = true; staleFailed = true }
                }
                // A ride whose automatic end a notice announced is ended as of that deadline once it has passed (the
                // notifications lane keeps the deadline with the ride: RideNotices).
                var failedAnnounced: (deadline: Int64, reason: String?)?
                if autoEnd, stale == nil, !staleFailed, let id = lib.activeSummary?.id, let end = announced(id) {
                    do { stale = try made.finishAnnouncedEnd(deadlineWallMs: end.deadline, nowWallMs: wall, reason: end.reason) }
                    catch { made.repairBeforeStop = true; staleFailed = true; failedAnnounced = end }
                }
                // A ride this recovery ended never restarts its phone recording (whose start would cut a torn last row
                // back): its phone journals are repaired here instead (#1028 r1 F06).
                if let stale { repairPhoneTails(stale.rideId) }
                let summary = lib.activeSummary
                DispatchQueue.main.async { [self] in
                    storageReady = true; storageFailed = false; opening = false
                    // Link changes before this were left unobserved (linkChanged waits for the library): the link as it is
                    // now is what the queue reads from here on.
                    publishLink(facts())
                    active = summary
                    // A failed save there is handled as every failed stop (Retry save), and the ride isn't resumed over
                    // what that save may have written: no record steps until a stop succeeds.
                    if staleFailed {
                        stepsHeld = true; staleRetry = true; staleRetryAnnounced = failedAnnounced; stopFailed()
                    } else if summary != nil { startTicking(); phoneStart() }
                    if let stale { stopped(stale) }
                    // Rides still waiting for their automatic copy from before (ScooterService's start).
                    autoExport.start()
                    // A failed save holds the ride (not resumed): its announced end is kept for the next launch.
                    onRecovered?(summary?.id, staleFailed)
                    then?()
                    answerWaiters()
                    if warmRecent || recentAsked { recentAsked = false; loadRecent() }
                }
            } catch {
                DispatchQueue.main.async { [self] in storageFailed = true; opening = false; history = .unreadable; then?(); answerWaiters() }
            }
        }
    }

    /// The library is being opened (and an unfinished ride recovered): a scooter change waits for it.
    var opening_: Bool { opening }
    var loading_: Bool { loading }
    /// An open was asked for and none has succeeded yet (still opening, or failed): scooter changes wait.
    var awaitingLibrary: Bool { openAsked && !storageReady }
    /// An open is under way and hasn't finished (it may still recover and resume a ride). Unlike awaitingLibrary, a
    /// failed open ends it: the Compatibility check waits only for this (#788 r1 P3), so storage that won't open
    /// never refuses it for good.
    var openingLibrary: Bool { opening && !storageReady }
    private var openAsked = false
    /// A recent-rides load asked for while the library was opening without one (F05).
    private var recentAsked = false

    /// Waits until every queued task has run (tests; and Back up & restore's pause, off the main thread, so its second
    /// busy check sees a ride start caught midway: AppBackupHost.register).
    func drain() { queue.sync {} }

    /// Runs `then` on the main thread once the work queued so far (an auto-record look, say) has run and handed its
    /// answer back to the main thread.
    func afterQueuedWork(_ then: @escaping () -> Void) { queue.async { DispatchQueue.main.async(execute: then) } }

    // MARK: Start and Stop (RideRecordingControl)

    /// What a start or stop did (RideRecordingControl's outcomes).
    enum Outcome: Equatable { case started, notStarted, alreadyRecording, finishing, noStorage, notConnected, stopped, notStopped, notRecording }

    /// Start: the checks in Android's order (already recording, storage, the connection), then the ride, named as it
    /// starts. A refusal says why in Android's words (recordingMessage), except "already recording".
    /// In the simulation (iPhone-only; Android refuses with "Exit simulation first"): a simulated ride, recorded under
    /// simulationScooterId with the simulated scooter's readings and the phone's own sensors, so App Review can see the
    /// background location work without a scooter. Only the rider's Start makes one: auto-record stays off there.
    @discardableResult
    func start() -> Outcome {
        // ScooterService.startRide's first step: an automatic charge recording ends (held, as a Stop) when the ride can
        // start; a manual one refuses the ride ("Stop charge recording before starting a ride").
        if let refusal = chargeGate?() { say(refusal); return .notStarted }
        let f = facts()
        let outcome: Outcome
        if recording { outcome = .alreadyRecording }
        // startRide's next refusal: the last ride's phone files are still being written ("Finishing the previous ride").
        else if phone?.isSaving == true { outcome = .finishing }
        else if !storageReady { outcome = .noStorage }
        else if !f.ready || f.profile == nil { outcome = .notConnected }
        else { outcome = begin(f, byHand: true) ? .started : .notStarted }
        if let words = RideController.words(outcome) { say(words) }
        return outcome
    }

    /// Stop: the rider's stop through the one stop path. One STOP, one outcome: a second tap finds nothing recording.
    @discardableResult
    func stop() -> Outcome {
        guard recording else { return .notRecording }
        // The rider's hold is kept with the scooter the link shows now (keepRiderHold reads linkNow on the queue): a
        // stop before any link change since the library opened (a recovered ride, the scooter not back yet) still has it.
        publishLink(facts())
        let now = clock.nowMs, wall = wallClock()
        var failed = false
        // Retry save after a stale recovery's failed save ends the ride where that recovery would have (its last row,
        // Saved automatically; an announced end at its deadline with its countdown's reason, #731 r2 F11), never now:
        // the hours Volt was closed aren't riding.
        let asStale = staleRetry, announced = staleRetryAnnounced
        let outcome = queue.sync { () -> RideRecorder.StopOutcome? in
            guard let recorder else { return nil }
            // An automatic end that fell due while Volt was suspended ends the ride at its deadline with its own reason,
            // as the next wake's tick would have (#739 r1 F01: Stop tapped on a card past its end). If that end's write
            // fails, this Stop goes on to its own save, and only its outcome is shown: Retry save if it fails too, the
            // saved ride if it doesn't (#1082 r2 P3; Android's one stopRide sets or clears recordingError per stop).
            var overdueFailed = false
            if !asStale, let overdue = overdueStop(now: now, wall: wall, failed: &overdueFailed) { return overdue }
            do {
                if asStale, let announced {
                    return try recorder.finishAnnouncedEnd(deadlineWallMs: announced.deadline, nowWallMs: Swift.max(wall, announced.deadline),
                                                           reason: announced.reason)
                }
                // A simulated ride's Stop holds no auto-record: that hold would carry over to the real scooter after it.
                let riderHold = recorder.library.activeScooterId != RideController.simulationScooterId
                // Retry save counts the phone's GPS distance as the recovery's first try did (#1028 r2 F03).
                return asStale ? try recorder.finishRecoveredAsStale(nowWallMs: wall, phoneKm: phoneSavedKm())
                    : try recorder.stop(reason: "", wallMs: wall, monoMs: now, phoneKm: phoneSavedKm(), riderHold: riderHold)
            }
            catch { stopWriteFailed(recorder); failed = true; return nil }
        }
        if failed {
            stopFailed()
            say(L.rideCouldNotStop)
            return .notStopped
        }
        stopped(outcome)
        return .stopped
    }
    /// The simulation ends while its ride's stop can't be written (#1028 r2 F01): the simulated ride is set aside with
    /// it (RideRecorder.abandonSimulated: its journal and phone files held, never saved or listed, purged with the hold),
    /// so nothing waits for Retry save and a real scooter's auto-record isn't held up. False (the ride stays for Retry
    /// save) for a real ride, or when the journal couldn't be moved.
    func abandonSimulated() -> Bool {
        guard recordingSimulation else { return false }
        let wall = wallClock()
        let gone = queue.sync { recorder?.abandonSimulated(heldAtWallMs: wall) ?? false }
        guard gone else { return false }
        let id = active?.id
        stopped(nil, discardedPhone: id)
        return true
    }

    /// The recovered ride's stale save failed: the next stop (Retry save) ends it as that recovery would have (an
    /// announced end: at its deadline, `staleRetryAnnounced`).
    internal(set) var staleRetry = false
    private var staleRetryAnnounced: (deadline: Int64, reason: String?)?
    /// Opens asked for while one was under way: answered when it completes.
    private var openWaiters: [() -> Void] = []
    private func answerWaiters() { let w = openWaiters; openWaiters = []; w.forEach { $0() } }
    /// Automatic copies (RideAutoExportRunner): each kept ride's Everything file into the chosen folder.
    lazy var autoExport = RideAutoExportRunner(settings: settings, source: autoExportSource())

    /// Queue-only, at once where a stop's write failed (so no step queued after it records): the journal's tail may be
    /// torn, and saving is paused as for storage full (queueError) until a stop saves. Android sets recordingError in the
    /// same catch, and its tick then writes nothing.
    private func stopWriteFailed(_ recorder: RideRecorder?) {
        recorder?.repairBeforeStop = true
        queueError = L.rideSaveFailed
    }

    /// ScooterService.stopRide's IOException, on any stop path: the ride stays, its error says so, and End becomes
    /// Retry save.
    private func stopFailed() {
        pause = .saveFailed
        recordingError = L.rideSaveFailed
        say(L.rideSaveFailed, long: true)
    }

    /// Android's toasts for a refused start or stop (RidesScreen.recordingMessage).
    static func words(_ outcome: Outcome) -> String? {
        switch outcome {
        case .finishing: return L.rideFinishing
        case .noStorage: return L.rideStorageUnavailableToast
        case .notConnected: return L.rideConnectFirst
        case .notStopped: return L.rideCouldNotStop
        default: return nil
        }
    }

    /// Volt came on screen (undoOfferOnScreen): an offer made out of sight inside its ten minutes becomes the bar, whose
    /// time starts now; one past them goes.
    /// Volt left the screen: an offer the bar was showing becomes one made out of sight (kept for the notice's time),
    /// so its bar starts again when Volt comes back.
    func wentOffScreen() {
        guard let offer = undoOffer, offer.onScreen else { return }
        undoOffer = UndoOffer(rideId: offer.rideId, offeredMs: clock.nowMs, onScreen: false)
    }

    func cameOnScreen() {
        guard let offer = undoOffer, !offer.onScreen else { return }
        let now = clock.nowMs
        if now - offer.offeredMs > RideController.undoNoticeMs { undoOffer = nil; return }
        undoOffer = UndoOffer(rideId: offer.rideId, offeredMs: now, onScreen: true)
    }

    /// How long the bar still shows (ShortRideUndoBar.showFor), 0 when it doesn't: its 8 s, or longer when a bar shown
    /// again late in them was given a moment after its fresh guard (undoBarAppeared, #1080 F02).
    func undoBarRemainingMs() -> Int64 {
        guard let offer = undoOffer, offer.onScreen else { return 0 }
        return max(0, undoBarEndMs(offer) - clock.nowMs)
    }

    /// When the bar for offer goes (clock ms): its 8 s from the offer, moved later by bars shown again late in them.
    private func undoBarEndMs(_ offer: UndoOffer) -> Int64 {
        if let undoBarEnd, undoBarEnd.offer == offer { return undoBarEnd.ms }
        return offer.offeredMs + RideController.undoBarMs
    }
    /// The bar's end as moved by undoBarAppeared, for the offer it was moved for.
    private var undoBarEnd: (offer: UndoOffer, ms: Int64)?

    /// A bar for this ride's offer appeared (riding mode opened over Home, the overlay drawn again): its guard counts from
    /// now, and if that leaves less than 1.5 s after it, the bar stays until then (ShortRideUndoGuard.expiry, as Android's
    /// ShortRideUndoBar.show; #1080 F02). Returns now, the bar's appearance for undoTapped.
    @discardableResult
    func undoBarAppeared(_ id: String) -> Int64 {
        let now = clock.nowMs
        guard let offer = undoOffer, offer.rideId == id, offer.onScreen else { return now }
        let end = undoBarEndMs(offer)
        if now < end { undoBarEnd = (offer, ShortRideUndoGuard.expiry(endMs: end, shownMs: now)) }
        return now
    }

    /// Undo: the held ride comes back as a kept one (ScooterService.undoShortRide). True when it is back.
    @discardableResult
    func undo(_ id: String) -> Bool {
        if undoOffer?.rideId == id { undoOffer = nil }
        // A phone recorder still finishing that ride moves its files first.
        phone?.drain()
        let phoneFiles = phone?.files(id) ?? []
        let back = queue.sync { recorder?.undo(id, phoneFiles: phoneFiles) ?? false }
        // As a kept ride: its automatic copy.
        if back { rangeGeneration += 1; autoExport.queue(id); autoExport.start(); loadRecent() }
        return back
    }

    /// The bar's Undo (MainActivity.undoFromBar, ScooterService.undoFromBar), tapped now by the clock, the bar having
    /// appeared at shownMs: only the bar showing this ride's offer takes it (a replaced or leaving bar takes none);
    /// a touch or key inside ShortRideUndoGuard's guard, counted from the later of the bar's appearance and its offer's
    /// start, is ignored and the bar stays; after it, or from VoiceOver or Switch Control (assistive, #1080 F01), the
    /// ride comes back and "Ride kept" shows as Android's long toast. Each one taken is noted in the hold trace. True
    /// when the ride is back.
    @discardableResult
    func undoTapped(_ id: String, shownMs: Int64, assistive: Bool = false) -> Bool {
        guard let offer = undoOffer, offer.rideId == id, offer.onScreen else { return false }
        let since = clock.nowMs - max(shownMs, offer.offeredMs)
        guard ShortRideUndoGuard.accepts(since, assistive: assistive) else { traceUndo(since, false, .ignored); return false }
        let back = undo(id)
        traceUndo(since, assistive, back ? .restored : .missing)
        if back { notifyLong(L.rideKept) }
        return back
    }

    private func traceUndo(_ sinceShownMs: Int64, _ assistive: Bool, _ outcome: ShortRideUndoGuard.Outcome) {
        let note = ShortRideUndoGuard.note(wallMs: RideController.wallMs(), sinceShownMs: sinceShownMs, assistive: assistive, outcome: outcome)
        noteHold(note)
        RideController.undoLog.info("\(note, privacy: .public)")
    }
    private static let undoLog = Logger(subsystem: "com.jjricks.volt", category: "rides")

    /// The bar was shown for its time and went: only once that time is up, so an earlier bar's timer can't take away a
    /// bar shown again late and given longer (#1080 F02).
    func undoExpired(_ id: String) {
        guard let offer = undoOffer, offer.rideId == id, offer.onScreen, undoBarRemainingMs() <= 0 else { return }
        undoOffer = nil
    }

    // MARK: the link (main thread)

    /// What the recorder needs from the connection at one look (ScooterService's ble.* reads).
    struct Facts {
        /// The selected scooter's id (profiles.active), its saved serial, and whether it is the bound link's.
        var profile: String?
        var serial: String?
        /// The simulated model's name (SimulatorModels.Entry.label), in the simulation only: a simulated ride's name.
        var simulatedModel: String?
        /// The link as the ride's automatic end sees it; nil for none (down).
        var link: RideAutoStopPolicy.Link = .down(.RECOVERABLE)
        /// BleController.ready(): authenticated and reading, to the selected scooter.
        var ready = false
        var simulating = false
        var metrics: [Metric] = []
        /// The fresh drive mode's label for the new ride's name ("" when unknown).
        var mode = ""
        /// The selected scooter's charging state reading (ChargeAutoRecordPolicy.liveCharging), nil when stale or none.
        var liveCharging: Bool?
        var chargingMono: Int64 = -1
        /// A charge is being recorded (isChargeRecording): auto-record rides doesn't start (AutoStartPolicy.shouldRecord).
        var chargeRecording = false
        var movingFast = false
        var speedRaw = -1, speedMs: Int64 = 0
        var generation = 0
        var transport: AnyObject?
        var riderDisconnects: Int64 = 0
        /// The link is down because Volt paused it out of sight (ScooterConnection.pausedInBackground).
        var ownPause = false
        var visible = true
        var odometerKm = Double.nan, tripKm = Double.nan
    }

    /// Every change on the link (ScooterService.changed): the charge end, the automatic ends' observation and
    /// auto-record; and, when a second has passed without a tick (Volt woken by the scooter while suspended), the record
    /// step itself.
    func linkChanged() {
        guard storageReady else { return }
        let f = facts()
        let now = clock.nowMs
        observe(f, now: now)
        if recording, lastTickMs < 0 || now - lastTickMs >= 1000 { tick() }
    }

    private func observe(_ f: Facts, now: Int64) {
        publishLink(f)
        // Off the main thread: a link change never waits for a ride being read.
        // A held recovery (its save failed) ends only through Retry save, at its own deadline and reason (#739 r1 F09):
        // no overdue automatic end and no charge rule runs on it.
        if recording && !stepsHeld {
            let enabled = autoStopOn
            let wall = wallClock()
            let epoch = rideEpoch
            queue.async { [self] in
                guard let recorder else { return }
                // A wake: an overdue automatic end first, before this change is observed.
                var failed = false
                if let overdue = overdueStop(now: now, wall: wall, failed: &failed) {
                    DispatchQueue.main.async { [self] in stopped(overdue) }
                    return
                }
                if failed { stepStopFailed(epoch) }
                recorder.observeAutoStop(monoMs: now, link: f.link, profile: f.profile ?? "", serial: f.serial, enabled: enabled && queueError == nil,
                                         intentionalDisconnects: Int(f.riderDisconnects), odometerKm: f.odometerKm, tripKm: f.tripKm)
                lastLink = f.link
                let posted = !f.simulating && recorder.observeCharge(profile: f.profile, live: f.liveCharging, readingMono: f.chargingMono,
                                                                      movingFast: f.movingFast, nowMs: now)
                // Android posts the charge end to its handler: it runs on the next turn, with the readings current then.
                if posted { DispatchQueue.main.async { [weak self] in self?.runChargeEnd() } }
            }
        } else if !recording && !f.simulating {
            observeAutoStart(f, now: now)
        }
    }

    private func runChargeEnd() {
        let f = facts(), now = clock.nowMs, wall = wallClock()
        var failed = false
        let outcome = queue.sync { () -> RideRecorder.StopOutcome? in
            do {
                return try recorder?.runPostedChargeEnd(profile: f.profile, live: f.liveCharging, readingMono: f.chargingMono,
                                                        movingFast: f.movingFast, nowMs: now, wallMs: wall, phoneKm: phoneSavedKm())
            } catch { stopWriteFailed(recorder); failed = true; return nil }
        }
        if failed { stopFailed(); return }
        if let outcome {
            // Before the stop's work policy: the link stays for the charge recording (ScooterService's chargeEndHolds,
            // CHARGE_END_KEEP_MS), then the policy runs again.
            if outcome.reason == RideStore.stopCharging { holdAfterChargeEnd(now) }
            stopped(outcome)
        }
    }

    /// ScooterService.CHARGE_END_KEEP_MS: how long a charge that ended the ride keeps the link, out of sight too.
    static let chargeEndKeepMs: Int64 = 60_000
    /// Until when (policy clock) a charge that ended the ride keeps the link (chargeEndKeepUntil); 0 none.
    private(set) var chargeEndKeepUntil: Int64 = 0
    /// AppModel: the charge-end hold ran out, so the work policy runs again (Android's postDelayed applyWorkPolicy).
    var onChargeEndHoldEnded: (() -> Void)?

    private func holdAfterChargeEnd(_ now: Int64) {
        chargeEndKeepUntil = now + RideController.chargeEndKeepMs
        clock.after(RideController.chargeEndKeepMs + 250) { [weak self] in self?.onChargeEndHoldEnded?() }
        // iOS may end Volt inside the minute; a Bluetooth relaunch takes back what's left of it (restoreChargeEndHold).
        settings.set(NSNumber(value: wallClock() + RideController.chargeEndKeepMs), forKey: RideController.chargeEndKeepKey)
    }

    /// The charge-end hold's end on the wall clock, for a relaunched process (this phone only, never backed up).
    static let chargeEndKeepKey = "ios_charge_end_keep_until"

    /// A Bluetooth relaunch (Restoration.decide): the rest of a charge-end hold the ended process had, so the link it
    /// takes back stays to the end of that minute rather than ten seconds, as Android's process, never ended, keeps it.
    func restoreChargeEndHold() {
        let until = (settings.object(forKey: RideController.chargeEndKeepKey) as? NSNumber)?.int64Value ?? 0
        let left = until - wallClock()
        guard left > 0, left <= RideController.chargeEndKeepMs else {
            settings.removeObject(forKey: RideController.chargeEndKeepKey)
            return
        }
        let now = clock.nowMs
        guard chargeEndKeepUntil < now + left else { return }
        chargeEndKeepUntil = now + left
        clock.after(left + 250) { [weak self] in self?.onChargeEndHoldEnded?() }
    }

    /// ScooterService.chargeEndHolds: the hold is running and no charge recording has started yet.
    func chargeEndHolds(nowMs: Int64, chargeRecording: Bool) -> Bool { chargeEndKeepUntil > nowMs && !chargeRecording }

    /// Auto-record (ScooterService: AutoStartPolicy.recordsNow): while Volt is on screen, and out of sight too with Start
    /// recording in the background on (Recording settings). Such a ride has no GPS route: iOS starts no location updates
    /// for an app out of sight, as Android gives Volt no location there.
    private func observeAutoStart(_ f: Facts, now: Int64) {
        let enabled = AutoStartPolicy.recordsNow(autoRecord: settingBool(PrefsRegistry.App.autoRecordRides),
                                                 backgroundAllowed: settingBool(PrefsRegistry.App.autoRecordBackground), onScreen: f.visible)
        let look = RideRecorder.AutoStartLook(linkUp: f.link.connected && !f.simulating, generation: f.generation, switchedOff: f.link.switchedOff,
                                              transport: f.transport, riderDisconnects: f.riderDisconnects, ownPause: f.ownPause,
                                              speedRaw: f.speedRaw, speedSampleMs: f.speedMs, profile: f.profile, liveCharging: f.liveCharging,
                                              movingFast: f.movingFast, enabled: enabled, canStart: f.ready && f.profile != nil && !releaseWaiting(),
                                              chargeRecording: f.chargeRecording, simulating: f.simulating,
                                              phoneSaving: phone?.isSaving ?? false)
        let label = defaultName(f)
        let zone = timeZone().identifier
        let wall = wallClock()
        // A look that could start a ride is under way until the queue has answered it: Release waits for it (#761 r2 F04).
        let couldStart = look.enabled && look.canStart
        if couldStart { autoStartsUnderWay += 1 }
        queue.async { [self] in
            defer { if couldStart { DispatchQueue.main.async { [self] in autoStartsUnderWay -= 1 } } }
            // Where the start is made: the link as the main thread last saw it, so a simulation started or a link lost
            // since this look was queued holds the start.
            var checked = look
            let link = linkNow()
            if link.simulating || !link.ready || link.profile != look.profile { checked.canStart = false; checked.simulating = link.simulating }
            // A Release sent since this look was queued holds the start too (#761 r1 F02).
            if link.releaseWaiting { checked.canStart = false }
            // A charge recording started (or ended) since this look was queued counts as it is now (#730 r2 F04).
            checked.chargeRecording = link.chargeRecording
            guard recorder?.observeAutoStart(checked, monoMs: now, wallMs: wall, label: { label }, timeZone: zone) != nil else { return }
            DispatchQueue.main.async { [self] in afterStart() }
        }
    }

    /// The link's state as the main thread last saw it (simulating, ready, the selected scooter, a charge recording),
    /// read on the queue.
    private struct LinkNow { var simulating = false, ready = false, chargeRecording = false, releaseWaiting = false; var profile: String? }
    private var linkSnapshot = LinkNow()
    private let linkLock = NSLock()
    private var publishes = 0
    private func publishLink(_ f: Facts) {
        linkLock.lock()
        publishes += 1
        linkSnapshot = LinkNow(simulating: f.simulating, ready: f.ready, chargeRecording: f.chargeRecording, releaseWaiting: releaseWaiting(),
                               profile: f.profile)
        linkLock.unlock()
    }
    /// A charge recording started or ended (AppModel+Charging): an automatic start already queued sees it.
    func chargeRecordingChanged(_ recording: Bool) {
        linkLock.lock(); linkSnapshot.chargeRecording = recording; linkLock.unlock()
    }
    /// Automatic starts that could begin a ride, queued and not yet answered (main thread): Release refuses meanwhile, so
    /// no ride starts on a link a Release is about to end (AppModel.releaseRefusal).
    var autoStartsUnderWay = 0 {
        didSet {
            guard autoStartsUnderWay == 0, !afterAutoStarts.isEmpty else { return }
            let waiting = afterAutoStarts
            afterAutoStarts = []
            waiting.forEach { $0() }
        }
    }
    var autoStartUnderWay: Bool { autoStartsUnderWay > 0 }
    /// What waits for no automatic start to be under way (main thread).
    private var afterAutoStarts: [() -> Void] = []

    /// Runs `then` once no automatic start that could begin a ride is under way: now when none is, else when the last
    /// one queued has been answered (after its ride's start, if it made one, has been published) (#907 r1 F02).
    func whenNoAutoStartUnderWay(_ then: @escaping () -> Void) {
        if autoStartsUnderWay == 0 { then() } else { afterAutoStarts.append(then) }
    }

    /// An automatic start that could begin a ride is under way and auto-record would start one now, as the look itself
    /// decides (AutoStartPolicy.shouldRecord: on for where Volt is, moving, not held by the rider's stop or a failed
    /// start, nothing recording, no simulation or phone save, a ready scooter): a ride is likely to start (#907 r1 F01,
    /// #911 r1 F02).
    var autoStartLikely: Bool {
        guard autoStartUnderWay else { return false }
        let f = facts()
        let enabled = AutoStartPolicy.recordsNow(autoRecord: settingBool(PrefsRegistry.App.autoRecordRides),
                                                 backgroundAllowed: settingBool(PrefsRegistry.App.autoRecordBackground), onScreen: f.visible)
        let moving = AutoStartPolicy.moving(connected: f.link.connected, speedRaw: f.speedRaw, sampleMs: f.speedMs, nowMs: clock.nowMs)
        return autoStartPolicy.shouldRecord(enabled: enabled, moving: moving, recording: recording, chargeRecording: f.chargeRecording,
                                            simulating: f.simulating, phoneSaving: phone?.isSaving ?? false,
                                            canStart: f.ready && f.profile != nil && !releaseWaiting())
    }

    /// A Release began or stopped waiting for the scooter's reply (AppModel+Release): an automatic start already queued sees it.
    func releaseWaitingChanged(_ waiting: Bool) {
        linkLock.lock(); linkSnapshot.releaseWaiting = waiting; linkLock.unlock()
    }
    /// Tests: whether a queued automatic start would see a charge recording now.
    var queuedStartSeesChargeRecording: Bool { linkNow().chargeRecording }
    /// Tests: whether a queued automatic start would see a waiting Release now.
    var queuedStartSeesReleaseWaiting: Bool { linkNow().releaseWaiting }
    private var publishCount: Int { linkLock.lock(); defer { linkLock.unlock() }; return publishes }
    private func linkNow() -> LinkNow { linkLock.lock(); defer { linkLock.unlock() }; return linkSnapshot }

    /// beginRide + noteRideStart: the ride for the selected scooter, named now.
    private func begin(_ f: Facts, byHand: Bool) -> Bool {
        let now = clock.nowMs, wall = wallClock()
        // A simulated ride says so in its name, with the simulated model, before the usual date and mode (#1028 r1 F07).
        let parts: [String?] = f.simulating ? [L.simulatedScooterAny, f.simulatedModel, defaultName(f)] : [defaultName(f)]
        let label = parts.compactMap { $0 }.joined(separator: " · ")
        let zone = timeZone()
        var failure: Error?
        let id = queue.sync { () -> String? in
            guard let recorder, let profile = f.profile else { return nil }
            do {
                queueError = nil
                return try recorder.start(scooterId: profile, label: label, wallMs: wall, monoMs: now, timeZone: zone.identifier,
                                          byHand: byHand, liveCharging: f.liveCharging)
            } catch { failure = error; return nil }
        }
        if failure != nil { say(L.rideSaveFailed, long: true) }
        guard id != nil else { return false }
        afterStart()
        return true
    }

    private func afterStart() {
        rideEpoch += 1
        recordingError = nil
        pause = .none
        refreshActive()
        startTicking()
        phoneStart()
        onRecordingChanged?()
    }

    /// The scooter id a simulated ride is recorded under (RideStore.simulationScooterId; iPhone-only: App Review's
    /// background location without a scooter). Saved scooters' ids are UUIDs, so it is never one of theirs.
    static let simulationScooterId = RideStore.simulationScooterId

    /// The saved rides Home and the Ride page's recent rows may show (#1028 r2): every one but the iPhone's simulated
    /// rides, which appear only in All rides (marked by their name) and on their own page. Just back, Home's Ride line,
    /// Recent rides and Search read this; All rides reads `rides`.
    var homeRides: [RideStore.Summary] { rides.filter { !RideStore.simulated($0.scooterId) } }

    /// Queue-only. A recovered ride's phone journals with their torn last rows cut back (PhoneRideJournal.repairTails).
    private func repairPhoneTails(_ id: String) {
        try? PhoneRideJournal(directory: phoneDirectory).repairTails(id)
    }

    /// The phone's sensors in the ride (PhoneSensors; nil in tests that don't ask for them).
    var phone: PhoneSensors?

    /// Whether Volt is on screen by iOS's own account: a background relaunch (#732) recovers a ride before the scene
    /// ever says Volt left the screen. Tests set it.
    var inForeground: () -> Bool = { UIApplication.shared.applicationState != .background }

    /// startPhoneRecording: the recording (new or recovered) records the phone's sensors too; GPS only on screen.
    private func phoneStart() {
        guard let phone, let id = active?.id else { return }
        let f = facts()
        phone.rideStarted(id, visible: f.visible && inForeground())
    }

    /// Queue-only. ScooterService.phoneSavedKm: the recording ride's phone GPS distance in km as its saved journal reads
    /// (PhoneTrack.load, after a flush so the last fixes count), nil for none or an unreadable one: RideStore.kept's
    /// phone evidence, asked only for a ride the scooter's evidence would discard.
    func phoneSavedKm() -> () -> Double? {
        guard let id = library?.activeId else { return { nil } }
        let phone = self.phone, raw = phoneDirectory.appendingPathComponent(id + "-phone.csv")
        return {
            phone?.flush()
            guard FileManager.default.fileExists(atPath: raw.path), let track = try? PhoneTrack.load(id: id, raw: raw) else { return nil }
            return track.distanceMeters.map { $0 / 1000 }
        }
    }

    /// The rider's own Start (the Ride page's, Home's Record): with GPS route on and location never asked, this tap asks
    /// first (When In Use, MoreScreen.offerRideLocation), so the ride starts with its route; `then` gets the outcome.
    /// Auto-record has no tap: Recording settings shows the route as needing location instead. A simulated ride's tap asks
    /// the same.
    func startFromTap(_ then: @escaping (Outcome) -> Void = { _ in }) {
        guard !recording, let phone else { then(start()); return }
        phone.askLocationIfNeeded { [weak self] in
            guard let self else { return }
            then(self.start())
        }
    }

    /// AppModel: the recording reason changed (WorkReasons.recording), so the work policy runs again.
    var onRecordingChanged: (() -> Void)?

    // MARK: the tick (ScooterService.tick's record step)

    /// The wall clock (System.currentTimeMillis); tests tie it to their manual clock.
    var wallClock: () -> Int64 = { RideController.wallMs() }

    /// The phone's time zone, kept in a new ride's START row (TimeZone.getDefault). Tests fix it.
    var timeZone: () -> TimeZone = { TimeZone.current }

    /// The process's auto-record holds (AutoStartPolicy.shared; tests give each model its own).
    var autoStartPolicy: AutoStartPolicy = .shared { didSet { keepRiderHold() } }

    /// The rider's manual-stop hold on auto-record, kept with the scooter whose connection it belongs to (iPhone: a
    /// Bluetooth relaunch is a new process on the same connection). This phone only, never backed up.
    static let riderHoldKey = "ios_auto_record_rider_hold"
    private func keepRiderHold() {
        let settings = self.settings
        autoStartPolicy.recordHoldChanged = { [weak self] held in
            let profile = held ? self?.linkNow().profile : nil
            self?.noteHold((held ? "held:" + (profile ?? "no-profile") : "released") + " pubs:" + String(self?.publishCount ?? -1))
            if !held { settings.removeObject(forKey: RideController.riderHoldKey) }
            else if let profile { settings.set(profile, forKey: RideController.riderHoldKey) }
        }
    }
    /// The hold's changes as they happened, each with the scooter its key went to and the link looks published so far,
    /// and each short-ride Undo (ShortRideUndoGuard.note) (diagnostics: the last 8).
    var holdTrace: [String] { holdTraceLock.lock(); defer { holdTraceLock.unlock() }; return trace }
    private var trace: [String] = []
    private let holdTraceLock = NSLock()
    private func noteHold(_ s: String) {
        holdTraceLock.lock(); trace = Array((trace + [s]).suffix(8)); holdTraceLock.unlock()
    }
    /// A relaunch took back this scooter's connection: a hold the rider set on it holds again.
    func restoreRiderHold(for scooter: String) {
        guard settings.string(forKey: RideController.riderHoldKey) == scooter else { return }
        let policy = autoStartPolicy
        queue.async { policy.restoreRiderRecordHold() }
    }
    /// A launch that isn't a Bluetooth relaunch starts a new connection: no hold carries over (as Android's new service).
    func forgetRiderHold() { settings.removeObject(forKey: RideController.riderHoldKey) }

    /// A number for each new Session (BleController.connectionGeneration): a new object is a new connection, even at
    /// an address an ended one used.
    func connectionNumber(_ session: Session) -> Int {
        if session !== lastSession { lastSession = session; sessionCount += 1 }
        return sessionCount
    }
    private weak var lastSession: Session?
    private var sessionCount = 0

    /// Tests: the once-a-second timer off (they call tick() on their own clock).
    var timerTicks = true

    /// A stale recovered ride whose save failed: nothing more is recorded into it until a stop succeeds.
    private var stepsHeld = false

    private func startTicking() {
        guard timerTicks, tickTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    /// Once a second while recording: one sample, or a gap and heartbeats; then the automatic ends.
    func tick() {
        guard recording, !stepsHeld else { tickTimer?.invalidate(); tickTimer = nil; return }
        let f = facts()
        let now = clock.nowMs, wall = wallClock()
        lastTickMs = now
        phone?.telemetry(wallMs: wall, nowMono: now, recordsReadings: f.link.recordsReadings, metrics: f.metrics)
        // The faster readings the next push confirmed (FastRecording), written after this tick's frame; a tick that writes
        // a gap or heartbeat (RideRecorder.record's test: the ride's own scooter, connected and taking readings) drops what
        // the link holds instead, so no FAST row maps across a gap (ScooterService's tick). While saving is paused (storage
        // full, or a failed save waiting on Retry save) the ride writes nothing, so the reads stop too: none drained or kept
        // going, what the link holds dropped (ScooterService: all of it inside `if (recordingError == null)`; #1069 P3).
        let fast: [RideStore.Fast]
        if recordingError == nil, RideRecorder.recordsFrame(f.link, rideScooter: active?.scooterId) {
            fast = fastDrain(now)
            // Showing faster reads keep running while the ride records, riding mode open or not (Q1).
            fastTick()
        } else { fastClear(); fast = [] }
        let enabled = autoStopOn
        let epoch = rideEpoch
        // Off the main thread; the card follows when the step is done.
        queue.async { [self] in
            guard let recorder else { return }
            // First, against the clocks: a countdown that fell due while iOS had Volt suspended ends the ride at its
            // deadline, before this step records anything newer.
            var overdueFailed = false
            if let overdue = overdueStop(now: now, wall: wall, failed: &overdueFailed) {
                DispatchQueue.main.async { [self] in stopped(overdue) }
                return
            }
            if overdueFailed { stepStopFailed(epoch) }
            var wrote: String?
            // Saving paused (storage full, or a failed stop waiting on Retry save): no frame, gap or heartbeat, as
            // ScooterService writes nothing while recordingError is set (#1082 r1).
            if queueError == nil {
                do { try recorder.record(wallMs: wall, monoMs: now, link: f.link, metrics: f.metrics, fast: fast) }
                catch { queueError = L.ridePausedStorage; recorder.repairBeforeStop = true; wrote = queueError }
            }
            recorder.observeAutoStop(monoMs: now, link: f.link, profile: f.profile ?? "", serial: f.serial, enabled: enabled && queueError == nil,
                                     intentionalDisconnects: Int(f.riderDisconnects), odometerKm: f.odometerKm, tripKm: f.tripKm)
            lastLink = f.link
            var outcome: RideRecorder.StopOutcome?
            do { outcome = try recorder.autoStopDue(nowMs: now, wallMs: wall, link: f.link, phoneKm: phoneSavedKm()) }
            catch { stopWriteFailed(recorder); stepStopFailed(epoch) }
            let counting: Bool = outcome == nil && recorder.autoStop?.nextDeadline != nil
            let deadlineWall: Int64? = counting ? recorder.autoStop?.nextDeadline.map { wall + ($0 - now) } : nil
            let countdownReason: String? = counting ? recorder.countdownReason : nil
            let state = activeState()
            DispatchQueue.main.async { [self] in
                if let wrote, epoch == rideEpoch { pause = .storageFull; recordingError = wrote; say(wrote, long: true) }
                if let outcome { stopped(outcome); return }
                // A stop or start since this step was queued owns the card now, and its countdown (#721 r1 gate 7: a
                // step in flight when the ride stopped never puts its countdown or background hold back).
                guard epoch == rideEpoch else { return }
                holdBackground(counting)
                onCountdown?(deadlineWall, countdownReason)
                active = state.0
                latestPoint = state.1.last
                liveTrend = state.1
            }
        }
    }

    /// Queue-only: the overdue automatic end (RideRecorder.overdueStop) on the link as last observed. A failed write
    /// pauses saving (stopWriteFailed) and sets `failed`; what the rider sees is the caller's: a step posts it for its
    /// own ride (stepStopFailed), the rider's Stop goes on to its own save.
    private func overdueStop(now: Int64, wall: Int64, failed: inout Bool) -> RideRecorder.StopOutcome? {
        guard let recorder, let last = lastLink, queueError == nil else { return nil }
        do {
            try overdueSaveFault?()
            return try recorder.overdueStop(nowMs: now, wallMs: wall, lastLink: last, phoneKm: phoneSavedKm())
        } catch {
            stopWriteFailed(recorder)
            failed = true
            return nil
        }
    }

    /// Queue-only: a step's automatic end failed to save. Retry save shows on the main thread only while the ride the
    /// step was queued for is still the one recording (`epoch`): a Stop that saved it meanwhile (the rider's, waiting
    /// behind this step on the queue) has ended it, and its outcome is the one shown (#1082 r2 P3).
    private func stepStopFailed(_ epoch: Int) {
        DispatchQueue.main.async { [self] in
            guard epoch == rideEpoch else { return }
            stopFailed()
        }
    }

    /// While a countdown runs, Volt asks iOS for background time (as the ten-second stop does), so the 1 s tick keeps
    /// running out of sight and the ride ends when it's due; it lets go when none runs.
    var backgroundTime: () -> ((@escaping () -> Void) -> (() -> Void)?)? = { nil }
    /// The notifications lane: each step's running countdown deadline as a wall time (nil with none) and the reason it
    /// would end the ride with, and every stop.
    var onCountdown: ((Int64?, String?) -> Void)?
    var onStopped: ((RideRecorder.StopOutcome?) -> Void)?
    /// Recordings that ended by themselves in this run (RideAutoEnds' count): riding mode compares it with the count when
    /// it opened and closes when it has grown (MainActivity.dropAutoEndedRiding).
    private(set) var autoEnds: Int64 = 0

    /// The learned range estimate for a scooter (ScooterService.requestLearnedRangeEstimate): from the rides folder on a
    /// queue of its own (Android's capacityWorker), never the recorder's, so a long history never holds a start, a stop
    /// or a tick, and the main thread never waits on it. Cached per scooter until a ride ends; callers asking while it
    /// runs share the one replay. Answered on the main thread; nil when the rides can't be read.
    func learnedRangeEstimate(profile: String, _ done: @escaping (LearnedRangeEstimate.Result?) -> Void) {
        learnedRange(profile: profile) { result, _ in done(result) }
    }

    /// The same, with the ride generation the answer's replay read: a request joins only a replay of the same rides on
    /// the same day (#750 r1 F02), and an answer is kept for that generation and day only (Android recomputes daily,
    /// F03). `fresh` skips the kept answer (Retry, F05). One replay per scooter at a time (#725 r3 F01): one who asks
    /// for other rides or another day while it runs asks again when it ends, which starts one fresh replay for them all.
    func learnedRange(profile: String, fresh: Bool = false, _ done: @escaping (LearnedRangeEstimate.Result?, Int) -> Void) {
        let wall = wallClock(), generation = rangeGeneration, day = Self.rangeDay(wall)
        if !fresh, let cached = rangeCache[profile], cached.generation == generation, cached.day == day {
            done(cached.result, generation)
            return
        }
        let job = RangeJob(profile: profile, generation: generation, day: day)
        if rangeWaiting[profile] != nil { rangeWaiting[profile]?.answers.append((job, done)); return }
        rangeWaiting[profile] = (job, [(job, done)])
        let directory = root.appendingPathComponent("rides", isDirectory: true)
        let recording = active?.id
        rangeReplays += 1
        rangeQueue.async { [weak self] in
            let result = try? RideLibrary.learnedRange(directory: directory, excluding: recording, profile: profile, now: wall)
            DispatchQueue.main.async {
                guard let self else { return }
                if let result, generation == self.rangeGeneration {
                    self.rangeCache[profile] = (generation, day, result)
                }
                let waiting = self.rangeWaiting.removeValue(forKey: profile)?.answers ?? []
                // Those who asked for these rides on this day get this replay's answer; the rest ask again.
                for (asked, answer) in waiting where asked == job { answer(result, generation) }
                for (asked, answer) in waiting where asked != job { self.learnedRange(profile: profile, answer) }
            }
        }
    }

    /// The local day a wall time falls on (days since the epoch in this time zone): a learned estimate is good for a day.
    static func rangeDay(_ wallMs: Int64) -> Int64 {
        let offset = Int64(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: Double(wallMs) / 1000))) * 1000
        let local = wallMs + offset
        return local >= 0 ? local / 86_400_000 : (local - 86_399_999) / 86_400_000
    }

    private struct RangeJob: Hashable { let profile: String; let generation: Int; let day: Int64 }
    /// Tests: the range replay's queue, to hold it and prove nothing else waits behind it.
    let rangeQueue = DispatchQueue(label: "com.jjricks.volt.rides.range", qos: .utility)
    /// Tests: how many replays were started.
    private(set) var rangeReplays = 0
    private var rangeCache: [String: (generation: Int, day: Int64, result: LearnedRangeEstimate.Result)] = [:]
    /// Per scooter: the replay running, and who waits on it with what they asked for.
    private var rangeWaiting: [String: (job: RangeJob, answers: [(asked: RangeJob, answer: (LearnedRangeEstimate.Result?, Int) -> Void)])] = [:]
    /// A ride ending (kept, held or removed) makes the cached estimates old (ScooterService's capacityGeneration).
    var rangeGeneration = 0
    /// An automatic end (parked, went quiet, no motion, a charge): the off-reconnect hold reads it (AppModel+OffHold).
    var onAutoEnded: ((RideRecorder.StopOutcome) -> Void)?
    /// At launch: the announced automatic end of a recovered ride (its deadline as a wall time, and the countdown's
    /// reason when kept), and the ride that resumed after recovery (nil when none did; `held` when its save failed and
    /// it waits on Retry save, neither resumed nor ended).
    var announcedEnd: ((_ rideId: String) -> (deadline: Int64, reason: String?)?)?
    var onRecovered: ((_ resumedRideId: String?, _ held: Bool) -> Void)?
    private var releaseBackgroundTime: (() -> Void)?
    private func holdBackground(_ want: Bool) {
        if want, releaseBackgroundTime == nil, let hold = backgroundTime() {
            releaseBackgroundTime = hold { [weak self] in self?.releaseBackgroundTime = nil }
        } else if !want, let release = releaseBackgroundTime {
            releaseBackgroundTime = nil
            release()
        }
    }

    /// Queue-only: the recording's summary and its preview points (the latest last).
    private func activeState() -> (RideStore.Summary?, [RideStore.Point]) {
        guard let library, let summary = library.activeSummary else { return (nil, []) }
        return (summary, (try? library.trend(summary.id)) ?? [])
    }
    /// When the last recording stopped (wall ms; -1 for none this run): RideStore.lastStopWallMs, which Home's
    /// recording moment holds its ride by until Just back finds it (HomeMoment.holdRecording).
    private(set) var lastStopWallMs: Int64 = -1
    /// Whether the last ride stopped was kept: a discarded one (held for Undo) never counts as saved, however soon after
    /// a saved one's stop it came (#776 r2).
    private(set) var lastStopKept = false
    /// A kept ride stopped within the hand-off's few seconds (HomeMoment.handoffMs): Home's clock looks every second.
    var stopRecent: Bool {
        guard lastStopKept, lastStopWallMs >= 0 else { return false }
        let (since, overflow) = wallClock().subtractingReportingOverflow(lastStopWallMs)
        return !overflow && since >= 0 && since < HomeMoment.handoffMs
    }
    /// Counts starts and stops, so a step queued before one never redraws the card after it.
    private var rideEpoch = 0

    /// The recording was renamed: its card shows the new name.
    func activeRenamed(_ summary: RideStore.Summary) { if active?.id == summary.id { active = summary } }

    private func refreshActive() {
        let state = queue.sync { activeState() }
        active = state.0
        latestPoint = state.1.last
        liveTrend = state.1
    }

    /// After any stop (the rider's, auto-stop, a charge's end, a stale recovery): the live card goes, a short ride
    /// offers Undo, Retry save's stale mode ends, and the list reloads.
    /// `discardedPhone`: a ride set aside without a stop (abandonSimulated), whose phone files go to the hold with it.
    func stopped(_ outcome: RideRecorder.StopOutcome?, discardedPhone: String? = nil) {
        stepsHeld = false
        // Any stop ends the held recovery's retry: a later ride's stop is the rider's own (#731 r3 F11).
        staleRetry = false; staleRetryAnnounced = nil
        tickTimer?.invalidate(); tickTimer = nil
        holdBackground(false)
        rideEpoch += 1
        lastTickMs = -1
        recordingError = nil
        pause = .none
        active = nil; latestPoint = nil; liveTrend = []
        let (held, libraryStop) = queue.sync { () -> (RideHold?, Int64) in
            queueError = nil; lastLink = nil
            return (library?.hold, library?.lastStopWallMs ?? -1)
        }
        // RideStore.lastStopWallMs: only a kept ride's stop (a discarded one, held for Undo, leaves it as it was, so
        // nothing reads it as a saved ride), and at the ride's own end: an automatic end that ran while Volt was
        // suspended saved the ride at its deadline, which Home's hand-off measures from (#766 r2 F02).
        // A simulated ride hands nothing to Home either: Just back never shows it, so no saved hand-off holds the card
        // for it (#1028 r2).
        if let outcome { lastStopKept = !outcome.discarded && !RideStore.simulated(outcome.summary?.scooterId) }
        if outcome != nil, lastStopKept {
            lastStopWallMs = libraryStop >= 0 ? libraryStop : wallClock()
            // The hand-off's window ends: Home picks its slower clock again (#766 r2 F03).
            // A nonsense clock (wall time far from the stop, either way) gets no timer: the age must be a sane count of
            // milliseconds inside the window (#776 r1 F01; RideRecorder.finishStaleRecovery's care).
            let (age, overflow) = wallClock().subtractingReportingOverflow(lastStopWallMs)
            if !overflow, age >= 0, age < HomeMoment.handoffMs {
                clock.after(HomeMoment.handoffMs - age + 50) { [weak self] in self?.objectWillChange.send() }
            }
        }
        rangeGeneration += 1
        // stopPhoneRecording, then discardPhoneRide for a ride too short to keep: its phone files join it for Undo.
        phone?.rideStopped(discarded: outcome?.discarded == true ? outcome?.rideId : discardedPhone,
                           hold: { id, files in held?.add(id, files: files) ?? false })
        if let outcome {
            // Counted kept or not: a riding mode open for it closes either way (ScooterService.stopRide's autoEnds.stopped).
            if outcome.endedByItself { autoEnds += 1 }
            // Saved: the ride waits for its automatic copy (a discarded one only after Undo); a simulated ride never gets
            // one (#1028 r2: it never leaves the phone).
            if !outcome.discarded, !RideStore.simulated(outcome.summary?.scooterId) { autoExport.queue(outcome.rideId); autoExport.start() }
            if outcome.discarded { undoOffer = UndoOffer(rideId: outcome.rideId, offeredMs: clock.nowMs, onScreen: facts().visible) }
            // Parked, went quiet or no motion: "Ride saved automatically" (a charge's end says nothing).
            else if !outcome.reason.isEmpty, outcome.reason != RideStore.stopCharging { say(L.rideSavedAuto) }
        }
        if let outcome, !outcome.reason.isEmpty { onAutoEnded?(outcome) }
        onStopped?(outcome)
        onRecordingChanged?()
        loadRecent()
    }

    /// The app is going away mid-ride (ScooterService.onDestroy): a "Service ended" gap; the next launch recovers it.
    func serviceEnded() {
        let now = clock.nowMs, wall = wallClock()
        queue.sync { recorder?.serviceEnded(wallMs: wall, monoMs: now) }
        phone?.flush()
    }

    // MARK: recent rides

    /// Reads the rides off the main thread: each journal on its own queue turn (a saved summary, else a replay), with
    /// the count published; then the list from memory. A load already running takes this one with it (one more pass).
    /// The rows already shown stay until the new list arrives, so a warm open never flashes the placeholder.
    func loadRecent() {
        guard storageReady else { return }
        if loading { reloadAfter = true; return }
        loading = true
        loadGeneration += 1
        let generation = loadGeneration
        loadStartedMs = clock.nowMs
        loadProgress = LoadProgress(read: 0, total: 0)
        queue.async { [self] in
            guard let library else { return }
            let ids: [String]
            do { ids = try library.journalIds() } catch { finishLoad(generation, nil); return }
            DispatchQueue.main.async { [self] in if generation == loadGeneration { loadProgress = LoadProgress(read: 0, total: ids.count) } }
            readNext(ids, 0, generation)
        }
    }

    private func readNext(_ ids: [String], _ index: Int, _ generation: Int) {
        guard index < ids.count else {
            let listing = try? library?.listing()
            finishLoad(generation, listing)
            return
        }
        queue.async { [self] in
            beforeEachRead?()
            _ = try? library?.get(ids[index])
            let read = index + 1, total = ids.count
            DispatchQueue.main.async { [self] in
                if generation == loadGeneration, read > loadProgress.read { loadProgress = LoadProgress(read: read, total: total) }
            }
            readNext(ids, index + 1, generation)
        }
    }

    private func finishLoad(_ generation: Int, _ listing: RideLibrary.Listing?) {
        DispatchQueue.main.async { [self] in
            guard generation == loadGeneration else { return }
            loading = false
            loadStartedMs = -1
            // RideStore.list throws for a journal it can't read, and RidesScreen then says "Could not read saved rides".
            if let listing, listing.unreadable.isEmpty {
                rides = listing.rides.filter { !$0.active }
                history = .loaded
                measureStorage()
            } else {
                history = .unreadable
            }
            if reloadAfter { reloadAfter = false; loadRecent() }
        }
    }

    /// The four periods' totals over the saved rides (RideTotalsView.update).
    func totals(now: Date = Date()) -> [RideTotals.Period] {
        let first = RideTotals.firstDayOfWeek(fw: Locale.current.firstDayOfWeek.isoCode, fallback: Calendar.current.firstWeekday)
        return RideTotals.of(RideTotals.saved(rides), now: Int64(now.timeIntervalSince1970 * 1000), zone: .current, firstDayOfWeek: first)
    }

    // MARK: helpers

    private var autoStopOn: Bool { settingBool(PrefsRegistry.App.rideAutoStop) }

    private func settingBool(_ pref: Pref<Bool>) -> Bool {
        Prefs(UserDefaultsPrefStorage(settings)).get(pref) ?? pref.defaultValue ?? false
    }

    /// RidesScreen.defaultRideName: date, time and the fresh drive mode, in Volt's clock choice.
    private func defaultName(_ f: Facts) -> String {
        let phone24 = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("H") ?? false
        let use24 = RideNames.is24Hour(timeFormat: settings.string(forKey: RideNames.timeFormatKey), phone24Hour: phone24)
        return RideNames.defaultName(wallMs: wallClock(), zone: timeZone(), locale: RideController.nameLocale, use24Hour: use24,
                                     mode: f.mode.isEmpty ? nil : f.mode)
    }

    /// The locale a new ride's name is dated in (DisplayTime.rideName's Fmt.locale(Locale.getDefault())), as RideFormat
    /// dates rides: en_US_POSIX while Volt is English (never the phone's language beside an English list, #1036 r2 F02),
    /// else the shown language's display locale. The name is saved, so a wrong language would stay in it (r1 F02).
    static var nameLocale: Locale { Fmt.legacy ? Locale(identifier: "en_US_POSIX") : AppSettingsState.displayLocale }

    /// A message for a moment from elsewhere in the app (a refused scooter change).
    func notify(_ text: String) { say(text) }
    /// The same, for Android's long toast (3.5 s).
    func notifyLong(_ text: String) { say(text, long: true) }
    /// Takes down `text` if it is the message up now (a progress line whose answer has come).
    func withdrawMessage(_ text: String) { if message?.text == text { message = nil } }
    /// The count of messages said so far (each message's serial): one said after a look at it is newer.
    var lastMessageSerial: Int { messageSerial }

    private func say(_ text: String, long: Bool = false) {
        messageSerial += 1
        let m = Message(text: text, long: long, serial: messageSerial)
        message = m
        DispatchQueue.main.asyncAfter(deadline: .now() + (long ? 3.5 : 2)) { [weak self] in
            if self?.message == m { self?.message = nil }
        }
    }

    static func wallMs() -> Int64 { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
}

/// ShortRideUndoGuard (Android): the short-ride bar's Undo ignores taps for 500 ms after the bar appears (owner, Dec 10
/// 2026: it slides in under a finger that may already be tapping), and each Undo leaves a note in the hold trace, times
/// and outcome only. ShortRideUndoGuardTest pins the same notes.
enum ShortRideUndoGuard {
    static let guardMs: Int64 = 500
    /// A bar shown again late in its time still shows this long after its fresh guard (#1080 F02).
    static let afterGuardMs: Int64 = 1_500
    /// Whether a tap sinceShownMs after the bar appeared counts: from guardMs on.
    static func accepts(_ sinceShownMs: Int64) -> Bool { sinceShownMs >= guardMs }
    /// An assistive Undo (VoiceOver, Switch Control; TalkBack on Android) always counts: it needs the button focused
    /// first, so it is never the stray tap (#1080 F01). Touch and keys keep the guard.
    static func accepts(_ sinceShownMs: Int64, assistive: Bool) -> Bool { assistive || accepts(sinceShownMs) }
    /// When a bar appearing at shownMs goes, the bar's time ending at endMs: endMs, or afterGuardMs after a late bar's
    /// fresh guard; a bar appearing at or after endMs gets nothing more (#1080 F02).
    static func expiry(endMs: Int64, shownMs: Int64) -> Int64 {
        shownMs >= endMs ? endMs : max(endMs, shownMs + guardMs + afterGuardMs)
    }
    enum Outcome: String { case ignored, restored, missing }
    /// "undo.bar.inside|outside|assist <wall ms> <ms since the bar appeared> <outcome>" (the bar's Undo only, as Android).
    static func note(wallMs: Int64, sinceShownMs: Int64, assistive: Bool = false, outcome: Outcome) -> String {
        [assistive ? "undo.bar.assist" : accepts(sinceShownMs) ? "undo.bar.outside" : "undo.bar.inside", String(wallMs), String(sinceShownMs),
         outcome.rawValue].joined(separator: " ")
    }
}

private extension Locale.Weekday {
    var isoCode: String {
        switch self {
        case .sunday: return "sun"; case .monday: return "mon"; case .tuesday: return "tue"; case .wednesday: return "wed"
        case .thursday: return "thu"; case .friday: return "fri"; case .saturday: return "sat"
        @unknown default: return "mon"
        }
    }
}
