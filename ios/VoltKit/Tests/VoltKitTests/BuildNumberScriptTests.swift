// The iPhone's build number script (ios/App/Config/build-number.sh): CFBundleVersion is Android's versionCode × 100000
// plus the commits since the commit that set that versionCode, so it rises with every later commit and across every
// versionCode bump (App Store Connect refuses a build number it has seen). A release build refuses a tree it can't
// count (no git, a shallow clone, no versionCode). Temporary repositories only; no network. Runs wherever git and bash
// are (macOS, Linux).
#if os(macOS) || os(Linux)
import Foundation
import XCTest

final class BuildNumberScriptTests: XCTestCase {
    private var work: URL!
    private static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")
    private let script = BuildNumberScriptTests.ios.appendingPathComponent("App/Config/build-number.sh").standardizedFileURL

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("volt-build-number-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        guard (try? run("/bin/bash", ["-c", "command -v git"], in: work))?.status == 0 else { throw XCTSkip("no git here") }
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: work) }

    @discardableResult
    private func run(_ tool: String, _ args: [String], in dir: URL, env: [String: String] = [:]) throws -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = dir
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["HOME"] = work.path   // no global git config
        for (k, v) in env { environment[k] = v }
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private func git(_ dir: URL, _ args: String...) throws {
        let r = try run("/usr/bin/env", ["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
                                         "-c", "core.hooksPath=/dev/null", "-c", "init.defaultBranch=main"] + args, in: dir)
        XCTAssertEqual(r.status, 0, "git " + args.joined(separator: " "))
    }
    private func write(_ dir: URL, _ path: String, _ text: String) throws {
        let file = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    private func manifest(_ dir: URL, code: Int) throws {
        try write(dir, "AndroidManifest.xml", """
            <manifest xmlns:android="http://schemas.android.com/apk/res/android"
                package="com.jjricks.volt"
                android:versionCode="\(code)"
                android:versionName="2.0.\(code)">
            </manifest>

            """)
    }
    /// One more commit on the current branch.
    private func commit(_ dir: URL, _ note: String) throws {
        try write(dir, "notes/\(note).txt", note)
        try git(dir, "add", "-A"); try git(dir, "commit", "-qm", note)
    }
    /// A checkout with the manifest at `code` in its first commit.
    private func checkout(code: Int = 5) throws -> URL {
        let own = work.appendingPathComponent("own")
        try manifest(own, code: code)
        try write(own, "ios/App/Sources/App.swift", "let app = 1\n")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        return own
    }
    /// The number the script gives this tree, "" when it gives none, or "FAIL" when it refuses.
    private func number(_ dir: URL, _ env: [String: String] = [:]) throws -> String {
        let r = try run("/bin/bash", [script.path, "--print"], in: dir,
                        env: ["SRCROOT": dir.appendingPathComponent("ios/App").path].merging(env) { $1 })
        return r.status == 0 ? r.out : "FAIL"
    }

    func testTheScriptIsHere() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: script.path), script.path)
    }

    func testTheNumberIsTheVersionCodeThenTheCommitsSinceItsBump() throws {
        let own = try checkout(code: 5)
        XCTAssertEqual(try number(own), "500000", "the commit that set versionCode 5")
        XCTAssertEqual(try number(own, ["VOLT_RELEASE": "1"]), "500000", "a release build counts the same")
        try commit(own, "a"); try commit(own, "b")
        XCTAssertEqual(try number(own), "500002")
        // An edit elsewhere in the manifest isn't a bump.
        try write(own, "AndroidManifest.xml", try String(contentsOf: own.appendingPathComponent("AndroidManifest.xml"), encoding: .utf8)
            .replacingOccurrences(of: "package=", with: "android:label=\"Volt\"\n    package="))
        try git(own, "add", "-A"); try git(own, "commit", "-qm", "label")
        XCTAssertEqual(try number(own), "500003")
        // A local edit doesn't change it: the number is HEAD's.
        try write(own, "ios/App/Sources/App.swift", "let app = 2\n")
        XCTAssertEqual(try number(own), "500003")
        XCTAssertEqual(try number(own, ["VOLT_RELEASE": "yes"]), "FAIL", "other VOLT_RELEASE values are refused")
    }

    /// Every later commit gets a higher number: along the branch, at a bump (the counter starts again under a higher
    /// versionCode), and at merges, including one that brings in a long branch started before the bump.
    func testEveryLaterCommitRises() throws {
        let own = try checkout(code: 66)
        var seen = [try number(own)]
        for i in 0..<3 { try commit(own, "main-\(i)"); seen.append(try number(own)) }
        // A side branch started here, before the bump, with more commits than main has since the bump.
        try git(own, "branch", "side")
        try commit(own, "main-3"); seen.append(try number(own))
        try manifest(own, code: 67); try git(own, "add", "-A"); try git(own, "commit", "-qm", "bump to 67")
        seen.append(try number(own))
        XCTAssertEqual(seen.last, "6700000", "the bump commit itself")
        try git(own, "checkout", "-q", "side")
        for i in 0..<6 { try commit(own, "side-\(i)") }
        XCTAssertEqual(try number(own), "6600009", "the side branch still counts under 66")
        try git(own, "checkout", "-q", "main")
        try commit(own, "main-4"); seen.append(try number(own))
        try git(own, "merge", "-q", "--no-ff", "--no-edit", "side"); seen.append(try number(own))
        XCTAssertEqual(seen.last, "6700008", "the merge counts the side branch's 6 commits, main-4 and itself")
        try commit(own, "main-5"); seen.append(try number(own))
        try manifest(own, code: 68); try git(own, "add", "-A"); try git(own, "commit", "-qm", "bump to 68")
        seen.append(try number(own))
        let numbers = seen.compactMap { Int($0) }
        XCTAssertEqual(numbers.count, seen.count, "all numeric: \(seen)")
        XCTAssertEqual(numbers, numbers.sorted(), "\(seen)")
        XCTAssertEqual(Set(numbers).count, numbers.count, "strictly rising: \(seen)")
    }

    /// #1023 F02: the bump is the commit that set the versionCode attribute to its value. Text quoting it elsewhere (a
    /// comment) isn't one, and neither is an edit to the attribute's line that keeps the value (a re-indent).
    func testOnlyTheAttributesValueMakesABump() throws {
        let own = try checkout(code: 67)
        for i in 0..<3 { try commit(own, "c\(i)") }
        XCTAssertEqual(try number(own), "6700003")
        let path = own.appendingPathComponent("AndroidManifest.xml")
        func edit(_ from: String, _ to: String, _ message: String) throws {
            let text = try String(contentsOf: path, encoding: .utf8)
            XCTAssertTrue(text.contains(from), message)
            try Data(text.replacingOccurrences(of: from, with: to).utf8).write(to: path)
            try git(own, "add", "-A"); try git(own, "commit", "-qm", message)
        }
        // A comment quoting the attribute, on a line of its own and on the attribute's own line.
        try edit("<manifest ", "<!-- RELEASING.md: android:versionCode=\"67\" is 2.0.67 -->\n<manifest ", "a comment")
        XCTAssertEqual(try number(own), "6700004", "a comment quoting the attribute isn't a bump")
        try edit("</manifest>", "    <!--\n    android:versionCode=\"67\"\n    -->\n</manifest>", "a block comment")
        XCTAssertEqual(try number(own), "6700005", "nor is one in a comment of its own lines")
        // The attribute's own line re-indented, its value kept.
        try edit("    android:versionCode=\"67\"\n    android:versionName", "  android:versionCode=\"67\"\n    android:versionName", "re-indent")
        XCTAssertEqual(try number(own), "6700006", "a re-indented attribute isn't a bump")
        XCTAssertEqual(try number(own, ["VOLT_RELEASE": "1"]), "6700006")
        // #1033 r1 F01: a commented-out attribute with spaces around '=', on its own line above <manifest>, is neither
        // read as the code (it comes first) nor taken for a bump to 66.
        try edit("<manifest ", "<!--\n    android:versionCode = \"66\"\n-->\n<manifest ", "a spaced comment")
        XCTAssertEqual(try number(own), "6700007", "a spaced, commented-out attribute isn't the code")
        XCTAssertEqual(try number(own, ["VOLT_RELEASE": "1"]), "6700007")
        // A real bump still is.
        try edit("android:versionCode=\"67\"\n    android:versionName", "android:versionCode=\"68\"\n    android:versionName", "bump to 68")
        XCTAssertEqual(try number(own), "6800000", "the bump to 68")
        try commit(own, "after")
        XCTAssertEqual(try number(own), "6800001")
    }

    /// A release build needs the whole history and the manifest; a development build falls back instead of failing.
    func testAReleaseRefusesWhatItCantCount() throws {
        let own = try checkout(code: 5)
        for i in 0..<3 { try commit(own, "c\(i)") }
        XCTAssertEqual(try number(own, ["VOLT_RELEASE": "1"]), "500003")

        // A shallow clone (as CI's checkout) can't count the commits since the bump.
        let shallow = work.appendingPathComponent("shallow")
        try git(work, "clone", "-q", "--depth", "1", "file://" + own.path, shallow.path)
        XCTAssertEqual(try number(shallow, ["VOLT_RELEASE": "1"]), "FAIL", "a shallow clone")
        XCTAssertNotNil(Int(try number(shallow)), "a development build still gets a number")

        // A source archive (no git): versionCode alone for development, refused for release.
        let archive = work.appendingPathComponent("archive")
        try manifest(archive, code: 5)
        try write(archive, "ios/App/Sources/App.swift", "let app = 1\n")
        XCTAssertEqual(try number(archive), "500000")
        XCTAssertEqual(try number(archive, ["VOLT_RELEASE": "1"]), "FAIL", "no git")

        // No manifest (an archive of ios/ only): development keeps the project's placeholder, release refuses.
        try FileManager.default.removeItem(at: archive.appendingPathComponent("AndroidManifest.xml"))
        XCTAssertEqual(try number(archive), "", "nothing to write")
        XCTAssertEqual(try number(archive, ["VOLT_RELEASE": "1"]), "FAIL", "no versionCode")
    }

    /// Both bundles get the number at every build: the app and its widget extension must carry the same CFBundleVersion.
    func testTheAppAndTheExtensionRunIt() throws {
        let yml = try String(contentsOf: Self.ios.appendingPathComponent("App/project.yml"), encoding: .utf8)
        for target in ["  Volt:\n", "  VoltLive:\n"] {
            let start = try XCTUnwrap(yml.range(of: target), target)
            let rest = yml[start.upperBound...]
            let end = rest.range(of: #"\n  [A-Za-z]+:\n"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
            XCTAssertTrue(rest[..<end].contains("Config/build-number.sh"), "\(target) runs build-number.sh")
        }
    }

    /// The repository's own manifest gives a number in range: versionCode below 21475 keeps it under 2^31.
    func testTheRealVersionCodeFits() throws {
        let text = try String(contentsOf: Self.ios.appendingPathComponent("../AndroidManifest.xml"), encoding: .utf8)
        let code = try XCTUnwrap(text.range(of: #"android:versionCode="(\d+)""#, options: .regularExpression).map { Int(String(text[$0]).filter(\.isNumber)) } ?? nil)
        XCTAssertLessThan(code * 100_000 + 99_999, Int(Int32.max))
    }
}
#endif
