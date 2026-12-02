// The ride store on disk: RideStore.java's instance side (the journal files, recovery of an unfinished journal, the
// recording calls, rename, notes, list, get, delete, the short-ride rule's discard with Undo) under a folder the caller
// gives. Each ride is <uuid>.csv in Android's exact format (RideJournal), so a journal moves between the two phones
// unchanged. The maths is RideStore's (RideStore.swift). Not ported: RideSummaryStore's on-disk summary cache (a cache
// only: this keeps summaries in memory, keyed by the journal's size and modified time), learned range from the folder,
// exports, backups and the phone track's files (the caller passes those to stop/restoreHeld). Not thread-safe: call it
// from one queue.
import Foundation

public final class RideLibrary {
    public let directory: URL
    private let files = FileManager.default
    private let makeId: () -> String
    private var active: RideStore.Accumulator?
    private var defaultDirection = RideStore.CurrentDirection.UNCONFIRMED
    private var cache: [String: (size: Int64, modified: Date, summary: RideStore.Summary)] = [:]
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
    public init(directory: URL, heldDirectory: URL? = nil, nowWallMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
                makeId: @escaping () -> String = { UUID().uuidString.lowercased() }) throws {
        self.directory = directory
        self.hold = RideHold(root: heldDirectory ?? directory.deletingLastPathComponent().appendingPathComponent("rides-held", isDirectory: true))
        self.makeId = makeId
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        try? hold.prepare()
        hold.purge(nowWallMs: nowWallMs)
        for (id, url) in try journals() {
            // A journal whose tail is STOP and then only whole RENAME rows is finished: its last 16 KB say so and how it
            // ended, and it isn't replayed now (RideStore's deferFinished, as Android's service opens it). get/list
            // replay it when asked.
            if let stop = RideJournal.finishedStop(url) { noteStop(id, stop[14]); continue }
            guard let candidate = try? read(url, id: id) else { continue }
            if candidate.stopped {
                noteStop(id, candidate.stopReason)
                cacheSummary(id, url, RideStore.Summary(candidate))
            } else if active == nil || candidate.startWall > active!.startWall { active = candidate }
        }
        if let active {
            let url = file(active.id)
            try RideJournal.repair(file: url)
            try write(url, RideJournal.row("RECOVER", active.lastWall, active.lastMono, details: "Recorder process restarted"), append: true)
            active.recover()
        }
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
        return id
    }

    /// One committed sample: every reading in order (Telemetry's metrics, say), keys over 120 characters, secrets and
    /// nil readings left out, at most 160. A key given twice keeps its first place and its last reading, as Java's map.
    public func sample(wallMs: Int64, monoMs: Int64, readings: [(key: String, reading: RideJournal.Reading?)]) throws {
        guard let active else { return }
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
        try write(file(active.id), rows, append: true)
        active.accept(wallMs, monoMs, bounded.mapValues { $0.sample })
    }
    /// Telemetry's readings as one sample, as ScooterService records them.
    public func sample(wallMs: Int64, monoMs: Int64, metrics: [Metric]) throws {
        try sample(wallMs: wallMs, monoMs: monoMs, readings: metrics.map { ($0.key, RideJournal.Reading(metric: $0)) })
    }

    public func markGap(wallMs: Int64, monoMs: Int64, reason: String) throws {
        guard let active else { return }
        try write(file(active.id), RideJournal.row("GAP", wallMs, monoMs, details: RideJava.trim(reason, 500)), append: true)
        active.gap(wallMs, monoMs)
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
    /// noted what else is to remove: false keeps the ride.
    @discardableResult
    public func stop(wallMs: Int64, monoMs: Int64, reason: String = "", discardShort: Bool = false,
                     phoneKm: (() -> Double?)? = nil, discarding: ((String) -> Bool)? = nil) throws -> RideStore.Summary? {
        guard let active else { return nil }
        let details = RideStore.stopDetails(reason: reason, lastReadingMono: active.readingElapsed >= 0 ? active.readingMono : -1)
        try write(file(active.id), RideJournal.row("STOP", wallMs, monoMs, details: details), append: true)
        active.stop(wallMs, monoMs); active.stopReason = details
        let result = RideStore.Summary(active)
        self.active = nil
        var tooShort = discardShort && RideStore.tooShort(active, phoneKm: phoneKm)
        if tooShort, let discarding, !discarding(result.id) { tooShort = false }
        let url = file(result.id)
        lastStopDiscarded = tooShort && hold.hold(result.id, wallMs: wallMs, files: [url])
        if lastStopDiscarded { cache[result.id] = nil; return result }
        lastStopWallMs = wallMs
        lastStopAutomatic = result.endedByItself
        return result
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
        try RideJournal.repair(file: url)
        try write(url, RideJournal.row("RENAME", ride.lastWall, ride.lastMono, details: clean), append: true)
        ride.label = clean
        cache[id] = nil
    }
    /// String.trim(): every character up to a space.
    static let javaWhitespace = CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20))

    public var activeId: String? { active?.id }
    /// The recording's scooter (its START row's), or nil when nothing records.
    public var activeScooterId: String? { active?.scooterId }
    public var activeSummary: RideStore.Summary? { active.map { RideStore.Summary($0) } }

    // ---------------------------------------------------------------- saved rides

    /// A ride's summary: the recording from memory, a saved one from its journal (cached while its size and modified time
    /// stay); nil when there is no such journal or it has no START.
    public func get(_ id: String) throws -> RideStore.Summary? {
        if let active, active.id == id { return RideStore.Summary(active) }
        let url = try file(checked: id)
        guard let (size, modified) = stat(url) else { cache[id] = nil; return nil }
        if let hit = cache[id], hit.size == size, hit.modified == modified { return hit.summary }
        guard let parsed = try read(url, id: id) else { return nil }
        let summary = RideStore.Summary(parsed)
        cacheSummary(id, url, summary)
        return summary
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
        let existing = Set(found.map { $0.0 })
        cache = cache.filter { existing.contains($0.key) }
        return Listing(rides: result.sorted { a, b in a.startWallMs != b.startWallMs ? a.startWallMs > b.startWallMs : a.id < b.id },
                       unreadable: unreadable)
    }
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
        var evidence: [LearnedRangeEstimate.Evidence] = []
        var unreadable = 0
        for (id, url) in try journals() where id != active?.id {
            let inspector = LearnedRangeEstimate.Inspector()
            guard stat(url) != nil, let parsed = try? RideJournal.replay(file: url, id: id, inspector: inspector) else {
                unreadable += 1; continue
            }
            if profile != parsed.scooterId || parsed.lastWall < now - Int64(LearnedRangeEstimate.windowDays) * 86_400_000 { continue }
            if !parsed.stopped { unreadable += 1; continue }
            evidence.append(inspector.finish(RideStore.Summary(parsed)))
        }
        return LearnedRangeEstimate.calculate(profile: profile, evidence: evidence, now: now, unreadable: unreadable)
    }

    /// Deletes a saved ride's journal; false when there was none. The recording can't be deleted.
    @discardableResult public func delete(_ id: String) throws -> Bool {
        if let active, active.id == id { throw RideLibraryError.recording }
        let url = try file(checked: id)
        guard files.fileExists(atPath: url.path) else { return false }
        do { try files.removeItem(at: url) } catch { throw RideLibraryError.deleteFailed }
        cache[id] = nil
        return true
    }

    /// Undo for a discarded ride: its journal and the given phone files go back where they were, byte for byte. False
    /// when it isn't held any more (purged, or already back) or its place is taken.
    public func restoreHeld(_ id: String, phoneFiles: [URL] = []) -> Bool {
        guard active?.id != id, let url = try? file(checked: id) else { return false }
        guard hold.restore(id, journal: url, others: phoneFiles) else { return false }
        cache[id] = nil
        return true
    }

    /// The journal file of a ride (it may not exist).
    public func journal(_ id: String) throws -> URL { try file(checked: id) }

    /// A ride's chart points: every committed sample (RideStore.fullTrend), or the recording's preview (trend).
    public func points(_ id: String) throws -> [RideStore.Point]? {
        if let active, active.id == id { return RideLibrary.trendPoints(active, RideStore.maxTrendPoints) }
        return try read(try file(checked: id), id: id, keepAllPoints: true)?.points
    }
    /// RideStore.trendPoints: the kept points plus the latest one when the decimation left it out, spread over at most
    /// maxPoints (and 600).
    static func trendPoints(_ a: RideStore.Accumulator, _ maxPoints: Int) -> [RideStore.Point] {
        guard maxPoints > 0 else { return [] }
        var source = a.points
        if let last = a.lastPoint, source.last != last { source.append(last) }
        let count = Swift.min(Swift.min(maxPoints, RideStore.maxTrendPoints), source.count)
        return (0..<count).map { i in source[count <= 1 ? source.count - 1 : Int(Int64(i) * Int64(source.count - 1) / Int64(count - 1))] }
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
        return try RideJournal.replay(file: url, id: id, keepAllPoints: keepAllPoints)
    }
    private func stat(_ url: URL) -> (Int64, Date)? {
        guard let attributes = try? files.attributesOfItem(atPath: url.path), attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, let modified = attributes[.modificationDate] as? Date else { return nil }
        return (size.int64Value, modified)
    }
    private func cacheSummary(_ id: String, _ url: URL, _ summary: RideStore.Summary) {
        guard summary.stopReason != nil, let (size, modified) = stat(url) else { return }
        cache[id] = (size, modified, summary)
    }
    private func write(_ url: URL, _ text: String, append: Bool) throws {
        let data = Data(text.utf8)
        if append {
            guard let handle = try? FileHandle(forWritingTo: url) else { throw RideLibraryError.writeFailed }
            defer { try? handle.close() }
            do { try handle.seekToEnd(); try handle.write(contentsOf: data); try handle.synchronize() } catch { throw RideLibraryError.writeFailed }
        } else {
            do { try data.write(to: url, options: .atomic) } catch { throw RideLibraryError.writeFailed }
        }
    }
}

public enum RideLibraryError: Error, Equatable {
    case alreadyRecording, invalidClock, nameRequired, missing, recording, deleteFailed, cannotList, writeFailed
}
