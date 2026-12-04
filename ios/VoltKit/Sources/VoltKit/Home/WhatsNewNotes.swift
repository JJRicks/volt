// Ported from Volt's src/com/jjricks/volt/WhatsNewNotes.java (and VersionName.numbers/compare): the installed version's
// notes for the one-time What's new sheet. Android's build.sh copies the version's CHANGELOG.md section into the APK; the
// iPhone bundles its own release notes file (ios/RELEASE-NOTES.md) whole, and section() finds the installed version's
// part of it. Pure: finds a version's section, checks it names the installed version, and turns its Markdown into items
// of plain, bold and code spans. Links keep their words; their addresses are dropped. Cases: tests/WhatsNewNotesTest.java.

import Foundation

public enum WhatsNewNotes {
    /// The notes shown before the sheet would point to the full release notes instead.
    public static let maxChars = 4000

    /// A run of text: plain, bold (`**…**`) or code (`` `…` ``).
    public struct Span: Equatable, Sendable {
        public let text: String
        public let bold: Bool, code: Bool
    }

    /// One list item or paragraph; nested when it was indented under another item.
    public struct Item: Equatable, Sendable {
        public let spans: [Span]
        public let bullet: Bool, nested: Bool
        public var plain: String { spans.map(\.text).joined() }
    }

    /// A version's notes: the version as its heading names it ("1.14.0"), its items, and whether some were left out.
    public struct Notes: Equatable, Sendable {
        public let version: String
        public let items: [Item]
        public let cut: Bool
    }

    /// The section of a changelog for version (numbers only, "1.14.0"): its "## 1.14.0 — date" heading and every line up
    /// to the next "## " heading, or nil when the changelog has none.
    public static func section(_ changelog: String?, _ version: String?) -> String? {
        guard let changelog, let version else { return nil }
        var out: String?
        for line in lines(changelog) {
            if line.hasPrefix("## ") {
                if out != nil { break }
                if version == headingVersion(line) { out = "" }
            }
            if out != nil { out! += line + "\n" }
        }
        return out
    }

    /// The version a "## 1.14.0 — date" heading names, or nil.
    public static func headingVersion(_ line: String?) -> String? {
        guard let line, line.hasPrefix("## ") else { return nil }
        let rest = javaTrim(String(line.dropFirst(3)))
        var version = String(rest.prefix { !$0.isWhitespace })
        if version.hasPrefix("v") || version.hasPrefix("V") { version.removeFirst() }
        guard numbers(version) != nil, version.range(of: "^[0-9]+(\\.[0-9]+){1,3}$", options: .regularExpression) != nil else { return nil }
        return version
    }

    /// The bundled notes, only when their heading names the installed version (a dev build of 1.14.0 counts as 1.14.0),
    /// so a stale or foreign file never shows. At most about maxChars characters of items (always the first); nil when
    /// nothing usable is there.
    public static func parse(_ section: String?, installed: String?) -> Notes? {
        guard let section, let installed else { return nil }
        let lines = lines(section)
        var version: String?
        var start = 0
        while start < lines.count {
            if javaTrim(lines[start]).isEmpty { start += 1; continue }
            version = headingVersion(lines[start])
            break
        }
        guard let mine = numbers(installed), let version, let theirs = numbers(version), compare(mine, theirs) == 0 else { return nil }
        var items: [Item] = []
        var text: String?
        var bullet = false, nested = false
        var i = start + 1
        while i < lines.count {
            let line = lines[i]
            i += 1
            let trimmed = javaTrim(line)
            if line.hasPrefix("## ") { break }
            let listItem = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ")
            if trimmed.isEmpty || listItem || trimmed.hasPrefix("#") {
                add(&items, text, bullet, nested)
                text = nil
                if trimmed.isEmpty { continue }
                if trimmed.hasPrefix("#") {
                    // A smaller heading inside the section ("### Fixes") reads as a bold line of its own.
                    let words = String(trimmed.drop { $0 == "#" }.drop { javaSpace($0) })
                    if !words.isEmpty { items.append(Item(spans: [Span(text: words, bold: true, code: false)], bullet: false, nested: false)) }
                    continue
                }
                bullet = true
                nested = indent(line) >= 2
                text = javaTrim(String(trimmed.dropFirst(2)))
                continue
            }
            if let current = text { text = current + " " + trimmed } else { text = trimmed; bullet = false; nested = false }
        }
        add(&items, text, bullet, nested)
        if items.isEmpty { return nil }
        var shown: [Item] = []
        var length = 0
        for item in items {
            let next = item.plain.utf16.count
            if !shown.isEmpty && length + next > maxChars { break }
            shown.append(item)
            length += next
        }
        return Notes(version: version, items: shown, cut: shown.count < items.count)
    }

    /// Markdown's inline marks as spans: `**bold**` and `__bold__`, `` `code` ``, `*emphasis*` and `_emphasis_` (shown
    /// plain), links (`[words](address)`, the words only) and backslash escapes. An unclosed mark is kept as written.
    public static func inline(_ source: String) -> [Span] {
        let text = Array(source)
        let n = text.count
        var spans: [Span] = []
        var run = ""
        var bold = false
        var i = 0
        func index(of c: Character, from: Int) -> Int? {
            var at = from
            while at < n { if text[at] == c { return at }; at += 1 }
            return nil
        }
        func index(of mark: [Character], from: Int) -> Int? {
            var at = from
            while at + mark.count <= n { if Array(text[at..<at + mark.count]) == mark { return at }; at += 1 }
            return nil
        }
        func flush() {
            if run.isEmpty { return }
            spans.append(Span(text: run, bold: bold, code: false))
            run = ""
        }
        func wordish(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        while i < n {
            let c = text[i]
            if c == "\\" && i + 1 < n && "\\`*_[]()#+-.!".contains(text[i + 1]) {
                run.append(text[i + 1])
                i += 2
                continue
            }
            if c == "`", let close = index(of: "`", from: i + 1), close > i + 1 {
                flush()
                spans.append(Span(text: String(text[(i + 1)..<close]), bold: bold, code: true))
                i = close + 1
                continue
            }
            if (c == "*" || c == "_") && i + 1 < n && text[i + 1] == c {
                let mark = [c, c]
                if bold || (index(of: mark, from: i + 2).map { $0 > i + 2 } ?? false) {
                    flush()
                    bold.toggle()
                    i += 2
                    continue
                }
            }
            // Java's `c == '*' || c == '_' && (…)`: && binds first.
            if c == "*" || (c == "_" && (i == 0 || !wordish(text[i - 1]))) {
                if let close = index(of: c, from: i + 1), close > i + 1,
                   c == "*" || close + 1 >= n || !wordish(text[close + 1]) {
                    // Emphasis: its words, unmarked.
                    run += String(text[(i + 1)..<close])
                    i = close + 1
                    continue
                }
            }
            if c == "[", let closeText = index(of: "]", from: i + 1), closeText > i, closeText + 1 < n, text[closeText + 1] == "(",
               let closeLink = index(of: ")", from: closeText + 2), closeLink > closeText {
                run += String(text[(i + 1)..<closeText])
                i = closeLink + 1
                continue
            }
            run.append(c)
            i += 1
        }
        flush()
        return spans
    }

    // MARK: VersionName

    /// Leading numeric parts: "v1.5.1" is 1.5.1 and "1.11.1-dev+abc1234" is 1.11.1; nil when there are none.
    public static func numbers(_ text: String?) -> [Int]? {
        guard let text else { return nil }
        var s = javaTrim(text)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        let lead = s.prefix { ("0"..."9").contains($0) || $0 == "." }
        if lead.isEmpty { return nil }
        // Java's split drops trailing empty parts.
        var parts = lead.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        while let last = parts.last, last.isEmpty { parts.removeLast() }
        if parts.isEmpty || parts.count > 4 { return nil }
        var result: [Int] = []
        for part in parts {
            guard !part.isEmpty, let value = Int32(part) else { return nil }
            result.append(Int(value))
        }
        return result
    }

    /// Missing parts count as 0, so 1.5 equals 1.5.0.
    public static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    // MARK: Java helpers

    private static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    /// Java's String.trim: every char up to U+0020 at either end.
    static func javaTrim(_ s: String) -> String {
        let scalars = s.unicodeScalars
        guard let first = scalars.firstIndex(where: { $0.value > 0x20 }) else { return "" }
        let last = scalars.lastIndex { $0.value > 0x20 }!
        return String(scalars[first...last])
    }

    /// Java's regex \s: space, tab, newline, vertical tab, form feed, carriage return.
    private static func javaSpace(_ c: Character) -> Bool { " \t\n\u{0B}\u{0C}\r".contains(c) }

    private static func indent(_ line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }

    private static func add(_ items: inout [Item], _ text: String?, _ bullet: Bool, _ nested: Bool) {
        guard let text else { return }
        let spans = inline(text)
        if !spans.isEmpty { items.append(Item(spans: spans, bullet: bullet, nested: nested)) }
    }
}

/// The iPhone's rule for the sheet (brief PHASE45 PR 2; Android's sheet is the update's, see WhatsNewRules): it shows
/// the installed version's notes once, after an update to a version whose notes are bundled. Never on a first install
/// (no version seen yet: the installed one is recorded), never twice for one version (the person's answer records it).
public enum PhoneWhatsNew {
    /// The last version whose sheet was answered, or that was installed with nothing to show.
    public static let seenKey = "ios_whats_new_seen_version"

    public enum Step: Equatable, Sendable {
        /// Nothing to do: this version was seen.
        case none
        /// Show nothing, and record the installed version (a first install, a version without notes, a downgrade).
        case record(String)
        /// Show these notes; the person's answer records the version.
        case show(WhatsNewNotes.Notes)
    }

    /// - Parameters:
    ///   - seen: the stored seenKey (nil on a first install).
    ///   - installed: the installed version (CFBundleShortVersionString).
    ///   - notes: the bundled notes for the installed version (WhatsNewNotes.parse), nil when there are none.
    public static func step(seen: String?, installed: String, notes: WhatsNewNotes.Notes?) -> Step {
        guard let seen, let was = WhatsNewNotes.numbers(seen) else { return .record(installed) }
        guard let now = WhatsNewNotes.numbers(installed) else { return .none }
        let order = WhatsNewNotes.compare(now, was)
        if order == 0 { return .none }
        if order > 0, let notes { return .show(notes) }
        return .record(installed)
    }

    /// A restore made the background-recording notice due (Android's HomeStyle.RESTORED_NOTICE_KEY; the restore's
    /// BackupPlanner sets it, and it stays on this phone, never in a backup).
    public static let restoredNoticeKey = "home_whats_new_restored_notice"

    /// What a restore's notice asks for (HomeStyle.whatsNewBackgroundNotice and whatsNewSettled, as the iPhone has them).
    public enum Notice: Equatable, Sendable {
        /// No restore made it due.
        case none
        /// Due, but Record rides automatically is off now: nothing to tell, so the mark is cleared without showing.
        case settle
        /// Shown in the sheet, above the notes when an update's are due too, or alone.
        case show
    }

    /// - Parameters:
    ///   - restored: restoredNoticeKey is set.
    ///   - autoRecordOn: Record rides automatically (auto_record_rides) is on now.
    public static func notice(restored: Bool, autoRecordOn: Bool) -> Notice {
        guard restored else { return .none }
        return autoRecordOn ? .show : .settle
    }

    /// The bundled release notes file's notes for the installed version.
    public static func notes(releaseNotes: String?, installed: String) -> WhatsNewNotes.Notes? {
        guard let releaseNotes, let mine = WhatsNewNotes.numbers(installed) else { return nil }
        // The first heading naming the installed version, however many parts it writes ("1.1" is 1.1.0).
        for line in releaseNotes.components(separatedBy: .newlines) {
            guard let heading = WhatsNewNotes.headingVersion(line), let theirs = WhatsNewNotes.numbers(heading),
                  WhatsNewNotes.compare(mine, theirs) == 0 else { continue }
            return WhatsNewNotes.parse(WhatsNewNotes.section(releaseNotes, heading), installed: installed)
        }
        return nil
    }
}
