// The replay kit's `backup` kind (tools/ios/replay-compare.sh backup): what VoltKit makes of one picked backup file,
// field for field as tests/RealDataDigest.java's backup digest. Staging runs in a work folder (FixtureBackupStorage, as
// BackupTestStore on the Java side) and is removed afterwards. The fields are counts, kinds, sizes and SHA-256 digests
// of whole entries, and the number of settings by type: never a value, a key, a serial, an address or file contents.
// A refusal is a verdict, compared like any field: Java's exception class and its English message.
import Foundation

extension ReplayDigest {
    /// The password comes from the environment (VOLT_PW) only; nil when unset.
    public static func backup(file: URL, work: URL, password: String?) throws -> (readable: Bool, fields: Fields) {
        var d: Fields = []
        func put(_ k: String, _ v: String) { d.append((k, v)) }
        try BackupFiles.mkdir(work)
        defer { try? FileManager.default.removeItem(at: work) }
        let storage = FixtureBackupStorage(root: work)
        let head = try ByteSource(file: file).readUpTo(64)
        put("sniff", String(BackupArchive.sniff(head).rawValue))
        let prepared: BackupPrepared
        do { prepared = try BackupArchive.stage(storage, file: file, password: password) }
        catch let refusal as BackupError {
            put("refusal", refusal.javaClass + ": " + refusal.english)
            return (false, d)
        }
        defer { try? BackupArchive.discard(storage, prepared) }
        put("kind", prepared.kind)
        put("appVersionCode", String(prepared.appVersionCode))
        put("complete", String(prepared.complete))
        put("categories", prepared.categories.entries.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        put("sources", String(prepared.sources.count))
        put("profiles", String(prepared.profiles.count))
        put("rides", "\(prepared.rides.count) readable \(prepared.rides.filter(\.readable).count) files \(prepared.rides.reduce(0) { $0 + $1.group.count })")
        put("charges", "\(prepared.charges.count) readable \(prepared.charges.filter(\.readable).count)")
        put("orphans", String(prepared.orphans.count))
        put("history", String(prepared.history.count))
        put("fileCount", String(prepared.fileCount))
        put("totalBytes", String(prepared.totalBytes))
        put("preferences", typeCounts(prepared.preferences))
        // Every entry of the file itself: its path, size and SHA-256 (a preference file also by its settings' types).
        if prepared.kind == "v1" || prepared.kind == "v2" {
            let payload = work.appendingPathComponent("payload-digest.zip")
            let sink = try FileSink(creating: payload)
            try BackupContainer.decrypt(try ByteSource(file: file), sink, password: password ?? "")
            try sink.close(sync: false)
            try entries(ZipReader(try ByteSource(file: payload)), put)
            try? FileManager.default.removeItem(at: payload)
        } else if prepared.kind == "rides" {
            try entries(ZipReader(try ByteSource(file: file)), put)
        }
        return (true, d)
    }

    private static func entries(_ zip: ZipReader, _ put: (String, String) -> Void) throws {
        while let entry = try zip.nextEntry() {
            let hash = Backup.platform.sha256()
            if entry.name.hasSuffix(".bin") && (entry.name.hasPrefix("prefs/") || entry.name == "preferences.bin") {
                let bytes = try BackupFiles.readBounded(zip, BackupPreferences.MAX_PREFERENCES)
                bytes.withUnsafeBytes { hash.update($0) }
                put("entry " + entry.name, "\(bytes.count) " + hex(hash.finish()))
                if let prefs = try? BackupPreferences.decode(bytes, subset: entry.name != "preferences.bin") { put("prefs " + entry.name, typeCounts(prefs)) }
            } else if entry.name == BackupArchive.MANIFEST {
                let bytes = try BackupFiles.readBounded(zip, RideArchive.MAX_MANIFEST)
                bytes.withUnsafeBytes { hash.update($0) }
                put("entry " + entry.name, "\(bytes.count) " + hex(hash.finish()))
                for (k, v) in manifestFields(bytes) { put(k, v) }
            } else {
                final class Discard: ByteSink { func write(_ bytes: UnsafeRawBufferPointer) throws {} }
                let size = try BackupFiles.copy(zip, Discard(), limit: .max, hash: hash)
                put("entry " + entry.name, "\(size) " + hex(hash.finish()))
            }
        }
    }
    /// The manifest's fields one by one, as RealDataDigest.manifest: format, version, the creation time (its own field,
    /// the one a rewrite changes), the app version code, and for a version 2 backup the registry version, the complete
    /// flag, each category's item count and bytes and the number of saved scooters; for a ride file the number of
    /// scooters; then the entry count and total bytes. Never a scooter's id, name or serial, nor a path.
    static func manifestFields(_ bytes: [UInt8]) -> [(String, String)] {
        var m: [(String, String)] = []
        do {
            var input = JavaDataReader(bytes)
            let format = try input.readUTF()
            m.append(("manifest format", format))
            m.append(("manifest version", String(try input.readInt())))
            m.append(("manifest created", String(try input.readLong())))
            if format == BackupArchive.FORMAT {
                m.append(("manifest appVersionCode", String(try input.readInt())))
                m.append(("manifest registry", String(try input.readInt())))
                m.append(("manifest complete", String(try input.readBoolean())))
                var categories: [String] = []
                for _ in 0..<max(0, Int(try input.readInt())) {
                    let id = try input.readUTF(), items = try input.readInt(), size = try input.readLong()
                    categories.append("\(id)=\(items)/\(size)")
                }
                m.append(("manifest categories", categories.joined(separator: " ")))
                let profiles = try input.readInt()
                for _ in 0..<max(0, Int(profiles)) { _ = try input.readUTF(); _ = try input.readUTF(); _ = try input.readUTF() }
                m.append(("manifest profiles", String(profiles)))
            } else if format == "volt-full-app-data" {
                m.append(("manifest appVersionCode", String(try input.readInt())))
            } else if format == RideArchive.FORMAT {
                let profiles = try input.readInt()
                for _ in 0..<max(0, Int(profiles)) { _ = try input.readUTF(); _ = try input.readUTF() }
                m.append(("manifest profiles", String(profiles)))
            } else { throw BackupError.io("unknown format") }
            m.append(("manifest entries", String(try input.readInt())))
            m.append(("manifest total", String(try input.readLong())))
        } catch { return [("manifest", "unreadable")] }
        return m
    }
    /// "namespace:type=count,…" for each namespace holding keys, types in a fixed order.
    static func typeCounts(_ prefs: BackupPrefs) -> String {
        prefs.entries.filter { !$0.value.isEmpty }.map { name, values in
            name + ":" + PrefType.allCases.compactMap { type -> String? in
                let n = values.entries.filter { $0.value.type == type }.count
                return n == 0 ? nil : "\(type.rawValue)=\(n)"
            }.joined(separator: ",")
        }.joined(separator: " ")
    }
    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }
}
