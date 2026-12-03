// "Write down your owner key": MadeKeyPrompt.java. A key Volt made exists only on this phone (and in backup files), so
// once the scooter accepted it, setup shows it one time, big, a byte at a time. Done waits WAIT_SECONDS unless a backup
// holding the key was saved (KeyBackups). The "shown" record (setup's "made_key_shown") is written only when the rider
// dismisses the popup, so a process death before that shows it again. Times are parameters; nothing reads a clock.
// Nothing here throws, and nothing puts the key in a message. Parity: ios/Parity/setup-v1.json ("madeKeyPrompt").

public enum MadeKeyPrompt {
    /// Setup's preference holding the profile ID whose made key the rider has seen (written on dismissal only).
    public static let SHOWN = "made_key_shown"
    /// How long Done stays disabled, unless a backup holding the key is saved first.
    public static let WAIT_SECONDS = 10

    /// Whether setup's last page shows the popup: the profile holds the key this setup made, the scooter accepted it
    /// (a saved scooter address), and the rider hasn't dismissed it for this profile yet.
    public static func due(madeHere: Bool, profileId: String?, identity: String?, savedMac: String?, shownFor: String?) -> Bool {
        guard madeHere, let profileId, !profileId.isEmpty, bytes(identity) != nil else { return false }
        guard let savedMac, !savedMac.isEmpty else { return false }
        return profileId != shownFor
    }

    /// What Go to Home (and Back) on setup's last page does.
    public enum Home: Int, CaseIterable, Sendable {
        case now = 0, wait = 1, afterPrompt = 2, owed = 3
    }

    /// How long Go to Home waits for the profile before finishing setup without it.
    public static let HOME_WAIT_MS: Int64 = 4000

    /// Whether a made key's popup may still be owed before its profile can be read.
    public static func mayBeOwed(newKeyRoute: Bool, generatedId: String?, shownFor: String?, dismissedHere: Bool) -> Bool {
        guard newKeyRoute, !dismissedHere, let generatedId, !generatedId.isEmpty else { return false }
        return generatedId != shownFor
    }

    /// Go to Home (and Back) on setup's last page: the popup first when due; before the profile loads, a popup that may
    /// be owed makes it wait up to HOME_WAIT_MS (monotonic), then Home owes it (OWED). Never a wait with nothing owed.
    public static func home(profileLoaded: Bool, due: Bool, mayBeOwed: Bool, waitedMs: Int64) -> Home {
        if profileLoaded { return due ? .afterPrompt : .now }
        if !mayBeOwed { return .now }
        return max(0, waitedMs) < HOME_WAIT_MS ? .wait : .owed
    }

    /// app_settings, outside setup's preferences: the profile whose popup setup still owed when Go to Home stopped
    /// waiting. This phone's state only, never in a backup (BackupRegistry excludes it).
    public static let OWED = "made_key_owed"

    /// Whether Home shows the popup setup left it.
    public static func dueOnHome(owedFor: String?, profileId: String?, madeKey: Bool, identity: String?, savedMac: String?) -> Bool {
        guard let owedFor, owedFor == profileId else { return false }
        return due(madeHere: madeKey, profileId: profileId, identity: identity, savedMac: savedMac, shownFor: nil)
    }

    /// Whether OWED can go unshown: its profile is gone or holds no key Volt made.
    public static func owedStale(profileExists: Bool, madeKey: Bool) -> Bool { !profileExists || !madeKey }

    /// Whole seconds Done still waits after `elapsedMs` on screen: WAIT_SECONDS down to 0.
    public static func secondsLeft(elapsedMs: Int64) -> Int {
        let left = Int64(WAIT_SECONDS) * 1000 - max(0, elapsedMs)
        return left <= 0 ? 0 : Int((left + 999) / 1000)
    }

    /// Done (and Back) work once the wait is over, or at once after a backup holding the key was saved.
    public static func doneEnabled(elapsedMs: Int64, backupSaved: Bool) -> Bool {
        backupSaved || secondsLeft(elapsedMs: elapsedMs) == 0
    }

    /// The key on one row, upper-case, a space between bytes; "" if it isn't a key.
    public static func oneRow(_ identity: String?) -> String {
        guard let b = bytes(identity) else { return "" }
        return b.map(hex2).joined(separator: " ")
    }

    /// The key on two rows of three bytes; never broken inside a byte. Java's %n is the platform's line separator:
    /// "\n" on Android.
    public static func twoRows(_ identity: String?) -> String {
        guard let b = bytes(identity) else { return "" }
        return b[0..<3].map(hex2).joined(separator: " ") + "\n" + b[3..<6].map(hex2).joined(separator: " ")
    }

    /// One of the two rows, to measure the widest line.
    public static func firstRow(_ identity: String?) -> String {
        guard let b = bytes(identity) else { return "" }
        return b[0..<3].map(hex2).joined(separator: " ")
    }

    /// What VoiceOver reads: each digit on its own, a pause between bytes ("8 8, 6 B, …"); "" if it isn't a key.
    public static func spoken(_ identity: String?) -> String {
        guard let b = bytes(identity) else { return "" }
        let digits = Array("0123456789ABCDEF")
        return b.map { String(digits[$0 >> 4]) + " " + String(digits[$0 & 15]) }.joined(separator: ", ")
    }

    private static func hex2(_ b: Int) -> String {
        let digits = Array("0123456789ABCDEF")
        return String(digits[b >> 4]) + String(digits[b & 15])
    }

    /// The six bytes of a 12-hex-digit key (ASCII digits only), or nil: never an error holding the key.
    static func bytes(_ identity: String?) -> [Int]? {
        guard let identity else { return nil }
        let u = Array(identity.utf16)
        guard u.count == 12 else { return nil }
        var result = [Int](repeating: 0, count: 6)
        for i in 0..<12 {
            guard JavaChars.isHex(u[i]) else { return nil }
            result[i / 2] = result[i / 2] << 4 | JavaChars.hexValue(u[i])
        }
        return result
    }
}
