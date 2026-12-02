// Port of RideHold.java: rides the short-ride rule discarded (RideStore.kept), held for KEEP_MS so Undo can bring one
// back. Each is a folder named by its ride id under the holding folder (outside the ride list and every backup). Its
// files are moved in and back exactly as they were, never copied; the folder's modified time is when the ride was held.
// Android's migrate() (from the pre-2.0.7 cache folder) has no iPhone counterpart and isn't ported.
import Foundation

public final class RideHold {
    /// How long a discarded ride stays restorable.
    public static let keepMs: Int64 = 24 * 60 * 60 * 1000
    public let root: URL
    private let files = FileManager.default
    private let lock = NSLock()

    public init(root: URL) { self.root = root }

    /// Ride ids are UUIDs: only one in its own canonical form (either case) names an entry (UUID.fromString round trip).
    public static func validId(_ id: String?) -> Bool {
        guard let id, let uuid = UUID(uuidString: id) else { return false }
        return uuid.uuidString.caseInsensitiveCompare(id) == .orderedSame
    }
    private func entry(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    private func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return files.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }
    private func isFile(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return files.fileExists(atPath: url.path, isDirectory: &directory) && !directory.boolValue
    }

    /// Whether the ride is held now.
    public func holds(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return RideHold.validId(id) && isDirectory(entry(id))
    }

    /// Moves the ride's files (those that exist) into a new holding entry stamped with wallMs. False when nothing could be
    /// held: then whatever moved is put back, and the caller keeps the ride.
    public func hold(_ id: String, wallMs: Int64, files moving: [URL]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard RideHold.validId(id) else { return false }
        let entry = entry(id)
        if files.fileExists(atPath: entry.path) { return false }
        do {
            try prepare()
            try files.createDirectory(at: entry, withIntermediateDirectories: false)
        } catch { return false }
        if !moveIn(entry, moving) { putBack(entry, moving); try? files.removeItem(at: entry); return false }
        stamp(entry, Swift.max(0, wallMs))
        return true
    }

    /// Adds files (those that exist) to a held ride, keeping its stamp. False when it isn't held or a move failed.
    public func add(_ id: String, files adding: [URL]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard RideHold.validId(id) else { return false }
        let entry = entry(id)
        guard isDirectory(entry) else { return false }
        let kept = modified(entry)
        let moved = moveIn(entry, adding)
        stamp(entry, kept)
        return moved
    }

    /// Moves a held ride back: its journal to `journal`, and each other held file to the target of the same name. Nothing
    /// moves unless the journal is held and no target already exists; then the entry is removed.
    public func restore(_ id: String, journal: URL, others: [URL]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard RideHold.validId(id) else { return false }
        let entry = entry(id)
        guard isFile(entry.appendingPathComponent(journal.lastPathComponent)) else { return false }
        var targets = others.filter { isFile(entry.appendingPathComponent($0.lastPathComponent)) }
        targets.append(journal)
        for target in targets where files.fileExists(atPath: target.path) { return false }
        for target in targets {
            let parent = target.deletingLastPathComponent()
            if !isDirectory(parent) { do { try files.createDirectory(at: parent, withIntermediateDirectories: true) } catch { return false } }
        }
        // The journal last: once it is back, the ride is in the list with its phone files beside it.
        for target in targets {
            do { try files.moveItem(at: entry.appendingPathComponent(target.lastPathComponent), to: target) } catch { return false }
        }
        try? files.removeItem(at: entry)
        return true
    }

    /// Removes every entry held more than keepMs before nowWallMs, or stamped more than keepMs after it (a clock set back).
    /// Anything in the holding folder that isn't a folder goes too. Returns the ids removed.
    @discardableResult public func purge(nowWallMs: Int64) -> [String] {
        lock.lock(); defer { lock.unlock() }
        var removed: [String] = []
        guard let entries = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return removed }
        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if !isDirectory(entry) { try? files.removeItem(at: entry); continue }
            let age = nowWallMs - modified(entry)
            if age > RideHold.keepMs || age < -RideHold.keepMs { try? files.removeItem(at: entry); removed.append(entry.lastPathComponent) }
        }
        return removed
    }

    /// When the ride was held (the entry's stamp), or nil when it isn't.
    public func heldAt(_ id: String) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        guard RideHold.validId(id), isDirectory(entry(id)) else { return nil }
        return modified(entry(id))
    }

    /// Makes the holding folder, kept out of device backups (iCloud, a computer's): a held ride is outside every backup.
    func prepare() throws {
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    private func moveIn(_ entry: URL, _ moving: [URL]) -> Bool {
        for file in moving where isFile(file) {
            do { try files.moveItem(at: file, to: entry.appendingPathComponent(file.lastPathComponent)) } catch { return false }
        }
        return true
    }
    private func putBack(_ entry: URL, _ moving: [URL]) {
        for file in moving {
            let held = entry.appendingPathComponent(file.lastPathComponent)
            if isFile(held) && !files.fileExists(atPath: file.path) { try? files.moveItem(at: held, to: file) }
        }
    }
    private func modified(_ url: URL) -> Int64 {
        guard let date = (try? files.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return 0 }
        return Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }
    private func stamp(_ url: URL, _ ms: Int64) {
        try? files.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(ms) / 1000)], ofItemAtPath: url.path)
    }
}
