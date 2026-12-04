// Replays the report diagnostics' golden cases (ios/Parity/diagnostics-v1.json, from tests/ParityExportDiagnostics.java):
// the same synthetic sources through the iPhone's DiagnosticsBundle give Android's file byte for byte, the same refusals
// for names, identities and private shapes, the same two log files, and ConnectionReport's same events and activity.
import Foundation
import XCTest
@testable import VoltKit

final class DiagnosticsParityTests: XCTestCase {
    static let WALL: Int64 = 1_792_026_000_000
    static let SERIAL = "N2546ZZ9US1234567", MAC = "C0:FF:EE:12:34:56", OWNER_KEY = "a1b2c3d4e5f60718293a4b5c6d7e8f90",
               PROFILE_ID = "0b9c1e7e-1d2f-4c3a-9f00-123456789abc", NAME = "Synthetic Blue Rocket"
    static var ids: [String] { [SERIAL, MAC, MAC.replacingOccurrences(of: ":", with: ""), OWNER_KEY, PROFILE_ID] }

    private func json() throws -> [String: Any] { try Parity.load("diagnostics-v1.json") }

    static func connections() -> [ConnectionEventLog.Record] {
        let up: Int64 = 5 * 86_400_000
        func r(_ wall: Int64, _ elapsed: Int64, _ reason: ConnectionEventLog.Reason, _ code: Int, _ visible: Bool, _ recording: Bool,
               _ phase: ConnectionEventLog.Phase, _ status: Int64, _ frame: Int64) -> ConnectionEventLog.Record {
            ConnectionEventLog.Record(wallMs: wall, elapsedMs: elapsed, reason: reason, statusCode: code, visible: visible, recording: recording,
                                      phase: phase, statusAgeMs: status, frameAgeMs: frame)!
        }
        return [r(WALL, up + 10_000, .CONNECT_ATTEMPT, -1, true, false, .CONNECTING, -1, -1),
                r(WALL + 2_100, up + 12_100, .AUTHENTICATED_READY, -1, true, false, .READY, 40, 15),
                r(WALL + 3_605_000, up + 15_000, .NATIVE_DISCONNECT, 8, false, true, .READY, 1000, 500),
                r(WALL + 3_700_000, 4_000, .ADAPTER_OFF, -1, false, false, .WAITING, -1, -1),
                r(WALL + 3_760_000, 64_000, .KEEP_ON_RAISED, -1, true, false, .READY, 12, -1)]
    }

    static func commands() -> [CommandLog.Record] {
        [.session(CommandLog.Session(wallMs: WALL, appVersion: "2.0.7", modelId: "25462", layer: .oemGroup, meter: "2.0.3.1", controller: "1.4", simulated: false)!),
         .command(CommandLog.Command(wallMs: WALL + 1, kind: .SET, origin: .user, key: "headlight", value: 1, outcome: .READBACK_SAME, code: -1, reason: nil, read: 1, elapsedMs: 640)!),
         .command(CommandLog.Command(wallMs: WALL + 2, kind: .SET, origin: .user, key: "headlight", value: 0, outcome: .REJECTED, code: 3, reason: nil, read: nil, elapsedMs: 120)!),
         .command(CommandLog.Command(wallMs: WALL + 3, kind: .SET, origin: .user, key: "pin", value: nil, outcome: .REFUSED, code: -1, reason: .ownerOnly, read: nil, elapsedMs: -1)!),
         .command(CommandLog.Command(wallMs: WALL + 4, kind: .SET, origin: .user, key: "charge_start", value: nil, outcome: .ACK, code: -1, reason: nil, read: nil,
                                     elapsedMs: 300, time: 1_792_000_000, offset: -25200)!),
         .command(CommandLog.Command(wallMs: WALL + 5, kind: .SET, origin: .user, key: "clock_sync", value: nil, outcome: .UNCONFIRMED, code: -1, reason: nil, read: nil,
                                     elapsedMs: 2000, time: 1_792_000_100, offset: -25200)!),
         .command(CommandLog.Command(wallMs: WALL + 6, kind: .READ, origin: nil, key: "maximum_speed", value: nil, outcome: .UNEXPECTED_VALUE, code: -1, reason: nil, read: 0, elapsedMs: -1)!),
         .session(CommandLog.Session(wallMs: WALL + 7, appVersion: "unknown", modelId: "", layer: .shared, meter: "", controller: "", simulated: true)!)]
    }

    static func settings() -> [String: Any] {
        ["background_connection": true, "poll_interval_ms": Int64(2000), "units": "imperial", "text_scale": Float(1.15), "theme": "dark",
         "map_storage_limit_mb": 1000, "time_format": "12:30", "app_language": NAME, "report_diagnostics": false, "riding_brightness": Double.nan,
         "map_tile_url": "https://tiles.example/x", "charge_alerts_" + PROFILE_ID: "charge=1;at=80", "range_source_" + PROFILE_ID: "SCOOTER",
         "home_reading_1_v1_" + PROFILE_ID: SERIAL]
    }

    static func tally() -> DiagnosticsTally {
        let t = DiagnosticsTally()
        var time: Int64 = 1
        for (mode, speed) in [(1.0, 20.0), (1.0, 31.26), (2.0, 12.0)] {
            t.note("driving_mode", mode, cmd: DiagnosticsTally.MODE_REPORT, time: time); time += 1
            t.note("speed_kmh", speed, cmd: DiagnosticsTally.MODE_REPORT, time: time); time += 1
        }
        t.note("driving_mode", 7, cmd: 0x91, time: time); time += 1
        t.note("current_sign_state", 254, cmd: 0x90, time: time); t.note("current_a", 3, cmd: 0x90, time: time); t.note("current_a", 3, cmd: 0x90, time: time); time += 1
        t.note("current_sign_state", 0, cmd: 0x90, time: time)
        return t
    }

    func metrics(_ j: [String: Any]) -> [Metric] {
        (j["readings"] as! [[String: Any]]).map {
            Metric(group: $0["group"] as! String, key: $0["key"] as! String, label: $0["label"] as! String, value: $0["value"] as? String,
                   numericValue: nil, sourceCmd: $0["source"] as! Int, updatedMs: Int64($0["updated"] as! Int))
        }
    }

    func bundle(_ j: [String: Any]) -> DiagnosticsBundle {
        let b = DiagnosticsBundle(appVersion: "2.0.7", createdWallMs: Self.WALL, simulated: false)
        b.connections(Self.connections(), loaded: true, healthy: true).commands(Self.commands(), loaded: true, healthy: false)
        b.readings(metrics(j), nowElapsedMs: 5_000)
        b.settings(Self.settings(), profileId: Self.PROFILE_ID)
        var s = DiagnosticsBundle.ScooterSetup()
        s.saved = 2; s.selected = true; s.keyRoute = "typed"; s.role = 0; s.keySaved = true; s.addressSaved = true; s.serialSaved = true; s.advertisedPid = "25462"
        b.scooterSetup(s)
        b.storage(freeBytes: 3 * 1024 * 1024 * 1024, rideStoreOpen: true, rideWriteFailed: false, chargeStoreOpen: nil)
        b.crash(CrashRecord.decode(j["crash_text"] as? String))
        b.clockChanges(Self.connections())
        b.tally(Self.tally(), simulated: false)
        return b
    }

    func testTheFileIsAndroidsByteForByte() throws {
        let j = try json()
        let expected = try XCTUnwrap(j["bundle"] as? String)
        let file = try XCTUnwrap(bundle(j).json(identities: Self.ids, names: [Self.NAME, "Scooter"]))
        if file != expected {
            let a = file.split(separator: "\n", omittingEmptySubsequences: false), b = expected.split(separator: "\n", omittingEmptySubsequences: false)
            let i = Array(zip(a, b)).firstIndex { $0.0 != $0.1 } ?? min(a.count, b.count)
            XCTFail("first difference at line \(i + 1): iPhone \(i < a.count ? String(a[i]) : "-") / Android \(i < b.count ? String(b[i]) : "-")")
        }
        // Nothing private made it in: no serial, address, key, profile id, name or place.
        for secret in Self.ids + [Self.NAME, "tiles.example"] { XCTAssertFalse(file.contains(secret), secret) }
    }

    func testNamesAreRefusedAsAndroidRefusesThem() throws {
        let j = try json()
        for c in j["names"] as! [[String: Any]] {
            let name = c["name"] as! String
            XCTAssertEqual(bundle(j).json(identities: Self.ids, names: [name]) != nil, c["file"] as! Bool, name)
        }
    }

    func testPrivateShapesAndIdentitiesWithholdTheFile() throws {
        for c in try json()["withheld"] as! [[String: Any]] {
            let value = c["value"] as! String
            let metric = Metric(group: "Ride", key: "warning_code", label: "Warning", value: value, numericValue: nil, sourceCmd: -1, updatedMs: 10)
            let file = DiagnosticsBundle(appVersion: "2.0.7", createdWallMs: Self.WALL, simulated: false).readings([metric], nowElapsedMs: 20)
                .json(identities: [String(Self.SERIAL.prefix(6))])
            XCTAssertEqual(file != nil, c["file"] as! Bool, value)
        }
    }

    func testTheLogFilesAreAndroidsByteForByte() throws {
        let j = try json()
        XCTAssertEqual(try ConnectionEventLog.encode(Self.connections()).map { String(format: "%02x", $0) }.joined(), (j["connection_file"] as! String).lowercased())
        XCTAssertEqual(try CommandLog.encode(Self.commands(), CommandLog.MAX_FILE_BYTES).map { String(format: "%02x", $0) }.joined(),
                       (j["command_file"] as! String).lowercased())
        // And Android's files read back as the same records.
        let bytes = { (hex: String) -> [UInt8] in stride(from: 0, to: hex.count, by: 2).map { UInt8(hex.dropFirst($0).prefix(2), radix: 16)! } }
        XCTAssertEqual(try ConnectionEventLog.decode(bytes(j["connection_file"] as! String)), Self.connections())
        XCTAssertEqual(try CommandLog.decode(bytes(j["command_file"] as! String), CommandLog.MAX_RECORDS, CommandLog.MAX_FILE_BYTES), Self.commands())
    }

    func testTheConnectionReportSharesAndroidsEventsAndActivity() throws {
        let j = try json()
        let activity = j["activity"] as! [String]
        let report = ConnectionReport.json(appVersion: "2.0.7", iosVersion: "26.0", phone: "iPhone16,1", modelId: "25462", transport: "ble", mtu: 185,
                                           records: Self.connections(), activity: activity)
        // The phone block is the iPhone's own (iOS version for Android's API level); from the scooter on, Android's.
        let android = j["connection_report"] as! String
        func fromScooter(_ s: String) -> Substring { s[s.range(of: "  \"scooter\"")!.lowerBound...] }
        XCTAssertEqual(fromScooter(report), fromScooter(android))
        XCTAssertTrue(report.contains("\"ios_version\": \"26.0\""))
        XCTAssertFalse(report.contains(Self.NAME))
        XCTAssertEqual(ConnectionReport.failedAttempts(Self.connections()), j["connection_failed_attempts"] as! Int)
    }
}
