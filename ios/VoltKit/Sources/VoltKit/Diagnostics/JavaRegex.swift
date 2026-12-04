// Java's String.matches and Matcher.find for the diagnostics' patterns, compiled once each.
import Foundation

enum JavaRegex {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var compiled: [String: NSRegularExpression] = [:]

    private static func regex(_ pattern: String) -> NSRegularExpression {
        lock.lock(); defer { lock.unlock() }
        if let r = compiled[pattern] { return r }
        let r = try! NSRegularExpression(pattern: pattern)
        compiled[pattern] = r
        return r
    }

    /// String.matches: the whole text, nothing before or after.
    static func matches(_ text: String, _ pattern: String) -> Bool {
        let r = regex("\\A(?:" + pattern + ")\\z")
        return r.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Matcher.find: anywhere in the text.
    static func find(_ text: String, _ pattern: String) -> Bool {
        regex(pattern).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
