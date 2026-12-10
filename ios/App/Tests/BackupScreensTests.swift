// Back up & restore driven through its page's state (BackupFlow), against the app's real stores in a temporary
// container: Android's own backup file (ios/Parity/backup-v1.json's complete.voltbackup, written by BackupTestStore.rich:
// scooters a… with owner key ABCDEF012345 and b…, every namespace, 3 rides, 2 charges, history, layouts), chosen,
// unlocked, reviewed and applied as Add and as Replace everything; every refusal and way back; leaving midway; a backup
// written and saved or cancelled; keys never outside the Keychain double. The worker runs inline: no real time.
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class BackupScreensTests: XCTestCase {
    static let password = "a long backup password"
    static let keyA = "ABCDEF012345", keyC = "0C0C0C0C0C0C"
    static let A = "A0000000-0000-4000-8000-00000000000A", B = "B0000000-0000-4000-8000-00000000000B"
    private var root: URL!
    private var suites: [String] = []

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-backup-screens-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        for s in suites { UserDefaults().removePersistentDomain(forName: s) }
        try? FileManager.default.removeItem(at: root)
    }

    struct Phone { let storage: AppBackupStorage; let secrets: InMemorySecretBackend; let defaults: UserDefaults; let suite: String }

    func phone(_ name: String, versionCode: Int32 = 36, secrets: InMemorySecretBackend = InMemorySecretBackend(), suite: String? = nil,
               layouts: DashboardLayoutReader = FixtureLayoutReader()) throws -> Phone {
        let suite = suite ?? "volt-backup-screens-" + UUID().uuidString
        suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let storage = try AppBackupStorage(root: root.appendingPathComponent(name), defaults: defaults,
                                           scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults)), secrets: secrets,
                                           versionCode: versionCode, history: FixtureHistoryDatabase(), layouts: layouts)
        return Phone(storage: storage, secrets: secrets, defaults: defaults, suite: suite)
    }
    func flow(_ p: Phone, _ mode: BackupFlow.Mode, preselect: String? = nil) -> BackupFlow {
        let f = BackupFlow(mode: mode, storage: p.storage, preselect: preselect, folder: root.appendingPathComponent("session-" + UUID().uuidString))
        f.worker = { $0() }
        f.toMain = { $0() }
        return f
    }
    /// The flow is made with the real queue (its init may count on it); inline from here on.
    func backUpFlow(_ p: Phone, preselect: String? = nil) -> BackupFlow {
        let f = BackupFlow(mode: .backUp, storage: p.storage, preselect: preselect, folder: root.appendingPathComponent("session-" + UUID().uuidString))
        let done = expectation(description: "counted")
        let watch = f.$page.sink { if $0 == .backUp || $0 == .ended { done.fulfill() } }
        wait(for: [done], timeout: 30)
        watch.cancel()
        // The count's own bookkeeping comes back to the main queue after its page: let it land, or the flow stays
        // "running" and refuses Close (seen on CI).
        let deadline = Date().addingTimeInterval(30)
        while f.running && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertFalse(f.running)
        f.worker = { $0() }
        f.toMain = { $0() }
        return f
    }

    static let fixtures: [String: Data] = {
        let json = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Parity/backup-v1.json")
        let object = try! JSONSerialization.jsonObject(with: Data(contentsOf: json)) as! [String: Any]
        var result: [String: Data] = [:]
        for f in object["files"] as! [[String: Any]] where (f["versionCode"] as! Int) == 36 || result[f["name"] as! String] == nil {
            result[f["name"] as! String] = Data(base64Encoded: f["base64"] as! String)!
        }
        return result
    }()
    /// A picked file as Files hands it over: somewhere outside the app's stores.
    func file(_ name: String) throws -> URL {
        let url = root.appendingPathComponent("picked/" + UUID().uuidString + "/" + name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(Self.fixtures[name], name).write(to: url)
        return url
    }

    /// A phone with its own owner scooter C.
    func withScooterC(_ p: Phone) throws -> UUID {
        let c = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!
        try p.storage.keys.save(Self.keyC, for: c)
        p.storage.scooters.put(SavedScooter(id: c, name: "Phone UT5", hardwareAddress: "02:00:00:00:00:C0", serial: "SERIAL-C"))
        UserDefaultsPrefStorage(p.defaults).set(.string("dark"), "app_settings", "theme")
        return c
    }

    /// Everything a restore may change, byte for byte: every setting, scooter, key and file under the root (the
    /// transfer work folder aside).
    func snapshot(_ p: Phone) throws -> String {
        var out = "\(p.defaults.persistentDomain(forName: p.suite)?.sorted(by: { $0.key < $1.key }).map { "\($0.key)=\($0.value)" } ?? [])\n"
        for a in p.secrets.accounts.sorted() { out += "key \(a)=\(String(decoding: try p.secrets.read(account: a)!, as: UTF8.self))\n" }
        if let walker = FileManager.default.enumerator(atPath: p.storage.root.path) {
            for case let path as String in walker where !path.hasPrefix("no_backup") {
                let url = p.storage.root.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                    out += "file \(path) \(try Data(contentsOf: url).base64EncodedString())\n"
                }
            }
        }
        return out
    }
    func assertNoKeyOutside(_ p: Phone, _ keys: [String], file: StaticString = #filePath, line: UInt = #line) {
        let settings = "\(p.defaults.persistentDomain(forName: p.suite) ?? [:])".uppercased()
        let pasteboard = UIPasteboard.general.string?.uppercased() ?? ""
        for key in keys {
            XCTAssertFalse(settings.contains(key), "\(key) in the settings store", file: file, line: line)
            XCTAssertFalse(pasteboard.contains(key), "\(key) on the pasteboard", file: file, line: line)
            let bytes = Data(stride(from: 0, to: key.count, by: 2).map { i -> UInt8 in UInt8(key.dropFirst(i).prefix(2), radix: 16)! })
            let needles: [Data] = [Data(key.utf8), Data(key.lowercased().utf8), bytes]
            for base in [p.storage.root, root.appendingPathComponent("picked")] {
                guard let walker = FileManager.default.enumerator(atPath: base.path) else { continue }
                for case let path as String in walker where !path.hasSuffix(".voltbackup") {
                    guard let data = try? Data(contentsOf: base.appendingPathComponent(path)) else { continue }
                    for n in needles { XCTAssertNil(data.range(of: n), "\(key) in \(path)", file: file, line: line) }
                }
            }
        }
    }
    func stagesLeft(_ p: Phone) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: p.storage.work.path)) ?? [] }

    /// Picked, a wrong password twice, then the right one: the categories found.
    func unlock(_ f: BackupFlow, _ name: String = "complete.voltbackup") throws {
        f.choose(); XCTAssertTrue(f.picking)
        f.picked(try file(name))
        XCTAssertTrue(f.askingPassword)
        f.open(password: "short"); XCTAssertEqual(f.passwordError, L.backupPasswordShort)
        f.open(password: "not the password"); XCTAssertEqual(f.status, L.backupWrongPassword); XCTAssertEqual(f.page, .restore)
        f.open(password: "still not it!"); XCTAssertEqual(f.status, L.backupWrongPassword)
        f.open(password: Self.password)
        XCTAssertEqual(f.page, .categories, f.status)
    }

    // MARK: - a whole restore

    func testWholeRestoreAsAddThroughThePage() throws {
        let p = try phone("add")
        let c = try withScooterC(p)
        let f = flow(p, .restore)
        try unlock(f)
        XCTAssertTrue(f.fileLine.hasPrefix(L.backupFileFullFrom("").trimmingCharacters(in: .whitespaces)) || f.fileLine.hasPrefix("Full backup from"), f.fileLine)
        XCTAssertEqual(f.categories.map(\.id), BackupArchive.CATEGORIES)
        XCTAssertEqual(f.categories.first { $0.id == "rides" }?.detail, "3 rides")
        XCTAssertEqual(f.categories.first { $0.id == "charges" }?.detail, "2 charges")
        XCTAssertEqual(f.replaceAll, false, "a phone with data merges by default")
        f.next()
        XCTAssertEqual(f.page, .scooters)
        XCTAssertEqual(f.destinations.count, 2)
        // A backup scooter not on this phone: "Add from backup" chosen; the phone's own C is offered, never chosen.
        for d in f.destinations {
            XCTAssertEqual(d.names[d.selection], L.backupAddFromBackup, d.source)
            XCTAssertEqual(d.names, ["Phone UT5", L.backupAddFromBackup, L.backupDontRestore])
        }
        f.reviewChoices()
        XCTAssertEqual(f.page, .review)
        XCTAssertFalse(f.reviewReplace)
        XCTAssertFalse(f.reviewLines.isEmpty)
        f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertTrue(f.terminal)
        // The phone: its own C kept with its key, both backup scooters added, A's key in the Keychain only.
        let reopened = try phone("add", secrets: p.secrets, suite: p.suite)
        XCTAssertEqual(Set(reopened.storage.scooters.scooters.map(\.id.uuidString)), [c.uuidString, Self.A, Self.B])
        XCTAssertEqual(reopened.storage.keys.keyText(for: c), Self.keyC)
        XCTAssertEqual(reopened.storage.keys.keyText(for: UUID(uuidString: Self.A)!), Self.keyA)
        XCTAssertEqual(Set(try RideLibrary(directory: reopened.storage.files.appendingPathComponent("rides")).list().map(\.scooterId)), [Self.A, Self.B])
        XCTAssertEqual(try FixtureHistoryDatabase().profiles(reopened.storage.database).sorted(), [Self.A, Self.B])
        // Close: the session's files go, nothing staged is left, and the app is asked to build its model again.
        var closed = false
        f.onClose = { closed = true }
        f.requestClose()
        XCTAssertTrue(closed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.folder.path))
        XCTAssertEqual(stagesLeft(p).filter { $0.hasPrefix("stage-") }, [])
        assertNoKeyOutside(p, [Self.keyA, Self.keyC])
    }

    func testReplaceEverythingThroughThePage() throws {
        let p = try phone("replace")
        let c = try withScooterC(p)
        AppBackup.recordSaved(settings: p.defaults, keys: p.storage.keys, c)
        let f = flow(p, .restore)
        try unlock(f)
        f.setReplaceAll(true)
        XCTAssertTrue(f.categories.allSatisfy { $0.checked && !$0.enabled })
        f.next()
        XCTAssertEqual(f.page, .review)
        XCTAssertTrue(f.reviewReplace)
        XCTAssertEqual(f.reviewLines.first?.shown, TextCatalog.render("backup_engine_plan_replace_everything", language: "en"))
        f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertEqual(Set(p.storage.scooters.scooters.map(\.id.uuidString)), [Self.A, Self.B])
        XCTAssertNil(p.storage.keys.keyText(for: c), "C's key went with its record: the plan allowed it, a saved backup holds it")
        assertNoKeyOutside(p, [Self.keyA, Self.keyC])
    }

    /// A fresh phone gets an exact copy by default (Replace everything on), as Android.
    func testAFreshPhoneDefaultsToReplaceEverything() throws {
        let p = try phone("fresh")
        let f = flow(p, .restore)
        try unlock(f)
        XCTAssertEqual(f.replaceAll, true)
    }

    /// #1004 r2 F11: after Volt is deleted and installed again, iOS keeps the owner keys. A backup holding them (the
    /// same scooter with the same key) finds the phone new, so Replace everything is the default, and it goes through.
    func testAReinstalledPhoneWhoseKeysTheBackupHoldsDefaultsToReplaceEverything() throws {
        let p = try phone("reinstalled")
        try p.storage.keys.save(Self.keyA, for: UUID(uuidString: Self.A)!)
        let f = flow(p, .restore)
        try unlock(f)
        XCTAssertEqual(f.replaceAll, true)
        let q = try phone("reinstalled-other-key")
        try q.storage.keys.save("123456123456", for: UUID(uuidString: Self.A)!)
        let g = flow(q, .restore)
        try unlock(g)
        XCTAssertEqual(g.replaceAll, false, "another key for that scooter is this phone's data")
    }

    /// #1004 r2 F16 and F03: with only set-aside data (here an owner key no record names), Back up's Scooters row counts
    /// it and can be ticked, and the note about data Volt can't read shows only while Scooters is ticked.
    func testSetAsideOnlyDataCanBeBackedUpAndItsNoteFollowsScooters() throws {
        let p = try phone("aside-only")
        try p.storage.keys.save("ABCABCABCABC", for: UUID(uuidString: "F0000000-0000-4000-8000-00000000000F")!)
        let f = backUpFlow(p)
        let row = try XCTUnwrap(f.categories.first { $0.id == "scooters" })
        XCTAssertTrue(row.enabled && row.checked, "\(row)")
        XCTAssertEqual(row.detail, TextCatalog.string("backup_detail_private", Int64(1)))
        XCTAssertTrue(f.keepsUnreadable)
        XCTAssertTrue(f.showsUnreadableNote)
        f.setChecked("scooters", false)
        XCTAssertFalse(f.showsUnreadableNote, "Scooters unticked: the file keeps none of it")
        f.setChecked("scooters", true)
        XCTAssertTrue(f.showsUnreadableNote)
    }

    // MARK: - refusals and ways back

    func testEveryRefusalLeavesThePhoneAsItWas() throws {
        let p = try phone("refusals")
        let c = try withScooterC(p)
        let before = try snapshot(p)
        let f = flow(p, .restore)
        // Not a backup: Android's words, no password asked.
        f.picked(try file("notes.txt")); XCTAssertEqual(f.status, L.backupChooseVoltFile); XCTAssertFalse(f.askingPassword)
        // Damaged: the engine can't tell a flipped bit from a wrong password.
        f.picked(try file("flip-40.voltbackup")); XCTAssertTrue(f.askingPassword)
        f.open(password: Self.password); XCTAssertEqual(f.status, L.backupWrongPassword)
        f.picked(try file("cut-short.voltbackup")); f.open(password: Self.password); XCTAssertEqual(f.status, L.backupWrongPassword)
        // Nothing chosen: nothing picked.
        f.picked(nil); XCTAssertEqual(f.status, L.backupNoFile)
        // Choose another file after all that, then the right one: nothing chosen to restore.
        f.picked(try file("complete.voltbackup")); f.open(password: Self.password)
        XCTAssertEqual(f.page, .categories)
        f.setReplaceAll(false)
        f.setSelectAll(false)
        f.next(); XCTAssertEqual(f.status, L.backupChooseWhatRestore)
        // The owner-key rule refuses a Replace: C's key isn't in any saved backup.
        f.setReplaceAll(true)
        f.next()
        XCTAssertEqual(f.page, .categories)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_replace_owner_key_unsaved"))
        // A restore while a ride is being recorded: refused at apply with Android's words, the review kept.
        var recording = true
        p.storage.writers.register(.init(name: "test-rides", busy: { recording ? "service_stop_recording_first" : nil }))
        f.setReplaceAll(false)
        f.setSelectAll(true)
        f.next(); f.reviewChoices()
        XCTAssertEqual(f.page, .review)
        f.apply()
        XCTAssertEqual(f.status, TextCatalog.string("service_stop_recording_first"))
        XCTAssertEqual(f.page, .review)
        recording = false
        XCTAssertEqual(try snapshot(p), before, "every refusal left the phone exactly as it was")
        XCTAssertEqual(p.storage.keys.keyText(for: c), Self.keyC)
        f.requestClose(); XCTAssertTrue(f.confirmingClose, "before the end, Close asks (Nothing has changed.)")
        f.close()
        XCTAssertEqual(stagesLeft(p).filter { $0.hasPrefix("stage-") }, [])
    }

    func testABackupFromANewerVoltIsRefused() throws {
        let p = try phone("newer", versionCode: 35)
        let before = try snapshot(p)
        let f = flow(p, .restore)
        f.picked(try file("complete.voltbackup")); f.open(password: Self.password)
        XCTAssertEqual(f.page, .restore)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_backup_needs_newer_app"),
                       "the version check sits inside the encrypted file, so the password was right: say to update, not wrong password")
        XCTAssertNotEqual(f.status, L.backupWrongPassword)
        XCTAssertEqual(try snapshot(p), before)
    }

    /// P54 C1b renders: the newer-Volt refusal on the restore page (375 and 393 pt; default, xxxLarge and AX5; dark and light).
    @MainActor
    func testRenderABackupFromANewerVolt() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let p = try phone("newer-render", versionCode: 35)
        let f = flow(p, .restore)
        f.picked(try file("complete.voltbackup")); f.open(password: Self.password)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_backup_needs_newer_app"))
        for width in [CGFloat(375), 393] { for (tag, type) in [("default", DynamicTypeSize.large), ("xxxl", .xxxLarge), ("ax5", .accessibility5)] {
            for scheme in [ColorScheme.dark, .light] {
                try TestRenderPNG.png(BackupPage(flow: f), width: width, type: type, to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("c1b-backup-newer-\(Int(width))-\(tag)-\(scheme == .dark ? "dark" : "light").png"), scheme: scheme)
            }
        } }
        f.close()
    }

    func testNoSpaceKeepsTheReviewAndThePhone() throws {
        let p = try phone("space")
        _ = try withScooterC(p)
        let before = try snapshot(p)
        let f = flow(p, .restore)
        try unlock(f)
        f.setReplaceAll(false)
        f.next(); f.reviewChoices()
        p.storage.freeSpace = { _ in 0 }
        f.apply()
        XCTAssertEqual(f.page, .review)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_not_enough_free_storage"))
        XCTAssertEqual(try snapshot(p), before)
    }

    // MARK: - leaving midway

    /// The page closed, or the app ended, at each step: nothing staged is left after the next launch; the phone and its
    /// owner key as they were.
    func testLeavingAtEachStepLeavesNothingBehind() throws {
        for step in ["chosen", "unlocked", "reviewed"] {
            let p = try phone("leave-" + step)
            let c = try withScooterC(p)
            let before = try snapshot(p)
            let f = flow(p, .restore)
            f.picked(try file("complete.voltbackup"))
            if step != "chosen" { f.open(password: Self.password); f.setReplaceAll(false) }
            if step == "reviewed" { f.next(); f.reviewChoices(); XCTAssertEqual(f.page, .review) }
            f.abandon()
            let next = try phone("leave-" + step, secrets: p.secrets, suite: p.suite)
            try BackupRecovery.atLaunch(next.storage, rides: next.storage.rides)
            XCTAssertEqual(stagesLeft(next).filter { $0.hasPrefix("stage-") }, [], step)
            XCTAssertFalse(FileManager.default.fileExists(atPath: f.folder.path), step)
            XCTAssertEqual(try snapshot(next), before, step)
            XCTAssertEqual(next.storage.keys.keyText(for: c), Self.keyC, step)
        }
    }

    /// Add previewed, then Replace on the same chosen file: the Replace installs what the file holds.
    func testAddThenReplaceOnOneFile() throws {
        let p = try phone("add-replace")
        let c = try withScooterC(p)
        AppBackup.recordSaved(settings: p.defaults, keys: p.storage.keys, c)
        let f = flow(p, .restore)
        try unlock(f)
        f.setReplaceAll(false)
        f.next()
        // Send A's data to the phone's own C in the preview (the staged journals are re-associated)…
        if let a = f.destinations.first(where: { $0.source == Self.A }) { f.choose(a.source, 0) }
        f.reviewChoices(); XCTAssertEqual(f.page, .review)
        // …then go back and Replace everything instead.
        f.close()
        let g = flow(p, .restore)
        try unlock(g)
        g.setReplaceAll(true); g.next(); g.apply()
        XCTAssertEqual(g.status, L.backupRestored)
        XCTAssertEqual(Set(try RideLibrary(directory: p.storage.files.appendingPathComponent("rides")).list().map(\.scooterId)), [Self.A, Self.B])
    }

    // MARK: - back up

    func testABackupWrittenThroughThePageSavedOrCancelled() throws {
        let p = try phone("backup")
        let c = try withScooterC(p)
        let f = backUpFlow(p)
        XCTAssertEqual(f.page, .backUp)
        XCTAssertEqual(f.categories.first { $0.id == "scooters" }?.detail, TextCatalog.string("backup_detail_private", Int64(1)))
        XCTAssertEqual(f.categories.first { $0.id == "scooters" }?.warn, true)
        XCTAssertEqual(f.scope, L.backupScopeFull)
        f.createBackup(password: "short", repeated: "short"); XCTAssertEqual(f.passwordError, L.backupPasswordShort)
        f.createBackup(password: Self.password, repeated: Self.password + "!"); XCTAssertEqual(f.repeatError, L.backupPasswordsDiffer)
        f.createBackup(password: Self.password, repeated: Self.password)
        let written = try XCTUnwrap(f.exported)
        XCTAssertTrue(f.saving, "the save sheet opens")
        XCTAssertTrue(written.lastPathComponent.hasPrefix("volt-") && written.pathExtension == "voltbackup")
        // The sheet is handed a copy of the prepared backup, under the same name.
        let moving = try XCTUnwrap(f.moving)
        XCTAssertEqual(moving.lastPathComponent, written.lastPathComponent)
        XCTAssertNotEqual(moving, written)
        // Cancelled: no KeyBackups record; the file stays for Save backup, the sheet's copy goes.
        f.saveFinished(to: nil)
        XCTAssertEqual(AppBackup.backedUpAt(p.storage, c), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: written.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: moving.path))
        XCTAssertNil(f.moving)
        // Saved (the sheet moves its copy): read back, matched, recorded, the private copy gone.
        f.launchSave(); XCTAssertTrue(f.saving)
        let saved = root.appendingPathComponent("saved.voltbackup")
        try FileManager.default.moveItem(at: try XCTUnwrap(f.moving), to: saved)
        f.saveFinished(to: saved)
        XCTAssertGreaterThan(AppBackup.backedUpAt(p.storage, c), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: written.path))
        XCTAssertEqual(f.status, L.backupSaved)
        // What was saved restores on another phone with C and its key.
        let q = try phone("backup-other")
        let g = flow(q, .restore)
        g.picked(saved); g.open(password: Self.password); XCTAssertEqual(g.page, .categories, g.status)
        g.next(); g.apply()
        XCTAssertEqual(q.storage.keys.keyText(for: c), Self.keyC)
        assertNoKeyOutside(p, [Self.keyC])
        f.requestClose()
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.folder.path))
    }

    /// #998: a saved file that isn't the backup written (truncated by the provider, a byte changed, gone, or a provider
    /// that won't open it again) records no key as backed up: the screen says so, and Save backup stays offered with the
    /// prepared copy; saving again somewhere that keeps it whole then counts. Forget still needs a saved backup meanwhile.
    func testASavedFileThatDoesntReadBackRecordsNothing() throws {
        let p = try phone("backup-unchecked")
        let c = try withScooterC(p)
        let f = backUpFlow(p)
        f.createBackup(password: Self.password, repeated: Self.password)
        let written = try XCTUnwrap(f.exported)
        let good = try Data(contentsOf: written)
        var flipped = good; flipped[good.count / 2] ^= 1
        for (name, bytes) in [("truncated", good.dropLast(100)), ("a byte changed", flipped), ("one byte more", good + Data([0])), ("gone", nil)] as [(String, Data?)] {
            f.launchSave(); XCTAssertTrue(f.saving, name)
            let saved = root.appendingPathComponent("saved-" + UUID().uuidString + ".voltbackup")
            try FileManager.default.moveItem(at: try XCTUnwrap(f.moving), to: saved)
            if let bytes { try bytes.write(to: saved) } else { try FileManager.default.removeItem(at: saved) }
            f.saveFinished(to: saved)
            XCTAssertEqual(f.status, L.backupSaveUnchecked, name)
            XCTAssertFalse(f.busy, name)
            XCTAssertFalse(f.terminal, name)
            XCTAssertEqual(AppBackup.backedUpAt(p.storage, c), 0, name + ": nothing recorded")
            XCTAssertFalse(AppBackup.mayForget(p.storage, c), name + ": Forget still asks for a saved backup")
            XCTAssertEqual(f.exported, written, name + ": the prepared copy stays")
            XCTAssertTrue(FileManager.default.fileExists(atPath: written.path), name)
        }
        // Saved again, whole: counts.
        f.launchSave()
        let whole = root.appendingPathComponent("whole.voltbackup")
        try FileManager.default.moveItem(at: try XCTUnwrap(f.moving), to: whole)
        f.saveFinished(to: whole)
        XCTAssertEqual(f.status, L.backupSaved)
        XCTAssertGreaterThan(AppBackup.backedUpAt(p.storage, c), 0)
        XCTAssertTrue(AppBackup.mayForget(p.storage, c))
        f.requestClose()
    }

    /// #1013 r2 F01: once Create backup has prepared the file, the password fields are locked until the session ends:
    /// Save backup (after a cancelled sheet or a failed read-back) saves the copy made with the first password, so a new
    /// one can't be typed and ignored. Before, and after a refusal, they stay open.
    func testThePasswordFieldsLockWhileAPreparedBackupWaits() throws {
        let p = try phone("backup-locked")
        _ = try withScooterC(p)
        let f = backUpFlow(p)
        XCTAssertFalse(f.passwordsLocked)
        f.createBackup(password: "short", repeated: "short")
        XCTAssertFalse(f.passwordsLocked, "a refused password: still open")
        f.createBackup(password: Self.password, repeated: Self.password)
        XCTAssertNotNil(f.exported)
        XCTAssertTrue(f.passwordsLocked)
        f.launchSave()
        f.saveFinished(to: nil)
        XCTAssertTrue(f.passwordsLocked, "a cancelled sheet: the prepared copy waits, still locked")
        f.requestClose()
    }

    /// Renders (RENDER_DIR): Back up with a prepared backup waiting for Save backup (the password fields locked), and
    /// Back up with only set-aside data (Scooters counted and ticked, the note shown; then unticked, no note).
    @MainActor
    func testRenderLockedPasswordsAndSetAsideOnly() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let p = try phone("backup-render-locked")
        _ = try withScooterC(p)
        let f = backUpFlow(p)
        f.createBackup(password: Self.password, repeated: Self.password)
        f.launchSave()
        f.saveFinished(to: nil)
        XCTAssertTrue(f.passwordsLocked)
        UserDefaults.standard.set("bottom", forKey: "voltScroll")
        defer { UserDefaults.standard.removeObject(forKey: "voltScroll") }
        for (name, width, type) in TestRenderPNG.sizes {
            try TestRenderPNG.png(BackupPage(flow: f), width: width, type: type,
                                to: URL(fileURLWithPath: dir).appendingPathComponent("backup-save-waiting-locked-\(name).png"))
        }
        f.close()
        let q = try phone("backup-render-aside")
        try q.storage.keys.save("ABCABCABCABC", for: UUID(uuidString: "F0000000-0000-4000-8000-00000000000F")!)
        let g = backUpFlow(q)
        for ticked in [true, false] {
            g.setChecked("scooters", ticked)
            for (name, width, type) in TestRenderPNG.sizes {
                try TestRenderPNG.png(BackupPage(flow: g), width: width, type: type,
                                    to: URL(fileURLWithPath: dir).appendingPathComponent("backup-aside-only-\(ticked ? "ticked" : "unticked")-\(name).png"))
            }
        }
        g.close()
    }

    /// Renders (RENDER_DIR): Back up after a saved file that didn't read back.
    @MainActor
    func testRenderUncheckedSave() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let p = try phone("backup-render-unchecked")
        _ = try withScooterC(p)
        let f = backUpFlow(p)
        f.createBackup(password: Self.password, repeated: Self.password)
        let saved = root.appendingPathComponent("render-saved.voltbackup")
        try FileManager.default.moveItem(at: try XCTUnwrap(f.moving), to: saved)
        try Data(try Data(contentsOf: saved).dropLast(100)).write(to: saved)
        f.saveFinished(to: saved)
        XCTAssertEqual(f.status, L.backupSaveUnchecked)
        // Scrolled to the end, as Android's validation does, so the message and Save backup are in sight.
        UserDefaults.standard.set("bottom", forKey: "voltScroll")
        defer { UserDefaults.standard.removeObject(forKey: "voltScroll") }
        for (name, width, type) in TestRenderPNG.sizes {
            try TestRenderPNG.png(BackupPage(flow: f), width: width, type: type,
                                to: URL(fileURLWithPath: dir).appendingPathComponent("backup-save-unchecked-\(name).png"))
        }
        f.close()
    }

    /// #998: a provider that makes no progress for 20 s is given up (the scripted clock: no real waiting), nothing is
    /// recorded, and Save backup stays offered.
    func testAStalledReadBackRecordsNothing() throws {
        final class Hung: BackupSavedFile, @unchecked Sendable {
            let gate = DispatchSemaphore(value: 0)
            func read(opened: () -> Void, chunk: (UnsafeRawBufferPointer) -> Bool) throws { gate.wait(); throw CocoaError(.fileReadUnknown) }
            func abandon() { gate.signal() }
        }
        final class Clock: @unchecked Sendable { let lock = NSLock(); var ms: Int64 = 0 }
        let p = try phone("backup-stalled")
        let c = try withScooterC(p)
        let f = backUpFlow(p)
        let clock = Clock()
        f.savedFile = { _ in Hung() }
        f.readBackClock = BackupSaveCheck.Clock(nowMs: { clock.lock.lock(); defer { clock.lock.unlock() }; return clock.ms },
                                                wait: { condition, ms in
                                                    clock.lock.lock(); clock.ms += ms; clock.lock.unlock()
                                                    _ = condition.wait(until: Date(timeIntervalSinceNow: 0.002))
                                                })
        f.createBackup(password: Self.password, repeated: Self.password)
        let written = try XCTUnwrap(f.exported)
        let saved = root.appendingPathComponent("stalled.voltbackup")
        try FileManager.default.moveItem(at: try XCTUnwrap(f.moving), to: saved)
        f.saveFinished(to: saved)
        XCTAssertEqual(f.status, L.backupSaveUnchecked)
        XCTAssertGreaterThanOrEqual(clock.ms, BackupSaveCheck.stallMs)
        XCTAssertEqual(AppBackup.backedUpAt(p.storage, c), 0)
        XCTAssertEqual(f.exported, written)
        f.close()
    }

    /// #998: no room to unpack the check's copy: "Not enough free storage" (the restore's own words), not "Backup failed";
    /// no file kept, nothing recorded, the choices open again.
    func testNoRoomForTheCheckSaysSo() throws {
        let p = try phone("backup-no-room")
        let c = try withScooterC(p)
        let f = backUpFlow(p)
        p.storage.freeSpace = { _ in 0 }
        f.createBackup(password: Self.password, repeated: Self.password)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_not_enough_free_storage"))
        XCTAssertNil(f.exported)
        XCTAssertFalse(f.saving)
        XCTAssertFalse(f.busy)
        XCTAssertTrue(f.categories.first { $0.id == "scooters" }?.enabled == true, "the choices open again")
        XCTAssertEqual(AppBackup.backedUpAt(p.storage, c), 0)
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: f.folder.path))?.filter { $0.hasSuffix(".voltbackup") } ?? [], [])
        f.close()
    }

    /// Range source (range_source_<id>) goes with the scooter's preferences both ways: Android's backup brings scooter A's
    /// Learned choice to the iPhone under the id the iPhone reads it by, and an iPhone backup of it restores elsewhere.
    func testRangeSourceIsBackedUpAndRestored() throws {
        // A fresh phone (Replace everything by default): nothing of its own to lose.
        let p = try phone("range-source")
        let f = flow(p, .restore)
        try unlock(f)
        f.next(); f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        let a = try XCTUnwrap(UUID(uuidString: Self.A)).uuidString
        XCTAssertEqual(p.defaults.string(forKey: RangeSource.key(a)), RangeSource.learned, "Android's backup: A chose Volt's estimate")
        XCTAssertTrue(RangeSource.learned(profileId: a, stored: p.defaults.string(forKey: RangeSource.key(a))))
        // Back up from this phone, restore on another: the choice comes back.
        let b = backUpFlow(p)
        b.createBackup(password: Self.password, repeated: Self.password)
        let written = try XCTUnwrap(b.exported)
        let q = try phone("range-source-other")
        let g = flow(q, .restore)
        g.picked(written); g.open(password: Self.password); XCTAssertEqual(g.page, .categories, g.status)
        g.next(); g.apply()
        XCTAssertEqual(q.defaults.string(forKey: RangeSource.key(a)), RangeSource.learned)
        b.requestClose()
    }

    /// Couldn't connect's answer (connect_report_<id>) goes with the scooter's preferences both ways (BackupRegistry's
    /// connect_report_ prefix): Android's "never" for A arrives under the id the iPhone reads it by, and an iPhone
    /// backup of a "sent" restores on another phone.
    func testConnectReportAnswersAreBackedUpAndRestored() throws {
        let p = try phone("connect-report")
        let f = flow(p, .restore)
        try unlock(f)
        f.next(); f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        let a = try XCTUnwrap(UUID(uuidString: Self.A)).uuidString, b = try XCTUnwrap(UUID(uuidString: Self.B)).uuidString
        XCTAssertEqual(p.defaults.string(forKey: ConnectionReport.PREFIX + a), "never", "Android's backup: A said Don't ask again")
        p.defaults.set("sent", forKey: ConnectionReport.PREFIX + b)
        let backup = backUpFlow(p)
        backup.createBackup(password: Self.password, repeated: Self.password)
        let written = try XCTUnwrap(backup.exported)
        let q = try phone("connect-report-other")
        let g = flow(q, .restore)
        g.picked(written); g.open(password: Self.password); XCTAssertEqual(g.page, .categories, g.status)
        g.next(); g.apply()
        XCTAssertEqual(q.defaults.string(forKey: ConnectionReport.PREFIX + a), "never")
        XCTAssertEqual(q.defaults.string(forKey: ConnectionReport.PREFIX + b), "sent")
        backup.requestClose()
    }

    func testBackUpWithNothingChosen() throws {
        let p = try phone("nothing")
        _ = try withScooterC(p)
        let f = backUpFlow(p)
        f.setSelectAll(false)
        f.createBackup(password: Self.password, repeated: Self.password)
        XCTAssertEqual(f.status, L.backupChooseWhat)
        XCTAssertNil(f.exported)
    }

    // MARK: - the screens' gates from #718's review

    /// Layout files are refused, with Android's words, until DashboardLayout's checks are ported (the app's host reader).
    /// #724 r2 F05/F07: a file that only looks like Volt's (a ZIP that doesn't open with a ride backup's manifest, a JSON
    /// file over Android's 1 MiB) is refused before any copy is made; a refused file handed to Volt (iOS's copy in
    /// Documents/Inbox) doesn't stay there, whether the page or the session refuses it.
    func testALookalikeIsRefusedBeforeItsCopy() throws {
        let p = try phone("lookalike")
        let f = flow(p, .restore)
        let dir = root.appendingPathComponent("picked/" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent("photos.zip")
        let header: [UInt8] = [0x50, 0x4b, 3, 4] + [UInt8](repeating: 0, count: 22) + [9, 0, 0, 0]
        try Data(header + Array("photo.jpg".utf8) + [UInt8](repeating: 0, count: 64)).write(to: zip)
        f.picked(zip)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_choose_volt_ride_backup"))
        let json = dir.appendingPathComponent("big.json")
        try Data(Array("{".utf8) + [UInt8](repeating: 0x20, count: 1024 * 1024)).write(to: json)
        f.picked(json)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_backup_exceeds_supported_storage"))
        let copies = FileManager.default.enumerator(atPath: root.path)?.compactMap { $0 as? String }.filter { $0.contains("picked-") } ?? []
        XCTAssertEqual(copies, [], "nothing copied")
        XCTAssertNil(BackupArchive.refusedBeforeCopy(Array(try Data(contentsOf: try file("rides.voltrides")).prefix(64)), size: nil), "a real ride backup passes")

        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let handed = inbox.appendingPathComponent("photos-\(UUID().uuidString).zip")
        try FileManager.default.copyItem(at: zip, to: handed)
        f.picked(handed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: handed.path), "the page refused it")
        try FileManager.default.copyItem(at: zip, to: handed)
        let session = AppSession(make: { AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: p.defaults, ridesRoot: self.root) })
        session.flow = backUpFlow(p)
        session.open(handed)
        XCTAssertEqual(session.prompt, .refused(TextCatalog.string("service_wait_backup")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: handed.path), "the session refused it")
        session.flow = nil
    }

    /// A layout file goes through Widgets Home's own checks (DashboardConfig.transferValues, the app's reader): this one's
    /// widgets lack their fields, so it's refused with Android's words and nothing changes.
    func testALayoutFileThatFailsItsChecksIsRefused() throws {
        let p = try phone("layout", layouts: DashboardTransferLayoutReader())
        let before = try snapshot(p)
        let f = flow(p, .restore)
        f.picked(try file("layout.json"))
        XCTAssertEqual(f.page, .restore)
        XCTAssertEqual(f.status, TextCatalog.string("backup_engine_not_dashboard_layout_file"))
        XCTAssertEqual(try snapshot(p), before)
    }

    /// Android's own layout file (tests/fixtures/legacy/dashboards-v1.json) passes those checks and opens for review as a
    /// layout file.
    func testAndroidsLayoutFileOpensForReview() throws {
        let p = try phone("layout-android", layouts: DashboardTransferLayoutReader())
        let f = flow(p, .restore)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../tests/fixtures/legacy/dashboards-v1.json")
        let picked = root.appendingPathComponent("picked/" + UUID().uuidString + "/volt-dashboards.json")
        try FileManager.default.createDirectory(at: picked.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: picked)
        f.picked(picked)
        XCTAssertEqual(f.page, .categories, f.status)
        XCTAssertEqual(f.fileLine, L.backupFileLayout)
    }

    /// An old owner file (this one a shared user's, role 1): scooter access only, said on the categories and the review;
    /// the shared user's scooter is said plainly not to connect from this iPhone yet, and a scooter with no Bluetooth
    /// address would be said to be out of reach until Find it nearby.
    func testAnOwnerFileSaysWhatItCantDo() throws {
        let p = try phone("owner")
        let f = flow(p, .restore)
        f.picked(try file("owner.json"))
        XCTAssertEqual(f.page, .categories, f.status)
        XCTAssertEqual(f.fileLine, L.backupFileOwner)
        XCTAssertTrue(f.ownerOnly)
        f.next()
        if f.page == .scooters { f.reviewChoices() }
        XCTAssertEqual(f.page, .review, f.status)
        XCTAssertTrue(f.ownerOnly)
        let staged = try XCTUnwrap(f.staged)
        let noAddress = staged.profiles.filter { HardwareAddress(text: $0.mac) == nil }.map(\.name)
        XCTAssertEqual(f.reviewNotes.filter { n in noAddress.contains { n.hasPrefix($0) } }.count, noAddress.count, "\(f.reviewNotes)")
        let shared = staged.profiles.filter { $0.role == 1 }
        XCTAssertEqual(shared.count, 1)
        XCTAssertFalse(f.reviewNotes.contains { $0.contains(shared[0].name) }, "a shared user's scooter connects as Android's: \(f.reviewNotes)")
    }

    /// Every backup and restore runs off the main thread (BackupFlow's worker): staging, planning and applying never touch
    /// the main thread, so the pause can wait for the recorder's queue.
    func testEveryOperationRunsOffTheMainThread() throws {
        let p = try phone("threads")
        var onMain: [String] = []
        let lock = NSLock()
        p.storage.boundary = { b in lock.lock(); if Thread.isMainThread { onMain.append(b) }; lock.unlock() }
        var paused: [Bool] = []
        p.storage.writers.register(.init(name: "probe", pause: { lock.lock(); paused.append(Thread.isMainThread); lock.unlock() }))
        let f = BackupFlow(mode: .restore, storage: p.storage, folder: root.appendingPathComponent("session-threads"))
        func settle(_ until: @escaping () -> Bool) {
            let deadline = Date().addingTimeInterval(60)
            while !until() && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        f.picked(try file("complete.voltbackup")); settle { f.askingPassword && !f.running }
        f.open(password: Self.password); settle { f.page == .categories && !f.running }
        f.next(); settle { f.page == .review && !f.running }
        XCTAssertEqual(f.page, .review, f.status)
        f.apply(); settle { f.terminal && !f.running }
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertEqual(paused, [false], "the writers paused once, off the main thread")
        XCTAssertEqual(onMain, [], "no transaction boundary ran on the main thread")
    }

    /// #724 review 6, 9 and 13: the rules count UTF-16 units (four emoji are eight, as Android's field and the backup
    /// engine count them), the repeat must be the same bytes, and the 128-unit cut never splits a character.
    func testPasswordsCountUTF16UnitsAndCompareBytes() throws {
        let p = try phone("passwords")
        _ = try withScooterC(p)
        let f = backUpFlow(p)
        XCTAssertEqual(f.page, .backUp)
        let emoji = "😀😀😀😀"
        XCTAssertEqual(emoji.utf16.count, 8)
        f.createBackup(password: "short", repeated: "short")
        XCTAssertEqual(f.passwordError, L.backupPasswordShort)
        f.createBackup(password: emoji, repeated: emoji + "x")
        XCTAssertNil(f.passwordError, "four emoji are long enough")
        XCTAssertEqual(f.repeatError, L.backupPasswordsDiffer)
        let composed = "caf\u{e9} au lait", decomposed = "cafe\u{301} au lait"
        XCTAssertEqual(composed, decomposed, "Swift calls them equal")
        f.createBackup(password: composed, repeated: decomposed)
        XCTAssertNil(f.passwordError)
        XCTAssertEqual(f.repeatError, L.backupPasswordsDiffer, "different bytes, different keys")
        let long = String(repeating: "😀", count: 65)
        XCTAssertEqual(BackupFlow.cutPassword(long).utf16.count, 128)
        XCTAssertEqual(BackupFlow.cutPassword("a" + long).utf16.count, 127, "a character's two units stay together")
        XCTAssertEqual(BackupFlow.cutPassword(emoji), emoji)
    }


    /// Owner, Dec 9: on the iPhone the bottom button doesn't close Volt (the page closes and the app's model is built
    /// again), so it says Close (common_close), never Android's "Close Volt", and its confirmation names the page; the
    /// confirmation's text and Stay here are Android's.
    @MainActor
    func testTheCloseButtonSaysWhatItDoes() {
        XCTAssertEqual(BackupPage.closeButton, TextCatalog.string("common_close"))
        XCTAssertNotEqual(BackupPage.closeButton, TextCatalog.string("backup_close_volt"))
        XCTAssertEqual(BackupPage.closeConfirmTitle, TextCatalog.string("ios_backup_close_title"))
        XCTAssertEqual(BackupPage.closeConfirmTitle, "Close Back up & restore?")
        XCTAssertFalse(BackupPage.closeConfirmTitle.contains("Volt"))
        XCTAssertEqual(L.backupCloseNothingChanged, TextCatalog.string("backup_close_nothing_changed"))
        XCTAssertEqual(L.backupStayHere, TextCatalog.string("backup_stay_here"))
    }

    /// Owner, Dec 9 (#1037 round 2): the restore's texts say what the iPhone does. Its Volt never closes: a restore ends
    /// on the page, and the page's Close reloads Volt's data (onClose → AppSession.restart). So the review's note says
    /// Close reloads Volt, and the end says to tap Close. Android keeps its own texts (its process ends there).
    func testTheRestoreTextsSayVoltReloadsOnClose() throws {
        XCTAssertEqual(L.backupReloadsWhenDone, TextCatalog.string("ios_backup_reloads_when_done"))
        XCTAssertEqual(L.backupReloadsWhenDone, "Close reloads Volt when the restore is done.")
        XCTAssertTrue(L.backupReloadsWhenDone.hasPrefix(BackupPage.closeButton), "it names the page's own button")
        XCTAssertEqual(L.backupRestored, TextCatalog.string("ios_backup_restored"))
        XCTAssertEqual(L.backupRestored, "Restored. Tap Close to reload Volt.")
        XCTAssertTrue(L.backupRestored.contains(BackupPage.closeButton), "it names the page's own button")
        XCTAssertEqual(TextCatalog.string("backup_restored"), "Restored. Reopen Volt.", "Android's own, unchanged")
        XCTAssertEqual(TextCatalog.string("backup_closes_when_done"), "Volt closes when the restore is done.")
        // The restore ends on the page; nothing reloads until Close.
        let p = try phone("reload-on-close")
        let f = flow(p, .restore)
        try unlock(f)
        var closed = false
        f.onClose = { closed = true }
        f.setReplaceAll(true); f.next(); f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertTrue(f.terminal)
        XCTAssertFalse(closed, "the reload waits for Close")
        f.requestClose()
        XCTAssertTrue(closed, "Close reloads")
    }
}

// MARK: - #1029 r1: which set-aside owner key a restore installs, through the page (F04, F05, F03)

extension BackupScreensTests {
    static let other = "F0000000-0000-4000-8000-00000000000F", keyOld = "111111111111", keyNow = "222222222222"
    static func keyOnly(_ id: String, _ key: String) -> String { "{\"id\":\"\(id)\",\"identity\":\"\(key)\"}" }

    /// A `.voltbackup` written by AppBackup.write (Back up's own writer) from a phone whose set-aside text is `texts`
    /// and whose Keychain holds `keys`; categories as given.
    func backupFile(_ name: String, texts: [String], keys: [(String, String)] = [], restoring: String? = nil,
                    categories: [String] = BackupArchive.CATEGORIES) throws -> URL {
        let source = try phone(name + "-source")
        if let restoring {
            let f = flow(source, .restore)
            try unlock(f, restoring)
            f.setReplaceAll(true); f.next(); f.apply()
            XCTAssertEqual(f.status, L.backupRestored)
        }
        for (id, key) in keys { try source.storage.keys.save(key, for: UUID(uuidString: id)!) }
        if !texts.isEmpty { try source.secrets.write(Data(SavedScooterList.text(texts).utf8), account: SavedScooterList.UNREADABLE_ACCOUNT) }
        let url = root.appendingPathComponent("picked/" + UUID().uuidString + "/" + name + ".voltbackup")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try AppBackup.write(source.storage, to: url, password: Self.password, categories: categories)
        return url
    }
    func open(_ f: BackupFlow, _ url: URL) {
        f.choose(); f.picked(url); f.open(password: Self.password)
        XCTAssertEqual(f.page, .categories, f.status)
    }

    /// F04 (P1), as #1029 r2 F07 changed it: the previous version's backup of a phone whose current key K2 for a scooter
    /// no record names sat beside an older key-only K1 and a full record with K2; it appended K2 last. Restored through
    /// the page on a new phone: the texts disagree, so no key is installed (never K1), and every text is kept.
    func testARestoreThroughThePageNeverInstallsAnOlderSetAsideKey() throws {
        let record = "{\"id\":\"\(Self.other)\",\"name\":\"Old\",\"identity\":\"\(Self.keyNow)\",\"role\":0}"
        // Exactly the previous version's set-aside text (stored texts, then the phone's own key text appended).
        let previous = [record, Self.keyOnly(Self.other, Self.keyOld), Self.keyOnly(Self.other, Self.keyNow)]
        let url = try backupFile("previous-order", texts: previous)
        let q = try phone("previous-order-new")
        let f = flow(q, .restore)
        open(f, url)
        XCTAssertEqual(f.replaceAll, true)
        f.next(); f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        let other = UUID(uuidString: Self.other)!
        XCTAssertNil(q.storage.keys.keyText(for: other), "the texts disagree: no key, never the older one")
        XCTAssertEqual(SavedScooterList.texts(try SavedScooterList.stored(q.secrets)), previous, "every text kept")
        assertNoKeyOutside(q, [Self.keyOld, Self.keyNow])
    }

    /// F05: a merge where the rider picks Don't restore for a backup scooter writes no key for it, even when the backup's
    /// set-aside text names it with a key; the scooter restores later with its real key.
    func testDontRestoreOnThePageWritesNoSetAsideKeyForThatScooter() throws {
        let a = UUID(uuidString: Self.A)!
        let url = try backupFile("skip", texts: [Self.keyOnly(Self.A, Self.keyOld)], restoring: "complete.voltbackup")
        let q = try phone("skip-new")
        _ = try withScooterC(q)
        let f = flow(q, .restore)
        open(f, url)
        XCTAssertEqual(f.replaceAll, false)
        f.next()
        XCTAssertEqual(f.page, .scooters)
        let d = try XCTUnwrap(f.destinations.first { $0.source == Self.A })
        f.choose(Self.A, try XCTUnwrap(d.names.firstIndex(of: L.backupDontRestore)))
        f.reviewChoices(); XCTAssertEqual(f.page, .review)
        f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertNil(q.storage.scooters.scooter(a))
        XCTAssertNil(q.storage.keys.keyText(for: a), "no key for the scooter not restored")
        // Restored later from the same file: A comes with its real key, not refused.
        let g = flow(q, .restore)
        open(g, url)
        g.next(); g.reviewChoices(); g.apply()
        XCTAssertEqual(g.status, L.backupRestored)
        XCTAssertEqual(q.storage.keys.keyText(for: a), Self.keyA)
    }

    /// F03: a Scooters-only backup of a phone whose only data is an owner key no record names: its Scooters row can be
    /// chosen at restore, and the key comes back on a new phone.
    func testASetAsideOnlyScootersBackupRestoresThroughThePage() throws {
        let url = try backupFile("aside-only", texts: [], keys: [(Self.other, Self.keyNow)], categories: ["scooters"])
        let q = try phone("aside-only-new")
        let f = flow(q, .restore)
        open(f, url)
        let row = try XCTUnwrap(f.categories.first { $0.id == "scooters" })
        XCTAssertTrue(row.enabled, "\(row)")
        f.setChecked("scooters", true)
        f.next()
        if f.page == .scooters { f.reviewChoices() }
        XCTAssertEqual(f.page, .review, f.status)
        f.apply()
        XCTAssertEqual(f.status, L.backupRestored)
        XCTAssertEqual(q.storage.keys.keyText(for: UUID(uuidString: Self.other)!), Self.keyNow)
    }
}
