// Setup's "Best ways for you" (2.0.8, docket item 7, the owner's variant A): SetupWays.java. Which setup routes suit the
// rider, best first, from the answers given one page at a time: already has a key or a backup; keeps using the NAVEE
// app with this scooter; and (Android only) what they have. Every route the build offers is listed, the ones that don't
// fit under "Other ways" with a short line saying what they need, so no rider is filtered into a dead end.
//
// Owner-key safety, the reason for the order: "Make a new owner key" ranks first only after both "No, this is my first
// time" and a clear "No, Volt only", and never after a scooter refused a key this setup made. Ranking changes no key,
// profile or record: it only says which route is chosen when the ways page opens.
//
// GITHUB and PLAY are Android's builds, ported exactly (parity: ios/Parity/setup-v1.json, "setupWays"). IPHONE is the
// iPhone's own build (IOS-ANDROID-DIFFERENCES.md): Android's three copy routes (Chrome and USB, Shizuku, the computer
// capture) read the key off an Android phone, which an iPhone can't, so the iPhone's copy route is the account number
// (the NAVEE app's own key, made on this iPhone), the QR code joins the routes for a key the rider has (the owner's
// mockup), and no route needs a computer or a cable, so the checklist question isn't asked. The same safety rules hold.

public enum SetupWays {
    /// Which Volt build asks. Android has one build today (GitHub); Play would hide Shizuku and the computer helper.
    public enum Build: String, CaseIterable, Sendable { case GITHUB, PLAY, IPHONE }

    /// "Already have a key or a backup?"
    public static let HAVE_YES = "yes", HAVE_NO = "no"
    /// "Keep using the NAVEE app with this scooter?": Yes, keep it; No, Volt only; Not sure? Keep it for now.
    public static let NAVEE_KEEP = "keep", NAVEE_VOLT_ONLY = "volt_only", NAVEE_NOT_SURE = "not_sure"

    /// Setup's route words (Android's KEY_PATH values; SetupFlow.Path's raw values on the iPhone).
    public static let WEBADB = "webadb", SHIZUKU = "shizuku", CAPTURE = "capture", NEW_KEY = "new_key"
    public static let RESTORE = "restore", FILE = "backup", TYPED = "identity", ACCOUNT = "account"
    /// iPhone only: a key shown as a QR code, read with the camera.
    public static let QR = "qr"
    /// Every route, in the order Other ways lists them: the copy routes, a new key, then the ones for a key the rider has.
    public static let ORDER = [WEBADB, SHIZUKU, CAPTURE, NEW_KEY, RESTORE, FILE, TYPED, ACCOUNT]
    /// The routes that copy the key the NAVEE app already uses, so it keeps working.
    public static let COPIES = [WEBADB, SHIZUKU, CAPTURE]
    /// The routes for a key, a file or a backup the rider already has.
    public static let HAVE = [RESTORE, FILE, TYPED, ACCOUNT]
    /// The iPhone's: its copy route (the account number), then a new key, then the routes for a key the rider has, the
    /// QR code after Restore as in the owner's mockup, and the account number last as on Android.
    public static let IPHONE_COPIES = [ACCOUNT]
    public static let IPHONE_HAVE = [RESTORE, QR, FILE, TYPED, ACCOUNT]
    public static let IPHONE_ORDER = [ACCOUNT, NEW_KEY, RESTORE, QR, FILE, TYPED]

    /// The line under a route's name.
    public enum Detail: String, Sendable {
        /// The route's own line (what it brings, what it takes).
        case USUAL
        /// "Needs a computer and a USB cable": the rider didn't tick both.
        case NEEDS_COMPUTER_CABLE
        /// "Needs Android 11 or newer": Shizuku on an older phone; the card is dimmed and explains itself.
        case NEEDS_ANDROID_11
        /// "Only if you stop using the NAVEE app": a new key, for a rider who keeps the NAVEE app (or isn't sure).
        case ONLY_WITHOUT_NAVEE
        /// "Keeps the NAVEE app working": a copy route, for a rider who said Volt only.
        case KEEPS_NAVEE
        /// iPhone only: the account number as the copy route, read on this iPhone with a capture app.
        case ON_THIS_IPHONE
    }

    /// One route on the ways page.
    public struct Way: Equatable, Sendable {
        public let route: String
        public let detail: Detail
        public init(_ route: String, _ detail: Detail) { self.route = route; self.detail = detail }
        /// False only for a route this phone can't take (Shizuku below Android 11): its card is dimmed and says why.
        public var available: Bool { detail != .NEEDS_ANDROID_11 }
    }

    /// The ways page: best first (the first one starts chosen), then every other route the build offers.
    public struct Ranking: Equatable, Sendable {
        public let best: [Way]
        public let other: [Way]
        /// The warning card above a new key: remove the scooter from the NAVEE app first. Only after "No, Volt only".
        public let removeFromNaveeFirst: Bool
        /// The route chosen when the page opens.
        public var first: String { best[0].route }
        /// Every route listed, best first.
        public var routes: [String] { best.map(\.route) + other.map(\.route) }
    }

    /// The routes a build offers, in Other ways' order. Play can't run Shizuku or the computer helper; the iPhone has its own.
    public static func offered(_ build: Build) -> [String] {
        switch build {
        case .GITHUB: return ORDER
        case .PLAY: return ORDER.filter { $0 != SHIZUKU && $0 != CAPTURE }
        case .IPHONE: return IPHONE_ORDER
        }
    }

    /// The ways for these answers. `have` is HAVE_YES, HAVE_NO or nil (not answered); `navee` NAVEE_KEEP,
    /// NAVEE_VOLT_ONLY, NAVEE_NOT_SURE or nil; `computer` and `cable` the checklist's ticks; `android11` whether this
    /// phone can run Shizuku; `newKeyRefused` whether a scooter refused a key this setup made (it has an owner). Any other
    /// text reads as no answer. A new key ranks first only after HAVE_NO and NAVEE_VOLT_ONLY, and never after a refusal.
    public static func rank(_ build: Build, have: String?, navee: String?, computer: Bool, cable: Bool, android11: Bool,
                            newKeyRefused: Bool = false) -> Ranking {
        let offered = offered(build)
        let hasKey = have == HAVE_YES
        let voltOnly = have == HAVE_NO && navee == NAVEE_VOLT_ONLY && !newKeyRefused
        let kit = computer && cable
        var best: [Way] = []
        if build == .IPHONE {
            if hasKey { best = IPHONE_HAVE.map { Way($0, .USUAL) } }
            else if voltOnly { best = [Way(NEW_KEY, .USUAL)] }
            else { best = IPHONE_COPIES.map { Way($0, .ON_THIS_IPHONE) } }
        } else if hasKey {
            best = HAVE.map { Way($0, .USUAL) }
        } else if voltOnly {
            best = [Way(NEW_KEY, .USUAL)]
        } else {
            // Keeping the NAVEE app, not sure, or no answer: the routes that copy its key, those this rider can take first.
            for r in COPIES where offered.contains(r) {
                let fits = r == SHIZUKU ? android11 : kit
                if fits { best.append(Way(r, .USUAL)) }
            }
            if build == .PLAY { best.append(Way(TYPED, .USUAL)) }
            // Nothing this phone and kit can do: the copy routes still lead, saying what they need. Never a new key.
            if best.isEmpty {
                for r in COPIES where offered.contains(r) && r != SHIZUKU { best.append(Way(r, .NEEDS_COMPUTER_CABLE)) }
            }
        }
        let listed = Set(best.map(\.route))
        var other: [Way] = []
        for r in offered where !listed.contains(r) {
            other.append(Way(r, otherDetail(build, r, hasKey: hasKey, voltOnly: voltOnly, kit: kit, android11: android11,
                                            newKeyRefused: newKeyRefused)))
        }
        return Ranking(best: best, other: other, removeFromNaveeFirst: voltOnly)
    }

    private static func otherDetail(_ build: Build, _ route: String, hasKey: Bool, voltOnly: Bool, kit: Bool, android11: Bool,
                                    newKeyRefused: Bool) -> Detail {
        if route == SHIZUKU && !android11 { return .NEEDS_ANDROID_11 }
        let copies = build == .IPHONE ? IPHONE_COPIES : COPIES
        if copies.contains(route) {
            if voltOnly { return .KEEPS_NAVEE }
            if build == .IPHONE { return .ON_THIS_IPHONE }
            if !hasKey && route != SHIZUKU && !kit { return .NEEDS_COMPUTER_CABLE }
            return .USUAL
        }
        // After a refusal its own line, "Not in the NAVEE app · no computer", says what it needs.
        if route == NEW_KEY && !hasKey && !newKeyRefused { return .ONLY_WITHOUT_NAVEE }
        return .USUAL
    }

    // MARK: the questions

    /// Which questions this rider sees: the NAVEE question only without a key; the checklist only when keeping the NAVEE
    /// app, and never on the iPhone (none of its routes needs a computer or a cable).
    public static func asksNavee(_ have: String?) -> Bool { have != HAVE_YES }
    public static func asksKit(_ have: String?, _ navee: String?) -> Bool { asksNavee(have) && navee != NAVEE_VOLT_ONLY }
    public static func asksKit(_ build: Build, _ have: String?, _ navee: String?) -> Bool {
        build != .IPHONE && asksKit(have, navee)
    }

    /// The connection report's "keeps NAVEE" answer: yes, no, not_sure, or not_asked (a key or backup, or no answer).
    public static func keepsNavee(_ have: String?, _ navee: String?) -> String {
        if !asksNavee(have) { return "not_asked" }
        switch navee {
        case NAVEE_KEEP?: return "yes"
        case NAVEE_VOLT_ONLY?: return "no"
        case NAVEE_NOT_SURE?: return "not_sure"
        default: return "not_asked"
        }
    }

    /// The summary line above the ways (nil before any answer): which of Android's words fits the answers.
    public enum Summary: Equatable, Sendable { case key, voltOnly, kit, phone, keep }

    public static func summary(_ build: Build, have: String?, navee: String?, computer: Bool, cable: Bool) -> Summary? {
        guard let have, have == HAVE_YES || have == HAVE_NO else { return nil }
        if !asksNavee(have) { return .key }
        if navee == NAVEE_VOLT_ONLY { return .voltOnly }
        // The iPhone asks nothing about a computer or a cable: keeping the NAVEE app is all there is to say.
        if build == .IPHONE { return .keep }
        return computer && cable ? .kit : !computer && !cable ? .phone : .keep
    }

    /// The question pages behind the ways page, in order (Back walks them; Change returns to the first): the first
    /// question, then the NAVEE question and the checklist when this rider was asked them. Android's waysBack() is
    /// this list's last page: the first question when none was answered (an import opened from Welcome).
    public enum Question: Equatable, Sendable { case have, navee, kit }

    public static func asked(_ build: Build, have: String?, navee: String?) -> [Question] {
        guard have == HAVE_YES || have == HAVE_NO else { return [.have] }
        var pages: [Question] = [.have]
        if asksNavee(have) { pages.append(.navee) }
        if asksKit(build, have, navee) { pages.append(.kit) }
        return pages
    }

    // MARK: the connection report

    /// The refusal line setup's Connect page showed, for the connection report: none yet, or which line.
    public static let SHOWN_NONE = "none", SHOWN_NEW_KEY_REFUSED = "new_key_refused", SHOWN_ACCOUNT_REFUSED = "account_refused"
    public static let SHOWN_OWNER_REJECTED = "owner_rejected"
    static let SHOWN = [SHOWN_NONE, SHOWN_NEW_KEY_REFUSED, SHOWN_ACCOUNT_REFUSED, SHOWN_OWNER_REJECTED]
    static let KEEPS = ["yes", "no", "not_sure", "not_asked"]

    /// A route word as setup's record keeps it: one of ORDER (or the iPhone's QR code), else unknown.
    public static func way(_ route: String?) -> String {
        guard let route, ORDER.contains(route) || route == QR else { return "unknown" }
        return route
    }

    /// A refusal word as the record keeps it: one of the SHOWN words, else none.
    public static func shown(_ word: String?) -> String {
        guard let word, SHOWN.contains(word) else { return SHOWN_NONE }
        return word
    }

    /// The connection report's view of setup's record: "recorded" false when setup saved no way for this scooter; else
    /// "way", "keeps_navee" and "refusal_shown", each one of its fixed words or "unknown". So no free text, key or
    /// number can reach the report.
    public static func report(way: String?, keepsNavee: String?, shown: String?) -> DiagnosticsMap {
        var m = DiagnosticsMap()
        guard let way else { m.put("recorded", .bool(false)); return m }
        m.put("recorded", .bool(true))
        m.put("way", .string(self.way(way)))
        m.put("keeps_navee", .string(keepsNavee.flatMap { KEEPS.contains($0) ? $0 : nil } ?? "unknown"))
        m.put("refusal_shown", .string(shown.flatMap { SHOWN.contains($0) ? $0 : nil } ?? "unknown"))
        return m
    }

    /// A route card's tag (Android's view tag; the iPhone's accessibility identifier).
    public static func tag(_ route: String) -> String {
        switch route {
        case WEBADB: return "setup_way_webadb"
        case SHIZUKU: return "setup_way_shizuku"
        case CAPTURE: return "setup_way_capture"
        case NEW_KEY: return "setup_way_new_key"
        case RESTORE: return "setup_way_restore"
        case FILE: return "setup_way_backup"
        case TYPED: return "setup_way_identity"
        case QR: return "setup_way_qr"
        default: return "setup_way_account"
        }
    }
}
