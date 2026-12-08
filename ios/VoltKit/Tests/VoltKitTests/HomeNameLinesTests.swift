import Foundation
import XCTest
@testable import VoltKit

/// Home's scooter name (DashboardScreen.nameLine: two lines, END ellipsis, never smaller) with the owner's whole-word
/// rule: a short name, words, one long word, the longest name a rename allows (48 characters), Clean's one line.
/// Widths are 10 per character (the mark counts as one), so a room of 120 holds 12 characters.
final class HomeNameLinesTests: XCTestCase {
    private let w: (String) -> Float = { Float($0.count) * 10 }

    func testShortNameIsOneLine() {
        XCTAssertEqual(HomeNameLines.lines("GT3 Max", room: 120, width: w), ["GT3 Max"])
        XCTAssertEqual(HomeNameLines.lines("Simulated UT5 MAX", room: 200, width: w), ["Simulated UT5 MAX"])
    }

    func testWordsWrapOnlyAtSpaces() {
        XCTAssertEqual(HomeNameLines.lines("Simulated UT5 MAX", room: 120, width: w), ["Simulated", "UT5 MAX"])
        XCTAssertEqual(HomeNameLines.lines("Simulated UT5 MAX", room: 90, width: w), ["Simulated", "UT5 MAX"])
        // A line ends at the last whole word that fits; runs of spaces count as one.
        XCTAssertEqual(HomeNameLines.lines("  My   red  GT3  ", room: 90, width: w), ["My red", "GT3"])
    }

    func testLastLineEndsWithEllipsis() {
        XCTAssertEqual(HomeNameLines.lines("Wanderlust Commuter Express", room: 120, width: w), ["Wanderlust", "Commuter Ex\u{2026}"])
        // No space is left before the mark.
        XCTAssertEqual(HomeNameLines.lines("Wanderlust Commuter X Express", room: 120, width: w), ["Wanderlust", "Commuter X\u{2026}"])
    }

    func testOneLongWordIsCutNotBroken() {
        // "Wanderlus|t" and "Wanderl|ust" before the fix.
        XCTAssertEqual(HomeNameLines.lines("Wanderlust", room: 90, width: w), ["Wanderlu\u{2026}"])
        XCTAssertEqual(HomeNameLines.lines("Supercalifragilistic", room: 120, width: w), ["Supercalifr\u{2026}"])
        // The words after a cut word go on the next line.
        XCTAssertEqual(HomeNameLines.lines("Supercalifragilistic UT5", room: 120, width: w), ["Supercalifr\u{2026}", "UT5"])
        XCTAssertEqual(HomeNameLines.lines("My Supercalifragilistic", room: 120, width: w), ["My", "Supercalifr\u{2026}"])
    }

    func testLongestNameAllowed() {
        // WidgetTextSheet.rename's limit (MainActivity's rename: LengthFilter(48)).
        let words = "Wanderlust Commuter Express of the Northern Hill"
        let word = String(repeating: "W", count: 48)
        XCTAssertEqual(words.count, 48)
        XCTAssertEqual(HomeNameLines.lines(words, room: 240, width: w), ["Wanderlust Commuter", "Express of the Northern\u{2026}"])
        XCTAssertEqual(HomeNameLines.lines(word, room: 240, width: w), [String(repeating: "W", count: 23) + "\u{2026}"])
    }

    func testCleanOneLine() {
        XCTAssertEqual(HomeNameLines.lines("Simulated UT5 MAX", room: 120, maxLines: 1, width: w), ["Simulated U\u{2026}"])
        XCTAssertEqual(HomeNameLines.lines("GT3 Max", room: 120, maxLines: 1, width: w), ["GT3 Max"])
    }

    func testEmptyAndTiny() {
        XCTAssertEqual(HomeNameLines.lines("", room: 120, width: w), [""])
        XCTAssertEqual(HomeNameLines.lines("   ", room: 120, width: w), ["   "])
        XCTAssertEqual(HomeNameLines.cut("Wanderlust", room: 5, width: w), "\u{2026}")
        XCTAssertEqual(HomeNameLines.cut("A B", room: 20, width: w), "A\u{2026}")
    }

    func testCutKeepsWholeCharacters() {
        // Emoji and accented letters are never split.
        XCTAssertEqual(HomeNameLines.cut("Øvre 🛴🛴🛴🛴", room: 70, width: w), "Øvre 🛴\u{2026}")
        XCTAssertEqual(HomeNameLines.lines("Café Ölçü", room: 50, width: w), ["Café", "Ölçü"])
    }

    /// Every name and room: at most two lines, each in the room; each line whole words of the name in order, or (ending
    /// in the mark) a start of them; and a name CleanHeaderFit.fits in two lines shows whole, with no mark.
    func testRulesHoldEverywhere() {
        let names = ["GT3 Max", "Simulated UT5 MAX", "Wanderlust", "Wanderlust Commuter Express", "Supercalifragilistic UT5",
                     "Wanderlust Commuter Express of the Northern Hill", String(repeating: "W", count: 48), "A B C D E F G H I J"]
        for name in names {
            let words: [String] = name.split(separator: " ").map(String.init)
            for room in stride(from: Float(20), through: 500, by: 10) {
                let lines = HomeNameLines.lines(name, room: room, width: w)
                let at = "\(name) in \(room): \(lines)"
                XCTAssertTrue(lines.count >= 1 && lines.count <= 2, at)
                var next = 0
                for line in lines {
                    XCTAssertLessThanOrEqual(w(line), max(room, w("\u{2026}")), at)
                    let cut = line.hasSuffix("\u{2026}")
                    let shown: [String] = String(cut ? line.dropLast() : Substring(line)).split(separator: " ").map(String.init)
                    for (i, word) in shown.enumerated() {
                        XCTAssertLessThan(next, words.count, at)
                        if next >= words.count { break }
                        if cut && i == shown.count - 1 {
                            XCTAssertTrue(words[next].hasPrefix(word), at)
                            // A cut word is never continued on the next line.
                            if word != words[next] { next += 1; continue }
                        } else {
                            XCTAssertEqual(word, words[next], at)
                        }
                        next += 1
                    }
                }
                if CleanHeaderFit.fits(name, room, 2, w) {
                    XCTAssertEqual(lines.joined(separator: " "), words.joined(separator: " "), at)
                }
            }
        }
    }
}
