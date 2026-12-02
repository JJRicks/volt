// Replays the connection policy's golden cases (ios/Parity/connection-v1.json, written from Volt's Java by
// tests/ParityExportConnection.java): WorkReasons over all 64 reason combinations and every answer, the ten-second
// background deadline, and the Background connection switch's key, default and wording. Booleans and integers only:
// every case matches exactly.
import Foundation
import XCTest
@testable import VoltKit

final class ConnectionParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("connection-v1.json") }

    func testEveryReasonCombinationGivesAndroidsAnswers() throws {
        let cases = try XCTUnwrap(try json()["cases"] as? [[String: Any]])
        XCTAssertEqual(cases.count, 64)
        let tf = [false, true]
        for c in cases {
            let r = WorkReasons(recording: c["recording"] as! Bool, chargeRecording: c["chargeRecording"] as! Bool,
                                holding: c["holding"] as! Bool, chargeAlertHold: c["chargeAlertHold"] as! Bool,
                                chargeLiveHold: c["chargeLiveHold"] as! Bool, phoneSaving: c["phoneSaving"] as! Bool)
            XCTAssertEqual(r.keepsWorking, c["keepsWorking"] as! Bool, "\(r)")
            XCTAssertEqual(tf.map { r.ongoing(connected: $0) }, c["ongoing"] as! [Bool], "\(r)")
            XCTAssertEqual(tf.flatMap { v in tf.map { b in r.keepsServiceUp(visible: v, backgroundConnection: b) } },
                           c["keepsServiceUp"] as! [Bool], "\(r)")
            XCTAssertEqual(tf.flatMap { s in tf.flatMap { v in tf.map { b in r.keepsServiceUp(visible: v, backgroundConnection: b, simulating: s) } } },
                           c["keepsServiceUpSimulating"] as! [Bool], "\(r)")
            XCTAssertEqual(tf.flatMap { l in tf.map { b in r.skipsTenSecondStop(leaving: l, backgroundConnection: b) } },
                           c["skipsTenSecondStop"] as! [Bool], "\(r)")
        }
    }

    func testTheDeadlineAndTheSetting() throws {
        let j = try json()
        XCTAssertEqual((j["backgroundStopMs"] as? NSNumber)?.int64Value, BackgroundStop.delayMs)
        let setting = try XCTUnwrap(j["setting"] as? [String: Any])
        XCTAssertEqual(setting["key"] as? String, ConnectionSettings.backgroundConnectionKey)
        XCTAssertEqual(setting["default"] as? Bool, ConnectionSettings.backgroundConnectionDefault)
        let w = try XCTUnwrap(j["words"] as? [String: String])
        XCTAssertEqual(w["section"], ConnectionWords.section)
        XCTAssertEqual(w["autoConnect"], ConnectionWords.autoConnect)
        XCTAssertEqual(w["background"], ConnectionWords.background)
        XCTAssertEqual(w["backgroundSub"], ConnectionWords.backgroundSub)
        XCTAssertEqual(w["paused"], ConnectionWords.paused)
        XCTAssertEqual(w["disconnected"], ConnectionWords.disconnected)
    }

    // MARK: BackgroundStop (ScooterService.applyVisibility and backgroundStop)

    func testLeavingWithNothingArmsTenSecondsThenStops() {
        var stop = BackgroundStop()
        XCTAssertEqual(stop.setVisible(false, nowMs: 1_000, reasons: .none, backgroundConnection: false), .armed(deadlineMs: 11_000))
        XCTAssertEqual(stop.due(nowMs: 5_000, reasons: .none, backgroundConnection: false, simulating: false), .wait(ms: 6_000))
        XCTAssertEqual(stop.due(nowMs: 11_000, reasons: .none, backgroundConnection: false, simulating: false), .stop)
        XCTAssertEqual(stop.deadlineMs, 0)
        XCTAssertEqual(stop.due(nowMs: 12_000, reasons: .none, backgroundConnection: false, simulating: false), .none)
    }

    func testComingBackWithinTenSecondsKeepsIt() {
        var stop = BackgroundStop()
        _ = stop.setVisible(false, nowMs: 0, reasons: .none, backgroundConnection: false)
        XCTAssertEqual(stop.setVisible(true, nowMs: 9_999, reasons: .none, backgroundConnection: false), .returned)
        XCTAssertEqual(stop.due(nowMs: 10_000, reasons: .none, backgroundConnection: false, simulating: false), .keep)
        XCTAssertEqual(stop.setVisible(true, nowMs: 10_001, reasons: .none, backgroundConnection: false), .none, "already shown")
    }

    func testTheSettingOrAReasonSkipsTheStop() {
        var stop = BackgroundStop()
        XCTAssertEqual(stop.setVisible(false, nowMs: 0, reasons: .none, backgroundConnection: true), .none)
        XCTAssertEqual(stop.due(nowMs: 60_000, reasons: .none, backgroundConnection: true, simulating: false), .keep)
        for reasons in [WorkReasons(recording: true), WorkReasons(chargeRecording: true), WorkReasons(holding: true),
                        WorkReasons(chargeAlertHold: true), WorkReasons(chargeLiveHold: true)] {
            var s = BackgroundStop()
            XCTAssertEqual(s.setVisible(false, nowMs: 0, reasons: reasons, backgroundConnection: false), .none, "\(reasons)")
        }
        // Saving a phone ride arms the stop, but the stop waits while the save runs (keepsServiceUp counts it).
        var saving = BackgroundStop()
        XCTAssertEqual(saving.setVisible(false, nowMs: 0, reasons: WorkReasons(phoneSaving: true), backgroundConnection: false),
                       .armed(deadlineMs: 10_000))
        XCTAssertEqual(saving.due(nowMs: 10_000, reasons: WorkReasons(phoneSaving: true), backgroundConnection: false, simulating: false), .keep)
    }

    func testAReasonEndingOutOfSightStopsAtOnce() {
        var stop = BackgroundStop()
        _ = stop.setVisible(false, nowMs: 0, reasons: WorkReasons(recording: true), backgroundConnection: false)
        XCTAssertEqual(stop.reconsider(nowMs: 30_000, reasons: WorkReasons(recording: true), backgroundConnection: false), .keep)
        XCTAssertEqual(stop.reconsider(nowMs: 31_000, reasons: .none, backgroundConnection: false), .stop)
        var shown = BackgroundStop()
        XCTAssertEqual(shown.reconsider(nowMs: 0, reasons: .none, backgroundConnection: false), .keep, "on screen")
    }

    func testTheSimulationKeepsOnlyWhileShown() {
        var stop = BackgroundStop()
        _ = stop.setVisible(false, nowMs: 0, reasons: .none, backgroundConnection: false)
        XCTAssertEqual(stop.due(nowMs: 10_000, reasons: .none, backgroundConnection: true, simulating: true), .stop,
                       "the background connection is the real scooter's")
    }
}
