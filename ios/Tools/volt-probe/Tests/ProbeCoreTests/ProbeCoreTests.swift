import Foundation
import XCTest
@testable import ProbeCore
@testable import VoltKit

/// The owner identity ProtocolTest uses (tests/ProtocolTest.java); no other key material appears in these tests.
private let testOwner = "860012345678"

private func parityFrames() throws -> [String: Any] {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Parity/frames-v1.json")
    return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
}

private func naive(_ cmd: Int, _ payload: [UInt8]) -> [UInt8] {
    Wire.encode(cmd: cmd, data: payload, lengthPresent: true, flag: 0)
}

final class AllowListTests: XCTestCase {
    func testOnlyReadsOwnerCheckAndChallengeReplyPass() {
        for cmd in 0...255 {
            let read = Wire.encode(cmd: cmd, data: [], lengthPresent: false, flag: 0)
            let isVoltRead = ReadCommand(rawValue: UInt8(cmd)) != nil
            XCTAssertEqual(ReadOnlyAllowList.permits(read), isVoltRead, String(format: "read 0x%02X", cmd))
            for payload: [UInt8] in [[0], [1], [0, 1], [1, 1, 0, 0, 0, 0], [UInt8](repeating: 0, count: 16)] {
                let write = naive(cmd, payload)
                let allowed = (cmd == 0x31 && payload.count == 16)
                XCTAssertEqual(ReadOnlyAllowList.permits(write), allowed, String(format: "write 0x%02X %@", cmd, Hex.string(payload)))
            }
        }
    }

    func testTheReadListIsVoltsReadBundle() {
        XCTAssertEqual(ReadOnlyAllowList.reads, Set(ReadPolicy.legacyAfterAuth.map(\.rawValue)))
        XCTAssertFalse(ReadOnlyAllowList.reads.contains(0x7a))
    }

    func testEverythingThatChangesTheScooterIsRefused() throws {
        XCTAssertFalse(ReadOnlyAllowList.permits(Wire.lock(true)))
        XCTAssertFalse(ReadOnlyAllowList.permits(Wire.lock(false)))
        XCTAssertFalse(ReadOnlyAllowList.permits(naive(0x50, [1]))) // release this scooter
        XCTAssertFalse(ReadOnlyAllowList.permits(Wire.encode(cmd: 0x7a, data: [], lengthPresent: false, flag: 0))) // PIN read
        XCTAssertFalse(ReadOnlyAllowList.permits(naive(0x63, [1, 1, 1, 2, 3, 4]))) // PIN set
        for cmd in [0x52, 0x53, 0x55, 0x56, 0x58, 0x6b, 0x6e, 0x6f, 0x81, 0x82] { // settings, speed, mode, clock
            XCTAssertFalse(ReadOnlyAllowList.permits(naive(cmd, [1, 0x94])))
        }
        // Every frame Volt's Java refuses (frames-v1.json "refused"), encoded as is.
        for item in try parityFrames()["refused"] as! [[String: Any]] {
            let bytes = naive(item["cmd"] as! Int, Hex.bytes(item["payload"] as! String)!)
            if item["cmd"] as! Int == 0x31 { XCTAssertFalse(ReadOnlyAllowList.permits(bytes)); continue }
            XCTAssertFalse(ReadOnlyAllowList.permits(bytes), Hex.string(bytes))
        }
        // An encrypted owner check, a bad key index or role, a damaged frame.
        let identity = Hex.bytes(testOwner)!
        XCTAssertFalse(ReadOnlyAllowList.permits(try Wire.auth(identity: identity, keyIndex: 1, role: 0, encrypted: true)))
        XCTAssertFalse(ReadOnlyAllowList.permits(naive(0x30, [5, 0] + identity + [0])))
        XCTAssertFalse(ReadOnlyAllowList.permits(naive(0x30, [1, 2] + identity + [0])))
        XCTAssertFalse(ReadOnlyAllowList.permits(naive(0x30, [1, 0] + identity + [1])))
        var damaged = Wire.read(.vehicle)
        damaged[4] ^= 1
        XCTAssertFalse(ReadOnlyAllowList.permits(damaged))
        XCTAssertFalse(ReadOnlyAllowList.permits([]))
    }

    func testJavasOwnerCheckAndChallengeRepliesPass() throws {
        let json = try parityFrames()
        for item in json["outbound"] as! [[String: Any]] where item["kind"] as! String == "auth" {
            let bytes = Hex.bytes(item["expect"] as! String)!
            XCTAssertEqual(ReadOnlyAllowList.permits(bytes), !(item["encrypted"] as! Bool))
        }
        for item in json["challenge"] as! [[String: Any]] {
            guard let expect = item["expect"] as? String else { continue }
            XCTAssertTrue(ReadOnlyAllowList.permits(Hex.bytes(expect)!))
        }
    }

    func testAProbeSessionWritesOnlyAllowedFrames() {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, scheduler: clock)
        let guarded = AllowListedLink(scooter)
        let session = Session(owner: KeyInput.parse(testOwner)!, advertisedPid: "2538", link: guarded, scheduler: clock)
        guarded.session = session
        scooter.session = session
        session.linkReady()
        clock.advance(12_000)
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(guarded.refused, 0)
        XCTAssertGreaterThan(scooter.written.count, 10)
        for frame in scooter.written { XCTAssertTrue(ReadOnlyAllowList.permits(frame.bytes), "\(frame)") }
        let report = ReadingsReport.lines(session.telemetry)
        XCTAssertTrue(report.contains("[Battery]"))
        XCTAssertTrue(report.contains("  Battery charge (%): 67 %"))
        XCTAssertFalse(report.joined().contains(testOwner))
    }
}

final class KeyAndOptionTests: XCTestCase {
    func testKeyInputIsVoltsStoredIdentity() {
        XCTAssertNotNil(KeyInput.parse(testOwner))
        XCTAssertNotNil(KeyInput.parse(testOwner + "\n"))
        XCTAssertNotNil(KeyInput.parse("  " + testOwner.uppercased() + "\r\n"))
        for bad in ["", "\n", "86001234567", "8600123456780", "86 00 12 34 56 78", "86:00:12:34:56:78", "86001234567z", "860012345678 extra"] {
            XCTAssertNil(KeyInput.parse(bad), "refused input")
        }
        XCTAssertFalse(KeyInput.refusal.contains(testOwner))
    }

    func testOptions() throws {
        XCTAssertEqual(try ProbeOptions.parse([]), ProbeOptions())
        let options = try ProbeOptions.parse(["--name", "My UT5 Max", "--seconds", "60", "--serial", "N25380000US000001", "--role", "shared"])
        XCTAssertEqual(options.name, "My UT5 Max")
        XCTAssertEqual(options.seconds, 60)
        XCTAssertEqual(options.serial, "N25380000US000001")
        XCTAssertEqual(options.role, .sharedUser)
        let id = UUID()
        XCTAssertEqual(try ProbeOptions.parse(["--peripheral", id.uuidString]).peripheral, id)
        XCTAssertThrowsError(try ProbeOptions.parse(["--seconds", "0"]))
        XCTAssertThrowsError(try ProbeOptions.parse(["--seconds", "601"]))
        XCTAssertThrowsError(try ProbeOptions.parse(["--name", "a", "--peripheral", id.uuidString]))
        XCTAssertThrowsError(try ProbeOptions.parse(["--serial", "short"]))
        XCTAssertThrowsError(try ProbeOptions.parse(["--name"]))
    }

    func testTheKeyIsNeverAnArgumentAndNeverEchoed() {
        for args in [[testOwner], ["--key", testOwner], ["--name", testOwner], ["86:00:12:34:56:78"], ["--key=" + testOwner]] {
            do {
                _ = try ProbeOptions.parse(args)
                XCTFail("accepted a key-like argument")
            } catch {
                XCTAssertFalse("\(error)".contains("8600"), "echoed: \(error)")
            }
        }
        XCTAssertFalse(ProbeOptions.usage.contains("8600"))
    }
}

final class PickerTests: XCTestCase {
    let seen = [Sighting(name: "NAVEE", rssi: -60), Sighting(name: "My Navee UT5 Max", rssi: -50), Sighting(name: "navee", rssi: -40)]

    func testNamedScooterNeedsNoQuestion() {
        XCTAssertEqual(ScooterPicker.pick(seen, name: "my navee ut5 max"), .named(index: 1))
        // Two scooters advertise "NAVEE" (any case): refused, never the stronger one silently.
        XCTAssertEqual(ScooterPicker.pick(seen, name: "NAVEE"), .ambiguous(count: 2))
        XCTAssertEqual(ScooterPicker.pick(Array(seen.prefix(2)), name: "NAVEE"), .named(index: 0))
        XCTAssertEqual(ScooterPicker.pick(seen, name: "Other"), ScooterPick.none)
    }

    func testStrongestScooterOnlyAfterConfirmation() {
        XCTAssertEqual(ScooterPicker.pick(seen, name: nil), .confirm(index: 2))
        XCTAssertEqual(ScooterPicker.pick([], name: nil), ScooterPick.none)
        XCTAssertTrue(ScooterPicker.confirmed("y\n"))
        XCTAssertTrue(ScooterPicker.confirmed("YES"))
        for answer in [nil, "", "n", "no", "yep", " "] { XCTAssertFalse(ScooterPicker.confirmed(answer)) }
    }

    func testStatesDescribeFailuresWithoutKeys() {
        XCTAssertTrue(ReadingsReport.describe(.failed(.ownerRejected(1))).contains("refused this owner key"))
        XCTAssertEqual(ReadingsReport.describe(.ready), "session open: reading")
    }
}

final class MacMatchTests: XCTestCase {
    // Fixture advertisements (the parity kit's manufacturer data shape): marker, model ID LE, six address bytes.
    let ut5 = AdvertisedIdentity.hardwareAddress(manufacturerData: [1, 0xea, 0x09, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66])
    let other = AdvertisedIdentity.hardwareAddress(manufacturerData: [1, 0x76, 0x63, 0xa1, 0xb2, 0xc3, 0xd4, 0xe5, 0xf6])

    func testAddressComesFromManufacturerData() {
        XCTAssertEqual(ut5, [0x11, 0x22, 0x33, 0x44, 0x55, 0x66])
        XCTAssertNil(AdvertisedIdentity.hardwareAddress(manufacturerData: [1, 0xea, 0x09, 0x11, 0x22, 0x33, 0x44, 0x55]))
        XCTAssertNil(AdvertisedIdentity.hardwareAddress(manufacturerData: [2, 0x76, 0x63]))
    }

    func testMacMatchesInEitherByteOrder() {
        XCTAssertTrue(MacAddress.matches(ut5, MacAddress.parse("11:22:33:44:55:66")!))
        XCTAssertTrue(MacAddress.matches(ut5, MacAddress.parse("66:55:44:33:22:11")!))
        XCTAssertTrue(MacAddress.matches(ut5, MacAddress.parse("66:55:44:33:22:11".lowercased())!))
        XCTAssertFalse(MacAddress.matches(ut5, MacAddress.parse("11:22:33:44:55:67")!))
        XCTAssertFalse(MacAddress.matches(nil, MacAddress.parse("11:22:33:44:55:66")!))
        for bad in ["", "11:22:33:44:55", "11-22-33-44-55-66", "112233445566", "11:22:33:44:55:6g", "1:22:33:44:55:66"] {
            XCTAssertNil(MacAddress.parse(bad), bad)
        }
    }

    func testMacPicksOnlyTheMatchingScooterWithoutAQuestion() {
        let seen = [Sighting(name: "NAVEE", rssi: -40, hardwareAddress: other),
                    Sighting(name: "NAVEE", rssi: -60, hardwareAddress: ut5),
                    Sighting(name: "NAVEE", rssi: -30, hardwareAddress: nil)]
        XCTAssertEqual(ScooterPicker.pick(seen, name: nil, mac: MacAddress.parse("66:55:44:33:22:11")), .named(index: 1))
        XCTAssertEqual(ScooterPicker.pick(seen, name: nil, mac: MacAddress.parse("00:00:00:00:00:01")), ScooterPick.none)
    }

    func testMacOption() throws {
        XCTAssertEqual(try ProbeOptions.parse(["--mac", "11:22:33:44:55:66"]).mac, [0x11, 0x22, 0x33, 0x44, 0x55, 0x66])
        XCTAssertThrowsError(try ProbeOptions.parse(["--mac", "112233445566"]))
        XCTAssertThrowsError(try ProbeOptions.parse(["--mac", "11:22:33:44:55:66", "--name", "NAVEE"]))
        XCTAssertThrowsError(try ProbeOptions.parse(["--mac", "11:22:33:44:55:66", "--peripheral", UUID().uuidString]))
        do { _ = try ProbeOptions.parse(["--mac", "11:22:33:44:55"]); XCTFail() } catch {
            XCTAssertFalse("\(error)".contains("11:22"))
        }
        XCTAssertTrue(ProbeOptions.usage.contains("--mac"))
    }
}

/// The iPhone's gated write path (VoltKit's ControlWriter) can build lock, unlock and setting frames. The probe's
/// read-only allow-list, unchanged, must refuse every one of them.
final class AllowListRefusesEveryMutationTests: XCTestCase {
    func testEveryBuildableWriteIsRefused() {
        var built = 0
        for opcode in WriteOpcode.allCases {
            var payloads: [[UInt8]] = []
            for a in 0..<256 { payloads.append([UInt8(a)]); for b in 0..<256 { payloads.append([UInt8(a), UInt8(b)]) } }
            for a in 0..<8 { for b in 0..<8 { for c in 0..<8 { payloads.append([UInt8(a), UInt8(b), UInt8(c)]) } } }
            for sel: UInt8 in [3, 6] { payloads.append([sel, 0x65, 0x53, 0xf1, 0x00]); payloads.append([sel, 0, 0, 0, 1]) }
            for p in payloads {
                guard let bytes = try? WireCommands.write(opcode.rawValue, p) else { continue }
                XCTAssertFalse(ReadOnlyAllowList.permits(bytes), Hex.string(bytes))
                built += 1
            }
        }
        XCTAssertGreaterThan(built, 300)
    }

    func testEveryAdmittedControlFrameIsRefused() {
        var rt = CapabilityResolver.Runtime()
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.nowMs = 12_000
        var data = [UInt8](repeating: 0, count: 46)
        data[2] = 3; data[6] = 30; data[8] = 1; data[17] = 1; data[20] = 3; data[26] = 25; data[32] = 80; data[35] = 1
        let status = StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: data, lengthPresent: true, flag: 0)), observedMs: 10_000)
        var admitted = 0
        for (serial, pid) in [("N2538000US1234567", "2538"), ("N2585000US1234567", "25851"), ("N2547000ES1234567", "2547"),
                              ("N2504000US1234567", "2504"), ("N2416000US1234567", "2416"), ("N2620000RU1234567", "2620"),
                              ("N2418000ES1234567", "24182"), ("N2782000US1234567", "2782")] {
            let d = DeviceDescriptor.of(serial: serial, advertisedPid: pid, advertisedWallMs: 1)
            for f in ScooterCommands.catalog() + ScooterCommands.oemOnly() {
                for value in -1...100 {
                    guard case .admitted(let frame) = ControlWriter.admit(f.key, value, descriptor: d, status: status, runtime: rt) else { continue }
                    XCTAssertFalse(ReadOnlyAllowList.permits(frame.bytes), "\(f.key)=\(value) \(Hex.string(frame.bytes))")
                    XCTAssertFalse(ReadOnlyAllowList.permits(OutboundFrame.change(frame).bytes))
                    admitted += 1
                }
            }
        }
        XCTAssertGreaterThan(admitted, 100)
    }
}

final class DispatchSchedulerClockTests: XCTestCase {
    /// The probe's scheduler ages evidence on the clock that counts sleep, and times silence on the awake clock (#691 F02).
    func testClocks() {
        let scheduler = DispatchScheduler()
        let now = scheduler.nowMs, continuous = SessionClock.continuousMs()
        XCTAssertTrue(continuous >= now && continuous - now <= 5_000)
        let awake = scheduler.awakeMs, awakeAfter = SessionClock.awakeMs()
        XCTAssertTrue(awakeAfter >= awake && awakeAfter - awake <= 5_000)
    }
}
