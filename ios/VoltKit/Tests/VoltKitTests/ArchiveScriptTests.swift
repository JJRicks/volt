// The iPhone's release archive script (ios/Tools/archive.sh), up to the archive itself: where <out dir> goes (from the
// caller's directory, and never a new folder inside the checkout, #1023 F04) and the store flavour it always builds
// (VOLT_STORE_ART=1: our own drawings, no NAVEE photo; #1021). Stand-in xcodegen and xcodebuild record what they're
// asked and fail the archive, so nothing is built or signed. Temporary repositories only; no network. Runs wherever git
// and bash are (macOS, Linux).
#if os(macOS) || os(Linux)
import Foundation
import XCTest

final class ArchiveScriptTests: XCTestCase {
    private var work: URL!
    private static let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..")
        .standardizedFileURL

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("volt-archive-\(UUID().uuidString)", isDirectory: true)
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
        // What archive.sh reads from the environment before the build settings.
        for name in ["VOLT_STORE_ART", "VOLT_STORE_BUNDLE_ID", "VOLT_STORE_TEAM", "VOLT_RELEASE", "MARKETING_VERSION",
                     "PRODUCT_BUNDLE_IDENTIFIER", "DEVELOPMENT_TEAM", "JOBS", "KEEP_DERIVED_DATA", "PWD", "CDPATH"] {
            environment.removeValue(forKey: name)
        }
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["HOME"] = work.path   // no global git config
        for (k, v) in env { environment[k] = v }
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    private func git(_ dir: URL, _ args: String...) throws -> String {
        let r = try run("/usr/bin/env", ["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
                                         "-c", "core.hooksPath=/dev/null", "-c", "init.defaultBranch=main"] + args, in: dir)
        XCTAssertEqual(r.status, 0, "git " + args.joined(separator: " "))
        return r.out
    }
    private func write(_ dir: URL, _ path: String, _ text: String, executable: Bool = false) throws {
        let file = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
    }

    /// A committed checkout holding archive.sh and the two scripts it runs (versionCode 5, so build 500000), and the
    /// stand-in tools outside it, in work/bin.
    private func checkout() throws -> URL {
        let repo = work.appendingPathComponent("repo", isDirectory: true)
        for path in ["Tools/archive.sh", "App/Config/version-name.sh", "App/Config/build-number.sh"] {
            try write(repo, "ios/" + path, try String(contentsOf: Self.ios.appendingPathComponent(path), encoding: .utf8), executable: true)
        }
        try write(repo, "AndroidManifest.xml", "<manifest\n    android:versionCode=\"5\">\n</manifest>\n")
        _ = try git(repo, "init", "-q"); _ = try git(repo, "add", "-A"); _ = try git(repo, "commit", "-qm", "volt")
        try write(work, "bin/xcodegen", "#!/bin/bash\nexit 0\n", executable: true)
        try write(work, "bin/xcodebuild", """
            #!/bin/bash
            printf '%s\\n' "$*" >> "$STUB_DIR/calls"
            case " $* " in
                *" -showBuildSettings "*)
                    printf '    MARKETING_VERSION = 1.2.3\\n    PRODUCT_BUNDLE_IDENTIFIER = com.example.test\\n'; exit 0 ;;
            esac
            printf '%s\\n' "$@" > "$STUB_DIR/args"
            echo "error: the stand-in xcodebuild builds nothing"
            exit 65

            """, executable: true)
        return repo
    }

    /// archive.sh run from `cwd` with `args`: its exit status and output, and the stand-in archive's arguments (nil if
    /// xcodebuild was never asked to archive) and how many times xcodebuild ran at all.
    private func archive(_ repo: URL, _ args: [String], from cwd: URL, env: [String: String] = [:]) throws
        -> (status: Int32, out: String, args: [String]?, calls: Int) {
        let stubs = work.appendingPathComponent("bin").path
        try? FileManager.default.removeItem(at: work.appendingPathComponent("calls"))
        try? FileManager.default.removeItem(at: work.appendingPathComponent("args"))
        let r = try run("/bin/bash", [repo.appendingPathComponent("ios/Tools/archive.sh").path] + args, in: cwd,
                        env: ["PATH": stubs + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"),
                              "STUB_DIR": work.path].merging(env) { $1 })
        let argsText = try? String(contentsOf: work.appendingPathComponent("args"), encoding: .utf8)
        let calls = (try? String(contentsOf: work.appendingPathComponent("calls"), encoding: .utf8))?
            .split(separator: "\n").count ?? 0
        return (r.status, r.out, argsText.map { $0.split(separator: "\n").map(String.init) }, calls)
    }
    private func value(after flag: String, in args: [String]?) -> String? {
        guard let args, let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }
    /// Nothing new in the checkout, ignored files included.
    private func assertUntouched(_ repo: URL, _ message: String, line: UInt = #line) throws {
        XCTAssertEqual(try git(repo, "status", "--porcelain", "--untracked-files=all", "--ignored"), "", message, line: line)
    }

    func testTheScriptIsHere() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: Self.ios.appendingPathComponent("Tools/archive.sh").path))
    }

    /// A relative <out dir> is the caller's, not ios/App's (archive.sh changes directory to run xcodegen).
    func testTheOutDirIsFromTheCallersDirectory() throws {
        let repo = try checkout()
        let caller = work.appendingPathComponent("caller", isDirectory: true)
        try FileManager.default.createDirectory(at: caller, withIntermediateDirectories: true)
        let r = try archive(repo, ["--unsigned", "rel/out"], from: caller)
        XCTAssertNotEqual(r.status, 0, "the stand-in fails the archive")
        XCTAssertTrue(r.out.contains("the archive failed"), r.out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: caller.appendingPathComponent("rel/out/archive.log").path), r.out)
        XCTAssertTrue(value(after: "-archivePath", in: r.args)?.hasSuffix("/caller/rel/out/Volt.xcarchive") == true, "\(r.args ?? [])")
        try assertUntouched(repo, "nothing in the checkout")
    }

    /// A new folder inside the checkout is refused before anything runs, however it's spelled: relative from inside it,
    /// with "..", absolute, through a symlink, or deeper than any folder that exists yet.
    func testAnOutDirInsideTheCheckoutIsRefusedUpFront() throws {
        let repo = try checkout()
        let link = work.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        let cases: [(URL, String)] = [(repo, "dist"), (repo.appendingPathComponent("ios/App"), "dist"),
                                      (repo.appendingPathComponent("ios"), "../dist"), (work, "repo/ios/App/x"),
                                      (work, repo.path + "/deep/new/x"), (work, "link/dist"), (work, "link/ios/Tools/x")]
        for (cwd, out) in cases {
            let r = try archive(repo, ["--unsigned", out], from: cwd)
            XCTAssertNotEqual(r.status, 0, out)
            XCTAssertTrue(r.out.contains("outside the checkout"), "\(out): \(r.out)")
            XCTAssertEqual(r.calls, 0, "\(out): refused before xcodebuild runs")
            try assertUntouched(repo, out)
        }
        // A folder beside the checkout is fine, through the same symlink's parent too.
        let r = try archive(repo, ["--unsigned", "link/../beside"], from: work)
        XCTAssertNotNil(r.args, r.out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: work.appendingPathComponent("beside/archive.log").path), r.out)
    }

    /// With no <out dir>, the archive goes to ios/App/build/release/<version>-<build number> (ignored by git).
    func testTheDefaultOutDirIsTheBuildFolder() throws {
        let repo = try checkout()
        let r = try archive(repo, ["--unsigned"], from: work)
        XCTAssertTrue(value(after: "-archivePath", in: r.args)?.hasSuffix("/repo/ios/App/build/release/1.2.3-500000/Volt.xcarchive") == true,
                      "\(r.args ?? []) \(r.out)")
    }

    /// Every archive is the store flavour: our own drawings, no NAVEE photo. Asking for another is refused, not ignored.
    func testEveryArchiveIsTheStoreFlavour() throws {
        let repo = try checkout()
        for env in [[:], ["VOLT_STORE_ART": "1"], ["VOLT_STORE_ART": ""]] {
            let r = try archive(repo, ["--unsigned", work.appendingPathComponent("out-\(env["VOLT_STORE_ART"] ?? "unset")").path],
                                from: work, env: env)
            XCTAssertTrue(r.args?.contains("VOLT_STORE_ART=1") == true, "\(env): \(r.args ?? []) \(r.out)")
            XCTAssertTrue(r.args?.contains("VOLT_RELEASE=1") == true)
        }
        for asked in ["0", "yes"] {
            let r = try archive(repo, ["--unsigned", work.appendingPathComponent("out-\(asked)").path], from: work,
                                env: ["VOLT_STORE_ART": asked])
            XCTAssertNotEqual(r.status, 0, asked)
            XCTAssertTrue(r.out.contains("VOLT_STORE_ART"), r.out)
            XCTAssertEqual(r.calls, 0, "refused before xcodebuild runs")
        }
    }
}
#endif
