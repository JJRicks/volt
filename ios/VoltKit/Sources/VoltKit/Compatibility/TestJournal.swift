// TestJournal.java on the iPhone: the device-local write-ahead record of setting tries, so an interrupted one is never
// forgotten and never replayed. Experimental controls' tries (kind "experimental" and "verify", Help verify) and the
// older guided tests (kind "test", only recovered and reported). Each entry is one versioned key=value line with a CRC32;
// a damaged or unknown line is dropped and the valid entries are kept. Only semantic values are stored (kind, feature,
// variant, layer, model prefix, meter firmware, baseline, target, phase, outcomes, whether a sent report included it):
// no packets, serials, hardware addresses, owner identities, names, PIN data or times of day, and every value is
// pattern-checked so none can be written.
//
// Groundwork for Experimental controls (census svc-experimental, a later phase, with the owner present for the hardware
// tries): nothing on the iPhone writes an entry yet, and nothing here writes to a scooter. The file is Android's
// (no_backup/compat-tests) byte for byte, tests/ParityExportTestJournal.java's cases hold the two to it
// (ios/Parity/test-journal-v1.json). Like Android's, it is never part of a backup: Volt's backups don't list it, and
// TestJournal.file marks it excluded from device backups (iCloud, a computer's).
#if canImport(CommonCrypto)
import CommonCrypto
#endif
import Foundation

/// Where the journal's text lives (TestJournal.Storage).
public protocol TestJournalStorage: AnyObject {
    /// The saved text, or nil when nothing has been saved yet.
    func read() throws -> String?
    func writeAtomic(_ text: String) throws
}

/// The journal's file (TestJournal.file): read whole (256 KiB at most), written to a temporary file in the same folder
/// and moved over it, so a kill mid-write leaves the last saved text. The app keeps it with the diagnostics, this phone
/// only (Android's no-backup compat-tests).
public final class TestJournalFile: TestJournalStorage {
    public let url: URL
    public init(_ url: URL) { self.url = url }
    public func read() throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url) else { throw TestJournalError.storage("Test journal is unreadable") }
        if data.count > 256 * 1024 { throw TestJournalError.storage("Test journal is too large") }
        return String(decoding: data, as: UTF8.self)
    }
    public func writeAtomic(_ text: String) throws {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        } catch { throw TestJournalError.storage("Test journal couldn't be saved") }
    }
}

/// Why a journal call refused: Java's IOException (`storage`: the records are unavailable, too many unfinished tries,
/// or the storage failed) and IllegalArgumentException (`invalid`: an entry or resolution outside the format).
public enum TestJournalError: Error, Equatable {
    case storage(String)
    case invalid(String)
}

public final class TestJournal: @unchecked Sendable {
    public static let header = "volt-compat-tests v2", headerV1 = "volt-compat-tests v1"
    /// Entry kinds: an older guided test, an Experimental controls try, a Help verify try.
    public static let test = "test", experimental = "experimental", verify = "verify"
    public static let maxEntries = 20
    public static let pruneAfterMs: Int64 = 30 * 24 * 60 * 60 * 1000
    /// Outcome steps kept per entry; later steps replace the middle of the history, never make the entry invalid.
    public static let maxOutcomes = 16
    /// Restoration states, as in the compatibility report.
    public static let confirmed = "confirmed", outstanding = "outstanding", declined = "declined"
    public static let maxTried = 200

    /// GuidedTest.Phase's names.
    public static let phases = ["PRECHECK", "BASELINE", "TARGET_PENDING", "TARGET_AWAIT", "OBSERVE", "RESTORE_PENDING", "RESTORE_AWAIT",
                                "DONE", "OUTSTANDING", "CONFLICT"]
    /// ModelRegistry.Layer's names in lower case.
    static let layers = ["ut5_max", "oem_group", "shared", "unsupported_product", "unsupported_transport"]

    public struct Entry: Equatable, Sendable {
        public var testId = "", profileId = "", feature = "", variantId = "", pidPrefix = "", pidSource = "none", meterFw = "", phase = ""
        public var effect = "not_checked", restoration = TestJournal.outstanding, resolution = ""
        /// test, experimental or verify; layer is the model layer at the time (lower case), "" for older entries.
        public var kind = TestJournal.test, layer = ""
        /// A report the owner sent included this entry as it is now; then it may be pruned like any other.
        public var reported = false
        public var registryVersion: Int32 = 0, baseline: Int32 = 0, target: Int32 = 0
        /// The related byte captured with the baseline, or -1.
        public var related: Int32 = -1
        /// Outcome tokens (GuidedTest.Outcome's) and their times since the try was approved.
        public var outcomes: [String] = [], elapsedMs: [Int64] = []
        public var createdWall: Int64 = 0, updatedWall: Int64 = 0
        public var resolved = false
        public init() {}
        /// An Experimental controls try (either group), not an older guided test.
        public var isTry: Bool { kind != TestJournal.test }
    }

    private let storage: TestJournalStorage
    private let lock = NSLock()
    private var entries: [Entry] = []
    /// Controls tried on a profile whose tries were pruned ("profile\tfeature"), oldest first, at most maxTried.
    private var tried: [String] = []
    private var readable = false
    private var droppedCount = 0

    /// Loads tolerantly. If the saved text can't be read at all (or is another format), the journal refuses commits, so
    /// nothing saved is overwritten.
    public init(_ storage: TestJournalStorage) {
        self.storage = storage
        var ok = true
        do {
            if let text = try storage.read() { try load(text) }
        } catch {
            ok = false; entries.removeAll(); tried.removeAll()
        }
        readable = ok
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T { lock.lock(); defer { lock.unlock() }; return try body() }

    /// False when the saved journal could not be read: no try may start, and earlier unfinished ones can't be listed (the
    /// pages then say compat_test_records_unavailable in their place, as Android's).
    public var healthy: Bool { readable }
    /// Lines dropped on load (damaged, unknown or invalid).
    public var dropped: Int { locked { droppedCount } }

    /// Saves one entry (new or updated by testId) before the caller acts on it: the whole journal is written at once
    /// (Storage.writeAtomic). On failure nothing in memory changes.
    public func commit(_ e: Entry) throws {
        try locked { try commitLocked(e) }
    }

    private func commitLocked(_ e: Entry) throws {
        guard readable else { throw TestJournalError.storage("Test records are unavailable") }
        guard Self.valid(e) else { throw TestJournalError.invalid("Test record is invalid") }
        var next: [Entry] = []
        var replaced = false
        for old in entries {
            if old.testId == e.testId { next.append(Self.saved(old, e)); replaced = true } else { next.append(old) }
        }
        if !replaced { next.append(Self.saved(nil, e)) }
        var triedNext = tried
        Self.prune(&next, e.updatedWall, &triedNext)
        if next.count > Self.maxEntries { throw TestJournalError.storage("Too many unfinished tests") }
        try write(Self.serialize(next, triedNext))
        entries = next; tried = triedNext
    }

    private func write(_ text: String) throws {
        do { try storage.writeAtomic(text) } catch let error as TestJournalError { throw error } catch { throw TestJournalError.storage("\(error)") }
    }

    /// The entry as committed: reported only while it records exactly what a sent report included. A commit never marks
    /// an entry reported.
    private static func saved(_ old: Entry?, _ e: Entry) -> Entry {
        var put = e
        put.reported = old.map { $0.reported && record($0) == record(put) } ?? false
        return put
    }

    /// The entry's line without the reported flag and the update time: what a report built from it shows.
    private static func record(_ e: Entry) -> String {
        var x = e; x.reported = false; x.updatedWall = 0
        return line(x)
    }

    /// One entry as a report includes it: "test ID:" and the first 8 bytes of its record's SHA-256 in hex.
    public static func revision(_ e: Entry) -> String {
        let digest = sha256(Array(record(e).utf8))
        return e.testId + ":" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Revisions of one profile's entries now, as a report built from all(profileId) would include them.
    public func revisions(_ profileId: String) -> [String] { locked { entries.filter { $0.profileId == profileId }.map(Self.revision) } }

    /// Marks an entry resolved: how is confirmed (restoration verified) or declined (the owner kept the value or
    /// dismissed it).
    public func resolve(_ testId: String, how: String, note: String?, wallMs: Int64) throws {
        try locked {
            guard how == Self.confirmed || how == Self.declined else { throw TestJournalError.invalid("Unknown resolution") }
            guard var e = entries.first(where: { $0.testId == testId }) else { return }
            e.resolved = true; e.restoration = how; e.resolution = note ?? ""; e.updatedWall = max(e.createdWall, wallMs)
            try commitLocked(e)
        }
    }

    /// Adds one outcome step. At maxOutcomes the oldest step after the first half goes, so the first steps and the
    /// latest ones (a final restoration among them) always fit.
    public static func append(_ e: inout Entry, _ token: String, _ elapsedMs: Int64) {
        while e.outcomes.count >= maxOutcomes {
            let drop = min(maxOutcomes / 2, e.outcomes.count - 1)
            e.outcomes.remove(at: drop)
            if drop < e.elapsedMs.count { e.elapsedMs.remove(at: drop) }
        }
        e.outcomes.append(token); e.elapsedMs.append(elapsedMs)
    }

    public func find(_ testId: String) -> Entry? { locked { entries.first { $0.testId == testId } } }
    /// Unresolved entries of one scooter profile, oldest first.
    public func unresolved(_ profileId: String) -> [Entry] { locked { entries.filter { !$0.resolved && $0.profileId == profileId } } }
    /// Unresolved entries of every profile.
    public func unresolved() -> [Entry] { locked { entries.filter { !$0.resolved } } }
    /// Every kept entry of one profile (for the report), oldest first.
    public func all(_ profileId: String) -> [Entry] { locked { entries.filter { $0.profileId == profileId } } }
    /// The latest try of one control on one profile (the last of equal creation times), or nil.
    public func latestTry(_ profileId: String, _ feature: String) -> Entry? {
        locked {
            var best: Entry?
            for e in entries where e.isTry && e.profileId == profileId && e.feature == feature && (best == nil || e.createdWall >= best!.createdWall) { best = e }
            return best
        }
    }

    /// A sent report included these revisions: those entries keep their results but may now be pruned. An entry whose
    /// record changed since the report was built is left unreported; a bare test ID matches nothing.
    public func markReported(_ revisions: [String], wallMs: Int64) throws {
        try locked {
            guard readable else { throw TestJournalError.storage("Test records are unavailable") }
            var next: [Entry] = []
            var changed = false
            for old in entries {
                var e = old
                if !e.reported && revisions.contains(Self.revision(e)) { e.reported = true; changed = true }
                next.append(e)
            }
            if !changed { return }
            var triedNext = tried
            Self.prune(&next, wallMs, &triedNext)
            try write(Self.serialize(next, triedNext))
            entries = next; tried = triedNext
        }
    }

    /// The owner clears one profile's finished tries and what pruned ones left (triedBefore). Unfinished ones stay.
    /// Returns how many tries went.
    @discardableResult
    public func clearTries(_ profileId: String) throws -> Int {
        try locked {
            guard readable else { throw TestJournalError.storage("Test records are unavailable") }
            var next: [Entry] = []
            var removed = 0
            for e in entries {
                if e.isTry && e.resolved && e.profileId == profileId { removed += 1 } else { next.append(e) }
            }
            let triedNext = tried.filter { !$0.hasPrefix(profileId + "\t") }
            if removed == 0 && triedNext.count == tried.count { return 0 }
            try write(Self.serialize(next, triedNext))
            entries = next; tried = triedNext
            return removed
        }
    }

    /// Whether a try of this control on this profile was pruned (its latestTry may be gone): the row says Tried before.
    public func triedBefore(_ profileId: String, _ feature: String) -> Bool { locked { tried.contains(profileId + "\t" + feature) } }
    /// Room for one more try: unresolved entries are never pruned to make space.
    public var canStart: Bool { readable && unresolved().count < Self.maxEntries }
    /// The kept entries' ids, in the file's order.
    public func ids() -> [String] { locked { entries.map(\.testId) } }
    /// The remembered pruned tries ("profile\tfeature"), oldest first.
    func triedList() -> [String] { locked { tried } }

    // MARK: Pruning

    /// Resolved entries older than 30 days go, except tries no sent report has included yet; then, while over the limit,
    /// the oldest resolved ones (reported ones first). Unresolved entries always stay. Each try that goes is remembered
    /// by its two names (triedBefore), moved to the newest place.
    private static func prune(_ list: inout [Entry], _ nowWall: Int64, _ tried: inout [String]) {
        let kept = list
        for i in list.indices.reversed() {
            let e = list[i]
            if e.resolved && (e.reported || !e.isTry) && nowWall &- e.updatedWall > pruneAfterMs { list.remove(at: i) }
        }
        while list.count > maxEntries {
            var oldest = -1
            for (i, e) in list.enumerated() where e.resolved {
                if oldest < 0 { oldest = i; continue }
                let o = list[oldest]
                if e.reported != o.reported ? e.reported : e.updatedWall < o.updatedWall { oldest = i }
            }
            if oldest < 0 { break }
            list.remove(at: oldest)
        }
        // A try that goes is remembered by its two names only, so its row never claims it was never tried. In the
        // list's order before pruning, as Java walks its copy (test ids are unique in the list).
        let left = Set(list.map(\.testId))
        for e in kept where e.isTry && !left.contains(e.testId) {
            let key = e.profileId + "\t" + e.feature
            tried.removeAll { $0 == key }
            tried.append(key)
        }
        while tried.count > maxTried { tried.removeFirst() }
    }

    // MARK: Format

    static let keysV1 = ["id", "profile", "feature", "variant", "pid_prefix", "pid_source", "meter", "registry", "baseline", "target", "related",
                         "phase", "effect", "restoration", "resolution", "outcomes", "elapsed", "created", "updated", "resolved"]
    static let keys = keysV1 + ["kind", "layer", "reported"]

    /// The header, the entries, then one "tried" line per pruned try's profile and control.
    static func serialize(_ list: [Entry], _ tried: [String] = []) -> String {
        var out = header + "\n"
        for e in list { out += line(e) + "\n" }
        for t in tried {
            let names = t.components(separatedBy: "\t")
            let body = "tried\tprofile=" + names[0] + "\tfeature=" + (names.count > 1 ? names[1] : "")
            out += body + "\tcrc=" + crc(body) + "\n"
        }
        return out
    }

    /// A "tried" line's "profile\tfeature", or nil when it isn't one, or is damaged or out of bounds.
    static func parseTried(_ line: String) -> String? {
        guard line.hasPrefix("tried\t"), let c = lastCrc(line) else { return nil }
        let body = String(line.unicodeScalars[..<c.lowerBound]), sum = String(line.unicodeScalars[c.upperBound...])
        guard sum == crc(body) else { return nil }
        let parts = javaSplit(String(body.unicodeScalars.dropFirst(6)), "\t")
        guard parts.count == 2, parts[0].hasPrefix("profile="), parts[1].hasPrefix("feature=") else { return nil }
        let profile = String(parts[0].unicodeScalars.dropFirst(8)), feature = String(parts[1].unicodeScalars.dropFirst(8))
        guard matches(profile, profileChars, 1, 64), ModelRegistry.experimentalKey(feature) || ModelRegistry.testable.contains(feature) else { return nil }
        return profile + "\t" + feature
    }

    static func line(_ e: Entry) -> String {
        let values = [e.testId, e.profileId, e.feature, e.variantId, e.pidPrefix, e.pidSource, e.meterFw, String(e.registryVersion),
                      String(e.baseline), String(e.target), String(e.related), e.phase, e.effect, e.restoration, e.resolution,
                      e.outcomes.joined(separator: ","), e.elapsedMs.map(String.init).joined(separator: ","), String(e.createdWall),
                      String(e.updatedWall), e.resolved ? "1" : "0", e.kind, e.layer, e.reported ? "1" : "0"]
        var body = "entry"
        for (k, v) in zip(keys, values) { body += "\t" + k + "=" + v }
        return body + "\tcrc=" + crc(body)
    }

    private struct UnknownFormat: Error {}

    private func load(_ text: String) throws {
        if text.isEmpty { return }
        let lines = Self.javaSplit(text, "\n")
        // Another format (a newer Volt's) is never overwritten: the journal stays read-only and empty.
        let v1 = lines[0] == Self.headerV1
        guard v1 || lines[0] == Self.header else { throw UnknownFormat() }
        for line in lines.dropFirst() where !line.isEmpty {
            if !v1 && line.hasPrefix("tried\t") {
                if let t = Self.parseTried(line), tried.count < Self.maxTried {
                    if !tried.contains(t) { tried.append(t) }
                } else { droppedCount += 1 }
                continue
            }
            guard let e = Self.parse(line, v1 ? Self.keysV1 : Self.keys), !entries.contains(where: { $0.testId == e.testId }),
                  entries.count < Self.maxEntries else { droppedCount += 1; continue }
            entries.append(e)
        }
    }

    /// One line in the current format, or (keys keysV1) a version 1 line, which is an older guided test.
    static func parse(_ line: String, _ keys: [String] = keys) -> Entry? {
        guard line.hasPrefix("entry\t"), let c = lastCrc(line) else { return nil }
        let body = String(line.unicodeScalars[..<c.lowerBound]), sum = String(line.unicodeScalars[c.upperBound...])
        guard sum == crc(body) else { return nil }
        let parts = javaSplit(String(body.unicodeScalars.dropFirst(6)), "\t")
        guard parts.count == keys.count else { return nil }
        var v: [String] = []
        for (part, key) in zip(parts, keys) {
            guard part.hasPrefix(key + "=") else { return nil }
            v.append(String(part.unicodeScalars.dropFirst(key.unicodeScalars.count + 1)))
        }
        var e = Entry()
        e.testId = v[0]; e.profileId = v[1]; e.feature = v[2]; e.variantId = v[3]; e.pidPrefix = v[4]; e.pidSource = v[5]; e.meterFw = v[6]
        guard let registry = parseInt(v[7]), let baseline = parseInt(v[8]), let target = parseInt(v[9]), let related = parseInt(v[10]) else { return nil }
        e.registryVersion = registry; e.baseline = baseline; e.target = target; e.related = related
        e.phase = v[11]; e.effect = v[12]; e.restoration = v[13]; e.resolution = v[14]
        e.outcomes = v[15].isEmpty ? [] : javaSplit(v[15], ",")
        if !v[16].isEmpty {
            for t in javaSplit(v[16], ",") { guard let n = parseLong(t) else { return nil }; e.elapsedMs.append(n) }
        }
        guard let created = parseLong(v[17]), let updated = parseLong(v[18]) else { return nil }
        e.createdWall = created; e.updatedWall = updated
        guard v[19] == "0" || v[19] == "1" else { return nil }
        e.resolved = v[19] == "1"
        if keys.count > 20 {
            e.kind = v[20]; e.layer = v[21]
            guard v[22] == "0" || v[22] == "1" else { return nil }
            e.reported = v[22] == "1"
        }
        return valid(e) ? e : nil
    }

    /// Every field typed and bounded: this is what keeps identities, packets and free text out.
    public static func valid(_ e: Entry) -> Bool {
        guard matches(e.testId, hexLower, 16, 16), matches(e.profileId, profileChars, 1, 64) else { return false }
        guard e.kind == test || e.kind == experimental || e.kind == verify else { return false }
        // Guided tests and Help verify tries only for the guided-test table; Experimental tries only for its keys.
        guard e.kind == experimental ? ModelRegistry.experimentalKey(e.feature) : ModelRegistry.testable.contains(e.feature) else { return false }
        guard matches(e.variantId, variantChars, 1, 48), e.variantId.hasPrefix(e.feature + ".") else { return false }
        guard e.layer.isEmpty || layers.contains(e.layer) else { return false }
        guard matches(e.pidPrefix, digits, 0, 4), ["advertised", "serial", "none"].contains(e.pidSource) else { return false }
        guard matches(e.meterFw, firmwareChars, 0, 16) else { return false }
        guard (0...9999).contains(e.registryVersion), (0...255).contains(e.baseline), (0...255).contains(e.target), (-1...255).contains(e.related) else { return false }
        guard phases.contains(e.phase) else { return false }
        guard ["observed", "not_observed", "not_checked"].contains(e.effect) else { return false }
        guard [confirmed, outstanding, declined].contains(e.restoration) else { return false }
        guard matches(e.resolution, resolutionChars, 0, 32) else { return false }
        guard e.outcomes.count <= maxOutcomes, e.outcomes.count == e.elapsedMs.count else { return false }
        for o in e.outcomes where !outcomeValid(o) { return false }
        for t in e.elapsedMs where t < 0 || t > 24 * 3600 * 1000 { return false }
        return e.createdWall >= 0 && e.updatedWall >= e.createdWall
    }

    /// GuidedTest.Outcome.parse: a known token (the outcome's lower-case name), with "_N" (0...255, no leading zero)
    /// for a rejection's code or a readback's value.
    public static func outcomeValid(_ token: String) -> Bool {
        let plain = ["read_supported", "ack_unconfirmed", "setting_confirmed", "effect_observed", "restoration_confirmed", "interrupted", "not_sent"]
        let carrying = ["rejected", "readback_unchanged", "readback_different"]
        if plain.contains(token) { return true }
        let scalars = Array(token.unicodeScalars)
        guard let split = scalars.lastIndex(of: "_") else { return false }
        let name = String(String.UnicodeScalarView(scalars[..<split])), code = String(String.UnicodeScalarView(scalars[(split + 1)...]))
        guard carrying.contains(name), !code.isEmpty, code.count <= 3, code.unicodeScalars.allSatisfy({ digits.contains($0) }) else { return false }
        if code.count > 1 && code.hasPrefix("0") { return false }
        return Int(code)! <= 255
    }

    // MARK: Java's text helpers

    private static let digits = Set("0123456789".unicodeScalars)
    private static let hexLower = digits.union("abcdef".unicodeScalars)
    private static let lower = Set("abcdefghijklmnopqrstuvwxyz".unicodeScalars)
    private static let upper = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ".unicodeScalars)
    private static let profileChars = digits.union(lower).union(upper).union("_-".unicodeScalars)
    private static let variantChars = digits.union(lower).union("_.".unicodeScalars)
    private static let firmwareChars = digits.union(lower).union(upper).union(".".unicodeScalars)
    private static let resolutionChars = lower.union("_".unicodeScalars)

    /// String.matches("[set]{min,max}"): every character in the set (all ASCII, so a scalar is a Java char).
    private static func matches(_ s: String, _ set: Set<Unicode.Scalar>, _ min: Int, _ max: Int) -> Bool {
        var n = 0
        for c in s.unicodeScalars { guard set.contains(c) else { return false }; n += 1 }
        return n >= min && n <= max
    }

    /// Integer.parseInt: an optional sign and decimal digits within Int32.
    private static func parseInt(_ s: String) -> Int32? { javaNumber(s).flatMap { Int32(exactly: $0) } }
    /// Long.parseLong.
    private static func parseLong(_ s: String) -> Int64? { javaNumber(s) }
    private static func javaNumber(_ s: String) -> Int64? {
        var scalars = Substring(s).unicodeScalars[...]
        var negative = false
        if let first = scalars.first, first == "-" || first == "+" { negative = first == "-"; scalars = scalars.dropFirst() }
        guard !scalars.isEmpty, scalars.allSatisfy({ digits.contains($0) }) else { return nil }
        var value: Int64 = 0
        for c in scalars {
            let d = Int64(c.value - 48)
            let (m, o1) = value.multipliedReportingOverflow(by: 10)
            let (n, o2) = negative ? m.subtractingReportingOverflow(d) : m.addingReportingOverflow(d)
            if o1 || o2 { return nil }
            value = n
        }
        return value
    }

    /// String.split(separator, -1) for a one-character separator: every piece, empty ones kept.
    static func javaSplit(_ s: String, _ separator: Unicode.Scalar) -> [String] {
        s.unicodeScalars.split(separator: separator, omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
    }

    /// lastIndexOf("\tcrc="), as a scalar range.
    private static func lastCrc(_ line: String) -> Range<String.UnicodeScalarView.Index>? {
        let marker = Array("\tcrc=".unicodeScalars), scalars = line.unicodeScalars
        var end = scalars.endIndex
        while end > scalars.startIndex {
            guard let start = scalars.index(end, offsetBy: -marker.count, limitedBy: scalars.startIndex) else { return nil }
            if Array(scalars[start..<end]) == marker { return start..<end }
            end = scalars.index(before: end)
        }
        return nil
    }

    /// CRC32 of the UTF-8 text, eight lower-case hex digits.
    static func crc(_ text: String) -> String { String(format: "%08x", ChargeGzip.crc32(Array(text.utf8))) }

    static func sha256(_ input: [UInt8]) -> [UInt8] {
        #if canImport(CommonCrypto)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(input, CC_LONG(input.count), &digest)
        return digest
        #else
        return LinuxTestSHA256.hash(input)   // Linux CI only (LinuxTestCrypto.swift)
        #endif
    }
}

// MARK: File storage

extension TestJournal {
    /// The largest file read (Android's 256 KiB).
    public static let maxFileBytes = 256 * 1024

    /// A file written to a temporary sibling, synced, then renamed over the old one, kept out of device backups (Android
    /// keeps it in no_backup). The iPhone's place, once something writes it: Application Support/compat-tests.
    public static func file(_ url: URL) -> TestJournalStorage { FileStorage(url) }

    private final class FileStorage: TestJournalStorage {
        let url: URL
        init(_ url: URL) { self.url = url }

        func read() throws -> String? {
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            guard let handle = FileHandle(forReadingAtPath: url.path) else { throw TestJournalError.storage("Test journal is unreadable") }
            defer { try? handle.close() }
            // Android reads in 4 KiB steps and refuses once more than 256 KiB came in.
            let data = try handle.read(upToCount: TestJournal.maxFileBytes + 1) ?? Data()
            if data.count > TestJournal.maxFileBytes { throw TestJournalError.storage("Test journal is too large") }
            return String(decoding: data, as: UTF8.self)
        }

        func writeAtomic(_ text: String) throws {
            let parent = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let temporary = parent.appendingPathComponent(url.lastPathComponent + ".tmp")
            FileManager.default.createFile(atPath: temporary.path, contents: nil)
            guard let handle = FileHandle(forWritingAtPath: temporary.path) else { throw TestJournalError.storage("No test journal file") }
            do {
                try handle.truncate(atOffset: 0)
                try handle.write(contentsOf: Data(text.utf8))
                try handle.synchronize()
                try handle.close()
            } catch { try? handle.close(); throw error }
            guard rename(temporary.path, url.path) == 0 else { throw TestJournalError.storage("Test journal rename failed") }
            #if canImport(Darwin)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var marked = url
            try? marked.setResourceValues(values)
            #endif
        }
    }
}
