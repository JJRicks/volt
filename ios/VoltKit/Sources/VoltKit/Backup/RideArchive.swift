// `.voltrides` files, both ways (RideArchive.java): a plain ZIP whose first entry is a manifest naming each scooter and
// each journal and sidecar with its size and SHA-256, then the files. Staging checks every byte against the manifest
// and every journal's text before anything is used; writing reads each file twice (hash, then copy) and refuses one that
// changed in between. The restore plan and its transaction come with the next pull request.
import Foundation

public enum RideArchive {
    static let MAX_BYTES: Int64 = 2 * 1024 * 1024 * 1024, MAX_FILE_BYTES: Int64 = 512 * 1024 * 1024
    static let MAX_RIDES = 5000, MAX_MANIFEST = 4 * 1024 * 1024
    static let FORMAT = "volt-ride-backup", MANIFEST = "manifest.bin"
    private static let ridePath = BackupFiles.whole("rides/" + BackupFiles.UUID_PATTERN + "\\.csv")
    private static let phonePath = BackupFiles.whole("phone-rides/" + BackupFiles.UUID_PATTERN + "-(phone|motion)\\.csv")

    /// RideArchive.Prepared.
    public final class Prepared {
        public let directory: URL
        public let createdAtMs, bytes: Int64
        public let profiles: OrderedMap<String>
        public let rides: [RideStore.Summary]
        public internal(set) var consumed = false
        init(directory: URL, createdAtMs: Int64, bytes: Int64, profiles: OrderedMap<String>, rides: [RideStore.Summary]) {
            self.directory = directory; self.createdAtMs = createdAtMs; self.bytes = bytes; self.profiles = profiles; self.rides = rides
        }
    }
    private struct Entry { let path: String; let size: Int64; let hash: [UInt8] }

    static func paths(_ id: String) -> [String] { ["phone-rides/" + id + "-phone.csv", "phone-rides/" + id + "-motion.csv", "rides/" + id + ".csv"] }
    static func allowed(_ path: String) -> Bool { BackupFiles.matches(ridePath, path) || BackupFiles.matches(phonePath, path) }

    /// RideArchive.contained: an allowed path directly inside its folder under `root`.
    static func contained(_ root: URL, _ path: String) throws -> URL {
        guard allowed(path) else { throw BackupError("backup_engine_invalid_ride_path") }
        let file = root.appendingPathComponent(path)
        if BackupFiles.isLink(file) || BackupFiles.isLink(file.deletingLastPathComponent()) { throw BackupError("backup_engine_unexpected_ride_storage_link") }
        return file
    }

    /// RideArchive.stage into a new staging folder inside `work`.
    static func stage(work: URL, _ source: ByteSource) throws -> Prepared {
        if FileManager.default.fileExists(atPath: work.appendingPathComponent("transaction").path) { throw BackupError("backup_engine_reopen_volt_finish_ride") }
        try BackupFiles.mkdir(work)
        Backup.platform.protectPrivateFolder(work)
        let stage = work.appendingPathComponent("stage-" + UUID().uuidString.lowercased())
        try BackupFiles.mkdir(stage)
        Backup.platform.protectPrivateFolder(stage)
        do {
            var expected = OrderedMap<String>(), entries: [String: Entry] = [:]
            var profiles = OrderedMap<String>()
            let zip = ZipReader(source)
            guard let first = try zip.nextEntry(), !first.isDirectory, first.name == MANIFEST else { throw BackupError("backup_engine_choose_volt_ride_backup") }
            let sink = MemorySink()
            _ = try BackupFiles.copy(zip, sink, limit: Int64(MAX_MANIFEST), refuse: "backup_engine_ride_backup_exceeds_size")
            var manifest = JavaDataReader(sink.bytes)
            guard try manifest.readUTF() == FORMAT, try manifest.readInt() == 1 else { throw BackupError("backup_engine_unsupported_ride_backup_version") }
            let created = try manifest.readLong()
            guard created > 0 else { throw BackupError("backup_engine_invalid_backup_date") }
            var count = Int(try manifest.readInt())
            guard count >= 1, count <= MAX_RIDES else { throw BackupError("backup_engine_invalid_scooter_count") }
            for _ in 0..<count {
                let id = try manifest.readUTF(), name = try manifest.readUTF()
                if id.isEmpty || id.utf16.count > 160 || name.utf16.count > 200 || profiles.put(id, name) != nil { throw BackupError("backup_engine_invalid_scooter_list") }
            }
            count = Int(try manifest.readInt())
            let total = try manifest.readLong()
            guard count >= 1, count <= MAX_RIDES * 3, total >= 1, total <= MAX_BYTES else { throw BackupError("backup_engine_ride_backup_too_large") }
            for _ in 0..<count {
                let path = try manifest.readUTF(), size = try manifest.readLong(), hash = Array(try manifest.readFully(32))
                if !allowed(path) || size <= 0 || size > MAX_FILE_BYTES || expected.put(path, path) != nil { throw BackupError("backup_engine_invalid_duplicate_recording_path") }
                entries[path] = Entry(path: path, size: size, hash: hash)
            }
            guard manifest.read() == -1 else { throw BackupError("backup_engine_unexpected_backup_metadata") }
            var seen = Set<String>(), folded = Set<String>()
            var loaded: Int64 = 0
            while let next = try zip.nextEntry() {
                // Two paths that differ only in case would share one file on the iPhone: refused as a repeat.
                guard !next.isDirectory, let entry = entries[next.name], seen.insert(entry.path).inserted, folded.insert(entry.path.lowercased()).inserted else {
                    throw BackupError("backup_engine_unexpected_duplicate_recording_file")
                }
                let target = try contained(stage, entry.path)
                let hash = Backup.platform.sha256()
                let size = try BackupFiles.extract(zip, to: target, limit: min(entry.size, MAX_BYTES - loaded), hash: hash, refuse: "backup_engine_ride_backup_exceeds_size")
                guard size == entry.size, hash.finish() == entry.hash else { throw BackupError("backup_engine_backup_incomplete_damaged") }
                guard loaded <= MAX_BYTES - size else { throw BackupError("backup_engine_ride_backup_exceeds_size") }
                loaded += size
            }
            guard seen.count == expected.count, loaded == total else { throw BackupError("backup_engine_backup_missing_recording_files") }
            var rides: [RideStore.Summary] = [], rideIds = Set<String>(), used = Set<String>()
            for path in expected.keys where path.hasPrefix("rides/") {
                let file = try contained(stage, path)
                try validateText(file, scooter: true, motion: false)
                let ride = try inspectJournal(file)
                guard profiles.contains(ride.scooterId) else { throw BackupError("backup_engine_missing_scooter_association") }
                rides.append(ride); rideIds.insert(ride.id); used.insert(ride.scooterId)
            }
            guard !rides.isEmpty, rides.count <= MAX_RIDES, used.count == profiles.count else { throw BackupError("backup_engine_ride_list_inconsistent") }
            for path in expected.keys where path.hasPrefix("phone-rides/") {
                let id = String(decoding: Array(path.utf16)[12..<48], as: UTF16.self)
                guard rideIds.contains(id) else { throw BackupError("backup_engine_phone_samples_missing_their") }
                try validateText(try contained(stage, path), scooter: false, motion: path.hasSuffix("-motion.csv"))
            }
            return Prepared(directory: stage, createdAtMs: created, bytes: loaded, profiles: profiles, rides: rides)
        } catch {
            try? BackupFiles.deleteTree(stage)
            throw error is BackupError ? error : BackupError("backup_engine_ride_backup_could_not_processed")
        }
    }

    /// The ids of the iPhone's simulated rides in `files`' rides/ folder (each journal's START names its scooter:
    /// RideStore.simulationScooterId). No backup or ride file ever holds one or its phone files (council #1028 r2:
    /// App Review's simulated ride records the phone's real GPS, and must never reach a real scooter's history,
    /// Android's included). A journal whose START can't be read isn't one (it travels, and its restore judges it).
    /// Only each journal's head is read (journalHead: the header and the START RideLibrary.start writes with it), never
    /// the journal: collect runs this for Back up's counts and every restore pick (council #1028 r3 F05). A head with no
    /// complete START (one longer than the head: crafted files only) falls back to the bounded read before r3
    /// (BackupArchive.rideStart, 256 KB), so an outsized START never lets a simulated ride travel (#1028 r4).
    static func simulatedRides(_ files: URL) -> Set<String> {
        let folder = files.appendingPathComponent("rides")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        var ids = Set<String>()
        for name in names where name.hasSuffix(".csv") {
            let file = folder.appendingPathComponent(name)
            guard BackupFiles.isFile(file), let head = journalHead(file) else { continue }
            let start: RideJournal.Start? = RideJournal.start(String(decoding: head, as: UTF8.self)) ?? BackupArchive.rideStart(file)
            guard let start, RideStore.simulated(start.scooterId) else { continue }
            ids.insert(String(name.dropLast(4)))
        }
        return ids
    }
    /// How much of a journal simulatedRides reads first: the header (228 bytes) and a START row (a simulated ride's is
    /// about 200 bytes: its key, clocks, label and time zone). A START cut off by this limit reads as no START here (a
    /// record needs its line feed), and the bounded read decides.
    static let journalHeadBytes = 4096
    /// The first journalHeadBytes of a journal, or nil when it can't be read.
    static func journalHead(_ file: URL) -> [UInt8]? { try? ByteSource(file: file).readUpTo(journalHeadBytes) }

    /// RideStore.inspectJournal: a stopped ride's summary, else Java's plain IOException.
    static func inspectJournal(_ file: URL) throws -> RideStore.Summary {
        let name = file.lastPathComponent
        let id = String(decoding: Array(name.utf16).dropLast(4), as: UTF16.self)
        guard BackupFiles.isFile(file), let replayed = try? RideJournal.replay(file: file, id: id), replayed.stopped else { throw unfinishedRide() }
        return RideStore.Summary(replayed)
    }

    /// inspectJournal for the restore's own checks (2.0.9; Android's RideStore.inspectStaged): the same replay, read as
    /// bytes (RideJournal.replayStaged), on any thread; a journal that isn't valid UTF-8 is replayed the usual way.
    static func inspectStaged(_ file: URL) throws -> RideStore.Summary {
        let id = String(decoding: Array(file.lastPathComponent.utf16).dropLast(4), as: UTF16.self)
        var replayed: RideStore.Accumulator?
        if BackupFiles.isFile(file) {
            do { replayed = try RideJournal.replayStaged(file: file, id: id) }
            catch RideJournal.StagedRead.notUTF8 { replayed = try? RideJournal.replay(file: file, id: id) }
            catch { replayed = nil }
        }
        guard let replayed, replayed.stopped else { throw unfinishedRide() }
        return RideStore.Summary(replayed)
    }
    /// Java's plain IOException for a ride no replay finishes.
    private static func unfinishedRide() -> BackupError { BackupError.io("The backup contains an unfinished or unreadable ride.") }

    static let journalHeader = "schema_version,event,recorded_utc,wall_ms,monotonic_ms,frame,key,numeric,text,unit,source_command,sensor_updated_monotonic_ms,sensor_age_ms,current_direction,details"
    static let motionHeader = "monotonic_ms,raw_x_mps2,raw_y_mps2,raw_z_mps2,linear_x_mps2,linear_y_mps2,linear_z_mps2,earth_east_mps2,earth_north_mps2,earth_up_mps2,rotation_x,rotation_y,rotation_z,rotation_w,accuracy"
    static let phoneHeader = "event,wall_ms,monotonic_ms,a,b,c,d,e,f,g,h,i,j"

    /// RideArchive.validateText: strict UTF-8, the expected header, bounded records, complete last line; a phone
    /// sidecar's every record well formed. Streams the file in 64 KiB blocks, one byte at a time without a string per
    /// character (2.0.9: Android's PlainReader; the per-character strings made this the slowest pass of a restore). The
    /// first problem in the file's order is the one reported, as before.
    static func validateText(_ file: URL, scooter: Bool, motion: Bool) throws {
        guard BackupFiles.isFile(file) else { throw BackupError("backup_engine_unexpected_recording_file") }
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        guard size <= MAX_FILE_BYTES else { throw BackupError("backup_engine_ride_file_too_large") }
        let source = try ByteSource(file: file)
        var decoder = StrictUTF8()
        var check = TextCheck(scooter: scooter, motion: motion)
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 65536, alignment: 1)
        defer { buffer.deallocate() }
        while true {
            let n = try source.read(buffer)
            if n == 0 { break }
            for b in UnsafeRawBufferPointer(rebasing: buffer[0..<n]) {
                if b < 0x80 && decoder.idle { try check.take(UInt16(b)); continue }
                var scalar: UInt32 = 0, emitted = false
                // Java's InputStreamReader reports a malformed sequence as a MalformedInputException.
                guard decoder.feed(b, { scalar = $0.value; emitted = true }) else { throw BackupError(java: "MalformedInputException", "Input length = 1") }
                guard emitted else { continue }
                if scalar < 0x10000 { try check.take(UInt16(scalar)) } else {
                    // Two UTF-16 units, as Java's reader counts them.
                    let v = scalar - 0x10000
                    try check.take(UInt16(0xD800 + (v >> 10)))
                    try check.take(UInt16(0xDC00 + (v & 0x3FF)))
                }
            }
        }
        if !decoder.idle { throw BackupError(java: "MalformedInputException", "Input length = 1") }
        if check.header || check.count != 0 || check.quoted || check.rows < 1 { throw BackupError("backup_engine_incomplete_ride_record_was") }
    }
    /// validateText's state, one UTF-16 unit at a time.
    private struct TextCheck {
        let scooter: Bool, motion: Bool, limit: Int
        var first: [UInt16] = [], phoneRecord: [UInt16] = []
        var count = 0, header = true, quoted = false, afterQuote = false, rows: Int64 = 0
        init(scooter: Bool, motion: Bool) { self.scooter = scooter; self.motion = motion; limit = scooter ? 65536 : 4096 }
        mutating func take(_ c: UInt16) throws {
            count += 1
            if count > limit { throw BackupError("backup_engine_ride_record_too_large") }
            if header { first.append(c) } else if !scooter { phoneRecord.append(c) }
            if scooter && c == 0x22 {
                if quoted { quoted = false; afterQuote = true } else if afterQuote { quoted = true; afterQuote = false } else { quoted = true }
                return
            }
            afterQuote = false
            guard c == 0x0a && !quoted else { return }
            rows += 1; count = 0
            if header {
                header = false
                let prefix = scooter ? RideArchive.journalHeader : motion ? RideArchive.motionHeader : RideArchive.phoneHeader
                guard JavaText.trim(String(decoding: first, as: UTF16.self)) == prefix else { throw BackupError("backup_engine_unsupported_ride_journal_format") }
            } else if !scooter {
                try RideArchive.validatePhoneRecord(JavaText.trim(String(decoding: phoneRecord, as: UTF16.self)), motion: motion)
                phoneRecord.removeAll(keepingCapacity: true)
            }
        }
    }
    static func validatePhoneRecord(_ line: String, motion: Bool) throws {
        if line.isEmpty { return } // Recorder recovery can append a blank line before GAP.
        let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        let bad = BackupError("backup_engine_phone_sensor_record_invalid")
        func clock(_ value: String) throws { guard let v = RideJournal.javaParseLong(value), v >= 0, v <= Int64.max / 4 else { throw bad } }
        let firstNumber: Int
        if motion {
            guard fields.count == 15 else { throw bad }
            try clock(fields[0]); firstNumber = 1
        } else {
            guard fields.count >= 3 else { throw bad }
            try clock(fields[1]); try clock(fields[2])
            let event = fields[0]
            if event == "START" {
                guard fields.count == 4, ["", "pocket", "mounted"].contains(fields[3]) else { throw bad }
                return
            }
            let expected = ["GPS": 10, "TELEMETRY": 9, "MOTION": 5, "PRESSURE": 4, "GAP": 3, "STOP": 3][event] ?? -1
            guard fields.count == expected || (event == "TELEMETRY" && fields.count == 6) else { throw bad }
            firstNumber = 3
        }
        for field in fields[firstNumber...] where !field.isEmpty {
            guard let v = RideJournal.javaParseDouble(field), v.isFinite else { throw bad }
        }
    }

    /// RideArchive.write: every saved ride of `files` (its rides/ and phone-rides/ folders) into a `.voltrides` ZIP;
    /// the number of rides. The iPhone's simulated rides stay out (simulatedRides). `profileNames` names each scooter ("Saved scooter" otherwise).
    @discardableResult
    public static func write(files: URL, to out: OutputStream, profileNames: [String: String], now: Date = Date()) throws -> Int {
        if out.streamStatus == .notOpen { out.open() }
        return try write(files: files, StreamSink(out), profileNames: profileNames, now: now)
    }
    static func write(files: URL, _ destination: ByteSink, profileNames: [String: String], now: Date = Date()) throws -> Int {
        var entries: [Entry] = []
        var profiles = OrderedMap<String>()
        let folder = files.appendingPathComponent("rides")
        var total: Int64 = 0, rides = 0
        // As Java: an absent rides folder holds nothing; one that exists but can't be listed is refused.
        var names: [String] = []
        if FileManager.default.fileExists(atPath: folder.path) {
            guard let listed = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { throw BackupError("backup_engine_ride_storage_cannot_read") }
            names = listed
        }
        for name in names {
            if name.hasSuffix(".repair") { continue }
            guard BackupFiles.matches(BackupFiles.whole(BackupFiles.UUID_PATTERN + "\\.csv"), name) else { throw BackupError("backup_engine_unsupported_ride_file") }
            let file = folder.appendingPathComponent(name)
            guard BackupFiles.isFile(file) else { throw BackupError("backup_engine_unexpected_recording_file") }
            try validateText(file, scooter: true, motion: false)
            let summary = try inspectJournal(file)
            // The iPhone's simulated rides (RideStore.simulationScooterId) never leave the phone: not one of them, nor its
            // phone files (council #1028 r2). iPhone-only: Android has none.
            if RideStore.simulated(summary.scooterId) { continue }
            rides += 1
            guard rides <= MAX_RIDES else { throw BackupError("backup_engine_too_many_rides_one") }
            let profile = summary.scooterId
            guard !profile.isEmpty, profile.utf16.count <= 160 else { throw BackupError("backup_engine_invalid_scooter_association") }
            profiles.put(profile, profileNames[profile].map { bounded($0, 200) } ?? "Saved scooter")
            for path in paths(summary.id) {
                let source = try contained(files, path)
                guard FileManager.default.fileExists(atPath: source.path) else { continue }
                guard BackupFiles.isFile(source) else { throw BackupError("backup_engine_unexpected_recording_file") }
                if path.hasPrefix("phone-rides/") { try validateText(source, scooter: false, motion: path.hasSuffix("-motion.csv")) }
                let (size, hash) = try digest(source)
                guard total <= MAX_BYTES - size else { throw BackupError("backup_engine_ride_backup_exceeds_size") }
                total += size
                guard size <= MAX_FILE_BYTES else { throw BackupError("backup_engine_ride_file_too_large") }
                entries.append(Entry(path: path, size: size, hash: hash))
            }
        }
        guard rides > 0 else { throw BackupError("backup_engine_there_no_saved_rides") }
        entries.sort { JavaText.javaLess($0.path, $1.path) }
        var manifest = JavaDataWriter()
        try manifest.writeUTF(FORMAT); manifest.writeInt(1); manifest.writeLong(Int64((now.timeIntervalSince1970 * 1000).rounded(.down)))
        manifest.writeInt(Int32(profiles.count))
        for (id, name) in profiles.entries { try manifest.writeUTF(id); try manifest.writeUTF(name) }
        manifest.writeInt(Int32(entries.count)); manifest.writeLong(total)
        for e in entries { try manifest.writeUTF(e.path); manifest.writeLong(e.size); manifest.write(e.hash) }
        guard manifest.bytes.count <= MAX_MANIFEST else { throw BackupError("backup_engine_ride_manifest_too_large") }
        let zip = ZipWriter(destination, time: now)
        try zip.putNextEntry(MANIFEST); try zip.write(manifest.bytes); try zip.closeEntry()
        for e in entries {
            try zip.putNextEntry(e.path)
            let hash = Backup.platform.sha256()
            let copied = try BackupFiles.copy(try ByteSource(file: try contained(files, e.path)), ZipEntrySink(zip), limit: MAX_FILE_BYTES, hash: hash,
                                              refuse: "backup_engine_ride_backup_exceeds_size")
            guard copied == e.size, hash.finish() == e.hash else { throw BackupError("backup_engine_ride_changed_during_backup") }
            try zip.closeEntry()
        }
        try zip.finish()
        return rides
    }
    static func digest(_ file: URL) throws -> (Int64, [UInt8]) {
        let hash = Backup.platform.sha256()
        final class Discard: ByteSink { func write(_ bytes: UnsafeRawBufferPointer) throws {} }
        let size = try BackupFiles.copy(try ByteSource(file: file), Discard(), limit: MAX_FILE_BYTES, hash: hash, refuse: "backup_engine_ride_backup_exceeds_size")
        return (size, hash.finish())
    }
    private static func bounded(_ value: String, _ max: Int) -> String {
        let u = Array(value.utf16)
        return u.count <= max ? value : String(decoding: u[0..<max], as: UTF16.self)
    }
}

/// Writes into the open ZIP entry.
final class ZipEntrySink: ByteSink {
    private let zip: ZipWriter
    init(_ zip: ZipWriter) { self.zip = zip }
    func write(_ bytes: UnsafeRawBufferPointer) throws { try zip.write(bytes) }
}
/// Writes into a Foundation output stream.
final class StreamSink: ByteSink {
    private let stream: OutputStream
    init(_ stream: OutputStream) { self.stream = stream }
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        var offset = 0
        while offset < bytes.count {
            let n = stream.write(bytes.baseAddress!.advanced(by: offset).assumingMemoryBound(to: UInt8.self), maxLength: bytes.count - offset)
            guard n > 0 else { throw BackupError("backup_engine_there_not_enough_available") }
            offset += n
        }
    }
}
