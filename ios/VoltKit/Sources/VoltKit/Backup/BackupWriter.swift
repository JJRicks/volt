// Writing a version 2 category backup in Android's format (BackupArchive.write), so a backup made on the iPhone
// restores on Android: the manifest, one preference file per category (and the unassigned keys in a complete backup),
// the recording files and the history database, zipped and sealed in 64 KiB records. The caller gives the settings in
// Android's namespaces and the folders holding Android-named files; gathering those from the iPhone's live stores and
// pausing their writers is the restore screens' pull request.
import Foundation

public struct BackupSourceFiles {
    /// A folder laid out as Android's files/ (rides/, phone-rides/, charge-recordings/), or nil for none.
    public var files: URL?
    /// The history database file, or nil.
    public var database: URL?
    public init(files: URL?, database: URL?) { self.files = files; self.database = database }
}

extension BackupArchive {
    /// BackupArchive.write: the selected categories (all seven make a complete backup) into `output`.
    /// `now` and `header` are for tests and golden files only.
    public static func write(to output: OutputStream, password: String, categories selected: [String], preferences live: BackupPrefs,
                             sources: BackupSourceFiles, versionCode: Int32) throws {
        if output.streamStatus == .notOpen { output.open() }
        try write(StreamSink(output), password: password, categories: selected, preferences: live, sources: sources, versionCode: versionCode)
    }

    static func write(_ output: ByteSink, password: String, categories selected: [String], preferences live: BackupPrefs, sources: BackupSourceFiles,
                      versionCode: Int32, now: Date = Date(), header: [UInt8]? = nil) throws {
        try BackupContainer.requirePassword(password)
        let categories = CATEGORIES.filter(selected.contains)
        guard !categories.isEmpty, categories.count == Set(selected).count else { throw BackupError("backup_engine_choose_what_back_up") }
        let complete = categories.count == CATEGORIES.count
        var all = BackupPrefs()
        for name in BackupPreferences.namespaces { all.put(name, live[name] ?? OrderedMap()) }
        // A phone still holding the retired Route CSV switch backs it up as the one switch (RideAutoExport.normalize).
        if var app = all["app_settings"], app["ride_auto_export_route_csv"] == .boolean(true) {
            app.put("ride_auto_export_json", .boolean(true)); app.put("ride_auto_export_route_csv", .boolean(false)); all.put("app_settings", app)
        }
        var prefs = OrderedMap<Bytes>()
        for category in categories {
            let values = subset(all, category)
            if count(values) > 0 { prefs.put("prefs/" + category + ".bin", Bytes(try encode(values))) }
        }
        if complete {
            let values = unassigned(all)
            if count(values) > 0 { prefs.put(UNASSIGNED, Bytes(try encode(values))) }
        }
        let files = try collect(sources, Set(categories))
        var totals = OrderedMap<Pair>()
        for category in categories { totals.put(category, Pair(0, 0)) }
        var total: Int64 = 0
        for (name, bytes) in prefs.entries {
            total = try BackupContainer.addBounded(total, Int64(bytes.value.count), BackupContainer.MAX_BYTES)
            if name != UNASSIGNED {
                let category = String(name.dropFirst(6).dropLast(4))
                let t = totals[category]!; totals.put(category, Pair(t.items + 1, t.bytes + Int64(bytes.value.count)))
            }
        }
        for entry in files {
            total = try BackupContainer.addBounded(total, entry.length, BackupContainer.MAX_BYTES)
            let t = totals[entry.category]!; totals.put(entry.category, Pair(t.items + 1, t.bytes + entry.length))
        }
        guard prefs.count + files.count <= BackupContainer.MAX_ENTRIES else { throw BackupError("backup_engine_there_too_many_files") }
        // Names and serials let a restore map rides and settings to a scooter; credentials stay in the Scooters category.
        var table: [BackupProfile] = []
        if categories != ["preferences"] { table = (try? BackupProfiles.parse(all["profiles"]?["items"])) ?? [] }
        let manifest = try manifestBytes(created: Int64((now.timeIntervalSince1970 * 1000).rounded(.down)), versionCode: versionCode, complete: complete,
                                         totals: totals, table: table, entries: prefs.count + files.count, total: total)
        let encrypted = try RecordWriter(output, password: password, header: header)
        defer { encrypted.clear() }
        let zip = ZipWriter(encrypted, time: now)
        try zip.putNextEntry(MANIFEST); try zip.write(manifest); try zip.closeEntry()
        for (name, bytes) in prefs.entries { try zip.putNextEntry(name); try zip.write(bytes.value); try zip.closeEntry() }
        for entry in files {
            try zip.putNextEntry(entry.name)
            let copied: Int64
            if entry.inflate {
                // A compressed journal rewritten mid-read reads as changed (Java: ZipException or EOFException).
                do { copied = try BackupFiles.copy(try GzipSource(file: entry.url), ZipEntrySink(zip), limit: BackupFiles.fileLimit(entry.name)) }
                catch let failure as BackupError where failure.javaClass == "ZipException" || failure.javaClass == "EOFException" { copied = -1 }
            } else { copied = try BackupFiles.copy(try ByteSource(file: entry.url), ZipEntrySink(zip), limit: BackupFiles.fileLimit(entry.name)) }
            guard copied == entry.length, size(entry.url) == entry.disk else { throw BackupError("backup_engine_app_data_changed_during_backup_try_again") }
            try zip.closeEntry()
        }
        try zip.finish()
        try encrypted.finish()
    }

    /// The version 2 manifest, byte for byte as Java's DataOutputStream writes it.
    static func manifestBytes(created: Int64, versionCode: Int32, complete: Bool, totals: OrderedMap<Pair>, table: [BackupProfile], entries: Int, total: Int64) throws -> [UInt8] {
        var m = JavaDataWriter()
        try m.writeUTF(FORMAT); m.writeInt(VERSION); m.writeLong(created); m.writeInt(versionCode)
        m.writeInt(REGISTRY_VERSION); m.writeBoolean(complete)
        m.writeInt(Int32(totals.count))
        for (category, t) in totals.entries { try m.writeUTF(category); m.writeInt(Int32(truncatingIfNeeded: t.items)); m.writeLong(t.bytes) }
        m.writeInt(Int32(table.count))
        for p in table { try m.writeUTF(bounded(p.id, 128)); try m.writeUTF(bounded(p.name, 200)); try m.writeUTF(bounded(p.serial, 128)) }
        m.writeInt(Int32(entries)); m.writeLong(total)
        guard m.bytes.count <= MAX_MANIFEST else { throw BackupError("backup_engine_backup_metadata_too_large") }
        return m.bytes
    }

    struct Bytes: Equatable, Sendable { let value: [UInt8]; init(_ v: [UInt8]) { value = v } }
    /// One file to write. A compressed charge journal travels plain (`inflate`): `length` is then its plain length, measured
    /// by reading it through once (ChargeSessionStore.plainLength), and it is inflated again as it is written.
    struct FileEntry { let name, category: String; let url: URL; let length, disk: Int64; let inflate: Bool }

    /// BackupArchive.collect: the durable files of the selected categories, in Java's name order.
    static func collect(_ sources: BackupSourceFiles, _ categories: Set<String>) throws -> [FileEntry] {
        var result: [FileEntry] = []
        if let files = sources.files {
            // The iPhone's simulated rides and their phone files are never backed up (RideArchive.simulatedRides).
            let simulated: Set<String> = categories.contains("rides") ? RideArchive.simulatedRides(files) : []
            for folder in ["rides", "phone-rides", "charge-recordings"] {
                let category = folder == "charge-recordings" ? "charges" : "rides"
                guard categories.contains(category) else { continue }
                let directory = files.appendingPathComponent(folder)
                // As Java: an absent folder holds nothing; one that exists but can't be listed (or is a link) is refused.
                let children: [String]
                if !FileManager.default.fileExists(atPath: directory.path) && !BackupFiles.isLink(directory) { children = [] }
                else {
                    guard !BackupFiles.isLink(directory), let listed = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
                        throw BackupError("backup_engine_recording_folder_could_not_read")
                    }
                    children = listed
                }
                for child in children {
                    if !simulated.isEmpty, folder != "charge-recordings", simulated.contains(rideId(child)) { continue }
                    let name = "files/" + folder + "/" + child
                    let url = directory.appendingPathComponent(child)
                    if !BackupFiles.allowedFile(name) {
                        if child.hasSuffix(".repair") || child.hasSuffix(".mapping") { continue }
                        throw BackupError("backup_engine_unsupported_recording_file_needs_attention")
                    }
                    guard BackupFiles.isFile(url) else { throw BackupError("backup_engine_unexpected_recording_file") }
                    let disk = size(url)
                    guard disk <= BackupFiles.fileLimit(name) else { throw BackupError("backup_engine_one_recording_too_large_backup") }
                    // A compressed charge journal travels plain, so an older Volt restores it (a corrupt one as it is).
                    if category == "charges", try ChargeGzip.compressed(Data(try ByteSource(file: url).readUpTo(2))) {
                        let plain = plainLength(url)
                        if plain >= 0 { result.append(FileEntry(name: name, category: category, url: url, length: plain, disk: disk, inflate: true)); continue }
                    }
                    result.append(FileEntry(name: name, category: category, url: url, length: disk, disk: disk, inflate: false))
                }
            }
        }
        if let database = sources.database, categories.contains("history"), FileManager.default.fileExists(atPath: database.path) {
            guard BackupFiles.isFile(database), size(database) <= HISTORY_BYTES else { throw BackupError("backup_engine_history_storage_not_supported") }
            result.append(FileEntry(name: DATABASE, category: "history", url: database, length: size(database), disk: size(database), inflate: false))
        }
        return result.sorted { JavaText.javaLess($0.name, $1.name) }
    }
    /// The ride id a rides/ or phone-rides/ file belongs to: its name without ".csv", "-phone.csv" or "-motion.csv".
    static func rideId(_ name: String) -> String {
        for suffix in ["-phone.csv", "-motion.csv", ".csv"] where name.hasSuffix(suffix) { return String(name.dropLast(suffix.count)) }
        return name
    }
    /// ChargeSessionStore.plainLength: a compressed journal's plain length read through once in blocks, or -1 when it is
    /// corrupt, cut short or larger than a journal may be (it then travels as it is).
    static func plainLength(_ url: URL) -> Int64 {
        final class Count: ByteSink { func write(_ bytes: UnsafeRawBufferPointer) throws {} }
        guard let source = try? GzipSource(file: url), let total = try? BackupFiles.copy(source, Count(), limit: BackupContainer.MAX_FILE_BYTES) else { return -1 }
        return total
    }
    static func size(_ url: URL) -> Int64 { ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? -1 }

    /// BackupArchive.unassigned: keys no registry rule claims (a complete backup keeps them).
    static func unassigned(_ prefs: BackupPrefs) -> BackupPrefs {
        var result = BackupPrefs()
        for name in BackupPreferences.namespaces {
            var values = OrderedMap<BackupValue>()
            for (key, value) in prefs[name]?.entries ?? [] where PrefsRegistry.rule(name, key) == nil { values.put(key, value) }
            result.put(name, values)
        }
        return result
    }
    /// BackupArchive.encode: the namespaces that hold keys.
    static func encode(_ values: BackupPrefs) throws -> [UInt8] {
        try BackupPreferences.encode(values, namespaces: values.entries.filter { !$0.value.isEmpty }.map(\.key))
    }
    static func count(_ values: BackupPrefs) -> Int { values.entries.reduce(0) { $0 + $1.value.count } }
    static func bounded(_ value: String, _ max: Int) -> String {
        let u = Array(value.utf16)
        return u.count <= max ? value : String(decoding: u[0..<max], as: UTF16.self)
    }
}
