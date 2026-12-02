// The replay kit's Swift side (tools/ios/replay-compare.sh): what VoltKit derives from one Android file, as the same
// fields tests/RealDataDigest.java writes from Volt's Java, every number in Java's text. volt-digest
// (ios/Tools/volt-digest) writes one JSON line a file from these.
//
// Privacy by construction: no field holds a file's raw contents, coordinates, serials, hardware addresses or keys. A
// scooter profile id appears only as "h:" plus the first 12 hex digits of its SHA-256.
import Foundation
#if canImport(CryptoKit)
#if canImport(CryptoKit)
import CryptoKit
#endif
#endif

public enum ReplayDigest {
    public typealias Fields = [(key: String, value: String)]

    /// A file the process cannot open: an error for the compare to report, never a verdict.
    public struct Unreadable: Error {}

    /// ChargeSessionStore's reading of one charge recording, then what a library holding only it shows and learns. The
    /// library half copies the file into `work` (created, then removed). Returns whether Volt could read the file.
    public static func charge(file: URL, work: URL) throws -> (readable: Bool, fields: Fields) {
        var d: Fields = []
        func put(_ key: String, _ value: String) { d.append((key, value)) }
        let D = ChargeJava.double
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw Unreadable() }
        guard let session = ChargeLibrary.read(file) else {
            try library(file, work, nil, &d)
            return (false, d)
        }
        put("profile", hash(session.profile))
        put("format", String(session.format))
        put("charger", session.charger.rawValue)
        put("stop", session.stop?.rawValue ?? "null")
        put("startedWall", String(session.startedWall))
        put("startedMono", String(session.startedMono))
        put("readings", String(session.points.count))
        put("pauses", String(session.pauses.count))
        func reading(_ p: ChargeSessionStore.Point) -> String {
            var parts: [String] = [String(p.wall), String(p.mono), D(p.soc), D(p.voltage), D(p.current), D(p.signedPower)]
            parts.append(p.temperature.map(D) ?? "")
            parts.append(p.gap ? "1" : "0")
            parts.append(estimate(p.estimate))
            return parts.joined(separator: "|")
        }
        put("firstReading", session.points.first.map(reading) ?? "none")
        put("lastReading", session.points.last.map(reading) ?? "none")
        // Each reading's parsed estimate: how many have one, and a SHA-256 of them all (one line each, "-" for none).
        var sha = SHA256()
        for point in session.points { sha.update(data: Data((estimate(point.estimate) + "\n").utf8)) }
        put("estimates", String(session.points.filter { $0.estimate != nil }.count))
        put("estimatesSha256", sha.finalize().map { String(format: "%02x", $0) }.joined())
        var facts = ChargeSessionStore.Facts.of(session).line().components(separatedBy: ",")
        facts[1] = hash(facts[1])
        put("facts", facts.joined(separator: ","))
        put("observedCompletion", session.observedCompletion().map { String($0) } ?? "null")
        let usable = session.usableSteps()
        put("usableSteps", D(usable[0]) + "|" + D(usable[1]))
        put("gaugeCharge", session.gaugeCharge().map { D($0[0]) + "|" + D($0[1]) } ?? "null")
        if let e = session.evidence() {
            put("evidenceMinutes", e.minutes.map(D).joined(separator: " "))
            put("evidenceWatts", e.watts.map(D).joined(separator: " "))
            put("evidenceOutside", e.outsideTemperature.map { $0 ? "1" : "0" }.joined())
            put("evidenceJump", e.jump.map { "\($0[0])-\($0[1])" } ?? "null")
            put("evidenceFinishing", e.finishing.map { "\($0.points.count)@\($0.points[0].mono)" } ?? "null")
        } else {
            put("evidence", "null")
        }
        try library(file, work, session.profile, &d)
        return (true, d)
    }

    /// A reading's parsed estimate (RealDataDigest.estimate): "-" for none.
    static func estimate(_ e: ChargeSessionStore.Estimate?) -> String {
        guard let e else { return "-" }
        func n(_ v: Double?) -> String { v.map(ChargeJava.double) ?? "null" }
        var parts: [String] = [e.version, n(e.remainingMinutesToFull), n(e.remainingMinutesToLimit), n(e.targetPercent)]
        parts.append(e.fullSource?.rawValue ?? "null")
        parts.append(e.limitSource?.rawValue ?? "null")
        parts.append(String(e.learnedSessions))
        return parts.joined(separator: "/")
    }

    private static func library(_ source: URL, _ work: URL, _ knownProfile: String?, _ d: inout Fields) throws {
        func put(_ key: String, _ value: String) { d.append((key, value)) }
        let D = ChargeJava.double
        let manager = FileManager.default
        try? manager.removeItem(at: work)
        try manager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: work) }
        let copy = work.appendingPathComponent(source.lastPathComponent)
        try manager.copyItem(at: source, to: copy)
        // Writable whatever the source's permissions, so a running journal can take its recovery append.
        let mode = ((try? manager.attributesOfItem(atPath: copy.path)[.posixPermissions]) as? NSNumber)?.intValue ?? 0o600
        try manager.setAttributes([.posixPermissions: mode | 0o200], ofItemAtPath: copy.path)
        ChargeLibrary.setModified(copy, ChargeLibrary.modified(source))
        let store = try ChargeLibrary(directory: work, rules: ChargeAutoRecordPolicy.keep)
        let listing = sortedNames(work)
        put("libraryFiles", listing.joined(separator: " "))
        var profile = knownProfile
        if profile == nil {
            // A recovered running journal: its profile comes from the file the store saved.
            for name in listing where name.hasSuffix(".csv") {
                if let data = try? Data(contentsOf: work.appendingPathComponent(name)), let journal = ChargeLibrary.inspectJournal(data) {
                    profile = journal.profile; break
                }
            }
        }
        if let profile {
            let history = try store.history(profile, full: Int.max)
            put("historyCount", String(history.count))
            if let h = history.first {
                let tail = h.points.isEmpty ? "" : D(h.points[h.points.count - 1].batteryPercent) + "/" + D(h.points[0].power)
                // Built a part at a time: one long array literal is too slow for the CI runner's type checker.
                var parts: [String] = [h.id, h.charger.rawValue]
                parts.append(h.stop?.rawValue ?? "null")
                parts.append(String(h.startedWall)); parts.append(String(h.startedMono)); parts.append(String(h.points.count))
                let observed: String = h.observedCompleteWall.map { String($0) } ?? "null"
                parts.append(observed)
                parts.append(String(h.pausedMs)); parts.append(String(h.pauses)); parts.append(String(h.chargerPausedMs))
                parts.append(String(h.chargerPauses))
                parts.append(h.labelSource?.rawValue ?? "null")
                parts.append(String(h.automatic)); parts.append(D(h.firstPercent)); parts.append(D(h.lastPercent))
                parts.append(String(h.lastSampleMono)); parts.append(String(h.light)); parts.append(tail)
                put("history", parts.joined(separator: "|"))
            }
        }
        let snapshot = try store.snapshot()
        put("snapshotSessions", String(snapshot.sessions))
        put("snapshotBytes", String(snapshot.bytes))
        if let profile {
            put("snapshotQualified", ChargeSessionStore.Charger.allCases.map { String(snapshot.qualifiedRecordings(profile, $0)) }.joined(separator: "|"))
        }
        put("snapshotGauge", javaSorted(Array(snapshot.gaugeCharge.keys)).map { key -> String in
            let g = snapshot.gaugeCharge[key]!
            return "\(hashKey(key))|\(D(g.ah))|\(D(g.points))|\(g.sessions)"
        }.joined(separator: ";"))
        put("snapshotUsable", javaSorted(Array(snapshot.usableCapacity.keys)).map { key -> String in
            let u = snapshot.usableCapacity[key]!
            return "\(hashKey(key))|\(D(u.ahPer100))|\(u.recordings)|\(u.provisional)"
        }.joined(separator: ";"))
        var keys: [String] = []
        for key in javaSorted(Array(snapshot.curves.keys)) {
            let curve = snapshot.curves[key]!, summary = curve.summary(), hashed = hashKey(key)
            keys.append(hashed)
            let coverage = String(summary.bins.map { $0.coverage.rawValue.first! })
            let bins = summary.bins.map { b in
                "\(b.sessions)/\(b.minutes.map(D) ?? "null")/\(b.watts.map(D) ?? "null")/\(b.finishCovered ? 1 : 0)\(b.outsideTemperature ? 1 : 0)"
            }.joined(separator: " ")
            put("curve " + hashed, "\(curve.qualifiedSessions)|\(summary.jumpFrom)-\(summary.jumpTo)x\(summary.jumpRecordings)|"
                + summary.finishStarts.map(D).joined(separator: " ") + "|" + coverage)
            put("curveBins " + hashed, bins)
        }
        put("snapshotCurves", keys.joined(separator: " "))
    }

    // MARK: - helpers

    /// "h:" and the first 12 hex digits of the text's SHA-256 (RealDataDigest.hash).
    public static func hash(_ value: String) -> String {
        "h:" + SHA256.hash(data: Data(value.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
    }
    /// "profile" or "profile:CHARGER" with the profile hashed.
    static func hashKey(_ key: String) -> String {
        guard let colon = key.lastIndex(of: ":") else { return hash(key) }
        return hash(String(key[..<colon])) + String(key[colon...])
    }
    /// Java's String order (UTF-16 code units), as Arrays.sort and TreeMap use.
    public static func javaSorted(_ names: [String]) -> [String] { names.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) } }
    public static func sortedNames(_ folder: URL) -> [String] {
        javaSorted((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
    }

    /// One JSON line: name, size, readable, and the digest's fields in order, every value a string.
    public static func line(name: String, size: Int64, readable: Bool, fields: Fields) -> String {
        func string(_ s: String) -> String {
            var out = "\""
            for unit in s.unicodeScalars {
                switch unit {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                default:
                    if unit.value < 0x20 { out += String(format: "\\u%04x", unit.value) } else { out.unicodeScalars.append(unit) }
                }
            }
            return out + "\""
        }
        let digest = fields.map { string($0.key) + ":" + string($0.value) }.joined(separator: ",")
        return "{\(string("name")):\(string(name)),\(string("size")):\(string(String(size))),\(string("readable")):\(readable),\(string("digest")):{\(digest)}}"
    }
}
