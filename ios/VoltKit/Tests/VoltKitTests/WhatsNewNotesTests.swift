// tests/WhatsNewNotesTest.java, ported (the bundled notes for the What's new sheet), and the iPhone's rule for showing
// them (PhoneWhatsNew: never on a first install, never twice for one version).
import XCTest
@testable import VoltKit

final class WhatsNewNotesTests: XCTestCase {
    private let changelog = "# Changelog\n\n"
        + "## 1.14.0 — 2026-11-20\n\n"
        + "- **Clean Home.** A fixed Home with `RIDE` and the [user guide](docs/user-guide.md).\n"
        + "  It continues on a second line.\n"
        + "  - A nested point with *emphasis* and snake_case_words.\n"
        + "- Second point, with \\*stars\\* kept.\n\n"
        + "### Fixes\n\n"
        + "A plain paragraph.\n\n"
        + "## 1.13.1 — 2026-11-11\n\n"
        + "- Older point.\n"

    func testSection() {
        let section = WhatsNewNotes.section(changelog, "1.14.0")
        XCTAssertTrue(section?.hasPrefix("## 1.14.0 — 2026-11-20\n") == true, "The section starts at its heading")
        XCTAssertTrue(section?.contains("Older point") == false && section?.contains("A plain paragraph.") == true, "and stops at the next version")
        XCTAssertTrue(WhatsNewNotes.section(changelog, "1.13.1")?.contains("Older point.") == true, "The last section runs to the end")
        XCTAssertNil(WhatsNewNotes.section(changelog, "1.13"), "A version needs its own heading, not a prefix")
        XCTAssertNil(WhatsNewNotes.section(changelog, "1.15.0"))
        XCTAssertNil(WhatsNewNotes.section(nil, "1.14.0"), "No section, no notes")
        XCTAssertEqual(WhatsNewNotes.headingVersion("## 1.14.0 — 2026-11-20"), "1.14.0", "The heading's version")
        XCTAssertEqual(WhatsNewNotes.headingVersion("## v1.14.0"), "1.14.0", "A leading v is dropped")
        XCTAssertNil(WhatsNewNotes.headingVersion("## Unreleased"))
        XCTAssertNil(WhatsNewNotes.headingVersion("### 1.14.0"), "Only a numbered second-level heading names a version")
    }

    func testParse() throws {
        let section = WhatsNewNotes.section(changelog, "1.14.0")
        let notes = try XCTUnwrap(WhatsNewNotes.parse(section, installed: "1.14.0"))
        XCTAssertEqual(notes.version, "1.14.0")
        XCTAssertFalse(notes.cut, "The installed version's notes")
        XCTAssertEqual(notes.items.count, 5, "Two points, one nested point, a heading and a paragraph")
        let first = notes.items[0]
        XCTAssertTrue(first.bullet && !first.nested, "A point is a bullet")
        XCTAssertEqual(first.plain, "Clean Home. A fixed Home with RIDE and the user guide. It continues on a second line.",
                       "Marks and link addresses go, continuation lines join")
        XCTAssertTrue(first.spans[0].bold && first.spans[0].text == "Clean Home.", "The bold lead stays bold")
        XCTAssertTrue(first.spans.contains { $0.code && $0.text == "RIDE" }, "Code stays code")
        let nested = notes.items[1]
        XCTAssertTrue(nested.bullet && nested.nested)
        XCTAssertEqual(nested.plain, "A nested point with emphasis and snake_case_words.", "underscores inside words stay")
        XCTAssertEqual(notes.items[2].plain, "Second point, with *stars* kept.", "Escapes show their character")
        XCTAssertTrue(!notes.items[3].bullet && notes.items[3].spans[0].bold && notes.items[3].plain == "Fixes", "A smaller heading is a bold line")
        XCTAssertTrue(!notes.items[4].bullet && notes.items[4].plain == "A plain paragraph.", "A paragraph is no bullet")
        XCTAssertNotNil(WhatsNewNotes.parse(section, installed: "1.14.0-dev+abc1234-dirty"), "A dev build of the version shows its notes")
        XCTAssertNotNil(WhatsNewNotes.parse(section, installed: "1.14"), "1.14 is 1.14.0")
        XCTAssertNil(WhatsNewNotes.parse(section, installed: "1.13.1"), "Another version's file never shows")
        XCTAssertNil(WhatsNewNotes.parse(section, installed: "unknown"))
        XCTAssertNil(WhatsNewNotes.parse(nil, installed: "1.14.0"), "Nothing to show")
        XCTAssertNil(WhatsNewNotes.parse("## 1.14.0 — 2026-11-20\n\n", installed: "1.14.0"), "A heading alone shows nothing")
        XCTAssertNil(WhatsNewNotes.parse("Some text\n", installed: "1.14.0"), "A file without a heading shows nothing")
    }

    private func plain(_ markdown: String) -> String { WhatsNewNotes.inline(markdown).map(\.text).joined() }

    func testInline() {
        XCTAssertEqual(plain("**open"), "**open", "An unclosed bold mark is kept")
        XCTAssertEqual(plain("a * b"), "a * b", "A lone star is kept")
        XCTAssertEqual(plain("`x"), "`x", "An unclosed code mark is kept")
        XCTAssertEqual(plain("[words](https://example.invalid/x)"), "words", "A link keeps its words")
        XCTAssertEqual(plain("[not a link] here"), "[not a link] here", "Brackets alone are kept")
        let spans = WhatsNewNotes.inline("__Bold__ then plain")
        XCTAssertTrue(spans.count == 2 && spans[0].bold && !spans[1].bold, "Underscore bold")
    }

    func testCut() throws {
        var long = "## 2.0.0 — 2027-01-01\n\n"
        for i in 0..<40 { long += "- Point \(i) " + String(repeating: "x", count: 100) + "\n" }
        let notes = try XCTUnwrap(WhatsNewNotes.parse(long, installed: "2.0.0"))
        let length = notes.items.reduce(0) { $0 + $1.plain.utf16.count }
        XCTAssertTrue(notes.cut && length <= WhatsNewNotes.maxChars && notes.items.count < 40, "Long notes are cut between points")
        let one = try XCTUnwrap(WhatsNewNotes.parse("## 2.0.0\n\n- " + String(repeating: "y", count: WhatsNewNotes.maxChars * 2) + "\n- next\n", installed: "2.0.0"))
        XCTAssertTrue(one.items.count == 1 && one.cut, "The first point always shows")
    }

    // MARK: The iPhone's rule

    private let file = "# Volt for iPhone: release notes\n\nWords.\n\n## 0.3.0 — 2027-02-01\n\n- **New.** A point.\n\n## 0.2.0\n\n- Older.\n"

    func testTheInstalledVersionsNotesFromTheWholeFile() {
        XCTAssertEqual(PhoneWhatsNew.notes(releaseNotes: file, installed: "0.3.0")?.items.map(\.plain), ["New. A point."])
        XCTAssertEqual(PhoneWhatsNew.notes(releaseNotes: file, installed: "0.3")?.version, "0.3.0", "0.3 is 0.3.0")
        XCTAssertEqual(PhoneWhatsNew.notes(releaseNotes: file, installed: "0.2.0")?.items.map(\.plain), ["Older."])
        XCTAssertNil(PhoneWhatsNew.notes(releaseNotes: file, installed: "0.4.0"), "a version without notes")
        XCTAssertNil(PhoneWhatsNew.notes(releaseNotes: "# Volt for iPhone: release notes\n\nNo version has notes yet.\n", installed: "0.1.0"),
                     "the placeholder file: nothing ever shows")
        XCTAssertNil(PhoneWhatsNew.notes(releaseNotes: nil, installed: "0.3.0"))
    }

    func testNeverOnAFirstInstallNeverTwiceForAVersion() {
        let notes = PhoneWhatsNew.notes(releaseNotes: file, installed: "0.3.0")!
        XCTAssertEqual(PhoneWhatsNew.step(seen: nil, installed: "0.3.0", notes: notes), .record("0.3.0"),
                       "a first install: nothing shows, the version is recorded")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "0.2.0", installed: "0.3.0", notes: notes), .show(notes), "an update with notes")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "0.3.0", installed: "0.3.0", notes: notes), .none, "answered: never twice")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "0.3", installed: "0.3.0", notes: notes), .none, "0.3 is 0.3.0")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "0.2.0", installed: "0.4.0", notes: nil), .record("0.4.0"), "an update without notes")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "0.4.0", installed: "0.3.0", notes: notes), .record("0.3.0"), "a downgrade shows nothing")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "garbled", installed: "0.3.0", notes: notes), .record("0.3.0"), "an unreadable record: as a first install")
        XCTAssertEqual(PhoneWhatsNew.step(seen: "0.2.0", installed: "unknown", notes: nil), .none, "no version installed: nothing")
    }

    /// HomeStyle.whatsNewBackgroundNotice with a restore's mark, and whatsNewSettled for a sheet due only for it.
    func testARestoresNoticeShowsOnlyWhileRecordRidesAutomaticallyIsOn() {
        XCTAssertEqual(PhoneWhatsNew.notice(restored: true, autoRecordOn: true), .show)
        XCTAssertEqual(PhoneWhatsNew.notice(restored: true, autoRecordOn: false), .settle, "nothing to tell: cleared unseen")
        XCTAssertEqual(PhoneWhatsNew.notice(restored: false, autoRecordOn: true), .none, "no restore, no notice")
        XCTAssertEqual(PhoneWhatsNew.notice(restored: false, autoRecordOn: false), .none)
        XCTAssertEqual(PhoneWhatsNew.restoredNoticeKey, "home_whats_new_restored_notice", "Android's key, which BackupPlanner writes")
    }
}
