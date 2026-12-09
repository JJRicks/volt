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
    static func settings() throws -> [String: [String]] {
        var found: [String: [String]] = [:]
        for line in try read("App/Config/Volt.xcconfig").split(separator: "\n", omittingEmptySubsequences: false) {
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

    func testEachIsSetOnceAndListed() throws {
        let set = try Self.settings()
        let doc = try Self.read("RELEASE-IDENTIFIERS.md")
        for name in Self.identifiers {
            let values = try XCTUnwrap(set[name], "\(name) is set in Volt.xcconfig")
            XCTAssertEqual(values.count, 1, "\(name) is set once")
            XCTAssertTrue(doc.contains("`\(name)`"), "RELEASE-IDENTIFIERS.md lists \(name)")
            if let value = values.first, !value.isEmpty {
                XCTAssertTrue(doc.contains("`\(value)`"), "RELEASE-IDENTIFIERS.md gives \(name)'s current value, \(value)")
            }
        }
        XCTAssertEqual(set["VOLT_APP_GROUP"], ["group.$(VOLT_BUNDLE_ID)"], "the App Group follows the bundle ID")
        XCTAssertEqual(set["VOLT_TIME_SENSITIVE_ALERTS"], ["NO"], "off until the paid account's App ID has the capability")
        XCTAssertEqual(set["VOLT_STORE_BUNDLE_ID"], [""], "chosen by the owner; until then, archives use the development ID")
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
