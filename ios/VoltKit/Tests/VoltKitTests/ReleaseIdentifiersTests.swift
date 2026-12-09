// The identifiers that are hard to change once the iPhone app is public (ios/RELEASE-IDENTIFIERS.md) are each set in one
// place, ios/App/Config/Volt.xcconfig: the Info.plists and entitlements refer to its variables, and the app's Swift
// reads them back from the built Info.plist, so moving one (the store bundle ID, an LLC's namespace) is a one-line
// change. Reads the repository's files, so it runs on Linux too.

import Foundation
import XCTest

final class ReleaseIdentifiersTests: XCTestCase {
    static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")

    static func read(_ path: String) throws -> String {
        try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
    }
    /// Volt.xcconfig's own assignments, name to every value given (comments and the include left out).
    static func settings() throws -> [String: [String]] { settings(try read("App/Config/Volt.xcconfig")) }
    static func settings(_ xcconfig: String) -> [String: [String]] {
        var found: [String: [String]] = [:]
        for line in xcconfig.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard !text.hasPrefix("//"), !text.hasPrefix("#"), let eq = text.firstIndex(of: "=") else { continue }
            let name = text[..<eq].trimmingCharacters(in: .whitespaces)
            found[name, default: []].append(text[text.index(after: eq)...].trimmingCharacters(in: .whitespaces))
        }
        return found
    }
    /// The variables RELEASE-IDENTIFIERS.md lists.
    static let identifiers = ["VOLT_BUNDLE_ID", "VOLT_STORE_BUNDLE_ID", "VOLT_STORE_TEAM", "VOLT_APP_GROUP",
                              "VOLT_MAINTENANCE_TASK_ID", "VOLT_BACKUP_UTI", "VOLT_RIDES_UTI", "VOLT_URL_SCHEME",
                              "VOLT_TIME_SENSITIVE_ALERTS"]
    static let plists = ["App/Sources/Info.plist", "App/Live/Extension/Info.plist", "App/Sources/Volt.entitlements",
                         "App/Sources/Volt-TimeSensitive.entitlements", "App/Live/Extension/VoltLive.entitlements"]

    /// What's wrong with these settings (Volt.xcconfig, project.yml) and this page (RELEASE-IDENTIFIERS.md): each
    /// identifier is set exactly once, in Volt.xcconfig and not again in project.yml, and the page lists it with its
    /// current value. No identifier's value is pinned (#1023 F05): the owner fills in the store ones as the page says.
    static func problems(xcconfig: String, projectYml: String, doc: String) -> [String] {
        let set = settings(xcconfig)
        var found: [String] = []
        let yml = projectYml.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for name in identifiers {
            let values = set[name] ?? []
            if values.count != 1 { found.append("\(name) is set \(values.count) times in Volt.xcconfig, not once") }
            if yml.contains(where: { $0.hasPrefix(name + ":") }) { found.append("project.yml sets \(name) again") }
            if !doc.contains("`\(name)`") { found.append("RELEASE-IDENTIFIERS.md doesn't list \(name)") }
            if let value = values.first, !value.isEmpty, !doc.contains("`\(value)`") {
                found.append("RELEASE-IDENTIFIERS.md doesn't give \(name)'s current value, \(value)")
            }
        }
        if set["VOLT_APP_GROUP"] != ["group.$(VOLT_BUNDLE_ID)"] { found.append("the App Group doesn't follow the bundle ID") }
        // The entitlements switch (VOLT_APP_ENTITLEMENTS_$(VOLT_TIME_SENSITIVE_ALERTS)) knows only these two.
        if let alerts = set["VOLT_TIME_SENSITIVE_ALERTS"], alerts != ["NO"], alerts != ["YES"] {
            found.append("VOLT_TIME_SENSITIVE_ALERTS is \(alerts), not YES or NO")
        }
        return found
    }

    func testEachIsSetOnceAndListed() throws {
        XCTAssertEqual(Self.problems(xcconfig: try Self.read("App/Config/Volt.xcconfig"), projectYml: try Self.read("App/project.yml"),
                                     doc: try Self.read("RELEASE-IDENTIFIERS.md")), [])
    }

    /// RELEASE-IDENTIFIERS.md's own steps (the store bundle ID and team filled in, Time Sensitive switched on, and the
    /// page's table updated to match) still pass; a second assignment, one in project.yml, or a value the page doesn't
    /// give doesn't.
    func testTheOwnersStepsPassAndDriftDoesnt() throws {
        let xcconfig = try Self.read("App/Config/Volt.xcconfig"), yml = try Self.read("App/project.yml")
        let doc = try Self.read("RELEASE-IDENTIFIERS.md")
        func replacing(_ text: String, _ from: String, _ to: String) throws -> String {
            XCTAssertTrue(text.contains(from), from)
            return text.replacingOccurrences(of: from, with: to)
        }
        var filled = try replacing(xcconfig, "\nVOLT_STORE_BUNDLE_ID =\n", "\nVOLT_STORE_BUNDLE_ID = com.example-llc.volt\n")
        filled = try replacing(filled, "\nVOLT_STORE_TEAM =\n", "\nVOLT_STORE_TEAM = ABCDE12345\n")
        filled = try replacing(filled, "\nVOLT_TIME_SENSITIVE_ALERTS = NO\n", "\nVOLT_TIME_SENSITIVE_ALERTS = YES\n")
        var page = try replacing(doc, "| `VOLT_STORE_TEAM` | empty", "| `VOLT_STORE_TEAM` | `ABCDE12345`")
        page = try replacing(page, "| `VOLT_STORE_BUNDLE_ID` | empty", "| `VOLT_STORE_BUNDLE_ID` | `com.example-llc.volt`")
        XCTAssertEqual(Self.problems(xcconfig: filled, projectYml: yml, doc: page), [], "the owner's documented steps")

        XCTAssertEqual(Self.problems(xcconfig: filled, projectYml: yml, doc: doc),
                       ["RELEASE-IDENTIFIERS.md doesn't give VOLT_STORE_TEAM's current value, ABCDE12345"], "the page not updated")
        XCTAssertEqual(Self.problems(xcconfig: filled + "VOLT_URL_SCHEME = volt2\n", projectYml: yml, doc: page),
                       ["VOLT_URL_SCHEME is set 2 times in Volt.xcconfig, not once"])
        let twice = try replacing(yml, "        CODE_SIGN_ENTITLEMENTS:", "        VOLT_BUNDLE_ID: com.example.other\n        CODE_SIGN_ENTITLEMENTS:")
        XCTAssertEqual(Self.problems(xcconfig: filled, projectYml: twice, doc: page), ["project.yml sets VOLT_BUNDLE_ID again"])
        let lower = Self.problems(xcconfig: try replacing(filled, "ALERTS = YES", "ALERTS = yes"), projectYml: yml, doc: page)
        XCTAssertTrue(lower.contains("VOLT_TIME_SENSITIVE_ALERTS is [\"yes\"], not YES or NO"), "\(lower)")
    }

    /// The Info.plists and entitlements spell no identifier: each comes from its variable.
    func testThePlistsReferToTheVariables() throws {
        for path in Self.plists {
            XCTAssertFalse(try Self.read(path).contains("com.jjricks"), "\(path) spells an identifier")
        }
        let app = try Self.read("App/Sources/Info.plist")
        for needed in ["<string>$(VOLT_BACKUP_UTI)</string>", "<string>$(VOLT_RIDES_UTI)</string>",
                       "<string>$(VOLT_MAINTENANCE_TASK_ID)</string>", "<string>$(VOLT_URL_SCHEME)</string>",
                       "<key>VoltURLScheme</key>", "<key>VoltAppGroup</key>\n\t<string>$(VOLT_APP_GROUP)</string>"] {
            XCTAssertTrue(app.contains(needed), "the app's Info.plist: \(needed)")
        }
        XCTAssertEqual(app.components(separatedBy: "$(VOLT_BACKUP_UTI)").count - 1, 2, "declared and opened")
        XCTAssertEqual(app.components(separatedBy: "$(VOLT_RIDES_UTI)").count - 1, 2, "declared and opened")
        let live = try Self.read("App/Live/Extension/Info.plist")
        XCTAssertTrue(live.contains("<key>VoltURLScheme</key>\n\t<string>$(VOLT_URL_SCHEME)</string>"), "the widgets' link")
        XCTAssertTrue(live.contains("<key>VoltAppGroup</key>\n\t<string>$(VOLT_APP_GROUP)</string>"))
    }

    /// The app's and the extension's Swift never spell the scheme, the task or the bundle ID.
    func testTheSwiftReadsThemBack() throws {
        let set = try Self.settings()
        let task = try XCTUnwrap(set["VOLT_MAINTENANCE_TASK_ID"]?.first), bundle = try XCTUnwrap(set["VOLT_BUNDLE_ID"]?.first)
        let scheme = try XCTUnwrap(set["VOLT_URL_SCHEME"]?.first)
        let forbidden = ["\"\(task)\"", "\"\(bundle)\"", "\"\(scheme)://", "\"\(scheme)\""]
        var files = 0
        for folder in ["App/Sources", "App/Live"] {
            let root = Self.ios.appendingPathComponent(folder)
            let walker = try XCTUnwrap(FileManager.default.enumerator(atPath: root.path))
            for case let path as String in walker where path.hasSuffix(".swift") {
                files += 1
                let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
                for literal in forbidden { XCTAssertFalse(text.contains(literal), "\(folder)/\(path) spells \(literal)") }
            }
        }
        XCTAssertGreaterThan(files, 100, "the app's sources were read")
    }

    /// The Time Sensitive copy of the app's entitlements is the plain one plus that one key, so the App Group can't
    /// drift between them.
    func testTheTimeSensitiveEntitlementsAddOnlyThatKey() throws {
        let plain = try Self.read("App/Sources/Volt.entitlements")
        let timeSensitive = try Self.read("App/Sources/Volt-TimeSensitive.entitlements")
        let key = "\t<key>com.apple.developer.usernotifications.time-sensitive</key>\n\t<true/>\n"
        XCTAssertFalse(plain.contains("time-sensitive"))
        XCTAssertEqual(timeSensitive.replacingOccurrences(of: key, with: ""), plain)
        let set = try Self.settings()
        XCTAssertEqual(set["VOLT_APP_ENTITLEMENTS_NO"], ["Sources/Volt.entitlements"])
        XCTAssertEqual(set["VOLT_APP_ENTITLEMENTS_YES"], ["Sources/Volt-TimeSensitive.entitlements"])
        XCTAssertTrue(try Self.read("App/project.yml").contains("CODE_SIGN_ENTITLEMENTS: $(VOLT_APP_ENTITLEMENTS_$(VOLT_TIME_SENSITIVE_ALERTS))"))
    }
}
