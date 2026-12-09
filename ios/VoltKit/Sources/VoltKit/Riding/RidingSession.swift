// Port of RidingSession.java: one open riding mode, its live values, the live range ("Range at this pace") and the
// battery band, kept across rebuilds. Clock-free: every call takes the monotonic time. It only reads telemetry: it never
// asks the scooter for anything, never starts a recording and never touches the lock.

public final class RidingSession {
    public let profileId: String
    public let values: RidingValues
    public let openedMs: Int64
    /// A counter that falls by at least this much has restarted; a smaller fall is rounding.
    public static let COUNTER_RESET_KM = 1.0
    private let estimator = LiveRangeEstimator()
    private let readout = RangeReadout()
    private var rangeValue: RangeReadout.Value?
    private var fedMs: Int64 = -1
    private var band: RidingValues.Band?
    private var bandDropped = false, priorIsSet = false, isClosed = false
    private var prior: LiveRangeEstimator.Prior?
    /// The learned model's counts, for Range at this pace's still-learning sheet (RangeLearning); nil before its answer.
    private var learningProgress: RangeLearning.Progress?
    /// This riding mode has had a power reading from the scooter.
    private var powerWasSeen = false
    /// When this riding mode first had a battery reading from the scooter; -1 before one.
    private var batteryFirstMs: Int64 = -1
    /// The ride history's revision (ScooterService.learnedRangeRevision) when the learned counts were last asked for;
    /// nil before the first look.
    private var learnedRevision: Int?
    private var recordingKm: Double?
    private var bankedKm = 0.0
    private var baseKm = Double.nan, peakKm = Double.nan
    private var fromRecording = false
    private var wholeKm = false
    private var tripSeenKm = Double.nan
    private var tripSeenWhole = false
    private let speed: RidingSpeed
    private let autoEnds: Int64
    private var linkSeen = false
    private var leave: RidingLink.Leave?
    /// The stopped controls' gate, kept across rebuilds so a rotation doesn't restart its 2 s hide.
    public let stoppedGate = RidingStopped.Gate()

    /// The distance spot: how far since riding mode opened; km nil before the first usable reading.
    public struct Trip: Sendable, Equatable {
        public let km: Double?
        public let fromRecording: Bool
    }

    /// What a recreated riding mode needs to keep counting (RidingSession.Resume).
    public struct Resume {
        let profileId: String
        public let openedMs: Int64
        let bankedKm, baseKm, peakKm, tripSeenKm: Double
        let fromRecording, wholeKm, tripSeenWhole: Bool
        public let speed: [Double]?
        public let autoEnds: Int64
        public let linkSeen: Bool
        let leave: RidingLink.Leave?
        /// Max's held faster peak, the push it was shown over and the last speed shown (RidingValues.heldMax), or nil.
        public var heldMax: [Double]? = nil

        public func distance() -> [Double] {
            [bankedKm, baseKm, peakKm, fromRecording ? 1 : 0, wholeKm ? 1 : 0, tripSeenKm, tripSeenWhole ? 1 : 0]
        }
        public func leaveState() -> [Int64]? { leave?.state() }
        public func autoEnded(_ autoEndsNow: Int64) -> Bool { autoEnds >= 0 && autoEndsNow > autoEnds }
        public func lostOnReturn(_ now: RidingLink.Now, recording: Bool, elapsedMs: Int64) -> Bool {
            RidingLink.lost(linkSeen: linkSeen, leave: leave, now: now, recording: recording, elapsedMs: elapsedMs)
        }
        /// Rebuilds saved state, or nil for anything this app can't have saved.
        public static func of(_ profileId: String?, _ openedMs: Int64, _ distance: [Double]?, speed: [Double]? = nil, autoEnds: Int64 = -1,
                              linkSeen: Bool = false, leave: [Int64]? = nil, heldMax: [Double]? = nil) -> Resume? {
            guard let profileId, openedMs >= 0, let distance, distance.count == 7, distance[0].isFinite, distance[0] >= 0 else { return nil }
            let left = RidingLink.Leave.of(leave)
            if leave != nil && left == nil { return nil }
            return Resume(profileId: profileId, openedMs: openedMs, bankedKm: distance[0], baseKm: distance[1], peakKm: distance[2],
                          tripSeenKm: distance[5], fromRecording: distance[3] != 0, wholeKm: distance[4] != 0, tripSeenWhole: distance[6] != 0,
                          speed: speed, autoEnds: autoEnds, linkSeen: linkSeen, leave: left, heldMax: heldMax)
        }
        /// Restoring a saved riding mode: true when it should show Home instead.
        public static func restoresHome(_ resume: Resume?, autoEndsNow: Int64, now: RidingLink.Now, recording: Bool, elapsedMs: Int64) -> Bool {
            guard let resume else { return false }
            return resume.autoEnded(autoEndsNow) || resume.lostOnReturn(now, recording: recording, elapsedMs: elapsedMs)
        }
    }

    /// `following`: what Telemetry is feeding; it wins over what was saved when it is this same riding mode.
    public init(profileId: String?, scale: RidingValues.PowerScale?, nowMs: Int64, resume: Resume? = nil, autoEndsNow: Int64 = 0,
                following: RidingSpeed? = nil) {
        self.profileId = profileId ?? ""
        values = RidingValues(scale ?? RidingValues.PowerScale())
        let resumes = resume != nil && self.profileId == resume!.profileId && resume!.openedMs <= nowMs
        openedMs = resumes ? resume!.openedMs : nowMs
        // Max's held faster peak: never from before this riding mode opened, and with the last speed shown kept across a
        // rebuild (Android #1027).
        values.opened(openedMs)
        if resumes { values.heldMax(resume!.heldMax, nowMs) }
        if resumes, let r = resume {
            bankedKm = r.bankedKm; baseKm = r.baseKm; peakKm = r.peakKm; fromRecording = r.fromRecording; wholeKm = r.wholeKm
            tripSeenKm = r.tripSeenKm; tripSeenWhole = r.tripSeenWhole; linkSeen = r.linkSeen
        }
        if !resumes { speed = RidingSpeed(openedMs: openedMs) }
        else if let following, following.openedMs == openedMs { speed = following }
        else { speed = RidingSpeed(openedMs: openedMs, saved: resume!.speed, nowMs: nowMs) }
        autoEnds = resumes && resume!.autoEnds >= 0 ? resume!.autoEnds : autoEndsNow
    }

    /// Ride time: since this riding mode opened, on the phone's monotonic clock.
    public func rideTimeMs(_ nowMs: Int64) -> Int64 { Swift.max(0, nowMs - openedMs) }

    public func resume() -> Resume {
        Resume(profileId: profileId, openedMs: openedMs, bankedKm: bankedKm, baseKm: baseKm, peakKm: peakKm, tripSeenKm: tripSeenKm,
               fromRecording: fromRecording, wholeKm: wholeKm, tripSeenWhole: tripSeenWhole, speed: speed.state(), autoEnds: autoEnds,
               linkSeen: linkSeen, leave: leave, heldMax: values.heldMax())
    }

    public func autoEnded(_ autoEndsNow: Int64) -> Bool { autoEndsNow > autoEnds }
    public func observeLink(connected: Bool) { if connected && leave == nil { linkSeen = true } }
    /// Volt went off screen; the first call of a leave counts.
    public func left(_ now: RidingLink.Now, elapsedMs: Int64) {
        if leave != nil { return }
        observeLink(connected: now.connected)
        leave = RidingLink.Leave(now, elapsedMs: elapsedMs)
    }
    public var away: Bool { leave != nil }
    /// Volt is back on screen: true when riding mode should close to Home. Ends the leave either way.
    public func lostOnReturn(_ now: RidingLink.Now, recording: Bool, elapsedMs: Int64) -> Bool {
        let lost = RidingLink.lost(linkSeen: linkSeen, leave: leave, now: now, recording: recording, elapsedMs: elapsedMs)
        leave = nil
        return lost
    }

    public func maxKmh() -> Double? { speed.maxKmh() }
    public func averageKmh() -> Double? { speed.averageKmh() }
    /// What Telemetry feeds while this riding mode is open.
    public func speedCollector() -> RidingSpeed { speed }

    /// The recording's distance so far (nil without one); the next feed folds it in.
    public func setRecordingKm(_ km: Double?) { recordingKm = km.flatMap { $0.isFinite ? $0 : nil } }

    /// How far since this riding mode opened. Never negative.
    public func trip() -> Trip { Trip(km: peakKm.isNaN ? nil : bankedKm + peakKm - baseKm, fromRecording: fromRecording) }

    private func trackDistance(_ nowMs: Int64) {
        let recording = recordingKm != nil && values.recordingTimeMs(nowMs) != nil
        let r = values.reading(RidingValues.TRIP_KM_KEY, nowMs)
        let tripWhole = r != nil && r!.sourceCmd != RidingValues.EXPANDED_RIDE_REPORT
        var km: Double
        var whole = false
        if recording { km = recordingKm! }
        else {
            guard let r else { return }
            if r.stale && r.updatedMs < openedMs { return }
            km = r.value
            whole = tripWhole
        }
        if km < 0 { return }
        if peakKm.isNaN { baseKm = km; peakKm = km; fromRecording = recording; wholeKm = whole }
        else if recording != fromRecording || peakKm - km >= RidingSession.COUNTER_RESET_KM {
            bankedKm += peakKm - baseKm + unseenTripKm(r)
            baseKm = km; peakKm = km
            fromRecording = recording
            wholeKm = whole
        } else if wholeKm && !whole {
            bankedKm += peakKm - baseKm + Swift.max(0, km - peakKm - 1)
            baseKm = km; peakKm = km
            wholeKm = false
        } else { peakKm = Swift.max(peakKm, km) }
        if let r, !(r.value < 0 || recording && r.stale) { tripSeenKm = r.value } else { tripSeenKm = .nan }
        tripSeenWhole = tripWhole
    }

    private func trackSpeed(_ nowMs: Int64) {
        guard let r = values.reading(RidingValues.SPEED_KEY, nowMs) else { return }
        if r.stale && r.updatedMs < openedMs { return }
        speed.accept(r.value, r.updatedMs)
    }

    private func unseenTripKm(_ trip: RidingValues.Reading?) -> Double {
        guard let trip, trip.value >= 0, !tripSeenKm.isNaN else { return 0 }
        return Swift.max(0, trip.value - tripSeenKm - (tripSeenWhole ? 1 : 0))
    }

    /// The learned model's battery table and starting energy per km; nil leaves the live range without a model.
    public func setPrior(_ prior: LiveRangeEstimator.Prior?) { self.prior = prior; estimator.reset(prior); priorIsSet = true }
    public func learnedKm(_ batteryPercent: Double?) -> Double? { prior?.learnedKm(batteryPercent) }
    public var priorSet: Bool { priorIsSet }
    /// Range at this pace runs on Volt's live energy model, or will once the learned prior lands.
    public var paceModel: Bool { !priorIsSet || prior != nil && prior!.energy }

    /// Asks once for the learned model's prior; it lands unless the session closed, has one, or the scooter changed.
    public func requestPrior(_ request: (@escaping (LiveRangeEstimator.Prior?) -> Void) -> Void, activeProfile: @escaping () -> String?) {
        request { [weak self] prior in
            guard let self, !self.isClosed, !self.priorIsSet, self.profileId == activeProfile() else { return }
            self.setPrior(prior)
        }
    }
    /// The learned result's counts for Range at this pace's "?" (RangeLearning), kept under requestPrior's rule: call it
    /// with the answer just before handing its prior to requestPrior's callback, so the two land together or not at all.
    public func noteLearned(_ result: LearnedRangeEstimate.Result?, activeProfile: () -> String?) {
        noteLearned(progress: RangeLearning.Progress.of(result), activeProfile: activeProfile)
    }

    /// The same with the counts already taken from the result (renders hand a made-up one), under the same rule.
    public func noteLearned(progress: RangeLearning.Progress?, activeProfile: () -> String?) {
        if isClosed || priorIsSet || profileId != activeProfile() { return }
        learningProgress = progress
    }

    /// Whether the learned counts should be asked for again: the ride history changed (ScooterService.
    /// learnedRangeRevision, which a recording's stop moves) since they were last asked for. The first look only notes
    /// the revision, as riding mode's opening request is already on its way (council 2.0.8 P3: a ride recorded and
    /// stopped from riding mode).
    public func relearnDue(_ revision: Int) -> Bool {
        if learnedRevision == revision { return false }
        let due = learnedRevision != nil
        learnedRevision = revision
        return due && !isClosed
    }

    /// A fresh learned answer for this open riding mode, after the ride history changed: its counts replace the old
    /// ones, so the "?" sheet's countdown follows a ride just recorded. Only after the opening answer has landed (until
    /// then that one is still coming, from the changed history), only for this scooter, and never once closed. A result
    /// that now has the live energy model takes the place of a prior without one, so Range at this pace starts at once;
    /// an energy prior already running is kept.
    public func relearned(_ result: LearnedRangeEstimate.Result?) {
        guard !isClosed, priorIsSet, let result, profileId == result.profileId else { return }
        learningProgress = RangeLearning.Progress.of(result)
        let fresh = LiveRangeEstimator.Prior.of(result)
        if prior == nil || !prior!.energy, let fresh, fresh.energy { setPrior(fresh) }
    }

    /// The learned model's counts, or nil before its answer (or with a synthetic prior).
    public var learning: RangeLearning.Progress? { learningProgress }
    /// Whether this riding mode has had a power reading from the scooter.
    public var powerSeen: Bool { powerWasSeen }
    /// Battery readings have come for RangeLearning.noPowerWaitMs with no power reading: the scooter reports none.
    /// Never on the first battery reading, which can land before the first power reading (council 2.0.8 P3).
    public func powerMissing(_ nowMs: Int64) -> Bool {
        guard !powerWasSeen, batteryFirstMs >= 0 else { return false }
        return nowMs - batteryFirstMs >= RangeLearning.noPowerWaitMs(values.intervalMs(RidingValues.POWER_KEY))
    }

    public func close() { isClosed = true }
    public var closed: Bool { isClosed }

    /// Feeds a telemetry snapshot (units "mi", "km" or "dual"; tenths: the range's tenths).
    public func feed(_ metrics: [Metric], nowMs: Int64, charging: Bool, units: String, tenths: Bool) {
        values.update(metrics)
        if values.reading(RidingValues.POWER_KEY, nowMs) != nil { powerWasSeen = true }
        if batteryFirstMs < 0 && values.reading(RidingValues.BATTERY_KEY, nowMs) != nil { batteryFirstMs = nowMs }
        trackDistance(nowMs)
        trackSpeed(nowMs)
        var newest: Int64 = -1
        for key in [RidingValues.SPEED_KEY, RidingValues.POWER_KEY, RidingValues.BATTERY_KEY] {
            if let r = values.reading(key, nowMs) { newest = Swift.max(newest, r.updatedMs) }
        }
        if newest > fedMs {
            let s = values.speed(nowMs)
            let p = values.power(nowMs)
            let battery = values.reading(RidingValues.BATTERY_KEY, nowMs)
            let odometer = values.reading("odometer_km", nowMs)
            let soc: Double? = battery == nil || battery!.stale ? nil : battery!.value
            estimator.accept(monoMs: newest, speedKmh: s.kmh, powerW: p.countedWatts, socPercent: soc, odometerKm: odometer?.value, charging: charging)
            fedMs = newest
        }
        rangeValue = readout.update(estimator.snapshot(nowMs), units: units, tenths: tenths)
        let now = values.batteryBand(nowMs)
        if RidingSession.droppedBand(band, now) { bandDropped = true }
        if let now { band = now }
    }

    /// RidingFocus.droppedBand: the battery fell into a lower band.
    public static func droppedBand(_ before: RidingValues.Band?, _ now: RidingValues.Band?) -> Bool {
        guard let before, let now else { return false }
        return now.rawValue > before.rawValue
    }

    /// The live range readout, or nil before the first feed.
    public func range() -> RangeReadout.Value? { rangeValue }
    /// True once after the battery dropped into a lower band.
    public func takeBandDrop() -> Bool { let dropped = bandDropped; bandDropped = false; return dropped }

    /// When the newest reading riding mode uses was measured, or -1 before any.
    public func lastReadingMs(_ nowMs: Int64) -> Int64 {
        var newest: Int64 = -1
        for key in RidingValues.KEYS { if let r = values.reading(key, nowMs) { newest = Swift.max(newest, r.updatedMs) } }
        return newest
    }
}
