// The app's calls around the backup engine (AppDataBackup.java and BackupActivity's order of calls): stage a picked
// file (and bring its scooter identifiers to the iPhone's spelling), plan, apply with every writer paused, and write a
// backup of chosen categories, recording KeyBackups' fingerprints once its file is saved. No screen: the screens pull
// request calls these.
import Foundation

public enum AppBackup {
    /// The Android version code this port implements (AndroidManifest.xml's android:versionCode): the newest app a backup
    /// may come from (BackupArchive refuses a higher one with "needs a newer app"), and the version code the iPhone
    /// writes into its own backups, so Android reads them as its own. Raised with Android's: AndroidVersionCodeTests fails
    /// the moment the manifest moves past it.
    public static let ANDROID_VERSION_CODE: Int32 = 68

    /// Stages a picked file (BackupArchive.stage), then renames its scooter identifiers to the iPhone's spelling.
    /// `progress`: the Restore screen's bar for opening the file (2.0.9); the file's size fills its first part.
    public static func stage(_ storage: AppBackupStorage, file: URL, password: String?, progress: RestoreProgress = .none) throws -> BackupPrepared {
        if progress.sourceBytes < 0 { progress.sourceBytes = BackupArchive.size(file) }
        return try following(storage, progress) {
            let prepared = try BackupArchive.stage(storage, file: file, password: password)
            do { return try canonicalize(storage, prepared) }
            catch { try? BackupArchive.discard(storage, prepared); throw error }
        }
    }
    /// Runs one engine call with the storage reporting into `progress` (the backup worker runs one call at a time).
    static func following<T>(_ storage: AppBackupStorage, _ progress: RestoreProgress, _ body: () throws -> T) throws -> T {
        storage.progress = progress
        defer { storage.progress = .none }
        return try body()
    }

    /// A backup's profile IDs that are UUIDs written another way (Android writes them in lower case) become the iPhone's
    /// spelling, SavedScooter.id.uuidString, in the private staged copy, all together: the per-scooter settings' keys,
    /// `profiles.items` and `active`, the ride and charge journals' scooter, and the history database's profile rows.
    /// Then the copy is read again (BackupArchive.finish), so the planner sees one spelling everywhere and a restored
    /// scooter's settings, rides, charges and history stay attached to it.
    static func canonicalize(_ storage: AppBackupStorage, _ prepared: BackupPrepared) throws -> BackupPrepared {
        var map: [String: String] = [:]
        for source in prepared.sources {
            if let uuid = UUID(uuidString: source.id), uuid.uuidString != source.id { map[source.id] = uuid.uuidString }
        }
        guard !map.isEmpty else { return prepared }
        var prefs = BackupPrefs()
        for name in BackupPreferences.namespaces {
            var values = OrderedMap<BackupValue>()
            for (key, value) in prepared.preferences[name]?.entries ?? [] {
                var renamed = key
                if let rule = PrefsRegistry.rule(name, key), rule.perProfile, let id = rule.profile(key), let to = map[id], let r = rule.rename(key, to: to) { renamed = r }
                values.put(renamed, value)
            }
            if name == "profiles" {
                if case let .string(items)? = values["items"] { values.put("items", .string(try renameItems(items, map))) }
                if case let .string(active)? = values["active"], let to = map[active] { values.put("active", .string(to)) }
            }
            prefs.put(name, values)
        }
        let files = prepared.data.appendingPathComponent("files")
        let rides = try renameRides(storage.progress, files, prepared.rides, map)
        for charge in prepared.charges where charge.readable { if let to = map[charge.profile] { try BackupArchive.reassignCharge(files.appendingPathComponent(charge.path), to) } }
        let database = prepared.data.appendingPathComponent(BackupArchive.DATABASE)
        if FileManager.default.fileExists(atPath: database.path) { try storage.history.rename(database, map) }
        var table = OrderedMap<BackupSource>()
        for s in prepared.sources { let id = map[s.id] ?? s.id; table.put(id, BackupSource(id: id, name: s.name, serial: s.serial)) }
        let result = try BackupArchive.finish(storage, prepared.kind, prepared.directory, prepared.data, prepared.createdAtMs, prepared.complete,
                                              prepared.categories.keys, prefs, table, prepared.fileCount, prepared.totalBytes, checked: rides)
        result.appVersionCode = prepared.appVersionCode
        return result
    }
    /// Every readable ride whose scooter `map` renames, its journal written again for the new spelling, side by side on a
    /// few threads (2.0.9; one after another this was most of the 7 minutes the owner's restore sat on Checking backup).
    /// Staging already checked each ride's files: a rewritten journal is checked again as staging would (its text; its
    /// replay names the new spelling, reassignJournal's own check), and its START clocks, the only other thing staging
    /// reads from it, are unchanged. Sidecars aren't touched. The list keeps staging's order.
    static func renameRides(_ progress: RestoreProgress, _ files: URL, _ rides: [BackupRecording], _ map: [String: String]) throws -> [BackupRecording] {
        let renamed = rides.enumerated().filter { $0.element.readable && map[$0.element.profile] != nil }
        guard !renamed.isEmpty else { return rides }
        progress.step(.matching, Int64(renamed.count), .items)
        let slots = BackupArchive.RideSlots(rides.count)
        for (index, ride) in rides.enumerated() where !(ride.readable && map[ride.profile] != nil) { slots.put(index, ride) }
        try RestoreWorkers.with { workers in
            for (index, ride) in renamed {
                let to = map[ride.profile]!
                workers.run {
                    let journal = files.appendingPathComponent(ride.path)
                    try RideArchive.reassignJournal(journal, to)
                    if (try? RideArchive.validateText(journal, scooter: true, motion: false)) != nil {
                        slots.put(index, BackupRecording(id: ride.id, path: ride.path, profile: to, wall: ride.wall, mono: ride.mono, readable: true, group: ride.group))
                    } else {
                        slots.put(index, BackupRecording(id: ride.id, path: ride.path, profile: "", wall: 0, mono: 0, readable: false, group: ride.group))
                    }
                    progress.add(1)
                }
            }
        }
        return slots.all
    }
    static func renameItems(_ items: String, _ map: [String: String]) throws -> String {
        let elements = try BackupJson.elements(items, BackupProfiles.MAX_DEPTH).map { element -> String in
            guard case var .object(o) = try BackupJson.parse(element, BackupProfiles.MAX_DEPTH), case let .string(id)? = o["id"], let to = map[id] else { return element }
            o.put("id", .string(to))
            return MaintenanceJson.write(.object(o))
        }
        return "[" + elements.joined(separator: ",") + "]"
    }

    public static func destinations(_ storage: AppBackupStorage, _ prepared: BackupPrepared, _ categories: [String]) throws -> [BackupDestination] {
        try refuseHeld(storage)
        return try BackupArchive.destinations(storage, prepared, categories)
    }
    /// A merge restore into a held list (SavedScooterStore.held) is refused, nothing written, with the engine's message
    /// (Android: BackupArchive.profiles refuses the held list). Back up's view sets the rest aside, so the planner alone
    /// wouldn't see it. Replace everything goes on: its write sets the list aside first (AppBackupStorage.writeScooters).
    static func refuseHeld(_ storage: AppBackupStorage) throws {
        storage.scooters.reload()
        if storage.scooters.held { throw BackupError("backup_engine_saved_scooters_phone_cant_read") }
    }
    /// Back up holds saved scooter data Volt can't read (its note, Android's BackupArchive.keepsUnreadable): the one rule
    /// the file and the note share.
    public static func keepsUnreadable(_ storage: AppBackupStorage) throws -> Bool {
        storage.scooters.reload()
        return !SavedScooterList.texts(try storage.unreadableView()).isEmpty
    }
    /// Planning an Add re-associates the staged journals in place (onto the chosen scooters). Replace everything installs
    /// the staged files as they are, so before a Replace is planned every staged ride and charge journal is put back to
    /// the scooter the backup holds it under (#716's gate for the screens: Add previewed, then Replace on one file).
    /// A review kept each journal it re-associated as the backup held it (BackupArchive.match, `originals/`), so the
    /// Replace plan moves those back by a rename and rewrites none (2.0.9; it used to rewrite every journal back).
    /// `progress`: the Restore screen's bar for the review.
    public static func plan(_ storage: AppBackupStorage, _ prepared: BackupPrepared, _ categories: [String], replace: Bool, chosen: OrderedMap<String>?,
                            progress: RestoreProgress = .none) throws -> BackupPlan {
        if replace { try refusePendingUnsaved(storage, prepared); try refuseKeyOverwrite(storage, prepared) } else { try refuseHeld(storage) }
        return try following(storage, progress) { try BackupArchive.plan(storage, prepared, categories, replace: replace, chosen: chosen) }
    }
    /// Replace everything never writes over an owner key no readable record names (AppBackupStorage.writeKeys refuses
    /// it): refused at the review, before anything is written, rather than rolled back. Its guard no longer counts such
    /// keys (joinsSetAside: Replace keeps them), so this is the check that a backup naming that scooter with another key
    /// can't go on (#1004 r2 F11).
    static func refuseKeyOverwrite(_ storage: AppBackupStorage, _ prepared: BackupPrepared) throws {
        storage.scooters.reload()
        for p in prepared.profiles where !p.identity.isEmpty {
            guard let id = UUID(uuidString: p.id), storage.scooters.scooter(id) == nil, let here = storage.keys.keyText(for: id) else { continue }
            if here != OwnerKeyText.normalize(p.identity) { throw BackupError("backup_engine_replace_owner_key_unsaved") }
        }
    }
    /// Whether this phone has data a restore of `prepared` should merge into rather than replace (BackupArchive.hasData),
    /// where set-aside text the chosen backup holds doesn't count: the same text in its own set-aside text, or an owner
    /// key it holds under the same scooter ID. After Volt is deleted and installed again, iOS keeps the Keychain's owner
    /// keys, and a backup made before holds them, so the phone counts as new (#1004 r2 F11). Any other set-aside text
    /// still counts, and so do the iPhone's simulated rides, which no backup counts (BackupArchive.hasData; #1029 r5).
    public static func hasData(_ storage: AppBackupStorage, _ prepared: BackupPrepared) -> Bool {
        guard let live = try? storage.preferences() else { return true }
        if case let .string(aside)? = live["profiles"]?["unreadable"] {
            var theirs: [String] = []
            if case let .string(text)? = prepared.preferences["profiles"]?["unreadable"] { theirs = SavedScooterList.texts(text) }
            for text in SavedScooterList.texts(aside) where !theirs.contains(text) && !holdsKey(prepared, text) { return true }
        }
        guard let counts = try? BackupArchive.inventory(storage) else { return true }
        if ["scooters", "rides", "charges", "history"].contains(where: { (counts[$0]?[0] ?? 0) > 0 }) { return true }
        return !RideArchive.simulatedRides(storage.files).isEmpty
    }
    /// A Keychain key's own text (`{"id","identity"}`) whose scooter the backup holds with that key.
    static func holdsKey(_ prepared: BackupPrepared, _ text: String) -> Bool {
        guard let parsed = try? BackupJson.parse(text, BackupProfiles.MAX_DEPTH), case let .object(o) = parsed, o.count == 2,
              case let .string(id)? = o["id"], case let .string(identity)? = o["identity"], BackupProfiles.hex12(identity) else { return false }
        return prepared.profiles.contains { $0.id == id && $0.configured && JavaText.equalsIgnoreCase($0.identity, identity) }
    }
    /// Back up's list counts (BackupArchive.inventory), with Scooters also counting the scooters only set-aside text
    /// names (one per scooter ID, one per text naming none), so Scooters can be ticked when that is all there is
    /// (#1004 r2 F16).
    public static func inventory(_ storage: AppBackupStorage) throws -> OrderedMap<[Int64]> {
        var result = try BackupArchive.inventory(storage)
        let texts = SavedScooterList.texts(try storage.unreadableView())
        guard !texts.isEmpty, var counts = result["scooters"] else { return result }
        counts[0] += Int64(setAsideOnly(texts, storage.scooters.scooters.map(\.id.uuidString)))
        result.put("scooters", counts)
        return result
    }
    /// The scooters only set-aside text names: one per scooter ID no readable record has, one per text naming none.
    /// Back up's count (inventory) and a staged backup's (BackupArchive.finish, #1029 r1 F03) both use it.
    static func setAsideOnly(_ texts: [String], _ readableIDs: [String]) -> Int {
        let readable = Set(readableIDs.map { UUID(uuidString: $0)?.uuidString ?? $0 })
        var aside = Set<String>()
        for text in texts {
            if let parsed = try? BackupJson.parse(text, BackupProfiles.MAX_DEPTH), case let .object(o) = parsed,
               case let .string(raw)? = o["id"], let id = UUID(uuidString: raw) {
                if !readable.contains(id.uuidString) { aside.insert(id.uuidString) }
            } else { aside.insert("text:" + text) }
        }
        return aside.count
    }
    /// setAsideOnly of a backup's own set-aside text (profiles.unreadable) beside its readable profiles.
    static func setAsideOnly(_ prefs: BackupPrefs, _ readableIDs: [String]) -> Int {
        guard case let .string(text)? = prefs["profiles"]?["unreadable"] else { return 0 }
        return setAsideOnly(SavedScooterList.texts(text), readableIDs)
    }
    /// The owner-key rule for the iPhone's pending keys (a new key typed for a saved scooter, waiting for its owner
    /// check; Android has none): Replace everything removes every scooter the backup lacks, and a pending key that
    /// differs from the scooter's saved one is in no backup, so such a Replace is refused with Android's words until the
    /// key is confirmed by a connection (or dropped). A pending key equal to the saved one is the saved one.
    static func refusePendingUnsaved(_ storage: AppBackupStorage, _ prepared: BackupPrepared) throws {
        storage.scooters.reload()
        let incoming = Set(prepared.profiles.map(\.id))
        for s in storage.scooters.scooters where !incoming.contains(s.id.uuidString) {
            guard let pending = storage.keys.pendingKeyText(for: s.id) else { continue }
            if pending != storage.keys.keyText(for: s.id) { throw BackupError("backup_engine_replace_owner_key_unsaved") }
        }
    }
    /// The approved plan, applied with every writer paused (refused, with Android's words, while a ride or a charge is
    /// being recorded). The transaction itself refuses to start unless the writers are paused.
    /// `progress`: the Restore screen's bar for the restore.
    public static func apply(_ storage: AppBackupStorage, _ plan: BackupPlan, progress: RestoreProgress = .none) throws {
        if plan.replace { try refusePendingUnsaved(storage, plan.prepared); try refuseKeyOverwrite(storage, plan.prepared) } else { try refuseHeld(storage) }
        try following(storage, progress) { try storage.writers.whilePaused { try BackupTransaction.apply(storage, plan, planner: VoltBackupPlanner()) } }
    }

    /// A `.voltbackup` of the chosen categories from this phone's live data, written to `destination` with every writer
    /// paused. When the categories include Scooters, KeyBackups' record (a fingerprint and the time, never the key) is
    /// written for each scooter with a key once the file is complete, as BackupActivity.recordKeys does after the save.
    /// `record: false` writes no record and returns what to record once the file reaches where the rider put it (the
    /// screens: the file is written to a private folder first, then exported; a cancelled export records nothing).
    @discardableResult
    public static func write(_ storage: AppBackupStorage, to destination: URL, password: String, categories: [String], now: Date = Date(),
                             record: Bool = true) throws -> HeldKeys {
        try storage.writers.whilePaused {
            // An earlier build's setup-key ties move into app_settings first, so this backup carries them (Android #989 F06).
            AccountKeyOffers.fold(storage.defaults)
            let live = try storage.preferences()
            let held = categories.contains("scooters") ? try heldKeys(live) : .empty
            let temporary = destination.deletingLastPathComponent().appendingPathComponent("." + destination.lastPathComponent + ".partial")
            let sink = try FileSink(creating: temporary)
            do {
                try BackupArchive.write(sink, password: password, categories: categories, preferences: live,
                                        sources: BackupSourceFiles(files: storage.files, database: storage.database), versionCode: storage.versionCode, now: now)
                try sink.close()
                try Durable.replace(temporary, destination)
            } catch { try? sink.close(sync: false); try? FileManager.default.removeItem(at: temporary); throw error }
            if record { recordKeys(storage, held, now: now) }
            return held
        }
    }
    /// The KeyBackups records a written backup holds (key → fingerprint), never a key.
    public struct HeldKeys: Sendable, Equatable { let keys: [String: String]; public var isEmpty: Bool { keys.isEmpty }; public static let empty = HeldKeys(keys: [:]) }
    /// BackupArchive.heldKeys: the KeyBackups records a backup of Scooters with these preferences gives, its readable
    /// owner keys plus the fingerprint of any text set aside (a backup holding exactly that text was saved). Back up records
    /// by it, and the save check reads the staged copy by it (BackupSaveCheck), so the two always agree.
    static func heldKeys(_ prefs: BackupPrefs) throws -> HeldKeys {
        var keys = KeyBackups.held(try BackupArchive.profiles(prefs))
        if case let .string(aside)? = prefs["profiles"]?["unreadable"], !SavedScooterList.texts(aside).isEmpty {
            keys[KeyBackups.UNREADABLE] = KeyBackups.fingerprint(unreadable: aside)
        }
        return HeldKeys(keys: keys)
    }
    /// BackupActivity.recordKeys: once the backup's file is saved, Forget and Replace everything may let these keys go.
    public static func recordKeys(_ storage: AppBackupStorage, _ held: HeldKeys, now: Date = Date()) {
        guard !held.isEmpty else { return }
        let stamp = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
        let prefs = UserDefaultsPrefStorage(storage.defaults)
        for (key, fingerprint) in held.keys.sorted(by: { $0.key < $1.key }) { prefs.set(.string(KeyBackups.value(fingerprint, stamp)), "app_settings", key) }
        _ = storage.defaults.synchronize()
    }

    /// KeyBackups' rule for Forget on an owner scooter (MoreScreen.forgetOwner): offered when the scooter has no saved
    /// owner key, or a saved backup holds that key. Android's evidence: the fingerprint record of this profile ID and
    /// key, written once a backup holding Scooters reached its file. (A pending new key, the iPhone's key typed again and
    /// waiting for its owner check, is never in a backup and isn't yet the scooter's owner key: Forget's sheet shows it to
    /// copy, and it goes with the scooter.)
    public static func mayForget(_ storage: AppBackupStorage, _ scooter: UUID) -> Bool {
        !storage.keys.hasKey(for: scooter) || backedUpAt(storage, scooter) > 0
    }
    /// The rule itself: a scooter without an owner key forgets like any other; one with a key needs a saved backup of it.
    public static func mayForget(hasKey: Bool, backedUp: Bool) -> Bool { !hasKey || backedUp }
    /// When a saved backup holds this scooter's owner key: that backup's time (ms since 1970), else 0.
    public static func backedUpAt(_ storage: AppBackupStorage, _ scooter: UUID) -> Int64 {
        backedUpAt(settings: storage.defaults, keys: storage.keys, scooter)
    }
    /// The same over the app's own settings and key store (AppModel's Forget).
    public static func backedUpAt(settings: UserDefaults, keys: OwnerKeyStore, _ scooter: UUID) -> Int64 {
        guard let key = keys.keyText(for: scooter),
              case let .string(record)? = UserDefaultsPrefStorage(settings).value("app_settings", KeyBackups.key(scooter.uuidString), as: .string) else { return 0 }
        var app = OrderedMap<BackupValue>()
        app.put(KeyBackups.key(scooter.uuidString), .string(record))
        return KeyBackups.savedAt(app, scooter.uuidString, key)
    }
    /// What recordKeys writes for one scooter's current owner key (tests, and nothing else, call it directly).
    public static func recordSaved(settings: UserDefaults, keys: OwnerKeyStore, _ scooter: UUID, now: Date = Date()) {
        guard let key = keys.keyText(for: scooter) else { return }
        let stamp = Int64((now.timeIntervalSince1970 * 1000).rounded(.down))
        UserDefaultsPrefStorage(settings).set(.string(KeyBackups.value(KeyBackups.fingerprint(scooter.uuidString, key), stamp)), "app_settings", KeyBackups.key(scooter.uuidString))
    }
}

extension KeyBackups {
    /// What a backup holding these profiles records once its file is saved: key → fingerprint, configured profiles only.
    static func held(_ profiles: [BackupProfile]) -> [String: String] {
        var result: [String: String] = [:]
        for p in profiles where p.configured { result[key(p.id)] = fingerprint(p.id, p.identity) }
        return result
    }
    static func value(_ fingerprint: String, _ savedAtMs: Int64) -> String { fingerprint + String(savedAtMs) }
}

extension AppBackupStorage {
    /// The transaction's first boundary: a restore never starts with the app's writers running.
    public func step(_ boundary: String) throws {
        if boundary == "build" && !writers.paused { throw BackupError("service_maintenance_in_progress") }
        try self.boundary(boundary)
    }
}

extension AppBackupStorage {
    /// The `.voltrides` restore's view of the same stores (its own work folder).
    public var rides: RideRestoreStorage { AppRideView(files: files, work: rideWork) }
    struct AppRideView: RideRestoreStorage { let files: URL; let work: URL }
}

/// The app's first call at launch: an interrupted namespace write finished (AppBackupStorage's init) and an interrupted
/// restore rolled back or cleaned (BackupRecovery.atLaunch), before anything opens a store or reads a setting, a
/// scooter, a ride or a recording. Returns the storage for later backups; throws when recovery needs attention (the app
/// then keeps its stores closed).
public enum AppStartup {
    /// Set once recovery has run in this process; stores may open only after it (AppStartup.requireRecovered).
    nonisolated(unsafe) public private(set) static var recovered = false
    @discardableResult
    public static func recoverBeforeStores(_ make: () throws -> AppBackupStorage) throws -> AppBackupStorage {
        let storage = try make()
        try BackupRecovery.atLaunch(storage, rides: storage.rides)
        recovered = true
        return storage
    }
    /// For a store's opening: false (and an assertion in DEBUG) when recovery hasn't run first.
    @discardableResult
    public static func requireRecovered(_ what: String) -> Bool {
        assert(recovered, what + " opened before backup recovery")
        return recovered
    }
    /// Tests only.
    static func reset() { recovered = false }
}
