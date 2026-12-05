// Automatic copies against the app's own storage (RideAutoExportRunner): a finished ride copied once into the chosen
// folder (a temporary folder stands in for the picker's), never twice; a ride finished while the folder is gone waits
// and is copied at the next pass; off drops the waiting rides and the folder (Android's set(false)); a bookmark that
// no longer resolves asks for the folder again, a stale one is made again and saving carries on; a start during a pass
// runs one more. The settings rows' switch and picker, each pass in iOS's background time (given back once), the retry
// when Volt comes to the front, and the failure notice's rules on a stand-in notification center. Passes are started
// explicitly and awaited through their completion, never by elapsed time. Synthetic data only.

import UIKit
import XCTest
import VoltKit
@testable import Volt

/// iOS's background time as the tests see it: what was asked for and given back, and iOS ending it early.
final class FakeAutoExportBackground: RideAutoExportBackground {
    private(set) var begun: [UIBackgroundTaskIdentifier] = []
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private var expiry: [() -> Void] = []
    private var next = 1
    func begin(_ expired: @escaping () -> Void) -> UIBackgroundTaskIdentifier? {
        let task = UIBackgroundTaskIdentifier(rawValue: next); next += 1
        begun.append(task); expiry.append(expired)
        return task
    }
    func end(_ task: UIBackgroundTaskIdentifier) { ended.append(task) }
    /// iOS ends the latest stretch first.
    func expire() { expiry.last?() }
}

final class RideAutoExportTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var root: URL!
    private var rides: RideController!
    private var runner: RideAutoExportRunner { rides.autoExport }
    private var passes: [(RideAutoExport.Problem, RideAutoExport.Problem, Bool)] = []
    private var background: FakeAutoExportBackground!

    override func setUp() {
        suite = "volt-ride-auto-export-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-auto-export-\(UUID().uuidString)", isDirectory: true)
        rides = RideController(root: root, settings: settings, clock: clock)
        rides.timerTicks = false
        rides.autoStartPolicy = AutoStartPolicy()
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        runner.source = rides.autoExportSource(cache: cache, zone: { TimeZone(identifier: "America/Denver")! })
        runner.done = { [unowned self] in passes.append(($0, $1, $2)) }
        runner.enabled = true
        background = FakeAutoExportBackground()
        runner.background = background
    }

    override func tearDown() {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    private func spin(_ until: () -> Bool, timeout: TimeInterval = 60) {
        let end = Date().addingTimeInterval(timeout)
        while !until() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// One finished synthetic ride; returns its id.
    private func seed(_ n: Int = 0) throws -> String {
        let library = try RideLibrary(directory: root.appendingPathComponent("rides"), heldDirectory: root.appendingPathComponent("rides-held"))
        let wall: Int64 = 1_791_806_400_000 + Int64(n) * 86_400_000
        let id = try library.start(scooterId: "UT5", label: "Ride \(n)", wallMs: wall, monoMs: 0)
        for s in 0..<60 {
            let ms = Int64(s) * 1000
            try library.sample(wallMs: wall + ms, monoMs: ms, readings: [
                ("speed_kmh", RideJournal.Reading(number: 18, text: "18", unit: "", sourceCmd: 0x92, updatedMonoMs: ms)),
                ("odometer_km", RideJournal.Reading(number: 100 + Double(s) * 0.01, text: "", unit: "", sourceCmd: 0x92, updatedMonoMs: ms))])
        }
        _ = try library.stop(wallMs: wall + 60_000, monoMs: 60_000)
        return id
    }

    private func open() {
        rides.open()
        spin { rides.storageReady }
    }
    private func folder(_ name: String = "picked") throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func pass() {
        let before = passes.count
        runner.start()
        spin { passes.count > before && !runner.busy }
    }
    private func names(_ url: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }

    func testAFinishedRideIsCopiedOnceIntoTheFolder() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        XCTAssertEqual(runner.rowState, .SAVING)
        runner.queue(id)
        pass()
        let name = RideAutoExport.everythingName(id, 1_791_806_400_000, zone: TimeZone(identifier: "America/Denver")!)
        XCTAssertEqual(names(picked), [name])
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(passes.last?.1, .NONE)
        let first = try Data(contentsOf: picked.appendingPathComponent(name))
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: first))
        // Queued again (a second stop of the same id): the same bytes are left alone, never a "name (1)".
        let modified = try FileManager.default.attributesOfItem(atPath: picked.appendingPathComponent(name).path)[.modificationDate] as? Date
        runner.queue(id)
        pass()
        XCTAssertEqual(names(picked), [name])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: picked.appendingPathComponent(name).path)[.modificationDate] as? Date, modified)
        XCTAssertEqual(names(root.appendingPathComponent("cache")), [], "every staging folder removed")
    }

    func testARideFinishedWhileTheFolderIsGoneWaitsForTheNextPass() throws {
        let a = try seed(0), b = try seed(1)
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        try FileManager.default.removeItem(at: picked)
        runner.queue(a); runner.queue(b)
        pass()
        XCTAssertEqual(runner.pending, [a, b], "both wait")
        XCTAssertEqual(runner.problem, .FOLDER)
        XCTAssertEqual(runner.rowState, .FOLDER_PROBLEM)
        _ = try folder()
        try runner.keep(picked, turnOn: false)
        XCTAssertEqual(runner.problem, .NONE, "a folder chosen again clears the problem")
        pass()
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(names(picked).count, 2)
    }

    func testOffDropsTheWaitingRidesAndTheFolder() throws {
        let id = try seed()
        open()
        try runner.keep(try folder(), turnOn: true)
        runner.queue(id)
        runner.set(on: false)
        XCTAssertEqual(runner.rowState, .OFF)
        XCTAssertEqual(runner.pending, [])
        XCTAssertNil(runner.storedBookmark)
        XCTAssertFalse(runner.waiting)
        runner.queue(id)
        XCTAssertEqual(runner.pending, [], "off: a finished ride doesn't wait")
        let count = passes.count
        runner.start()
        XCTAssertFalse(runner.busy)
        XCTAssertEqual(passes.count, count, "no pass while off")
    }

    func testABookmarkThatNoLongerResolvesAsksAgain() throws {
        let id = try seed()
        open()
        settings.set(true, forKey: RideAutoExport.on)
        settings.set(Data("not a bookmark".utf8), forKey: RideAutoExport.folder)
        XCTAssertEqual(runner.rowState, .FOLDER_PROBLEM)
        runner.queue(id)
        pass()
        XCTAssertEqual(runner.problem, .FOLDER)
        XCTAssertEqual(runner.pending, [id])
        settings.removeObject(forKey: RideAutoExport.folder)
        XCTAssertEqual(runner.rowState, .CHOOSE_FOLDER, "on with no folder on this phone (a restored setting)")
    }

    func testTheRetiredRouteCsvSwitchTurnsItOn() {
        settings.set(true, forKey: RideAutoExport.legacyRouteCsv)
        let fresh = RideAutoExportRunner(settings: settings, source: { _ in nil })
        XCTAssertTrue(fresh.isOn)
        XCTAssertTrue(settings.bool(forKey: RideAutoExport.on))
        XCTAssertFalse(settings.bool(forKey: RideAutoExport.legacyRouteCsv))
    }

    /// A restored "on" (an Android backup) with no folder on this phone: the row asks for one, finished rides wait, and
    /// they are copied once a folder is chosen (Android's CHOOSE_FOLDER).
    func testARestoredOnWithNoFolderAsksForOneAndItsRidesWait() throws {
        let id = try seed()
        open()
        settings.set(true, forKey: RideAutoExport.on)
        XCTAssertEqual(runner.rowState, .CHOOSE_FOLDER)
        runner.queue(id)
        XCTAssertEqual(runner.pending, [id])
        pass()
        XCTAssertEqual(runner.problem, .FOLDER)
        XCTAssertEqual(runner.rowState, .CHOOSE_FOLDER, "no folder here: still the choose line, not the problem line")
        let picked = try folder()
        XCTAssertTrue(runner.picked(picked, turnOn: false))
        spin { !runner.busy && passes.count >= 2 }
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(names(picked).count, 1)
        XCTAssertEqual(runner.rowState, .SAVING)
    }

    // MARK: the settings rows (MoreScreen.autoSaveSwitch, autoSaveFolderLine, RideAutoExportPickerActivity)

    func testTheSwitchOpensThePickerUntilAFolderIsKept() throws {
        open()
        XCTAssertTrue(runner.switchTapped(on: true), "no folder: the picker opens")
        XCTAssertFalse(runner.isOn, "the switch stays off until a folder is kept")
        XCTAssertEqual(runner.rowState, .OFF)
        let picked = try folder("VoltRides")
        XCTAssertTrue(runner.picked(picked, turnOn: true))
        XCTAssertTrue(runner.isOn)
        XCTAssertEqual(runner.rowState, .SAVING)
        XCTAssertEqual(runner.folderName, "VoltRides")
        XCTAssertEqual(RideAutoSaveSection.folderLine(.SAVING, name: runner.folderName), L.autoSaveSavingTo("VoltRides"))
        XCTAssertFalse(runner.switchTapped(on: false))
        XCTAssertFalse(runner.isOn)
        XCTAssertNil(runner.storedBookmark, "off forgets the folder")
        XCTAssertTrue(runner.switchTapped(on: true), "and asks for it again")
        // A folder whose bookmark can't be made: nothing is kept and the switch stays as it was.
        runner.makeBookmark = { _ in throw CocoaError(.fileReadNoPermission) }
        XCTAssertFalse(runner.picked(picked, turnOn: true))
        XCTAssertFalse(runner.isOn)
        XCTAssertNil(runner.storedBookmark)
    }

    func testTheFolderLineForEachState() {
        XCTAssertEqual(RideAutoSaveSection.folderLine(.OFF, name: nil), L.autoSaveNoFolder)
        XCTAssertEqual(RideAutoSaveSection.folderLine(.CHOOSE_FOLDER, name: nil), L.autoSaveChooseFolder)
        XCTAssertEqual(RideAutoSaveSection.folderLine(.FOLDER_PROBLEM, name: "x"), L.autoSaveFolderProblem)
        XCTAssertEqual(RideAutoSaveSection.folderLine(.SAVE_PROBLEM, name: "x"), L.autoSaveSaveProblem)
        XCTAssertEqual(RideAutoSaveSection.folderLine(.SAVING, name: nil), L.autoSaveSavingChosen, "no readable name")
        XCTAssertEqual(L.autoSaveSavingTo("VoltRides"), "Saving to VoltRides")
        XCTAssertEqual(RideAutoSaveSection.lineColor(.FOLDER_PROBLEM), RidingColors.orange)
        XCTAssertEqual(RideAutoSaveSection.lineColor(.SAVE_PROBLEM), RidingColors.orange)
        XCTAssertEqual(RideAutoSaveSection.lineColor(.CHOOSE_FOLDER), RidingColors.orange)
        XCTAssertEqual(RideAutoSaveSection.lineColor(.OFF), RidingColors.dim)
        XCTAssertEqual(RideAutoSaveSection.lineColor(.SAVING), VoltPalette.muted)
    }

    // MARK: a stale bookmark (iPhone)

    func testAStaleBookmarkIsMadeAgainAndSavingCarriesOn() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        let realResolve = runner.resolve, realMake = runner.makeBookmark
        var stale = true, made = 0
        runner.resolve = { data in realResolve(data).map { ($0.url, stale) } }
        runner.makeBookmark = { url in made += 1; stale = false; return try realMake(url) }
        XCTAssertEqual(runner.rowState, .SAVING, "stale but resolving: still saving, not a folder problem")
        runner.queue(id)
        pass()
        XCTAssertEqual(made, 1, "made again once")
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(names(picked).count, 1)
        XCTAssertNotNil(runner.storedBookmark)
    }

    func testAStaleBookmarkThatCantBeMadeAgainIsStillUsedThisTime() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        let kept = runner.storedBookmark
        let realResolve = runner.resolve
        runner.resolve = { data in realResolve(data).map { ($0.url, true) } }
        runner.makeBookmark = { _ in throw CocoaError(.fileReadNoPermission) }
        runner.queue(id)
        pass()
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(names(picked).count, 1)
        XCTAssertEqual(runner.storedBookmark, kept, "the stored bookmark is left as it was")
    }

    // MARK: iOS's background time and the front-of-screen retry (iPhone)

    func testEachRunOfPassesHasBackgroundTimeGivenBackOnce() throws {
        let a = try seed(0), b = try seed(1), c = try seed(2)
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        runner.queue(a)
        pass()
        XCTAssertEqual(background.begun.count, 1)
        XCTAssertEqual(background.ended, background.begun)
        // A start during a pass asks for one more, under the same stretch of time (whether the running pass already
        // took the later ride depends on when its worker reads the list: either way it's one stretch).
        runner.queue(b)
        runner.start()
        runner.queue(c)
        runner.start()
        spin { !runner.busy && runner.pending.isEmpty && passes.count >= 2 }
        XCTAssertEqual(names(picked).count, 3)
        XCTAssertEqual(background.begun.count, 2)
        XCTAssertEqual(background.ended, background.begun, "each given back once")
    }

    func testIOSEndingTheTimeFirstGivesItBackOnceAndTheRideStillGoes() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        runner.queue(id)
        let before = passes.count
        runner.start()
        background.expire()
        XCTAssertEqual(background.ended.count, 1)
        spin { passes.count > before && !runner.busy }
        XCTAssertEqual(background.ended.count, 1, "not given back twice")
        XCTAssertEqual(names(picked).count, 1)
    }

    func testComingToTheFrontRetriesUnlessTheFolderIsTheProblem() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        runner.queue(id)
        // The folder is the problem: that waits for the rider.
        settings.set(RideAutoExport.Problem.FOLDER.id, forKey: RideAutoExport.problem)
        runner.cameToFront()
        XCTAssertFalse(runner.busy)
        // The library isn't open yet: nothing (a read then would look deleted).
        settings.set(RideAutoExport.Problem.SAVE.id, forKey: RideAutoExport.problem)
        runner.ready = { false }
        runner.cameToFront()
        XCTAssertFalse(runner.busy)
        runner.ready = { true }
        let before = passes.count
        runner.cameToFront()
        XCTAssertTrue(runner.busy)
        spin { passes.count > before && !runner.busy }
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(names(picked).count, 1)
    }

    // MARK: #859 round 1's follow-ups

    /// A ride the library can't read now is a save problem, retried, never dropped as deleted.
    func testARideThatCantBeReadWaitsAsASaveProblem() throws {
        let id = try seed()
        // The library isn't open: get can't answer (as a read error would).
        try runner.keep(try folder(), turnOn: true)
        runner.queue(id)
        pass()
        XCTAssertEqual(runner.problem, .SAVE)
        XCTAssertEqual(runner.pending, [id], "still waiting")
        open()
        pass()
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(runner.pending, [])
    }

    /// A ride deleted while its file was being written: nothing partial is saved, and it finishes as a deleted ride.
    func testARideDeletedDuringItsCopySavesNothing() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        runner.source = rides.autoExportSource(cache: cache, zone: { TimeZone(identifier: "America/Denver")! }, written: { [unowned self] gone in
            self.rides.queue.sync { try? self.rides.library?.delete(gone) }
        })
        runner.queue(id)
        pass()
        XCTAssertEqual(names(picked), [], "nothing saved")
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(names(cache), [], "the staging folder removed")
    }

    /// The bookmark is kept as text under Android's key (PrefsRegistry: this phone's String), so the preferences layer
    /// reads it as the phone's own value; one stored as Data by an earlier build still resolves.
    func testTheBookmarkIsKeptAsThisPhonesText() throws {
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        XCTAssertNotNil(settings.string(forKey: RideAutoExport.folder))
        XCTAssertNotNil(Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.rideAutoExportFolder), "read as the String it is registered as")
        let data = try XCTUnwrap(runner.storedBookmark)
        settings.set(data, forKey: RideAutoExport.folder)
        XCTAssertEqual(runner.rowState, .SAVING, "an earlier build's Data still resolves")
        try runner.keep(picked, turnOn: false)
        XCTAssertNotNil(settings.string(forKey: RideAutoExport.folder), "written as text at the next keep")
    }

    // MARK: #872 round 1's follow-ups

    /// A folder an earlier build kept as raw Data is text from the start (migrate), so a restore, which keeps this
    /// phone's String, can't drop it; it still resolves.
    func testAnEarlierBuildsDataBookmarkIsTextFromTheStart() throws {
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        let data = try XCTUnwrap(runner.storedBookmark)
        settings.set(data, forKey: RideAutoExport.folder)
        XCTAssertNil(settings.string(forKey: RideAutoExport.folder), "kept as Data, as a #859 build did")
        let next = RideAutoExportRunner(settings: settings, source: { _ in nil })
        XCTAssertEqual(settings.string(forKey: RideAutoExport.folder), data.base64EncodedString())
        XCTAssertEqual(next.storedBookmark, data)
        XCTAssertNotNil(Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.rideAutoExportFolder))
        XCTAssertEqual(next.rowState, .SAVING)
    }

    /// A waiting id the library can never read (not a ride id) finishes as a deleted ride does: dropped, no problem,
    /// nothing written. A real ride beside it is still copied.
    func testAMalformedWaitingIdIsDropped() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        runner.queue("not-a-ride")
        runner.queue("../" + id)
        runner.queue(id)
        pass()
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(names(picked), [RideAutoExport.everythingName(id, 1_791_806_400_000, zone: TimeZone(identifier: "America/Denver")!)])
    }

    /// The check after the file is written failing (a throw from the hook stands for it): the staged copy goes from the
    /// cache, nothing is saved, and the ride waits as a save problem.
    func testAFailedCheckAfterWritingRemovesTheStagedCopy() throws {
        let id = try seed()
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        let cache = root.appendingPathComponent("cache", isDirectory: true)
        runner.source = rides.autoExportSource(cache: cache, zone: { TimeZone(identifier: "America/Denver")! }, written: { _ in
            throw CocoaError(.fileReadUnknown)
        })
        runner.queue(id)
        pass()
        XCTAssertEqual(names(cache), [], "the staging folder removed")
        XCTAssertEqual(names(picked), [])
        XCTAssertEqual(runner.problem, .SAVE)
        XCTAssertEqual(runner.pending, [id], "still waiting")
    }

    /// The comparison runs inside the coordinated read: the same bytes, other bytes, no file.
    func testTheFolderComparesInsideItsRead() throws {
        let picked = try folder()
        let data = root.appendingPathComponent("data.json")
        try Data("{\"a\":1}".utf8).write(to: data)
        let f = DirectoryFolder(picked)
        defer { f.close() }
        XCTAssertNil(try f.same("x.json", as: data))
        try Data("{\"a\":1}".utf8).write(to: picked.appendingPathComponent("x.json"))
        XCTAssertEqual(try f.same("x.json", as: data), true)
        try Data("{\"a\":2}".utf8).write(to: picked.appendingPathComponent("x.json"))
        XCTAssertEqual(try f.same("x.json", as: data), false)
    }

    /// Marked notified only once posted: a failure while notifications aren't allowed shows nothing and counts as not
    /// posted, so the same failure posts once they are.
    func testAFailureIsMarkedNotifiedOnlyOncePosted() {
        let center = FakeNoticeCenter()
        let n = notices(center, allowed: false)
        let rules = RideAutoExportNotices(notices: n, visible: { false })
        rules.finished(before: .NONE, after: .SAVE)
        XCTAssertTrue(center.delivered.isEmpty)
        XCTAssertEqual(rules.notified, .NONE, "not posted, not marked")
        center.permissionNow = .allowed
        n.refresh()
        spin { n.allowed }
        rules.finished(before: .SAVE, after: .SAVE)
        XCTAssertEqual(center.delivered[NoticeRequest.id(.autoExport, RideAutoExportNotices.scope)]?.body, L.autoSaveWriteNotice)
        XCTAssertEqual(rules.notified, .SAVE)
    }

    // MARK: the failure notice (ScooterService.rideAutoExportFinished, AUTO_EXPORT_NOTICE)

    private func notices(_ center: FakeNoticeCenter, allowed: Bool = true) -> Notices {
        center.permissionNow = allowed ? .allowed : .denied
        let n = Notices(center: center, defaults: settings)
        spin { n.known }
        return n
    }

    func testAFailureOutOfSightPostsOncePerKindAndASuccessTakesItBack() {
        let center = FakeNoticeCenter()
        let n = notices(center)
        var visible = false
        let rules = RideAutoExportNotices(notices: n, visible: { visible })
        let id = NoticeRequest.id(.autoExport, RideAutoExportNotices.scope)
        rules.finished(before: .NONE, after: .FOLDER)
        XCTAssertEqual(center.delivered[id]?.title, L.autoSaveFailed)
        XCTAssertEqual(center.delivered[id]?.body, L.autoSaveFolderNotice)
        let adds = center.adds
        rules.finished(before: .FOLDER, after: .FOLDER)
        XCTAssertEqual(center.adds, adds, "the same failure isn't posted again")
        // The kind changes while Volt is in front: no notice (the row shows it); the next hidden one of it posts.
        visible = true
        rules.finished(before: .FOLDER, after: .SAVE)
        XCTAssertEqual(center.delivered[id]?.body, L.autoSaveFolderNotice, "nothing posted while in front")
        visible = false
        rules.finished(before: .SAVE, after: .SAVE)
        XCTAssertEqual(center.delivered[id]?.body, L.autoSaveWriteNotice)
        // A copy succeeds: the notice goes.
        rules.finished(before: .SAVE, after: .NONE)
        XCTAssertNil(center.delivered[id])
        XCTAssertEqual(rules.notified, .NONE)
    }

    func testTheNoticeNeverAsksAndWaitsForPermission() {
        let center = FakeNoticeCenter()
        let n = notices(center, allowed: false)
        RideAutoExportNotices(notices: n, visible: { false }).finished(before: .NONE, after: .SAVE)
        XCTAssertTrue(center.delivered.isEmpty)
        XCTAssertEqual(center.prompts, 0, "never prompts")
    }

    func testTheNoticeOutlivesTheLaunchTidy() {
        let center = FakeNoticeCenter()
        let n = notices(center)
        n.post(RideAutoExportNotices.request(.FOLDER))
        n.tidy(saved: [])
        XCTAssertNotNil(center.delivered[NoticeRequest.id(.autoExport, RideAutoExportNotices.scope)],
                        "about the app, not a scooter: kept until a copy succeeds")
    }

    /// A deleted ride has nothing to write: it finishes quietly and needs no folder.
    func testADeletedRideFinishesQuietly() throws {
        open()
        let picked = try folder()
        try runner.keep(picked, turnOn: true)
        runner.queue("00000000-0000-4000-8000-000000000000")
        pass()
        XCTAssertEqual(runner.pending, [])
        XCTAssertEqual(runner.problem, .NONE)
        XCTAssertEqual(names(picked), [])
    }
}
