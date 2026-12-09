// Automatic copies on the iPhone (RideAutoExportFolder + RideAutoExportRunner): the switch and the chosen folder,
// kept as a security-scoped bookmark under Android's key; a finished ride waits in the stored list until its
// Everything file is written; one pass at a time, on its own queue, never in the ride's save path. Off forgets the
// folder and drops the waiting rides and the last problem, as Android's set(false) does; recorded rides and saved
// files are untouched. A bookmark that no longer resolves is a folder problem: the row asks for the folder again. One
// that resolves but is stale (iOS moved or renamed the folder) is made again and saving carries on, as Apple asks.
//
// iPhone: a ride often ends with Volt out of sight, where iOS may suspend it, so each pass asks iOS for background
// time (beginBackgroundTask, about 30 s) and gives it back when it ends. A pass iOS cuts short leaves its rides waiting
// (the list is trimmed only after a write), and they go at the next pass: Android's (a ride saved, a folder chosen, the
// library opening at launch) and, on the iPhone, Volt coming to the front with rides waiting and no folder problem.

import Combine
import Foundation
import UIKit
import VoltKit

/// iOS's background time for one pass, behind a seam so tests can watch it.
protocol RideAutoExportBackground: AnyObject {
    /// Asks for background time; `expired` runs if iOS ends it first. Nil when none was given.
    func begin(_ expired: @escaping () -> Void) -> UIBackgroundTaskIdentifier?
    func end(_ task: UIBackgroundTaskIdentifier)
}

final class SystemAutoExportBackground: RideAutoExportBackground {
    func begin(_ expired: @escaping () -> Void) -> UIBackgroundTaskIdentifier? {
        let task = UIApplication.shared.beginBackgroundTask(withName: "volt.ride-auto-save", expirationHandler: expired)
        return task == .invalid ? nil : task
    }
    func end(_ task: UIBackgroundTaskIdentifier) { UIApplication.shared.endBackgroundTask(task) }
}

final class RideAutoExportRunner: ObservableObject {
    /// Guards every read-modify-write of the stored keys between the main thread and the worker.
    private let lock = NSLock()
    let settings: UserDefaults
    private let worker = DispatchQueue(label: "volt.ride-auto-export", qos: .utility)
    /// The ride's Everything file written now, or nil when the ride is deleted (RideAutoExport.stores).
    var source: RideAutoExport.Source
    /// Called on the main thread after each pass: the stored problem before and after, and whether another was asked for.
    var done: ((RideAutoExport.Problem, RideAutoExport.Problem, Bool) -> Void)?
    /// Whether copies run at all (tests turn them off). While off, no ride is queued and no pass starts.
    var enabled = true
    /// Whether the ride library is open, so a pass reads real rides (one read before then would look deleted). Set by
    /// the app (AppModel+AutoSave); RideController's own starts come after the library opened.
    var ready: () -> Bool = { true }
    /// iOS's background time for each pass.
    var background: RideAutoExportBackground = SystemAutoExportBackground()
    /// The bookmark resolved: its folder and whether iOS calls it stale; nil when it no longer resolves. Tests replace it.
    var resolve: (Data) -> (url: URL, stale: Bool)? = { data in
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        return (url, stale)
    }
    /// A folder's bookmark, made inside its security scope. Tests replace it.
    var makeBookmark: (URL) throws -> Data = { url in
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    /// Bumped on the main thread whenever what the settings rows show may have changed.
    @Published private(set) var revision = 0
    /// Main thread only.
    private(set) var busy = false
    private var again = false
    /// Back up & restore's pause (the app writer's pause until its resume): no pass starts. Main thread only.
    private(set) var pausedForBackup = false
    private var task: UIBackgroundTaskIdentifier?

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

    /// Once at start: the retired Route CSV switch on becomes the switch on, and a folder an earlier build kept as raw
    /// Data is kept as text, so a restore (which keeps this phone's String) can't drop it.
    private func migrate() {
        locked {
            if settings.string(forKey: RideAutoExport.folder) == nil, let raw = settings.data(forKey: RideAutoExport.folder) {
                storeBookmark(raw)
            }
            guard settings.bool(forKey: RideAutoExport.legacyRouteCsv) else { return }
            settings.set(true, forKey: RideAutoExport.on); settings.set(false, forKey: RideAutoExport.legacyRouteCsv)
        }
    }

    /// The folder's bookmark as stored: base64 text under Android's key, which the preferences registry keeps as this
    /// phone's String (PrefsRegistry.rideAutoExportFolder), so a restore on this phone keeps it as the phone's own.
    /// An earlier build stored the raw Data: read too, and written as text at the next keep.
    var storedBookmark: Data? {
        if let text = settings.string(forKey: RideAutoExport.folder) { return Data(base64Encoded: text) ?? Data() }
        return settings.data(forKey: RideAutoExport.folder)
    }
    private func storeBookmark(_ data: Data) { settings.set(data.base64EncodedString(), forKey: RideAutoExport.folder) }

    /// The stored folder, resolved: nil when none was chosen; a nil url when it no longer resolves. `stale`: it resolves,
    /// but its bookmark should be made again (refreshed()).
    func chosen() -> (url: URL?, stale: Bool)? {
        guard let data = storedBookmark else { return nil }
        guard let found = resolve(data) else { return (nil, true) }
        return (found.url, found.stale)
    }
    /// The stored folder for a pass: a stale bookmark is made again and kept (only if the stored one is still that
    /// bookmark: a folder picked meanwhile wins); one that can't be made again is still used as resolved this time.
    private func refreshed(_ data: Data?) -> URL? {
        guard let data, let found = resolve(data) else { return nil }
        if found.stale, let fresh = try? makeBookmark(found.url) {
            locked { if storedBookmark == data { storeBookmark(fresh) } }
        }
        return found.url
    }
    /// What the settings row says. A stale bookmark still counts as granted (the next pass makes it again); a folder
    /// that turns out unreachable is the pass's FOLDER problem.
    var rowState: RideAutoExport.RowState {
        let folder = chosen()
        return RideAutoExport.rowState(on: isOn, folderStored: folder != nil, granted: folder?.url != nil, problem: problem)
    }
    /// Whether auto-save can be turned on without the picker (RideAutoExportFolder.ready): a folder is stored and resolves.
    var folderReady: Bool { chosen()?.url != nil }
    /// The folder's own name for the row (a value, not catalog text): iOS's name for it, else its last path part; nil
    /// when neither can be read.
    var folderName: String? {
        guard let url = chosen()?.url else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
        return name.isEmpty || name == "/" ? nil : name
    }

    /// The picker returned a folder: keep it as a bookmark, turn auto-save on when the switch asked for it, clear the
    /// last problem. Throws when the bookmark can't be made; nothing is stored then.
    func keep(_ picked: URL, turnOn: Bool) throws {
        let data = try makeBookmark(picked)
        defer { changed() }
        locked {
            storeBookmark(data)
            settings.removeObject(forKey: RideAutoExport.problem)
            if turnOn { settings.set(true, forKey: RideAutoExport.on); settings.set(false, forKey: RideAutoExport.legacyRouteCsv) }
            if !isOn { settings.removeObject(forKey: RideAutoExport.folder) }
        }
    }
    /// Turns auto-save on or off; off forgets the folder and drops the waiting rides and the last problem.
    func set(on: Bool) {
        defer { changed() }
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

    /// The switch was tapped (MoreScreen.autoSaveSwitch): true when the folder picker must open first (on with no usable
    /// folder: the switch stays off until a folder is kept); otherwise the choice is stored.
    func switchTapped(on: Bool) -> Bool {
        if on && !folderReady { return true }
        set(on: on)
        return false
    }
    /// The picker returned a folder (RideAutoExportPickerActivity): keep it, then retry what is waiting
    /// (ScooterService.rideAutoExportFolderChosen). False when it couldn't be kept; nothing changed then.
    @discardableResult
    func picked(_ url: URL, turnOn: Bool) -> Bool {
        do { try keep(url, turnOn: turnOn) } catch { return false }
        start()
        return true
    }
    /// Volt came to the front (iPhone only): iOS may have cut a background pass short, so rides still waiting go now,
    /// unless the folder itself is the problem (that waits for the rider to choose it again).
    func cameToFront() {
        guard problem != .FOLDER else { return }
        start()
    }

    private func changed() {
        if Thread.isMainThread { revision &+= 1 } else { DispatchQueue.main.async { [self] in revision &+= 1 } }
    }

    // MARK: passes

    /// Main thread. Starts a pass over the waiting rides, or asks for another after the running one.
    func start() {
        guard enabled, !pausedForBackup, ready(), waiting else { return }
        if busy { again = true; return }
        busy = true
        let before = problem
        // One stretch of background time covers the passes that follow each other (again).
        if task == nil { task = background.begin { [weak self] in self?.endBackground() } }
        worker.async { [self] in
            let after = pass()
            DispatchQueue.main.async { [self] in
                busy = false
                let more = again; again = false
                revision &+= 1
                done?(before, after, more)
                if more { start() }
                if !busy { endBackground() }
            }
        }
    }

    /// Back up & restore pauses the app's writers (ScooterService's dataMaintenance): from the main thread, no pass
    /// starts; then, off it, the backup waits for a pass already on the worker (busy() refused one that was running, so
    /// this only catches one that started in between).
    func pauseForBackup() { pausedForBackup = true }
    func waitForPass() { worker.sync {} }
    /// The backup is done: passes may run again, and any waiting go now.
    func resumeAfterBackup() {
        pausedForBackup = false
        start()
    }

    /// Gives iOS its background time back, once: when the passes end, or when iOS ends it first.
    private func endBackground() {
        guard let t = task else { return }
        task = nil
        background.end(t)
    }

    /// Worker. Reads the stored choice, writes the files, then stores what is still waiting.
    private func pass() -> RideAutoExport.Problem {
        let (on, ids, stored) = locked { (isOn, pending, storedBookmark) }
        if ids.isEmpty || !on { return .NONE }
        var directory: DirectoryFolder?
        if let url = refreshed(stored) { directory = DirectoryFolder(url) }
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
/// (deleted, unmounted, access withdrawn) is RideAutoExport.Unavailable; anything else is an ordinary failure. Every
/// read, write, delete and rename goes through NSFileCoordinator, so a folder another app provides (iCloud Drive,
/// Dropbox and others in Files) sees each change whole, as the provider expects.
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

    /// Runs `work` under a coordinated read of `file`; its error, or the coordinator's, is thrown.
    private func reading<T>(_ file: URL, _ work: (URL) throws -> T) throws -> T {
        var result: Result<T, Error>?
        var refused: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: file, options: [], error: &refused) { at in result = Result { try work(at) } }
        if let refused { throw refused }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }
    /// Runs `work` under a coordinated write of `file`; its error, or the coordinator's, is thrown.
    private func writing(_ file: URL, _ options: NSFileCoordinator.WritingOptions, _ work: (URL) throws -> Void) throws {
        var result: Result<Void, Error>?
        var refused: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: file, options: options, error: &refused) { at in result = Result { try work(at) } }
        if let refused { throw refused }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
    }

    /// Whether the named file holds exactly data's bytes (nil: no such file), compared inside the coordinated read, so a
    /// provider can't change the file between the claim and the comparison.
    func same(_ name: String, as data: URL) throws -> Bool? {
        try reachable()
        return try reading(url.appendingPathComponent(name)) { at in
            guard FileManager.default.fileExists(atPath: at.path) else { return nil }
            let existing = try FileHandle(forReadingFrom: at)
            defer { try? existing.close() }
            return try RideAutoExport.same(existing, data)
        }
    }
    func open(_ name: String) throws -> FileHandle? {
        try reachable()
        return try reading(url.appendingPathComponent(name)) { at in
            FileManager.default.fileExists(atPath: at.path) ? try FileHandle(forReadingFrom: at) : nil
        }
    }
    func delete(_ name: String) throws {
        let file = url.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try writing(file, .forDeleting) { at in
            if FileManager.default.fileExists(atPath: at.path) { try FileManager.default.removeItem(at: at) }
        }
    }
    func create(_ name: String, from data: URL) throws -> String {
        try reachable()
        try writing(url.appendingPathComponent(name), .forReplacing) { at in try FileManager.default.copyItem(at: data, to: at) }
        return name
    }
    func rename(_ from: String, to: String) throws {
        let source = url.appendingPathComponent(from), target = url.appendingPathComponent(to)
        var result: Result<Void, Error>?
        var refused: NSError?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        coordinator.coordinate(writingItemAt: source, options: .forMoving, writingItemAt: target, options: .forReplacing,
                               error: &refused) { from, to in
            result = Result {
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            }
        }
        if let refused { throw refused }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        try result.get()
    }
}

extension RideController {
    /// RideAutoExport.stores: the sheet's Everything export of a ride from the stores the recording wrote, into a
    /// staging folder in the caches; nil for a ride without an analysis (deleted). Only reads the stores.
    /// `written`: tests only, called once the file is written and before the ride is checked again (a throw there stands
    /// for the check's own). A ride id the library can never read (not a ride id at all) finishes as a deleted ride, never
    /// waiting for ever; any error once the staging folder exists removes it.
    func autoExportSource(cache: URL = RideController.exportCache, zone: @escaping () -> TimeZone = { .current },
                          written: @escaping (String) throws -> Void = { _ in }) -> RideAutoExport.Source {
        let phoneDir = phoneDirectory
        let version: String? = AppVersionName.name
        return { [weak self] id in
            guard let self else { return nil }
            // A ride that can't be read now is a save problem (retried), never a deleted ride: only a library that answers
            // "no such ride" drops it. The phone recorder's last batch first, as the manual export (loadPhoneTrack): a
            // copy right after a stop reads the phone files whole.
            let (summary, journal) = try self.queue.sync { () throws -> (RideStore.Summary?, URL?) in
                guard let library = self.library else { throw CocoaError(.fileReadUnknown) }
                self.phone?.drain()
                do { return (try library.get(id), try? library.journal(id)) } catch RideJournal.Failure.invalidRideId { return (nil, nil) }
            }
            // A simulated ride never leaves the phone (#1028 r2): finished as a deleted ride is, with no file.
            guard let summary, !RideStore.simulated(summary.scooterId) else { return nil }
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
                try written(id)
                // Deleted while the file was being written: what was written may be partial, so nothing is saved and the
                // ride finishes as a deleted one does.
                let still = try self.queue.sync { () throws -> Bool in
                    guard let library = self.library else { throw CocoaError(.fileReadUnknown) }
                    return try library.get(id) != nil
                }
                guard still else { RideExportFiles.remove(staging); return nil }
            } catch { RideExportFiles.remove(staging); throw error }
            return RideAutoExport.Output(name: name, file: file, owned: staging)
        }
    }
}
