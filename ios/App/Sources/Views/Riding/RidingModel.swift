// Riding mode's view model: RidingScreen.java's refresh() over #720's VoltKit types. It asks the session, the layout and
// the rules what to show and publishes one snapshot (RidingSnapshot) the views draw; it derives nothing itself. It
// refreshes as Android's body does, at most once a second (MainActivity.BODY_REFRESH_MS) on its own scheduler, plus a
// look at the moment a pending hide of the stopped controls is due; nothing runs once it is closed.
//
// The only actions here: the record disc (RideController.start/stop, Home's path and rules), the moon (this screen's
// look), the brightness slider (this screen's look) and leaving. Nothing here holds the session's writer.

import Combine
import Foundation
import VoltKit

/// Riding mode's brightness settings in Android's app_settings keys (RidingBrightness.Store).
final class RidingBrightnessDefaults: RidingBrightnessStore {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults) { self.defaults = defaults }
    func getString(_ key: String, _ fallback: String?) -> String? { defaults.string(forKey: key) ?? fallback }
    func getFloat(_ key: String, _ fallback: Float) -> Float { defaults.object(forKey: key) == nil ? fallback : defaults.float(forKey: key) }
    func contains(_ key: String) -> Bool { defaults.object(forKey: key) != nil }
    func putString(_ key: String, _ value: String) { defaults.set(value, forKey: key) }
    func putFloat(_ key: String, _ value: Float) { defaults.set(value, forKey: key) }
    func remove(_ key: String) { defaults.removeObject(forKey: key) }
}

/// Everything the riding views draw at one refresh.
struct RidingSnapshot: Equatable {
    var frame = RidingLayout.FOCUS
    var simulating = false
    /// The status pill: its rungs (widest first, the narrow-label ladder), dot and text tones, and what it says.
    var statusRungs: [String] = []
    var statusSpoken = ""
    var pillLook: RecordingPill.Look = .STATUS
    var connectedTone = true
    var pulses = false
    var warning: String?
    /// The warning code's reading is stale: its chip dims to 60 % (RidingScreen.showStatus).
    var warningStale = false
    /// The readings by content id.
    var readings: [String: RidingShown] = [:]
    /// Focus's spots and the other frames' spots, as the layout gives them.
    var spots: [String: String] = [:]
    var chipsOn = false, powerBarOn = true
    /// The big speed's "last 18.4 mph" line under a gone speed.
    var speedLast: String?
    /// The power readout and its bar.
    var power = RidingShown()
    /// The readout's caption ladder (fit: the full caption while it fits, else the brief one). Inferred power's three:
    /// "direction unknown", the short unconfirmed cue, then the plain brief caption with the size alone (powerPlain).
    var powerCaptions: [String] = []
    /// Inferred power (RidingPowerCue.applies): the ladder above is RidingPowerCue's FULL, CUE and NONE rungs.
    var powerInferred = false
    /// The readout at the NONE rung: the size alone, claiming no direction (RidingPowerCue.shownWatts).
    var powerPlain = RidingShown()
    var barWatts: Double?
    /// The bar's direction: green only for regen the scooter confirmed, muted where the direction isn't known.
    var barDirection: RidingValues.Direction = .UNKNOWN
    var scaleDrawW = 1000.0, scaleRegenW = 500.0
    /// The bar's peak-draw tick (this ride's highest draw), and the reading it glides to: shownPowerReading's time (nil
    /// for none) and interval (PowerBar.set).
    var barPeakW = 0.0
    var barSampleMs: Int64?
    var barIntervalMs: Int64 = 1000
    /// Halo's ring and Trace's chart.
    var ringTop = 20.0
    var ringShare: Float = 0
    /// What the ring glides to (Ring.show): whether it has a reading, its sample's time and interval, and power followed
    /// with its sign (regen as a negative share).
    var ringPresent = false
    var ringSampleMs: Int64?
    var ringIntervalMs: Int64 = 1000
    var ringFollows = false, ringRegen = false
    /// This ride's average speed on the ring (its dot); -1 for none.
    var ringAverageShare: Float = -1
    /// The ring's caption: the last speed when the speed is gone, else this ride's max (Ring.show).
    var ringCaption: String?
    /// The ring's caption as heard (a bare percentage says what it is), and the ring's colour.
    var ringCaptionSpoken: String?
    /// The caption dimmed (Ring.show's dimCaption): the battery's sample stale, or the speed ring with no live speed.
    var ringCaptionDim = false
    var ringTone: RidingShown.Tone = .text
    var ringMaxShare: Float = -1
    var speedTrace: [RidingValues.TracePoint] = []
    var powerTrace: [RidingValues.TracePoint] = []
    var nowMs: Int64 = 0
    /// The stopped controls (tune disc, Lock, Record) and the record disc's state.
    var stoppedShown = false
    var recording = false
    var recordEnabled = false
    var recordSpoken = ""
    /// Night vision now, and the moon's words.
    var night = false
    var nightSpoken = ""
    /// Night vision's amount on screen: 0 normal, 1 night vision, between while it fades (NightFade.FADE_MS).
    var nightAmount: Float = 0
    /// The burn-in drift (points) and the chrome's alpha.
    var driftX: Float = 0, driftY: Float = 0
    var chromeAlpha: Float = 1
    /// The battery alert banner (RidingAlertBanner), and whether the link is ready (it sits over the top bar only then).
    var alert: RidingAlertLook?
    var ready = false
    /// The brightness slider: shown, and its notch.
    var sliderShown = false
    var notch = -1
    /// Range at this pace's "?" has been opened once (RangeLearning.SEEN_KEY): its rings stop for good.
    var learningSeen = false
}

final class RidingModel: ObservableObject {
    @Published private(set) var snapshot = RidingSnapshot()
    /// A short message (a refused start, Android's toast).
    @Published private(set) var message: String?
    @Published private(set) var closed = false
    /// Range at this pace's still-learning sheet (RangeLearning), apart from the tune menu: a rebuild never reopens it.
    @Published var learningSheet: LearningSheet? { didSet { sheetsChanged() } }

    /// The still-learning sheet's content, worked out when it opens (RidingScreen.learningTap).
    struct LearningSheet: Identifiable, Equatable {
        let id = UUID()
        let why: RangeLearning.Why
        let title: String
        let lines: [String]
    }

    let session: RidingSession
    let config: RidingConfig
    private(set) var layout: RidingLayout
    let clock: SessionScheduler
    let settings: UserDefaults
    private(set) weak var app: AppModel?
    let phone: RidingPhone
    /// Riding mode's brightness, made again when its mode changes (Android rebuilds the screen after the menu).
    private(set) var brightness: RidingBrightness
    private var brightnessMode: String
    let picker = RidingFrames.PickerSheet()
    private let wall: () -> Int64
    private let zone: () -> TimeZone
    private var token = 0
    private var hideToken = 0
    /// Faster live readings (RidingScreen's fast look): the page refreshes once a second, slower than the extra reads, so
    /// while they run this looks every fastLookMs and refreshes as soon as a newer faster speed is there. It looks only
    /// with Volt in front and while the latest faster speed is fresh (RidingValues.watchFastSpeed); a pause stops it.
    static let fastLookMs: Int64 = 100
    private var fastShownMs: Int64 = -1, fastPowerShownMs: Int64 = -1
    private var fastLooking = false, fastLookToken = 0
    /// Volt in front (Android's host.resumed()).
    private var resumed = true
    private var override: NightSchedule.Override?
    private var nightState = NightSchedule.state(mode: NightSchedule.OFF, schedule: nil, startMin: 0, endMin: 0, place: nil, zone: .current, nowMs: 0)
    private var fastestKmh = 0.0
    private var wasRecording = false
    private var recordingId: String?
    private var savedWallMs: Int64?
    private var generationStart: (Int, Int64)?
    /// The chips' fits, latched by row, width and text size until the layout changes or riding mode is left.
    private var chipFits: [String: RidingChipFit] = [:]
    /// Tests: how many fits were worked out (a latched fit is never worked out again).
    private(set) var chipFitsMade = 0
    /// Focus's choice of the unit line or rows for its chips (RidingChipPlace.Latch), held per size and units until the
    /// layout changes, as Android rebuilds the head after the menu (#1046 r1 F02), or riding mode is left.
    private(set) var unitLineLatch = RidingChipPlace.Latch()
    /// The rider's units ("mi" or "km": RidingScreen.units()).
    var riderUnits: String { UnitPreferences.units(settings) }

    /// The big number's widest values for Focus's unit line (RidingFocusUnitLine.samples), in the rider's units.
    func unitLineSamples(_ content: String?) -> [RidingShown] {
        RidingFocusUnitLine.samples(content, units: riderUnits, tenths: layout.on(RidingLayout.TENTHS),
                                    temperatureUnit: UnitPreferences.temperature(settings))
    }

    /// The highlight's growth (Cell.grows with NumberView.growWith(widest(content))): for a reading whose widest values are
    /// known (RidingHighlightSize.grows: the clock, ride and recording time, battery and the speeds), those values in the
    /// rider's units and clock, the dash left out, up to the big number's largest size `cap`; nil for any other.
    func highlightGrow(_ content: String?, cap: CGFloat) -> RidingGrow? {
        guard let content, RidingHighlightSize.grows(content) else { return nil }
        let samples: [RidingShown]
        switch content {
        case RidingLayout.CLOCK, RidingLayout.RIDE_TIME, RidingLayout.RECORDING_TIME:
            // Words: the clock at 10:58:58 and 22:58:58 as it shows (seconds or not), the stopwatch at 10:58:58.
            samples = chipSamples(content).map { text -> RidingShown in
                var s = RidingShown()
                s.main = text
                return s
            }
        default:
            samples = unitLineSamples(content)
        }
        let widest = samples.filter { !$0.main.isEmpty && $0.main != RidingShownFormat.noValue }
        return widest.isEmpty ? nil : RidingGrow(samples: widest, cap: cap)
    }

    /// A chip's widest values for its content (RidingScreen.samples with chip: true), in the rider's units, temperature
    /// unit, clock and this scooter's drive modes.
    // MARK: Lock (MainActivity.pumpLockQueue for riding mode's stopped-only tap)

    /// Home's lock queue, for riding mode's own taps: a tap while still rolling waits for a complete stop up to
    /// LockTapQueue.holdMs, then goes out once through ScooterConnection.lock (the same gated path and readback as
    /// Home's lock bar) or is put back with the moving words. Dropped with riding mode: nothing goes out after leaving.
    let lockQueue = LockTapQueue()
    /// The last lock tap's refusal or failure, in Home's words, until the next tap. It shows as Volt's floating message at
    /// the foot (refuse: Android's toast), never inside the stopped controls.
    @Published private(set) var lockNote: String?

    private func lockConfirmed() -> Bool? {
        switch app?.connection?.controls.lock.state {
        case .locked?: return true
        case .unlocked?: return false
        default: return nil
        }
    }

    /// The rider's tap on the stopped controls' Lock: toward `locked`. While Home's queue holds a tap (riding mode's own
    /// holding none, nothing in flight), the bar shows Home's tap waiting (RidingLock.bar), and this tap takes it back
    /// through Home's own second tap (ScooterConnection.homeLockTap), as Android's one queue does: nothing is sent
    /// (#1066 F05).
    func lockTap(_ locked: Bool) {
        guard !closed else { return }
        lockNote = nil
        if !lockQueue.waiting, let c = app?.connection, c.homeLockQueue.waiting, !c.controls.lock.pending {
            c.homeLockTap(locked)
            objectWillChange.send()
            return
        }
        guard lockQueue.request(confirmed: lockConfirmed(), target: locked, now: clock.nowMs, stoppedOnly: true) else { return }
        objectWillChange.send()
        pumpLock()
    }

    /// Riding mode's haptics (VoltHaptics, main-actor): played at once on the main thread, else queued there.
    static func haptic(_ play: @escaping @MainActor () -> Void) {
        if Thread.isMainThread { MainActor.assumeIsolated { play() } } else { Task { @MainActor in play() } }
    }

    /// A stopped Lock tap refused or put back: its words as Volt's floating message, for Android's long toast's 3.5 s
    /// (toast(lockQueue.takeFailureMessage()): over riding mode, the row under it unmoved), and Android's reject buzz
    /// (Haptics.reject).
    private func refuse(_ words: String?) {
        lockNote = words
        if let words, !words.isEmpty { float(words) }
        RidingModel.haptic { VoltHaptics.reject() }
    }

    /// A note Home's lock bar gets while riding mode shows it (a refusal at send, a doubt after the readback). Android's
    /// riding lock is the switch alone and toasts it (pumpLockQueue's toast(ble.displayMessage())): it floats at the foot.
    /// The words a refusal has just floated aren't floated twice, and nothing shows once riding mode has closed.
    func lockBarNote(_ note: String?) {
        guard !closed, let note, !note.isEmpty, note != lockNote else { return }
        float(note)
    }

    // MARK: The floating Lock words and riding mode's sheets (#1056 r1 F02)

    /// Whether one of riding mode's sheets is up (the tune menu's editor with its own sheets, or Range at this pace's
    /// still-learning sheet): Volt's floating message is drawn under them.
    var sheetUp: Bool { picker.isOpen || learningSheet != nil }
    /// Words that arrived under a sheet (or were showing when one opened), shown when the last sheet closes. Android's
    /// toast floats over its dialogs; here a sheet would hide the message for its whole 3.5 s, so it waits instead.
    private(set) var heldWords: String?
    /// The app's message count when the words were held (RideController.lastMessageSerial): a message said after it is
    /// newer than the held words, and they never replace it (RB4 (d): a refusal held under the tune menu would otherwise
    /// take the place of "Paused: storage full" said meanwhile).
    private var heldAfter = 0
    /// The serial of the message this model floated, so a sheet opening takes down only riding mode's own words.
    private var floatedSerial: Int?

    /// Lock's words as Volt's floating message, for Android's long toast's 3.5 s, or held while a sheet is up.
    private func float(_ words: String) {
        guard !closed else { return }
        if sheetUp { hold(words); return }
        heldWords = nil
        app?.rides.notifyLong(words)
        floatedSerial = app?.rides.message?.serial
    }

    private func hold(_ words: String) {
        heldWords = words
        heldAfter = app?.rides.lastMessageSerial ?? 0
    }

    /// A sheet opened or closed: words showing go under the opened sheet's hold; held words show once none is up, unless
    /// a newer message is showing by then.
    func sheetsChanged() {
        guard !closed else { heldWords = nil; return }
        if sheetUp {
            if let m = app?.rides.message, m.serial == floatedSerial {
                hold(m.text)
                floatedSerial = nil
                app?.rides.withdrawMessage(m.text)
            }
        } else if let words = heldWords {
            // A newer message showing now (said while the sheet was up): the held words are older, and go.
            if let shown = app?.rides.message, shown.serial > heldAfter { heldWords = nil; return }
            float(words)
        }
    }

    /// One look at a waiting tap: each refresh, and at once after a tap.
    private func pumpLock() {
        guard !closed, lockQueue.waiting, let app, let c = app.connection else { return }
        defer { if !lockQueue.waiting { objectWillChange.send() } }
        let now = clock.nowMs
        let ready = c.phase == .ready
        let moving = CapabilityResolver.text(.moving)
        let s = c.session
        let still = lockStill(s, now: now)
        if ready {
            if lockQueue.stoppedGateClosed(stopped: snapshot.stoppedShown, moving) == .revert { refuse(lockQueue.takeFailure()); return }
            switch lockQueue.untilStill(now: now, still: still, moving) {
            case .hold: return
            case .revert: refuse(lockQueue.takeFailure()); return
            default: break
            }
        }
        let bar = c.controls.lock
        // The gate every write passes, judged as if the scooter were idle (BleController.decisionOnceIdle): behind another
        // setting's write the tap waits for it; a real refusal behind it is given at once (MainActivity.pumpLockQueue).
        let gate = lockGate(s)
        if gate.gate == .refuse && gate.otherWrite && lockQueue.reject(gate.why) == .revert { refuse(lockQueue.takeFailure()); return }
        // Behind range following's write (iPhone only, #878 r1): the tap waits for that write's end, its change timeout at
        // the latest, on this clock.
        let holdUntil = s?.automaticWriteEndsMs.map { $0 - c.nowMs + now }
        switch lockQueue.step(now: now, ready: ready, confirmed: lockConfirmed(), lockPending: bar.pending, gate: gate.gate, holdUntil: holdUntil) {
        case .send:
            let target = lockQueue.requestedTarget ?? false
            lockQueue.sending(true)
            lockQueue.sent()
            let request = c.lock(target)
            switch request {
            case .refused(_, let words), .invalid(let words): lockQueue.sending(false); lockQueue.refused(); refuse(words); return
            default: break
            }
            // A riding-mode tap stays held to the complete stop until its frame goes out: a read in flight can leave it
            // queued past this point (MainActivity.pumpLockQueue's holdUnsent).
            if lockQueue.stoppedOnly {
                // Only while riding mode is open (#1046 r1 F04): the exit's fade keeps this model drawn for 220 ms, but a tap
                // the rider left behind by leaving never goes out, as on main, where the left model was already gone.
                s?.holdUnsent("lock", condition: { [weak self, weak s] in
                    guard let self, !self.closed else { return false }
                    return self.lockStill(s, now: self.clock.nowMs)
                }, closed: { [weak self] in self?.stoppedLockCancelled() })
            }
            lockQueue.sending(false)
        case .revert:
            refuse(lockQueue.takeFailure())
        default:
            break
        }
    }

    /// Riding mode's complete stop (its still gate): the scooter's own stationary flag and the live speed.
    private func lockStill(_ s: Session?, now: Int64) -> Bool {
        RidingFrames.still(stationary: s?.stationary ?? false, liveKmh: gateKmh(s, now: now))
    }

    /// The speed the stillness gates judge (RidingScreen.gateKmh): the push's, or a fresh faster speed above it, and the
    /// 0x71 answers' moving evidence (RidingValues.gateKmh: it only ever adds moving).
    private func gateKmh(_ s: Session?, now: Int64) -> Double? {
        guard let s else { return nil }
        return RidingValues.gateKmh(liveKmh(s, now: now), s.fastSpeedKmh(), s.fastSpeedMs(), s.fastMovingKmh(), s.fastMovingMs(), now)
    }

    private func lookAtFastSpeed() {
        fastLooking = false
        guard !closed, let s = app?.connection?.session else { return }
        // The faster power (FastPowerReads) lands between the faster speeds: a newer one of either refreshes.
        let at = s.fastSpeedMs(), powerAt = s.fastPowerMs()
        if at < 0 && powerAt < 0 { return }
        if at != fastShownMs || powerAt != fastPowerShownMs { refresh() }
        else if RidingValues.watchFastSpeed(resumed, Swift.max(at, powerAt), clock.nowMs) { lookForFastSpeed() }
    }
    private func stopFastLook() { fastLookToken += 1; fastLooking = false }
    private func lookForFastSpeed() {
        if fastLooking || closed { return }
        fastLooking = true
        let mine = fastLookToken
        clock.after(RidingModel.fastLookMs) { [weak self] in
            guard let self, self.fastLookToken == mine else { return }
            self.lookAtFastSpeed()
        }
    }

    /// A stopped-only tap whose frame hadn't left the phone when the scooter started moving: nothing went out, the bar
    /// goes back with the moving words (MainActivity.stoppedLockCancelled).
    private func stoppedLockCancelled() {
        // Riding mode already left: nothing went out and nothing is said or buzzed here (main's left model was gone).
        guard !closed else { return }
        lockQueue.refused()
        refuse(CapabilityResolver.text(.moving))
        objectWillChange.send()
    }

    /// The lock's gate once the scooter is idle, for the direction asked (BleController.decisionOnceIdle admits the
    /// value: an unlock passes where a lock would be refused), and whether another setting's write is in flight
    /// (pumpLockQueue's gate). `target` nil: the waiting tap's direction (an unlock without one, as Java's TRUE.equals).
    func lockGate(_ s: Session?, target: Bool? = nil) -> (gate: LockTapQueue.Gate, otherWrite: Bool, why: String?) {
        guard let s else { return (.wait, false, nil) }
        var idle = s.runtime(for: "lock")
        idle.busy = false
        let locking = target ?? lockQueue.requestedTarget ?? false
        let d = CapabilityResolver.admit("lock", locking ? 1 : 0, s.descriptor, s.status, idle)
        let pending: String? = s.pendingChange?.request.feature
        let otherWrite = pending != nil && pending != "lock"
        return (LockTapQueue.gate(availableOnceIdle: d.available, reasonOnceIdle: d.reason, switchedOff: d.switchedOff, otherWritePending: otherWrite),
                otherWrite, d.reasonText)
    }

    private func driveModeProduct() -> Int {
        app?.connection?.session.map { ModelRegistry.driveModeLabelProduct($0.descriptor) } ?? 0
    }

    func chipSamples(_ content: String) -> [String] {
        let product = driveModeProduct()
        let clocks = RidingHighlightSize.CLOCK_SAMPLES.map { hms -> String in
            var day = Calendar(identifier: .gregorian)
            day.timeZone = zone()
            let start = day.startOfDay(for: Date(timeIntervalSince1970: Double(wall()) / 1000))
            let at = start.addingTimeInterval(Double(hms[0] * 3600 + hms[1] * 60 + hms[2]))
            let ms = Int64(at.timeIntervalSince1970 * 1000)
            return clockSeconds ? clockSecondsText(ms) : clockText(ms)
        }
        return RidingChipSamples.samples(content, units: UnitPreferences.units(settings), tenths: layout.on(RidingLayout.TENTHS),
                                         temperatureUnit: UnitPreferences.temperature(settings), driveModeProduct: product, clocks: clocks)
    }

    func chipFit(key view: String, _ make: () -> RidingChipFit) -> RidingChipFit {
        // What the samples depend on is in the key too: clock seconds, the 12 or 24 hour clock and the scooter's
        // drive-mode labels.
        let key = view + "|" + (clockSeconds ? "s" : "m") + (use24Hour ? "24" : "12") + "|" + String(driveModeProduct())
        if let kept = chipFits[key] { return kept }
        let fit = make()
        chipFitsMade += 1
        chipFits[key] = fit
        return fit
    }
    /// Tests: every refresh, in order (the scripted clock's times).
    var onRefresh: ((Int64) -> Void)?
    /// Called when riding mode must leave by itself (the link lost for too long on return, an automatic end).
    var onLeave: (() -> Void)?

    static let refreshMs: Int64 = 1000

    init(app: AppModel, clock: SessionScheduler, settings: UserDefaults, phone: RidingPhone, resume: RidingSession.Resume? = nil,
         wall: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }, zone: @escaping () -> TimeZone = { TimeZone.current },
         linkLog: RidingLink.Log = RidingLink.Log(process: Int64(ProcessInfo.processInfo.processIdentifier))) {
        self.app = app
        self.linkLog = linkLog
        self.clock = clock
        self.settings = settings
        self.phone = phone
        self.wall = wall
        self.zone = zone
        let profile = app.connection?.scooterID?.uuidString ?? app.activeScooter?.id.uuidString ?? "simulation"
        let storage = UserDefaultsPrefStorage(settings)
        config = RidingConfig(storage, profileId: profile)
        layout = config.layout()
        session = RidingSession(profileId: profile, scale: config.powerScale(), nowMs: clock.nowMs, resume: resume, autoEndsNow: app.rides.autoEnds)
        // Range at this pace's starting point (MainActivity.openRidingSession): a synthetic battery model on the
        // simulation (never saved), the learned estimate from this scooter's rides otherwise; a late answer for another
        // scooter or a closed session is dropped (RidingSession.requestPrior).
        #if DEBUG
        let renderLearning = RidingModel.renderLearning
        #else
        let renderLearning: RangeLearning.Progress? = nil
        #endif
        if let renderLearning {
            // Renders only (-VoltRidingLearning): the simulation as a scooter Volt is still learning.
            session.noteLearned(progress: renderLearning, activeProfile: { profile })
            session.setPrior(nil)
        } else if app.connection?.isSimulated == true && app.connection?.phase != .closed {
            session.setPrior(LiveRangeEstimator.Prior.synthetic(whPerKm: 18, fullWh: 1000, lowestSeen: nil))
        } else {
            let rides = app.rides
            let active: () -> String? = { [weak app] in app?.connection?.scooterID?.uuidString ?? app?.activeScooter?.id.uuidString ?? "simulation" }
            let session = self.session
            // The learned counts land with the prior, under the same rule, for Range at this pace's "?" (RangeLearning).
            session.requestPrior({ answer in
                rides.learnedRangeEstimate(profile: profile) { result in
                    session.noteLearned(result, activeProfile: active)
                    answer(LiveRangeEstimator.Prior.of(result))
                }
            }, activeProfile: active)
        }
        // An iPhone has no ambient-light reading: a saved "auto" acts as the phone's own and stays saved.
        let level = LevelBox()
        brightness = RidingBrightness(store: RidingBrightnessDefaults(settings), window: { level.value = $0 }, lightSensor: false)
        brightnessMode = RidingModel.storedBrightnessMode(settings)
        levelBox = level
        // RidingLink judges a return by every rise and fall of the link while away, not only those a refresh saw.
        appWatch = app.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.observeLink() } }
        watchHomeLockNote()
        // Night's ride area, read each time riding mode opens once the rider agreed (RidingNight's constructor).
        if RidingNightArea.usesRideArea(settings) {
            RidingNightArea.readRideArea(app.rides.phoneDirectory) { [weak self] in self?.refresh() }
        }
    }

    private var appWatch: AnyCancellable?
    /// Home's queue's note (a Home tap still held when riding mode opened, put back meanwhile), watched for riding mode's
    /// whole life, not only while its lock is drawn (that waits for the first motion report; #1066 F04): it floats at
    /// the foot, as the bar's own notes do. Floated after the change lands, as a view's onChange would, so the words a
    /// refusal has just floated aren't floated again (lockBarNote).
    private var homeNoteWatch: AnyCancellable?
    private weak var homeNoteSource: ScooterConnection?

    /// Watches the app's current connection's Home lock note (again after the connection is replaced).
    private func watchHomeLockNote() {
        guard !closed, let c = app?.connection else { homeNoteWatch = nil; homeNoteSource = nil; return }
        guard c !== homeNoteSource else { return }
        homeNoteSource = c
        homeNoteWatch = c.$homeLockNote.removeDuplicates().dropFirst().sink { [weak self] note in
            DispatchQueue.main.async { self?.lockBarNote(note) }
        }
    }

    /// A recording that ended by itself since riding mode opened closes it, as Volt's own decision with no auto-open
    /// hold (MainActivity.dropAutoEndedRiding): the phone's brightness and auto-lock come back with it.
    private func autoEndedLeave() -> Bool {
        guard !closed, let app, session.autoEnded(app.rides.autoEnds) else { return false }
        onLeave?()
        return true
    }

    private func observeLink() {
        guard !closed, let app else { return }
        if autoEndedLeave() { return }
        let c = app.connection
        let up = c.map { AppModel.linkUp($0.phase) } ?? false
        linkLog.observe(connected: up, ownPause: c?.pausedInBackground == true)
        watchHomeLockNote()
        session.observeLink(connected: up)
        // A waiting lock tap looks again at every change of the connection, so a readback that settles it clears the
        // waiting look at once, not at the next refresh.
        if lockQueue.waiting { pumpLock() }
    }

    private var wantAwake = true, wantHold = true
    private final class LevelBox { var value: Float = RidingBrightness.PHONE_LEVEL }
    private let levelBox: LevelBox
    private func windowLevel() -> Float { levelBox.value }

    static func storedBrightnessMode(_ settings: UserDefaults) -> String {
        RidingBrightness.mode(settings.string(forKey: RidingBrightness.MODE_KEY), lightSensor: false)
    }

    /// A brightness mode changed in the tune menu or on the settings page applies at the next look, not only after
    /// riding mode is reopened (Android's applyAfterMenu rebuilds the screen with it).
    private func followBrightnessMode(_ now: Int64) {
        let stored = RidingModel.storedBrightnessMode(settings)
        guard stored != brightnessMode else { return }
        brightnessMode = stored
        brightness.stop()
        let level = levelBox
        brightness = RidingBrightness(store: RidingBrightnessDefaults(settings), window: { level.value = $0 }, lightSensor: false)
        brightness.start(now)
    }

    // MARK: life

    /// Riding mode is on screen: the phone's changes start and the refreshes run. `inFront`: whether Volt is in front
    /// now, given to the phone before it enters, so an open while Volt is away changes nothing until it's back (never a
    /// brightness or keep-awake set and put back in the same turn).
    func start(inFront: Bool = true) {
        guard !closed else { return }
        resumed = inFront
        phone.setForeground(inFront)
        phone.enter()
        brightness.start(clock.nowMs)
        refresh()
        schedule()
        // A note Home's lock bar already shows (a Home-started change that failed or wasn't confirmed, or a Home tap its queue
        // put back): riding mode's switch has no line for it, so it floats as it would have had it come with riding mode up
        // (RB4 (e); Home's queue's note first, as Home shows it: #1063 F4). Never over a message said after the note
        // appeared, which is newer (#1063 F3).
        if let note = app?.connection?.homeShownLockNote, !RidingModel.newerShowing(app?.rides.message?.serial, than: note.saidAt) {
            lockBarNote(note.words)
        }
    }

    /// Whether the message showing (its serial) was said after a moment (the message count then).
    static func newerShowing(_ shown: Int?, than saidAt: Int) -> Bool { shown.map { $0 > saidAt } ?? false }

    private func schedule() {
        token += 1
        let mine = token
        clock.after(RidingModel.refreshMs) { [weak self] in
            guard let self, !self.closed, self.token == mine else { return }
            self.refresh()
            self.schedule()
        }
    }

    /// Riding mode left, by any path: the timers stop and the phone is put back. Its battery alert banner goes with it,
    /// counted as shown (ScooterService.ridingModeClosed), except when only the scene is rebuilt (Android's
    /// isChangingConfigurations), which brings riding mode and its banner back.
    func close(rebuild: Bool = false) {
        guard !closed else { return }
        closed = true
        stopFastLook()
        if !rebuild { app?.chargeAlerts.ridingModeClosed() }
        appWatch = nil
        homeNoteWatch = nil
        token += 1
        hideToken += 1
        picker.close()
        learningSheet = nil
        session.close()
        brightness.stop()
        phone.leave()
    }

    /// The app went to the background or came back (Android's onPause/onResume for this screen).
    func setForeground(_ inFront: Bool) {
        guard !closed else { return }
        resumed = inFront
        if !inFront {
            stopFastLook()
            session.left(linkLog.now(), elapsedMs: clock.nowMs)
            phone.setForeground(false)
            token += 1
            return
        }
        phone.setForeground(true)
        observeLink()
        // Back after a long absence: the link's verdict (RidingLink) may send riding mode Home.
        if session.lostOnReturn(linkLog.now(), recording: app?.rides.recording == true, elapsedMs: clock.nowMs) {
            onLeave?()
            return
        }
        refresh()
        schedule()
    }

    /// The connection's ups and downs as RidingLink sees them (observed at each refresh): the host's, for the whole
    /// process (ScooterService.rideLink()), so a rebuilt scene is judged on the log its leave came from.
    let linkLog: RidingLink.Log

    // MARK: refresh

    func refresh() {
        guard !closed, let app else { return }
        if autoEndedLeave() { return }
        let now = clock.nowMs
        let wallNow = wall()
        let units = UnitPreferences.units(settings)
        let c = app.connection
        let s = c?.session
        let linkUp = c.map { AppModel.linkUp($0.phase) } ?? false
        let ready = c?.phase == .ready
        let simulating = c?.isSimulated == true && c?.phase != .closed
        linkLog.observe(connected: linkUp, ownPause: c?.pausedInBackground == true)
        session.observeLink(connected: linkUp)
        let ride = app.rides.active
        let recordingMs: Int64? = ride.map { RecordingPill.elapsedMs(recordedElapsedMs: $0.elapsedMs, startWallMs: $0.startWallMs, wallNowMs: wallNow) }
        // "Ride saved" only for a ride that was kept: one too short to keep is held with Undo, and the pill says nothing.
        if wasRecording && ride == nil && (recordingId == nil || app.rides.undoOffer?.rideId != recordingId) { savedWallMs = wallNow }
        wasRecording = ride != nil
        recordingId = ride?.id
        session.values.setRecordingStart(recordingMs.map { now - $0 })
        session.setRecordingKm(ride?.distanceKm)
        var metrics: [Metric] = []
        if let s, ready {
            metrics = s.telemetry.metrics
            #if DEBUG
            // Renders only (-VoltRidingLearning nopower): a scooter that never reports power.
            if RidingModel.renderNoPower { metrics = metrics.filter { $0.key != RidingValues.POWER_KEY } }
            #endif
            let number = app.rides.connectionNumber(s)
            if generationStart?.0 != number {
                // A new connection: Max and Avg stand, and the gap across it is never moving time (Telemetry's
                // speedFollower.connectionReset on Android).
                if generationStart != nil { session.speedCollector().connectionReset() }
                generationStart = (number, now)
            }
            session.values.setLinkGeneration(number, connectionStartMs: generationStart!.1)
        }
        // Faster live readings (Lab, FastSpeedReads): the live speed is on screen, so the extra ride reads may run while
        // it is; their speed is only ever shown (shownSpeed), never recorded or estimated from.
        if let s, !simulating, !closed { s.liveSpeedShown() }
        fastShownMs = s?.fastSpeedMs() ?? -1
        session.values.fastSpeed(s?.fastSpeedKmh(), fastShownMs)
        // Max keeps only the faster speeds a later push agreed with, since this session opened; the one on screen counts
        // while it shows (shownMaxKmh).
        if let fastTop = s?.fastSpeedTop(session.openedMs) { session.speedCollector().top(fastTop) }
        // And the power the extra battery reads bring: only riding mode's power readout, ring and tile show it (shownPower).
        fastPowerShownMs = s?.fastPowerMs() ?? -1
        session.values.fastPower(s?.fastPowerW(), fastPowerShownMs)
        if RidingValues.watchFastSpeed(resumed, Swift.max(fastShownMs, fastPowerShownMs), now) { lookForFastSpeed() }
        let charging = (s?.telemetry.number("charging_state") ?? 0) > 0
        session.values.followSimulation(simulating) { [config] in config.powerScale() }
        session.feed(metrics, nowMs: now, charging: charging, units: units, tenths: layout.on(RidingLayout.TENTHS))
        if session.values.takeScaleChanged() { config.save(session.values.scale) }
        // The battery dropped into amber or red: a tick (RidingScreen.refresh's takeBandDrop).
        if session.takeBandDrop() { RidingModel.haptic { VoltHaptics.tick() } }

        var next = RidingSnapshot()
        next.nowMs = now
        next.frame = layout.frame
        next.simulating = simulating
        next.chipsOn = layout.on(RidingLayout.CHIPS)
        next.powerBarOn = layout.on(RidingLayout.POWER_BAR)
        let mode = s.flatMap { s -> String? in
            let label = RideNames.modeLabel(s.telemetry.metric("driving_mode"),
                                            driveModeProduct: ModelRegistry.driveModeLabelProduct(s.descriptor), nowMs: now)
            return label.isEmpty ? nil : label
        }
        let context = RidingShownContext(nowMs: now, units: units, tenthsOn: layout.on(RidingLayout.TENTHS), simulating: simulating,
                                         temperatureUnit: UnitPreferences.temperature(settings), driveMode: ready ? mode : nil,
                                         clock: clockText(wallNow), clockSeconds: clockSeconds ? clockSecondsText(wallNow) : nil)
        for spot in RidingLayout.frameDef(layout.frame)?.spots ?? [] {
            guard let content = layout.content(spot.id) else { continue }
            next.spots[spot.id] = content
            if next.readings[content] == nil { next.readings[content] = RidingShownFormat.shown(content, session: session, context) }
        }
        // Switched off but still answering (BleController.scooterOffShown, as Home reads it).
        let rt: CapabilityResolver.Runtime? = ready ? s?.runtime : nil
        let off = rt.map { $0.scooterOff && !$0.offWordsSuspended } ?? false
        status(&next, ready: ready, linkUp: linkUp, phase: c?.phase, mode: mode, recordingMs: recordingMs, now: now, wallNow: wallNow, off: off)
        speedLast(&next, now: now, units: units)
        power(&next, now: now)
        // The ring's and chart's scales only grow while riding mode is open: the scooter's trip max, else this screen's own
        // readings, the faster speed shown and the session's Max with its held faster peak included (review of #1019, F02;
        // Android #1027, F03), so the ring's top never falls under the Max tick after a rebuild.
        let max = session.values.reading("maximum_speed_kmh", now)
        var seen = RidingFrames.fastest(session.values.speedTrace(now, RidingValues.TRACE_KEEP_MS), max?.value, session.values.shownSpeed(now).kmh)
        seen = RidingFrames.higher(seen, session.values.shownMaxKmh(session.maxKmh(), now))
        if let seen, seen > fastestKmh { fastestKmh = seen }
        next.ringTop = RidingFrames.ringTop(fastestKmh > 0 ? fastestKmh : nil, units)
        ring(&next, content: layout.content("ring") ?? RidingLayout.RING_SPEED, now: now, units: units, context: context)
        next.speedTrace = session.values.speedTrace(now, RidingFrames.TRACE_WINDOW_MS)
        next.powerTrace = session.values.powerTrace(now, RidingFrames.TRACE_WINDOW_MS)
        // The stopped controls: one look at the gate.
        let live = gateKmh(s, now: now)
        next.stoppedShown = session.stoppedGate.update(nowMs: now, connected: linkUp, stationary: s?.stationary ?? false, speedKmh: live)
        lookAgainAt(session.stoppedGate.hideAtMs(), now: now)
        let recording = app.rides.recording
        next.recording = recording
        // A phone save holds a new start, never the Stop of a ride recording (#854 r1; Android's disc also greys Stop).
        let saving = app.phone.isSaving
        next.recordEnabled = recording || RidingFrames.recordEnabled(recording: false, ready: ready, saving: saving)
        next.recordSpoken = recording ? TextCatalog.string("rides_end_description")
            : saving ? TextCatalog.string("dashboard_record_saving")
            : ready ? TextCatalog.string("dashboard_record_ride") : TextCatalog.string("dashboard_record_connect")
        // Riding off closes the still-learning sheet at the tune menu's close speed, on the tune menu's peak since the
        // last refresh, so a burst past it between refreshes closes it too (council 2.0.8 P3). takeSpeedPeak empties the
        // peak, so it's taken once a refresh and used by the sheet that's open (each opens only without the other).
        let peak = menuKmh(s, ready: ready, now: now)
        if learningSheet != nil && !picker.isOpen {
            if RangeLearning.closes(kmh: peak) { learningSheet = nil }
        } else if picker.update(speedKmh: peak) { message = nil }
        if heldWords != nil { sheetsChanged() }
        // The ride history changed (a recording stopped, from here or anywhere): ask again, so the "?" counts it.
        if !simulating && session.relearnDue(app.learnedRangeRevision) { relearn() }
        next.learningSeen = settings.bool(forKey: RangeLearning.SEEN_KEY)
        // Night: the schedule for the place the rules give, the moon's override until the next switch.
        nightState = nightNow(wallNow)
        next.night = NightSchedule.shown(nightState, override, wallNow)
        next.nightSpoken = TextCatalog.string(next.night ? "riding_night_button_on" : "riding_night_button_off")
        next.nightAmount = nightFade(to: next.night, now: now)
        #if DEBUG
        if let held = RidingModel.nightAmountOverride { next.nightAmount = held; next.night = held > 0 }
        #endif
        // OLED care.
        #if DEBUG
        let offset = RidingModel.driftOverride ?? RidingBurnIn.offsetDp(now - session.openedMs)
        #else
        let offset = RidingBurnIn.offsetDp(now - session.openedMs)
        #endif
        next.driftX = offset.x; next.driftY = offset.y
        next.chromeAlpha = RidingBurnIn.chromeAlpha(now - session.openedMs)
        // The phone: brightness (night dims it), awake while riding mode shows, the rotation setting.
        followBrightnessMode(now)
        _ = brightness.tick(now)
        next.sliderShown = brightness.showsSlider
        next.notch = brightness.notch()
        let day = windowLevel()
        let level = NightFade.level(day, next.nightAmount)
        wantAwake = KeepScreenOn.wanted(resumed: true, keepAwakeSetting: settings.object(forKey: KeepScreenOn.SETTING_KEY) as? Bool ?? true,
                                        recording: recording, ridingShown: true)
        wantHold = RidingRotation.locks(settings.string(forKey: RidingRotation.KEY))
        phone.want(level: level < 0 ? nil : Double(level), awake: wantAwake, holdOrientation: wantHold)
        next.ready = ready
        next.alert = alertNow(now)
        if next != snapshot { snapshot = next }
        pumpLock()
        onRefresh?(now)
    }

    /// The speed the tune menu's close rule and change gate (and the still-learning sheet's close) look at
    /// (RidingScreen.liveKmh): the fastest reading from this connection since the last look (Telemetry.takeSpeedPeak), or
    /// the faster speed when higher: the newest one shown while it is fresh, at every look, or the highest shown since the
    /// last look while fresh (Session.takeFastSpeedPeak; Android #1027); nil while not connected. The pushes' peak starts
    /// over at each look, so a push from before the menu opened never counts (review of #1022, F01); a fresh faster speed
    /// always does, so the gate is never looser than reading the newest faster speed each time (review of #1027, F01).
    private func menuKmh(_ s: Session?, ready: Bool, now: Int64) -> Double? {
        RidingFrames.menuKmh(connected: ready, peakKmh: s?.telemetry.takeSpeedPeak(now), fastKmh: s?.takeFastSpeedPeak(now), fastMs: now, nowMs: now)
    }

    /// Asks for the learned result again for this open riding mode (RidingSession.relearned: this scooter's answer
    /// only, only after the opening answer has landed, never after closing).
    private func relearn() {
        guard let app else { return }
        let session = self.session
        app.rides.learnedRangeEstimate(profile: session.profileId) { result in session.relearned(result) }
    }

    /// The fastest live speed (Telemetry.liveSpeedKmh: no older than AutoStartPolicy.speedFreshMs).
    private func liveKmh(_ s: Session?, now: Int64) -> Double? {
        guard let m = s?.telemetry.metric(RidingValues.SPEED_KEY), let v = m.numericValue, m.updatedMs >= 0 else { return nil }
        let age = now - m.updatedMs
        return age >= 0 && age <= AutoStartPolicy.speedFreshMs ? v : nil
    }

    private func lookAgainAt(_ atMs: Int64, now: Int64) {
        hideToken += 1
        guard atMs >= 0, !closed else { return }
        let mine = hideToken
        clock.after(Swift.max(0, atMs - now) + 20) { [weak self] in
            guard let self, !self.closed, self.hideToken == mine else { return }
            self.refresh()
        }
    }

    // MARK: pieces

    private var clockSeconds: Bool { RidingClockSeconds.on(settings.object(forKey: RidingClockSeconds.KEY)) }

    private var use24Hour: Bool {
        DisplayTime.is24Hour(settings.string(forKey: PrefsRegistry.App.timeFormat.name), phone24Hour: DisplayTime.phone24Hour())
    }

    private func clockText(_ wallMs: Int64) -> String {
        DisplayTime.clock(wallMs: wallMs, use24Hour: use24Hour, zone: zone(), locale: Locale.current)
    }

    private func clockSecondsText(_ wallMs: Int64) -> String {
        // Android's DisplayTime.clockSeconds: the clock's own pattern with seconds, on the rider's 12 or 24 hours.
        RidingShownFormat.clockSeconds(wallMs: wallMs, use24Hour: use24Hour, zone: zone(), locale: Locale.current)
    }

    func status(_ n: inout RidingSnapshot, ready: Bool, linkUp: Bool, phase: ScooterConnection.Phase?, mode: String?,
                recordingMs: Int64?, now: Int64, wallNow: Int64, off: Bool = false) {
        let reconnecting = !ready && phase.map { p -> Bool in
            switch p {
            case .reconnecting, .connecting, .searching, .checkingOwner, .opening, .waitingForBluetooth: return true
            default: return false
            }
        } ?? false
        let link = RidingFocus.link(ready: ready, reconnecting: reconnecting)
        // Switched off but answering: Scooter off, orange, never a green Connected (RidingFocus.showsOff).
        let shownOff = RidingFocus.showsOff(link, switchedOff: off)
        n.connectedTone = link == .CONNECTED && !shownOff
        switch link {
        case .CONNECTED where shownOff:
            n.statusRungs = [TextCatalog.string("ble_status_scooter_off"), TextCatalog.string("common_off")]
            n.statusSpoken = n.statusRungs[0]
        case .CONNECTED:
            if let mode {
                n.statusRungs = [TextCatalog.string("riding_status_connected_mode", mode), TextCatalog.string("riding_status_connected_mode_short"), ""]
                n.statusSpoken = TextCatalog.string("riding_status_connected_mode", mode)
            } else {
                n.statusRungs = [TextCatalog.string("riding_status_connected_mode_short"), ""]
                n.statusSpoken = TextCatalog.string("riding_status_connected_mode_short")
            }
        case .RECONNECTING:
            n.statusRungs = [TextCatalog.string("riding_status_reconnecting")]
            n.statusSpoken = n.statusRungs[0]
        case .NOT_CONNECTED:
            let last = session.lastReadingMs(now)
            if last >= 0 {
                let ago = RidingShownFormat.clockText(now - last)
                n.statusRungs = [TextCatalog.string("riding_status_not_connected_seen", ago), TextCatalog.string("riding_status_not_connected_seen_short", ago),
                                 TextCatalog.string("riding_status_not_connected_seen_compact")]
                n.statusSpoken = n.statusRungs[0]
            } else {
                n.statusRungs = [TextCatalog.string("riding_status_not_connected_seen_compact")]
                n.statusSpoken = n.statusRungs[0]
            }
        }
        let savedAgo = savedWallMs.map { wallNow - $0 }
        let look = RecordingPill.look(recordingMs, link, savedAgoMs: savedAgo, automatic: false, off: off)
        n.pillLook = look
        n.pulses = RecordingPill.pulses(look, motionEnabled: !RidingModel.reduceMotion())
        if look == .SAVED {
            n.statusRungs = [TextCatalog.string("riding_status_ride_saved"), TextCatalog.string("riding_status_ride_saved_short")]
            n.statusSpoken = RecordingPill.savedSpokenText(automatic: false, connection: n.statusSpoken)
        } else if look != .STATUS, let ms = recordingMs, shownOff {
            // Switched off while recording: the red pill names it, the time and Scooter off taking turns (Off where the
            // words don't fit), held on the words with motion off (RecordingPill.offRungs and offSpoken).
            let clock = RidingShownFormat.clockText(ms)
            let offWords = TextCatalog.string("ble_status_scooter_off")
            n.statusRungs = RecordingPill.offShowsTime(nowMs: now, motionEnabled: !RidingModel.reduceMotion())
                ? [TextCatalog.string("riding_status_recording", clock), clock] : [offWords, TextCatalog.string("common_off")]
            n.statusSpoken = TextCatalog.string("riding_reading_spoken", RidingModel.recordingSpoken(ms), offWords)
        } else if look != .STATUS, let ms = recordingMs {
            let clock = RidingShownFormat.clockText(ms)
            switch RecordingPill.rung(link, roomForBoth: true, nowMs: now, motionEnabled: !RidingModel.reduceMotion()) {
            case .RECORDING: n.statusRungs = [TextCatalog.string("riding_status_recording", clock), clock]
            default:
                if link == .RECONNECTING {
                    n.statusRungs = [TextCatalog.string("riding_status_recording_reconnecting", clock),
                                     TextCatalog.string("riding_status_recording_reconnecting_short", clock), TextCatalog.string("riding_status_reconnecting")]
                } else {
                    n.statusRungs = [TextCatalog.string("riding_status_recording_not_connected", clock),
                                     TextCatalog.string("riding_status_recording_not_connected_short", clock),
                                     TextCatalog.string("riding_status_not_connected_seen_compact")]
                }
            }
            n.statusSpoken = n.statusRungs[0]
        }
        if let code = session.values.reading("warning_code", now), RidingValues.round(code.value) > 0 {
            n.warning = String(RidingValues.round(code.value))
            n.warningStale = code.stale
        }
    }

    /// Halo's ring by its chosen reading (Ring.show): speed against the ring's top with this ride's max, the battery
    /// against 100 in its band's colour with its percentage as the caption, or power against the scale in its direction's
    /// colour.
    func ring(_ n: inout RidingSnapshot, content: String, now: Int64, units: String, context: RidingShownContext) {
        let v = session.values
        n.ringMaxShare = -1
        n.ringAverageShare = -1
        n.ringPresent = false
        n.ringFollows = false
        n.ringRegen = false
        n.ringSampleMs = nil
        n.ringCaption = nil
        n.ringCaptionSpoken = nil
        n.ringCaptionDim = false
        if content == RidingLayout.BATTERY {
            n.ringTone = .ok
            n.ringShare = 0
            guard let sample = v.reading(RidingValues.BATTERY_KEY, now) else { return }
            n.ringShare = RidingFrames.share(sample.value, 100)
            n.ringPresent = true
            n.ringSampleMs = sample.updatedMs
            n.ringIntervalMs = sample.intervalMs
            n.ringTone = RidingModel.bandTone(RidingValues.band(sample.value), stale: sample.stale)
            let battery = n.readings[RidingLayout.BATTERY] ?? RidingShownFormat.shown(RidingLayout.BATTERY, session: session, context)
            if battery.main != RidingShownFormat.noValue {
                n.ringCaption = battery.prefix + battery.main + battery.fraction + battery.suffix
                n.ringCaptionSpoken = battery.spokenReading
                n.ringCaptionDim = sample.stale
            }
            return
        }
        if content == RidingLayout.POWER {
            let p = v.shownPower(now)
            n.ringTone = .text
            n.ringShare = 0
            guard let watts = p.watts else { return }
            let regen = p.direction.regen && watts < 0
            n.ringTone = regen && p.direction == .REGEN ? .ok : p.direction == .UNKNOWN || p.direction == .REGEN_INFERRED ? .muted : .text
            n.ringShare = RidingFrames.share(Swift.abs(watts), regen ? v.scale.regenW : v.scale.drawW)
            n.ringPresent = true
            n.ringRegen = regen
            if let sample = v.shownPowerReading(now) {
                n.ringFollows = true
                n.ringSampleMs = sample.updatedMs
                n.ringIntervalMs = sample.intervalMs
            }
            return
        }
        let speed = v.shownSpeed(now)
        let shownMax = v.shownMaxKmh(session.maxKmh(), now)
        n.ringTone = speed.kmh != nil && speed.stale ? .dim : .text
        n.ringCaptionDim = speed.kmh == nil
        n.ringShare = RidingFrames.share(speed.kmh.map { RidingFocus.distance($0, units) }, n.ringTop)
        n.ringPresent = speed.kmh != nil
        if let sample = v.shownSpeedReading(now) {
            n.ringSampleMs = sample.updatedMs
            n.ringIntervalMs = sample.intervalMs
        }
        if let maxKmh = shownMax {
            n.ringMaxShare = RidingFrames.share(RidingFocus.distance(maxKmh, units), n.ringTop)
        }
        if let averageKmh = session.averageKmh() {
            n.ringAverageShare = RidingFrames.share(RidingFocus.distance(averageKmh, units), n.ringTop)
        }
        if let last = n.speedLast {
            n.ringCaption = last
        } else if let maxKmh = shownMax {
            let figure = RidingShownFormat.quantity(RidingShownFormat.decimal(RidingFocus.distance(maxKmh, units), 1), RidingShownFormat.speedUnit(units))
            n.ringCaption = TextCatalog.string("riding_ring_max", figure)
        }
    }

    /// The recording's time in words (RecordingPill.spoken's time): whole seconds in its first minute, whole minutes after.
    static func recordingSpoken(_ ms: Int64) -> String {
        let t = RecordingPill.spokenTime(ms)
        if let seconds = t.seconds { return TextCatalog.plural("riding_status_recording_spoken_seconds", Int(seconds), Int(seconds)) }
        let minutes = Int(t.minutes ?? 0)
        return TextCatalog.plural("riding_status_recording_spoken_minutes", minutes, minutes)
    }

    /// The battery's band colour (RidingScreen.bandColor): dim when stale.
    static func bandTone(_ band: RidingValues.Band, stale: Bool) -> RidingShown.Tone {
        if stale { return .dim }
        return band == .RED ? .danger : band == .AMBER ? .orange : .ok
    }

    private func speedLast(_ n: inout RidingSnapshot, now: Int64, units: String) {
        let speed = session.values.shownSpeed(now)
        guard speed.kmh == nil, let last = speed.lastKmh else { return }
        let figure = RidingShownFormat.quantity(RidingShownFormat.decimal(RidingFocus.distance(last, units), 1), RidingShownFormat.speedUnit(units))
        n.speedLast = TextCatalog.string("riding_speed_last", figure)
    }

    private func power(_ n: inout RidingSnapshot, now: Int64) {
        let p = session.values.shownPower(now)
        let scale = session.values.scale
        n.scaleDrawW = scale.drawW
        n.scaleRegenW = scale.regenW
        var shown = RidingShown()
        shown.rungs = [TextCatalog.string("riding_label_power")]
        guard let watts = p.watts else {
            shown.main = RidingShownFormat.noValue
            shown.tone = .dim; shown.unitTone = .dim; shown.missing = true
            n.power = shown
            n.powerCaptions = [TextCatalog.string("riding_power_draw_peak_short")]
            n.powerInferred = false
            return
        }
        let regen = p.direction == .REGEN && watts < 0
        let inferred = RidingPowerCue.applies(p.direction)
        let unknown = p.direction == .UNKNOWN || inferred
        let rung = inferred ? RidingPowerCue.CUE : RidingPowerCue.FULL
        let number = String(RidingValues.round(RidingPowerCue.shownWatts(watts, p.direction, rung: rung)))
        shown.main = number
        shown.suffix = " W"
        shown.tone = regen ? .ok : unknown ? .muted : .text
        shown.unitTone = regen ? .ok : .muted
        let brief = TextCatalog.string(regen ? "riding_power_regen_peak_short" : "riding_power_draw_peak_short")
        let caption = RidingPowerCue.readoutCaption(p, PowerCaptions())
        shown.spoken = RidingPowerCue.spokenValue(number + " W", note: RidingPowerCue.readoutNote(p.direction, unknown: TextCatalog.string("riding_power_unknown"),
                                                                                              caption: caption ?? brief))
        n.power = shown
        n.powerInferred = inferred
        if inferred {
            // RidingScreen.showInferredCaption: the full caption, the short cue, or the plain caption with the size alone.
            n.powerPlain = RidingModel.plainPower(shown, watts: watts, direction: p.direction)
            n.powerCaptions = [TextCatalog.string("riding_power_unknown"), TextCatalog.string("rides_direction_chip_unconfirmed"), brief]
        } else {
            n.powerCaptions = [caption ?? brief, brief]
        }
        n.barWatts = watts
        n.barDirection = p.direction
        n.barPeakW = p.peakDrawW
        // PowerBar.set: the reading it glides to, its interval (1 s with no sample).
        let sample = session.values.shownPowerReading(now)
        n.barSampleMs = sample?.updatedMs
        n.barIntervalMs = sample?.intervalMs ?? 1000
    }

    /// The readout at RidingPowerCue's NONE rung: the size alone, drawn and heard unsigned, with the direction said to be
    /// unknown (RidingScreen: heard as shown, "at every rung").
    static func plainPower(_ shown: RidingShown, watts: Double, direction: RidingValues.Direction) -> RidingShown {
        var plain = shown
        plain.main = String(RidingValues.round(RidingPowerCue.shownWatts(watts, direction, rung: RidingPowerCue.NONE)))
        plain.spoken = RidingPowerCue.spokenValue(plain.main + " W", note: TextCatalog.string("riding_power_unknown"))
        return plain
    }

    struct PowerCaptions: RidingPowerCue.Captions {
        func unknown() -> String { TextCatalog.string("riding_power_unknown") }
        func peak(regen: Bool, watts: Int64) -> String {
            TextCatalog.string(regen ? "riding_power_regen_peak" : "riding_power_draw_peak", TextCatalog.string("fmt_quantity", String(watts), "W"))
        }
    }

    // MARK: the battery alert banner

    private var alertShownId: Int64 = -1
    private var alertToken = 0

    /// The banner now (RidingAlertBanner.refresh): an alert that fires in sight is taken from the dialog's place; a
    /// silent one waits while the tune sheet covers riding mode; a look is booked for when a silent one's time runs out.
    private func alertNow(_ now: Int64) -> RidingAlertLook? {
        guard let hub = app?.chargeAlerts else { return nil }
        if hub.pending != nil { hub.showInRiding() }
        let over = picker.isOpen
        guard let alert = hub.ridingAlert(now, inView: !over) else { alertShownId = -1; return nil }
        let sounding = hub.sounding
        if alert.id != alertShownId && RidingAlert.waits(sounding: sounding, covered: over) { return nil }
        if alert.id != alertShownId {
            alertShownId = alert.id
            hub.ridingAlertOnScreen(alert.id)
        }
        if !sounding && !over { lookAgainForAlert(alert.silentLeft) }
        return RidingAlertLook(id: alert.id, titles: alert.titles, spoken: alert.spoken, sounding: sounding)
    }

    private func lookAgainForAlert(_ inMs: Int64) {
        alertToken += 1
        let mine = alertToken
        clock.after(Swift.max(0, inMs) + 20) { [weak self] in
            guard let self, !self.closed, self.alertToken == mine else { return }
            self.refresh()
        }
    }

    /// The banner's Stop sound or close: the alarm ends and the banner goes; a newer alert that arrived meanwhile stays.
    func closeAlert() {
        guard !closed, let id = snapshot.alert?.id else { return }
        app?.chargeAlerts.closeRidingAlert(id)
        refresh()
    }

    // MARK: night

    private func nightNow(_ wallNow: Int64) -> NightSchedule.State {
        RidingNightArea.state(settings, zone: zone(), nowMs: wallNow)
    }

    // The fade (RidingNight.fadeTo): from what shows now to the new look over NightFade.FADE_MS, eased in and out as
    // Android's ValueAnimator, the filter and the brightness together; at once when reduce motion is on (Android's
    // animator scale 0) and when riding mode opens.
    private var fadeShown: Float = -1
    private var fadeFrom: Float = 0, fadeTo: Float = 0
    private var fadeStartMs: Int64 = -1
    private var fadeToken = 0
    static let fadeFrameMs: Int64 = 16

    /// Android's AccelerateDecelerateInterpolator.
    static func eased(_ p: Float) -> Float { Float(cos((Double(NightFade.clamp(p)) + 1) * Double.pi) / 2 + 0.5) }

    private func nightFade(to on: Bool, now: Int64) -> Float {
        let target: Float = on ? 1 : 0
        if fadeShown < 0 || RidingModel.reduceMotion() {
            fadeShown = target; fadeTo = target; fadeStartMs = -1
            return target
        }
        if target != fadeTo {
            fadeFrom = fadeShown; fadeTo = target; fadeStartMs = now
            fadeToken += 1
            scheduleFadeFrame(fadeToken)
        }
        return fadeAmount(now)
    }

    private func fadeAmount(_ now: Int64) -> Float {
        guard fadeStartMs >= 0 else { return fadeShown }
        let p = Float(now - fadeStartMs) / Float(NightFade.FADE_MS)
        if p >= 1 { fadeStartMs = -1; fadeShown = fadeTo; return fadeTo }
        fadeShown = NightFade.between(fadeFrom, fadeTo, RidingModel.eased(p))
        return fadeShown
    }

    /// One frame of the fade: the filter's amount and the dimmed brightness, without a whole refresh.
    private func scheduleFadeFrame(_ mine: Int) {
        clock.after(RidingModel.fadeFrameMs) { [weak self] in
            guard let self, !self.closed, self.fadeToken == mine else { return }
            let amount = self.fadeAmount(self.clock.nowMs)
            var next = self.snapshot
            next.nightAmount = amount
            if next != self.snapshot { self.snapshot = next }
            let day = self.windowLevel()
            let level = NightFade.level(day, amount)
            self.phone.want(level: level < 0 ? nil : Double(level), awake: self.wantAwake, holdOrientation: self.wantHold)
            if self.fadeStartMs >= 0 { self.scheduleFadeFrame(mine) }
        }
    }

    /// The moon: night vision on or off until the next scheduled switch (NightSchedule.tap).
    func toggleNight() {
        guard !closed else { return }
        override = NightSchedule.tap(nightState, shown: snapshot.night)
        RidingModel.haptic { VoltHaptics.tick() }
        refresh()
    }

    // MARK: actions

    /// The record disc (RecorderTap through RidingFrames.recordAction), Home's own start and stop.
    func recordTap() {
        guard !closed, let app else { return }
        let ready = app.connection?.phase == .ready
        let recording = app.rides.recording
        let action = RidingFrames.recordAction(connected: ready, shown: snapshot.stoppedShown, recording: recording, ready: ready,
                                               showingStop: snapshot.recording)
        switch action {
        case RidingFrames.START:
            RidingModel.haptic { VoltHaptics.tick() }
            // Home's Record (RidePageContent.recordTapped): GPS route's location ask first when never asked, then the
            // notifications prompt from this tap and the Live Activity once the ride is recording.
            let rides = app.rides
            rides.startFromTap { [weak self, weak app] _ in
                guard let app, rides.recording else { return }
                app.notices.askFromTap()
                app.notices.live?.riderStartedRecording()
                self?.refresh()
            }
        case RidingFrames.STOP: _ = app.rides.stop()
        default: break
        }
        refresh()
    }

    /// The brightness slider's − and + (this screen's look only).
    func brightnessStep(_ delta: Int) {
        // Only while riding mode is open (RidingDisplay.changed: state.active()): a tap during the exit's fade does nothing.
        guard !closed else { return }
        brightness.step(delta, clock.nowMs)
        // Each step ticks (RidingDisplay.changed).
        RidingModel.haptic { VoltHaptics.tick() }
        refresh()
    }

    /// A touch on the brightness track landing on `notch` (RidingDisplay.Track): a notch other than the one shown is chosen
    /// and ticks; the view calls this once per new notch under the finger.
    func brightnessTouch(_ notch: Int) {
        guard !closed, notch != brightness.notch() else { return }
        brightness.choose(notch, clock.nowMs)
        RidingModel.haptic { VoltHaptics.tick() }
        refresh()
    }

    /// A tap on Range at this pace while it carries its "?" (RidingScreen.learningTap): only while stopped (the tune
    /// disc's gate) and below the sheet's close speed, read live (RangeLearning.opens), it opens the sheet that says
    /// what's missing. The first time stops the rings for good. The speed is the sheet's close rule's (menuKmh, the
    /// faster speed included; it starts over here) and the live one (the newest fresh push, or the faster speed shown
    /// while fresh when higher), so a tap while pulling away neither flashes the sheet nor retires the cue (review of
    /// #1022, F03; Android #1027).
    func learningTap(_ why: RangeLearning.Why, title: String?) {
        guard !closed, learningSheet == nil, !picker.isOpen else { return }
        let now = clock.nowMs
        let c = app?.connection
        let s = c?.session
        let live = RidingValues.gateKmh(liveKmh(s, now: now), s?.fastSpeedKmh(), s?.fastSpeedMs() ?? -1, nil, -1, now)
        let kmh = c?.phase == .ready ? RidingFrames.tapKmh(menuKmh(s, ready: true, now: now), live) : nil
        guard RangeLearning.opens(why, stopped: snapshot.stoppedShown, kmh: kmh) else { return }
        if !settings.bool(forKey: RangeLearning.SEEN_KEY) { settings.set(true, forKey: RangeLearning.SEEN_KEY) }
        let units = UnitPreferences.units(settings)
        learningSheet = LearningSheet(why: why, title: title ?? TextCatalog.string("riding_label_range_at_pace"),
                                      lines: RangeLearning.lines(why, session.learning, units: units))
        refresh()
    }

    /// The tune disc: the picker opens only while the stopped controls show.
    func openPicker() -> Bool {
        guard picker.open(allowed: snapshot.stoppedShown && !closed) else { return false }
        sheetsChanged()
        // Speeds from before the menu opened don't count against it (a fresh faster speed still does: menuKmh).
        let c = app?.connection
        _ = menuKmh(c?.session, ready: c?.phase == .ready, now: clock.nowMs)
        return true
    }
    func pickerDismissed() { picker.dismissed(); sheetsChanged() }
    /// The tune menu's settings save only while it's open and the live speed is under the menu's close speed, judged at
    /// the moment of the change (RidingScreen.menuChangeAllowed), not only at the next refresh.
    func settingsMayChange() -> Bool { menuChangeAllowed() }

    /// The one check before any change in the tune menu saves (RidingScreen.menuChangeAllowed): the speed peak since the
    /// last look rather than the last refresh's, and at the close speed or more it closes the menu instead.
    private func menuChangeAllowed() -> Bool {
        guard !closed else { return false }
        let c = app?.connection
        let kmh = menuKmh(c?.session, ready: c?.phase == .ready, now: clock.nowMs)
        if picker.update(speedKmh: kmh) {
            message = nil
            objectWillChange.send()
            return false
        }
        return picker.accept(speedKmh: kmh)
    }
    #if DEBUG
    /// Renders: the tune menu opened as the rider would (only where the stopped controls allow it).
    @Published var editorRequested = false
    func showEditorForRender() { if openPicker() { editorRequested = true } }
    #endif

    /// A frame chosen in the picker (saved at once for this scooter, below the menu's close speed).
    func choose(_ frameId: String) {
        guard menuChangeAllowed() else { return }
        let edited = config.layout()
        if RidingFrames.choose(edited, frameId) {
            config.save(edited)
            layout = edited
            chipFits = [:]
            unitLineLatch = RidingChipPlace.Latch()
            refresh()
        }
    }

    /// The layout as edited in the editor (saved through RidingConfig with Android's bytes).
    func save(_ edited: RidingLayout) {
        guard menuChangeAllowed() else { return }
        guard edited.toJson() != config.layout().toJson() else { return }
        config.save(edited)
        layout = config.layout()
        chipFits = [:]
        unitLineLatch = RidingChipPlace.Latch()
        refresh()
    }

    #if DEBUG
    /// Renders only (-VoltRidingLearning): the learned counts riding mode opens with, and power readings left out.
    nonisolated(unsafe) static var renderLearning: RangeLearning.Progress?
    nonisolated(unsafe) static var renderNoPower = false
    /// Renders only (-VoltRidingSheet learning): the still-learning sheet opened as a tap would.
    func showLearningForRender() {
        guard let shown = snapshot.readings[RidingLayout.RANGE_AT_PACE], shown.learning != .NONE else { return }
        learningTap(shown.learning, title: shown.rungs.first)
    }
    /// Renders only: night vision held part way through its fade (-VoltRidingNightAmount).
    nonisolated(unsafe) static var nightAmountOverride: Float?
    /// Tests only: the burn-in drift held at a point of its swing (RidingBurnIn: ±4 pt each way).
    nonisolated(unsafe) static var driftOverride: (x: Float, y: Float)?
    #endif
    static var reduceMotionOverride: Bool?
    static func reduceMotion() -> Bool {
        if let reduceMotionOverride { return reduceMotionOverride }
        #if canImport(UIKit)
        return UIAccessibility.isReduceMotionEnabled
        #else
        return false
        #endif
    }
}

#if canImport(UIKit)
import UIKit
#endif

extension RecordingPill {
    /// RecordingPill.savedSpoken's words.
    static func savedSpokenText(automatic: Bool, connection: String?) -> String {
        let saved = TextCatalog.string(automatic ? "riding_status_ride_saved_auto" : "riding_status_ride_saved")
        guard let connection, !connection.isEmpty else { return saved }
        return TextCatalog.string("riding_reading_spoken", saved, connection)
    }
}
