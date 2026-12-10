// The ride store on disk: RideStore.java's instance side (the journal files, recovery of an unfinished journal, the
// recording calls, rename, notes, list, get, delete, the short-ride rule's discard with Undo) under a folder the caller
// gives. Each ride is <uuid>.csv in Android's exact format (RideJournal), so a journal moves between the two phones
// unchanged. The maths is RideStore's (RideStore.swift). Finished rides' summaries and chart previews are cached in
// memory, keyed by the journal's length and modified time (RideStore's analysisCache, previews capped at PREVIEW_CAP),
// and, given a `summaryDirectory`, saved on disk (RideSummaryStore) so a new process reads a few hundred bytes per ride
// instead of replaying every journal. Not ported: exports, backups and the phone track's files (the caller passes those
// to stop/restoreHeld). Not thread-safe: call it from one queue (the saved summaries' writes run on their own queue).
import Foundation

public final class RideLibrary {
    public let directory: URL
    private let files = FileManager.default
    private let makeId: () -> String
    private(set) var active: RideStore.Accumulator?
    /// What the recovered ride's journal showed at its tail, before the RECOVER row: whether the link was already down
    /// (a gap still open) and the last speed read. Nil when no ride was recovered at this open.
    public struct RecoveredTail: Sendable, Equatable {
        public let linkDown: Bool
        public let lastSpeedKmh: Double?
        /// What opened the last gap, when the recorder said (gapKind): a loss (RideAutoStopPolicy.Loss's raw value),
        /// `RecoveredTail.serviceEnded` for Volt going away while the link was up, or nil (not said, or an older journal).
        public let gapKind: String?
        public init(linkDown: Bool, lastSpeedKmh: Double?, gapKind: String? = nil) {
            self.linkDown = linkDown; self.lastSpeedKmh = lastSpeedKmh; self.gapKind = gapKind
        }
        public static let serviceEnded = "SERVICE_ENDED"
    }
    /// iPhone-only: the open gap's kind beside the journal (Android's GAP row says "Bluetooth disconnected" for every
    /// loss, so the journal can't): "<ride id>,<kind>" in this file while a gap the recorder named is open.
    private var gapKindFile: URL { directory.appendingPathComponent(".recording-gap") }
    private var gapKindWritten = false
    public private(set) var recoveredTail: RecoveredTail?
    /// The recording's last row (wall and monotonic times as the journal has them), or nil with none recording.
    public var activeLast: (wall: Int64, mono: Int64)? { active.map { ($0.lastWall, $0.lastMono) } }
    private var defaultDirection = RideStore.CurrentDirection.UNCONFIRMED
    /// Finished journals' analyses by id (RideStore.analysisCache): the summary always, the preview until trimmed.
    private var cache: [String: CachedAnalysis] = [:]
    private var useClock = 0, cachedPreviews = 0
    /// RideStore.PREVIEW_CAP: past this many previews in memory, the least recently used drop theirs (summaries stay).
    static let previewCap = 128
    /// Saved summaries (RideSummaryStore), or nil: the memory cache alone.
    let index: RideSummaryStore?
    /// Tests: how many journal replays this library has done on its caller's queue.
    private(set) var replays = 0
    /// Where a ride the short-ride rule discards goes for its Undo window (Android always holds one: RideHold).
    public let hold: RideHold
    /// When this library last stopped and saved a ride (the stop's wall time), or -1.
    public private(set) var lastStopWallMs: Int64 = -1
    /// Whether that stop was automatic (parked, went quiet, no motion or charging) rather than the rider's.
    public private(set) var lastStopAutomatic = false
    /// Whether the last stop removed its ride as too short.
    public private(set) var lastStopDiscarded = false
    /// The id of every journal found at load whose STOP row names an automatic end (RideAutoEnds.reconcile).
    public private(set) var automaticStopsAtLoad: [String] = []

    /// Opens (creating it if needed) the folder. An unfinished journal, the newest by its start, is the active ride
    /// again: its unfinished trailing frame is removed and a RECOVER row ("Recorder process restarted") appended, so a
    /// restart never bridges the lost interval with stale readings. `heldDirectory` is where discarded rides wait for Undo
    /// (outside the ride list and backups; by default "rides-held" beside the ride folder, as Android's no-backup
    /// "rides-held"). `makeId` names new rides (a lowercase UUID, as Java's).
    /// Held rides past their Undo day go at open (`nowWallMs`, the wall clock), as Android purges at service start.
    ///
    /// `summaryDirectory` is where finished rides' summaries are saved (RideStore's indexDirectory; nil for none): the app
    /// passes Library/Application Support/rides-index marked isExcludedFromBackup, as Android keeps no_backup/rides-index
    /// out of every backup. Entries for rides with no journal, and leftover temporary files, are pruned there at open, off
    /// the caller's thread.
    public init(directory: URL, heldDirectory: URL? = nil, summaryDirectory: URL? = nil,
                nowWallMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
                makeId: @escaping () -> String = { UUID().uuidString.lowercased() }) throws {
        self.directory = directory
        self.index = summaryDirectory.map { RideSummaryStore(directory: $0, previewPoints: RideStore.maxTrendPoints) }
        self.hold = RideHold(root: heldDirectory ?? directory.deletingLastPathComponent().appendingPathComponent("rides-held", isDirectory: true))
        self.makeId = makeId
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try? hold.prepare()
        hold.purge(nowWallMs: nowWallMs)
        let found = try journals()
        for (id, url) in found {
            // A journal whose tail is STOP and then only whole RENAME rows is finished: its last 16 KB say so and how it
            // ended, and it isn't replayed now (RideStore's deferFinished, as Android's service opens it). get/list
            // replay it when asked.
            if let stop = RideJournal.finishedStop(url) { noteStop(id, stop[14]); continue }
            guard let before = RideFileTime.of(url), let candidate = try? read(url, id: id) else { continue }
            if candidate.stopped {
                noteStop(id, candidate.stopReason)
                // Keep this read (and save it), unless the journal changed meanwhile.
                if let after = RideFileTime.of(url), after == before { cacheFinished(id, before.length, before.modified, candidate) }
            } else if active == nil || candidate.startWall > active!.startWall { active = candidate }
        }
        if let active {
            let url = file(active.id)
            try RideJournal.repair(file: url)
            try write(url, RideJournal.row("RECOVER", active.lastWall, active.lastMono, details: "Recorder process restarted"), append: true)
            let kind = active.gapOpen ? readGapKind(active.id) : nil
            gapKindWritten = files.fileExists(atPath: gapKindFile.path)
            recoveredTail = RecoveredTail(linkDown: active.gapOpen, lastSpeedKmh: active.lastSpeed >= 0 ? active.lastSpeedKmh : nil, gapKind: kind)
            active.recover()
        }
        // No ride recording: a marker left by a kill between STOP and its removal goes now (rides backups refuse a
        // file they don't know in the rides folder).
        if active == nil { try? files.removeItem(at: gapKindFile) }
        index?.prune(Set(found.map { $0.0 }), journalDirectory: directory)
    }

    private func noteStop(_ id: String, _ details: String) {
        if details == RideStore.stopAutoParked || details == RideStore.stopAutoNoMotion || details == RideStore.stopCharging
            || RideStore.isQuietStop(details) { automaticStopsAtLoad.append(id) }
    }

    // ---------------------------------------------------------------- recording

    /// Starts a ride. `timeZone` is the phone's zone id at the start, kept in START's details (time_zone=<id>).
    @discardableResult
    public func start(scooterId: String, label: String, wallMs: Int64, monoMs: Int64, timeZone: String? = nil) throws -> String {
        if active != nil { throw RideLibraryError.alreadyRecording }
        if wallMs < 0 || monoMs < 0 { throw RideLibraryError.invalidClock }
        let id = makeId()
        let candidate = RideStore.Accumulator(id: id, scooterId: scooterId, label: label, wallMs: wallMs, monoMs: monoMs,
                                              direction: defaultDirection)
        let url = try file(checked: id)
        if files.fileExists(atPath: url.path) { throw RideJournal.Failure.rideExists }
        let start = RideJournal.row("START", wallMs, monoMs, key: candidate.scooterId, text: candidate.label,
                                    direction: candidate.direction.rawValue, details: RideJournal.timeZoneDetail(timeZone))
        try write(url, RideJournal.header + start, append: false)
        active = candidate
        fastCut = nil
        return id
    }

    /// One committed sample: every reading in order (Telemetry's metrics, say), keys over 120 characters, secrets and
    /// nil readings left out, at most 160. A key given twice keeps its first place and its last reading, as Java's map.
    ///
    /// `fast`: push-confirmed fast readings (FastRecording), written as FAST rows right after the frame's COMMIT, sorted by
    /// when they landed (RideStore.sample with its List<Fast>). Only readings a reader would count are written
    /// (Accumulator.fast's rule: landed no later than this frame, at most fastMaxAgeMs before it and not before its
    /// segment's first frame, value in range), at most maxFastPerFrame of them (the newest); the rest are dropped. The
    /// frame (BEGIN..COMMIT) is its own write, as before 2.0.9, and is counted only once it is saved; its FAST rows follow
    /// in a second write (appendFast). So a write cut short keeps or loses the frame on disk and in memory alike (Android
    /// #1053 r1, F04). A FAST write that fails loses only that frame's FAST rows, on disk and in memory, and doesn't fail
    /// the sample.
    public func sample(wallMs: Int64, monoMs: Int64, readings: [(key: String, reading: RideJournal.Reading?)],
                       fast: [RideStore.Fast] = []) throws {
        guard let active else { return }
        clearGapKind()
        var order: [String] = []
        var bounded: [String: RideJournal.Reading] = [:]
        for (key, reading) in readings {
            guard key.utf16.count <= 120, !RideJournal.isSecret(key), let reading else { continue }
            if bounded[key] == nil { order.append(key) }
            bounded[key] = reading
            if bounded.count >= RideJournal.maxMetrics { break }
        }
        let frame = String(active.samples + 1)
        var rows = RideJournal.row("BEGIN", wallMs, monoMs, frame: frame, value: String(bounded.count))
        for key in order {
            let s = bounded[key]!
            let age = s.updatedMonoMs < 0 || monoMs < s.updatedMonoMs ? "" : String(monoMs - s.updatedMonoMs)
            rows += RideJournal.row("SENSOR", wallMs, monoMs, frame: frame, key: key, value: s.number.map(RideJournal.javaDouble) ?? "",
                                    text: s.text, unit: s.unit, cmd: String(s.sourceCmd), updated: String(s.updatedMonoMs), age: age)
        }
        rows += RideJournal.row("COMMIT", wallMs, monoMs, frame: frame, value: String(bounded.count))
        let fastRows = RideLibrary.fastRows(wallMs, monoMs, frame, fast, floor: active.nextSegmentStartMono(monoMs))
        try write(file(active.id), rows, append: true)
        active.accept(wallMs, monoMs, bounded.mapValues { $0.sample })
        active.committed(frame)
        if !fastRows.isEmpty { appendFast(active, frame, fastRows) }
    }
    /// Telemetry's readings as one sample, as ScooterService records them, with the confirmed fast readings.
    public func sample(wallMs: Int64, monoMs: Int64, metrics: [Metric], fast: [RideStore.Fast] = []) throws {
        try sample(wallMs: wallMs, monoMs: monoMs, readings: metrics.map { ($0.key, RideJournal.Reading(metric: $0)) }, fast: fast)
    }

    /// One FAST row to write: its clocks, key, value and the journal's columns.
    struct FastRow { let wall, landed: Int64; let key: String; let value: Double; let unit: String; let command: Int; let asked: String }
    /// The FAST rows for frame (wall, mono), sorted by when each landed (stable), the newest maxFastPerFrame kept.
    static func fastRows(_ wall: Int64, _ mono: Int64, _ frame: String, _ fast: [RideStore.Fast], floor: Int64) -> [FastRow] {
        if fast.isEmpty { return [] }
        var kept: [(Int, RideStore.Fast)] = []
        for (i, f) in fast.enumerated() {
            guard f.inRange else { continue }
            let landed = f.landedMonoMs
            if landed > mono || mono &- landed > RideStore.fastMaxAgeMs || landed < floor { continue }
            kept.append((i, f))
        }
        kept.sort { ($0.1.landedMonoMs, $0.0) < ($1.1.landedMonoMs, $1.0) }
        if kept.count > RideStore.maxFastPerFrame { kept = Array(kept.suffix(RideStore.maxFastPerFrame)) }
        var out: [FastRow] = []
        for (_, f) in kept {
            let at: Int64 = wall &- (mono &- f.landedMonoMs)
            let asked = f.askedMonoMs >= 0 ? "asked=" + String(f.askedMonoMs) : ""
            if f.isSpeed {
                out.append(FastRow(wall: at, landed: f.landedMonoMs, key: "speed_kmh", value: f.first, unit: "km/h",
                                   command: RideStore.fastSpeedCommand, asked: asked))
            } else {
                out.append(FastRow(wall: at, landed: f.landedMonoMs, key: "voltage_v", value: f.first, unit: "V",
                                   command: RideStore.fastPowerCommand, asked: asked))
                out.append(FastRow(wall: at, landed: f.landedMonoMs, key: "current_a", value: f.second, unit: "A",
                                   command: RideStore.fastPowerCommand, asked: asked))
            }
        }
        return out
    }
    /// Writes frame `frame`'s FAST rows right after its COMMIT (sample() has just saved and counted the frame), then counts
    /// them in the active summary exactly as a replay reads them back. When the write fails (storage full), the rows it
    /// left are cut off at once, back to the COMMIT: the frame keeps none of its FAST rows, on disk or in memory, and the
    /// sample doesn't fail. Should the cut fail too, the next write to the journal cuts there first (fastCut).
    private func appendFast(_ active: RideStore.Accumulator, _ frame: String, _ rows: [FastRow]) {
        var text = ""
        for f in rows {
            text += RideJournal.row(RideStore.fastRow, f.wall, f.landed, frame: frame, key: f.key, value: RideJournal.javaDouble(f.value),
                                    unit: f.unit, cmd: String(f.command), updated: String(f.landed), details: f.asked)
        }
        let url = file(active.id)
        guard let cut = RideLibrary.length(url) else { active.closeFast(); return }
        do { try append(url, text) } catch {
            active.closeFast()
            fastCut = (url, cut)
            if (try? cutJournal(url, cut)) != nil { fastCut = nil }
            return
        }
        for f in rows { active.fast(frame, f.key, f.value, f.command, f.landed, f.landed) }
    }
    /// Where a failed FAST write's torn rows start (the end of their frame's COMMIT) when cutting them off right away failed
    /// too; nil otherwise. The next write to that journal cuts there instead, so no FAST row of that write survives
    /// (sample() never counted them).
    private var fastCut: (url: URL, length: UInt64)?
    /// Tests: the bytes appends may still write (negative, as always in the app: no limit). An append that needs more
    /// writes what fits and fails, as a write storage fills partway through would, and every append after it fails until a
    /// test frees room again (Android's appendRoomForTests).
    var appendRoomForTests: Int64 = -1
    /// Tests: how many of the next cuts fail (0, as always in the app).
    var cutFailuresForTests = 0
    private static func length(_ url: URL) -> UInt64? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.seekToEnd()
    }
    private func cutJournal(_ url: URL, _ length: UInt64) throws {
        if cutFailuresForTests > 0 { cutFailuresForTests -= 1; throw RideLibraryError.writeFailed }   // Tests only.
        guard let handle = try? FileHandle(forWritingTo: url) else { throw RideLibraryError.writeFailed }
        defer { try? handle.close() }
        do {
            if try handle.seekToEnd() > length { try handle.truncate(atOffset: length); try handle.synchronize() }
        } catch { throw RideLibraryError.writeFailed }
    }

    /// `kind`: what opened the gap, kept beside the journal for a recovery (RecoveredTail.gapKind); nil leaves what an
    /// earlier gap said.
    public func markGap(wallMs: Int64, monoMs: Int64, reason: String, kind: String? = nil) throws {
        guard let active else { return }
        try write(file(active.id), RideJournal.row("GAP", wallMs, monoMs, details: RideJava.trim(reason, 500)), append: true)
        active.gap(wallMs, monoMs)
        if let kind {
            try? Data((active.id + "," + kind).utf8).write(to: gapKindFile, options: .atomic)
            gapKindWritten = true
        }
    }
    private func clearGapKind() {
        guard gapKindWritten else { return }
        try? files.removeItem(at: gapKindFile)
        gapKindWritten = false
    }
    private func readGapKind(_ id: String) -> String? {
        guard let text = try? String(contentsOf: gapKindFile, encoding: .utf8) else { return nil }
        let parts = text.split(separator: ",", maxSplits: 1).map(String.init)
        return parts.count == 2 && parts[0] == id ? parts[1] : nil
    }
    /// The open gap is the switch-off the off verdict judges: call right after that verdict's markGap.
    public func markGapSwitchedOff() { active?.markGapSwitchedOff() }

    /// Advances missing exposure during one ongoing gap without inventing samples or new gaps.
    public func heartbeat(wallMs: Int64, monoMs: Int64) throws {
        guard let active else { return }
        try write(file(active.id), RideJournal.row("HEARTBEAT", wallMs, monoMs), append: true)
        active.heartbeat(wallMs, monoMs)
    }

    /// Stops at the given (current) time. With `discardShort`, a ride that is not kept (RideStore.kept) is held for Undo
    /// (or deleted without a hold) and lastStopDiscarded says so. `phoneKm` is the phone track's distance for the keep
    /// rule (asked only when needed); `discarding`, when given, is asked before the journal goes and returns whether it
    /// noted what else is to remove: false keeps the ride. `heldAtWallMs`: the held entry's stamp when it isn't the stop's
    /// own time (a stale recovery holds as of now, not the last row's time: #867 r2).
    @discardableResult
    public func stop(wallMs: Int64, monoMs: Int64, reason: String = "", discardShort: Bool = false,
                     phoneKm: (() -> Double?)? = nil, discarding: ((String) -> Bool)? = nil,
                     heldAtWallMs: Int64? = nil) throws -> RideStore.Summary? {
        guard let active else { return nil }
        let details = RideStore.stopDetails(reason: reason, lastReadingMono: active.readingElapsed >= 0 ? active.readingMono : -1)
        try write(file(active.id), RideJournal.row("STOP", wallMs, monoMs, details: details), append: true)
        active.stop(wallMs, monoMs); active.stopReason = details
        clearGapKind()
        let result = RideStore.Summary(active)
        self.active = nil
        var tooShort = discardShort && RideStore.tooShort(active, phoneKm: phoneKm)
        if tooShort, let discarding, !discarding(result.id) { tooShort = false }
        let url = file(result.id)
        lastStopDiscarded = tooShort && hold.hold(result.id, wallMs: heldAtWallMs ?? wallMs, files: [url])
        if lastStopDiscarded { forget(result.id); index?.remove(result.id); return result }
        lastStopWallMs = wallMs
        lastStopAutomatic = result.endedByItself
        // Save the finished ride now, so a restart before Rides opens still finds it: one replay of the journal on the
        // saved summaries' own queue, so the entry is exactly what any later replay gives.
        saveLater(result.id, url)
        return result
    }

    /// iPhone-only (council #1028 r2 F01): the simulated ride whose STOP couldn't be written leaves with its simulation
    /// rather than waiting for Retry save (which would keep a real scooter's auto-record waiting). Its journal moves into
    /// the hold as it is (a rename, no write), so it is never listed, saved or resumed, and the hold's purge removes it.
    /// False when it couldn't be moved: the ride stays for Retry save.
    public func abandonActive(heldAtWallMs: Int64) -> Bool {
        guard let active else { return false }
        guard hold.hold(active.id, wallMs: heldAtWallMs, files: [file(active.id)]) else { return false }
        clearGapKind()
        self.active = nil
        forget(active.id); index?.remove(active.id)
        return true
    }

    /// Direction changes affect future intervals only.
    public func setCurrentDirection(_ direction: RideStore.CurrentDirection) throws {
        if let active, direction != active.direction {
            try write(file(active.id), RideJournal.row("DIRECTION", active.lastWall, active.lastMono, direction: direction.rawValue), append: true)
            if active.samples > 0 { active.directionChanges += 1 }
            active.direction = direction; active.breakAnchor()
        }
        defaultDirection = direction
    }

    /// The ride's standing against a charge (RideChargeRule.Exempt's name), as a CHARGE row, so a recovered ride keeps it.
    public func markChargeExemption(_ standing: String?) throws {
        guard let active else { return }
        let clean = RideJava.trim(standing ?? "", 40)
        try write(file(active.id), RideJournal.row("CHARGE", active.lastWall, active.lastMono, details: clean), append: true)
        active.chargeExemption = clean
    }
    /// The active ride's last CHARGE row, or nil for none or no active ride.
    public var activeChargeExemption: String? { active?.chargeExemption }

    /// The recording's notes (at most 2,000 UTF-16 units).
    public func setNotes(_ notes: String?) throws {
        guard let active else { return }
        let clean = RideJava.trim(notes, 2000)
        try write(file(active.id), RideJournal.row("NOTE", active.lastWall, active.lastMono, details: clean), append: true)
        active.notes = clean
    }

    /// Append-only rename, of the recording or a saved ride: the measurements stay as they were.
    public func rename(id: String, name: String?) throws {
        let clean = RideJava.trim((name ?? "").trimmingCharacters(in: RideLibrary.javaWhitespace), 200)
        if clean.isEmpty { throw RideLibraryError.nameRequired }
        let url = try file(checked: id)
        let ride: RideStore.Accumulator
        if let active, active.id == id { ride = active } else {
            guard let saved = try read(url, id: id) else { throw RideLibraryError.missing }
            ride = saved
        }
        // A failed FAST write whose cut-back failed too is cut first, as the next frame's write would, so that cut can't take
        // this RENAME with it (Android #1053 r2, F03).
        if let pendingCut = fastCut, pendingCut.url == url { try cutJournal(url, pendingCut.length); fastCut = nil }
        try RideJournal.repair(file: url)
        try write(url, RideJournal.row("RENAME", ride.lastWall, ride.lastMono, details: clean), append: true)
        ride.label = clean; ride.closeFast()
        // The journal grew, so its saved entry misses from now on and is saved again at the next replay.
        forget(id)
    }
    /// String.trim(): every character up to a space.
    static let javaWhitespace = CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20))

    public var activeId: String? { active?.id }
    /// The recording's scooter (its START row's), or nil when nothing records.
    public var activeScooterId: String? { active?.scooterId }
    public var activeSummary: RideStore.Summary? { active.map { RideStore.Summary($0) } }

    // ---------------------------------------------------------------- saved rides

    /// A ride's summary: the recording from memory; a finished journal's from memory, else its saved entry
    /// (RideSummaryStore) when the journal ends finished and its length and modified time still match, else a replay,
    /// which is then cached and saved; nil when there is no such journal or it has no START.
    public func get(_ id: String) throws -> RideStore.Summary? {
        if let active, active.id == id { return RideStore.Summary(active) }
        let url = try file(checked: id)
        guard let (length, modified) = RideFileTime.of(url) else { forget(id); return nil }
        if let hit = cached(id, length, modified) { return hit.summary }
        if let saved = savedEntry(id, url, length, modified) { return saved.summary }
        guard let parsed = try read(url, id: id) else { return nil }
        // Only an unchanged, finished journal is cached; one that changed during the replay just misses next time.
        guard let after = RideFileTime.of(url), after == (length, modified), parsed.stopped else { return RideStore.Summary(parsed) }
        return cacheFinished(id, length, modified, parsed).summary
    }

    /// The folder's rides, and the ids of journals that couldn't be read (each costs only itself).
    public struct Listing: Sendable {
        public let rides: [RideStore.Summary]
        public let unreadable: [String]
    }
    /// Every readable ride, newest start first (ties by id), the recording included, and the unreadable journals. Throws
    /// only when the folder itself can't be listed.
    public func listing() throws -> Listing {
        var result: [RideStore.Summary] = []
        var unreadable: [String] = []
        let found = try journals()
        for (id, _) in found {
            do { if let s = try get(id) { result.append(s) } } catch { unreadable.append(id) }
        }
        retainCached(Set(found.map { $0.0 }))
        return Listing(rides: result.sorted { a, b in a.startWallMs != b.startWallMs ? a.startWallMs > b.startWallMs : a.id < b.id },
                       unreadable: unreadable)
    }
    /// Removes a torn trailing record from the recording's journal (RideStore.repairTail), before a retried write appends
    /// after it. iPhone-only: Android's stop appends STOP after whatever the failed write left.
    public func repairActiveTail() throws {
        guard let active else { return }
        // A FAST write's torn rows still waiting to be cut go first, as Android's next write cuts before it repairs.
        if let pendingCut = fastCut, pendingCut.url == file(active.id) { try cutJournal(pendingCut.url, pendingCut.length); fastCut = nil }
        try RideJournal.repair(file: file(active.id))
    }

    /// The journals' ride ids, unordered (a loader reads them one get(_:) at a time, then listing() from memory).
    public func journalIds() throws -> [String] { try journals().map { $0.0 } }
    /// Every readable ride (listing().rides).
    public func list() throws -> [RideStore.Summary] { try listing().rides }

    /// The saved rides' totals for today, three days, the week and the month (RideTotals; the recording left out).
    public func totals(now: Int64, zone: TimeZone, firstDayOfWeek: Int) throws -> [RideTotals.Period] {
        RideTotals.of(RideTotals.saved(try list()), now: now, zone: zone, firstDayOfWeek: firstDayOfWeek)
    }

    /// The learned range from this folder's finished rides of one scooter in the last 90 days (RideStore.learnedRange):
    /// each journal replayed once with LearnedRangeEstimate's inspector; the recording is left out, and an unfinished or
    /// unreadable journal counts as unreadable.
    public func learnedRange(profile: String, now: Int64) throws -> LearnedRangeEstimate.Result {
        try RideLibrary.learnedRange(journals: journals(), excluding: active?.id, profile: profile, now: now)
    }

    /// The learned range from the rides folder alone, touching no library state: for a reader on its own queue
    /// (ScooterService's capacityWorker), apart from the recorder's. `excluding`: the recording, if known.
    public static func learnedRange(directory: URL, excluding: String?, profile: String, now: Int64) throws -> LearnedRangeEstimate.Result {
        let entries: [URL]
        do { entries = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch { throw RideLibraryError.cannotList }
        let found: [(String, URL)] = entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasSuffix(".csv") else { return nil }
            let id = String(name.dropLast(4))
            return RideLibrary.validId(id) ? (id, url) : nil
        }.sorted { $0.0 < $1.0 }
        return learnedRange(journals: found, excluding: excluding, profile: profile, now: now)
    }

    static func learnedRange(journals found: [(String, URL)], excluding: String?, profile: String, now: Int64) -> LearnedRangeEstimate.Result {
        var evidence: [LearnedRangeEstimate.Evidence] = []
        var unreadable = 0, older = 0
        for (id, url) in found where id != excluding {
            let inspector = LearnedRangeEstimate.Inspector()
            guard RideFileTime.of(url) != nil, let parsed = try? RideJournal.replay(file: url, id: id, inspector: inspector) else {
                unreadable += 1; continue
            }
            if profile != parsed.scooterId || RideStore.simulated(parsed.scooterId) { continue }
            // Past the 90-day window: not read into the estimate, only counted, so the still-learning sheet can say why
            // these rides no longer count (RangeLearning).
            if parsed.lastWall < now - Int64(LearnedRangeEstimate.windowDays) * 86_400_000 { older += 1; continue }
            if !parsed.stopped { unreadable += 1; continue }
            evidence.append(inspector.finish(RideStore.Summary(parsed)))
        }
        return LearnedRangeEstimate.calculate(profile: profile, evidence: evidence, now: now, unreadable: unreadable, olderSkipped: older)
    }

    /// Deletes a saved ride's journal; false when there was none. The recording can't be deleted.
    @discardableResult public func delete(_ id: String) throws -> Bool {
        if let active, active.id == id { throw RideLibraryError.recording }
        let url = try file(checked: id)
        guard files.fileExists(atPath: url.path) else { return false }
        do { try files.removeItem(at: url) } catch { throw RideLibraryError.deleteFailed }
        forget(id)
        index?.remove(id)
        return true
    }

    /// Undo for a discarded ride: its journal and the given phone files go back where they were, byte for byte. False
    /// when it isn't held any more (purged, or already back) or its place is taken.
    public func restoreHeld(_ id: String, phoneFiles: [URL] = []) -> Bool {
        guard active?.id != id, let url = try? file(checked: id) else { return false }
        guard hold.restore(id, journal: url, others: phoneFiles) else { return false }
        // Saved again as a kept ride is (its entry went when it was discarded).
        forget(id)
        saveLater(id, url)
        return true
    }

    /// The journal file of a ride (it may not exist).
    public func journal(_ id: String) throws -> URL { try file(checked: id) }

    /// Why the full chart's journal couldn't be read (RideStore.fullTrend's IOExceptions).
    public enum FullTrendFailure: Error, Equatable { case stillRecording, unavailable, changed }
    /// RideStore.fullTrend's first step, on the library's queue: the finished ride's journal and its size and time
    /// now; the long replay (fullTrend(file:)) then runs anywhere, never holding this queue.
    public func fullTrendSource(_ id: String) throws -> (url: URL, length: Int64, modified: Int64) {
        if let active, active.id == id { throw FullTrendFailure.stillRecording }
        let url = try file(checked: id)
        guard let (length, modified) = RideFileTime.of(url) else { throw FullTrendFailure.unavailable }
        return (url, length, modified)
    }
    /// RideStore.fullTrend: every kept point of a finished ride (not the 600-point preview), for the full chart.
    public static func fullTrend(_ source: (url: URL, length: Int64, modified: Int64), id: String) throws -> [RideStore.Point] {
        try fullReplay(source, id: id).points
    }
    /// RideStore.fullDetail: fullTrend's points with the ride's FAST samples and reading clocks, for the expanded chart
    /// (RideChartData.forRide(detail:)). A ride without FAST rows gives empty FAST lines.
    public static func fullDetail(_ source: (url: URL, length: Int64, modified: Int64), id: String) throws -> RideStore.Detail {
        RideStore.Detail(try fullReplay(source, id: id))
    }
    private static func fullReplay(_ source: (url: URL, length: Int64, modified: Int64), id: String) throws -> RideStore.Accumulator {
        guard let replay = try RideJournal.replay(file: source.url, id: id, keepAllPoints: true), replay.stopped else {
            throw FullTrendFailure.unavailable
        }
        guard let after = RideFileTime.of(source.url), after == (source.length, source.modified) else { throw FullTrendFailure.changed }
        return replay
    }

    /// A ride's chart preview (RideStore.trend): the recording's from memory; a finished ride's full-size (600-point)
    /// preview from memory, else from its saved entry, else a replay that caches and saves it. A smaller `maxPoints`
    /// is spread from a replay, as Android does. Empty when there is no such journal.
    public func trend(_ id: String, maxPoints: Int = RideStore.maxTrendPoints) throws -> [RideStore.Point] {
        try trend(id, maxPoints: maxPoints, temperatures: false)
    }

    /// RideStore.trendWithTemperatures: trend(id) with battery temperatures, for the rides queue only (it may replay a
    /// journal). A preview from the saved index, which keeps none (its layout is shared with Android), is replaced by a
    /// replay of the journal once per launch when the ride recorded temperatures (missingTemperature); the replay's
    /// preview then stays in memory. A replay that can't run still has the saved preview to show. The Battery
    /// temperature line's points (#969).
    public func trendWithTemperatures(_ id: String) throws -> [RideStore.Point] {
        switch try temperatureTrendSource(id) {
        case .ready(let points): return points
        case .replay(let url, let length, let modified, let fallback):
            replays += 1
            let parsed: RideStore.Accumulator?
            do { parsed = try RideLibrary.replayTrend(url, id: id) } catch { if let fallback { return fallback }; throw error }
            guard let parsed else { return fallback ?? [] }
            return keepReplayed(id, length: length, modified: modified, parsed)
        }
    }

    /// trendWithTemperatures in three steps, so its replay never holds the library's queue (#990 r1 F02, as the full
    /// chart's fullTrendSource): what the library has (on its queue), the journal's replay (anywhere:
    /// `RideJournal.replay(file:id:)`), then keepReplayed (on its queue again).
    public enum TemperatureTrend {
        /// The points to show now: the recording's, a preview with temperatures, or a ride that recorded none.
        case ready([RideStore.Point])
        /// A ride that recorded temperatures whose preview (the saved index's) has none: replay its journal. `fallback`
        /// is that preview, to show if the replay can't run.
        case replay(url: URL, length: Int64, modified: Int64, fallback: [RideStore.Point]?)
    }

    /// The first step, on the library's queue: trendWithTemperatures' answer when it needs no replay.
    public func temperatureTrendSource(_ id: String) throws -> TemperatureTrend {
        if let active, active.id == id { return .ready(RideLibrary.trendPoints(active, RideStore.maxTrendPoints)) }
        let url = try file(checked: id)
        guard let (length, modified) = RideFileTime.of(url) else { return .ready([]) }
        var hit: [RideStore.Point]?
        if let entry = cached(id, length, modified) ?? savedEntry(id, url, length, modified) {
            let fromIndex = entry.preview == nil || entry.savedPreview
            if let points = entry.preview ?? savedPreview(id, entry) {
                if !(fromIndex && entry.summary.maximumTemperatureC != nil) { return .ready(points) }
                hit = points
            }
        }
        return .replay(url: url, length: length, modified: modified, fallback: hit)
    }

    /// The middle step, anywhere: the journal's replay (RideStore.read), touching no library state. Nil without a START.
    public static func replayTrend(_ url: URL, id: String) throws -> RideStore.Accumulator? {
        try RideJournal.replay(file: url, id: id)
    }

    /// The last step, on the library's queue: a finished journal's replay, unchanged since its source was taken, is kept
    /// in memory and the saved index (once per launch, as trend's own replay); its preview, with temperatures.
    public func keepReplayed(_ id: String, length: Int64, modified: Int64, _ parsed: RideStore.Accumulator) -> [RideStore.Point] {
        let url = file(id)
        if parsed.stopped, let after = RideFileTime.of(url), after == (length, modified), active?.id != id,
           let points = cacheFinished(id, length, modified, parsed).preview {
            return points
        }
        return RideLibrary.trendPoints(parsed, RideStore.maxTrendPoints)
    }

    /// RideStore.withWarningCodes (Android #992): get(id) with its Summary.warningCodes known, in one call (it may replay
    /// a journal on the caller's queue). A summary from the saved index, which keeps no warning codes, is replaced by a
    /// replay of the journal, cached like any other, so the next call is served from memory. The app runs the same
    /// three steps apart (warningCodesSource, replayTrend, keepReplayedSummary) so the replay never holds the rides queue.
    public func withWarningCodes(_ id: String) throws -> RideStore.Summary? {
        switch try warningCodesSource(id) {
        case .ready(let summary): return summary
        case .replay(let url, let length, let modified, let fallback):
            replays += 1
            guard let parsed = try RideLibrary.replayTrend(url, id: id) else { return fallback }
            return keepReplayedSummary(id, length: length, modified: modified, parsed)
        }
    }

    /// withWarningCodes in three steps, as TemperatureTrend.
    public enum WarningCodesSource {
        /// The summary to show now: the recording's, or one whose codes are known; nil with no such ride.
        case ready(RideStore.Summary?)
        /// A summary from the saved index (codes unknown): replay its journal. `fallback` is that summary.
        case replay(url: URL, length: Int64, modified: Int64, fallback: RideStore.Summary)
    }

    /// The first step, on the library's queue: withWarningCodes' answer when it needs no replay.
    public func warningCodesSource(_ id: String) throws -> WarningCodesSource {
        guard let summary = try get(id) else { return .ready(nil) }
        if summary.warningCodes != nil { return .ready(summary) }
        let url = file(id)
        guard let (length, modified) = RideFileTime.of(url) else { return .ready(summary) }
        return .replay(url: url, length: length, modified: modified, fallback: summary)
    }

    /// The last step, on the library's queue: a finished journal's replay, unchanged since its source was taken, is kept
    /// in memory and the saved index (its preview with temperatures too, as keepReplayed); its summary, codes known.
    public func keepReplayedSummary(_ id: String, length: Int64, modified: Int64, _ parsed: RideStore.Accumulator) -> RideStore.Summary {
        if parsed.stopped, active?.id != id, let after = RideFileTime.of(file(id)), after == (length, modified) {
            return cacheFinished(id, length, modified, parsed).summary
        }
        return RideStore.Summary(parsed)
    }

    private func trend(_ id: String, maxPoints: Int, temperatures: Bool) throws -> [RideStore.Point] {
        if let active, active.id == id { return RideLibrary.trendPoints(active, maxPoints) }
        let url = try file(checked: id)
        guard let (length, modified) = RideFileTime.of(url) else { return [] }
        let preview = maxPoints >= RideStore.maxTrendPoints
        var entry = preview ? cached(id, length, modified) : nil
        if preview && entry == nil { entry = savedEntry(id, url, length, modified) }
        var hit: [RideStore.Point]?
        if let entry {
            // From the saved index: an entry with no preview in memory yet, or one filled from the index.
            let fromIndex = entry.preview == nil || entry.savedPreview
            if let points = entry.preview ?? savedPreview(id, entry) {
                let missingTemperature = fromIndex && entry.summary.maximumTemperatureC != nil
                if !(temperatures && missingTemperature) { return points }
                hit = points
            }
        }
        let parsed: RideStore.Accumulator?
        do { parsed = try read(url, id: id) } catch { if let hit { return hit }; throw error }
        if parsed == nil, let hit { return hit }
        guard let parsed else { return [] }
        if parsed.stopped, let after = RideFileTime.of(url), after == (length, modified) {
            let replayed = cacheFinished(id, length, modified, parsed)
            if preview, let points = replayed.preview { return points }
        }
        return RideLibrary.trendPoints(parsed, maxPoints)
    }

    /// A ride's chart points: every committed sample (RideStore.fullTrend), or the recording's preview (trend).
    public func points(_ id: String) throws -> [RideStore.Point]? {
        if let active, active.id == id { return RideLibrary.trendPoints(active, RideStore.maxTrendPoints) }
        return try read(try file(checked: id), id: id, keepAllPoints: true)?.points
    }
    /// RideStore.trendPoints: the kept points plus the latest one when the decimation left it out, spread over at most
    /// maxPoints (and 600).
    static func trendPoints(_ a: RideStore.Accumulator, _ maxPoints: Int) -> [RideStore.Point] {
        RideStore.trendPoints(a, maxPoints)
    }

    // ---------------------------------------------------------------- files

    /// The ride id pattern Java checks (RideStore.file, isJournal).
    static func validId(_ id: String) -> Bool {
        let parts = id.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [8, 4, 4, 4, 12] else { return false }
        return parts.allSatisfy { $0.allSatisfy { $0.isHexDigit && $0.isASCII } }
    }
    private func file(checked id: String) throws -> URL {
        guard RideLibrary.validId(id) else { throw RideJournal.Failure.invalidRideId }
        return file(id)
    }
    private func file(_ id: String) -> URL { directory.appendingPathComponent(id + ".csv") }

    private func journals() throws -> [(String, URL)] {
        let entries: [URL]
        do { entries = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch { throw RideLibraryError.cannotList }
        return entries.compactMap { url in
            let name = url.lastPathComponent
            guard name.hasSuffix(".csv") else { return nil }
            let id = String(name.dropLast(4))
            var directory: ObjCBool = false
            guard RideLibrary.validId(id), files.fileExists(atPath: url.path, isDirectory: &directory), !directory.boolValue else { return nil }
            return (id, url)
        }.sorted { $0.0 < $1.0 }
    }
    private func text(_ url: URL) throws -> String {
        do { return RideJournal.decode(try Data(contentsOf: url)) } catch { throw RideJournal.Failure.unreadable(url.lastPathComponent) }
    }
    private func read(_ url: URL, id: String, keepAllPoints: Bool = false) throws -> RideStore.Accumulator? {
        guard stat(url) != nil else { return nil }
        replays += 1
        return try RideJournal.replay(file: url, id: id, keepAllPoints: keepAllPoints)
    }
    private func stat(_ url: URL) -> (Int64, Int64)? { RideFileTime.of(url) }

    // ---------------------------------------------------------------- the analysis cache and the saved summaries

    /// One finished journal's analysis, for exactly one length and modified time (RideStore.CachedAnalysis).
    private final class CachedAnalysis {
        let length, modified: Int64
        let summary: RideStore.Summary
        /// Nil until read from disk, or once trimmed past previewCap; the summary stays.
        var preview: [RideStore.Point]?
        /// The preview was read back from the saved index, which keeps no temperatures (RideStore's savedPreview).
        var savedPreview = false
        var used = 0
        init(_ length: Int64, _ modified: Int64, _ summary: RideStore.Summary, _ preview: [RideStore.Point]?) {
            self.length = length; self.modified = modified; self.summary = summary; self.preview = preview
        }
    }
    private func cached(_ id: String, _ length: Int64, _ modified: Int64) -> CachedAnalysis? {
        guard let entry = cache[id], entry.length == length, entry.modified == modified else { return nil }
        useClock += 1; entry.used = useClock
        return entry
    }
    /// Stores a finished journal's analysis and trims the least recently used previews past previewCap.
    private func putAnalysis(_ id: String, _ entry: CachedAnalysis) {
        if let old = cache[id], old.preview != nil { cachedPreviews -= 1 }
        useClock += 1; entry.used = useClock
        cache[id] = entry
        if entry.preview != nil { cachedPreviews += 1 }
        guard cachedPreviews > RideLibrary.previewCap else { return }
        for old in cache.values.filter({ $0.preview != nil && $0 !== entry }).sorted(by: { $0.used < $1.used }) {
            if cachedPreviews <= RideLibrary.previewCap { break }
            old.preview = nil; cachedPreviews -= 1
        }
    }
    private func forget(_ id: String) {
        if let old = cache.removeValue(forKey: id), old.preview != nil { cachedPreviews -= 1 }
    }
    private func retainCached(_ existing: Set<String>) {
        cache = cache.filter { existing.contains($0.key) }
        cachedPreviews = cache.values.filter { $0.preview != nil }.count
    }
    /// Caches a finished journal's analysis, read while its length and modified time stayed as given, and saves it unless
    /// that exact entry is already saved.
    @discardableResult
    private func cacheFinished(_ id: String, _ length: Int64, _ modified: Int64, _ parsed: RideStore.Accumulator) -> CachedAnalysis {
        let preview = RideLibrary.trendPoints(parsed, RideStore.maxTrendPoints)
        let entry = CachedAnalysis(length, modified, RideStore.Summary(parsed), preview)
        putAnalysis(id, entry)
        index?.write(id, length, modified) { (try RideStore.encodeState(parsed), RideStore.encodePoints(preview)) }
        return entry
    }
    /// A summary from the saved entry for this journal state, or nil: no index, a journal that doesn't end finished (an
    /// unfinished journal is never served from disk), no matching entry, or a damaged one.
    private func savedEntry(_ id: String, _ url: URL, _ length: Int64, _ modified: Int64) -> CachedAnalysis? {
        guard let index, RideJournal.finishedStop(url) != nil, let state = index.readState(id, length, modified),
              let saved = try? RideStore.decodeState(state, expectedId: id) else { return nil }
        let entry = CachedAnalysis(length, modified, RideStore.Summary(saved), nil)
        putAnalysis(id, entry)
        index.markSaved(id, length, modified)
        return entry
    }
    /// A cached summary's preview from its saved entry; nil (and the entry is saved again at the replay that follows)
    /// when it is missing or unusable.
    private func savedPreview(_ id: String, _ entry: CachedAnalysis) -> [RideStore.Point]? {
        guard let index else { return nil }
        guard let deflated = index.readPreview(id, entry.length, entry.modified), let plain = RideSummaryStore.inflate(deflated),
              let points = try? RideStore.decodePoints(plain) else {
            index.forgetSaved(id, entry.length, entry.modified)
            return nil
        }
        if cache[id] === entry {
            let full = CachedAnalysis(entry.length, entry.modified, entry.summary, points)
            full.savedPreview = true
            putAnalysis(id, full)
        }
        return points
    }
    /// Replays a finished journal on the saved summaries' queue and saves its entry (a stop, an Undo): nothing in this
    /// library is touched there, so the caller's queue stays the only one using it.
    private func saveLater(_ id: String, _ url: URL) {
        guard let index else { return }
        index.submit {
            guard let (length, modified) = RideFileTime.of(url), !index.saved(id, length, modified),
                  let parsed = try? RideJournal.replay(file: url, id: id), parsed.stopped,
                  let after = RideFileTime.of(url), after == (length, modified) else { return }
            let preview = RideLibrary.trendPoints(parsed, RideStore.maxTrendPoints)
            index.writeHere(id, length, modified) { (try RideStore.encodeState(parsed), RideStore.encodePoints(preview)) }
        }
    }
    /// Tests: waits for queued saves.
    func flushIndex() { index?.flush() }
    /// Every journal write. An append first cuts a FAST write's torn rows still waiting to be cut (fastCut), and any row
    /// written to the recording closes the FAST rows after its last COMMIT (sample() opens them again after its frame).
    private func write(_ url: URL, _ text: String, append: Bool) throws {
        if append {
            if let active, url == file(active.id) { active.closeFast() }
            if let pendingCut = fastCut, pendingCut.url == url { try cutJournal(url, pendingCut.length); fastCut = nil }
            try self.append(url, text)
            return
        }
        do { try Data(text.utf8).write(to: url, options: .atomic) } catch { throw RideLibraryError.writeFailed }
    }
    private func append(_ url: URL, _ text: String) throws {
        var data = Data(text.utf8)
        var failAfter = false
        if appendRoomForTests >= 0 {   // Tests only.
            if Int64(data.count) > appendRoomForTests { data = data.prefix(Int(appendRoomForTests)); appendRoomForTests = 0; failAfter = true }
            else { appendRoomForTests -= Int64(data.count) }
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { throw RideLibraryError.writeFailed }
        defer { try? handle.close() }
        do { try handle.seekToEnd(); try handle.write(contentsOf: data); try handle.synchronize() } catch { throw RideLibraryError.writeFailed }
        if failAfter { throw RideLibraryError.writeFailed }
    }
}

public enum RideLibraryError: Error, Equatable {
    case alreadyRecording, invalidClock, nameRequired, missing, recording, deleteFailed, cannotList, writeFailed
}
