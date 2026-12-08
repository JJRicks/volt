// The iPhone carries Android's version numbers (owner, Dec 8 2026): the app's MARKETING_VERSION (ios/App/project.yml) is
// AndroidManifest.xml's versionName, and ios/RELEASE-NOTES.md's first heading names that version, so What's new has
// notes for the version the app installs as. Android's release bump moves MARKETING_VERSION with versionName and adds
// a new notes section on top for it; earlier sections stay (RELEASING.md, step 1).
// Reads the repository's files, so it runs on Linux too.

import Foundation
import XCTest

final class AppVersionMatchesAndroidTests: XCTestCase {
    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")

    static func read(_ path: String) throws -> String {
        try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
    }

    /// The first match's first group, or nil.
    static func first(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    func testMarketingVersionIsAndroidsVersionName() throws {
        let android = try XCTUnwrap(Self.first(#"android:versionName="([0-9.]+)""#, in: try Self.read("../AndroidManifest.xml")))
        let iphone = try XCTUnwrap(Self.first(#"^\s*MARKETING_VERSION:\s*"([^"]+)""#, in: try Self.read("App/project.yml")))
        XCTAssertEqual(iphone, android, "set MARKETING_VERSION in ios/App/project.yml to Android's versionName (RELEASING.md)")
    }

    func testTheReleaseNotesFirstHeadingIsThatVersion() throws {
        let iphone = try XCTUnwrap(Self.first(#"^\s*MARKETING_VERSION:\s*"([^"]+)""#, in: try Self.read("App/project.yml")))
        let heading = try XCTUnwrap(Self.first(#"^## v?([0-9][0-9.]*)\s"#, in: try Self.read("RELEASE-NOTES.md")), "a version heading")
        XCTAssertEqual(heading, iphone, "move ios/RELEASE-NOTES.md's first heading to MARKETING_VERSION")
    }
}
