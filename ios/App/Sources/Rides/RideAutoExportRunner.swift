// Automatic copies on the iPhone (RideAutoExportFolder + RideAutoExportRunner): the switch and the chosen folder,
// kept as a security-scoped bookmark under Android's key; a finished ride waits in the stored list until its
// Everything file is written; one pass at a time, on its own queue, never in the ride's save path. Off forgets the
// folder and drops the waiting rides and the last problem, as Android's set(false) does; recorded rides and saved
// files are untouched. A bookmark that no longer resolves, or resolves stale, is a folder problem: the row asks for
// the folder again.

import Foundation
import VoltKit

final class RideAutoExportRunner {
    /// Guards every read-modify-write of the stored keys between the main thread and the worker.
    private let lock = NSLock()
    let settings: UserDefaults
    private let worker = DispatchQueue(label: "volt.ride-auto-export", qos: .utility)
    /// The ride's Everything file written now, or nil when the ride is deleted (RideAutoExport.stores).
    var source: RideAutoExport.Source
    /// Called on the main thread after each pass: the stored problem before and after, and whether another was asked for.
    var done: ((RideAutoExport.Problem, RideAutoExport.Problem, Bool) -> Void)?
    /// Whether copies run at all. Off until the iPhone has the settings row and folder picker: an Android backup can
    /// restore the switch on, and with no way to see or choose a folder every pass would fail unseen. While off, no
    /// ride is queued and no pass starts; the stored keys are left as they are.
    static let settingsRowShipped = false
    var enabled = RideAutoExportRunner.settingsRowShipped
    /// Main thread only.
    private(set) var busy = false
    private var again = false

    init(settings: UserDefaults, source: @escaping RideAutoExport.Source) {
        self.settings = settings; self.source = source
        migrate()
    }

    // MARK: the stored choice

    var isOn: Bool {
        RideAutoExport.isOn(stored: settings.bool(forKey: RideAutoExport.on), legacyRouteCsv: settings.bool(forKey: RideAutoExport.legacyRouteCsv))
    }
    var problem: RideAutoExport.Problem { RideAutoExport.Problem.of(settings.string(forKey: RideAutoExport.problem) ?? "") }
    var pending: [String] { RideAutoExport.parse(settings.string(forKey: RideAutoExport.pending) ?? "") }

    /// Once at start: the retired Route CSV switch on becomes the switch on.
    private func migrate() {
        locked {
            guard settings.bool(forKey: RideAutoExport.legacyRouteCsv) else { return }
            settings.set(true, forKey: RideAutoExport.on); settings.set(false, forKey: RideAutoExport.legacyRouteCsv)
        }
    }

    /// The stored folder, resolved: nil when none was chosen; `stale` when it no longer resolves or resolves stale.
    func chosen() -> (url: URL?, stale: Bool)? {
        guard let data = settings.data(forKey: RideAutoExport.folder) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return (nil, true) }
        return (url, stale)
    }
    /// What the settings row says.
    var rowState: RideAutoExport.RowState {
        let folder = chosen()
        return RideAutoExport.rowState(on: isOn, folderStored: folder != nil, granted: folder?.url != nil && folder?.stale == false, problem: problem)
    }
    /// The folder's own name for the row (a value, not catalog text).
    var folderName: String? { chosen()?.url?.lastPathComponent }

    /// The picker returned a folder: keep it as a bookmark, turn auto-save on when the switch asked for it, clear the
    /// last problem. Throws when the bookmark can't be made; nothing is stored then.
    func keep(_ picked: URL, turnOn: Bool) throws {
        let scoped = picked.startAccessingSecurityScopedResource()
        defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
        let data = try picked.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        locked {
            settings.set(data, forKey: RideAutoExport.folder)
            settings.removeObject(forKey: RideAutoExport.problem)
            if turnOn { settings.set(true, forKey: RideAutoExport.on); settings.set(false, forKey: RideAutoExport.legacyRouteCsv) }
            if !isOn { settings.removeObject(forKey: RideAutoExport.folder) }
        }
    }
    /// Turns auto-save on or off; off forgets the folder and drops the waiting rides and the last problem.
    func set(on: Bool) {
        locked {
            settings.set(on, forKey: RideAutoExport.on); settings.set(false, forKey: RideAutoExport.legacyRouteCsv)
            if on { return }
            for key in [RideAutoExport.folder, RideAutoExport.pending, RideAutoExport.problem] { settings.removeObject(forKey: key) }
        }
    }
    /// A ride ended: it waits until its file has been written (stored first, so a later pass or relaunch finds it).
    func queue(_ rideId: String) {
        guard enabled else { return }
        locked {
            guard isOn else { return }
            settings.set(RideAutoExport.add(settings.string(forKey: RideAutoExport.pending) ?? "", rideId), forKey: RideAutoExport.pending)
        }
    }
    var waiting: Bool { locked { isOn && !pending.isEmpty } }

    // MARK: passes

    /// Main thread. Starts a pass over the waiting rides, or asks for another after the running one.
    func start() {
        guard enabled, waiting else { return }
        if busy { again = true; return }
        busy = true
        let before = problem
        worker.async { [self] in
            let after = pass()
            DispatchQueue.main.async { [self] in
                busy = false
                let more = again; again = false
                done?(before, after, more)
                if more { start() }
            }
        }
    }

    /// Worker. Reads the stored choice, writes the files, then stores what is still waiting.
    private func pass() -> RideAutoExport.Problem {
        let (on, ids, folder) = locked { (isOn, pending, chosen()) }
        if ids.isEmpty || !on { return .NONE }
        var directory: DirectoryFolder?
        if let url = folder?.url, folder?.stale == false { directory = DirectoryFolder(url) }
        let result = RideAutoExport.run(ids, source: source, folder: directory)
        directory?.close()
        return locked {
            // Turned off meanwhile: the list and the problem were already cleared; don't bring them back.
            guard isOn else { return .NONE }
            let left = RideAutoExport.remove(settings.string(forKey: RideAutoExport.pending) ?? "", result.finished)
            settings.set(left, forKey: RideAutoExport.pending)
            if result.problem == .NONE { settings.removeObject(forKey: RideAutoExport.problem) }
            else { settings.set(result.problem.id, forKey: RideAutoExport.problem) }
            return result.problem
        }
    }

    @discardableResult
    private func locked<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }
}

/// The chosen folder through FileManager, inside its security scope while a pass uses it. A folder that is gone
/// (deleted, unmounted, access withdrawn) is RideAutoExport.Unavailable; anything else is an ordinary failure.
final class DirectoryFolder: RideAutoExport.Folder {
    let url: URL
    private let scoped: Bool
    init(_ url: URL) { self.url = url; scoped = url.startAccessingSecurityScopedResource() }
    func close() { if scoped { url.stopAccessingSecurityScopedResource() } }

    private func reachable() throws {
        var directory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue,
              FileManager.default.isWritableFile(atPath: url.path) else { throw RideAutoExport.Unavailable("The folder could not be listed") }
    }
    func open(_ name: String) throws -> FileHandle? {
        try reachable()
        let file = url.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try FileHandle(forReadingFrom: file)
    }
    func delete(_ name: String) throws {
        let file = url.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
    func create(_ name: String, from data: URL) throws -> String {
        try reachable()
        try FileManager.default.copyItem(at: data, to: url.appendingPathComponent(name))
        return name
    }
    func rename(_ from: String, to: String) throws {
        try FileManager.default.moveItem(at: url.appendingPathComponent(from), to: url.appendingPathComponent(to))
    }
}

extension RideController {
    /// RideAutoExport.stores: the sheet's Everything export of a ride from the stores the recording wrote, into a
    /// staging folder in the caches; nil for a ride without an analysis (deleted). Only reads the stores.
    func autoExportSource(cache: URL = RideController.exportCache, zone: @escaping () -> TimeZone = { .current }) -> RideAutoExport.Source {
        let phoneDir = phoneDirectory
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return { [weak self] id in
            guard let self else { return nil }
            let (summary, journal) = self.queue.sync { () -> (RideStore.Summary?, URL?) in
                ((try? self.library?.get(id)) ?? nil, try? self.library?.journal(id))
            }
            guard let summary else { return nil }
            let raw = phoneDir.appendingPathComponent(id + "-phone.csv"), motion = phoneDir.appendingPathComponent(id + "-motion.csv")
            let hasRaw = FileManager.default.fileExists(atPath: raw.path), hasMotion = FileManager.default.fileExists(atPath: motion.path)
            var track: PhoneTrack?
            if hasRaw || hasMotion { track = try? PhoneTrack.load(id: id, raw: raw) }
            let staging = try RideExportFiles.newStaging(cache, now: self.wallClock())
            let name = RideAutoExport.everythingName(id, RideExportFiles.start(summary), zone: zone())
            let file = staging.appendingPathComponent(name)
            do {
                try RideExportFiles.write(.EVERYTHING_JSON, rideId: id, summary: summary,
                                          sources: RideExportFiles.Sources(journal: journal, phoneRaw: hasRaw ? raw : nil, motion: hasMotion ? motion : nil),
                                          track: track, appVersion: version, zone: zone(), to: file)
            } catch { RideExportFiles.remove(staging); throw error }
            return RideAutoExport.Output(name: name, file: file, owned: staging)
        }
    }
}
