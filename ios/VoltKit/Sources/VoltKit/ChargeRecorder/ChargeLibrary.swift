// Port of ChargeSessionStore.java's store on disk: the folder of journals (`<id>.active` while recording, `<id>.csv` once
// saved, plain or gzip-compressed with its Facts), recovery of a journal a process death left open, rotation to the count
// and the budget, the history list, one recording, clearing a scooter's history, the export, what a backup carries, and
// the learning snapshot (curves, usable capacity, gauge charge and qualified counts per scooter and charger).
//
// Not thread-safe: like the Java's synchronized store, use one instance from one queue (an actor's or a serial queue's).
import Foundation

extension ChargeSessionStore {
    /// One saved sample, for charts.
    public struct HistoryPoint: Sendable {
        public let wall, mono: Int64
        public let batteryPercent, voltage, current, power: Double
        public let temperature: Double?
        public let gap: Bool
        public let estimate: Estimate?
        init(_ point: Point) {
            wall = point.wall; mono = point.mono; batteryPercent = point.soc; voltage = point.voltage; current = point.current
            power = point.signedPower; temperature = point.temperature; gap = point.gap; estimate = point.estimate
        }
    }

    /// A saved recording for the history list (light: from its facts, no points) or a chart (with its points).
    public struct HistorySession: Sendable {
        public let id, profile: String
        public let charger: Charger
        public let stop: Stop?
        public let startedWall, startedMono: Int64
        public let points: [HistoryPoint]
        public let observedCompleteMono, observedCompleteWall: Int64?
        public let pausedMs: Int64
        public let pauses: Int
        public let chargerPausedMs: Int64
        public let chargerPauses: Int
        public let labelSource: LabelSource?
        public let automatic: Bool
        public let labelAudit: LabelAudit?
        public let firstPercent, lastPercent: Double
        public let lastSampleMono: Int64
        public let light: Bool
        init(id: String, facts: Facts, session: Session?) {
            self.id = id; labelSource = ChargeSessionStore.labelSource(id); labelAudit = ChargeSessionStore.labelAudit(id)
            automatic = labelSource != nil; profile = facts.profile; charger = facts.charger; stop = facts.stop
            startedWall = facts.startedWall; startedMono = facts.startedMono
            points = session?.points.map(HistoryPoint.init) ?? []
            light = session == nil
            observedCompleteMono = facts.observedCompleteMono
            observedCompleteWall = facts.observedCompleteMono.map { facts.startedWall &+ ($0 &- facts.startedMono) }
            pausedMs = facts.pausedMs; chargerPausedMs = facts.chargerPausedMs; pauses = facts.pauses; chargerPauses = facts.chargerPauses
            firstPercent = facts.firstPercent; lastPercent = facts.lastPercent; lastSampleMono = facts.lastSampleMono
        }
        /// One stable wall-clock anchor avoids artificial jumps when the phone clock changes.
        public func clockAt(_ mono: Int64) -> Int64 { startedWall &+ (mono &- startedMono) }
    }

    /// Charge accepted per gauge point in completed charges (BatteryCapacityEstimate.ChargeEvidence).
    public struct GaugeCharge: Equatable, Sendable {
        public let ah, points: Double
        public let sessions: Int
    }

    /// What the saved recordings teach (Java's Snapshot).
    public struct Snapshot: Sendable {
        /// Learned curves by key(profile, charger).
        public let curves: [String: Curve]
        public let sessions: Int
        public let bytes: Int64
        public let gaugeCharge: [String: GaugeCharge]
        let qualified: [String: Int]
        public let usableCapacity: [String: UsableCapacity.Learned]
        public func qualifiedRecordings(_ profile: String, _ charger: Charger) -> Int { qualified[key(profile, charger)] ?? 0 }
    }

    /// A journal's header facts for a restore (Java's Journal).
    public struct Journal: Equatable, Sendable {
        public let profile: String
        public let startedWall, startedMono: Int64
        public let finished: Bool
    }
}

extension ChargeSessionStore.Curve: @unchecked Sendable {}

public enum ChargeLibraryError: Error, Equatable {
    case unavailable(String)
    case recording(String)
}

public final class ChargeLibrary {
    public typealias Store = ChargeSessionStore
    public let directory: URL
    let rules: Store.AutomaticRules
    let maxRecordings: Int
    let budgetBytes: Int64
    private struct Known { let length, modified: Int64; let facts: Store.Facts?; let packed: Bool }
    private var known: [String: Known] = [:]
    /// The recording last saved or recovered: never the one pruning removes.
    var justSaved: Set<String> = []
    /// The running journal's file name and scooter (ChargeRecorder sets them).
    var activeName: String?
    var activeProfile: String?

    /// Opens (creating) the folder. A journal a process death left running is ended INTERRUPTED and saved, unless it is
    /// an automatic one the rules would not keep; what an interrupted relabel or compression left is removed.
    public init(directory: URL, rules: Store.AutomaticRules? = nil, maxRecordings: Int = Store.MAX_RECORDINGS,
                budgetBytes: Int64 = Store.BUDGET_BYTES) throws {
        self.directory = directory; self.rules = rules ?? { _, _ in true }
        guard maxRecordings >= 1, budgetBytes >= 1 else { throw ChargeLibraryError.unavailable("Invalid limits") }
        self.maxRecordings = maxRecordings; self.budgetBytes = budgetBytes
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        if !manager.fileExists(atPath: directory.path, isDirectory: &isDirectory) || !isDirectory.boolValue {
            do { try manager.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { throw ChargeLibraryError.unavailable("Charge storage unavailable") }
        }
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { throw ChargeLibraryError.unavailable("Charge recordings unavailable") }
        var saved = 0
        for name in names {
            if Self.leftover(name) { try? manager.removeItem(at: url(name)); continue }
            if !Self.journal(name) { continue }
            if name.hasSuffix(".csv") { saved += 1; continue }
            if try recover(name) { saved += 1 }
        }
        if saved > maxRecordings { _ = try pruneTo(maxRecordings, Int64.max) }
    }

    /// A journal a process death left running (`<id>.active`): ended INTERRUPTED unless it has its end line, saved as
    /// `.csv`, and deleted when it is an automatic one the rules would not keep. Returns whether it was kept.
    private func recover(_ name: String) throws -> Bool {
        let manager = FileManager.default, file = url(name)
        // A torn last line first (a write cut short): the end marker never joins it. Best effort: with no room for a
        // newline, a whole end line without one is still read (ended), and the library must open.
        try? Self.repairTail(file)
        if !Self.ended(file) { try Self.append(file, "end,INTERRUPTED\n") }
        let recoveredName = String(name.dropLast(".active".count)) + ".csv"
        let recovered = url(recoveredName)
        do { try manager.moveItem(at: file, to: recovered) } catch { throw ChargeLibraryError.recording("Could not finalize interrupted charge") }
        if Store.labelSource(recoveredName) != nil, let session = Self.read(recovered), !keeps(session) {
            try? manager.removeItem(at: recovered); return false
        }
        justSaved.insert(recoveredName)
        return true
    }

    private func keeps(_ session: Store.Session) -> Bool {
        guard let first = session.points.first, let last = session.points.last else { return false }
        return rules(last.mono &- session.startedMono, last.soc - first.soc)
    }

    func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

    // MARK: - Names

    /// [a-f0-9-]{36}\.(csv|active)
    static func journal(_ name: String) -> Bool {
        for suffix in [".csv", ".active"] where name.hasSuffix(suffix) { return ChargeJava.validId(String(name.dropLast(suffix.count))) }
        return false
    }
    /// [a-f0-9-]{36}\.(active\.mapping|csv\.repair)
    static func leftover(_ name: String) -> Bool {
        for suffix in [".active.mapping", ".csv.repair"] where name.hasSuffix(suffix) { return ChargeJava.validId(String(name.dropLast(suffix.count))) }
        return false
    }

    // MARK: - Files

    /// An interrupted journal whose last line has no newline (a write cut short): the line is kept, ended, when the
    /// journal reads with it, as a whole line that only lost its newline does; otherwise it is cut off, since one torn
    /// line would leave the whole recording unreadable. A journal with no whole line is only ended (Java's repairTail).
    static func repairTail(_ file: URL) throws {
        let size = length(file)
        if size <= 0 { return }
        let handle = try FileHandle(forReadingFrom: file)
        try handle.seek(toOffset: UInt64(size - 1))
        let lastByte = try handle.read(upToCount: 1)
        try? handle.close()
        if lastByte == Data([0x0a]) { return }
        let bytes: Data? = size > Store.MAX_FILE_BYTES + 1024 ? nil : try Data(contentsOf: file)
        var last = -1
        if let bytes, let index = bytes.lastIndex(of: 0x0a) { last = index - bytes.startIndex }
        var keep = bytes == nil || last < 0
        if !keep, let bytes {
            var ended = bytes
            ended.append(0x0a)
            keep = Store.Session.parse(ended) != nil
        }
        if keep { try append(file, "\n"); return }
        let out = try FileHandle(forWritingTo: file)
        defer { try? out.close() }
        try out.truncate(atOffset: UInt64(last + 1))
    }

    /// Whether the journal's last pause line ("p,wall,mono,state") begins a pause, i.e. no line has closed it yet
    /// (Java's pauseOpen). Lines split as BufferedReader.readLine does (\n, \r\n or \r).
    static func pauseOpen(_ file: URL) throws -> Bool {
        let text = String(decoding: try Data(contentsOf: file), as: UTF8.self)
        var open = false
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" })
        where line.hasPrefix("p,") { open = !line.hasSuffix(",0") }
        return open
    }

    static func append(_ file: URL, _ text: String) throws {
        let data = Data(text.utf8)
        if !FileManager.default.fileExists(atPath: file.path) {
            guard FileManager.default.createFile(atPath: file.path, contents: data) else { throw ChargeLibraryError.recording("Could not write charge") }
            return
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    static func length(_ file: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber)?.int64Value ?? 0
    }
    /// Java's File.lastModified: milliseconds, 0 when missing.
    static func modified(_ file: URL) -> Int64 {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return 0 }
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
    static func setModified(_ file: URL, _ ms: Int64) {
        try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(ms) / 1000)], ofItemAtPath: file.path)
    }
    static func exists(_ file: URL) -> Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Whether a journal already has its end line.
    static func ended(_ file: URL) -> Bool {
        // Streamed, never loaded whole: a damaged journal can be any size (Java's readLine walk reads it the same way).
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        var lineStart = true
        var matched = 0
        let marker = Array("end,".utf8)
        while let chunk = try? handle.read(upToCount: 65536), !chunk.isEmpty {
            for byte in chunk {
                if byte == 0x0a || byte == 0x0d { lineStart = true; matched = 0; continue }
                if lineStart || matched > 0 {
                    if matched < marker.count && byte == marker[matched] {
                        matched += 1
                        if matched == marker.count { return true }
                    } else { matched = 0 }
                    lineStart = false
                }
            }
        }
        return false
    }

    /// The first bytes of a file (a gzip header and its comment fit in them), without reading the rest.
    static func head(_ file: URL, _ count: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: count)) ?? Data()
    }

    /// A saved journal, plain or compressed; nil when it is no readable recording.
    static func read(_ file: URL) -> Store.Session? {
        if length(file) > Store.MAX_FILE_BYTES + 1024 { return nil }
        guard let data = try? Data(contentsOf: file), let plain = ChargeGzip.open(data) else { return nil }
        return Store.Session.parse(plain)
    }

    /// Saved and running journals, oldest first (modification time, then name).
    func files() throws -> [URL] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            throw ChargeLibraryError.unavailable("Charge recordings unavailable")
        }
        let items = names.filter(Self.journal).map { (name: $0, time: Self.modified(url($0))) }
        return items.sorted { $0.time != $1.time ? $0.time < $1.time : $0.name.utf16.lexicographicallyPrecedes($1.name.utf16) }.map { url($0.name) }
    }

    private func readSaved(_ file: URL) -> Store.Session? {
        let length = Self.length(file), modified = Self.modified(file)
        let session = Self.read(file)
        if session == nil { known[file.lastPathComponent] = Known(length: length, modified: modified, facts: nil, packed: false) }
        return session
    }

    /// A saved file's facts, or nil when Volt cannot read it: from the cache while the file is unchanged, else from a
    /// compressed file's header, else by reading it. Nil and `gone` when the file no longer exists.
    private func facts(_ file: URL) -> (facts: Store.Facts?, gone: Bool) {
        let name = file.lastPathComponent
        let length = Self.length(file), modified = Self.modified(file)
        if let cached = known[name], cached.length == length, cached.modified == modified { return (cached.facts, false) }
        guard Self.exists(file), let header = Self.head(file, 10 + ChargeGzip.MAX_COMMENT + 1) else { return (nil, true) }
        var facts = Store.Facts.parse(ChargeGzip.comment(header))
        let packed = facts != nil
        // Only a file a journal could be is read in full (Java's read: anything larger is no recording).
        if facts == nil, length <= Store.MAX_FILE_BYTES + 1024, let data = try? Data(contentsOf: file), let plain = ChargeGzip.open(data),
           let session = Store.Session.parse(plain) {
            facts = Store.Facts.of(session)
        }
        known[name] = Known(length: length, modified: modified, facts: facts, packed: packed)
        return (facts, false)
    }

    private func settled(_ file: URL) -> Bool {
        guard let cached = known[file.lastPathComponent] else { return false }
        return cached.length == Self.length(file) && cached.modified == Self.modified(file) && (cached.packed || cached.facts == nil)
    }

    private func remove(_ file: URL, _ failure: String) throws {
        if Self.exists(file) {
            do { try FileManager.default.removeItem(at: file) } catch { throw ChargeLibraryError.recording(failure) }
        }
        known[file.lastPathComponent] = nil
    }

    // MARK: - Rotation

    /// Rotates the saved recordings to at most maxCount and maxBytes on disk (the running journal aside); returns how
    /// many went. Unreadable first, then unqualified or guessed ones oldest first, then the oldest of the scooter and
    /// charger with the most recordings. Never the recording just saved or recovered.
    func pruneTo(_ maxCount: Int, _ maxBytes: Int64) throws -> Int {
        if maxBytes == Int64.max {
            if let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
                let saved = names.filter { Self.journal($0) && $0 != activeName }.count
                if saved <= maxCount { return 0 }
            }
        }
        let entries = try files()
        var count = 0
        var bytes: Int64 = 0
        for file in entries where file.lastPathComponent != activeName { count += 1; bytes &+= Self.length(file) }
        if count <= maxCount && bytes <= maxBytes { return 0 }
        var qualified: [(key: String, files: [URL])] = []
        var rejected: [URL] = [], unreadable: [URL] = []
        for file in entries {
            let name = file.lastPathComponent
            if name == activeName || justSaved.contains(name) { continue }
            var facts: Store.Facts?
            if name.hasSuffix(".csv") {
                let found = self.facts(file)
                if found.gone { count -= 1; continue }
                facts = found.facts
            }
            let bucket = self.bucket(file, facts)
            if facts == nil { unreadable.append(file) }
            else if bucket == nil { rejected.append(file) }
            else if let index = qualified.firstIndex(where: { $0.key == bucket! }) { qualified[index].files.append(file) }
            else { qualified.append((bucket!, [file])) }
        }
        rejected = unreadable + rejected
        var removed = 0
        for file in rejected {
            if count <= maxCount && bytes <= maxBytes { break }
            let length = Self.length(file)
            try remove(file, "Old charge recordings could not be removed"); count -= 1; bytes &-= length; removed += 1
        }
        while count > maxCount || bytes > maxBytes {
            var largest = -1
            for (index, bucket) in qualified.enumerated() where !bucket.files.isEmpty {
                if largest < 0 { largest = index; continue }
                let best = qualified[largest].files
                if bucket.files.count > best.count
                    || bucket.files.count == best.count && Self.modified(bucket.files[0]) < Self.modified(best[0]) { largest = index }
            }
            if largest < 0 { break }
            let file = qualified[largest].files.removeFirst()
            let length = Self.length(file)
            try remove(file, "Old charge recordings could not be removed"); count -= 1; bytes &-= length; removed += 1
        }
        return removed
    }

    private func bucket(_ file: URL, _ facts: Store.Facts?) -> String? {
        let name = file.lastPathComponent
        guard name.hasSuffix(".csv"), Store.learnsCurve(name), let facts, facts.qualified else { return nil }
        return Store.key(facts.profile, facts.charger)
    }

    /// The recorder saved this file: it is never pruned now; room is made by count.
    func saved(_ name: String?) throws {
        if let name { justSaved = [name] }
        _ = try pruneTo(maxRecordings, Int64.max)
    }

    // MARK: - Reading

    /// One scooter's saved recordings, newest first: the newest `full` with their points, the rest as summaries.
    public func history(_ profile: String, full: Int = Int.max) throws -> [Store.HistorySession] {
        if !ChargeJava.validProfile(profile) { return [] }
        var result: [Store.HistorySession] = []
        for file in try files().reversed() where file.lastPathComponent.hasSuffix(".csv") {
            let found = facts(file)
            guard let facts = found.facts, facts.profile == profile else { continue }
            let session = result.count < full ? readSaved(file) : nil
            if result.count < full && session == nil { continue }
            let id = String(file.lastPathComponent.dropLast(".csv".count))
            result.append(Store.HistorySession(id: id, facts: session.map(Store.Facts.of) ?? facts, session: session))
        }
        return result
    }

    /// Every saved recording of this scooter in full, newest first.
    public func recordings(_ profile: String) throws -> [Store.HistorySession] { try history(profile, full: Int.max) }

    /// One saved recording of this scooter in full, or nil when it is gone or unreadable.
    public func recording(_ profile: String, id: String) -> Store.HistorySession? {
        guard ChargeJava.validProfile(profile), ChargeJava.validId(id), let session = readSaved(url(id + ".csv")),
              session.profile == profile else { return nil }
        return Store.HistorySession(id: id, facts: Store.Facts.of(session), session: session)
    }

    /// Clears one scooter's saved recordings (nil: every scooter's). Fails while that scooter is recording.
    public func clear(_ profile: String?) throws {
        if activeName != nil && (profile == nil || profile == activeProfile) { throw ChargeLibraryError.recording("Stop charge recording first") }
        for file in try files() where file.lastPathComponent != activeName {
            let facts: (facts: Store.Facts?, gone: Bool) = file.lastPathComponent.hasSuffix(".csv") ? self.facts(file) : (nil, false)
            if facts.gone { continue }
            if profile == nil || facts.facts != nil && profile == facts.facts!.profile { try remove(file, "Charge history could not be cleared") }
        }
    }

    // MARK: - Learning

    /// What the saved recordings teach: of each scooter and charger, the newest LEARN_SESSIONS that qualify.
    public func snapshot() throws -> Store.Snapshot {
        let source = try files()
        var chosen: [(key: String, files: [URL])] = []
        var subjects: [String: Store.Facts] = [:]
        var sessions = 0
        var bytes: Int64 = 0
        var qualified: [String: Int] = [:], recent: [String: Int] = [:]
        var gauge: [(profile: String, sum: [Double])] = []
        for file in source.reversed() {
            bytes &+= Self.length(file)
            let name = file.lastPathComponent
            if name == activeName || !name.hasSuffix(".csv") { continue }
            guard let facts = facts(file).facts else { continue }
            sessions += 1
            if let ah = facts.gaugeAh {
                if let index = gauge.firstIndex(where: { $0.profile == facts.profile }) {
                    if gauge[index].sum[2] < Double(Store.LEARN_SESSIONS) {
                        gauge[index].sum[0] += ah; gauge[index].sum[1] += facts.gaugePoints!; gauge[index].sum[2] += 1
                    }
                } else { gauge.append((facts.profile, [0 + ah, 0 + facts.gaugePoints!, 1])) }
            }
            if !facts.qualified || !Store.learnsCurve(name) { continue }
            let key = Store.key(facts.profile, facts.charger)
            recent[facts.profile, default: 0] += 1
            if recent[facts.profile]! <= Store.LEARN_SESSIONS { qualified[key, default: 0] += 1 }
            var index = chosen.firstIndex(where: { $0.key == key })
            if index == nil { chosen.append((key, [])); index = chosen.count - 1 }
            if chosen[index!].files.count < Store.LEARN_SESSIONS { chosen[index!].files.insert(file, at: 0); subjects[key] = facts }
        }
        var curves: [String: Store.Curve] = [:]
        var usable: [(profile: String, steps: [[Double]?])] = []
        for item in chosen {
            var evidence: [Store.Evidence] = []
            var baselines: [Int] = [], labelled: [Store.Evidence] = []
            for file in item.files {
                guard let session = readSaved(file), let bins = session.evidence() else { continue }
                evidence.append(bins)
                let name = file.lastPathComponent
                if Store.baseline(name) { baselines.append(evidence.count - 1) }
                else if Store.ownersLabel(name) { labelled.append(bins) }
                if let index = usable.firstIndex(where: { $0.profile == session.profile }) { usable[index].steps.append(session.usableSteps()) }
                else { usable.append((session.profile, [session.usableSteps()])) }
            }
            // A first charge on the high-speed charger, filed as the stock baseline, leaves the stock curve once a recording
            // the owner labelled stock disagrees with its power. (Java removes the first equal element: the same one.)
            for index in baselines.reversed() where Store.disagrees(evidence[index], labelled) { evidence.remove(at: index) }
            let facts = subjects[item.key]!
            if !evidence.isEmpty { curves[item.key] = Store.Curve(profile: facts.profile, charger: facts.charger, sessions: evidence) }
        }
        var charge: [String: Store.GaugeCharge] = [:]
        for item in gauge { charge[item.profile] = Store.GaugeCharge(ah: item.sum[0], points: item.sum[1], sessions: Int(item.sum[2])) }
        var capacity: [String: UsableCapacity.Learned] = [:]
        for item in usable { if let learned = UsableCapacity.combine(item.steps, profile: item.profile) { capacity[item.profile] = learned } }
        return Store.Snapshot(curves: curves, sessions: sessions, bytes: bytes, gaugeCharge: charge, qualified: qualified, usableCapacity: capacity)
    }

    // MARK: - Upkeep

    /// Compresses every finished plain recording with its facts and rotates the folder to the count and the budget.
    /// Returns how many recordings it removed.
    @discardableResult
    public func maintain() throws -> Int {
        for file in try files() where file.lastPathComponent != activeName && file.lastPathComponent.hasSuffix(".csv") {
            if !settled(file) { _ = compress(file) }
            _ = facts(file)
        }
        return try pruneTo(maxRecordings, budgetBytes)
    }

    private func compress(_ file: URL) -> Bool {
        let length = Self.length(file), modified = Self.modified(file)
        if length <= 0 || length > Store.MAX_FILE_BYTES + 1024 { return false }
        guard let data = try? Data(contentsOf: file) else { return false }
        let plain: Data
        if ChargeGzip.compressed(data) {
            if Store.Facts.parse(ChargeGzip.comment(data)) != nil { return false }
            guard let opened = ChargeGzip.open(data) else { return false }
            plain = opened
        } else { plain = data }
        guard let session = Store.Session.parse(plain) else { return false }
        let facts = Store.Facts.of(session)
        let temporary = url(file.lastPathComponent + ".repair")
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let packed = ChargeGzip.write(plain, comment: facts.line()), ChargeGzip.open(packed) == plain,
              FileManager.default.createFile(atPath: temporary.path, contents: packed) else { return false }
        Self.setModified(temporary, modified)
        if Self.modified(temporary) != modified { return false }
        if file.lastPathComponent == activeName || !Self.exists(file) || Self.length(file) != length || Self.modified(file) != modified { return false }
        #if canImport(Darwin)
        do { _ = try FileManager.default.replaceItemAt(file, withItemAt: temporary) } catch { return false }
        #else
        guard LinuxTestFiles.replace(file, with: temporary) else { return false }   // Linux CI only
        #endif
        Self.setModified(file, modified)
        known[file.lastPathComponent] = Known(length: Self.length(file), modified: Self.modified(file), facts: facts, packed: true)
        return true
    }

    // MARK: - Export and backups

    /// One scooter's saved journals as Android's "navee-charge-recordings-v1" JSON, and how many recordings it holds.
    public func exportJson(_ profile: String) throws -> (json: String, count: Int) {
        guard ChargeJava.validProfile(profile) else { throw ChargeLibraryError.recording("Select a scooter") }
        if activeName != nil { throw ChargeLibraryError.recording("Stop charge recording before exporting") }
        var out = "{\"format\":\"navee-charge-recordings-v1\",\"charger_selection\":\"manual\",\"sessions\":["
        var count = 0
        for file in try files() where file.lastPathComponent.hasSuffix(".csv") {
            guard let facts = facts(file).facts, facts.profile == profile, let session = readSaved(file), session.profile == profile else { continue }
            if count > 0 { out += "," }
            count += 1
            let name = file.lastPathComponent, id = String(name.dropLast(".csv".count))
            let source = Store.labelSource(name)
            out += "{\"id\":\"\(id)\",\"profile_id\":\"\(session.profile)\",\"charger\":\"\(session.charger.rawValue)\",\"started_automatically\":\(source != nil)"
            out += ",\"label_source\":" + (source.map { "\"" + $0.rawValue.lowercased() + "\"" } ?? "null")
            out += ",\"label_audit\":" + Self.auditJson(Store.labelAudit(name)) + ",\"started_wall_ms\":\(session.startedWall)"
            out += ",\"started_elapsed_ms\":\(session.startedMono),\"stop_reason\":" + (session.stop.map { "\"" + $0.rawValue + "\"" } ?? "null")
            out += ",\"qualified_for_learning\":\(session.evidence() != nil && Store.learnsCurve(name)),\"observed_complete_elapsed_ms\":"
            out += (session.observedCompletion().map { String($0) } ?? "null") + ",\"schedule_pauses\":["
            out += Self.pausesJson(session, charger: false) + "],\"charger_pauses\":[" + Self.pausesJson(session, charger: true) + "],\"samples\":["
            var first = true
            for point in session.points {
                if !first { out += "," }
                first = false
                out += "{\"wall_ms\":\(point.wall),\"elapsed_ms\":\(point.mono),\"battery_percent\":" + ChargeJava.double(point.soc)
                out += ",\"voltage_v\":" + ChargeJava.double(point.voltage) + ",\"current_a\":" + ChargeJava.double(point.current)
                out += ",\"power_w\":" + ChargeJava.double(point.signedPower) + ",\"temperature_c\":" + (point.temperature.map(ChargeJava.double) ?? "null")
                out += ",\"gap_before\":\(point.gap),\"estimate\":" + Self.estimateJson(point.estimate) + "}"
            }
            out += "]}"
        }
        out += "]}"
        return (out, count)
    }

    private static func auditJson(_ audit: Store.LabelAudit?) -> String {
        guard let audit else { return "null" }
        return "{\"charger_setting_at_start\":\"" + (audit.setting?.rawValue ?? "automatic") + "\",\"detected_charger\":"
            + (audit.detected.map { "\"" + $0.rawValue + "\"" } ?? "null") + (audit.baseline ? ",\"stock_baseline\":true" : "") + "}"
    }
    private static func pausesJson(_ session: Store.Session, charger: Bool) -> String {
        session.pauses.filter { $0.charger == charger }.map { pause in
            "{\"start_wall_ms\":\(pause.startWall),\"start_elapsed_ms\":\(pause.startMono),\"end_wall_ms\":"
                + (pause.endMono == 0 ? "null" : String(pause.endWall)) + ",\"end_elapsed_ms\":" + (pause.endMono == 0 ? "null" : String(pause.endMono)) + "}"
        }.joined(separator: ",")
    }
    private static func estimateJson(_ value: Store.Estimate?) -> String {
        guard let value else { return "null" }
        func number(_ v: Double?) -> String { v.map(ChargeJava.double) ?? "null" }
        return "{\"estimator_version\":\"\(value.version)\",\"remaining_minutes_to_full\":" + number(value.remainingMinutesToFull)
            + ",\"remaining_minutes_to_limit\":" + number(value.remainingMinutesToLimit) + ",\"target_percent\":" + number(value.targetPercent)
            + ",\"full_source\":" + (value.fullSource.map { "\"" + $0.rawValue + "\"" } ?? "null")
            + ",\"limit_source\":" + (value.limitSource.map { "\"" + $0.rawValue + "\"" } ?? "null") + ",\"learned_sessions\":\(value.learnedSessions)}"
    }

    /// What a backup carries for one saved recording: its plain journal (Android's backups never hold the compressed
    /// form, so an older Volt restores them unchanged). Nil when it is gone or unreadable.
    public func backupJournal(id: String) -> Data? {
        guard ChargeJava.validId(id), let data = try? Data(contentsOf: url(id + ".csv")), let plain = ChargeGzip.open(data),
              Store.Session.parse(plain) != nil else { return nil }
        return plain
    }

    /// A journal's header facts (Java's inspectJournal): a compressed journal answers from its facts, a plain one is read.
    public static func inspectJournal(_ data: Data) -> Store.Journal? {
        if let facts = Store.Facts.parse(ChargeGzip.comment(data)) {
            return Store.Journal(profile: facts.profile, startedWall: facts.startedWall, startedMono: facts.startedMono, finished: facts.stop != nil)
        }
        guard let plain = ChargeGzip.open(data), let session = Store.Session.parse(plain) else { return nil }
        return Store.Journal(profile: session.profile, startedWall: session.startedWall, startedMono: session.startedMono, finished: session.stop != nil)
    }

    /// A restored plain journal moved to another scooter (Java's reassignJournal): only the header's profile changes.
    public static func reassignJournal(_ plain: Data, profile: String) -> Data? {
        guard ChargeJava.validProfile(profile), !ChargeGzip.compressed(plain), inspectJournal(plain) != nil else { return nil }
        guard let rewritten = ChargeRecorder.rewriteHeader(plain, { $0[1] = profile }), inspectJournal(rewritten)?.profile == profile else { return nil }
        return rewritten
    }

    /// What a restore did with one backed-up recording (BackupArchive.recordings).
    public enum RestoreOutcome: String, Sendable {
        /// Saved as a new recording.
        case added
        /// This phone already has it with the same plain text (compressed or not): nothing to do.
        case identical
        /// This phone has a recording with that id (saved or running) that differs, or one of the same scooter with the
        /// same start clocks: this phone's copy is kept, the backup's is skipped.
        case conflict
        /// Not a readable plain journal, or not a recording id.
        case unreadable
        /// Over the recording limit: only the newest that fit are added.
        case full
        /// Storage refused the write (nothing of it is left behind); the caller may try again.
        case failed
    }

    /// Restores a backup's plain journals (already moved to their destination scooter, reassignJournal), add-only, as
    /// Android's BackupArchive.recordings plans charges: an id already here as `.csv` or `.active` is never overwritten
    /// (identical when the saved journal's plain text is the same, else a conflict), nor a recording whose scooter and
    /// start clocks match one here or an earlier one in the same restore; beyond the recording limit the newest by start
    /// go first. Each added journal is dated by its start, as Android dates a restored journal. Returns each id's outcome.
    @discardableResult
    public func restore(_ incoming: [(id: String, plain: Data)]) throws -> [(id: String, outcome: RestoreOutcome)] {
        var seen = Set<String>()
        for item in incoming where !seen.insert(item.id.lowercased()).inserted { throw ChargeLibraryError.recording(TextCatalog.string("backup_engine_backup_repeats_charge_recording")) }
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            throw ChargeLibraryError.unavailable(TextCatalog.string("backup_engine_saved_recordings_cannot_read"))
        }
        var clocks = Set<String>()
        var kept = 0
        for name in names where Self.journal(name) {
            kept += 1
            let file = url(name)
            guard Self.length(file) <= Store.MAX_FILE_BYTES + 1024, let data = try? Data(contentsOf: file), let journal = Self.inspectJournal(data) else { continue }
            clocks.insert("\(journal.profile)|\(journal.startedWall)|\(journal.startedMono)")
        }
        var outcomes: [(id: String, outcome: RestoreOutcome)] = []
        var candidates: [(index: Int, id: String, plain: Data, wall: Int64, finished: Bool)] = []
        for item in incoming {
            let id = item.id.lowercased()
            guard ChargeJava.validId(id), !ChargeGzip.compressed(item.plain), let journal = Self.inspectJournal(item.plain) else {
                outcomes.append((item.id, .unreadable)); continue
            }
            var exists = false, equal = true
            for suffix in [".csv", ".active"] {
                let mine = url(id + suffix)
                let values = try? mine.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
                guard (try? FileManager.default.attributesOfItem(atPath: mine.path)) != nil else {
                    if suffix == ".csv" { equal = false } // the backup has the .csv; this phone doesn't
                    continue
                }
                exists = true
                if values?.isSymbolicLink == true || values?.isRegularFile != true { throw ChargeLibraryError.recording(TextCatalog.string("backup_engine_unexpected_recording_file")) }
                // Only a .csv can match (a backup carries no running journal); compare plain text, as Android's digest.
                if suffix == ".active" { equal = false; continue }
                if Self.length(mine) > Store.MAX_FILE_BYTES + 1024 { equal = false; continue }
                guard let data = try? Data(contentsOf: mine), let plain = ChargeGzip.open(data) else { equal = false; continue }
                if plain != item.plain { equal = false }
            }
            if exists { outcomes.append((item.id, equal ? .identical : .conflict)); continue }
            let clock = "\(journal.profile)|\(journal.startedWall)|\(journal.startedMono)"
            if clocks.contains(clock) { outcomes.append((item.id, .conflict)); continue }
            clocks.insert(clock)
            outcomes.append((item.id, .added))
            candidates.append((outcomes.count - 1, id, item.plain, journal.startedWall, journal.finished))
        }
        let room = Swift.max(0, maxRecordings - kept)
        if candidates.count > room {
            let newest = candidates.sorted { $0.wall != $1.wall ? $0.wall > $1.wall : $0.id < $1.id }
            let fit = Set(newest.prefix(room).map { $0.index })
            for candidate in candidates where !fit.contains(candidate.index) { outcomes[candidate.index].outcome = .full }
            candidates = candidates.filter { fit.contains($0.index) }
        }
        for candidate in candidates {
            // A backup carries a running journal (no end line) as Android keeps it: `.active`, which this library's own
            // recovery then ends INTERRUPTED and judges by the keep rule, as Android's does at its next start.
            let name = candidate.id + (candidate.finished ? ".csv" : ".active")
            // Never over an existing file, even one that appeared meanwhile: write to a temporary, then move it into place.
            let temporary = url(candidate.id + ".csv.repair")
            try? FileManager.default.removeItem(at: temporary)
            guard FileManager.default.createFile(atPath: temporary.path, contents: candidate.plain) else {
                outcomes[candidate.index].outcome = .failed; continue
            }
            if candidate.wall > 0 { Self.setModified(temporary, candidate.wall) }
            do { try FileManager.default.moveItem(at: temporary, to: url(name)) }
            catch {
                try? FileManager.default.removeItem(at: temporary)
                outcomes[candidate.index].outcome = Self.exists(url(name)) ? .conflict : .failed
                continue
            }
            if !candidate.finished && name != activeName {
                do { _ = try recover(name) } catch { outcomes[candidate.index].outcome = .failed }
            }
        }
        return outcomes
    }
}

extension ChargeSessionStore.Snapshot {
    /// This scooter's learned curve for one charger (ScooterService.learnedCurve), or nil.
    public func curve(_ profile: String, _ charger: ChargeSessionStore.Charger) -> ChargeSessionStore.Curve? {
        curves[ChargeSessionStore.key(profile, charger)]
    }

    /// The estimate's setup with what this scooter's saved charges teach: its stock and high-speed curves and its usable
    /// capacity, scoped to the scooter as Android scopes them (by profile; per charger for the curves).
    public func learned(into setup: ChargeEstimator.Setup) -> ChargeEstimator.Setup {
        var result = setup
        result.stockCurve = curve(setup.profile, .stock)
        result.fastCurve = curve(setup.profile, .highSpeed)
        result.usable = usableCapacity[setup.profile]
        return result
    }
}
