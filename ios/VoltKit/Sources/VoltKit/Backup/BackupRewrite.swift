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
