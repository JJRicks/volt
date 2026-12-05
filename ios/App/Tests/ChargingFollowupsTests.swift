// #730's smaller follow-ups on the iPhone: the auto-record caption says nothing of notifications (F06), a chart's time
// value past the range never traps (F12), and render scenes keep their rides and charges in a temporary root (r2 F01).

import XCTest
import VoltKit
@testable import Volt

final class ChargingFollowupsTests: XCTestCase {
    func testTheAutoRecordCaptionDoesntAskForNotifications() {
        XCTAssertFalse(L.autoRecordSub.lowercased().contains("notification"), L.autoRecordSub)
        XCTAssertTrue(TextCatalog.string("more_charge_auto_record_sub").lowercased().contains("notification"), "Android's own says it")
    }

    func testAChartTimePastTheRangeSaturates() {
        XCTAssertEqual(ChargeChartMs.whole(.nan), 0)
        XCTAssertEqual(ChargeChartMs.whole(.infinity), .max)
        XCTAssertEqual(ChargeChartMs.whole(-.infinity), .min)
        XCTAssertEqual(ChargeChartMs.whole(1e300), .max)
        XCTAssertEqual(ChargeChartMs.whole(2.5), 3)
        XCTAssertEqual(ChargeChartMs.whole(-2.5), -2, "Java's ties toward positive infinity")
        XCTAssertEqual(ChargeChartMs.whole(1_800_000_000_000.4), 1_800_000_000_000)
        // The texts it feeds don't trap at the ends.
        _ = L.clock(ChargeChartMs.whole(1e300))
        _ = ChargeHistoryText.dateTime(ChargeChartMs.whole(-1e300))
    }

    func testARenderSceneWithoutItsOwnRootGetsATemporaryOne() {
        let root = RenderSetup.defaultRoot()
        XCTAssertTrue(root.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        XCTAssertNotEqual(root.standardizedFileURL, RideController.applicationSupport().standardizedFileURL)
    }

    /// #780 r1 F06/F04: the Charger row as MainActivity's chargerLine shows it.
    func testTheChargerRowNamesTheFamilyInUseAndWhy() {
        let label = ChargerRow.shown(effective: .highSpeed, basis: .recording, savedAuto: false, locked: true)
        XCTAssertEqual(label.value, L.chargerHighSpeed)
        XCTAssertEqual(label.sub, L.chargerRecordingLabel, "the owner's recording label: stop to change")
        let detectedRecording = ChargerRow.shown(effective: .stock, basis: .recording, savedAuto: true, locked: false)
        XCTAssertEqual(detectedRecording.value, L.chargerAutoFamily(L.chargerStock))
        XCTAssertEqual(detectedRecording.sub, L.chargerDetected)
        let otherScooterRecording = ChargerRow.shown(effective: .stock, basis: .manual, savedAuto: false, locked: true)
        XCTAssertEqual(otherScooterRecording.sub, L.chargerStopRecording)
        let manual = ChargerRow.shown(effective: .stock, basis: .manual, savedAuto: false, locked: false)
        XCTAssertEqual(manual.value, L.chargerStock)
        XCTAssertNil(manual.sub)
        XCTAssertEqual(ChargerRow.shown(effective: nil, basis: .unknown, savedAuto: true, locked: false).value, L.chargerAutomatic)
    }

    /// #826 round 1 follow-up: an email prepared while riding mode covers the root waits for the root, however long the
    /// ride (past the mailbox's two minutes), and shows once it's back; an older one waiting is dropped with its file.
    func testAnEmailPreparedUnderRidingModeWaitsForTheRoot() throws {
        var now: Int64 = 1_000
        let post = ChargeEmailPost(now: { now })
        post.rootAppeared()
        post.rootGone()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("volt-email-post-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let first = dir.appendingPathComponent("first.json"), second = dir.appendingPathComponent("second.json")
        for f in [first, second] { try Data("{}".utf8).write(to: f) }
        post.deliver(ChargeSend.Export(first, "UT5 MAX"))
        post.deliver(ChargeSend.Export(second, "UT5 MAX"))
        let settled = expectation(description: "delivered")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
        XCTAssertNil(post.mail); XCTAssertNil(post.share)
        XCTAssertEqual(post.waiting?.file, second, "the later one waits")
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path), "the older one's file went")
        now += ChargeSend.Mailbox.HOLD_MS * 10
        post.rootAppeared()
        let shown = expectation(description: "shown")
        DispatchQueue.main.async { DispatchQueue.main.async { shown.fulfill() } }
        wait(for: [shown], timeout: 5)
        XCTAssertNil(post.waiting)
        XCTAssertEqual((post.mail ?? post.share)?.file, second, "shown when the root is back")
    }
}
