// The replay kit's "Swift wrote it, Java reads it" step (volt-digest rewrite): a backup staged by VoltKit, then written
// again by VoltKit's own writers into Android's format. Synthetic files only (tools/ios/replay-check.sh).
import Foundation

public enum BackupRewrite {
    /// The work folder is removed afterwards, also when it fails; a failed write leaves no output.
    public static func rewrite(_ input: URL, to output: URL, work: URL, password: String?) throws {
        defer { try? FileManager.default.removeItem(at: work) }
        do { try write(input, to: output, work: work, password: password) }
        catch { try? FileManager.default.removeItem(at: output); throw error }
    }
    private static func write(_ input: URL, to output: URL, work: URL, password: String?) throws {
        let storage = FixtureBackupStorage(root: work)
        let prepared = try BackupArchive.stage(storage, file: input, password: password)
        defer { try? BackupArchive.discard(storage, prepared) }
        let sink = try FileSink(creating: output)
        let files = prepared.data.appendingPathComponent("files")
        switch prepared.kind {
        case "rides":
            var names: [String: String] = [:]
            for source in prepared.sources { names[source.id] = source.name }
            try RideArchive.write(files: files, sink, profileNames: names)
        case "v1", "v2":
            try BackupArchive.write(sink, password: password ?? "", categories: prepared.categories.keys, preferences: prepared.preferences,
                                    sources: BackupSourceFiles(files: files, database: prepared.data.appendingPathComponent(BackupArchive.DATABASE)),
                                    versionCode: max(1, prepared.appVersionCode))
        default:
            try sink.close(); try? FileManager.default.removeItem(at: output)
            throw BackupError.io("Only backups and ride files are written again")
        }
        try sink.close()
    }
}

extension BackupRewrite {
    /// The kit's "and back" check through the iPhone's own stores: a backup restored onto a fresh phone (stage with the
    /// scooter IDs brought to the iPhone's spelling, Replace everything when the backup is complete, else Add with every suggested destination, applied with the writers
    /// paused) into AppBackupStorage over a work folder, a private settings suite and a Keychain double; then a backup of
    /// the categories it held written from those stores (AppBackup.write), so Java can read what the phone's stores give.
    /// The work folder and the settings suite are removed afterwards; a failed run leaves no output.
    public static func throughStores(_ input: URL, to output: URL, work: URL, password: String?) throws {
        let suite = "volt-stores-round-trip-" + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw BackupError.io("No settings suite") }
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: work) }
        do {
            let storage = try AppBackupStorage(root: work, defaults: defaults, scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults)),
                                               secrets: InMemorySecretBackend(), versionCode: Int32.max, history: FixtureHistoryDatabase(), layouts: FixtureLayoutReader())
            let prepared = try AppBackup.stage(storage, file: input, password: password)
            // Staged as the newest app (a backup from a newer app is refused); written with the original's version code.
            storage.versionCode = max(1, prepared.appVersionCode)
            // Replace everything when the backup allows it (complete, every category), else Add with every suggested destination.
            let replace = prepared.complete && Set(prepared.categories.keys) == Set(BackupArchive.CATEGORIES)
            var chosen = OrderedMap<String>()
            if !replace { for d in try AppBackup.destinations(storage, prepared, prepared.categories.keys) { chosen.put(d.source, d.suggested ?? BackupArchive.SKIP) } }
            try AppBackup.apply(storage, try AppBackup.plan(storage, prepared, prepared.categories.keys, replace: replace, chosen: replace ? nil : chosen))
            try AppBackup.write(storage, to: output, password: password ?? "", categories: prepared.categories.keys,
                                now: Date(timeIntervalSince1970: Double(prepared.createdAtMs) / 1000))
        } catch { try? FileManager.default.removeItem(at: output); throw error }
    }
}
