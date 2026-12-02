// The replay kit's path rules (volt-digest and tests/RealDataDigest.java): checked before any file is created.
import Foundation

public enum DigestPaths {
    /// Why the paths can't be used, or nil. The output must not exist yet and must lie outside the input folder; the
    /// work folder (removed recursively afterwards) must not exist and must not overlap the input folder.
    public static func problem(folder: URL, output: URL, work: URL) -> String? {
        let f = real(folder) + "/", o = real(output), w = real(work) + "/"
        if FileManager.default.fileExists(atPath: output.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: output.path)) != nil {
            return "The output already exists: \(output.path)"
        }
        if (o + "/").hasPrefix(f) { return "The output is inside the input folder: \(output.path)" }
        if FileManager.default.fileExists(atPath: work.path) || w.hasPrefix(f) || f.hasPrefix(w) {
            return "The work folder exists or overlaps the input folder: \(work.path)"
        }
        return nil
    }
    /// The absolute path with links resolved, for the part that exists (a new file's folder).
    static func real(_ url: URL) -> String {
        let standard = url.standardizedFileURL
        if FileManager.default.fileExists(atPath: standard.path) { return standard.resolvingSymlinksInPath().path }
        return standard.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(standard.lastPathComponent).path
    }
}
