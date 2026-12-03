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
    /// The readings by content id.
    var readings: [String: RidingShown] = [:]
    /// Focus's spots and the other frames' spots, as the layout gives them.
    var spots: [String: String] = [:]
    var chipsOn = false, powerBarOn = true
    /// The big speed's "last 18.4 mph" line under a gone speed.
    var speedLast: String?
    /// The power readout and its bar.
    var power = RidingShown()
    var powerCaption = ""
    var barWatts: Double?
    var barRegen = false
    var scaleDrawW = 1000.0, scaleRegenW = 500.0
    /// Halo's ring and Trace's chart.
    var ringTop = 20.0
    var ringShare: Float = 0
    /// The ring's caption: the last speed when the speed is gone, else this ride's max (Ring.show).
    var ringCaption: String?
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
    /// The burn-in drift (points) and the chrome's alpha.
    var driftX: Float = 0, driftY: Float = 0
    var chromeAlpha: Float = 1
    /// The brightness slider: shown, and its notch.
    var sliderShown = false
    var notch = -1
}

final class RidingModel: ObservableObject {
    @Published private(set) var snapshot = RidingSnapshot()
    /// A short message (a refused start, Android's toast).
    @Published private(set) var message: String?
    @Published private(set) var closed = false

    let session: RidingSession
    let config: RidingConfig
    private(set) var layout: RidingLayout
    let clock: SessionScheduler
    let settings: UserDefaults
    private(set) weak var app: AppModel?
    let phone: RidingPhone
    let brightness: RidingBrightness
    let picker = RidingFrames.PickerSheet()
    private let wall: () -> Int64
    private let zone: () -> TimeZone
    private var token = 0
    private var hideToken = 0
    private var override: NightSchedule.Override?
    private var nightState = NightSchedule.state(mode: NightSchedule.OFF, schedule: nil, startMin: 0, endMin: 0, place: nil, zone: .current, nowMs: 0)
    private var fastestKmh = 0.0
    private var wasRecording = false
    private var recordingId: String?
    private var savedWallMs: Int64?
    private var generationStart: (Int, Int64)?
    private let zoneTable: [String: [Double]]
    /// The chips' fits, latched by row, width and text size until the layout changes or riding mode is left.
    private var chipFits: [String: RidingChipFit] = [:]
    /// Tests: how many fits were worked out (a latched fit is never worked out again).
    private(set) var chipFitsMade = 0

    /// A chip's widest values for its content (RidingScreen.samples with chip: true), in the rider's units, temperature
    /// unit, clock and this scooter's drive modes.
    // MARK: Lock (MainActivity.pumpLockQueue for riding mode's stopped-only tap)

    /// Home's lock queue, for riding mode's own taps: a tap while still rolling waits for a complete stop up to
    /// LockTapQueue.holdMs, then goes out once through ScooterConnection.lock (the same gated path and readback as
    /// Home's lock bar) or is put back with the moving words. Dropped with riding mode: nothing goes out after leaving.
    let lockQueue = LockTapQueue()
    /// The last lock tap's refusal or failure, in Home's words, until the next tap (Android's toast).
    @Published private(set) var lockNote: String?

    private func lockConfirmed() -> Bool? {
        switch app?.connection?.controls.lock.state {
        case .locked?: return true
        case .unlocked?: return false
        default: return nil
        }
    }

    /// The rider's tap on the stopped controls' Lock: toward `locked`.
    func lockTap(_ locked: Bool) {
        guard !closed else { return }
        lockNote = nil
        guard lockQueue.request(confirmed: lockConfirmed(), target: locked, now: clock.nowMs, stoppedOnly: true) else { return }
        objectWillChange.send()
        pumpLock()
    }

    /// One look at a waiting tap: each refresh, and at once after a tap.
    private func pumpLock() {
        guard !closed, lockQueue.waiting, let app, let c = app.connection else { return }
        defer { if !lockQueue.waiting { objectWillChange.send() } }
        let now = clock.nowMs
        let ready = c.phase == .ready
        let moving = CapabilityResolver.text(.moving)
        let s = c.session
        let still = RidingFrames.still(stationary: s?.stationary ?? false, liveKmh: liveKmh(s, now: now))
        if ready {
            if lockQueue.stoppedGateClosed(stopped: snapshot.stoppedShown, moving) == .revert { lockNote = lockQueue.takeFailure(); return }
            switch lockQueue.untilStill(now: now, still: still, moving) {
            case .hold: return
            case .revert: lockNote = lockQueue.takeFailure(); return
            default: break
            }
        }
        let bar = c.controls.lock
        switch lockQueue.step(now: now, ready: ready, confirmed: lockConfirmed(), lockPending: bar.pending, gate: .open) {
        case .send:
            let target = lockQueue.requestedTarget ?? false
            lockQueue.sending(true)
            lockQueue.sent()
            let request = c.lock(target)
            lockQueue.sending(false)
            switch request {
            case .refused(_, let words), .invalid(let words): lockQueue.refused(); lockNote = words; return
            default: break
            }
        case .revert:
            lockNote = lockQueue.takeFailure()
        default:
            break
        }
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
        // What the samples depend on is in the key too: clock seconds and the scooter's drive-mode labels.
        let key = view + "|" + (clockSeconds ? "s" : "m") + "|" + String(driveModeProduct())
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
         wall: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }, zone: @escaping () -> TimeZone = { TimeZone.current }) {
        self.app = app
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
        if app.connection?.isSimulated == true && app.connection?.phase != .closed {
            session.setPrior(LiveRangeEstimator.Prior.synthetic(whPerKm: 18, fullWh: 1000, lowestSeen: nil))
        } else {
            let rides = app.rides
            session.requestPrior({ answer in rides.learnedRangeEstimate(profile: profile) { answer(LiveRangeEstimator.Prior.of($0)) } },
                                 activeProfile: { [weak app] in app?.connection?.scooterID?.uuidString ?? app?.activeScooter?.id.uuidString ?? "simulation" })
        }
        zoneTable = NightPlaces.bundledText().map { NightPlaces.zones($0) } ?? [:]
        // An iPhone has no ambient-light reading: a saved "auto" acts as the phone's own and stays saved.
        var level: Float = RidingBrightness.PHONE_LEVEL
        brightness = RidingBrightness(store: RidingBrightnessDefaults(settings), window: { level = $0 }, lightSensor: false)
        windowLevel = { level }
        // RidingLink judges a return by every rise and fall of the link while away, not only those a refresh saw.
        appWatch = app.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.observeLink() } }
    }

    private var appWatch: AnyCancellable?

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
        session.observeLink(connected: up)
    }

    private let windowLevel: () -> Float

    // MARK: life

    /// Riding mode is on screen: the phone's changes start and the refreshes run.
    func start() {
        guard !closed else { return }
        phone.enter()
        brightness.start(clock.nowMs)
        refresh()
        schedule()
    }

    private func schedule() {
        token += 1
        let mine = token
        clock.after(RidingModel.refreshMs) { [weak self] in
            guard let self, !self.closed, self.token == mine else { return }
            self.refresh()
            self.schedule()
        }
    }

    /// Riding mode left, by any path: the timers stop and the phone is put back.
    func close() {
        guard !closed else { return }
        closed = true
        appWatch = nil
        token += 1
        hideToken += 1
        picker.close()
        session.close()
        brightness.stop()
        phone.leave()
    }

    /// The app went to the background or came back (Android's onPause/onResume for this screen).
    func setForeground(_ inFront: Bool) {
        guard !closed else { return }
        if !inFront {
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

    /// The connection's ups and downs as RidingLink sees them (observed at each refresh).
    let linkLog = RidingLink.Log(process: Int64(ProcessInfo.processInfo.processIdentifier))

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
            let number = app.rides.connectionNumber(s)
            if generationStart?.0 != number { generationStart = (number, now) }
            session.values.setLinkGeneration(number, connectionStartMs: generationStart!.1)
        }
        let charging = (s?.telemetry.number("charging_state") ?? 0) > 0
        session.values.followSimulation(simulating) { [config] in config.powerScale() }
        session.feed(metrics, nowMs: now, charging: charging, units: units, tenths: layout.on(RidingLayout.TENTHS))
        if session.values.takeScaleChanged() { config.save(session.values.scale) }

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
        status(&next, ready: ready, linkUp: linkUp, phase: c?.phase, mode: mode, recordingMs: recordingMs, now: now, wallNow: wallNow)
        speedLast(&next, now: now, units: units)
        power(&next, now: now)
        // The ring's and chart's scales only grow while riding mode is open.
        let max = session.values.reading("maximum_speed_kmh", now)
        if let seen = RidingFrames.fastest(session.values.speedTrace(now, RidingValues.TRACE_KEEP_MS), max?.value), seen > fastestKmh { fastestKmh = seen }
        next.ringTop = RidingFrames.ringTop(fastestKmh > 0 ? fastestKmh : nil, units)
        next.ringShare = RidingFrames.share(session.values.speed(now).kmh.map { RidingFocus.distance($0, units) }, next.ringTop)
        if let maxKmh = session.maxKmh() {
            next.ringMaxShare = RidingFrames.share(RidingFocus.distance(maxKmh, units), next.ringTop)
        }
        if let last = next.speedLast {
            next.ringCaption = last
        } else if let maxKmh = session.maxKmh() {
            let figure = RidingShownFormat.quantity(RidingShownFormat.decimal(RidingFocus.distance(maxKmh, units), 1), RidingShownFormat.speedUnit(units))
            next.ringCaption = TextCatalog.string("riding_ring_max", figure)
        }
        next.speedTrace = session.values.speedTrace(now, RidingFrames.TRACE_WINDOW_MS)
        next.powerTrace = session.values.powerTrace(now, RidingFrames.TRACE_WINDOW_MS)
        // The stopped controls: one look at the gate.
        let live = liveKmh(s, now: now)
        next.stoppedShown = session.stoppedGate.update(nowMs: now, connected: linkUp, stationary: s?.stationary ?? false, speedKmh: live)
        lookAgainAt(session.stoppedGate.hideAtMs(), now: now)
        let recording = app.rides.recording
        next.recording = recording
        next.recordEnabled = RidingFrames.recordEnabled(recording: recording, ready: ready, saving: false)
        next.recordSpoken = recording ? TextCatalog.string("rides_end_description")
            : ready ? TextCatalog.string("dashboard_record_ride") : TextCatalog.string("dashboard_record_connect")
        if picker.update(speedKmh: ready ? live : nil) { message = nil }
        // Night: the schedule for the place the rules give, the moon's override until the next switch.
        nightState = nightNow(wallNow)
        next.night = NightSchedule.shown(nightState, override, wallNow)
        next.nightSpoken = TextCatalog.string(next.night ? "riding_night_button_on" : "riding_night_button_off")
        // OLED care.
        let offset = RidingBurnIn.offsetDp(now - session.openedMs)
        next.driftX = offset.x; next.driftY = offset.y
        next.chromeAlpha = RidingBurnIn.chromeAlpha(now - session.openedMs)
        // The phone: brightness (night dims it), awake while riding mode shows, the rotation setting.
        _ = brightness.tick(now)
        next.sliderShown = brightness.showsSlider
        next.notch = brightness.notch()
        let day = windowLevel()
        let level = next.night ? NightFade.level(day, 1) : day
        phone.want(level: level < 0 ? nil : Double(level),
                   awake: KeepScreenOn.wanted(resumed: true, keepAwakeSetting: true, recording: recording, ridingShown: true),
                   holdOrientation: RidingRotation.locks(settings.string(forKey: RidingRotation.KEY)))
        if next != snapshot { snapshot = next }
        pumpLock()
        onRefresh?(now)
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

    private func status(_ n: inout RidingSnapshot, ready: Bool, linkUp: Bool, phase: ScooterConnection.Phase?, mode: String?,
                        recordingMs: Int64?, now: Int64, wallNow: Int64) {
        let reconnecting = !ready && phase.map { p -> Bool in
            switch p {
            case .reconnecting, .connecting, .searching, .checkingOwner, .opening, .waitingForBluetooth: return true
            default: return false
            }
        } ?? false
        let link = RidingFocus.link(ready: ready, reconnecting: reconnecting)
        n.connectedTone = link == .CONNECTED
        switch link {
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
        let look = RecordingPill.look(recordingMs, link, savedAgoMs: savedAgo, automatic: false, off: false)
        n.pillLook = look
        n.pulses = RecordingPill.pulses(look, motionEnabled: !RidingModel.reduceMotion())
        if look == .SAVED {
            n.statusRungs = [TextCatalog.string("riding_status_ride_saved"), TextCatalog.string("riding_status_ride_saved_short")]
            n.statusSpoken = RecordingPill.savedSpokenText(automatic: false, connection: n.statusSpoken)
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
        }
    }

    private func speedLast(_ n: inout RidingSnapshot, now: Int64, units: String) {
        let speed = session.values.speed(now)
        guard speed.kmh == nil, let last = speed.lastKmh else { return }
        let figure = RidingShownFormat.quantity(RidingShownFormat.decimal(RidingFocus.distance(last, units), 1), RidingShownFormat.speedUnit(units))
        n.speedLast = TextCatalog.string("riding_speed_last", figure)
    }

    private func power(_ n: inout RidingSnapshot, now: Int64) {
        let p = session.values.power(now)
        let scale = session.values.scale
        n.scaleDrawW = scale.drawW
        n.scaleRegenW = scale.regenW
        var shown = RidingShown()
        shown.rungs = [TextCatalog.string("riding_label_power")]
        guard let watts = p.watts else {
            shown.main = RidingShownFormat.noValue
            shown.tone = .dim; shown.unitTone = .dim; shown.missing = true
            n.power = shown
            n.powerCaption = TextCatalog.string("riding_power_draw_peak_short")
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
        n.powerCaption = inferred ? TextCatalog.string("riding_power_unknown") : caption ?? brief
        n.barWatts = watts
        n.barRegen = p.direction.regen
    }

    struct PowerCaptions: RidingPowerCue.Captions {
        func unknown() -> String { TextCatalog.string("riding_power_unknown") }
        func peak(regen: Bool, watts: Int64) -> String {
            TextCatalog.string(regen ? "riding_power_regen_peak" : "riding_power_draw_peak", TextCatalog.string("fmt_quantity", String(watts), "W"))
        }
    }

    // MARK: night

    private func nightNow(_ wallNow: Int64) -> NightSchedule.State {
        let tz = zone()
        let place = RidingNight.place(rideArea: nil, areaSetting: settings.string(forKey: NightSchedule.AREA_KEY), zoneId: tz.identifier, table: zoneTable)
        let start = settings.object(forKey: NightSchedule.START_KEY) as? Int
        let end = settings.object(forKey: NightSchedule.END_KEY) as? Int
        return RidingNight.state(mode: settings.string(forKey: NightSchedule.MODE_KEY), schedule: settings.string(forKey: NightSchedule.SCHEDULE_KEY),
                                 startMin: start, endMin: end, place: place, zone: tz, nowMs: wallNow)
    }

    /// The moon: night vision on or off until the next scheduled switch (NightSchedule.tap).
    func toggleNight() {
        guard !closed else { return }
        override = NightSchedule.tap(nightState, shown: snapshot.night)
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
        case RidingFrames.START: _ = app.rides.start()
        case RidingFrames.STOP: _ = app.rides.stop()
        default: break
        }
        refresh()
    }

    /// The brightness slider's − and + (this screen's look only).
    func brightnessStep(_ delta: Int) {
        brightness.step(delta, clock.nowMs)
        refresh()
    }

    /// The tune disc: the picker opens only while the stopped controls show.
    func openPicker() -> Bool { picker.open(allowed: snapshot.stoppedShown && !closed) }
    func pickerDismissed() { picker.dismissed() }
    #if DEBUG
    /// Renders: the tune menu opened as the rider would (only where the stopped controls allow it).
    @Published var editorRequested = false
    func showEditorForRender() { if openPicker() { editorRequested = true } }
    #endif

    /// A frame chosen in the picker (saved at once for this scooter, below the menu's close speed).
    func choose(_ frameId: String) {
        let now = clock.nowMs
        guard picker.accept(speedKmh: liveKmh(app?.connection?.session, now: now)) else { return }
        let edited = config.layout()
        if RidingFrames.choose(edited, frameId) {
            config.save(edited)
            layout = edited
            chipFits = [:]
            refresh()
        }
    }

    /// The layout as edited in the editor (saved through RidingConfig with Android's bytes).
    func save(_ edited: RidingLayout) {
        let now = clock.nowMs
        guard picker.accept(speedKmh: liveKmh(app?.connection?.session, now: now)) else { return }
        guard edited.toJson() != config.layout().toJson() else { return }
        config.save(edited)
        layout = config.layout()
        chipFits = [:]
        refresh()
    }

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
