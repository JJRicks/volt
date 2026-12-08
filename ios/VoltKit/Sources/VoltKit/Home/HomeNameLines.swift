// Home's scooter name as its header draws it (DashboardScreen.nameLine): at most two lines, broken where the system's
// line breaking allows (as Android's TextView), the end cut with "…" (maxLines 2, TextUtils.TruncateAt.END), and never
// made smaller. Widgets Home shows it so at 23 pt; Clean Home makes it smaller first (CleanHeaderFit.name) and then lays
// its lines out the same way.
//
// Break opportunities are the system's (CFStringTokenizer's line-break unit, Unicode's line breaking): after spaces
// (U+3000 included), after hyphens, between CJK characters, never inside a Latin word. The owner's ladder rule: a word
// too long for a line of its own is cut with "…" on that line (where Android breaks inside it), and the words after it
// go on the next line while one is left. Widths are measured by the caller.

import Foundation
#if canImport(Darwin)
import CoreFoundation
#endif

public enum HomeNameLines {
    /// DashboardScreen.nameLine's setMaxLines(2).
    public static let maxLines = 2
    /// TextUtils.TruncateAt.END's mark.
    public static let ellipsis = "\u{2026}"
    /// The most characters of a name laid out. Names are typed up to 60 (Add a scooter, setup; 48 for a rename); this
    /// bounds the work for a longer one saved before those limits or restored, which two lines could never show whole.
    public static let shownLimit = 200

    /// The name as laid out: whole, or its first `shownLimit` characters and "…".
    public static func shown(_ name: String) -> String {
        if name.utf8.count <= shownLimit { return name }
        var count = 0
        var end = name.startIndex
        while end < name.endIndex && count < shownLimit { end = name.index(after: end); count += 1 }
        return end == name.endIndex ? name : String(name[..<end]) + ellipsis
    }

    /// `text` cut into pieces at its line-break opportunities, each with the spaces after it; joined, they are `text`.
    /// Apple platforms: the system's line breaking (CFStringTokenizer, kCFStringTokenizerUnitLineBreak). Elsewhere (the
    /// package's Linux tests): after each run of whitespace only.
    public static func segments(_ text: String) -> [String] {
        if text.isEmpty { return [] }
        #if canImport(Darwin)
        let ns = text as NSString
        let range = CFRange(location: 0, length: ns.length)
        guard let tokenizer = CFStringTokenizerCreate(nil, text as CFString, range, kCFStringTokenizerUnitLineBreak, nil) else {
            return [text]
        }
        var pieces: [String] = []
        var at = 0
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] {
            let token: CFRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let end: Int = token.location + token.length
            if end <= at { continue }
            // Anything between two tokens goes with the second, so the pieces always join back to `text`.
            pieces.append(ns.substring(with: NSRange(location: at, length: end - at)))
            at = end
        }
        if at < ns.length {
            let tail: String = ns.substring(from: at)
            if pieces.isEmpty { pieces.append(tail) } else { pieces[pieces.count - 1] += tail }
        }
        return pieces.isEmpty ? [text] : pieces
        #else
        var pieces: [String] = []
        var piece = ""
        var inSpace = false
        for c in text {
            if inSpace && !c.isWhitespace { pieces.append(piece); piece = "" }
            piece.append(c)
            inSpace = c.isWhitespace
        }
        if !piece.isEmpty { pieces.append(piece) }
        return pieces
        #endif
    }

    /// The name's lines in `room`: its pieces (`segments`) filled greedily, at most `maxLines`. The last line takes
    /// everything left and is cut with "…" when it doesn't fit; an earlier line holding one piece too long for it is that
    /// piece cut with "…". Spaces at a line's ends aren't shown. An empty or all-space name is one line, as given.
    public static func lines(_ text: String, room: Float, maxLines: Int = HomeNameLines.maxLines,
                             width: (String) -> Float) -> [String] {
        let name: String = trimmed(shown(text))
        if name.isEmpty || maxLines < 1 { return [text] }
        let pieces: [String] = segments(name)
        var lines: [String] = []
        var next = 0
        while next < pieces.count {
            if lines.count == maxLines - 1 {
                let rest: String = pieces[next...].joined()
                lines.append(cut(trimmed(rest), room: room, width: width))
                break
            }
            var line: String = pieces[next]
            next += 1
            if width(trimmed(line)) > room {
                lines.append(cut(trimmed(line), room: room, width: width))
                continue
            }
            while next < pieces.count {
                let joined: String = line + pieces[next]
                if width(trimmed(joined)) > room { break }
                line = joined
                next += 1
            }
            lines.append(trimmed(line))
        }
        return lines
    }

    /// `text` as it fits in `room`: whole, or its longest start (whole characters, spaces before the mark dropped)
    /// followed by "…"; the mark alone when nothing more fits. The start is found by doubling, then halving: about
    /// 2 log2(n) measures of starts no longer than twice what fits, so a very long word costs little.
    public static func cut(_ text: String, room: Float, width: (String) -> Float) -> String {
        if width(text) <= room { return text }
        let chars: [Character] = Array(text)
        let n: Int = chars.count
        func candidate(_ k: Int) -> String? {
            var start = String(chars[0..<k])
            while let last = start.last, last.isWhitespace { start.removeLast() }
            return start.isEmpty ? nil : start + ellipsis
        }
        // A longer start is never narrower, so the starts that fit are 1..<k for some k.
        func fits(_ k: Int) -> Bool {
            guard let c = candidate(k) else { return true }   // all spaces so far: keep looking further on
            return width(c) <= room
        }
        guard n > 1, fits(1) else { return ellipsis }
        var lo = 1          // fits
        var hi = min(2, n)  // n, or a start that doesn't fit
        while hi < n && fits(hi) {
            lo = hi
            hi = min(hi * 2, n)
        }
        while hi - lo > 1 {
            let mid: Int = lo + (hi - lo) / 2
            if fits(mid) { lo = mid } else { hi = mid }
        }
        var best = lo
        while best > 0 && candidate(best) == nil { best -= 1 }
        return best > 0 ? candidate(best)! : ellipsis
    }

    /// `text` without whitespace at either end (U+3000 and the other spaces included).
    static func trimmed(_ text: String) -> String {
        guard let first = text.firstIndex(where: { !$0.isWhitespace }),
              let last = text.lastIndex(where: { !$0.isWhitespace }) else { return "" }
        return String(text[first...last])
    }
}
