// Saved scooters Volt can't read: hold, then set aside (Android's ScooterProfiles read, held, setAside and
// unreadableTexts, design A of work/volt-2-0-8/A6-DESIGN.md, Android #993).
//
// The rule: the saved list is written only while the stored list is clean. Clean means every entry decodes as a
// SavedScooter, no two share an ID, and the whole is one complete JSON list (missing, blank and [] are clean). A list
// that isn't clean is held: every entry that decodes is read (the first of each ID) and works, changes last this session
// only, and nothing is added to it or taken from it until the rider sets the rest aside. Set aside moves every entry it
// can't keep, byte for byte, into the set-aside text (a JSON list of strings, Android's profiles.unreadable), which the
// iPhone keeps in the Keychain beside the owner keys: the text Android sets aside may hold owner keys (#993 r1 F02).
// The owner keys of entries set aside stay in the Keychain, never deleted, under the IDs the set-aside text still names.

import Foundation

public enum SavedScooterList {
    /// The Keychain account of the set-aside text (Android's profiles.unreadable).
    public static let UNREADABLE_ACCOUNT = "volt.profiles.unreadable"
    /// Deeper than this an entry isn't given to the decoder: it is read as damage (Android's MAX_READ_DEPTH).
    public static let MAX_READ_DEPTH = 64

    /// What a stored list reads as: the scooters read (first of each ID), each one's position among the list's entries,
    /// the entries' exact bytes (nil when the text isn't one complete list), and whether the list is held.
    public struct Stored: Equatable {
        public let scooters: [SavedScooter]
        public let positions: [Int]
        public let entries: [[UInt8]]?
        public let held: Bool
    }

    /// Every entry that decodes, entry by entry, past any that doesn't; a second entry with an ID already read isn't
    /// read. Never throws, and never hands a deeply nested entry to the decoder.
    public static func read(_ data: Data?) -> Stored {
        let bytes: [UInt8] = data.map { [UInt8]($0) } ?? []
        if bytes.allSatisfy(isSpace) { return Stored(scooters: [], positions: [], entries: [], held: false) }
        guard let entries = split(bytes) else { return Stored(scooters: [], positions: [], entries: nil, held: true) }
        var scooters: [SavedScooter] = [], positions: [Int] = [], ids = Set<UUID>()
        var held = false
        for (i, entry) in entries.enumerated() {
            guard let s = decode(entry) else { held = true; continue }
            guard ids.insert(s.id).inserted else { held = true; continue }
            scooters.append(s)
            positions.append(i)
        }
        return Stored(scooters: scooters, positions: positions, entries: entries, held: held)
    }

    /// One entry as a SavedScooter, or nil (not an object Volt can read, or nested past MAX_READ_DEPTH).
    static func decode(_ entry: [UInt8]) -> SavedScooter? {
        guard depth(entry) <= MAX_READ_DEPTH else { return nil }
        return try? JSONDecoder().decode(SavedScooter.self, from: Data(entry))
    }

    /// The deepest nesting of [ and { outside quoted text, without recursion.
    static func depth(_ bytes: [UInt8]) -> Int {
        var depth = 0, deepest = 0, quoted = false, escaped = false
        for b in bytes {
            if quoted {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { quoted = false }
                continue
            }
            if b == 0x22 { quoted = true } else if b == 0x5B || b == 0x7B { depth += 1; deepest = max(deepest, depth) }
            else if b == 0x5D || b == 0x7D { depth = max(0, depth - 1) }
        }
        return deepest
    }

    /// The top-level entries of one complete JSON list, each exactly as stored (white space around it trimmed), or nil
    /// when the text isn't one: no list, an empty entry, a list never closed, or anything after it. Non-recursive.
    static func split(_ bytes: [UInt8]) -> [[UInt8]]? {
        var i = 0
        while i < bytes.count && isSpace(bytes[i]) { i += 1 }
        guard i < bytes.count, bytes[i] == 0x5B else { return nil }
        i += 1
        var entries: [[UInt8]] = []
        var start = i, depth = 0, quoted = false, escaped = false
        while i < bytes.count {
            let b = bytes[i]
            if quoted {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { quoted = false }
                i += 1; continue
            }
            if b == 0x22 { quoted = true }
            else if b == 0x5B || b == 0x7B { depth += 1 }
            else if (b == 0x5D || b == 0x7D) && depth > 0 { depth -= 1 }
            else if depth == 0 && (b == 0x2C || b == 0x5D) {
                let entry = trimmed(bytes[start..<i])
                if b == 0x5D && entry.isEmpty && entries.isEmpty {
                    // [] (an empty list)
                } else if entry.isEmpty { return nil } else { entries.append(entry) }
                start = i + 1
                if b == 0x5D { return bytes[(i + 1)...].allSatisfy(isSpace) ? entries : nil }
            } else if depth == 0 && b == 0x7D { return nil }
            i += 1
        }
        return nil
    }

    private static func isSpace(_ b: UInt8) -> Bool { b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D }
    private static func trimmed(_ slice: ArraySlice<UInt8>) -> [UInt8] {
        var s = slice
        while let f = s.first, isSpace(f) { s = s.dropFirst() }
        while let l = s.last, isSpace(l) { s = s.dropLast() }
        return Array(s)
    }

    /// Text for stored bytes: UTF-8 when they are (always, for a list Volt wrote), else ISO Latin-1, one character per
    /// byte, so every byte still comes back exactly.
    static func text(_ bytes: [UInt8]) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? String(decoding: bytes, as: UTF8.self)
    }

    /// The fields this app writes for a scooter: an entry with any other is kept aside byte for byte too, beside the
    /// copy Volt writes (which drops what it doesn't know).
    static let FIELDS: Set<String> = ["id", "name", "peripheralID", "hardwareAddress", "advertisedPid", "serial", "ownerModel"]

    /// Set aside (Android's ScooterProfiles.setAside): from the stored list and the texts set aside before, the list Volt
    /// writes and the texts set aside after. Pure; a clean list gives nil (nothing to do). items is Volt's own writing of
    /// every scooter read. aside is the earlier texts plus, byte for byte, every entry not read and every read entry
    /// with fields Volt doesn't know; when the text isn't one complete list, the whole stored text as one string. No
    /// byte is lost: each is in items or, as stored, in aside. The texts a stop between the two writes already set aside
    /// (the last ones, in order) aren't added twice.
    public static func setAside(_ data: Data?, earlier: [String]) -> (items: Data, aside: [String])? {
        let stored = read(data)
        guard stored.held else { return nil }
        var moved: [String] = []
        if let entries = stored.entries {
            let kept = Set(stored.positions)
            for (i, entry) in entries.enumerated() {
                if !kept.contains(i) || !knownFields(entry) { moved.append(text(entry)) }
            }
        } else {
            moved.append(text(data.map { [UInt8]($0) } ?? []))
        }
        guard let items = try? JSONEncoder().encode(stored.scooters) else { return nil }
        return (items, joined(earlier, moved))
    }

    /// The earlier texts plus the moved ones, unless the earlier ones already end with exactly those (a Set aside the
    /// list's write didn't follow, done again).
    static func joined(_ earlier: [String], _ moved: [String]) -> [String] {
        if !moved.isEmpty && earlier.count >= moved.count && Array(earlier.suffix(moved.count)) == moved { return earlier }
        return earlier + moved
    }

    private static func knownFields(_ entry: [UInt8]) -> Bool {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(entry))) as? [String: Any] else { return false }
        return Set(o.keys).isSubset(of: FIELDS)
    }

    /// The texts set aside (Android's unreadableTexts): a JSON list of strings, or (damaged, or another shape) the whole
    /// text as one; none for missing or blank.
    public static func texts(_ unreadable: String?) -> [String] {
        guard let unreadable, !unreadable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        if let parsed = try? BackupJson.parse(unreadable, 2), case let .array(items) = parsed {
            var result: [String] = []
            for item in items { guard case let .string(s) = item else { return [unreadable] }; result.append(s) }
            return result
        }
        return [unreadable]
    }

    /// The texts as one strict JSON list of strings (Android's unreadableText).
    public static func text(_ texts: [String]) -> String {
        "[" + texts.map(BackupJson.quote).joined(separator: ",") + "]"
    }

    /// The set-aside text the Keychain holds, as stored (nil for none). Throws when the Keychain can't be read.
    public static func stored(_ secrets: SecretBackend) throws -> String? {
        try secrets.read(account: UNREADABLE_ACCOUNT).map { String(decoding: $0, as: UTF8.self) }
    }

    /// The set-aside text a backup made now holds (Android's BackupArchive.backupView): the stored text, plus while the
    /// list is held what Set aside would move there, exactly as Set aside will store it; nil when there is none.
    public static func backupView(_ data: Data?, stored: String?) -> String? {
        let earlier = texts(stored)
        if let result = setAside(data, earlier: earlier), result.aside != earlier { return text(result.aside) }
        return earlier.isEmpty ? nil : stored
    }
}
