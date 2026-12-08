// F4 (PHASE53, Dec 8 2026): the connection's failures in Android's words and states (BleController.failed). Each row
// of the decision table in work/ios-port/fc-f4-wording-STATE.md: what shows, the activity line Data › Diagnostics and
// the Couldn't connect report carry (and that the report's SAFE filter shares it), and whether Volt retries. A
// connection over ReachTransport (FindNearbyHomeTests) and the simulation's scooter, on a ManualScheduler.
import XCTest
import VoltKit
@testable import Volt

final class ConnectionFailureWordsTests: XCTestCase {
    private var clock: ManualScheduler!
    private var transport: ReachTransport!
    private var activity: [String] = []

    private func connection(_ mode: ReachTransport.Mode, serial: String = SimulationScene.serial,
                            key: String = SimulationScene.ownerKey) -> ScooterConnection {
        clock = ManualScheduler()
        let peripheral = UUID()
        let saved = SavedScooter(peripheralID: peripheral, advertisedPid: SimulationScene.advertisedPid, serial: serial)
        transport = ReachTransport(scheduler: clock, mode: mode, candidate: ScooterCandidate(peripheralID: peripheral))
        let c = ScooterConnection(scooterID: saved.id, title: "Commuter", transport: transport, scheduler: clock,
                                  saved: { saved }, allSaved: { [saved] }, keyFor: { OwnerIdentity(hex: key) })
        activity = []
        c.onActivityLine = { [unowned self] line in self.activity.append(line) }
        return c
    }

    /// The activity lines' words, without their times.
    private var said: [String] { activity.map { String($0.dropFirst(10)) } }

    private func settle(_ ms: Int64, step: Int64 = 100) {
        var left = ms
        while left > 0 {
            clock.advance(step); left -= step
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
    }

    private func assertShared(_ words: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let kept = activity.first(where: { $0.hasSuffix("  " + words) }) else {
            return XCTFail("no activity line \(words): \(said)", file: file, line: line)
        }
        XCTAssertTrue(ConnectionReport.safe(kept), "the report shares \(kept)", file: file, line: line)
    }

    // MARK: Timed out

    /// Android's 18 s connect timeout: Retrying with "Timed out · retrying", logged; CoreBluetooth's pending connect stays
    /// (no new open), and the words go when the next attempt begins after Android's delay.
    func testTheConnectTimeoutSaysTimedOutAndKeepsThePendingConnect() {
        let c = connection(.pending)
        c.start()
        settle(17_900)
        XCTAssertEqual(c.phase, .connecting)
        XCTAssertNil(c.retryNote)
        settle(200)
        XCTAssertEqual(c.phase, .reconnecting, "Android's WAITING: Retrying…")
        XCTAssertEqual(ConnectionDetailsSheet.link(c), .retrying)
        XCTAssertEqual(c.retryNote, "Timed out · retrying")
        assertShared("Timed out · retrying")
        XCTAssertEqual(transport.opens, 1, "the pending connect stays: nothing reopened")
        XCTAssertEqual(SetupConnectState.of(c.phase), .stage(.connecting), "setup keeps its Cancel")
        settle(ScooterConnection.retryDelayMs(0))
        XCTAssertNil(c.retryNote, "the next attempt began (BleController.connect: Connecting…)")
        XCTAssertEqual(c.phase, .connecting, "and it is Connecting again")
        // The next window ends the same way, once.
        settle(ScooterConnection.attemptTimeoutMs)
        XCTAssertEqual(c.retryNote, "Timed out · retrying")
        XCTAssertEqual(said.filter { $0 == "Timed out · retrying" }.count, 2)
        // CoreBluetooth's connect finally answers: the words go with the attempt they described.
        XCTAssertEqual(c.phase, .reconnecting)
        transport.linkNow()
        XCTAssertNil(c.retryNote)
        XCTAssertEqual(c.phase, .connecting, "linked, not ready: Connecting")
        XCTAssertEqual(transport.opens, 1)
    }

    /// A link that came up but whose owner check is never answered: one "Timed out" for the attempt (the 18 s window or
    /// the owner-check deadline, whichever records it), and the retry follows.
    func testASilentOwnerCheckTimesOutOnceAndRetries() {
        let c = connection(.silentOwnerCheck)
        c.start()
        // The owner-check deadline (8 s from the write) ends the attempt first: one line for it.
        settle(ScooterConnection.ownerCheckDeadlineMs + 1_000)
        XCTAssertEqual(said.filter { $0 == "Timed out · retrying" }.count, 1, "\(said)")
        assertShared("Timed out · retrying")
        XCTAssertTrue(ScooterConnection.trying(c.phase), "still trying: \(c.phase)")
        XCTAssertGreaterThanOrEqual(transport.opens, 2, "the silent link was closed and reconnected")
    }

    /// #975 F03: the 18 s window ending over a link that is already up (a slow first connection) retries nothing yet, so
    /// neither Retrying… nor "Timed out · retrying" shows, and the plain "Timed out" is logged for the attempt.
    func testTheWindowEndingOverAnUpLinkSaysNoRetry() {
        let c = connection(.pending)
        c.start()
        settle(10_000)
        transport.linkNow()
        settle(100)
        XCTAssertEqual(c.phase, .connecting, "linked, not ready")
        settle(8_100)
        XCTAssertNil(c.retryNote, "no retry is coming over the up link")
        XCTAssertEqual(c.phase, .connecting, "not Retrying…")
        XCTAssertFalse(said.contains("Timed out · retrying"), "\(said)")
        assertShared("Timed out")
        XCTAssertEqual(transport.opens, 1)
        transport.readyNow()
        settle(3_000)
        XCTAssertNil(c.retryNote)
    }

    func testStoppingEndsTheTimedOutWords() {
        let c = connection(.pending)
        c.start()
        settle(18_100)
        XCTAssertNotNil(c.retryNote)
        c.close()
        XCTAssertNil(c.retryNote, "a close ends the attempt the words described")
    }

    // MARK: Unsupported scooter

    /// The device lacks the scooter's service: "Unsupported scooter", logged with BleController's code, and no retry,
    /// on the first connection.
    func testAMissingServiceStopsOnTheFirstConnection() {
        let c = connection(.pending)
        c.start()
        settle(300)
        c.transportUnsupported(code: 0)
        XCTAssertEqual(c.phase, .stopped("Unsupported scooter"))
        assertShared("Unsupported scooter (0)")
        XCTAssertFalse(said.contains("Stopped"), "the stop's words replace the old line")
        settle(120_000)
        XCTAssertEqual(c.phase, .stopped("Unsupported scooter"), "Android doesn't retry")
        XCTAssertEqual(transport.opens, 1)
        XCTAssertNil(c.retryNote)
    }

    /// The same on a reconnect after a drop, with the characteristics missing (code -1).
    func testMissingCharacteristicsStopAReconnect() {
        let c = connection(.answer)
        c.start()
        settle(3_000)
        XCTAssertEqual(c.phase, .ready)
        transport.drop()
        XCTAssertEqual(c.phase, .reconnecting)
        assertShared("Connection lost · retrying")
        let opens = transport.opens
        c.transportUnsupported(code: -1)
        XCTAssertEqual(c.phase, .stopped("Unsupported scooter"))
        assertShared("Unsupported scooter")
        settle(120_000)
        XCTAssertEqual(transport.opens, opens, "no reconnect after an unsupported scooter")
    }

    /// Any transport that can't tell (the simulation, test doubles) keeps the old drop: TransportEvents' default.
    func testTheDefaultTransportUnsupportedIsADrop() {
        final class Plain: TransportEvents {
            var lost: (ConnectionEventLog.Reason, Int)?
            func transportSearching() {}
            func transportConnecting() {}
            func transportReady() {}
            func transportReceived(_ bytes: [UInt8]) {}
            func transportWriteFinished(_ success: Bool) {}
            func transportLost() {}
            func transportLost(_ reason: ConnectionEventLog.Reason, code: Int) { lost = (reason, code) }
            func transportUnavailable(_ why: BluetoothAvailability) {}
        }
        let p = Plain()
        p.transportUnsupported(code: 0)
        XCTAssertEqual(p.lost?.0, .SERVICE_DISCOVERY_FAILED)
        XCTAssertEqual(p.lost?.1, 0)
    }

    // MARK: stops and retries in Android's words

    func testARefusedKeyStopsWithAndroidsWords() {
        let c = connection(.answer, key: "AAAAAAAAAAAA")
        c.start()
        settle(3_000)
        XCTAssertEqual(c.phase, .stopped("Owner identity rejected"))
        XCTAssertEqual(L.failure(.ownerRejected(1)), "Owner identity rejected")
        XCTAssertTrue(said.contains { $0.hasPrefix("Owner identity rejected") }, "\(said)")
        assertShared(said.first { $0.hasPrefix("Owner identity rejected") } ?? "")
        settle(60_000)
        XCTAssertEqual(transport.opens, 1, "no retry")
    }

    func testAnotherSerialStopsAsNotTheSavedScooter() {
        let c = connection(.answer, serial: "N25380000US999999")
        c.start()
        settle(3_000)
        XCTAssertEqual(c.phase, .stopped("Not the saved scooter"))
        assertShared("Not the saved scooter")
        settle(60_000)
        XCTAssertEqual(transport.opens, 1)
    }

    func testAFailedConnectRetriesWithItsCode() {
        let c = connection(.connectFails)
        c.start()
        settle(400)
        XCTAssertTrue(ScooterConnection.trying(c.phase), "retrying: \(c.phase)")
        assertShared("Connection failed · retrying (\(ReachTransport.failCode))")
        XCTAssertGreaterThanOrEqual(transport.opens, 2, "reopened")
    }

    func testSilenceSaysSignalLostAndRetries() {
        let c = connection(.answer)
        c.start()
        settle(3_000)
        XCTAssertEqual(c.phase, .ready)
        transport.scene.scooter.silent = true
        settle(16_000)
        assertShared("Signal lost · retrying")
        XCTAssertEqual(said.filter { $0.hasPrefix("Signal lost") || $0.hasPrefix("Connection lost") }.count, 1,
                       "one line per ending: the link's close that follows isn't a second: \(said)")
    }

    /// Every way a session ends, in Android's words (BleController's Msg for each), English for the log.
    func testEveryFailureHasAndroidsWords() {
        let words: [(SessionFailure, String)] = [
            (.ownerRejected(1), "Owner identity rejected"), (.ownerCheckFailed(nil), "Owner check failed"),
            (.unrecognisedScooter, "Unrecognised scooter"), (.notExpectedScooter, "Not the saved scooter"),
            (.unsupportedFirmware, "Unsupported firmware"), (.writeFailed, "Send failed"), (.writeTimedOut, "Send failed"),
            (.signalLost, "Signal lost"), (.linkLost, "Connection lost"), (.changeNotConfirmed, "Change not confirmed"),
        ]
        for (failure, english) in words {
            XCTAssertEqual(L.failure(failure), english)
            XCTAssertEqual(L.failureEnglish(failure), english)
        }
    }
}

/// F4's other wording items in the app: the owner file's refusals, Add a scooter's chips, the Overview readings slot's
/// name (G11) and the ride chart's spoken value.
final class WordingParityAppTests: XCTestCase {
    func testTheOwnerFilesLimitAndItsTwoMessages() {
        let owner = "{\"owner_identity\": \"860012345678\", \"name\": \"Commuter\"}"
        guard case .success(let file) = SetupOwnerFile.load(Data(owner.utf8)) else { return XCTFail("a real owner file") }
        XCTAssertEqual(file.name, "Commuter")
        XCTAssertEqual(SetupOwnerFile.load(nil), .failure(.unreadable))
        XCTAssertEqual(SetupOwnerFile.load(Data(repeating: 0x41, count: OwnerIdentityParser.maxInput + 1)), .failure(.tooBig))
        XCTAssertNotEqual(SetupOwnerFile.load(Data(repeating: 0x41, count: OwnerIdentityParser.maxInput)), .failure(.tooBig),
                          "exactly 1 MiB is read, as readLimited reads it")
        XCTAssertEqual(SetupOwnerFile.load(Data("{\"name\": \"Commuter\"}".utf8)), .failure(.notOwnerFile))
        XCTAssertEqual(SetupOwnerFile.Refusal.tooBig.words, "Owner setup files must be smaller than 1 MiB.")
        XCTAssertEqual(SetupOwnerFile.Refusal.unreadable.words, "The owner setup file could not be read.")
        XCTAssertEqual(SetupOwnerFile.Refusal.notOwnerFile.words, "Not an owner file.")
        let session = SetupSession()
        session.ownerFileRefusal = .tooBig
        SetupOwnerFileView.take(file, session: session)
        XCTAssertNil(session.ownerFileRefusal, "a taken file clears the refusal")
    }

    func testAddAScootersChipsAreAndroids() {
        let mine = SavedScooter(name: "Commuter", peripheralID: UUID())
        let other = SavedScooter(name: "Weekend", peripheralID: UUID())
        XCTAssertEqual(SightingCard.Saved.of(mine, active: mine), .yours)
        XCTAssertEqual(SightingCard.Saved.of(other, active: mine), .saved)
        XCTAssertEqual(SightingCard.Saved.of(nil, active: mine), .no)
        XCTAssertEqual(SightingCard.Saved.yours.chip, "Yours")
        XCTAssertEqual(SightingCard.Saved.saved.chip, "Saved")
        XCTAssertNil(SightingCard.Saved.no.chip)
        XCTAssertEqual(SightingCard.Saved.yours.spoken, ", your scooter")
        XCTAssertEqual(SightingCard.Saved.saved.spoken, ", saved scooter in My scooters")
        XCTAssertEqual(SightingCard.Saved.no.spoken, "")
        // #975 F07: setup's chip is the strongest match over every profile, as Add's list: the active scooter matching by
        // its identifier alone loses to another profile matching by identifier and address.
        let peripheral = UUID()
        let address = "02:00:00:00:00:09"
        let active = SavedScooter(name: "Mine", peripheralID: peripheral)
        let strongest = SavedScooter(name: "Other", peripheralID: peripheral, hardwareAddress: address)
        let candidate = ScooterCandidate(peripheralID: peripheral, hardwareAddress: HardwareAddress(text: address))
        XCTAssertEqual(SetupScanList.chip(candidate, among: [active, strongest], active: active), .saved)
        XCTAssertEqual(SetupScanList.chip(candidate, among: [active], active: active), .yours)
        XCTAssertEqual(SetupScanList.chip(ScooterCandidate(peripheralID: UUID()), among: [active, strongest], active: active), .no)
    }

    /// G11: the slot names the reading as the card does (HomeReadingsEditor.slot: DashboardScreen.cardLabel); the row's
    /// line keeps the short names (HomeReadingsEditor.name).
    func testOverviewReadingsSlotsSayTotalOdometer() {
        XCTAssertEqual(HomeReadingsText.slotName(HomeReadings.odometer), "Total odometer")
        XCTAssertEqual(HomeReadingsText.slotName(HomeReadings.driveMode), "Drive mode")
        XCTAssertEqual(HomeReadingsText.summary([HomeReadings.odometer, HomeReadings.driveMode]), "Odometer, Drive mode")
    }

    /// RideChartView.updateAccessibilityDescription's sentences after the chart's name (VoiceOver's label).
    func testTheRideChartSpeaksAsAndroids() {
        let speed = RideChartData.Series(key: "gps_speed", unit: "mph", color: 0, index: 2,
                                         values: [RideChartData.Value(time: 0, value: 12, segment: 0),
                                                  RideChartData.Value(time: 1_000, value: 14, segment: 0)],
                                         scale: ChartScale.Range(0, 40))
        XCTAssertEqual(RideChartPanel.spoken([], at: 500), "No readings selected")
        // #975 F05: with no cursor yet the chart reads where the readout does (the last sample every chosen line has),
        // never "No recorded samples" while it draws lines.
        XCTAssertEqual(RideChartPanel.spoken([speed], at: .nan), RideChartPanel.spoken([speed], at: 1_000))
        XCTAssertTrue(RideChartPanel.spoken([speed], at: .nan).hasPrefix("At 0:01.000. "))
        let at = RideChartPanel.spoken([speed], at: 1_000)
        XCTAssertTrue(at.hasPrefix("At 0:01.000. "), at)
        XCTAssertTrue(at.hasSuffix(": 14.0 mph"), "the sample is at the cursor: no second time: \(at)")
        let empty = RideChartData.Series(key: "gps_speed", unit: "mph", color: 0, index: 2,
                                         values: [RideChartData.Value(time: 1_000, value: nil, segment: 0)], scale: ChartScale.Range(0, 40))
        XCTAssertTrue(RideChartPanel.spoken([empty], at: 1_000).hasSuffix(": No reading"))
        // #975 F04: a chosen line without data is spoken as chosen: "No reading" beside a line with data, and a chart
        // of only such lines "No recorded samples" (RideChartView's NaN cursor), never "No readings selected".
        let none = RideChartData.Series(key: "gps_speed", unit: "mph", color: 0, index: 2, values: [], scale: ChartScale.Range(0, 40))
        XCTAssertFalse(none.available)
        XCTAssertEqual(RideChartPanel.spoken([none], at: .nan), "No recorded samples")
        let power = RideChartData.Series(key: "power_w", unit: "W", color: 0, index: 0,
                                         values: [RideChartData.Value(time: 2_000, value: 300, segment: 0)], scale: ChartScale.Range(0, 1000))
        let mixed = RideChartPanel.spoken([power, none], at: .nan)
        XCTAssertTrue(mixed.hasPrefix("At 0:02.000. "), mixed)
        XCTAssertTrue(mixed.hasSuffix(": No reading"), "the chosen line without data is named: \(mixed)")
        // #975 F06: an absurd restored time can't trap the conversion (Java's saturating (long) cast).
        XCTAssertEqual(RideChartPanel.javaLong(9.3e18), Int64.max)
        XCTAssertEqual(RideChartPanel.javaLong(-9.3e18), Int64.min)
        XCTAssertEqual(RideChartPanel.javaLong(.nan), 0)
        XCTAssertEqual(RideChartPanel.javaLong(1_999.9), 1_999)
        XCTAssertTrue(RideChartPanel.spoken([speed], at: 9.3e18).hasPrefix("At "))
        XCTAssertEqual(TextCatalog.string("maps_chart_zoom_in"), "Zoom in")
        XCTAssertEqual(TextCatalog.string("maps_chart_zoom_out"), "Zoom out")
        XCTAssertEqual(TextCatalog.string("maps_chart_fit_ride"), "Fit whole ride")
    }
}
