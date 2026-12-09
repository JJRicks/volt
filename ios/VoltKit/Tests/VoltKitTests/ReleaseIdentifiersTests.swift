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

    /// The "Current value" cells of RELEASE-IDENTIFIERS.md's table, by the variable in each row's first cell.
    static func currentValueCells(_ doc: String) -> [String: [String]] {
        var cells: [String: [String]] = [:]
        for line in doc.split(separator: "\n") where line.hasPrefix("| `") {
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count > 2, parts[1].count > 2, parts[1].hasPrefix("`"), parts[1].hasSuffix("`") else { continue }
            cells[String(parts[1].dropFirst().dropLast()), default: []].append(parts[2])
        }
        return cells
    }

    /// What's wrong with these settings (Volt.xcconfig, project.yml) and this page (RELEASE-IDENTIFIERS.md): each
    /// identifier is set exactly once, in Volt.xcconfig and not again in project.yml, and the page's table has one row
    /// for it whose Current value begins with its value in backticks, or with "empty" while it's empty (its own row's
    /// cell: the page gives `YES` and an example bundle ID elsewhere, #1033 F02). No identifier's value is pinned
    /// (#1023 F05): the owner fills in the store ones as the page says.
    static func problems(xcconfig: String, projectYml: String, doc: String) -> [String] {
        let set = settings(xcconfig), rows = currentValueCells(doc)
        var found: [String] = []
        let yml = projectYml.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for name in identifiers {
            let values = set[name] ?? [], cells = rows[name] ?? []
            if values.count != 1 { found.append("\(name) is set \(values.count) times in Volt.xcconfig, not once") }
            if yml.contains(where: { $0.hasPrefix(name + ":") }) { found.append("project.yml sets \(name) again") }
            if cells.count != 1 { found.append("RELEASE-IDENTIFIERS.md's table lists \(name) \(cells.count) times, not once") }
            if let value = values.first, let cell = cells.first, cells.count == 1,
               !cell.hasPrefix(value.isEmpty ? "empty" : "`\(value)`") {
                found.append("RELEASE-IDENTIFIERS.md's \(name) row doesn't begin with its current value, \(value.isEmpty ? "empty" : value)")
            }
        }
        if set["VOLT_APP_GROUP"] != ["group.$(VOLT_BUNDLE_ID)"] { found.append("the App Group doesn't follow the bundle ID") }
        // The entitlements switch (VOLT_APP_ENTITLEMENTS_$(VOLT_TIME_SENSITIVE_ALERTS)) knows only these two.
        if let alerts = set["VOLT_TIME_SENSITIVE_ALERTS"], alerts != ["NO"], alerts != ["YES"] {
            found.append("VOLT_TIME_SENSITIVE_ALERTS is \(alerts), not YES or NO")
        }
        return found
    }

    /// The real files: holds for whatever values the owner fills in, as long as the table gives them too.
    func testEachIsSetOnceAndListed() throws {
        XCTAssertEqual(Self.problems(xcconfig: try Self.read("App/Config/Volt.xcconfig"), projectYml: try Self.read("App/project.yml"),
                                     doc: try Self.read("RELEASE-IDENTIFIERS.md")), [])
    }

    // A Volt.xcconfig, project.yml and RELEASE-IDENTIFIERS.md made up here in the real ones' shape, so the drift test
    // doesn't depend on the values the real files hold today: the owner fills in the store ones (#1033 F03). Each
    // identifier: its value in Volt.xcconfig, and its "Current value" cell in the page's table.
    static let madeUp: [(name: String, value: String, cell: String)] = [
        ("VOLT_STORE_BUNDLE_ID", "", "empty (archives fall back to `VOLT_BUNDLE_ID` = `com.example.volt.dev`)"),
        ("VOLT_STORE_TEAM", "", "empty (archives fall back to `VOLT_DEV_TEAM`)"),
        ("VOLT_BUNDLE_ID", "com.example.volt.dev", "`com.example.volt.dev`"),
        ("VOLT_APP_GROUP", "group.$(VOLT_BUNDLE_ID)", "`group.$(VOLT_BUNDLE_ID)` (so `group.<store bundle ID>` in a store archive)"),
        ("VOLT_MAINTENANCE_TASK_ID", "com.example.volt.check", "`com.example.volt.check`"),
        ("VOLT_BACKUP_UTI", "com.example.volt.backup", "`com.example.volt.backup`"),
        ("VOLT_RIDES_UTI", "com.example.volt.rides", "`com.example.volt.rides`"),
        ("VOLT_URL_SCHEME", "volt", "`volt`"),
        ("VOLT_TIME_SENSITIVE_ALERTS", "NO", "`NO`"),
    ]
    static var madeUpXcconfig: String {
        var text = "// Made up for ReleaseIdentifiersTests.\nVOLT_STORE_ART = 0\n"
        for (name, value, _) in madeUp { text += value.isEmpty ? "\(name) =\n" : "\(name) = \(value)\n" }
        return text + "\n#include? \"Local.xcconfig\"\n\nPRODUCT_BUNDLE_IDENTIFIER = $(VOLT_BUNDLE_ID)\n"
    }
    static let madeUpYml = """
        name: Volt
        targets:
          Volt:
            settings:
              base:
                # VOLT_TIME_SENSITIVE_ALERTS picks the entitlements.
                CODE_SIGN_ENTITLEMENTS: $(VOLT_APP_ENTITLEMENTS_$(VOLT_TIME_SENSITIVE_ALERTS))

        """
    /// The page also gives the example bundle ID and `YES` outside the table rows' value cells, as the real one does,
    /// so only the row's own cell can show a value is current (#1033 F02).
    static var madeUpPage: String {
        var text = """
            # Made up for ReleaseIdentifiersTests

            "LLC namespace": for example `com.example-llc.volt`.

            | Variable | Current value | Tied to | If it moves |
            |---|---|---|---|

            """
        for (name, _, cell) in madeUp {
            let after = name == "VOLT_TIME_SENSITIVE_ALERTS" ? "Set `YES` once the App ID has the capability." : "Something."
            text += "| `\(name)` | \(cell) | Something. | \(after) |\n"
        }
        return text + "\n## Not in Volt.xcconfig\n\n- `com.example.volt.owner-key`\n"
    }

    /// RELEASE-IDENTIFIERS.md's own steps (the store bundle ID and team filled in, Time Sensitive switched on, and the
    /// page's table updated to match) still pass; a second assignment, one in project.yml, a row missing or doubled,
    /// or a row whose Current value is stale doesn't. On the made-up files above, never the real ones.
    func testTheOwnersStepsPassAndDriftDoesnt() throws {
        let xcconfig = Self.madeUpXcconfig, yml = Self.madeUpYml, doc = Self.madeUpPage
        func replacing(_ text: String, _ from: String, _ to: String) -> String {
            XCTAssertEqual(text.components(separatedBy: from).count, 2, from)
            return text.replacingOccurrences(of: from, with: to)
        }
        func problems(_ xcconfig: String, _ yml: String, _ doc: String) -> [String] {
            Self.problems(xcconfig: xcconfig, projectYml: yml, doc: doc)
        }
        func stale(_ name: String, _ value: String) -> String {
            "RELEASE-IDENTIFIERS.md's \(name) row doesn't begin with its current value, \(value)"
        }
        XCTAssertEqual(problems(xcconfig, yml, doc), [], "as made up")

        var filled = replacing(xcconfig, "\nVOLT_STORE_BUNDLE_ID =\n", "\nVOLT_STORE_BUNDLE_ID = com.example-llc.volt\n")
        filled = replacing(filled, "\nVOLT_STORE_TEAM =\n", "\nVOLT_STORE_TEAM = ABCDE12345\n")
        filled = replacing(filled, "\nVOLT_TIME_SENSITIVE_ALERTS = NO\n", "\nVOLT_TIME_SENSITIVE_ALERTS = YES\n")
        var page = replacing(doc, "| `VOLT_STORE_BUNDLE_ID` | empty (archives fall back to `VOLT_BUNDLE_ID` = `com.example.volt.dev`) |",
                             "| `VOLT_STORE_BUNDLE_ID` | `com.example-llc.volt` |")
        page = replacing(page, "| `VOLT_STORE_TEAM` | empty (archives fall back to `VOLT_DEV_TEAM`) |", "| `VOLT_STORE_TEAM` | `ABCDE12345` |")
        page = replacing(page, "| `VOLT_TIME_SENSITIVE_ALERTS` | `NO` |", "| `VOLT_TIME_SENSITIVE_ALERTS` | `YES` |")
        XCTAssertEqual(problems(filled, yml, page), [], "the owner's documented steps")

        // The table not updated: every stale row, though the page gives the example bundle ID and `YES` elsewhere.
        XCTAssertEqual(problems(filled, yml, doc), [stale("VOLT_STORE_BUNDLE_ID", "com.example-llc.volt"),
                                                    stale("VOLT_STORE_TEAM", "ABCDE12345"),
                                                    stale("VOLT_TIME_SENSITIVE_ALERTS", "YES")], "the table not updated")
        let alertsOnly = replacing(xcconfig, "ALERTS = NO", "ALERTS = YES")
        XCTAssertEqual(problems(alertsOnly, yml, doc), [stale("VOLT_TIME_SENSITIVE_ALERTS", "YES")], "a stale NO row")
        // And back: the store values emptied again while the table still gives them.
        XCTAssertEqual(problems(xcconfig, yml, page), [stale("VOLT_STORE_BUNDLE_ID", "empty"), stale("VOLT_STORE_TEAM", "empty"),
                                                       stale("VOLT_TIME_SENSITIVE_ALERTS", "NO")], "the values taken out")

        XCTAssertEqual(problems(filled + "VOLT_URL_SCHEME = volt2\n", yml, page),
                       ["VOLT_URL_SCHEME is set 2 times in Volt.xcconfig, not once"])
        let twice = replacing(yml, "        CODE_SIGN_ENTITLEMENTS:", "        VOLT_BUNDLE_ID: com.example.other\n        CODE_SIGN_ENTITLEMENTS:")
        XCTAssertEqual(problems(filled, twice, page), ["project.yml sets VOLT_BUNDLE_ID again"])
        let noRow = replacing(page, "| `VOLT_URL_SCHEME` | `volt` | Something. | Something. |\n", "")
        XCTAssertEqual(problems(filled, yml, noRow), ["RELEASE-IDENTIFIERS.md's table lists VOLT_URL_SCHEME 0 times, not once"])
        let twoRows = page + "| `VOLT_URL_SCHEME` | `volt` | Again. |\n"
        XCTAssertEqual(problems(filled, yml, twoRows), ["RELEASE-IDENTIFIERS.md's table lists VOLT_URL_SCHEME 2 times, not once"])
        let lower = problems(replacing(filled, "ALERTS = YES", "ALERTS = yes"), yml, page)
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
