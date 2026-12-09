// Port of ChargeSessionStore.java's running recording: start (by hand or automatically, with the label marks in its id),
// fresh paired samples every SAMPLE_INTERVAL_MS with Android's gap and spike rules, schedule and charger pauses, the
// relabel and detection audit, and the stop with the automatic keep rule. It writes Android's journal byte for byte.
// Free of Bluetooth and screens: the caller passes each Frame and the clocks. ChargeCapture (below) is the service's
// per-tick decision (ScooterService.updateChargeCapture) on top of it.
//
// Not thread-safe: use from one queue, with its ChargeLibrary.
import Foundation

public final class ChargeRecorder {
    public typealias Store = ChargeSessionStore
    public let library: ChargeLibrary
    /// A new recording's random id (Java's UUID.randomUUID().toString(): lower-case). Tests replace it.
    public var newId: () -> String = { UUID().uuidString.lowercased() }

    private var active: URL?
    public private(set) var profile: String?
    public private(set) var charger: Store.Charger?
    private var source: Store.LabelSource?
    private var firstSoc = Double.nan
    private var startWall: Int64 = 0, startMono: Int64 = 0, lastWriteMono: Int64 = 0, lastElectricalMono: Int64 = 0
    private var lastFresh: Int64 = 0, pauseGraceUntilMono: Int64 = 0, pausedSinceMono: Int64 = 0
    private var lastSoc: Double?, lastPower: Double?, lastVoltage: Double?
    private var samples = 0, pauses = 0
    private var gap = false, isPaused = false, isChargerPaused = false
    private var candidatePower = 0.0, candidateVoltage = 0.0
    private var candidateMono: Int64 = 0, candidateElectricalMono: Int64 = 0
    private var candidateSamples = 0

    public init(library: ChargeLibrary) { self.library = library }

    /// How the last recording ended (a stop asked for, or LIMIT from a sample or pause) and whether it was kept.
    public private(set) var lastStop: (reason: Store.Stop, kept: Bool)?

    public var isActive: Bool { active != nil }
    /// The running journal's id, or nil.
    public var activeId: String? { active.map { String($0.lastPathComponent.dropLast(".active".count)) } }
    public var sampleCount: Int { samples }
    public var lastFreshMono: Int64 { lastFresh }
    public var startedMono: Int64 { startMono }
    /// Nil for a manual recording or none.
    public var labelSource: Store.LabelSource? { active == nil ? nil : source }
    public var automatic: Bool { active != nil && source != nil }
    public var paused: Bool { isPaused }
    public var chargerPaused: Bool { isPaused && isChargerPaused }
    /// The running automatic recording's audit, or nil.
    public var labelAudit: Store.LabelAudit? { active.flatMap { Store.labelAudit($0.lastPathComponent) } }

    // MARK: - Start

    /// A recording started by hand.
    public func start(profile: String, charger: Store.Charger, wall: Int64, mono: Int64) throws {
        try begin(profile, charger, nil, audit: false, setting: nil, detected: nil, baseline: false, wall: wall, mono: mono)
    }

    /// An automatic recording. With `audit` (Volt 2.0.1 and later), its id also records the charger setting at the start
    /// (nil: Automatic) and detection's family (a DETECTED start's own charger unless given), and whether it is the
    /// scooter's stock baseline (a GUESS with nothing detected only).
    public func startAutomatic(profile: String, charger: Store.Charger, source: Store.LabelSource, audit: Bool = true,
                               setting: Store.Charger? = nil, detected: Store.Charger?? = .none, baseline: Bool = false,
                               wall: Int64, mono: Int64) throws {
        let family: Store.Charger? = detected ?? (source == .detected ? charger : nil)
        if baseline && (source != .guess || family != nil) { throw ChargeLibraryError.recording("Invalid baseline") }
        try begin(profile, charger, source, audit: audit, setting: setting, detected: family, baseline: baseline, wall: wall, mono: mono)
    }

    private func begin(_ profile: String, _ charger: Store.Charger, _ source: Store.LabelSource?, audit: Bool, setting: Store.Charger?,
                       detected: Store.Charger?, baseline: Bool, wall: Int64, mono: Int64) throws {
        if active != nil { throw ChargeLibraryError.recording("A charge capture is already active") }
        if !ChargeJava.validProfile(profile) || wall <= 0 || mono <= 0 || wall > Int64.max - Store.MAX_SESSION_MS
            || mono > Int64.max - Store.MAX_SESSION_MS { throw ChargeLibraryError.recording("Choose a scooter and charger") }
        var id = newId()
        if let source {
            id = Store.automaticId(id, source)
            if audit { id = Store.auditId(id, setting, detected) }
            if audit && baseline { id = Store.baselineId(id) }
        }
        let file = library.url(id + ".active")
        try ChargeLibrary.append(file, "charge-v2,\(profile),\(charger.rawValue),\(wall),\(mono)\n")
        active = file; self.profile = profile; self.charger = charger; self.source = source; startWall = wall; startMono = mono
        lastFresh = mono; pauseGraceUntilMono = 0
        library.activeName = file.lastPathComponent; library.activeProfile = profile
        lastWriteMono = 0; lastElectricalMono = 0; lastSoc = nil; lastPower = nil; lastVoltage = nil; firstSoc = .nan; samples = 0
        gap = true; isPaused = false; pauses = 0
        resetElectricalCandidate()
    }

    /// Drops a running recording without saving it (a start whose first sample was refused): its journal is removed.
    func abandon() {
        guard let file = active else { return }
        try? FileManager.default.removeItem(at: file)
        reset()
    }
    /// After a stop that threw, nothing stays running.
    func abandonIfStillActive() { if active != nil { reset() } }
    private func reset() {
        active = nil; profile = nil; charger = nil; source = nil
        library.activeName = nil; library.activeProfile = nil
        isPaused = false; isChargerPaused = false; resetElectricalCandidate()
    }

    // MARK: - Labels

    /// A journal's header line rewritten (the charger on a relabel, the scooter on a restore); nil when it is no header.
    static func rewriteHeader(_ bytes: Data, _ change: (inout [String]) -> Void) -> Data? {
        let raw = [UInt8](bytes)
        var end = 0
        while end < raw.count && end <= 512 && raw[end] != 0x0a { end += 1 }
        if end >= raw.count || end > 512 { return nil }
        var header = String(decoding: raw[0..<end], as: UTF8.self).components(separatedBy: ",")
        if header.count != 5 { return nil }
        change(&header)
        var out = Data(header.joined(separator: ",").utf8)
        out.append(contentsOf: raw[end...])
        return out
    }

    /// Changes a running automatic recording's charger label and how it was chosen. auditDetection false leaves the
    /// audit's detected family as it is.
    @discardableResult
    public func relabel(_ to: Store.Charger, _ newSource: Store.LabelSource, auditDetection: Bool = true) throws -> Bool {
        guard let file = active, source != nil else { return false }
        var current = file
        if to != charger {
            guard let bytes = try? Data(contentsOf: current), let rewritten = Self.rewriteHeader(bytes, { $0[2] = to.rawValue }) else { return false }
            let temporary = library.url(current.lastPathComponent + ".mapping")
            guard FileManager.default.createFile(atPath: temporary.path, contents: rewritten) else { return false }
            #if canImport(Darwin)
            do { _ = try FileManager.default.replaceItemAt(current, withItemAt: temporary) } catch { try? FileManager.default.removeItem(at: temporary); return false }
            #else
            guard LinuxTestFiles.replace(current, with: temporary) else { try? FileManager.default.removeItem(at: temporary); return false }   // Linux CI only
            #endif
            charger = to
        }
        var id = Store.automaticId(current.lastPathComponent, newSource)
        if let audit = Store.labelAudit(id) {
            if newSource == .detected && auditDetection { id = Store.auditId(id, audit.setting, to) }
            else if audit.baseline && newSource != .guess { id = Store.auditId(id, audit.setting, audit.detected) }
        }
        let renamed = library.url(id + ".active")
        if renamed != current {
            if ChargeLibrary.exists(renamed) { return true }
            do { try FileManager.default.moveItem(at: current, to: renamed) } catch { return true }
            current = renamed
        }
        active = current; library.activeName = current.lastPathComponent; source = newSource
        return true
    }

    /// Records in a running automatic recording's id the family charger detection has settled on.
    public func noteDetected(_ detected: Store.Charger?) {
        guard let file = active, source != nil, let detected, let audit = Store.labelAudit(file.lastPathComponent), audit.detected != detected else { return }
        let renamed = library.url(Store.auditId(file.lastPathComponent, audit.setting, detected) + ".active")
        if !ChargeLibrary.exists(renamed), (try? FileManager.default.moveItem(at: file, to: renamed)) != nil {
            active = renamed; library.activeName = renamed.lastPathComponent
        }
    }

    // MARK: - Samples

    /// Returns true only for a newly committed, fresh paired sample. Rejected samples break continuity.
    @discardableResult
    public func sample(_ frame: Store.Frame?, estimate: Store.Estimate? = nil) throws -> Bool {
        try sample(frame, completion: false, estimate: estimate)
    }

    /// A final fresh 100% packet may arrive after charging flips off. It never starts a capture.
    @discardableResult
    public func sampleCompletion(_ frame: Store.Frame?, estimate: Store.Estimate? = nil) throws -> Bool {
        samples > 0 ? try sample(frame, completion: true, estimate: estimate) : false
    }

    private func sample(_ frame: Store.Frame?, completion: Bool, estimate: Store.Estimate?) throws -> Bool {
        guard let file = active else { return false }
        guard let frame, completion ? frame.usableCompletion() : frame.usable() else { gap = true; resetElectricalCandidate(); return false }
        if frame.mono < startMono || frame.mono &- startMono > Store.MAX_SESSION_MS || samples >= Store.MAX_SAMPLES
            || ChargeLibrary.length(file) >= Store.MAX_FILE_BYTES { _ = try stop(.limit); return false }
        let soc = frame.soc!.value!, volts = frame.voltage!.value!, amps = frame.current!.value!
        if frame.voltage!.mono <= lastElectricalMono { return false }
        lastFresh = frame.mono
        if lastWriteMono > 0 && frame.mono &- lastWriteMono < Store.SAMPLE_INTERVAL_MS && soc < 100 { return false }
        let power = volts * amps
        let discontinuity = lastWriteMono > 0 && (frame.mono &- lastWriteMono > Store.MAX_GAP_MS || frame.mono <= lastWriteMono)
        var spike = false
        if let lastPower {
            spike = chMax(abs(power), abs(lastPower)) > 3 * chMin(abs(power), abs(lastPower)) && abs(power - lastPower) > 50
            // Current falling to zero at the cutoff is expected, unlike an upward electrical spike.
            if completion && abs(power) <= abs(lastPower) { spike = false }
        }
        if let lastVoltage, abs(volts - lastVoltage) > 3 { spike = true }
        if spike { gap = true; if !confirmElectricalChange(frame, power) { return false } }
        if let lastSoc, soc < lastSoc || soc - lastSoc > 1 { gap = true }
        var temperature: Double?
        if Store.fresh(frame.temperature, frame.mono), let t = frame.temperature?.value, Store.between(t, -40, 100) { temperature = t }
        let saved = estimate ?? ChargingEstimate.recordingSnapshot(nil)
        func csv(_ value: Double?) -> String { value.map(ChargeJava.double) ?? "" }
        let line = "s,\(frame.wall),\(frame.mono)," + ChargeJava.double(soc) + "," + ChargeJava.double(volts) + "," + ChargeJava.double(amps)
            + "," + ChargeJava.double(power) + "," + csv(temperature) + "," + (gap || discontinuity ? "1" : "0") + "," + saved.version
            + "," + csv(saved.remainingMinutesToFull) + "," + csv(saved.remainingMinutesToLimit) + "," + csv(saved.targetPercent)
            + "," + (saved.fullSource?.rawValue ?? "") + "," + (saved.limitSource?.rawValue ?? "") + ",\(saved.learnedSessions)\n"
        try ChargeLibrary.append(file, line)
        if samples == 0 { firstSoc = soc }
        samples += 1; lastWriteMono = frame.mono; lastElectricalMono = frame.voltage!.mono
        lastSoc = soc; lastPower = power; lastVoltage = volts; gap = false
        resetElectricalCandidate()
        return true
    }

    /// An isolated spike stays excluded, but a sustained new charging level is confirmed by three compatible, independent
    /// measurements at the recording cadence, within 25% (or 25 W) and 1 V of the first candidate.
    private func confirmElectricalChange(_ frame: Store.Frame, _ power: Double) -> Bool {
        let volts = frame.voltage!.value!, electrical = frame.voltage!.mono
        if candidateSamples > 0 && (frame.mono < candidateMono || frame.mono &- candidateMono > Store.MAX_GAP_MS
            || electrical < candidateElectricalMono || abs(power - candidatePower) > chMax(25, abs(candidatePower) * 0.25)
            || abs(volts - candidateVoltage) > 1) { resetElectricalCandidate() }
        if candidateSamples == 0 {
            candidatePower = power; candidateVoltage = volts; candidateSamples = 1
            candidateMono = frame.mono; candidateElectricalMono = electrical
            return false
        }
        if electrical == candidateElectricalMono || frame.mono &- candidateMono < Store.SAMPLE_INTERVAL_MS { return false }
        candidateMono = frame.mono; candidateElectricalMono = electrical
        candidateSamples += 1
        return candidateSamples >= 3
    }
    private func resetElectricalCandidate() { candidateSamples = 0; candidateMono = 0; candidateElectricalMono = 0 }

    /// A new observed segment must not be compared with electrical values from before a loss.
    public func markGap() { gap = true; lastPower = nil; lastVoltage = nil; resetElectricalCandidate() }

    // MARK: - Pauses

    /// Volt's own charging schedule holds current off until its start ("p,…,1").
    public func pause(wall: Int64, mono: Int64) throws { try pause(wall, mono, charger: false) }

    private func pause(_ wall: Int64, _ mono: Int64, charger: Bool) throws {
        guard let file = active, !isPaused else { return }
        if pauses >= Store.MAX_PAUSES || wall <= 0 || mono < startMono { _ = try stop(.limit); return }
        try ChargeLibrary.append(file, "p,\(wall),\(mono),\(charger ? "2" : "1")\n")
        isPaused = true; isChargerPaused = charger; pausedSinceMono = mono; pauses += 1
        lastFresh = Swift.max(lastFresh, mono); markGap()
    }

    /// A fresh charging=off reading below 99% with no schedule holding current off: the first opens a charger pause;
    /// later ones keep it alive until maxMs, then the recording should end.
    public func chargerStopped(wall: Int64, mono: Int64, maxMs: Int64 = ChargeSessionStore.CHARGER_PAUSE_MAX_MS) throws -> Store.ChargerOff {
        if active == nil { return .ended }
        if !isPaused { try pause(wall, mono, charger: true); return active == nil ? .ended : .paused }
        if !isChargerPaused || mono &- pausedSinceMono >= maxMs { return .ended }
        heartbeat(mono: mono)
        return .waiting
    }

    /// scheduled: Volt's own plan is holding current off now; an open pause keeps holding for PAUSE_RELEASE_GRACE_MS after.
    public func holdsSchedulePause(_ scheduled: Bool, mono: Int64) -> Bool {
        if scheduled { pauseGraceUntilMono = mono &+ Store.PAUSE_RELEASE_GRACE_MS; return true }
        return active != nil && isPaused && mono < pauseGraceUntilMono
    }

    /// Fresh not-charging readings keep a paused capture alive; nothing is sampled.
    public func heartbeat(mono: Int64) { if active != nil && isPaused && mono > lastFresh { lastFresh = mono } }

    public func resume(wall: Int64, mono: Int64) throws {
        guard let file = active, isPaused else { return }
        try ChargeLibrary.append(file, "p,\(wall),\(mono),0\n")
        isPaused = false; isChargerPaused = false; lastFresh = Swift.max(lastFresh, mono); markGap()
    }

    // MARK: - Stop

    /// Ends the recording. Returns whether it was kept: an automatic recording the rules judge too short is deleted.
    @discardableResult
    public func stop(_ reason: Store.Stop) throws -> Bool {
        guard let file = active else { return false }
        let automatic = source != nil
        let kept = !automatic || samples > 0 && library.rules(lastWriteMono &- startMono, lastSoc! - firstSoc)
        active = nil; profile = nil; charger = nil; source = nil
        library.activeName = nil; library.activeProfile = nil
        // Cleared before any write, so a stop that throws never leaves the recorder reporting a pause (#985).
        let wasPaused = isPaused
        isPaused = false; isChargerPaused = false; resetElectricalCandidate()
        // A sample or pause line a failed write cut short (the capture stops with ERROR on any write failure): repaired
        // first, as startup recovery does, so the lines below never join it. Kept when it reads as a whole line that only
        // lost its newline, cut off otherwise. A clean journal costs a one-byte read. With no room even for the newline,
        // this throws and the journal stays open on disk: the next start repairs and ends it INTERRUPTED (Android #985).
        try ChargeLibrary.repairTail(file)
        // Close an open schedule pause at its last fresh reading so its length survives the stop. Only while the journal's
        // last pause line is still open: a resume whose write failed after its line (only the newline lost) closed it
        // already, and the repair kept that line; a second closing line would make the recording unreadable (#1000).
        if wasPaused, try ChargeLibrary.pauseOpen(file) {
            try ChargeLibrary.append(file, "p,\(startWall &+ (lastFresh &- startMono)),\(lastFresh),0\n")
        }
        try ChargeLibrary.append(file, "end,\(reason.rawValue)\n")
        let discarded = !kept && (try? FileManager.default.removeItem(at: file)) != nil
        let savedName = String(file.lastPathComponent.dropLast(".active".count)) + ".csv"
        let saved = library.url(savedName)
        if !discarded {
            do { try FileManager.default.moveItem(at: file, to: saved) } catch { throw ChargeLibraryError.recording("Charge could not be finalized") }
        }
        try library.saved(discarded ? nil : savedName)
        let result = !discarded && ChargeLibrary.exists(saved)
        lastStop = (reason, result)
        return result
    }
}
