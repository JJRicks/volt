// The iPhone's version name script (ios/App/Config/version-name.sh), as tests/build-version-test.sh checks Android's
// build.sh: the dev marker and commit, the release flag, a dirty tree however git is told to hide it (untracked files
// with status.showUntrackedFiles=no, ignored build inputs, assume-unchanged and skip-worktree), and trees that aren't
// their own checkout. Temporary repositories only; no network. Runs wherever git and bash are (macOS, Linux).
#if os(macOS) || os(Linux)
import Foundation
import XCTest

final class VersionNameScriptTests: XCTestCase {
    private var work: URL!
    private let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../App/Config/version-name.sh").standardizedFileURL

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("volt-version-name-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        guard (try? run("/bin/bash", ["-c", "command -v git"], in: work))?.status == 0 else { throw XCTSkip("no git here") }
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: work) }

    @discardableResult
    private func run(_ tool: String, _ args: [String], in dir: URL, env: [String: String] = [:], errors: Bool = false) throws -> (status: Int32, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.currentDirectoryURL = dir
        var environment = ProcessInfo.processInfo.environment
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["HOME"] = work.path   // no global git config or excludes
        for (k, v) in env { environment[k] = v }
        p.environment = environment
        let out = Pipe()
        p.standardOutput = out
        p.standardError = errors ? out : FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private func git(_ dir: URL, _ args: String...) throws {
        let r = try run("/usr/bin/env", ["git", "-c", "user.name=test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
                                         "-c", "core.hooksPath=/dev/null"] + args, in: dir)
        XCTAssertEqual(r.status, 0, "git " + args.joined(separator: " "))
    }
    private func write(_ dir: URL, _ path: String, _ text: String) throws {
        let file = dir.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }
    /// A minimal Volt tree: an app source, a VoltKit source and a bundled resource.
    private func tree(_ dir: URL) throws {
        try write(dir, "ios/App/Sources/App.swift", "let app = 1\n")
        try write(dir, "ios/VoltKit/Sources/VoltKit/Kit.swift", "let kit = 1\n")
        try write(dir, "res/drawable-nodpi/photo.webp", "image")
        try write(dir, "about.txt", "volt\n")
    }
    /// The name the script gives this tree, or "FAIL" when it refuses.
    private func name(_ dir: URL, _ env: [String: String] = [:]) throws -> String {
        let r = try run("/bin/bash", [script.path, "--print"], in: dir,
                        env: ["SRCROOT": dir.appendingPathComponent("ios/App").path, "MARKETING_VERSION": "0.1.0"].merging(env) { $1 })
        return r.status == 0 ? r.out : "FAIL"
    }
    private func sha(_ dir: URL) throws -> String {
        try run("/usr/bin/env", ["git", "rev-parse", "--short=7", "HEAD"], in: dir).out
    }

    func testTheScriptIsHere() {
        XCTAssertTrue(FileManager.default.fileExists(atPath: script.path), script.path)
    }

    func testAnOwnCheckoutCleanAndDirty() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s, "a clean checkout")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "0"]), "0.1.0-dev+" + s)
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "a clean release build")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "yes"]), "FAIL", "other VOLT_RELEASE values are refused")
        XCTAssertEqual(try name(own, ["MARKETING_VERSION": "x"]), "FAIL", "a non-numeric version is refused")

        // A modified file, then an untracked one.
        try write(own, "about.txt", "edited\n")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "a release build refuses modified files")
        try git(own, "checkout", "-q", "--", "about.txt")
        try write(own, "notes.txt", "x")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "untracked files")
        try FileManager.default.removeItem(at: own.appendingPathComponent("notes.txt"))
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean again")

        // status.showUntrackedFiles=no hides an untracked source from a plain status, but the build still compiles it.
        try git(own, "config", "status.showUntrackedFiles", "no")
        try write(own, "ios/App/Sources/Untracked.swift", "let x = 1\n")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "an untracked source with showUntrackedFiles=no")
        try FileManager.default.removeItem(at: own.appendingPathComponent("ios/App/Sources/Untracked.swift"))
        try git(own, "config", "--unset", "status.showUntrackedFiles")

        // An ignored file the app is built from counts; an ignored file outside the build doesn't.
        try write(own, ".git/info/exclude", "*.json\n")
        try write(own, "ios/App/Sources/table.json", "{}")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "an ignored build input")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL")
        try FileManager.default.removeItem(at: own.appendingPathComponent("ios/App/Sources/table.json"))
        try write(own, "dist/report.json", "{}")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "an ignored file outside the build")
        try FileManager.default.removeItem(at: own.appendingPathComponent("dist"))
        // The developer's own signing settings, ignored as the app's .gitignore does, never count.
        try write(own, ".git/info/exclude", "*.json\n/ios/App/Config/Local.xcconfig\n")
        try write(own, "ios/App/Config/Local.xcconfig", "VOLT_DEV_TEAM = ABCDE12345\n")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "Local.xcconfig")
        try FileManager.default.removeItem(at: own.appendingPathComponent("ios/App/Config/Local.xcconfig"))

        // Index flags hide local edits from git status, but not from the input check.
        try git(own, "update-index", "--assume-unchanged", "ios/VoltKit/Sources/VoltKit/Kit.swift")
        try write(own, "ios/VoltKit/Sources/VoltKit/Kit.swift", "let kit = 2\n")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "an assume-unchanged edit")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL")
        try git(own, "update-index", "--no-assume-unchanged", "ios/VoltKit/Sources/VoltKit/Kit.swift")
        try git(own, "checkout", "-q", "--", "ios/VoltKit/Sources/VoltKit/Kit.swift")
        try git(own, "update-index", "--skip-worktree", "res/drawable-nodpi/photo.webp")
        try FileManager.default.removeItem(at: own.appendingPathComponent("res/drawable-nodpi/photo.webp"))
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "a skip-worktree deletion")
        try git(own, "update-index", "--no-skip-worktree", "res/drawable-nodpi/photo.webp")
        try git(own, "checkout", "-q", "--", "res/drawable-nodpi/photo.webp")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean once the flags are gone")
    }

    /// #1023 F01 and #1021 F01: the manifest build-number.sh reads its versionCode from, and the store flavour's drawings
    /// (scooter-art.sh), are build inputs too, so index flags can't hide a local edit to either from a release build.
    func testTheManifestAndTheStoreDrawingsAreInputs() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        let manifest = "<manifest\n    android:versionCode=\"67\">\n</manifest>\n"
        try write(own, "AndroidManifest.xml", manifest)
        try write(own, "store-art/res/drawable-nodpi/drawing.webp", "drawing")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "a clean release build")

        // An assume-unchanged edit to the versionCode: the build number would come from a code no commit has. (Each
        // file is put back by writing it: git checkout can take a same-size edit in the same second for unchanged.)
        try git(own, "update-index", "--assume-unchanged", "AndroidManifest.xml")
        try write(own, "AndroidManifest.xml", manifest.replacingOccurrences(of: "67", with: "68"))
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "an assume-unchanged manifest edit")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "a release build refuses it")
        try git(own, "update-index", "--no-assume-unchanged", "AndroidManifest.xml")
        try write(own, "AndroidManifest.xml", manifest)
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean once it's put back")

        // A drawing hidden with skip-worktree and deleted: the store build would ship without that model's picture.
        try git(own, "update-index", "--skip-worktree", "store-art/res/drawable-nodpi/drawing.webp")
        try FileManager.default.removeItem(at: own.appendingPathComponent("store-art/res/drawable-nodpi/drawing.webp"))
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "a skip-worktree deletion in store-art")
        try git(own, "update-index", "--no-skip-worktree", "store-art/res/drawable-nodpi/drawing.webp")
        try write(own, "store-art/res/drawable-nodpi/drawing.webp", "drawing")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean once it's put back")

        // An ignored extra drawing would be bundled too.
        try write(own, ".git/info/exclude", "*.webp\n")
        try write(own, "store-art/res/drawable-nodpi/extra.webp", "extra")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "an ignored file among the drawings")
        try FileManager.default.removeItem(at: own.appendingPathComponent("store-art/res/drawable-nodpi/extra.webp"))
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean again")
    }

    /// Every source the app and its extension are built from (project.yml's paths for the Volt and VoltLive targets, and
    /// the package's VoltKit and VoltBLE) is in the script's INPUTS, so a release build checks it. The privacy manifest
    /// and the asset catalog weren't, until this test.
    func testEveryAppSourceIsAnInput() throws {
        let ios = script.deletingLastPathComponent().appendingPathComponent("../..").standardizedFileURL
        let text = try String(contentsOf: script, encoding: .utf8)
        let list = try XCTUnwrap(text.range(of: #"\nINPUTS="[^"]*""#, options: .regularExpression), "INPUTS in the script")
        let inputs = text[list].dropFirst("\nINPUTS=\"".count).dropLast().split(whereSeparator: \.isWhitespace).map(String.init)
        XCTAssertTrue(inputs.contains("AndroidManifest.xml") && inputs.contains("store-art/res/drawable-nodpi"))
        func covered(_ path: String) -> Bool { inputs.contains { path == $0 || path.hasPrefix($0 + "/") } }
        /// A path as the repository names it, from one relative to `base` (a folder under ios/).
        func repoPath(_ path: String, from base: String) -> String {
            let root = URL(fileURLWithPath: "/volt", isDirectory: true)
            let full = root.appendingPathComponent("ios/" + base).appendingPathComponent(path).standardizedFileURL.path
            return String(full.dropFirst("/volt/".count))
        }

        let yml = try String(contentsOf: ios.appendingPathComponent("App/project.yml"), encoding: .utf8)
        var paths: [String] = []
        for target in ["  Volt:\n", "  VoltLive:\n"] {
            let start = try XCTUnwrap(yml.range(of: target), target)
            let rest = yml[start.upperBound...]
            let end = rest.range(of: #"\n  [A-Za-z]+:\n"#, options: .regularExpression)?.lowerBound ?? rest.endIndex
            for line in rest[..<end].split(separator: "\n") {
                let item = line.trimmingCharacters(in: .whitespaces)
                if item.hasPrefix("- path: ") { paths.append(repoPath(String(item.dropFirst("- path: ".count)), from: "App")) }
            }
        }
        XCTAssertGreaterThanOrEqual(paths.count, 12, "project.yml's source paths were read: \(paths)")
        let package = try String(contentsOf: ios.appendingPathComponent("Package.swift"), encoding: .utf8)
        for name in ["VoltKit", "VoltBLE"] {
            let decl = try XCTUnwrap(package.range(of: #"\.target\(name: "\#(name)"[^\n]*path: "[^"]+""#, options: .regularExpression), name)
            let path = try XCTUnwrap(package[decl].range(of: #"path: "[^"]+""#, options: .regularExpression))
            paths.append(repoPath(String(package[decl][path].dropFirst("path: \"".count).dropLast()), from: ""))
        }
        for path in paths { XCTAssertTrue(covered(path), "\(path) is built into the app but isn't in version-name.sh's INPUTS") }
    }

    /// A committed checkout whose ls-tree goes through a stand-in git: one that refuses `--format` (git before 2.36), or
    /// one whose ls-tree fails. Returns the checkout and the stand-in's PATH.
    private func wrapped(refusing rule: String) throws -> (URL, [String: String]) {
        let own = work.appendingPathComponent("own")
        try tree(own)
        // A resource with a non-ASCII name: ls-tree's path must read as find's.
        try write(own, "res/drawable-nodpi/r\u{00FC}ck.webp", "image")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let real = try run("/bin/bash", ["-c", "command -v git"], in: work).out
        let bin = work.appendingPathComponent("bin", isDirectory: true)
        try write(bin, "git", "#!/bin/bash\n" + rule + "\nexec '" + real + "' \"$@\"\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("git").path)
        return (own, ["PATH": bin.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")])
    }

    /// #906 r1 F01: the input check needs no git 2.36 (`ls-tree --format`): a clean tree reads clean with an older git.
    func testAnOlderGitStillReadsACleanTreeClean() throws {
        let (own, env) = try wrapped(refusing: "for a in \"$@\"; do case \"$a\" in --format*) echo \"unknown option\" >&2; exit 129;; esac; done")
        let s = try sha(own)
        XCTAssertEqual(try name(own, env), "0.1.0-dev+" + s)
        XCTAssertEqual(try name(own, env.merging(["VOLT_RELEASE": "1"]) { $1 }), "0.1.0")
    }

    /// A listing that fails is a failed check: dirty, and a release build refuses it; never an empty list read as clean.
    func testAFailedListingIsDirty() throws {
        let (own, env) = try wrapped(refusing: "[ \"$1\" = -C ] && [ \"$4\" = ls-tree -o \"$5\" = ls-tree ] && exit 128")
        let s = try sha(own)
        XCTAssertEqual(try name(own, env), "0.1.0-dev+" + s + "-dirty")
        XCTAssertEqual(try name(own, env.merging(["VOLT_RELEASE": "1"]) { $1 }), "FAIL")
    }

    /// #912 r1 F01: an unstaged case-only rename of a build input is a change, with core.ignorecase too (macOS's own
    /// setting), where git status says nothing and the index's spelling still hashes.
    func testACaseOnlyRenameIsDirty() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        try git(own, "config", "core.ignorecase", "true")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean before the rename")
        // Through a third name, as a case-insensitive file system needs.
        let dir = own.appendingPathComponent("ios/App/Sources")
        try FileManager.default.moveItem(at: dir.appendingPathComponent("App.swift"), to: dir.appendingPathComponent("tmp.swift"))
        try FileManager.default.moveItem(at: dir.appendingPathComponent("tmp.swift"), to: dir.appendingPathComponent("app.swift"))
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "App.swift renamed app.swift")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL")
        try FileManager.default.moveItem(at: dir.appendingPathComponent("app.swift"), to: dir.appendingPathComponent("tmp.swift"))
        try FileManager.default.moveItem(at: dir.appendingPathComponent("tmp.swift"), to: dir.appendingPathComponent("App.swift"))
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean once it's back")
    }

    /// Renames `from` to `to` through a third name, as a case-insensitive file system needs.
    private func rename(_ dir: URL, _ from: String, _ to: String) throws {
        let tmp = dir.appendingPathComponent("volt-rename-tmp")
        try FileManager.default.moveItem(at: dir.appendingPathComponent(from), to: tmp)
        try FileManager.default.moveItem(at: tmp, to: dir.appendingPathComponent(to))
    }
    /// What a refused release build prints (its error and the changes it found).
    private func refusal(_ dir: URL) throws -> String {
        try run("/bin/bash", [script.path, "--print"], in: dir,
                env: ["SRCROOT": dir.appendingPathComponent("ios/App").path, "MARKETING_VERSION": "0.1.0", "VOLT_RELEASE": "1"],
                errors: true).out
    }

    /// #937 F04: a release build refused for a case-only rename names the file, as git knows it and as it is on disk, and
    /// says what fixes it (git mv, or renaming it back), since a commit can't.
    func testARefusedCaseOnlyRenameNamesTheFile() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        try git(own, "config", "core.ignorecase", "true")
        try rename(own.appendingPathComponent("ios/App/Sources"), "App.swift", "app.swift")
        let words = try refusal(own)
        XCTAssertTrue(words.contains("ios/App/Sources/App.swift is renamed ios/App/Sources/app.swift on disk"), words)
        XCTAssertTrue(words.contains("git mv 'ios/App/Sources/App.swift' 'ios/App/Sources/app.swift', or rename it back"), words)
        XCTAssertTrue(words.contains("a case-only rename: git mv it, or rename it back"), words)
        try rename(own.appendingPathComponent("ios/App/Sources"), "app.swift", "App.swift")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0")
    }

    /// #937 F02: a case-only rename of an input given to find by its own name (ios/App/project.yml) or of an input
    /// directory (ios/App/Sources) is a change too: find reads the name from its directory, not as the script spells it.
    func testACaseOnlyRenameOfAnInputRootIsDirty() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try write(own, "ios/App/project.yml", "name: Volt\n")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        try git(own, "config", "core.ignorecase", "true")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0")
        let app = own.appendingPathComponent("ios/App")
        try rename(app, "project.yml", "Project.yml")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", "project.yml renamed Project.yml")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL")
        try rename(app, "Project.yml", "project.yml")
        try rename(app, "Sources", "sources")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "Sources renamed sources")
        try rename(app, "sources", "Sources")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean once both are back")
    }

    /// #937 F03: a case-only rename of a non-ASCII name is a change, whether the new name is stored composed or
    /// decomposed (as macOS's Finder may keep it) and whether the letter that changes is ASCII (R) or not (Ü); a name
    /// only stored decomposed, the same letters, is not.
    func testANonASCIICaseOnlyRenameIsDirty() throws {
        guard try run("/bin/bash", ["-c", "perl -MUnicode::Normalize -Mfeature=fc -e 1"], in: work).status == 0 else {
            throw XCTSkip("no perl Unicode::Normalize here: the script folds ASCII letters alone")
        }
        let own = work.appendingPathComponent("own")
        try tree(own)
        let composed = "r\u{00FC}ck.webp"
        try write(own, "res/drawable-nodpi/" + composed, "image")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        try git(own, "config", "core.ignorecase", "true")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0")
        let dir = own.appendingPathComponent("res/drawable-nodpi")
        for renamed in ["Ru\u{0308}ck.webp", "r\u{00DC}ck.webp", "R\u{00FC}ck.webp"] {
            try rename(dir, composed, renamed)
            XCTAssertEqual(try name(own), "0.1.0-dev+" + s + "-dirty", renamed.unicodeScalars.map { String($0.value, radix: 16) }.joined(separator: " "))
            XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL")
            try rename(dir, renamed, composed)
            XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0", "clean once it's back")
        }
    }

    /// #952 F01: without perl's Unicode::Normalize (a stand-in perl that fails), the ASCII fallback still catches a
    /// case-only rename, a name with a backslash included (awk -v would read "\\s" as an escape), and names it.
    func testTheFallbackCatchesARenameWithABackslash() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try write(own, "ios/App/Sources/Back\\slash.swift", "let b = 1\n")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        try git(own, "config", "core.ignorecase", "true")
        let bin = work.appendingPathComponent("bin", isDirectory: true)
        try write(bin, "perl", "#!/bin/sh\nexit 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("perl").path)
        let env = ["PATH": bin.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin")]
        XCTAssertEqual(try name(own, env.merging(["VOLT_RELEASE": "1"]) { $1 }), "0.1.0", "clean before the rename")
        try rename(own.appendingPathComponent("ios/App/Sources"), "Back\\slash.swift", "back\\slash.swift")
        XCTAssertEqual(try name(own, env.merging(["VOLT_RELEASE": "1"]) { $1 }), "FAIL", "the fallback sees the rename")
        let words = try run("/bin/bash", [script.path, "--print"], in: own,
                            env: env.merging(["SRCROOT": own.appendingPathComponent("ios/App").path, "MARKETING_VERSION": "0.1.0",
                                              "VOLT_RELEASE": "1"]) { $1 }, errors: true).out
        XCTAssertTrue(words.contains("ios/App/Sources/Back\\slash.swift is renamed ios/App/Sources/back\\slash.swift on disk"), words)
    }

    /// #937 F01: a committed name ending in a carriage return is hashed as itself, so a clean checkout reads clean.
    func testANameEndingInACarriageReturnReadsClean() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try write(own, "res/drawable-nodpi/photo2.webp\r", "image")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s)
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0")
        try write(own, "res/drawable-nodpi/photo2.webp\r", "edited")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL", "and its edit is still a change")
    }

    /// #912 r1 F03: .DS_Store is left out wherever it is, a directory whose name git would quote (a '"') included; the
    /// tracked file beside it is read as committed.
    func testDSStoreInAQuotedDirectoryIsLeftOut() throws {
        let own = work.appendingPathComponent("own")
        try tree(own)
        try write(own, "ios/App/Sources/a\"b/Quoted.swift", "let q = 1\n")
        try git(own, "init", "-q"); try git(own, "add", "-A"); try git(own, "commit", "-qm", "volt")
        let s = try sha(own)
        // Finder's file, ignored as a global excludes file would (git status doesn't show it).
        try write(own, ".git/info/exclude", ".DS_Store\n")
        try write(own, "ios/App/Sources/a\"b/.DS_Store", "finder")
        try write(own, "ios/App/Sources/.DS_Store", "finder")
        XCTAssertEqual(try name(own), "0.1.0-dev+" + s)
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "0.1.0")
        // The quoted directory's source still counts when it changes.
        try write(own, "ios/App/Sources/a\"b/Quoted.swift", "let q = 2\n")
        XCTAssertEqual(try name(own, ["VOLT_RELEASE": "1"]), "FAIL")
    }

    func testATreeThatIsntItsOwnCheckout() throws {
        // A source archive unpacked inside an unrelated repository, tracked or not: never that repository's commit.
        let outer = work.appendingPathComponent("outer")
        try FileManager.default.createDirectory(at: outer, withIntermediateDirectories: true)
        try git(outer, "init", "-q"); try git(outer, "commit", "-q", "--allow-empty", "-m", "outer")
        let src = outer.appendingPathComponent("volt-src")
        try tree(src)
        XCTAssertEqual(try name(src), "0.1.0-dev")
        XCTAssertEqual(try name(src, ["VOLT_RELEASE": "1"]), "0.1.0")
        try git(outer, "add", "-A"); try git(outer, "commit", "-qm", "vendored")
        XCTAssertEqual(try name(src), "0.1.0-dev", "vendored by another repository")
        // No git repository at all.
        let plain = work.appendingPathComponent("plain")
        try tree(plain)
        XCTAssertEqual(try name(plain, ["GIT_CEILING_DIRECTORIES": work.path]), "0.1.0-dev")
    }
}
#endif
