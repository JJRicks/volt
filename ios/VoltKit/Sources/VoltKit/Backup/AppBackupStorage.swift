// The iPhone's own stores behind a backup and a restore (AppDataBackup.java's AndroidStorage): BackupRestoreStorage on
// the app's real settings (UserDefaults under Android's names, through Prefs' layout), saved scooters (SavedScooterStore)
// with their owner keys (the Keychain, through SecretBackend), the ride and charge folders and the history database.
//
// Layout below `root` (the app's Application Support): rides/, phone-rides/, charge-recordings/ (Android's files dir
// names: RideController keeps rides in root/rides), databases/telemetry-history.db, and no_backup/ for the restore's
// private work folders (excluded from device backups).
//
// Scooter identifiers: a backup's profile ID is the string the iPhone keys a scooter's data by, SavedScooter.id's
// uuidString, verbatim. The iPhone writes it into its own per-scooter settings, ride journals, charge journals and owner
// key accounts already. A backup from Android (lower-case UUIDs) is brought to the iPhone's spelling before it is
// planned (AppBackup.canonicalize): the staged copy's settings keys, journals and history rows are renamed together.
//
// Owner keys never pass through Prefs, a file or a log here: `profiles.items` is built for the engine from the scooter
// records with each key read from the Keychain, and taken apart on restore, keys first (see setPreferences).
import Foundation

/// What writes app data, paused around a backup and a restore (AppDataBackup: "the caller must stop app writers").
public final class BackupWriters {
    public struct Writer {
        public let name: String
        /// Why it can't pause now (Android's words), or nil.
        public let busy: () -> String?
        public let pause: () -> Void
        public let resume: () -> Void
        public init(name: String, busy: @escaping () -> String? = { nil }, pause: @escaping () -> Void = {}, resume: @escaping () -> Void = {}) {
            self.name = name; self.busy = busy; self.pause = pause; self.resume = resume
        }
    }
    private var writers: [Writer] = []
    private let lock = NSLock()
    public private(set) var paused = false
    public init() {}
    /// Adds a writer; one of the same name is replaced (the app's model, made again after a restore).
    public func register(_ writer: Writer) { lock.lock(); writers.removeAll { $0.name == writer.name }; writers.append(writer); lock.unlock() }

    /// Pauses every writer, or throws with the first one's reason (a ride being recorded: Android's
    /// "Stop the current recording first"), pausing none. Twice is refused (maintenance already in progress).
    public func pause() throws {
        lock.lock(); defer { lock.unlock() }
        if paused { throw BackupError("service_maintenance_in_progress") }
        for w in writers { if let reason = w.busy() { throw BackupError(reason) } }
        for w in writers { w.pause() }
        // A pause waits for work already queued (an automatic ride start caught midway), so ask again: anything that
        // started meanwhile refuses the operation, and every writer resumes.
        for w in writers {
            if let reason = w.busy() {
                for v in writers.reversed() { v.resume() }
                throw BackupError(reason)
            }
        }
        paused = true
    }
    public func resume() {
        lock.lock(); defer { lock.unlock() }
        guard paused else { return }
        for w in writers.reversed() { w.resume() }
        paused = false
    }
    /// Runs `body` with every writer paused, resuming afterwards whatever happens.
    public func whilePaused<T>(_ body: () throws -> T) throws -> T {
        try pause()
        defer { resume() }
        return try body()
    }
}

public final class AppBackupStorage: BackupRestoreStorage {
    public let root: URL
    public let defaults: UserDefaults
    public let scooters: SavedScooterStore
    let secrets: SecretBackend
    public let keys: OwnerKeyStore
    public let writers: BackupWriters
    public var versionCode: Int32
    public var history: HistoryDatabase
    public var layouts: DashboardLayoutReader
    /// Test seam: a named boundary inside this storage (keys written, scooters written), for faults and deaths.
    public var boundary: (String) throws -> Void = { _ in }
    /// Test seam: the free space a restore checks (default: the volume's, as BackupRestoreStorage gives it).
    public var freeSpace: ((URL) -> Int64)?
    public func usableSpace(_ directory: URL) -> Int64 { freeSpace?(directory) ?? BackupSpace.usable(directory) }

    /// UserDefaults keys this storage owns (never Android's names): settings an iPhone doesn't register, carried as
    /// they are; a scooter's other profile fields; a namespace write in progress.
    static let CARRIED = "volt.backup.carried.v1", PENDING = "volt.backup.namespaceWrite.v1"
    /// Android's other profile fields per scooter (public for the app's tests, which seed a restored profile's flags).
    public static let EXTRAS = "volt.backup.profileExtras.v1"
    /// The app's own selected scooter (AppModel.activeKey), Android's profiles/active.
    static let ACTIVE = "active"
    /// The Keychain account of the pre-profile setup's owner identity (Android's scooter/identity).
    static let LEGACY_IDENTITY = "volt.scooter.identity"

    public init(root: URL, defaults: UserDefaults, scooters: SavedScooterStore, secrets: SecretBackend, writers: BackupWriters = BackupWriters(),
                versionCode: Int32, history: HistoryDatabase, layouts: DashboardLayoutReader) throws {
        self.root = root; self.defaults = defaults; self.scooters = scooters; self.secrets = secrets
        keys = OwnerKeyStore(backend: secrets); self.writers = writers
        self.versionCode = versionCode; self.history = history; self.layouts = layouts
        try BackupFiles.mkdir(root)
        try finishPendingWrite()
    }

    /// Set-aside text is joined, never dropped, and its owner keys are never deleted (writeUnreadable, writeAsideKeys).
    public var joinsSetAside: Bool { true }
    /// The wait the Restore screen's bar follows (AppBackup sets it for one call on the backup worker, 2.0.9).
    public internal(set) var progress = RestoreProgress.none
    /// AppBackup.stage brings a backup's scooter IDs to the iPhone's spelling (canonicalize).
    public var renamesProfiles: Bool { true }
    public var files: URL { root }
    public var database: URL { root.appendingPathComponent("databases/telemetry-history.db") }
    public var work: URL { root.appendingPathComponent("no_backup/app-data-transfer") }
    public var rideWork: URL { root.appendingPathComponent("no_backup/ride-transfer") }
    var prefs: UserDefaultsPrefStorage { UserDefaultsPrefStorage(defaults) }

    // MARK: - reading

    public func preferences() throws -> BackupPrefs {
        var all = BackupPrefs()
        let carried = try carriedPrefs()
        for name in BackupPreferences.namespaces {
            var values = OrderedMap<BackupValue>()
            for key in prefs.keys(in: name) {
                guard let rule = PrefsRegistry.rule(name, key), let v = prefs.value(name, key, as: rule.type) else { continue }
                values.put(key, Self.backupValue(v))
            }
            for (key, value) in carried[name]?.entries ?? [] where !values.contains(key) { values.put(key, value) }
            if name == "profiles" {
                values.remove("items"); values.remove("active")
                let items = try profileItems()
                if !scooters.scooters.isEmpty || items != "[]" { values.put("items", .string(items)) }
                if let active = defaults.string(forKey: Self.ACTIVE) { values.put("active", .string(active)) }
                // The set-aside text from the Keychain, and while the list is held what Set aside would move there
                // (Android's BackupArchive.backupView): only the backup's copy changes.
                values.remove("unreadable")
                if let aside = try unreadableView() { values.put("unreadable", .string(aside)) }
            }
            if name == "scooter", let data = try secrets.read(account: Self.LEGACY_IDENTITY) {
                values.put("identity", .string(String(decoding: data, as: UTF8.self)))
            }
            all.put(name, values)
        }
        return all
    }

    /// Android's `profiles.items` for this phone's saved scooters, each key read from the Keychain. A key that can't be
    /// read (the Keychain refusing) fails the call: a backup never claims scooters without their keys.
    func profileItems() throws -> String {
        scooters.reload()
        let extras = profileExtras()
        var elements: [String] = []
        for s in scooters.scooters {
            var o = OrderedMap<BackupJsonValue>()
            o.put("id", .string(s.id.uuidString))
            // A scooter its owner didn't name: Android stores the model's name there with name_default (or its literal
            // default, "Scooter", when the model isn't known: ScooterProfiles.createWithId), and shows it translated. A
            // restored name Android chose that the iPhone can't derive keeps the flag it came with (#724 r1 F17), until
            // the rider types a name (nameTyped).
            o.put("name", .string(s.name.isEmpty ? (s.modelName.isEmpty ? Self.DEFAULT_NAME : s.modelName) : s.name))
            let kept = extras[s.id.uuidString].flatMap { try? BackupJson.parse($0, 8) }
            var flagKept = false, keptDefault = false
            if case let .object(more)? = kept { flagKept = more.contains("name_default"); keptDefault = Self.flag(more["name_default"]) }
            // A typed name with no flag kept is written as Android reads it anyway (optBoolean: false), so a profile that
            // came without the flag goes back without it.
            if s.name.isEmpty || flagKept { o.put("name_default", .bool(s.name.isEmpty || keptDefault)) }
            let key: String
            do { key = try secrets.read(account: s.id.uuidString).map { OwnerKeyText.normalize(String(decoding: $0, as: UTF8.self)) ?? "" } ?? "" }
            catch { throw BackupError("backup_engine_saved_scooters_phone_cant_read") }
            o.put("identity", .string(key))
            o.put("role", .long(0))
            o.put("mac", .string(s.hardwareAddress ?? ""))
            o.put("serial", .string(s.serial ?? ""))
            if !s.advertisedPid.isEmpty { o.put("pid_advertised", .string(s.advertisedPid)) }
            // The owner's model answer, only when there is one (ScooterProfiles.save). One an older restore left among the
            // extras, not lifted yet (liftOwnerModels waits while the list is held), is the scooter's answer all the same
            // (#1004 r2 F14).
            if !s.ownerModel.isEmpty { o.put("owner_model", .string(s.ownerModel)) }
            else if case let .object(more)? = kept, case let .string(deferred)? = more["owner_model"], !deferred.isEmpty {
                o.put("owner_model", .string(deferred))
            }
            // Android's other fields this phone doesn't use (firmware seen, role, last connection), as they came. The
            // scooter's own answer is the only one written: an extras copy (liftOwnerModels) never comes back.
            if let raw = extras[s.id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(more) = parsed {
                for (k, v) in more.entries where k != "owner_model" && (!o.contains(k) || k == "role") { o.put(k, v) }
            }
            elements.append(MaintenanceJson.write(.object(o)))
        }
        return "[" + elements.joined(separator: ",") + "]"
    }

    /// The set-aside text a backup made now holds (SavedScooterList.backupView), or nil. Throws when the Keychain can't
    /// be read: a backup never leaves it out unseen.
    /// Every owner key in the Keychain that no readable record names (a held or set-aside record's, or one a damaged
    /// list lost) joins it as its own text, `{"id":…,"identity":…}`: the iPhone keeps a record's key outside the record,
    /// and the Keychain item never leaves this phone, so this is the only copy a backup can carry (#1004 r1 F05). The
    /// Replace guard, its fingerprint, the note and hasData all read this view, so they count these keys too.
    func unreadableView() throws -> String? {
        let stored: String?
        let orphans: [String]
        do { stored = try SavedScooterList.stored(secrets); orphans = try orphanKeyTexts() }
        catch { throw BackupError("backup_engine_saved_scooters_phone_cant_read") }
        let view = SavedScooterList.backupView(scooters.storedList(), stored: stored)
        guard !orphans.isEmpty else { return view }
        // The phone's own Keychain keys last, as the previous version appended them (a copy already stored moves there
        // too). Order says nothing about which key is current: a restore installs a set-aside key only when every text
        // naming its scooter agrees (asideKeys; #1029 r2 F07).
        let texts = SavedScooterList.texts(view)
        return SavedScooterList.text(texts.filter { !orphans.contains($0) } + orphans)
    }

    /// The owner keys no readable saved scooter names, one text each, by account (pending keys excluded: never in a
    /// backup). Throws when the Keychain can't be listed or read.
    func orphanKeyTexts() throws -> [String] {
        scooters.reload()
        let named = Set(scooters.scooters.map(\.id.uuidString))
        var result: [String] = []
        for account in try secrets.allAccounts() where !named.contains(account) {
            guard let id = UUID(uuidString: account), id.uuidString == account, let data = try secrets.read(account: account),
                  let key = OwnerKeyText.normalize(String(decoding: data, as: UTF8.self)) else { continue }
            result.append("{\"id\":" + BackupJson.quote(account) + ",\"identity\":" + BackupJson.quote(key) + "}")
        }
        return result
    }

    // MARK: - writing

    /// Replaces the given namespaces, one at a time; each is whole once this returns, even across a process death:
    /// the namespace's new content (owner keys stripped) is kept under PENDING first and finished at the next start.
    /// For `profiles`, owner keys go to the Keychain before any scooter record names them, and a key goes only after
    /// its scooter record is gone, so the phone never holds a scooter without its key.
    public func setPreferences(_ value: BackupPrefs) throws { try write(value, rollingBack: false) }
    /// A rollback's write of the settings saved before the restore: as setPreferences, but it installs no set-aside key
    /// (#1029 r3 F01); the keys the restore wrote go first (undoNewKeys).
    public func rollBackPreferences(_ value: BackupPrefs) throws { try write(value, rollingBack: true) }
    private func write(_ value: BackupPrefs, rollingBack: Bool) throws {
        for (name, values) in value.entries {
            if name == "profiles" {
                // A journal left by this restore's own forward write also means this is its rollback.
                let undoing = try undoNewKeys(values) || rollingBack
                try writeKeys(values, journal: !undoing)
                try writeUnreadable(values, journal: !undoing, installKeys: !undoing)
            }
            if name == "scooter" { try writeLegacyIdentity(values) }
            var pending = BackupPrefs(); pending.put(name, Self.stripped(name, values))
            defaults.set(Data(try BackupPreferences.encode(pending, namespaces: [name])), forKey: Self.PENDING)
            _ = defaults.synchronize()
            try boundary("pending:" + name)
            try apply(name, Self.stripped(name, values))
            defaults.removeObject(forKey: Self.PENDING)
            _ = defaults.synchronize()
        }
    }
    /// A namespace write a process death interrupted: finished (idempotent) before anything reads the settings.
    func finishPendingWrite() throws {
        guard let data = defaults.data(forKey: Self.PENDING) else { return }
        let pending = try BackupPreferences.decode([UInt8](data), subset: true)
        for (name, values) in pending.entries { try apply(name, values) }
        defaults.removeObject(forKey: Self.PENDING)
        _ = defaults.synchronize()
    }

    /// One namespace's whole content: every key not in it removed, every key in it written under Android's name and
    /// type (registered ones through Prefs' layout, the others carried as they are).
    private func apply(_ name: String, _ values: OrderedMap<BackupValue>) throws {
        var carried = try carriedPrefs()
        var carriedHere = OrderedMap<BackupValue>()
        for key in prefs.keys(in: name) where !values.contains(key) { prefs.set(nil, name, key) }
        for (key, value) in values.entries {
            if name == "profiles" && (key == "items" || key == "active") { continue }
            if name == "scooter" && key == "identity" { continue }
            if let rule = PrefsRegistry.rule(name, key), !rule.secret, rule.type == value.type, prefs.set(Self.prefValue(value), name, key) { continue }
            carriedHere.put(key, value)
        }
        carried.put(name, carriedHere)
        defaults.set(Data(try BackupPreferences.encode(carried, namespaces: carried.keys)), forKey: Self.CARRIED)
        if name == "profiles" {
            if case let .string(active)? = values["active"] { defaults.set(active, forKey: Self.ACTIVE) } else { defaults.removeObject(forKey: Self.ACTIVE) }
            let removed = try writeScooters(values["items"])
            // A key goes only once its scooter record is gone (the plan's owner-key rule allowed it).
            // A pending new key (waiting for its owner check) is never in a backup and is never deleted here: a Replace
            // that would drop one is refused before it starts (AppBackup.pendingUnsaved), and a rollback finds it in place.
            for id in removed {
                do {
                    let pending = keys.pendingKeyText(for: id)
                    if pending == nil || pending == keys.keyText(for: id) { try keys.remove(for: id) } else { try secrets.delete(account: id.uuidString) }
                } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
            }
        }
    }

    /// Owner keys first: each profile with a key gets it in the Keychain before its record exists.
    /// A key written where the Keychain held none for that ID is journalled first (`journal`), so a rollback that finds
    /// no record for it takes it out again (undoNewKeys): a death between a key and its record no longer leaves the key.
    private func writeKeys(_ values: OrderedMap<BackupValue>, journal: Bool) throws {
        let items = try Self.parseItems(values["items"])
        // A key whose record this phone can't read (held, or set aside) is in no backup and no guard sees it: a restore
        // never writes another key over it (design A). Checked for every profile before any key is written.
        scooters.reload()
        for p in items where !p.identity.isEmpty {
            guard let id = UUID(uuidString: p.id), scooters.scooter(id) == nil, let here = keys.keyText(for: id) else { continue }
            if here != OwnerKeyText.normalize(p.identity) { throw BackupError("backup_engine_replace_owner_key_unsaved") }
        }
        for p in items where !p.identity.isEmpty {
            guard let id = UUID(uuidString: p.id), OwnerKeyText.normalize(p.identity) != nil else { throw BackupError("backup_engine_backup_invalid_scooter_profile_identifiers") }
            if keys.keyText(for: id) == OwnerKeyText.normalize(p.identity) { continue }
            if journal, keyAbsent(id), let key = OwnerKeyText.normalize(p.identity) { try journalNewKey(id, key) }
            do { try keys.save(p.identity, for: id) } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
            try boundary("key:" + p.id)
        }
    }
    /// A backup's set-aside text (Android's profiles.unreadable) joins this phone's in the Keychain, before anything else
    /// in the namespace: texts already here stay (a restore never drops set-aside text, which may name owner keys), and
    /// one already held isn't added again. Never in UserDefaults (#993 r1 F02). `installKeys` false (a rollback): the
    /// text only, no set-aside key (#1029 r3 F01).
    private func writeUnreadable(_ values: OrderedMap<BackupValue>, journal: Bool, installKeys: Bool) throws {
        guard case let .string(text)? = values["unreadable"] else { return }
        let incoming = SavedScooterList.texts(text)
        guard !incoming.isEmpty else { return }
        do {
            let here = SavedScooterList.texts(try SavedScooterList.stored(secrets))
            let joined = here + incoming.filter { !here.contains($0) }
            if joined != here {
                let written = SavedScooterList.text(joined)
                // How many texts were here, and what the join wrote (its fingerprint, never the text): a rollback cuts the
                // text back to those (undoNewKeys), so a failed restore leaves no text naming a key it took out again.
                if journal {
                    try journalLine("text \(here.count) " + KeyBackups.fingerprint(unreadable: written))
                    // A held list writeScooters sets aside after this lands after the join (#1029 r4 F03): the text that
                    // leaves, and how many of its texts are the held list's, which the cut-back keeps.
                    if let after = SavedScooterList.setAside(scooters.storedList(), earlier: joined)?.aside, after.count > joined.count {
                        try journalLine("text \(here.count) " + KeyBackups.fingerprint(unreadable: SavedScooterList.text(after)) + " \(after.count - joined.count)")
                    }
                }
                try secrets.write(Data(written.utf8), account: SavedScooterList.UNREADABLE_ACCOUNT)
            }
            guard installKeys else { return }
            // The held list's entries this same restore sets aside after this (writeScooters) are kept texts too
            // (#1029 r3 F02). The key is chosen from every text the phone keeps plus the backup's (r2 F03), and only
            // a text the chosen backup brings that the phone doesn't keep yet asks for one: a merge's text starts from
            // this phone's, and a text the phone already kept without its key asks nothing again (r3 F03).
            let held = SavedScooterList.setAside(scooters.storedList(), earlier: [])?.aside ?? []
            let kept = here + held.filter { !here.contains($0) }
            try writeAsideKeys(joined + held.filter { !joined.contains($0) }, naming: incoming.filter { !kept.contains($0) }, values, journal: journal)
        } catch let e as BackupError { throw e } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
        try boundary("unreadable")
    }
    /// A set-aside text's owner key (an entry with a scooter ID and a key: Back up's own key texts, or an Android record
    /// set aside) goes back into the Keychain under that ID, so a set-aside scooter's key survives a move to a new phone
    /// (#1004 r1 F05). Only for a scooter `incoming` names (texts the chosen backup brings that the phone doesn't keep),
    /// where the Keychain holds no key for that ID and neither this phone's readable list nor the backup's items name it:
    /// a restore never writes over a key. Which key: asideKeys over `texts`, every text the phone keeps (set-aside
    /// account and held list) plus the backup's, so anything kept that disagrees stops it (#1029 r2 F03, r3 F02). Each key written is journalled in the restore's transaction folder first
    /// (`journal`), so a rollback takes it out again (undoNewKeys; #1004 r2 F12).
    private func writeAsideKeys(_ texts: [String], naming incoming: [String], _ values: OrderedMap<BackupValue>, journal: Bool) throws {
        scooters.reload()
        var named = Set(scooters.scooters.map(\.id))
        for p in BackupProfiles.readable(values["items"]) { if let id = UUID(uuidString: p.id) { named.insert(id) } }
        let asked = Set(incoming.compactMap { Self.keyClaim($0)?.0 })
        for (id, identity) in Self.asideKeys(texts) where asked.contains(id) && !named.contains(id) {
            guard try secrets.read(account: id.uuidString) == nil else { continue }
            if journal { try journalNewKey(id, identity) }
            try keys.save(identity, for: id)
            try boundary("aside-key:" + id.uuidString)
            named.insert(id)
        }
    }
    /// The one owner key a restore may install for each scooter set-aside texts name, in order of first mention: the
    /// key every text naming that scooter with a key agrees on (#1029 r2 F07). Key-only texts (`{"id","identity"}`, the
    /// phone's own Keychain keys Back up carries) and full records (an Android record set aside) count alike. Any
    /// disagreement installs nothing: no position or kind of text says which key is current (a merge's join puts this
    /// phone's texts first, a previous version's Back up could store the phone's own key before an older one, and a
    /// set-aside record may be older or newer than a key-only text). A text naming the scooter with any other non-empty
    /// identity that isn't a valid owner key (separators only, too: #1029 r3 F05) disagrees; an empty one names none.
    /// A text that can't be read as one scooter's entry (a held list too broken to split, set aside whole; a damaged
    /// set-aside text) but holds the scooter's ID, in any case, may name another key for it, so it disagrees too
    /// (#1029 r4 F01); one that doesn't hold the ID doesn't count.
    /// Nothing installed loses nothing: every text stays set aside (writeUnreadable joined them first), and the
    /// scooter's own record can still bring its key later (writeKeys and refuseKeyOverwrite refuse only over a key
    /// already in the Keychain).
    static func asideKeys(_ texts: [String]) -> [(UUID, String)] {
        var order: [UUID] = [], claimed: [UUID: Set<String>] = [:], unread: [String] = []
        for text in texts {
            guard let named = entry(text) else { unread.append(text.uppercased()); continue }
            guard let key = Self.claim(named.1) else { continue }
            if claimed[named.0] == nil { order.append(named.0) }
            claimed[named.0, default: []].insert(key)
        }
        return order.compactMap { (id: UUID) -> (UUID, String)? in
            guard let keys = claimed[id], keys.count == 1, let key = keys.first, !key.isEmpty,
                  !unread.contains(where: { $0.contains(id.uuidString) }) else { return nil }
            return (id, key)
        }
    }
    /// The scooter a set-aside text names and the owner key it claims for it: the normalized key, or "" for an identity
    /// that isn't a valid key (it never agrees). Nil for a text naming no scooter, or naming one with no key.
    static func keyClaim(_ text: String) -> (UUID, String)? {
        guard let named = entry(text), let key = Self.claim(named.1) else { return nil }
        return (named.0, key)
    }
    /// A set-aside text read as one scooter's entry: its scooter ID and its "identity" value. Nil for a text that isn't
    /// one (it doesn't parse, isn't an object, or has no scooter ID).
    private static func entry(_ text: String) -> (UUID, BackupJsonValue?)? {
        guard let parsed = try? BackupJson.parse(text, BackupProfiles.MAX_DEPTH), case let .object(o) = parsed,
              case let .string(rawID)? = o["id"], let id = UUID(uuidString: rawID) else { return nil }
        return (id, o["identity"])
    }
    /// The key an entry's identity claims: the normalized key, "" for one that isn't a valid key, nil for none.
    private static func claim(_ identity: BackupJsonValue?) -> String? {
        switch identity {
        case nil, .null?: return nil
        case let .string(identity)?:
            return identity.isEmpty ? nil : OwnerKeyText.normalize(identity) ?? ""
        default: return ""
        }
    }

    /// The restore's record of the owner keys it wrote where the Keychain held none for that ID (scooter ID and
    /// KeyBackups fingerprint, never a key), inside its transaction folder: gone with the folder once the restore
    /// commits, read by a rollback.
    var keyJournal: URL { work.appendingPathComponent("transaction/new-keys") }
    /// The Keychain answers that it holds no key under this ID (a refused read isn't "none").
    private func keyAbsent(_ id: UUID) -> Bool {
        do { return try secrets.read(account: id.uuidString) == nil } catch { return false }
    }
    private func journalNewKey(_ id: UUID, _ key: String) throws {
        try journalLine("key " + id.uuidString + " " + KeyBackups.fingerprint(id.uuidString, key))
    }
    private func journalLine(_ line: String) throws {
        let folder = keyJournal.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: folder.path) else { return } // no transaction: nothing rolls back
        var lines = (try? String(contentsOf: keyJournal, encoding: .utf8)) ?? ""
        lines += line + "\n"
        var bytes = Array(lines.utf8)
        let temporary = folder.appendingPathComponent("new-keys.partial")
        do {
            try? FileManager.default.removeItem(at: temporary)
            try Durable.writeFile(temporary, &bytes)
            try Durable.replace(temporary, keyJournal)
        } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
    }
    /// A rollback's profiles write (the journal exists only once the forward write saved a new key, and the transaction
    /// folder is made anew for every restore): each journalled key goes again, only while the Keychain still holds
    /// exactly that key under that ID and neither this phone's readable list nor the list being written back names it (a
    /// record the forward write made goes with its key in writeScooters, as before). Such a key was written where none
    /// was, and the backup file still holds it (#1004 r2 F12). True when it ran, so the rollback's own writes aren't
    /// journalled again.
    private func undoNewKeys(_ values: OrderedMap<BackupValue>) throws -> Bool {
        guard let text = try? String(contentsOf: keyJournal, encoding: .utf8) else { return false }
        scooters.reload()
        var named = Set(scooters.scooters.map(\.id))
        for p in BackupProfiles.readable(values["items"]) { if let id = UUID(uuidString: p.id) { named.insert(id) } }
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count == 3 || (parts.count == 4 && parts[0] == "text") else { continue }
            do {
                if parts[0] == "key" {
                    guard let id = UUID(uuidString: parts[1]), !named.contains(id),
                          let here = keys.keyText(for: id), KeyBackups.fingerprint(id.uuidString, here) == parts[2] else { continue }
                    try secrets.delete(account: id.uuidString)
                } else if parts[0] == "text", let count = Int(parts[1]), count >= 0, let held = parts.count == 4 ? Int(parts[3]) : 0, held >= 0 {
                    // Only while the text is still exactly what the join wrote (or the join and then the held list's set-
                    // aside texts, the last `held`): cut back to the texts that were here, and the held list's.
                    guard let stored = try SavedScooterList.stored(secrets), KeyBackups.fingerprint(unreadable: stored) == parts[2] else { continue }
                    let texts = SavedScooterList.texts(stored)
                    let before = Array(texts.prefix(count)) + Array(texts.suffix(min(held, max(0, texts.count - count))))
                    if before.isEmpty { try secrets.delete(account: SavedScooterList.UNREADABLE_ACCOUNT) }
                    else { try secrets.write(Data(SavedScooterList.text(before).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT) }
                }
            } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
        }
        do { try FileManager.default.removeItem(at: keyJournal) } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
        return true
    }
    private func writeLegacyIdentity(_ values: OrderedMap<BackupValue>) throws {
        if case let .string(identity)? = values["identity"] {
            do { try secrets.write(Data(identity.utf8), account: Self.LEGACY_IDENTITY) } catch { throw BackupError("backup_engine_app_preferences_could_not_written") }
        }
    }
    /// The scooter records from `items` (keys stripped): this phone's own CoreBluetooth identifier kept for a scooter it
    /// already had; Android's other fields kept aside for the next backup.
    private func writeScooters(_ items: BackupValue?) throws -> [UUID] {
        scooters.reload()
        // A held list is set aside first (its unreadable entries, byte for byte, to the Keychain), so the restore's write
        // never drops them: the Replace guard has already checked their keys.
        if scooters.held && !scooters.setAside(secrets) { throw BackupError("backup_engine_app_preferences_could_not_written") }
        let parsed = try Self.parseItems(items)
        var extras = profileExtras()
        var list: [SavedScooter] = []
        for p in parsed {
            guard let id = UUID(uuidString: p.id) else { throw BackupError("backup_engine_backup_invalid_scooter_profile_identifiers") }
            let old = scooters.scooter(id)
            let address = HardwareAddress(text: p.mac)?.text
            // name_default: a name Android chose itself. Where the iPhone can name the model (its advertised model id or
            // serial, or the owner's answer to "Which model is it?"), the empty name shows that; where it can't,
            // Android's stored name stays.
            var restored = SavedScooter(id: id, name: p.name, peripheralID: address == old?.hardwareAddress ? old?.peripheralID : nil,
                                        hardwareAddress: address, advertisedPid: p.pid, serial: p.serial.isEmpty ? nil : p.serial,
                                        ownerModel: p.ownerModel)
            // Android's own default, "Scooter", is the iPhone's empty name too: shown translated, written back flagged.
            if p.nameDefault && (!restored.modelName.isEmpty || p.name == Self.DEFAULT_NAME) { restored.name = "" }
            list.append(restored)
            extras[id.uuidString] = p.extras
        }
        var removed: [UUID] = []
        for old in scooters.scooters where !list.contains(where: { $0.id == old.id }) { scooters.remove(old.id); extras[old.id.uuidString] = nil; removed.append(old.id) }
        for s in list { scooters.put(s) }
        defaults.set(extras, forKey: Self.EXTRAS)
        try boundary("scooters")
        return removed
    }
    // MARK: - parsing and values

    struct Item { let id, name, identity, mac, serial, pid: String; let extras: String; var nameDefault = false; var ownerModel = "" }
    /// ScooterProfiles.DEFAULT_NAME.
    static let DEFAULT_NAME = "Scooter"
    /// JSONObject.optBoolean: true, or the text "true" in any case.
    static func flag(_ value: BackupJsonValue?) -> Bool {
        if case let .bool(flag)? = value { return flag }
        if case let .string(text)? = value { return text.lowercased() == "true" }
        return false
    }
    static func parseItems(_ items: BackupValue?) throws -> [Item] {
        guard case let .string(text)? = items else { return [] }
        var result: [Item] = []
        for element in try BackupJson.elements(text, BackupProfiles.MAX_DEPTH) {
            guard case let .object(o) = try BackupJson.parse(element, BackupProfiles.MAX_DEPTH) else { throw BackupError("backup_engine_backup_unreadable_scooter_profiles") }
            func text(_ k: String) -> String { if case let .string(v)? = o[k] { return v }; return "" }
            var rest = OrderedMap<BackupJsonValue>()
            for (k, v) in o.entries where !["id", "name", "identity", "mac", "serial", "pid_advertised", "owner_model"].contains(k) { rest.put(k, v) }
            let nameDefault = flag(o["name_default"])
            result.append(Item(id: text("id"), name: text("name"), identity: text("identity"), mac: text("mac"), serial: text("serial"),
                               pid: text("pid_advertised"), extras: MaintenanceJson.write(.object(rest)), nameDefault: nameDefault,
                               ownerModel: text("owner_model")))
        }
        return result
    }
    /// A namespace's values with every owner key removed (what may sit in UserDefaults).
    static func stripped(_ name: String, _ values: OrderedMap<BackupValue>) -> OrderedMap<BackupValue> {
        var v = values
        if name == "scooter" { v.remove("identity") }
        // Android's set-aside text (profiles.unreadable, design A) may hold owner keys: it lives in the Keychain
        // (writeUnreadable), never in UserDefaults.
        if name == "profiles" { v.remove("unreadable") }
        if name == "profiles", case let .string(text)? = values["items"], let elements = try? BackupJson.elements(text, BackupProfiles.MAX_DEPTH) {
            let clean = elements.compactMap { e -> String? in
                guard let parsed = try? BackupJson.parse(e, BackupProfiles.MAX_DEPTH), case var .object(o) = parsed else { return nil }
                o.remove("identity")
                return MaintenanceJson.write(.object(o))
            }
            v.put("items", .string("[" + clean.joined(separator: ",") + "]"))
        }
        return v
    }
    private func carriedPrefs() throws -> BackupPrefs {
        guard let data = defaults.data(forKey: Self.CARRIED) else { return BackupPrefs() }
        return try BackupPreferences.decode([UInt8](data), subset: true)
    }
    /// The scooter's role, ScooterProfiles.Profile.role: 1 for a shared rider's key, 0 (the owner) otherwise. Kept with
    /// Android's other profile fields (EXTRAS), which a restore writes and every backup writes back (profileItems), so a
    /// restored shared rider stays one and a profile without the field is the owner's, as Android's optInt("role", 0).
    /// Android never changes a profile's role (not at the owner check either): neither does the iPhone.
    public static func profileRole(defaults: UserDefaults, _ id: UUID) -> Int {
        let extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        guard let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(more) = parsed,
              let role = more["role"]?.number else { return 0 }
        return role == 1 ? 1 : 0
    }

    /// ScooterProfiles.Profile.lastConnected (wall ms, 0 for never): kept with Android's other profile fields (EXTRAS),
    /// so a restore brings it and every backup writes it back, and Clear history leaves it (My scooters' "Last connected").
    public static func profileLastConnected(defaults: UserDefaults, _ id: UUID) -> Int64 {
        let extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        guard let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(more) = parsed,
              let ms = more["lastConnected"]?.number else { return 0 }
        return lastConnectedMs(ms)
    }

    /// A kept lastConnected as wall ms, as Android's optLong reads it (a fraction dropped); anything that isn't a time
    /// a phone could have written (not finite, not positive, or past Int64) reads as never, so a restored 1e20 can't
    /// trap (#761 r2 F01).
    static func lastConnectedMs(_ value: Double) -> Int64 {
        guard value.isFinite, value >= 1, value < 9_223_372_036_854_775_807 else { return 0 }
        return Int64(exactly: value.rounded(.towardZero)) ?? 0
    }

    /// BleController's ready path: while connected, the profile's lastConnected is now, written at most once a minute
    /// (or when it was never set), as Android saves the profile.
    public static func markConnected(defaults: UserDefaults, _ id: UUID, nowMs: Int64) {
        let last = profileLastConnected(defaults: defaults, id)
        guard last == 0 || nowMs - last > 60_000 || nowMs < last else { return }
        var extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        var more = OrderedMap<BackupJsonValue>()
        if let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(kept) = parsed { more = kept }
        more.put("lastConnected", .long(nowMs))
        extras[id.uuidString] = MaintenanceJson.write(.object(more))
        defaults.set(extras, forKey: EXTRAS)
    }

    /// A scooter setup just saved with a shared rider's key (ScooterProfiles.create's role). Only for a new scooter's
    /// record: nothing turns an owner's scooter into a shared rider's.
    public static func setNewProfileRole(defaults: UserDefaults, _ id: UUID, role: Int) {
        guard role == 1 else { return }
        var extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        var more = OrderedMap<BackupJsonValue>()
        if let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(kept) = parsed {
            // An owner's record is never demoted.
            if let kept = kept["role"]?.number, kept == 0 { return }
            more = kept
        }
        more.put("role", .long(1))
        extras[id.uuidString] = MaintenanceJson.write(.object(more))
        defaults.set(extras, forKey: EXTRAS)
    }

    /// The role of the key that just became the scooter's saved key (iPhone only: Android never changes a profile's key,
    /// so its role never changes either). The role always belongs to the key: an owner's key on a shared rider's record
    /// makes it the owner's, and the reverse, so no profile ever holds one role's key under the other.
    /// A role that changes also drops the scooter's KeyBackups record: a backup saved before holds the key in the other
    /// role (restoring it would give a shared rider's access for an owner's key), so Forget and Replace everything
    /// need a new backup (Android's KeyBackups.dropped compares the role too; its fingerprint, kept byte-equal to
    /// Android's for the records backups carry, can't).
    public static func setProfileRole(defaults: UserDefaults, _ id: UUID, role: Int) {
        var extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        var more = OrderedMap<BackupJsonValue>()
        if let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(kept) = parsed { more = kept }
        if profileRole(defaults: defaults, id) != (role == 1 ? 1 : 0) {
            _ = UserDefaultsPrefStorage(defaults).set(nil, "app_settings", KeyBackups.key(id.uuidString))
        }
        if role != 1, more["role"] == nil { return } // no role field already reads as the owner's
        more.put("role", .long(role == 1 ? 1 : 0))
        extras[id.uuidString] = MaintenanceJson.write(.object(more))
        defaults.set(extras, forKey: EXTRAS)
    }

    /// The role of a new key waiting for its owner check (OwnerKeyStore's pending key), kept apart from the profile's
    /// fields so no backup carries it: the owner check sends this role with the pending key, and it becomes the
    /// profile's role only when the key passes (setProfileRole). A pending key with no role here is an owner's (Add a
    /// scooter took owner keys only before roles were sent).
    public static let PENDING_ROLES = "volt.app.pendingKeyRole.v1"

    public static func pendingRole(defaults: UserDefaults, _ id: UUID) -> Int {
        ((defaults.dictionary(forKey: PENDING_ROLES) as? [String: Int]) ?? [:])[id.uuidString] == 1 ? 1 : 0
    }

    /// The waiting key's role as kept: nil when none is (pendingRole reads that as the owner's).
    public static func pendingRoleEntry(defaults: UserDefaults, _ id: UUID) -> Int? {
        ((defaults.dictionary(forKey: PENDING_ROLES) as? [String: Int]) ?? [:])[id.uuidString]
    }

    public static func setPendingRole(defaults: UserDefaults, _ id: UUID, role: Int?) {
        var roles = (defaults.dictionary(forKey: PENDING_ROLES) as? [String: Int]) ?? [:]
        roles[id.uuidString] = role
        if roles.isEmpty { defaults.removeObject(forKey: PENDING_ROLES) } else { defaults.set(roles, forKey: PENDING_ROLES) }
    }

    /// The promotion of a waiting key, journalled with its role (#777 r3): written before the key is promoted and
    /// cleared after the profile took the role, so a stop between the two is finished at the next launch
    /// (finishPromotions) and the old key is never labelled with the new key's role.
    public static let PROMOTING = "volt.app.promotingKeyRole.v1"
    /// The journalled key's fingerprint (KeyBackups'), never the key: recovery applies the role only to that very key
    /// (#789 r4). A journal from before it has none and is finished as before.
    public static let PROMOTING_KEYS = "volt.app.promotingKeyFingerprint.v1"

    /// Journals a promotion (`role` and the waiting key's text), or ends it (role nil).
    public static func setPromoting(defaults: UserDefaults, _ id: UUID, role: Int?, key: String? = nil) {
        var roles = (defaults.dictionary(forKey: PROMOTING) as? [String: Int]) ?? [:]
        var keys = (defaults.dictionary(forKey: PROMOTING_KEYS) as? [String: String]) ?? [:]
        roles[id.uuidString] = role
        keys[id.uuidString] = role == nil ? nil : key.map { KeyBackups.fingerprint(id.uuidString, $0) }
        if keys.isEmpty { defaults.removeObject(forKey: PROMOTING_KEYS) } else { defaults.set(keys, forKey: PROMOTING_KEYS) }
        if roles.isEmpty { defaults.removeObject(forKey: PROMOTING) } else { defaults.set(roles, forKey: PROMOTING) }
    }

    /// Whether any promotion is journalled and not finished yet.
    public static func promotionsOpen(defaults: UserDefaults) -> Bool { defaults.dictionary(forKey: PROMOTING)?.isEmpty == false }

    /// A promotion a stop interrupted, or one a locked Keychain left open. Promoted (no key waiting, or the saved key
    /// already is the waiting one: the write went through and only the delete failed), the profile takes the
    /// journalled role, if the saved key is still the one journalled (another key saved since has its own role), and
    /// `finished` takes onOpened's other steps with the promoted key's text before the journal goes. Never promoted, or
    /// no saved key at all, nothing changes and the journal goes. Not known (a key couldn't be read: `promoted` nil, or
    /// `savedKey` throwing), the journal stays, fingerprint and all, for later (#789 r2; #829 r1 F03).
    public static func finishPromotions(defaults: UserDefaults, promoted: (UUID) -> Bool?, savedKey: (UUID) throws -> String?,
                                        pendingGone: (UUID) -> Bool, finished: (UUID, String) -> Void) {
        let roles = (defaults.dictionary(forKey: PROMOTING) as? [String: Int]) ?? [:]
        let keys = (defaults.dictionary(forKey: PROMOTING_KEYS) as? [String: String]) ?? [:]
        for (key, role) in roles {
            guard let id = UUID(uuidString: key) else { setPromotingRaw(defaults, key); continue }
            guard let done = promoted(id) else { continue }
            if done {
                let saved: String?
                do { saved = try savedKey(id) } catch { continue }
                if let saved, keys[key].map({ $0 == KeyBackups.fingerprint(key, saved) }) ?? true {
                    finishPromotion(defaults: defaults, id, role: role, pendingGone: pendingGone(id))
                    finished(id, saved)
                }
            }
            setPromoting(defaults: defaults, id, role: nil)
        }
    }

    /// A promoted key's profile takes its role. The waiting key's role goes only with the waiting key: while a copy
    /// still waits (its delete failed), it keeps its role, since a waiting key with none reads as the owner's (#789 r2).
    public static func finishPromotion(defaults: UserDefaults, _ id: UUID, role: Int, pendingGone: Bool) {
        setProfileRole(defaults: defaults, id, role: role)
        if pendingGone { setPendingRole(defaults: defaults, id, role: nil) }
    }

    private static func setPromotingRaw(_ defaults: UserDefaults, _ key: String) {
        var roles = (defaults.dictionary(forKey: PROMOTING) as? [String: Int]) ?? [:]
        var keys = (defaults.dictionary(forKey: PROMOTING_KEYS) as? [String: String]) ?? [:]
        roles[key] = nil
        keys[key] = nil
        if keys.isEmpty { defaults.removeObject(forKey: PROMOTING_KEYS) } else { defaults.set(keys, forKey: PROMOTING_KEYS) }
        if roles.isEmpty { defaults.removeObject(forKey: PROMOTING) } else { defaults.set(roles, forKey: PROMOTING) }
    }

    /// A restore before the owner's answer was kept on the scooter left Android's `owner_model` among the profile's other
    /// fields: it moves onto the scooter once (when the scooter has no answer of its own) and leaves the extras, so a
    /// backup writes it once and a cleared answer never comes back. A name Android chose itself (name_default) then goes
    /// as a restore drops it (setProfiles): the empty name follows the answer, and later Volt's own identification
    /// (#977 r1 F06).
    /// Not while the list is held: the scooter's change would last this session only, so the answer stays in the extras
    /// (#1004 r1 F06).
    public static func liftOwnerModels(defaults: UserDefaults, scooters: SavedScooterStore) {
        scooters.reload()
        if scooters.held { return }
        var extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        var changed = false
        for (key, raw) in extras {
            guard let parsed = try? BackupJson.parse(raw, 8), case var .object(more) = parsed, more.contains("owner_model") else { continue }
            if case let .string(model)? = more["owner_model"], let id = UUID(uuidString: key), var s = scooters.scooter(id), s.ownerModel.isEmpty {
                s.ownerModel = model
                let named = !s.modelName.isEmpty || s.name == Self.DEFAULT_NAME
                if !s.name.isEmpty && flag(more["name_default"]) && named { s.name = "" }
                scooters.put(s)
            }
            more.remove("owner_model")
            extras[key] = MaintenanceJson.write(.object(more))
            changed = true
        }
        if changed { defaults.set(extras, forKey: EXTRAS) }
    }

    /// Whether this scooter's name is one Android chose itself (a restored name_default the rider hasn't replaced): an
    /// answer to "Which model is it?" renames it, as MainActivity.rememberModel renames a default name.
    public static func nameIsDefault(defaults: UserDefaults, _ id: UUID) -> Bool {
        let extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        guard let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(more) = parsed else { return false }
        return flag(more["name_default"])
    }

    /// The rider typed a name for this scooter: a name_default flag kept from a restore no longer applies. Not while the
    /// list is held (the typed name lasts this session only, so the flag stays with the stored name; #1004 r1 F06).
    public static func nameTyped(defaults: UserDefaults, _ id: UUID, scooters: SavedScooterStore? = nil) {
        if let scooters { scooters.reload(); if scooters.held { return } }
        var extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        guard let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case var .object(more) = parsed,
              flag(more["name_default"]) else { return }
        more.put("name_default", .bool(false))
        extras[id.uuidString] = MaintenanceJson.write(.object(more))
        defaults.set(extras, forKey: EXTRAS)
    }

    /// My scooters' Set it aside (SavedScooterStore.setAside) for the app: a name the rider typed while the list was held
    /// (nameTyped waits then) is a typed name once the list is written, so its restored name_default flag goes with it;
    /// else the next launch's liftOwnerModels, or the next backup, would treat it as Volt's own name (#1004 r2 F15).
    /// False, nothing changed, when Set aside couldn't write.
    @discardableResult
    public static func setAside(_ scooters: SavedScooterStore, defaults: UserDefaults, secrets: SecretBackend? = nil) -> Bool {
        var stored: [UUID: String] = [:]
        for s in SavedScooterList.read(scooters.storedList()).scooters where stored[s.id] == nil { stored[s.id] = s.name }
        guard scooters.setAside(secrets) else { return false }
        for s in scooters.scooters where stored[s.id].map({ $0 != s.name }) ?? false { nameTyped(defaults: defaults, s.id, scooters: scooters) }
        return true
    }

    /// How this scooter's owner key reached Volt (KeyRoute), saved as Android's profile field `key_route`, so a backup
    /// carries it as Android's does (ScooterProfiles.save). Only a word Volt knows is saved (KeyRoute.saved); "unknown"
    /// or anything else removes the field. Never the key.
    public static func keyRouteSaved(defaults: UserDefaults, _ id: UUID, route: String) {
        var extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        var more = OrderedMap<BackupJsonValue>()
        if let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(kept) = parsed { more = kept }
        let word = KeyRoute.saved(route)
        if word.isEmpty { more.remove("key_route") } else { more.put("key_route", .string(word)) }
        extras[id.uuidString] = MaintenanceJson.write(.object(more))
        defaults.set(extras, forKey: EXTRAS)
    }

    /// The route word saved for this scooter (keyRouteSaved, or a restored profile's key_route), or nil.
    public static func keyRoute(defaults: UserDefaults, _ id: UUID) -> String? {
        let extras = (defaults.dictionary(forKey: EXTRAS) as? [String: String]) ?? [:]
        guard let raw = extras[id.uuidString], let parsed = try? BackupJson.parse(raw, 8), case let .object(more) = parsed,
              case let .string(word)? = more["key_route"] else { return nil }
        return word
    }

    private func profileExtras() -> [String: String] { (defaults.dictionary(forKey: Self.EXTRAS) as? [String: String]) ?? [:] }

    static func backupValue(_ v: PrefValue) -> BackupValue {
        switch v {
        case let .string(s): return .string(s)
        case let .boolean(b): return .boolean(b)
        case let .int(i): return .int(Int32(truncatingIfNeeded: i))
        case let .long(l): return .long(l)
        case let .float(f): return .float(f)
        case let .stringSet(s): return .stringSet(s.sorted())
        }
    }
    static func prefValue(_ v: BackupValue) -> PrefValue {
        switch v {
        case let .string(s): return .string(s)
        case let .boolean(b): return .boolean(b)
        case let .int(i): return .int(Int(i))
        case let .long(l): return .long(l)
        case let .float(f): return .float(f)
        case let .stringSet(s): return .stringSet(Set(s))
        }
    }
}
