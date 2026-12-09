// What a restore will do, before it does anything (BackupArchive.java's inventory, hasData, destinations, plan,
// replacement, checkStage, profiles; BackupProfiles' matching; the KeyBackups rule plan applies; NewOwnerKey's and
// OdometerCarry's record merges; MaintenanceStore.movedToAnotherScooter; HomeStyle's restore rules). Pure: it reads the
// store's settings and lists its recording folders; the only files it writes are the staged copies' re-associated
// journals (private, in the staging folder), as Java's plan does. The review's lines are kept as messages (Plan.messages,
// rendered in the shown language when the screen reads them) and in English (Plan.lines), which is what `same` compares.
import Foundation

/// BackupArchive.Destination: where one backup scooter's data goes. `suggested` is pre-chosen; nil needs a choice.
public struct BackupDestination: Equatable, Sendable {
    public let source, name: String
    public let suggested: String?
    public let addable: Bool
    /// Same-account owner profiles are choices, never proof of a physical scooter match.
    public let accountMatches: [String]
}

/// The planner the transaction rebuilds its plan with (BackupTransaction.apply → BackupArchive.plan).
public struct VoltBackupPlanner: BackupPlanner {
    public init() {}
    public func plan(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, categories: [String], replace: Bool, mapping: OrderedMap<String>) throws -> BackupPlan {
        try BackupArchive.plan(storage, prepared, categories, replace: replace, chosen: mapping)
    }
}

extension BackupProfile {
    /// ScooterProfiles.Profile.configured: an owner or shared key of 12 hex digits.
    var configured: Bool { (role == 0 || role == 1) && BackupProfiles.hex12(identity) }
    /// A non-empty serial identifies the scooter; otherwise owner identity plus address.
    func sameScooter(_ other: BackupProfile) -> Bool {
        if !serial.isEmpty || !other.serial.isEmpty { return !serial.isEmpty && JavaText.equalsIgnoreCase(serial, other.serial) }
        return !identity.isEmpty && !mac.isEmpty && JavaText.equalsIgnoreCase(identity, other.identity) && JavaText.equalsIgnoreCase(mac, other.mac)
    }
}

extension BackupProfiles {
    /// Local items followed by the additions, each element's text unchanged.
    static func join(_ local: [BackupProfile], _ added: [BackupProfile]) -> String {
        "[" + (local + added).map(\.raw).joined(separator: ",") + "]"
    }
    static func find(_ profiles: [BackupProfile], _ id: String) -> BackupProfile? { profiles.first { $0.id == id } }
    /// Every entry parse() accepts on its own, skipping the rest (duplicate IDs all kept); none when the list can't be split.
    static func readable(_ items: BackupValue?) -> [BackupProfile] {
        guard case let .string(text)? = items, let raw = try? BackupJson.elements(text, MAX_DEPTH) else { return [] }
        var result: [BackupProfile] = []
        for element in raw { if let one = try? parse(.string("[" + element + "]")) { result += one } }
        return result
    }
}

/// KeyBackups: which owner keys a saved backup holds (the part BackupArchive.plan applies).
enum KeyBackups {
    static let PREFIX = "key_backup", FINGERPRINT_DIGITS = 16
    static func guarded(_ role: Int) -> Bool { role == 0 }
    static func key(_ profileId: String) -> String { PREFIX + profileId }
    /// 16 lower-case hex digits: UUID.nameUUIDFromBytes(key + identity upper-cased)'s high 64 bits, shifted, led by "a".
    static func fingerprint(_ profileId: String, _ identity: String) -> String {
        nameFingerprint(key(profileId) + JavaText.upper(identity))
    }
    /// The record of saved scooter text set aside (profiles.unreadable): a backup holding exactly that text was saved
    /// here. Under the same prefix, so it is excluded from backups like the per-profile records.
    static let UNREADABLE = "key_backup_unreadable"
    /// 16 lower-case hex digits for text set aside: a changed text no longer matches.
    static func fingerprint(unreadable: String) -> String { nameFingerprint(UNREADABLE + unreadable) }
    /// UUID.nameUUIDFromBytes(text's UTF-8)'s high 64 bits, shifted, led by "a".
    private static func nameFingerprint(_ text: String) -> String {
        var md5 = Backup.platform.md5(Array(text.utf8))
        md5[6] = (md5[6] & 0x0f) | 0x30
        md5[8] = (md5[8] & 0x3f) | 0x80
        var bits: UInt64 = 0
        for i in 0..<8 { bits = bits << 8 | UInt64(md5[i]) }
        return String((bits >> 4) | (0xa << 60), radix: 16)
    }
    /// When a backup holding this profile's current key was saved on this phone, or 0.
    static func savedAt(_ appSettings: OrderedMap<BackupValue>?, _ profileId: String, _ identity: String) -> Int64 {
        guard case let .string(text)? = appSettings?[key(profileId)], identity.utf16.count == 12 else { return 0 }
        guard text.utf16.count > FINGERPRINT_DIGITS, text.hasPrefix(fingerprint(profileId, identity)) else { return 0 }
        guard let time = ChargeJava.parseLong(String(text.dropFirst(FINGERPRINT_DIGITS))) else { return 0 }
        return max(0, time)
    }
    /// Owner keys on this phone that replacing everything with `incoming` would remove. Android guards role 0 profiles
    /// only; the iPhone guards every profile it holds a key for (#724 r2): a key typed for a profile restored as a shared
    /// user's is saved before its role turns to the owner's at the first owner check, and it is an owner key all the same.
    /// An owner's profile is kept only by an owner's profile with its key (Android's rule); any other is kept by a
    /// configured profile with the same key whatever its role (#724 r3), so restoring a shared scooter's backup again
    /// isn't refused.
    /// The guard fails closed on what the backup reader can't read (Android's KeyBackups.salvaged, #972): every entry the
    /// strict reader skipped is read leniently too, and a key in text no reader can parse counts as an owner key with no
    /// profile ID, which no backup keeps and no saved backup covers. A damaged list with no key in it guards nothing.
    /// `aside` false: the phone's restore keeps set-aside text and its keys whatever it restores (the iPhone's
    /// joinsSetAside), so only the saved list's keys are guarded.
    static func dropped(_ live: BackupPrefs, _ incoming: [BackupProfile], aside guardsAside: Bool = true) -> [BackupProfile] {
        let items: BackupValue? = live["profiles"]?["items"]
        var mine: [BackupProfile] = BackupProfiles.readable(items)
        mine += salvaged(items, mine)
        // Text set aside (design A), and while the list is held what Set aside would move there: every key in it, with no
        // ID. A key already read from the list (with its ID and role) is guarded as that entry; only keys found nowhere
        // else are added.
        if guardsAside, let aside = aside(live) { for text in SavedScooterList.texts(aside) { mine += unlisted(text, mine) } }
        var result: [BackupProfile] = []
        for p in mine where p.configured {
            // An unparseable key (no profile ID) is never kept by the backup: which scooter it was for can't be told.
            let kept = !p.id.isEmpty && incoming.contains { q in
                (guarded(q.role) || !guarded(p.role)) && q.configured && JavaText.equalsIgnoreCase(q.identity, p.identity)
                    && (q.id == p.id || p.sameScooter(q) || sameAddress(p, q))
            }
            if !kept { result.append(p) }
        }
        return result
    }

    /// Keys in saved scooters the strict reader skipped (KeyBackups.salvaged): each object entry's root-level "id" and
    /// "identity" (text, or a whole number as text, as optString gives), and its "role" as optInt reads it, where only 1
    /// is a shared key and anything else an owner's (the iPhone holds and uses the key whatever the role says). An entry
    /// already read under the same ID and key is left out. Text no reader can parse (the whole list, or one entry that
    /// isn't an object or has no ID) gives every quoted twelve-hex-digit string in it, as an owner key with no profile
    /// ID. A list that isn't text, or has no key in it, gives none.
    static func salvaged(_ items: BackupValue?, _ read: [BackupProfile]) -> [BackupProfile] {
        guard case let .string(text)? = items else { return [] }
        var result: [BackupProfile] = []
        guard let elements = try? BackupJson.elements(text, BackupProfiles.MAX_DEPTH) else { return once(unreadable(text)) }
        for element in elements {
            guard let parsed = try? BackupJson.parse(element, BackupProfiles.MAX_DEPTH), case let .object(o) = parsed else {
                result += unreadable(element); continue
            }
            let id: String = lenientText(o["id"]), identity: String = lenientText(o["identity"])
            if id.isEmpty { result += unreadable(element); continue }
            if read.contains(where: { $0.id == id && JavaText.equalsIgnoreCase($0.identity, identity) }) { continue }
            let role: Int = lenientRole(o["role"]) == 1 ? 1 : 0
            result.append(BackupProfile(id: id, name: "", identity: identity, mac: "", serial: "", raw: element, role: role))
        }
        return once(result)
    }

    /// optString: text as it is, a whole number as its digits; anything else none.
    private static func lenientText(_ value: BackupJsonValue?) -> String {
        switch value {
        case let .string(s)?: return s
        case let .long(n)?: return String(n)
        default: return ""
        }
    }

    /// optInt: a number cut to a whole one, or text that reads as a number; anything else 0.
    private static func lenientRole(_ value: BackupJsonValue?) -> Int {
        switch value {
        case let .long(n)?: return n == 1 ? 1 : 0
        case let .double(d)?: return d.isFinite && d >= 1 && d < 2 ? 1 : 0
        case let .string(s)?:
            guard let d = JavaText.parseDouble(s), d.isFinite else { return 0 }
            return d >= 1 && d < 2 ? 1 : 0
        default: return 0
        }
    }

    /// Every quoted twelve-hex-digit string in text no reader can parse, as an owner key with no profile ID, and (2.0.8)
    /// every other run of exactly twelve hex digits however it is quoted, not beside a "-" (anyKeys). Each key once.
    static func unreadable(_ text: String) -> [BackupProfile] {
        let bytes: [UInt8] = Array((text + anyKeys(text)).utf8)
        var result: [BackupProfile] = []
        var i = 0
        while i + 13 < bytes.count {
            if bytes[i] == 0x22 && bytes[i + 13] == 0x22 && bytes[(i + 1)...(i + 12)].allSatisfy(isHex) {
                let key = String(decoding: bytes[(i + 1)...(i + 12)], as: UTF8.self)
                result.append(BackupProfile(id: "", name: "", identity: key, mac: "", serial: "", raw: "", role: 0))
                i += 14
            } else { i += 1 }
        }
        return once(result)
    }
    /// Every run of exactly twelve ASCII hex digits, however quoted (single, escaped or none), not after or before a
    /// "-" (a profile ID's last group), each in double quotes, for unreadable's scan to find too. Matching more only
    /// refuses more (Android's KeyBackups.anyKeys).
    static func anyKeys(_ text: String) -> String {
        let units: [UInt16] = Array(text.utf16)
        var found = "", run = 0
        for i in 0...units.count {
            let c: UInt16 = i < units.count ? units[i] : 0
            if c < 128 && isHex(UInt8(c)) { run += 1; continue }
            let start = i - run
            if run == 12 && c != 0x2D && (start == 0 || units[start - 1] != 0x2D) {
                found += "\"" + String(decoding: units[start..<i], as: UTF16.self) + "\""
            }
            run = 0
        }
        return found
    }
    /// Each key with no profile ID once, its first place kept (Android's KeyBackups.once).
    static func once(_ keys: [BackupProfile]) -> [BackupProfile] {
        var seen: Set<String> = []
        return keys.filter { p in p.id.isEmpty ? seen.insert(JavaText.upper(p.identity)).inserted : true }
    }
    /// The keys in text set aside that no entry in mine already holds, each with no profile ID.
    static func unlisted(_ text: String, _ mine: [BackupProfile]) -> [BackupProfile] {
        unreadable(text).filter { key in !mine.contains { JavaText.equalsIgnoreCase($0.identity, key.identity) } }
    }
    /// The text set aside as a backup made now would hold it: Set aside's result on a held list, else
    /// profiles.unreadable (Android's KeyBackups.aside). The iPhone's own list is always clean here (its backup view
    /// already set the rest aside); a list of Android's that isn't clean adds its whole text, which holds every key
    /// Set aside would move (a stricter fingerprint, so only more is refused).
    static func aside(_ live: BackupPrefs) -> String? {
        guard let profiles = live["profiles"] else { return nil }
        var stored: String?
        if case let .string(text)? = profiles["unreadable"] { stored = text }
        if case let .string(items)? = profiles["items"], !clean(items) {
            return SavedScooterList.text(SavedScooterList.texts(stored) + [items])
        }
        return SavedScooterList.texts(stored).isEmpty ? nil : stored
    }
    /// Android's ScooterProfiles.clean: blank, or a list the restore rule (model evidence included) accepts.
    static func clean(_ items: String) -> Bool {
        items.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (try? BackupProfiles.parse(.string(items), modelEvidence: true)) != nil
    }
    /// A backup holding this key was saved here. A key with no profile ID (in text no reader can parse, or set aside) is
    /// covered only by a saved backup holding exactly the text set aside, as Back up would set it aside now.
    static func saved(_ live: BackupPrefs, _ key: BackupProfile) -> Bool {
        let settings = live["app_settings"]
        if !key.id.isEmpty { return savedAt(settings, key.id, key.identity) > 0 }
        guard let aside = aside(live), case let .string(text)? = settings?[UNREADABLE] else { return false }
        guard text.utf16.count > FINGERPRINT_DIGITS, text.hasPrefix(fingerprint(unreadable: aside)) else { return false }
        guard let time = ChargeJava.parseLong(String(text.dropFirst(FINGERPRINT_DIGITS))) else { return false }
        return time > 0
    }
    private static func isHex(_ b: UInt8) -> Bool { (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66) }
    /// The same scooter address with no conflicting serial.
    private static func sameAddress(_ p: BackupProfile, _ q: BackupProfile) -> Bool {
        let serialsAgree = p.serial.isEmpty || q.serial.isEmpty || JavaText.equalsIgnoreCase(p.serial, q.serial)
        return !p.mac.isEmpty && JavaText.equalsIgnoreCase(p.mac, q.mac) && serialsAgree
    }
}

/// NewOwnerKey's record (a made or typed key's tie), as far as a restore merges it.
enum NewOwnerKeyRecord {
    static let PREFIX = "made_owner_key", MADE = "made", OFFERED = "offered"
    /// A typed key's record (Android's SetupKeyOffers.PREFIX; the iPhone's AccountKeyOffers): the same record, its own prefix.
    static let SETUP_PREFIX = "setup_key_offer"
    static func key(_ profileId: String) -> String { PREFIX + profileId }
    static func setupKey(_ profileId: String) -> String { SETUP_PREFIX + profileId }
    static func offered(_ record: String?) -> Bool { record != nil && record != MADE }
    static func tie(_ record: String?) -> String { record == nil || record == MADE || record == OFFERED ? "" : record! }
    /// NewOwnerKey.merged: this phone's record is never loosened.
    static func merged(_ here: String?, _ incoming: String?) -> String? {
        if !tie(here).isEmpty { return here }
        if !tie(incoming).isEmpty { return incoming }
        if offered(here) { return here }
        if offered(incoming) { return incoming }
        return here ?? incoming
    }
}

/// OdometerCarry's stored record, as far as a restore merges it (read, merged, encode).
enum OdometerRecord {
    static let PREFIX = "odometer_record", MAX_CARRIES = 50, MAX_LENGTH = 16 * 1024, MAX_DEPTH = 4
    static func key(_ profileId: String) -> String { PREFIX + profileId }
    struct Carry { var wall: Int64; var fromKm, toKm: Double; var seen: Bool
        func same(_ o: Carry) -> Bool { wall == o.wall && fromKm == o.fromKm && toKm == o.toKm } }
    struct Record { var lastRawKm = Double.nan; var bits: Int64 = 0; var lastWall: Int64 = 0; var wrappedKm = 0.0; var leftOutKm = Double.nan; var carries: [Carry] = [] }

    static func read(_ text: String?) -> Record? {
        guard let text, text.utf16.count <= MAX_LENGTH, let o = try? BackupJson.object(BackupJson.parse(text, MAX_DEPTH)) else { return nil }
        func number(_ v: BackupJsonValue?, _ fallback: Double) -> Double { v?.number ?? fallback }
        var c = Record()
        let raw = number(o["last_raw_km"], .nan)
        c.lastRawKm = raw >= 0 && !raw.isInfinite ? raw : .nan
        let bits = javaLong(number(o["bits"], 0))
        c.bits = bits == 8 || bits == 16 || bits == 32 ? bits : 0
        c.lastWall = max(0, javaLong(number(o["last_wall"], 0)))
        let wrapped = number(o["wrapped_km"], 0)
        c.wrappedKm = wrapped >= 0 && !wrapped.isInfinite ? wrapped : 0
        let leftOut = number(o["left_out_km"], .nan)
        c.leftOutKm = leftOut >= 0 && !leftOut.isInfinite ? leftOut : .nan
        if case let .array(list)? = o["carries"] {
            for item in list {
                guard case let .object(m) = item, c.carries.count < MAX_CARRIES else { continue }
                let from = number(m["from_km"], .nan), to = number(m["to_km"], .nan)
                if !(from >= to) || to < 0 || from.isInfinite { continue }
                var seen = false
                if case .bool(true)? = m["seen"] { seen = true }
                c.carries.append(Carry(wall: max(0, javaLong(number(m["wall"], 0))), fromKm: from, toKm: to, seen: seen))
            }
        }
        return c
    }
    /// Java's (long) cast of a double: NaN → 0, saturating.
    static func javaLong(_ d: Double) -> Int64 {
        if d.isNaN { return 0 }
        if d >= 9.223372036854775807e18 { return .max }
        if d <= -9.223372036854775808e18 { return .min }
        return Int64(d)
    }
    static func encode(_ c: Record) -> String {
        var o = OrderedMap<BackupJsonValue>()
        o.put("version", .long(1))
        if !c.lastRawKm.isNaN { o.put("last_raw_km", .double(c.lastRawKm)) }
        o.put("bits", .long(c.bits))
        o.put("last_wall", .long(c.lastWall))
        o.put("wrapped_km", .double(c.wrappedKm))
        if !c.lastRawKm.isNaN && !c.leftOutKm.isNaN { o.put("left_out_km", .double(c.leftOutKm)) }
        o.put("carries", .array(c.carries.map { x in
            var m = OrderedMap<BackupJsonValue>()
            m.put("wall", .long(x.wall)); m.put("from_km", .double(x.fromKm)); m.put("to_km", .double(x.toKm)); m.put("seen", .bool(x.seen))
            return .object(m)
        }))
        return MaintenanceJson.write(.object(o))
    }
    /// OdometerCarry.merged: the newer record (this phone's on a tie); a carry-over either side has seen stays seen.
    static func merged(_ here: String?, _ incoming: String?) -> String? {
        let mine = read(here)
        guard var theirs = read(incoming) else { return here }
        guard var mineR = mine else { return incoming }
        let keptIsTheirs = theirs.lastWall > mineR.lastWall
        var changed = false
        func mark(_ kept: inout Record, _ other: Record) {
            for i in kept.carries.indices where !kept.carries[i].seen {
                for o in other.carries where o.seen && o.same(kept.carries[i]) { kept.carries[i].seen = true; changed = true }
            }
        }
        if keptIsTheirs { mark(&theirs, mineR); if changed { return encode(theirs) }; return incoming }
        mark(&mineR, theirs)
        if changed { return encode(mineR) }
        return here
    }
}

/// MaintenanceStore.write (Java's small JSON writer) and movedToAnotherScooter.
enum MaintenanceJson {
    static let PREFIX = "maintenance_v1_", MAX_DEPTH = 8, MAX_LENGTH = 256 * 1024
    static func write(_ v: BackupJsonValue) -> String {
        switch v {
        case .null: return "null"
        case let .string(s): return BackupJson.quote(s)
        case let .bool(b): return b ? "true" : "false"
        case let .long(l): return String(l)
        case let .double(d):
            if d.isNaN || d.isInfinite { return "null" }
            if d == d.rounded(.toNearestOrEven) && abs(d) < 1e15 { return String(Int64(d)) + ".0" }
            return ChargeJava.double(d)
        case let .object(m): return "{" + m.entries.map { BackupJson.quote($0.key) + ":" + write($0.value) }.joined(separator: ",") + "}"
        case let .array(a): return "[" + a.map(write).joined(separator: ",") + "]"
        }
    }
    /// Onto another profile, a maintenance document drops the other scooter's raw odometer baseline.
    static func movedToAnotherScooter(_ key: String, _ value: BackupValue) -> BackupValue {
        guard key.hasPrefix(PREFIX), case let .string(text) = value, text.utf16.count <= MAX_LENGTH,
              let parsed = try? BackupJson.parse(text, MAX_DEPTH), case var .object(o) = parsed,
              case var .object(distance)? = o["distance"], distance.contains("lastRawKm") else { return value }
        distance.remove("lastRawKm")
        o.put("distance", .object(distance))
        return .string(write(.object(o)))
    }
}

/// HomeStyle's, HomeMoment's and AutoStartPolicy's keys and the rules a restore applies to them.
enum HomeRestore {
    static let KEY = "home_style", CHOSEN_KEY = "home_style_chosen", ORIGIN_KEY = "home_style_origin"
    static let RESTORED_NOTICE_KEY = PhoneWhatsNew.restoredNoticeKey, WIDGETS = "widgets"
    static let ORIGIN_INSTALL = "install", ORIGIN_UPDATE = "update", BACKGROUND_SWITCH_VERSION_CODE: Int32 = 59
    static let MOMENTS = ["home_moment_charging", "home_moment_ride", "home_moment_recording"]
    static let AUTO_RECORD_KEY = "auto_record_rides", AUTO_RECORD_BACKGROUND_KEY = "auto_record_background"
    static func preHubRestoreGivesWidgets(_ chosen: Bool, _ styleStored: Bool, _ origin: BackupValue?) -> Bool {
        !chosen && (styleStored || origin == .string(ORIGIN_INSTALL))
    }
    static func preHubRestoreStoresWidgets(_ styleStored: Bool, _ origin: BackupValue?) -> Bool {
        !styleStored && origin != .string(ORIGIN_INSTALL) && origin != .string(ORIGIN_UPDATE)
    }
    static func restoreMarksNotice(_ versionCode: Int32, _ preHub: Bool, _ backupHasSwitch: Bool, _ autoRecord: BackupValue?, _ background: BackupValue?) -> Bool {
        if versionCode >= BACKGROUND_SWITCH_VERSION_CODE && backupHasSwitch { return false }
        return preHub && !backupHasSwitch && autoRecord == .boolean(true) && background != .boolean(true)
    }
}

extension BackupArchive {
    public static let SKIP = ""
    static let UUID_NAME = "[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}"

    // MARK: - Export counts

    /// Cheap counts for the Back up list: [items, bytes] per category. Files are listed, not parsed.
    public static func inventory(_ storage: BackupRestoreStorage) throws -> OrderedMap<[Int64]> {
        let live = try storage.preferences()
        var result = OrderedMap<[Int64]>()
        for category in CATEGORIES { result.put(category, [0, 0]) }
        result.put("scooters", [Int64(try profiles(live).count), 0])
        result.put("dashboards", [Int64(perProfile(live, "dashboards").count), 0])
        result.put("scooter-preferences", [Int64(perProfile(live, "scooter-preferences").count), 0])
        result.put("preferences", [Int64(subset(live, "preferences")["app_settings"]?.count ?? 0), 0])
        for entry in try collect(BackupSourceFiles(files: storage.files, database: storage.database), Set(CATEGORIES)) {
            var count = result[entry.category]!
            count[1] += entry.length
            if entry.name.hasPrefix("files/rides/") || entry.name.hasPrefix("files/charge-recordings/") || entry.name == DATABASE { count[0] += 1 }
            result.put(entry.category, count)
        }
        return result
    }
    /// Unreadable saved data still requires an explicit Replace everything choice.
    public static func hasData(_ storage: BackupRestoreStorage) -> Bool {
        // Saved scooter text set aside (design A) is data too.
        guard let live = try? storage.preferences() else { return true }
        if case let .string(aside)? = live["profiles"]?["unreadable"], !SavedScooterList.texts(aside).isEmpty { return true }
        guard let counts = try? inventory(storage) else { return true }
        if ["scooters", "rides", "charges", "history"].contains(where: { counts[$0]![0] > 0 }) { return true }
        // The iPhone's simulated rides are never backed up (inventory leaves them out), but they are this phone's data:
        // Replace everything would remove them, so it is never preselected over them (council #1028 r3).
        return !RideArchive.simulatedRides(storage.files).isEmpty
    }

    // MARK: - Plan

    /// Backup scooters whose data the chosen categories would place, other than IDs already here.
    public static func destinations(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, _ selected: [String]) throws -> [BackupDestination] {
        try checkStage(storage, prepared)
        let live = try storage.preferences()
        let local = try profiles(live)
        let active = live["profiles"]?["active"]
        var result: [BackupDestination] = []
        let referenced = referenced(prepared, Set(selected))
        for info in prepared.sources where referenced.contains(info.id) {
            let source = info.id
            if BackupProfiles.find(local, source) != nil { continue }
            // The iPhone's simulated rides are restored as the simulated rides they are (iPhone-only, council #1028 r1
            // F10): no real scooter is ever offered for them, so none can take them on.
            if RideStore.simulated(source) { continue }
            let item = BackupProfiles.find(prepared.profiles, source)
            let match = item ?? BackupProfile(id: source, name: info.name, identity: "", mac: "", serial: info.serial, raw: "", role: 0)
            var matched: String?
            var accountMatches: [String] = []
            let unidentifiedOwner = prepared.kind == "owner" && item != nil && item!.serial.isEmpty && item!.mac.isEmpty
            for p in local {
                if p.sameScooter(match) && matched == nil { matched = p.id }
                if unidentifiedOwner && p.role == item!.role && !p.identity.isEmpty && JavaText.equalsIgnoreCase(p.identity, item!.identity) { accountMatches.append(p.id) }
            }
            // A layout file belongs to no scooter: default to the selected one, as Home's import did.
            if source == LAYOUT_SOURCE && !local.isEmpty {
                if case let .string(a)? = active, BackupProfiles.find(local, a) != nil { matched = a } else { matched = local[0].id }
            }
            let addable = selected.contains("scooters") && item != nil && matched == nil
            let suggested: String? = !accountMatches.isEmpty ? nil : matched ?? (addable ? source : nil)
            result.append(BackupDestination(source: source, name: info.name, suggested: suggested, addable: addable, accountMatches: accountMatches))
        }
        return result
    }

    /// BackupArchive.plan: the complete effect against live data. Staged journals are re-associated here (private copies
    /// only), so identity checks run after mapping and repeated imports stay idempotent.
    public static func plan(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, _ selected: [String], replace: Bool, chosen: OrderedMap<String>?) throws -> BackupPlan {
        try checkStage(storage, prepared); try ensureNoTransaction(storage)
        let categories = CATEGORIES.filter { selected.contains($0) }
        if categories.isEmpty || categories.count != Set(selected).count || !categories.allSatisfy({ prepared.categories.contains($0) }) {
            throw BackupError("backup_engine_choose_what_restore")
        }
        if replace && (!prepared.complete || categories.count != CATEGORIES.count) { throw BackupError("backup_engine_replace_everything_needs_complete") }
        // Replace everything installs the staged folders as they are: an earlier merge review of this file re-associated
        // some journals, so the backup's own bytes go back first: a kept journal by a rename (2.0.9), a ride written
        // without a kept copy written back for its own scooter (#1042 r1 F03).
        if replace { try restoreOriginals(storage, prepared) }
        let live = copy(try storage.preferences())
        let seenRecordings = recordingsSeen(storage)
        var lines: [BackupLine] = [], additions: [String] = []
        var mapping = OrderedMap<String>(), historyMapping = OrderedMap<String>()
        var result: BackupPrefs
        let history: Bool
        if replace {
            // An owner key this phone holds that the backup lacks is gone once everything is replaced (KeyBackups).
            for dropped in KeyBackups.dropped(live, prepared.profiles, aside: !storage.joinsSetAside) where KeyBackups.savedAt(live["app_settings"], dropped.id, dropped.identity) == 0 {
                // A key with no profile ID: covered only by a saved backup holding the text set aside (KeyBackups.saved).
                if !KeyBackups.saved(live, dropped) { throw BackupError("backup_engine_replace_owner_key_unsaved") }
            }
            result = replacement(live, prepared.preferences)
            let liveSettings = live["app_settings"]
            let mineList = BackupProfiles.readable(live["profiles"]?["items"])
            for mine in mineList {
                // A made or typed key's record (NewOwnerKey, SetupKeyOffers) for a key this phone and the backup hold
                // under one profile ID: replacing never loosens what this phone knows about where that key went.
                if let theirs = BackupProfiles.find(prepared.profiles, mine.id), sameKey(mine, theirs), let liveSettings {
                    madeKeyRecord(&result, mine.id, liveSettings[NewOwnerKeyRecord.key(mine.id)], result["app_settings"]![NewOwnerKeyRecord.key(mine.id)])
                    setupKeyRecord(&result, mine.id, liveSettings[NewOwnerKeyRecord.setupKey(mine.id)], result["app_settings"]![NewOwnerKeyRecord.setupKey(mine.id)])
                }
            }
            for mine in mineList where BackupProfiles.find(prepared.profiles, mine.id) != nil {
                if let liveSettings {
                    odometerRecord(&result, mine.id, liveSettings[OdometerRecord.key(mine.id)], result["app_settings"]![OdometerRecord.key(mine.id)])
                }
            }
            history = true
            lines.append(en("backup_engine_plan_replace_everything"))
            for (category, items) in prepared.categories.entries { lines.append(count(category, items)) }
        } else {
            let local = try profiles(live)
            for source in referencedOrdered(prepared, Set(categories)) { mapping.put(source, source) }
            let needed = try destinations(storage, prepared, categories)
            for d in needed {
                guard let target = chosen?[d.source] else { throw BackupError("backup_engine_choose_where_each_scooters") }
                if target != SKIP && BackupProfiles.find(local, target) == nil && !(d.addable && target == d.source) { throw BackupError("backup_engine_choose_where_each_scooters") }
                if !d.accountMatches.isEmpty && target != SKIP && target != d.source && !d.accountMatches.contains(target) {
                    throw BackupError("backup_engine_choose_scooter_using_setup")
                }
                mapping.put(d.source, target)
            }
            // Simulated rides stay as they are, whatever a choice names (destinations never asks).
            if mapping.contains(RideStore.simulationScooterId) { mapping.put(RideStore.simulationScooterId, RideStore.simulationScooterId) }
            var uses: [String: Int] = [:]
            for target in mapping.entries.map(\.value) where target != SKIP { uses[target, default: 0] += 1 }
            result = copy(live)
            var names: [String: String] = [:]
            for p in local { names[p.id] = p.name }
            for s in prepared.sources where names[s.id] == nil { names[s.id] = s.name }
            for d in needed {
                let target = mapping[d.source]!
                if target != SKIP && target != d.source && d.source != LAYOUT_SOURCE { lines.append(BackupLine("backup_engine_plan_destination", [.names([d.name]), .names([names[target] ?? "null"])])) }
            }
            if categories.contains("scooters") {
                scooters(prepared, live, local, mapping, &result, &lines)
                if storage.joinsSetAside { joinSetAside(prepared, live, mapping, &result) }
            }
            if categories.contains("dashboards") { perScooter("dashboards", prepared, mapping, uses, names, &result, &lines) }
            if categories.contains("preferences") {
                let incoming = subset(prepared.preferences, "preferences")
                for name in BackupPreferences.namespaces {
                    var values = result[name]!
                    values.removeAll { PrefsRegistry.rule(name, $0)?.category?.rawValue == "preferences" }
                    for (k, v) in incoming[name]!.entries { values.put(k, v) }
                    result.put(name, values)
                }
                let n = BackupArchive.count(incoming)
                lines.append(enPlural("backup_engine_plan_preferences", n, n))
            }
            try match(storage, prepared, categories, mapping)
            if categories.contains("rides") { try recordings(storage, prepared, prepared.rides, false, mapping, &additions, &lines, prepared.orphans) }
            if categories.contains("charges") { try recordings(storage, prepared, prepared.charges, true, mapping, &additions, &lines, nil) }
            if categories.contains("history") {
                var targets: [String] = []
                var skipped = 0
                for source in prepared.history {
                    guard let target = mapping[source], target != SKIP else { skipped += 1; continue }
                    historyMapping.put(source, target)
                    if !targets.contains(target) { targets.append(target) }
                }
                lines.append(targets.isEmpty ? en("backup_engine_plan_history_nothing") : enPlural("backup_engine_plan_history_adds", targets.count, targets.count))
                if skipped > 0 { lines.append(enPlural("backup_engine_plan_history_skipped", skipped, skipped)) }
            }
            if categories.contains("scooter-preferences") { perScooter("scooter-preferences", prepared, mapping, uses, names, &result, &lines) }
            history = !historyMapping.isEmpty
        }
        try homeRules(prepared, live, categories, replace, &result, &lines)
        var touched = BackupPrefs()
        for name in BackupPreferences.namespaces where result[name]! != live[name]! { touched.put(name, result[name]!) }
        return BackupPlan(prepared: prepared, categories: categories, replace: replace, mapping: mapping, historyMapping: historyMapping,
                          additions: additions, lines: lines.map(\.english), messages: lines, preferences: touched, history: history,
                          recordings: seenRecordings)
    }

    /// This phone's recordings folders, each as its file count, newest change (ms) and total size (Android #966's
    /// recordingsSeen). A folder that can't be listed counts as -1; Replace everything then refuses at its rollback copy,
    /// before any change (BackupTransaction).
    static func recordingsSeen(_ storage: BackupRestoreStorage) -> String {
        var seen = ""
        for folder in BackupTransaction.FOLDERS {
            let directory = storage.files.appendingPathComponent(folder)
            var newest: Int64 = 0, bytes: Int64 = 0, count = 0
            if let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) {
                count = names.count
                for name in names {
                    let attributes = try? FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(name).path)
                    if let date = attributes?[.modificationDate] as? Date { newest = max(newest, Int64((date.timeIntervalSince1970 * 1000).rounded(.down))) }
                    if let size = attributes?[.size] as? NSNumber { bytes += size.int64Value }
                }
            } else if FileManager.default.fileExists(atPath: directory.path) { count = -1 }
            seen += folder + ":" + String(count) + ":" + String(newest) + ":" + String(bytes) + ";"
        }
        return seen
    }

    /// The iPhone's merge of Scooters (joinsSetAside): the backup's set-aside text joins this phone's, texts already
    /// here first and none twice, so the owner keys it names come too (writeAsideKeys puts them where the phone has none;
    /// #1004 r2 F10). Android's merge keeps only its own (#993 P3).
    /// A text naming a backup scooter the rider didn't restore as itself (Don't restore, or its data into another of
    /// this phone's scooters) stays out, as on Android, so no key is written for it (#1029 r1 F05); the backup file
    /// still holds it.
    static func joinSetAside(_ prepared: BackupPrepared, _ live: BackupPrefs, _ mapping: OrderedMap<String>, _ result: inout BackupPrefs) {
        guard case let .string(theirs)? = prepared.preferences["profiles"]?["unreadable"] else { return }
        var notHere = Set<String>()
        for (source, target) in mapping.entries where target != source { notHere.insert(UUID(uuidString: source)?.uuidString ?? source) }
        let incoming = SavedScooterList.texts(theirs).filter { text in
            guard !notHere.isEmpty, let parsed = try? BackupJson.parse(text, BackupProfiles.MAX_DEPTH), case let .object(o) = parsed,
                  case let .string(raw)? = o["id"] else { return true }
            return !notHere.contains(UUID(uuidString: raw)?.uuidString ?? raw)
        }
        var here: [String] = []
        if case let .string(mine)? = live["profiles"]?["unreadable"] { here = SavedScooterList.texts(mine) }
        let joined = here + incoming.filter { !here.contains($0) }
        guard joined != here, var profiles = result["profiles"] else { return }
        profiles.put("unreadable", .string(SavedScooterList.text(joined)))
        result.put("profiles", profiles)
    }

    /// HomeStyle, the background-recording notice, Clean Home's moments and the online-map line.
    private static func homeRules(_ prepared: BackupPrepared, _ live: BackupPrefs, _ categories: [String], _ replace: Bool, _ result: inout BackupPrefs, _ lines: inout [BackupLine]) throws {
        let backedUp = prepared.preferences["app_settings"] ?? OrderedMap(), mineNow = live["app_settings"]!
        let preHub = !backedUp.contains(HomeRestore.KEY)
        let preferences = categories.contains("preferences"), dashboards = categories.contains("dashboards")
        var app = result["app_settings"]!
        func keepMine(_ keys: [String]) {
            for key in keys { if let mine = mineNow[key] { app.put(key, mine) } else { app.remove(key) } }
        }
        if (replace || preferences) && preHub { keepMine([HomeRestore.KEY, HomeRestore.CHOSEN_KEY]) }
        if !replace && preferences && preHub && HomeRestore.preHubRestoreStoresWidgets(mineNow.contains(HomeRestore.KEY), mineNow[HomeRestore.ORIGIN_KEY]) {
            app.put(HomeRestore.KEY, .string(HomeRestore.WIDGETS))
        }
        if (replace || preferences || dashboards) && preHub
            && HomeRestore.preHubRestoreGivesWidgets(mineNow[HomeRestore.CHOSEN_KEY] == .boolean(true), mineNow.contains(HomeRestore.KEY), mineNow[HomeRestore.ORIGIN_KEY]) {
            app.put(HomeRestore.KEY, .string(HomeRestore.WIDGETS))
            app.remove(HomeRestore.CHOSEN_KEY)
        }
        if (replace || preferences) && HomeRestore.restoreMarksNotice(prepared.appVersionCode, preHub, backedUp.contains(HomeRestore.AUTO_RECORD_BACKGROUND_KEY),
                                                                      app[HomeRestore.AUTO_RECORD_KEY], app[HomeRestore.AUTO_RECORD_BACKGROUND_KEY]) {
            app.put(HomeRestore.RESTORED_NOTICE_KEY, .boolean(true))
        }
        if (replace || preferences) && preHub && !HomeRestore.MOMENTS.contains(where: { backedUp.contains($0) }) { keepMine(HomeRestore.MOMENTS) }
        // What this restore turns on here: the iPhone's own online maps (AppleMaps: a switch with Apple's consent), never
        // Android's tiles, whose keys only pass through (IOS-ANDROID-DIFFERENCES.md, Maps).
        let explained = app[AppleMaps.explainedKey] == .boolean(true)
        let appleMap = AppleMaps.rideMapsOn(enabled: app[AppleMaps.enabledKey] == .boolean(true), explained: explained)
            || AppleMaps.cardOn(card: app[AppleMaps.cardKey] == .boolean(true), explained: explained)
        if (replace || preferences) && appleMap {
            lines.append(en("backup_engine_plan_online_map"))
        }
        result.put("app_settings", app)
    }

    private static func scooters(_ prepared: BackupPrepared, _ live: BackupPrefs, _ local: [BackupProfile], _ mapping: OrderedMap<String>,
                                 _ result: inout BackupPrefs, _ lines: inout [BackupLine]) {
        var added: [BackupProfile] = []
        var here = 0, skipped = 0
        for p in prepared.profiles {
            let matched = BackupProfiles.find(local, p.id) != nil || local.contains { $0.sameScooter(p) }
            let target = mapping[p.id]
            if target == nil || target == SKIP { skipped += 1 }
            else if matched || target != p.id { here += 1 }
            else { added.append(p) }
        }
        var profiles = result["profiles"]!
        if !added.isEmpty {
            profiles.put("items", .string(BackupProfiles.join(local, added)))
            if local.isEmpty {
                if case let .string(a)? = prepared.preferences["profiles"]?["active"], BackupProfiles.find(added, a) != nil { profiles.put("active", .string(a)) }
                else { profiles.put("active", .string(added[0].id)) }
            }
        }
        result.put("profiles", profiles)
        let liveApp = live["app_settings"]!, backupApp = prepared.preferences["app_settings"] ?? OrderedMap()
        // A made key's record (NewOwnerKey), and a typed key's (SetupKeyOffers), goes where its key does: under the
        // backup profile's own ID when that profile is added or already here, or onto the chosen profile only when that
        // holds the same key. This phone's record is never loosened (NewOwnerKey.merged). Each merges against the running
        // result, not this phone's record alone, so two backup profiles mapped onto one profile here can't undo each
        // other's tie (Android #989 F02). A profile can then hold both kinds of record; the connection gate reads both
        // before writing either (NewOwnerKey.offerToAll, F03).
        for p in prepared.profiles {
            guard let target = mapping[p.id], target != SKIP else { continue }
            if let mine = BackupProfiles.find(local, target) { if !sameKey(mine, p) { continue } } else if target != p.id { continue }
            let running = result["app_settings"]!
            madeKeyRecord(&result, target, running[NewOwnerKeyRecord.key(target)], backupApp[NewOwnerKeyRecord.key(p.id)])
            setupKeyRecord(&result, target, running[NewOwnerKeyRecord.setupKey(target)], backupApp[NewOwnerKeyRecord.setupKey(p.id)])
        }
        for p in prepared.profiles where mapping[p.id] == p.id {
            odometerRecord(&result, p.id, liveApp[OdometerRecord.key(p.id)], backupApp[OdometerRecord.key(p.id)])
        }
        profiles = result["profiles"]!
        if !local.isEmpty || !added.isEmpty { profiles.put("legacy_migrated", .boolean(true)) }
        result.put("profiles", profiles)
        let alreadyConfigured = local.contains { $0.configured }
        let configured = alreadyConfigured || added.contains { $0.configured }
        if configured && (prepared.kind != "owner" || !alreadyConfigured) {
            var onboarding = OrderedMap<BackupValue>()
            onboarding.put("onboarding_done", .boolean(true))
            result.put("onboarding", onboarding)
        }
        lines.append(en("backup_engine_plan_scooters", added.count, here))
        if skipped > 0 { lines.append(enPlural("backup_engine_plan_scooters_skipped", skipped, skipped)) }
    }
    /// The same owner key: one identity, one role.
    private static func sameKey(_ a: BackupProfile, _ b: BackupProfile) -> Bool { a.role == b.role && !a.identity.isEmpty && JavaText.equalsIgnoreCase(a.identity, b.identity) }
    private static func madeKeyRecord(_ result: inout BackupPrefs, _ target: String, _ here: BackupValue?, _ incoming: BackupValue?) {
        guard let kept = NewOwnerKeyRecord.merged(stringValue(here), stringValue(incoming)) else { return }
        var app = result["app_settings"]!; app.put(NewOwnerKeyRecord.key(target), .string(kept)); result.put("app_settings", app)
    }
    /// Profile `target`'s setup-key record (SetupKeyOffers) after a restore: merged by the same rule as a made key's.
    private static func setupKeyRecord(_ result: inout BackupPrefs, _ target: String, _ here: BackupValue?, _ incoming: BackupValue?) {
        guard let kept = NewOwnerKeyRecord.merged(stringValue(here), stringValue(incoming)) else { return }
        var app = result["app_settings"]!; app.put(NewOwnerKeyRecord.setupKey(target), .string(kept)); result.put("app_settings", app)
    }
    private static func odometerRecord(_ result: inout BackupPrefs, _ id: String, _ here: BackupValue?, _ incoming: BackupValue?) {
        guard let kept = OdometerRecord.merged(stringValue(here), stringValue(incoming)) else { return }
        var app = result["app_settings"]!; app.put(OdometerRecord.key(id), .string(kept)); result.put("app_settings", app)
    }
    private static func stringValue(_ v: BackupValue?) -> String? { if case let .string(s)? = v { return s }; return nil }

    /// Dashboards or scooter preferences: each mapped scooter's entries are replaced as a set. A layout file carries only
    /// Widgets Home's `dashboard_` keys, so it replaces only those: riding mode's layout and power scale stay (#961).
    private static func perScooter(_ category: String, _ prepared: BackupPrepared, _ mapping: OrderedMap<String>, _ uses: [String: Int], _ names: [String: String],
                                   _ result: inout BackupPrefs, _ lines: inout [BackupLine]) {
        var replaced: [String] = [], shared: [String] = []
        var skipped = 0
        let layoutFile: Bool = prepared.kind == "layout"
        for source in perProfile(prepared.preferences, category) {
            guard let target = mapping[source], target != SKIP else { skipped += 1; continue }
            if (uses[target] ?? 0) > 1 { if !shared.contains(target) { shared.append(target) }; continue }
            if !replaced.contains(target) { replaced.append(target) }
            for name in BackupPreferences.namespaces {
                var values = result[name]!
                values.removeAll { key in
                    guard let rule = PrefsRegistry.rule(name, key), rule.perProfile, rule.profile(key) == target else { return false }
                    if layoutFile && !rule.key.hasPrefix("dashboard_") { return false }
                    return rule.category?.rawValue == category || (category == "dashboards" && rule.category == nil && rule.key.hasPrefix("dashboard_"))
                }
                for (key, value) in prepared.preferences[name]?.entries ?? [] {
                    guard let rule = PrefsRegistry.rule(name, key), rule.category?.rawValue == category, rule.perProfile, rule.profile(key) == source,
                          let renamed = rule.rename(key, to: target) else { continue }
                    values.put(renamed, source == target ? value : MaintenanceJson.movedToAnotherScooter(key, value))
                }
                result.put(name, values)
            }
        }
        if category == "dashboards" && !replaced.isEmpty, let columns = prepared.preferences["app_settings"]?["dashboard_columns"] {
            var app = result["app_settings"]!; app.put("dashboard_columns", columns); result.put("app_settings", app)
        }
        // Java writes these in English (BackupArchive.plan, its l10n baseline); the iPhone words them from ios_backup_plan_*.
        let labels = replaced.map { names[$0] }
        let what = category == "dashboards" ? "ios_backup_plan_replaces_layouts" : "ios_backup_plan_replaces_settings"
        lines.append(labels.isEmpty ? BackupLine("ios_backup_plan_nothing_to_replace", [.category(category)])
                                    : BackupLine(what, [.category(category), .names(labels)]))
        for target in shared { lines.append(BackupLine("backup_engine_plan_kept", [.category(category), .names([names[target]])])) }
        if skipped > 0 { lines.append(BackupLine("backup_engine_plan_category_skipped", quantity: skipped, [.category(category), .value(.number(Int64(skipped)))])) }
    }

    /// Add-only by UUID, then by scooter and START clocks; a differing local copy is kept.
    private static func recordings(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, _ staged: [BackupRecording], _ charges: Bool, _ mapping: OrderedMap<String>,
                                   _ additions: inout [String], _ lines: inout [BackupLine], _ orphans: [String]?) throws {
        let data = prepared.data
        let liveFolder = storage.files.appendingPathComponent(charges ? "charge-recordings" : "rides")
        // The step starts before this phone's own journals are read, so that read shows its words (#1042 r1 F02).
        let progress = storage.progress
        progress.step(charges ? .charges : .rides, Int64(staged.count), .items)
        var clocks: [String: String] = [:]
        var existing: [String]?
        if FileManager.default.fileExists(atPath: liveFolder.path) {
            guard let listed = try? FileManager.default.contentsOfDirectory(atPath: liveFolder.path) else { throw BackupError("backup_engine_saved_recordings_cannot_read") }
            existing = listed
        }
        var kept = 0
        for name in existing ?? [] {
            let file = liveFolder.appendingPathComponent(name)
            var key: String?
            if charges && BackupFiles.matches(BackupFiles.whole("[a-f0-9-]{36}\\.(csv|active)"), name) { kept += 1 }
            if charges && BackupFiles.matches(BackupFiles.whole(UUID_NAME + "\\.(csv|active)"), name) {
                if let data = try? Data(contentsOf: file), let j = ChargeLibrary.inspectJournal(data) { key = "\(j.profile)|\(j.startedWall)|\(j.startedMono)" }
            } else if !charges && BackupFiles.matches(BackupFiles.whole(UUID_NAME + "\\.csv"), name) {
                if let s = rideStart(file) { key = "\(s.scooterId)|\(s.wallMs)|\(s.monotonicMs)" }
            }
            if let key { clocks[key] = JavaText.lower(String(name.prefix(36))) }
        }
        var identical = 0, conflicts = 0, notRestored = 0, unreadable = 0
        var candidates: [BackupRecording] = []
        for recording in staged {
            // Counted once compared (Android #1038 r1 F03: after, not before).
            defer { progress.add(1) }
            guard recording.readable else { unreadable += 1; continue }
            guard let target = mapping[recording.profile], target != SKIP else { notRestored += 1; continue }
            if charges && !ChargeJava.validProfile(target) { notRestored += 1; continue }
            let journal = try BackupFiles.contained(data, "files/" + recording.path)
            // The journal's digest as it would be written for `target`, when it isn't written (a recording this phone has).
            var mapped: (Int64, [UInt8])?
            // A journal that already names its destination (match(), or this file's earlier review) is never written again.
            if try current(journal, charges) != target {
                // Back to the backup's own scooter: its own bytes, when an earlier review kept them.
                let restored = recording.profile == target ? try restoreOriginal(prepared, recording.path) : false
                if restored {}
                // One this phone has is compared as it would be written, never written: it is never added (#1042 r1 F03).
                else if onPhone(storage, recording, charges) { mapped = try mappedDigest(prepared, recording, journal, charges, target) }
                else if charges { try keepOriginal(prepared, recording.path); try reassignCharge(journal, target) }
                else { try rewrite(prepared, recording, journal, target) }
            }
            var exists = false, equal = true
            for path in group(recording, charges) {
                let mine = storage.files.appendingPathComponent(path), incoming = data.appendingPathComponent("files/" + path)
                let mineExists = FileManager.default.fileExists(atPath: mine.path) || BackupFiles.isLink(mine)
                if mineExists {
                    exists = true
                    if BackupFiles.isLink(mine) || !BackupFiles.isFile(mine) { throw BackupError("backup_engine_unexpected_recording_file") }
                }
                let incomingFile = BackupFiles.isFile(incoming)
                if FileManager.default.fileExists(atPath: mine.path) != incomingFile { equal = false }
                else if FileManager.default.fileExists(atPath: mine.path) {
                    let theirs = path == recording.path ? mapped : nil
                    if charges { if try chargeDigest(mine) != (try theirs?.1 ?? chargeDigest(incoming)) { equal = false } }
                    else {
                        let (a, ah) = try RideArchive.digest(mine), (b, bh) = try theirs ?? RideArchive.digest(incoming)
                        if a != b || ah != bh { equal = false }
                    }
                }
            }
            if exists { if equal { identical += 1 } else { conflicts += 1 }; continue }
            let clock = "\(target)|\(recording.wall)|\(recording.mono)"
            if clocks[clock] != nil { conflicts += 1; continue }
            clocks[clock] = JavaText.lower(recording.id)
            candidates.append(recording)
        }
        // The charge store rotates above MAX_RECORDINGS: add only the newest that fit.
        var full = 0
        let room = max(0, ChargeSessionStore.MAX_RECORDINGS - kept)
        if charges && candidates.count > room {
            let newest = candidates.sorted { $0.wall != $1.wall ? $0.wall > $1.wall : JavaText.javaLess($0.id, $1.id) }
            let fit = Set(newest.prefix(room).map(\.path))
            full = candidates.count - fit.count
            candidates = candidates.filter { fit.contains($0.path) }
        }
        for recording in candidates { additions += recording.group }
        let noun = charges ? "charges" : "rides"
        lines.append(en(charges ? "backup_engine_plan_charges" : "backup_engine_plan_rides", candidates.count, identical, conflicts))
        // Java writes these three in English (BackupArchive.recordings, its l10n baseline); the iPhone words them from
        // ios_backup_plan_*_skipped_*. Only the charge store has a limit (full stays 0 for rides).
        if full > 0 { lines.append(enPlural("ios_backup_plan_charges_skipped_limit", full, full, ChargeSessionStore.MAX_RECORDINGS)) }
        if notRestored > 0 { lines.append(enPlural("ios_backup_plan_" + noun + "_skipped_not_restored", notRestored, notRestored)) }
        if unreadable > 0 { lines.append(enPlural("ios_backup_plan_" + noun + "_skipped_unreadable", unreadable, unreadable)) }
        if let orphans, !orphans.isEmpty { lines.append(enPlural("backup_engine_plan_phone_files_skipped", orphans.count, orphans.count)) }
    }
    /// Names each staged ride and charge these choices send to another scooter for that scooter, before recordings()
    /// compares them with this phone (Android's match, 2.0.9): side by side on a few threads, and only a journal that
    /// doesn't name it yet. Only a recording this phone lacks is written (#1042 r1 F03): one it has (any of its files, by
    /// name) is never added, so a ride of those is compared as it would be written, by the digest its journal would have
    /// (worked out here, kept for the restore's own planning), and a charge in recordings(). A ride is written in place,
    /// its journal as the backup held it kept aside only when writing it back for its own scooter wouldn't give it again
    /// (rewrite()), so the stage holds one copy of each; a charge keeps a copy (they are small). The space those writes
    /// need at most is checked first, before any of them.
    static func match(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared, _ categories: [String], _ mapping: OrderedMap<String>) throws {
        var moved: [(recording: BackupRecording, charge: Bool, target: String, here: Bool)] = []
        var bytes: Int64 = 0
        for charges in [false, true] where categories.contains(charges ? "charges" : "rides") {
            for recording in charges ? prepared.charges : prepared.rides {
                guard recording.readable, let target = mapping[recording.profile], target != SKIP, target != recording.profile,
                      !(charges && !ChargeJava.validProfile(target)) else { continue }
                moved.append((recording, charges, target, onPhone(storage, recording, charges)))
                bytes += max(0, size(try BackupFiles.contained(prepared.data, "files/" + recording.path)))
            }
        }
        let progress = storage.progress
        if !progress.planned {
            progress.plan([.matching, .rides, .charges], [RestoreProgress.cost(.matching, bytes), (Int64(prepared.rides.count) + 1) * RestoreProgress.perItem,
                                                          (Int64(prepared.charges.count) + 1) * RestoreProgress.perItem])
        }
        guard !moved.isEmpty else { return }
        progress.step(.matching, Int64(moved.count), .items)
        // Which journals name another scooter still (none, when the same choices are planned again).
        let named = Slots<String>(moved.count)
        try RestoreWorkers.with { workers in
            for (index, m) in moved.enumerated() {
                workers.run { named.put(index, try current(try BackupFiles.contained(prepared.data, "files/" + m.recording.path), m.charge)) }
            }
        }
        let names = named.all
        let writes = moved.indices.filter { !moved[$0].here && names[$0] != moved[$0].target }
        var rides: [Int64] = [], charges: Int64 = 0
        for i in writes {
            let n = max(0, size(try BackupFiles.contained(prepared.data, "files/" + moved[i].recording.path)))
            if moved[i].charge { charges += n } else { rides.append(n) }
        }
        try checkRoom(storage, rides: rides, charges: charges)
        // Folders first, here: two threads making one folder at once could each see the other's.
        let originals = prepared.directory.appendingPathComponent(ORIGINALS)
        for i in writes { try BackupFiles.mkdir(try BackupFiles.contained(originals, moved[i].recording.path).deletingLastPathComponent()) }
        try RestoreWorkers.with { workers in
            for (index, m) in moved.enumerated() {
                let now = names[index]
                workers.run {
                    if now != m.target {
                        let journal = try BackupFiles.contained(prepared.data, "files/" + m.recording.path)
                        if m.here { if !m.charge { _ = try mappedDigest(prepared, m.recording, journal, false, m.target) } }
                        else if m.charge { try keepOriginal(prepared, m.recording.path); try reassignCharge(journal, m.target) }
                        else { try rewrite(prepared, m.recording, journal, m.target) }
                    }
                    progress.add(1)
                }
            }
        }
    }
    /// A recording's files, by path below files/.
    static func group(_ recording: BackupRecording, _ charge: Bool) -> [String] {
        charge ? ["charge-recordings/" + recording.id + ".csv", "charge-recordings/" + recording.id + ".active"] : RideArchive.paths(recording.id)
    }
    /// Whether this phone has any of a recording's files: then recordings() compares it and never adds it.
    static func onPhone(_ storage: BackupRestoreStorage, _ recording: BackupRecording, _ charge: Bool) -> Bool {
        group(recording, charge).contains { (path: String) -> Bool in
            let mine = storage.files.appendingPathComponent(path)
            return FileManager.default.fileExists(atPath: mine.path) || BackupFiles.isLink(mine)
        }
    }
    /// A review's writes fit before any is made, or it is refused with the restore's own words (#1042 r1 F03): the margin
    /// a restore keeps free (BackupTransaction.MARGIN), the ride journals being written at once (each beside its own until
    /// it replaces it: the largest, as many as there are threads) and each charge's kept copy with its new file.
    static func checkRoom(_ storage: BackupRestoreStorage, rides: [Int64], charges: Int64) throws {
        guard !rides.isEmpty || charges > 0 else { return }
        let need = BackupTransaction.MARGIN + rides.sorted(by: >).prefix(RestoreWorkers.threads()).reduce(0, +) + 2 * charges
        if storage.usableSpace(storage.work) < need { throw BackupError("backup_engine_not_enough_free_storage", code: .noSpace) }
    }
    /// The digest (size, SHA-256) a staged recording's journal would have once written for `target`, written nowhere
    /// (#1042 r1 F03), from the kept original when the stage has one, as a rewrite would be; a charge's is its plain
    /// text's (chargeDigest's). A ride's is worked out once a file and scooter and kept on the stage.
    static func mappedDigest(_ prepared: BackupPrepared, _ recording: BackupRecording, _ journal: URL, _ charge: Bool, _ target: String) throws -> (Int64, [UInt8]) {
        let kept = try BackupFiles.contained(prepared.directory.appendingPathComponent(ORIGINALS), recording.path)
        let source = BackupFiles.isFile(kept) ? kept : journal
        if charge {
            guard let plain = ChargeLibrary.reassignJournal(try Data(contentsOf: source), profile: target) else { throw BackupError("backup_engine_backup_contains_unreadable_ride") }
            let hash = Backup.platform.sha256()
            plain.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Void in hash.update(bytes) }
            return (Int64(plain.count), hash.finish())
        }
        // The file as it is now (its identity, size and date) and the scooter: a journal written since is worked out again.
        let key = target + "|" + (try Durable.identity(source)) + "|" + String(size(source)) + "|" + String(lastModifiedMs(source))
        if let known = prepared.mapped.get(source.path, key) { return known }
        let digest = try RideArchive.reassignedDigest(source, target)
        prepared.mapped.put(source.path, key, digest)
        return digest
    }
    /// Where a stage keeps the journals a merge review re-associated, as the backup held them (Android's ORIGINALS):
    /// beside its data/, never installed, removed with the stage. A ride's own journal is kept only when writing it back
    /// can't give it; otherwise an empty `<name>.written` says the stage's journal is such a rewrite (rewrite()).
    static let ORIGINALS = "originals"
    static let WRITTEN = ".written"
    /// One staged ride's journal written for `target` (see match()), never a second copy where one will do (#1042 r1 F03):
    /// - from its kept original, when the stage has one;
    /// - in place, when the stage's journal is a review's rewrite (`.written`): writing back for its own scooter gives
    ///   the backup's bytes again, so that's what it holds then;
    /// - otherwise (the backup's own journal) it moves aside as the kept original while the new one is written, and
    ///   once writing that back would give its bytes (reassignJournal's reversibleTo: any journal Volt wrote), `.written`
    ///   is left in its place and the copy goes. If the write fails, the journal goes back.
    static func rewrite(_ prepared: BackupPrepared, _ recording: BackupRecording, _ journal: URL, _ target: String) throws {
        let kept = try BackupFiles.contained(prepared.directory.appendingPathComponent(ORIGINALS), recording.path)
        let written = URL(fileURLWithPath: kept.path + WRITTEN)
        if BackupFiles.isFile(kept) { try RideArchive.reassignJournal(from: kept, into: journal, target); return }
        if BackupFiles.isFile(written) {
            try RideArchive.reassignJournal(journal, target)
            if target == recording.profile { try? FileManager.default.removeItem(at: written) }
            return
        }
        // Only a serial caller gets here without the folder (match() makes them first).
        if !BackupTransaction.isDirectory(kept.deletingLastPathComponent()) { try BackupFiles.mkdir(kept.deletingLastPathComponent()) }
        try Durable.replace(journal, kept)
        let reversible: Bool
        do { reversible = try RideArchive.reassignJournal(from: kept, into: journal, target, reversibleTo: recording.profile) }
        catch { try? Durable.replace(kept, journal); throw error }
        // The mark first: without it, the copy stays.
        if reversible && FileManager.default.createFile(atPath: written.path, contents: nil) { try? FileManager.default.removeItem(at: kept) }
    }
    /// Keeps a staged journal as the backup held it (bytes and date), once, before a review re-associates it in place.
    static func keepOriginal(_ prepared: BackupPrepared, _ path: String) throws {
        let kept = try BackupFiles.contained(prepared.directory.appendingPathComponent(ORIGINALS), path)
        if FileManager.default.fileExists(atPath: kept.path) { return }
        let journal = try BackupFiles.contained(prepared.data, "files/" + path), partial = URL(fileURLWithPath: kept.path + ".partial")
        do {
            try Durable.copyFile(journal, partial, limit: BackupContainer.MAX_FILE_BYTES)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(lastModifiedMs(journal)) / 1000)], ofItemAtPath: partial.path)
            try Durable.replace(partial, kept)
        } catch {
            // A copy cut short (no space) goes at once: left in the stage, it would hold that space until the stage goes.
            try? BackupFiles.deleteTree(partial)
            throw error
        }
    }
    /// Puts one kept journal back in the stage; false when none was kept.
    static func restoreOriginal(_ prepared: BackupPrepared, _ path: String) throws -> Bool {
        let kept = try BackupFiles.contained(prepared.directory.appendingPathComponent(ORIGINALS), path)
        guard BackupFiles.isFile(kept) else { return false }
        try Durable.replace(kept, try BackupFiles.contained(prepared.data, "files/" + path))
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: kept.path + WRITTEN))
        return true
    }
    /// Every staged journal back as the backup held it, so the stage holds the backup's files as they were: each ride a
    /// review wrote without keeping its journal (`.written`) written back for its own scooter, which gives its bytes, side
    /// by side, under Matching's words (its space checked first); then every kept journal moved back.
    static func restoreOriginals(_ storage: BackupRestoreStorage, _ prepared: BackupPrepared) throws {
        let originals = prepared.directory.appendingPathComponent(ORIGINALS)
        guard FileManager.default.fileExists(atPath: originals.path) else { return }
        var back: [BackupRecording] = []
        for ride in prepared.rides where ride.readable {
            let kept = try BackupFiles.contained(originals, ride.path)
            if BackupFiles.isFile(URL(fileURLWithPath: kept.path + WRITTEN)) && !BackupFiles.isFile(kept) { back.append(ride) }
        }
        if !back.isEmpty {
            var sizes: [Int64] = []
            for ride in back { sizes.append(max(0, size(try BackupFiles.contained(prepared.data, "files/" + ride.path)))) }
            try checkRoom(storage, rides: sizes, charges: 0)
            let progress = storage.progress
            if !progress.planned { progress.plan([.matching], [RestoreProgress.cost(.matching, sizes.reduce(0, +))]) }
            progress.step(.matching, Int64(back.count), .items)
            try RestoreWorkers.with { workers in
                for ride in back {
                    workers.run {
                        let journal = try BackupFiles.contained(prepared.data, "files/" + ride.path)
                        if try current(journal, false) != ride.profile { try RideArchive.reassignJournal(journal, ride.profile) }
                        progress.add(1)
                    }
                }
            }
        }
        for folder in ["rides", "charge-recordings"] {
            for name in BackupFiles.sortedNames(originals.appendingPathComponent(folder))
            where !name.hasSuffix(".partial") && !name.hasSuffix(".mapping") && !name.hasSuffix(WRITTEN) {
                _ = try restoreOriginal(prepared, folder + "/" + name)
            }
        }
        try BackupFiles.deleteTree(originals)
    }
    static func current(_ journal: URL, _ charge: Bool) throws -> String {
        if charge {
            guard let data = try? Data(contentsOf: journal), let j = ChargeLibrary.inspectJournal(data) else { throw BackupError("backup_engine_backup_contains_unreadable_ride") }
            return j.profile
        }
        if let start = rideStart(journal) { return start.scooterId }
        // A START past the journal's first records (all rideStart reads): the whole journal read as staging read it, so
        // whatever staging accepted the review accepts, and it is written again only if it names another scooter
        // (Android #1040, #1038 F04). Unreadable only when that read fails too.
        guard let summary = try? RideArchive.inspectStaged(journal) else { throw BackupError("backup_engine_backup_contains_unreadable_ride") }
        return summary.scooterId
    }
    static func rideStart(_ file: URL) -> RideJournal.Start? {
        guard let head = try? ByteSource(file: file).readUpTo(4 * 64 * 1024) else { return nil }
        return RideJournal.start(String(decoding: head, as: UTF8.self))
    }
    /// ChargeSessionStore.digest: the SHA-256 of a journal's plain text (a compressed one inflated).
    static func chargeDigest(_ file: URL) throws -> [UInt8] {
        let data = try Data(contentsOf: file)
        let plain: Data
        if ChargeGzip.compressed(data) {
            guard let opened = ChargeGzip.open(data) else { throw BackupError("backup_engine_saved_recordings_cannot_read") }
            plain = opened
        } else { plain = data }
        let hash = Backup.platform.sha256()
        plain.withUnsafeBytes { hash.update($0) }
        return hash.finish()
    }
    /// ChargeSessionStore.reassignJournal on a staged (private, plain) copy. As Java: the new file is written and flushed,
    /// then given the journal's modification time (whole milliseconds, File.lastModified's), then renamed over it. The
    /// charge store orders sessions by that date (staging set it to the charge's start), so a re-associated charge
    /// keeps its place.
    static func reassignCharge(_ journal: URL, _ profile: String) throws {
        guard let rewritten = ChargeLibrary.reassignJournal(try Data(contentsOf: journal), profile: profile) else {
            throw BackupError("backup_engine_backup_contains_unreadable_ride")
        }
        let modified = lastModifiedMs(journal)
        let temporary = URL(fileURLWithPath: journal.path + ".mapping")
        var bytes = [UInt8](rewritten)
        do {
            try Durable.writeFile(temporary, &bytes)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(modified) / 1000)], ofItemAtPath: temporary.path)
            try Durable.replace(temporary, journal)
        } catch { try? FileManager.default.removeItem(at: temporary); throw error }
    }
    /// File.lastModified: whole milliseconds, 0 when unknown.
    static func lastModifiedMs(_ url: URL) -> Int64 {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return 0 }
        return Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    /// Replace everything: backup values for every assigned and unassigned key, this phone's excluded keys kept; a
    /// finished setup drops wizard progress and dashboard undo is dropped.
    static func replacement(_ live: BackupPrefs, _ backup: BackupPrefs) -> BackupPrefs {
        var result = BackupPrefs()
        for name in BackupPreferences.namespaces {
            var values = OrderedMap<BackupValue>()
            for (key, value) in live[name]?.entries ?? [] {
                if let rule = PrefsRegistry.rule(name, key), rule.category == nil, rule.key != "dashboard_restore_undo_v1_" { values.put(key, value) }
            }
            for (key, value) in backup[name]?.entries ?? [] {
                let rule = PrefsRegistry.rule(name, key)
                if rule == nil || rule!.category != nil { values.put(key, value) }
            }
            result.put(name, values)
        }
        if result["onboarding"]!["onboarding_done"] == .boolean(true) {
            var onboarding = result["onboarding"]!
            onboarding.removeAll { $0 != "onboarding_done" }
            result.put("onboarding", onboarding)
        }
        return result
    }
    /// Every backup scooter referenced by the given categories, in a stable order.
    static func referencedOrdered(_ prepared: BackupPrepared, _ categories: Set<String>) -> [String] {
        var result: [String] = []
        func add(_ id: String) { if !result.contains(id) { result.append(id) } }
        if categories.contains("scooters") { prepared.profiles.forEach { add($0.id) } }
        for category in ["dashboards", "scooter-preferences"] where categories.contains(category) { perProfile(prepared.preferences, category).forEach(add) }
        if categories.contains("rides") { prepared.rides.filter(\.readable).forEach { add($0.profile) } }
        if categories.contains("charges") { prepared.charges.filter(\.readable).forEach { add($0.profile) } }
        if categories.contains("history") { prepared.history.forEach(add) }
        return result
    }
    static func referenced(_ prepared: BackupPrepared, _ categories: Set<String>) -> Set<String> { Set(referencedOrdered(prepared, categories)) }

    // MARK: - Helpers

    static func checkStage(_ storage: BackupStorage, _ prepared: BackupPrepared?) throws {
        guard let prepared, !prepared.consumed, BackupFiles.isStage(storage, prepared.directory), BackupTransaction.isDirectory(prepared.data) else {
            throw BackupError("backup_engine_choose_backup_again")
        }
    }
    static func profiles(_ prefs: BackupPrefs) throws -> [BackupProfile] {
        // A held list (one the restore rule, model evidence included, refuses) is refused with the engine's message, as
        // before 2.0.8 (Android's refuseHeld): set aside first, or read through Back up's view.
        if case let .string(items)? = prefs["profiles"]?["items"], !KeyBackups.clean(items) { throw BackupError("backup_engine_saved_scooters_phone_cant_read") }
        do { return try BackupProfiles.parse(prefs["profiles"]?["items"]) } catch { throw BackupError("backup_engine_saved_scooters_phone_cant_read") }
    }
    /// Every namespace present, values copied.
    static func copy(_ prefs: BackupPrefs) -> BackupPrefs {
        var result = BackupPrefs()
        for name in BackupPreferences.namespaces { result.put(name, prefs[name] ?? OrderedMap()) }
        return result
    }
    static func label(_ category: String, language: String = "en") -> String {
        guard let c = PrefCategory(rawValue: category) else { return category }
        let key: String
        switch c {
        case .scooters: key = "backup_engine_category_scooters"
        case .dashboards: key = "backup_engine_category_dashboards"
        case .preferences: key = "backup_engine_category_preferences"
        case .rides: key = "backup_engine_category_rides"
        case .charges: key = "backup_engine_category_charges"
        case .history: key = "backup_engine_category_history"
        case .scooterPreferences: key = "backup_engine_category_scooter_preferences"
        }
        return TextCatalog.render(key, language: language)
    }
    /// Replace everything's line per category ("Rides: 3 rides"): English in Java (BackupArchive.plan, its l10n baseline),
    /// ios_backup_plan_count_* on the iPhone.
    private static func count(_ category: String, _ items: Int) -> BackupLine {
        let noun: String
        if ["scooters", "dashboards", "scooter-preferences", "history"].contains(category) { noun = "scooters" }
        else if category == "preferences" { noun = "settings" }
        else { noun = category == "rides" ? "rides" : "charges" }
        return BackupLine("ios_backup_plan_count_" + noun, quantity: items, [.category(category), .value(.number(Int64(items)))])
    }
    /// A review line from the catalog (M's Msg), rendered when read.
    static func en(_ key: String, _ args: TextArgument...) -> BackupLine { BackupLine(key, args.map { .value($0.textArg) }) }
    static func enPlural(_ key: String, _ quantity: Int, _ args: TextArgument...) -> BackupLine {
        BackupLine(key, quantity: quantity, args.map { .value($0.textArg) })
    }
}

extension JavaText {
    /// String.equalsIgnoreCase (the same length, each character equal up to case).
    static func equalsIgnoreCase(_ a: String, _ b: String) -> Bool {
        a.utf16.count == b.utf16.count && (a == b || a.uppercased() == b.uppercased() || a.lowercased() == b.lowercased())
    }
    static func upper(_ s: String) -> String { s.uppercased() }
    static func lower(_ s: String) -> String { s.lowercased() }
}

/// BackupSelectAll: what the Back up and Restore pages' Select all box shows. Checked when every enabled category box is
/// checked; while a backup is being made (frozen) it keeps what it shows.
public enum BackupSelectAll {
    public static func checked(shown: Bool, frozen: Bool, enabled: [Bool], checked: [Bool]) -> Bool {
        if frozen { return shown }
        for i in enabled.indices where enabled[i] && !checked[i] { return false }
        return true
    }
}

/// One line of a restore's review (BackupArchive.Plan.messages' entries): a catalog message (Msg) rendered when read, in
/// English for the plan's comparison and logs (Msg.english) or in the shown language for the screen (Msg.render); or
/// text not in the catalog yet, the same in every language (Java's plain CharSequence lines).
public struct BackupLine: Equatable, Sendable {
    public enum Arg: Equatable, Sendable {
        case value(TextArg)
        /// A category's name (BackupRegistry.labelMsg), in the line's language.
        case category(String)
        /// Scooter names joined with ", ", as Java joins them. nil is a backup scooter without a saved name, which Java
        /// calls "Saved scooter" in English (BackupArchive keeps that as the source's name too): the iPhone words both as
        /// ios_backup_saved_scooter in the line's language.
        case names([String?])
    }
    let key: String?
    let quantity: Int64?
    let args: [Arg]
    let verbatim: String
    init(_ key: String, quantity: Int? = nil, _ args: [Arg]) {
        self.key = key; self.quantity = quantity.map(Int64.init); self.args = args; verbatim = ""
    }
    private init(verbatim: String) { key = nil; quantity = nil; args = []; self.verbatim = verbatim }
    public static func text(_ text: String) -> BackupLine { BackupLine(verbatim: text) }

    /// Msg.english: the text in English whatever the shown language.
    public var english: String { render("en") }
    /// Msg.render: the text in the shown language.
    public var shown: String { render(TextCatalog.language) }
    func render(_ language: String) -> String {
        guard let key else { return verbatim }
        let values: [TextArg] = args.map {
            switch $0 {
            case .value(let v): return v
            case .category(let c): return .text(BackupArchive.label(c, language: language))
            case .names(let names):
                let english = TextCatalog.render("ios_backup_saved_scooter", language: "en")
                let unnamed = TextCatalog.render("ios_backup_saved_scooter", language: language)
                return .text(names.map { name in name.map { $0 == english ? unnamed : $0 } ?? unnamed }.joined(separator: ", "))
            }
        }
        return TextCatalog.render(key, language: language, quantity: quantity, args: values)
    }
}
