// ConnectionReportTest and IssueReportTest, ported: failed attempts and the offer's rules (lane P8's rows 8 and 13
// build on them), the per-scooter journal, which activity lines are shared, and the report and email texts.
import Foundation
import XCTest
@testable import VoltKit

final class ConnectionReportTests: XCTestCase {
    static let NOW: Int64 = 1_792_026_000_000

    func record(_ elapsed: Int64, _ reason: ConnectionEventLog.Reason, _ code: Int, _ phase: ConnectionEventLog.Phase) -> ConnectionEventLog.Record {
        ConnectionEventLog.Record(wallMs: Self.NOW + elapsed, elapsedMs: 900_000_000 + elapsed, reason: reason, statusCode: code, visible: true,
                                  recording: false, phase: phase, statusAgeMs: -1, frameAgeMs: -1)!
    }
    /// The N65i before its fix: each scan-started attempt timed out during the owner check.
    func n65iLike() -> [ConnectionEventLog.Record] {
        [record(0, .CONNECT_ATTEMPT, -1, .SCANNING), record(18_000, .CONNECT_TIMEOUT, -1, .AUTHENTICATING),
         record(32_000, .EXPLICIT_DISCONNECT, -1, .SCANNING), record(36_000, .CONNECT_ATTEMPT, -1, .SCANNING),
         record(54_000, .CONNECT_TIMEOUT, -1, .AUTHENTICATING)]
    }

    func testAttempts() {
        XCTAssertEqual(ConnectionReport.failedAttempts(n65iLike()), 2, "two timed-out owner checks are two failures")
        var recovered = n65iLike()
        recovered.append(record(60_000, .AUTHENTICATED_READY, 0, .READY))
        XCTAssertEqual(ConnectionReport.failedAttempts(recovered), 0, "a successful connection resets the count")
        recovered.append(record(70_000, .NATIVE_DISCONNECT, 147, .CONNECTING))
        XCTAssertEqual(ConnectionReport.failedAttempts(recovered), 1, "only failures after the last success count")
        for r in [ConnectionEventLog.Reason.EXPLICIT_DISCONNECT, .BACKGROUND_PAUSE, .ADAPTER_OFF, .IDENTITY_REJECTED, .SERVICE_CLOSED, .CHARGE_STARTED, .CONNECT_ATTEMPT] {
            XCTAssertFalse(ConnectionReport.failure(r), "the owner's own action, a pause or a pending connect is not a failure: \(r)")
        }
        for r in [ConnectionEventLog.Reason.AUTHENTICATION_FAILED, .UNSUPPORTED_RESPONSE, .SERVICE_DISCOVERY_FAILED, .NOTIFICATION_FAILED,
                  .CONNECT_FAILED, .CONNECT_TIMEOUT, .NATIVE_DISCONNECT, .WRITE_FAILED, .WRITE_TIMEOUT] {
            XCTAssertTrue(ConnectionReport.failure(r), "\(r)")
        }
        // The iPhone's session endings map onto that set: an owner check refused counts, another scooter doesn't.
        XCTAssertTrue(ConnectionReport.failure(ConnectionEventLog.reason(for: .ownerRejected(3)).0))
        XCTAssertTrue(ConnectionReport.failure(ConnectionEventLog.reason(for: .ownerCheckFailed(nil)).0))
        XCTAssertTrue(ConnectionReport.failure(ConnectionEventLog.reason(for: .writeTimedOut).0))
        XCTAssertFalse(ConnectionReport.failure(ConnectionEventLog.reason(for: .notExpectedScooter).0))
        XCTAssertEqual(ConnectionEventLog.reason(for: .ownerRejected(3)).1, 3)
    }

    func testOffer() {
        XCTAssertTrue(ConnectionReport.due(neverConnected: true, n65iLike(), stored: "", nowMs: Self.NOW))
        XCTAssertFalse(ConnectionReport.due(neverConnected: false, n65iLike(), stored: "", nowMs: Self.NOW), "a scooter that once connected is not offered")
        XCTAssertFalse(ConnectionReport.due(neverConnected: true, Array(n65iLike().prefix(2)), stored: "", nowMs: Self.NOW), "one failure is not enough")
        XCTAssertFalse(ConnectionReport.due(neverConnected: true, n65iLike(), stored: "never", nowMs: Self.NOW))
        XCTAssertFalse(ConnectionReport.due(neverConnected: true, n65iLike(), stored: "sent", nowMs: Self.NOW))
        XCTAssertFalse(ConnectionReport.due(neverConnected: true, n65iLike(), stored: ReportInvite.later(Self.NOW - 1000), nowMs: Self.NOW))
        XCTAssertTrue(ConnectionReport.due(neverConnected: true, n65iLike(), stored: ReportInvite.later(Self.NOW - ReportInvite.LATER_MS), nowMs: Self.NOW),
                      "Not now waits three days")
        XCTAssertFalse(ReportInvite.due("later:x", nowMs: Self.NOW), "an unreadable answer never nags")
    }

    /// The saved log has no scooter identity; the journal keeps each scooter's attempts apart.
    func testJournal() {
        let j = ConnectionReport.Journal()
        j.attempt("A"); for r in n65iLike() { j.record("A", r) }; j.line("A", "21:38:34  Bluetooth MTU 247")
        XCTAssertTrue(ConnectionReport.due(neverConnected: true, j.records("A"), stored: "", nowMs: Self.NOW)); XCTAssertEqual(j.activity("A").count, 1)
        XCTAssertTrue(j.records("B").isEmpty && j.activity("B").isEmpty)
        j.attempt("B")
        XCTAssertTrue(j.records("A").isEmpty && j.records("B").isEmpty, "another scooter's attempt starts a fresh journal")
        j.record("A", record(60_000, .CONNECT_TIMEOUT, -1, .AUTHENTICATING)); j.line("A", "21:39:00  Timed out")
        XCTAssertTrue(j.records("B").isEmpty && j.activity("B").isEmpty, "a late event for the previous scooter stays out")
        j.record("B", record(0, .CONNECT_TIMEOUT, -1, .AUTHENTICATING))
        XCTAssertFalse(ConnectionReport.due(neverConnected: true, j.records("B"), stored: "", nowMs: Self.NOW))
        j.attempt("B"); j.record("B", record(20_000, .AUTHENTICATION_FAILED, 3, .AUTHENTICATING))
        XCTAssertEqual(j.records("B").count, 2); XCTAssertTrue(ConnectionReport.due(neverConnected: true, j.records("B"), stored: "", nowMs: Self.NOW))
        for i in 0..<100 { j.record("B", record(Int64(i), .CONNECT_TIMEOUT, -1, .CONNECTING)) }
        XCTAssertEqual(j.records("B").count, ConnectionReport.MAX_EVENTS)
    }

    func testRedaction() {
        for line in ["21:38:34  Bluetooth MTU 247", "21:38:35  Send 0x74 (7 bytes)", "21:38:35  Receive 0x70 · status 0 · 10 bytes",
                     "21:38:52  Timed out", "21:38:52  Connection lost · retrying (147)", "21:38:52  Reconnect in 4s",
                     "21:38:35  Ignored a scooter reply that failed its checks", "21:38:35  Scooter replies use the header-free checksum",
                     "21:38:35  Owner identity rejected (3)", "21:38:35  Owner authenticated locally",
                     "21:38:52  Scooter may have restarted Bluetooth · reconnecting to confirm (8)", "21:38:52  Send failed · reconnecting to confirm",
                     "21:38:52  Bluetooth off · change not confirmed"] {
            XCTAssertTrue(ConnectionReport.safe(line), line)
        }
        for line in ["21:38:52  This is Ollie's UT5. Select it in My scooters, or scan for your new scooter.", "21:38:52  Guided test approved",
                     "21:38:52  Timed out for My Scooter", "Timed out", "21:38:52  Send 0x30 (17 bytes) 86001234", ""] {
            XCTAssertFalse(ConnectionReport.safe(line), line)
        }
        XCTAssertFalse(ConnectionReport.safe(nil))
    }

    func testReport() {
        let activity = ["21:38:34  Bluetooth MTU 247", "21:38:34  This is Ollie's UT5. Select it in My scooters, or scan for your new scooter.", "21:38:52  Timed out"]
        let json = ConnectionReport.json(appVersion: "1.5.1", iosVersion: "26.0", phone: "iPhone16,1", modelId: "22131", transport: "standard", mtu: 247,
                                         records: n65iLike(), activity: activity)
        XCTAssertTrue(json.contains("\"format\": \"volt-connection-report-v1\"") && json.contains("\"pid\": \"22131\"") && json.contains("\"ios_version\": \"26.0\""))
        XCTAssertTrue(json.contains("\"reason\": \"CONNECT_TIMEOUT\"") && json.contains("\"phase\": \"AUTHENTICATING\"") && json.contains("\"at_ms\": 54000"))
        XCTAssertFalse(json.contains(String(Self.NOW)) || json.contains("900000000"), "no wall-clock or boot times")
        XCTAssertTrue(json.contains("\"Bluetooth MTU 247\"") && json.contains("\"Timed out\"") && !json.contains("Ollie") && !json.contains("My scooters"))
        XCTAssertFalse(json.contains("21:38"))
        XCTAssertTrue(ConnectionReport.json(appVersion: "1.5.1", iosVersion: "26.0", phone: "x", modelId: "", transport: "unknown", mtu: 23, records: [], activity: [])
            .contains("\"pid\": \"unknown\""))
        XCTAssertEqual(ConnectionReport.subject("22131"), "Volt connection details · Model 22131")
        XCTAssertEqual(ConnectionReport.subject(""), "Volt connection details · model not identified")
        XCTAssertTrue(ConnectionReport.body(json).hasPrefix(ReportInvite.NAME_PROMPT + "\n\nVolt could not connect to this scooter."))
        XCTAssertTrue(ConnectionReport.body(json).hasSuffix(json))
    }

    func testIssueReportTexts() {
        XCTAssertEqual(IssueReport.subject("2.0.7"), "Volt issue report · Volt 2.0.7")
        let body = IssueReport.body(appVersion: "2.0.7", iosVersion: "26.0", phone: " iPhone16,1 ", scooterModel: "GT5 Max · 25462", simulated: true)
        XCTAssertEqual(body, "What happened, and what did you expect instead?\n\n\n\nVolt 2.0.7 · iOS 26.0 · iPhone16,1\nScooter: GT5 Max · 25462 (simulated)\n")
        XCTAssertEqual(IssueReport.body(appVersion: "2.0.7", iosVersion: "26.0", phone: "iPhone16,1", scooterModel: "", simulated: false),
                       "What happened, and what did you expect instead?\n\n\n\nVolt 2.0.7 · iOS 26.0 · iPhone16,1\n")
        XCTAssertEqual(IssueReport.chargeRecordingsSubject("2.0.7", ""), "Volt charge recordings · Volt 2.0.7")
        XCTAssertEqual(IssueReport.chargeRecordingsBody("2.0.7", ""), "Volt 2.0.7\n")
        XCTAssertEqual(IssueReport.chargeRecordingsBody("2.0.7", "UT5 MAX · 25382"), "Volt 2.0.7\nUT5 MAX · 25382\n")
        XCTAssertEqual(IssueReport.translationSubject(" "), "Volt translation error (unknown)")
        XCTAssertEqual(IssueReport.languageRequestBody(appVersion: "2.0.7", phoneLanguage: "de-DE"),
                       "Volt 2.0.7\nPhone language: de-DE\n\nWhich language would you like Volt in?\n\n\nCould you help check a translation into it?\n\n")
        XCTAssertEqual(ReportInvite.ADDRESS, "volt-reports@jjricks.com")
    }

    /// ConnectionReport.body(json, model, modelId): the owner's model first, the details, then their answer block.
    func testTheBodyWithTheOwnersModel() throws {
        let json = "{\"format\": \"volt-connection-report-v1\"}"
        let choice = try XCTUnwrap(ScooterModels.Choice.listed(ScooterModels.series[0].models[0]))
        let body = ConnectionReport.body(json, model: choice, modelId: "25462")
        XCTAssertTrue(body.hasPrefix("Scooter model, from the owner: " + choice.name + "\n\nVolt could not connect to this scooter."), body)
        XCTAssertTrue(body.contains(json + "\n\n" + OwnerNotes.HEADING + "\n"), body)
        XCTAssertTrue(body.hasSuffix(OwnerNotes.json("25462", choice, nil)))
        XCTAssertEqual(ConnectionReport.body(json, model: .unsure, modelId: "25462"), ConnectionReport.body(json),
                       "Not sure adds nothing: the prompt stays, no answer block")
    }
}
