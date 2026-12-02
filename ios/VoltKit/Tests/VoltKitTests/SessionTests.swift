import XCTest
@testable import VoltKit

/// The owner identity ProtocolTest uses (tests/ProtocolTest.java); no other key material appears in these tests.
let testOwner = "860012345678"

final class SessionTests: XCTestCase {
    final class Recorder: SessionDelegate {
        var states: [SessionState] = []
        var readings = 0
        func sessionStateChanged(_ session: Session) { states.append(session.state) }
        func sessionReadingsChanged(_ session: Session) { readings += 1 }
    }

    private func run(style: SimulatedScooter.ChallengeStyle = .aes, key: String = testOwner, expectedSerial: String? = nil,
                     advertisedPid: String? = "2538", configure: (SimulatedScooter) -> Void = { _ in },
                     ms: Int64 = 6_000) -> (Session, SimulatedScooter, Recorder, ManualScheduler) {
        let clock = ManualScheduler()
        let scooter = SimulatedScooter(owner: testOwner, style: style, scheduler: clock)
        configure(scooter)
        let session = Session(owner: OwnerIdentity(hex: key)!, expectedSerial: expectedSerial, advertisedPid: advertisedPid,
                              link: scooter, scheduler: clock)
        let recorder = Recorder()
        session.delegate = recorder
        scooter.session = session
        session.linkReady()
        clock.advance(ms)
        return (session, scooter, recorder, clock)
    }

    func testAesOwnerCheckOpensAReadOnlySession() {
        let (session, scooter, recorder, _) = run()
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(session.ownerCheckVariant, "aes_extended")
        XCTAssertEqual(session.serial, "N2538000US0000001")
        XCTAssertEqual(Array(recorder.states.prefix(3)), [.checkingOwner, .opening, .ready])
        // Owner check, challenge reply, the second owner check, then reads only.
        XCTAssertEqual(scooter.written.prefix(3).map(\.kind), [.ownerCheck, .challengeReply, .ownerCheck])
        for frame in scooter.written.dropFirst(3) {
            guard case .read(let command) = frame.kind else { return XCTFail("not a read: \(frame)") }
            XCTAssertEqual(frame.bytes, Wire.read(command))
        }
        XCTAssertEqual(session.telemetry.metric("battery_percent")?.value, "67 %")
        XCTAssertEqual(session.telemetry.metric("voltage_v")?.value, "52.345 V")
        XCTAssertEqual(session.telemetry.metric("current_a")?.value, "-1.234 A")
        XCTAssertEqual(session.telemetry.metric("lock_status")?.value, "Locked (1)")
        XCTAssertEqual(session.telemetry.metric("scooter_serial")?.value, "N2538000US0000001")
        XCTAssertGreaterThan(recorder.readings, 3)
    }

    func testUt5MaxBundleThenStatusPollEveryTwoSeconds() {
        let (_, scooter, _, _) = run(ms: 10_500)
        let reads = scooter.written.compactMap { frame -> ReadCommand? in
            if case .read(let c) = frame.kind { return c } else { return nil }
        }
        // Serial and status first, then Volt's UT5 MAX bundle (the duplicates already queued are skipped or sent again).
        XCTAssertEqual(Array(reads.prefix(2)), [.serial, .vehicle])
        XCTAssertTrue(Set(reads).isSuperset(of: ReadPolicy.legacyAfterAuth))
        XCTAssertGreaterThanOrEqual(reads.filter { $0 == .vehicle }.count, 5)
        XCTAssertFalse(reads.contains { $0.rawValue == 0x7a })
    }

    func testOwnerCheckVariantsUseCompatibilityReportsWords() {
        let (legacy, _, _, _) = run(style: .aesLegacy)
        XCTAssertEqual(legacy.state, .ready)
        XCTAssertEqual(legacy.ownerCheckVariant, "aes")
        XCTAssertEqual(Session.ownerCheckVariant(dataLength: 1, methodByte: 0), "challenge_free")
        XCTAssertEqual(Session.ownerCheckVariant(dataLength: 17, methodByte: 0), "aes")
        XCTAssertEqual(Session.ownerCheckVariant(dataLength: 18, methodByte: 0), "xor")
        XCTAssertEqual(Session.ownerCheckVariant(dataLength: 18, methodByte: 2), "aes_extended")
    }

    func testTheBundleIsAskedForAgainOnceReady() {
        // BleController.remember() → refresh(true): the bundle at the owner check, then again at ready. Slow replies,
        // so the first bundle has gone out before the serial and status arrive (a read still queued isn't doubled).
        let (session, scooter, _, _) = run(configure: { $0.replyDelayMs = 1_500 }, ms: 9_000)
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(scooter.written.filter { $0.kind == .read(.faults) }.count, 2)
        XCTAssertEqual(scooter.written.filter { $0.kind == .read(.history) }.count, 2)
    }

    func testPushesAloneDontKeepAStaleStatusAlive() {
        let (session, scooter, _, clock) = run()
        XCTAssertEqual(session.state, .ready)
        scooter.replies[.vehicle] = nil // status reads go unanswered from here
        for _ in 0..<16 {
            scooter.push(0x90, [0, 0, 3, 67, 0, 0, 0, 30, 2])
            clock.advance(1_000)
        }
        XCTAssertEqual(session.state, .failed(.signalLost))
    }

    func testXorAndChallengeFreeOwnerChecks() {
        let (xor, _, _, _) = run(style: .xor)
        XCTAssertEqual(xor.state, .ready)
        XCTAssertEqual(xor.ownerCheckVariant, "xor")
        let (free, scooter, _, _) = run(style: .none)
        XCTAssertEqual(free.state, .ready)
        XCTAssertEqual(free.ownerCheckVariant, "challenge_free")
        XCTAssertEqual(scooter.written.first?.kind, .ownerCheck)
        XCTAssertFalse(scooter.written.contains { $0.kind == .challengeReply })
    }

    func testWrongKeyIsRefusedAndTheLinkCloses() {
        let (session, scooter, _, _) = run(key: "000000000000")
        XCTAssertEqual(session.state, .failed(.ownerRejected(1)))
        XCTAssertTrue(scooter.closed)
        XCTAssertEqual(scooter.written.map(\.kind), [.ownerCheck])
        XCTAssertNil(session.telemetry.metric("battery_percent")?.value)
    }

    func testAnotherScooterThanTheSavedOneStops() {
        let (session, scooter, _, _) = run(expectedSerial: "N25380000US999999")
        XCTAssertEqual(session.state, .failed(.notExpectedScooter))
        XCTAssertTrue(scooter.closed)
        // Nothing from the wrong scooter reaches the readings.
        XCTAssertNil(session.telemetry.metric("battery_percent")?.value)
    }

    func testUnrecognisedSerialStops() {
        let (session, _, _, _) = run { $0.replies[.serial] = [0] + Array("1NOTASERIAL".utf8) }
        XCTAssertEqual(session.state, .failed(.unrecognisedScooter))
    }

    func testSerialIsTrimmedAsJavaTrimsIt() {
        // As BleController: only data bytes 1-17 count, NULs dropped, then String.trim(); later bytes are ignored.
        let (session, _, _, _) = run { $0.replies[.serial] = [0] + Array("N2538000US0000001".utf8) + [0, 0x0a, 0x41] }
        let (padded, _, _, _) = run { $0.replies[.serial] = [0, 0x20] + Array("N25380000US00000".utf8) + [0x01] }
        XCTAssertEqual(padded.state, .failed(.unrecognisedScooter)) // 16 characters left after the trim
        XCTAssertEqual(session.state, .ready)
        XCTAssertEqual(session.serial, "N2538000US0000001")
    }

    func testSilentScooterLosesTheSignal() {
        let (session, _, _, _) = run(configure: { $0.silent = true }, ms: 15_000)
        XCTAssertEqual(session.state, .failed(.signalLost))
    }

    func testNotificationsSplitAcrossChunksStillDecode() {
        let (session, _, _, _) = run(configure: { $0.chunkSize = 3 })
        XCTAssertEqual(session.state, .ready)
    }

    func testCloseStopsAllWrites() {
        let (session, scooter, _, clock) = run()
        let count = scooter.written.count
        session.close()
        clock.advance(10_000)
        XCTAssertEqual(scooter.written.count, count)
        XCTAssertEqual(session.state, .closed)
    }

    func testFailedWriteEndsTheSession() {
        final class Refusing: ScooterLink {
            weak var session: Session?
            func write(_ frame: OutboundFrame) { session?.linkWriteFinished(success: false) }
            func close() {}
        }
        let clock = ManualScheduler(), link = Refusing()
        let session = Session(owner: OwnerIdentity(hex: testOwner)!, link: link, scheduler: clock)
        link.session = session
        session.linkReady()
        XCTAssertEqual(session.state, .failed(.writeFailed))
    }

    func testUnidentifiedScooterUsesVoltsLegacyBundle() {
        let (session, scooter, _, _) = run(advertisedPid: nil)
        XCTAssertEqual(session.state, .ready)
        // The serial (2538) then identifies it as a UT5 MAX.
        XCTAssertEqual(ModelRegistry.resolve(session.identity).layer, .ut5Max)
        XCTAssertTrue(scooter.written.contains { $0.kind == .read(.faults) })
    }
}

final class IdentityAndGateTests: XCTestCase {
    func testOwnerKeyIsExactlyTwelveHexCharacters() {
        XCTAssertNotNil(OwnerIdentity(hex: testOwner))
        XCTAssertNotNil(OwnerIdentity(hex: testOwner + "\n"))
        XCTAssertNotNil(OwnerIdentity(hex: "86001234567A"))
        for bad in ["", "86001234567", "8600123456789", "86:00:12:34:56:78", "86-0012345678", "86001234567g", "0x8600123456"] {
            XCTAssertNil(OwnerIdentity(hex: bad), bad)
        }
    }

    func testOwnerKeyNeverPrints() {
        let owner = OwnerIdentity(hex: testOwner)!
        XCTAssertFalse("\(owner)".contains("8600"))
        XCTAssertFalse(String(reflecting: owner).contains("8600"))
        let frame = OutboundFrame.ownerCheck(owner, role: .owner)
        XCTAssertFalse("\(frame)".contains("8600"))
        XCTAssertFalse(String(reflecting: frame).contains("8600"))
        owner.wipe()
        XCTAssertEqual(owner.withBytes { $0 }, [0, 0, 0, 0, 0, 0])
    }

    func testUnknownModelGetsReadingsAndLockOnly() {
        // No identity, an unlisted ID, an OEM-listed ID and the UT5 MAX: lock is the only control phase 0 can name.
        for identity in [DeviceIdentity(serial: nil, advertisedPid: nil), DeviceIdentity(serial: nil, advertisedPid: "9999"),
                         DeviceIdentity(serial: nil, advertisedPid: "2547"), DeviceIdentity(serial: "N2538000US0000001", advertisedPid: nil)] {
            XCTAssertEqual(ControlGate.controls(for: identity), [.lock])
        }
        XCTAssertEqual(ControlGate.controls(for: DeviceIdentity(serial: nil, advertisedPid: "27681", transport: .exo)), [])
        XCTAssertEqual(ControlGate.controls(for: DeviceIdentity(serial: nil, advertisedPid: "27361")), [])
        XCTAssertEqual(ControlGate.controls(for: DeviceIdentity(serial: nil, advertisedPid: "2700")), [])
        XCTAssertEqual(Control.allCases, [.lock])
    }

    func testAesMatchesTheJdkVectors() throws {
        // ProtocolTest's independent AES-128-ECB outputs for plaintext 000102...0f under each of the five keys.
        let expected = ["1466752c7f159722b2410a6a94875538", "c8c0526bdd6b5d9d9214d15c89042f98",
                        "653dbf363ad1b7a5d22fc7bfecef6a9d", "a4ceaa30911ba7617bf543f43a5d4981",
                        "61d25f08fa6083a3413bda11d230bbd1"]
        let plaintext = Hex.bytes("000102030405060708090a0b0c0d0e0f")!
        for (index, want) in expected.enumerated() {
            XCTAssertEqual(Hex.string(try AES128.encryptECB(key: OwnerCheckKeys.key(index), blocks: plaintext)), want)
        }
        XCTAssertThrowsError(try AES128.encryptECB(key: OwnerCheckKeys.key(0), blocks: [1, 2, 3]))
    }

    func testJavaHalfUpFormatting() {
        XCTAssertEqual(JavaFormat.fixed(0.125, 2), "0.13")
        XCTAssertEqual(JavaFormat.fixed(1.005, 2), "1.01")
        XCTAssertEqual(JavaFormat.fixed(-0.0, 1), "0.0")
        XCTAssertEqual(JavaFormat.fixed(9.995, 2), "10.00")
        XCTAssertEqual(JavaFormat.fixed(1e-7, 3), "0.000")
    }
}

final class AdvertisementFilterTests: XCTestCase {
    // Fixture manufacturer data: marker, model ID little-endian, six address bytes (the parity kit's shape).
    let ut5Data: [UInt8] = [1, 0xea, 0x09, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66] // 2538, listed
    let unlisted: [UInt8] = [1, 0x0f, 0x27, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66] // 9999, not listed

    func testRenamedScooterWithAListedModelIdIsStillReported() {
        XCTAssertTrue(ScooterAdvertisement.isScooter(name: "Garage", advertisesService: false, manufacturerData: ut5Data))
        XCTAssertTrue(ScooterAdvertisement.isScooter(name: "", advertisesService: false, manufacturerData: ut5Data))
    }

    func testOtherDevicesStayOut() {
        XCTAssertFalse(ScooterAdvertisement.isScooter(name: "Headphones", advertisesService: false, manufacturerData: unlisted))
        XCTAssertFalse(ScooterAdvertisement.isScooter(name: "Garage", advertisesService: false, manufacturerData: Array(ut5Data.prefix(3))))
        XCTAssertFalse(ScooterAdvertisement.isScooter(name: "Watch", advertisesService: false, manufacturerData: nil))
    }

    func testNameOrServiceStillCount() {
        XCTAssertTrue(ScooterAdvertisement.isScooter(name: "NAVEE", advertisesService: false, manufacturerData: nil))
        XCTAssertTrue(ScooterAdvertisement.isScooter(name: "My navee", advertisesService: false, manufacturerData: unlisted))
        XCTAssertTrue(ScooterAdvertisement.isScooter(name: "", advertisesService: true, manufacturerData: nil))
    }
}
