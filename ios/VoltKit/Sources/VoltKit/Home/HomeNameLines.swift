// Home's scooter name as its header draws it (DashboardScreen.nameLine): at most two lines, broken only at spaces, the
// end cut with "…" (maxLines 2, TextUtils.TruncateAt.END), and never made smaller. Widgets Home shows it so at 23 pt;
// Clean Home makes it smaller first (CleanHeaderFit.name) and then lays its lines out the same way.
//
// The owner's ladder rule: a name never breaks inside a word. A word too long for a line of its own is cut with "…" on
// that line, and the words after it go on the next line while one is left. Widths are measured by the caller.

import Foundation

public enum HomeNameLines {
    /// DashboardScreen.nameLine's setMaxLines(2).
    public static let maxLines = 2
    /// TextUtils.TruncateAt.END's mark.
    public static let ellipsis = "\u{2026}"

    /// The name's lines in `room`: whole words (split at runs of spaces) filled greedily, at most `maxLines`. The last
    /// line takes everything left and is cut with "…" when it doesn't fit; an earlier line holding one word too long for
    /// it is that word cut with "…". An empty or all-space name is one line, as given.
    public static func lines(_ text: String, room: Float, maxLines: Int = HomeNameLines.maxLines,
                             width: (String) -> Float) -> [String] {
        let words: [String] = JavaText.trim(text).split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        if words.isEmpty || maxLines < 1 { return [text] }
        var lines: [String] = []
        var next = 0
        while next < words.count {
            if lines.count == maxLines - 1 {
                let rest: String = words[next...].joined(separator: " ")
                lines.append(cut(rest, room: room, width: width))
                break
            }
            var line: String = words[next]
            next += 1
            if width(line) > room {
                lines.append(cut(line, room: room, width: width))
                continue
            }
            while next < words.count {
                let joined: String = line + " " + words[next]
                if width(joined) > room { break }
                line = joined
                next += 1
            }
            lines.append(line)
        }
        return lines
    }

    /// `text` as it fits in `room`: whole, or its longest start (whole characters, spaces before the mark dropped)
    /// followed by "…"; the mark alone when nothing more fits.
    public static func cut(_ text: String, room: Float, width: (String) -> Float) -> String {
        if width(text) <= room { return text }
        let chars: [Character] = Array(text)
        var count = chars.count - 1
        while count > 0 {
            var start: String = String(chars[0..<count])
            while start.hasSuffix(" ") { start.removeLast() }
            if !start.isEmpty {
                let candidate: String = start + ellipsis
                if width(candidate) <= room { return candidate }
            }
            count -= 1
        }
        return ellipsis
    }
}
