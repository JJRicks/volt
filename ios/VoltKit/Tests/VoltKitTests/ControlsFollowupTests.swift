// Android 2.0.8's controls follow-up (#965's F02, F03 and F05) in VoltKit's shared rules: the Limited controls banner on an
// identity conflict (ModelRegistry.limitedBanner), an interrupted try retired by triedIgnoredTries reviewed as already
// restored (GuidedTest.review, ModelRegistry.retiredTry), and the charge limit sentinel's short form for narrow tiles
// (FeatureVariant.sentinelShort). Java's ModelRegistryTest, GuidedTestTest and QuickAccessActionsTest hold the same cases.
import XCTest
@testable import VoltKit

final class ControlsFollowupTests: XCTestCase {
    private static let T0: Int64 = 80_000
    private static let FW = DeviceDescriptor.Firmware(meter: "2.0.3.1", controller: nil, bms: nil, screen: nil, uwb: nil, observedMs: T0)

    private static func status(_ payload: [UInt8]) -> StatusFields {
        StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: [0] + payload, lengthPresent: true, flag: 0)), observedMs: T0)
    }
    /// Hill descent control (status byte 37, bit 2) Off or On on an otherwise empty status.
    private static func descent(_ on: Bool) -> StatusFields {
        var payload = [UInt8](repeating: 0, count: 44)
        payload[37] = on ? 4 : 0
        return status(payload)
    }
    private static func runtime() -> CapabilityResolver.Runtime {
        var rt = CapabilityResolver.Runtime()
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.bonded = true; rt.pinEnabledFresh = true; rt.nowMs = T0 + 1000
        return rt
    }

    func testTheLimitedBannerShowsForAnUnidentifiedModelOrAnIdentityConflict() {
        let conflict = DeviceDescriptor.of(serial: "Q2547ZZ9US7777777", advertisedPid: "25381", advertisedWallMs: 1)
        XCTAssertTrue(ModelRegistry.resolve(conflict).conflict)
        XCTAssertTrue(ModelRegistry.limitedBanner(conflict), "an identity conflict shows the banner with Identify")
        XCTAssertTrue(ModelRegistry.limitedBanner(.of(serial: "Q2401ZZ9US7777777", advertisedPid: "24431", advertisedWallMs: 1)),
                      "a listed advertised ID that conflicts with its serial")
        XCTAssertTrue(ModelRegistry.limitedBanner(.of(serial: "Q2547ZZ9US7777777", advertisedPid: nil)), "not identified yet")
        XCTAssertTrue(ModelRegistry.limitedBanner(.of(serial: "", advertisedPid: nil)), "no identity at all")
        let ut5Disagrees = DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: "25381", advertisedWallMs: 1)
        XCTAssertTrue(ModelRegistry.resolve(ut5Disagrees).conflict && ModelRegistry.resolve(ut5Disagrees).layer == .ut5Max)
        XCTAssertFalse(ModelRegistry.limitedBanner(ut5Disagrees), "a UT5 MAX an advertisement disagrees with keeps its controls")
        for pid in ["24431", "25292", "39991"] {
            XCTAssertFalse(ModelRegistry.limitedBanner(.of(serial: nil, advertisedPid: pid, advertisedWallMs: 1)), "identified: \(pid)")
        }
        XCTAssertFalse(ModelRegistry.limitedBanner(.of(serial: "Q2538ZZ9US7777777", advertisedPid: nil)), "the UT5 MAX")
        XCTAssertFalse(ModelRegistry.limitedBanner(nil))
    }

    func testAnInterruptedRetiredTryIsReviewedAsAlreadyRestored() throws {
        let xt5 = DeviceDescriptor.of(serial: "Q2529ZZ9US7777777", advertisedPid: "25292", advertisedWallMs: 1, firmware: Self.FW,
                                      firmwareThisSession: true)
        XCTAssertEqual(ModelRegistry.resolve(xt5).layer, .oemGroup)
        for key in ["speed_limit", "hill_descent_control", "hill_start_assist", "parking_assist"] {
            let ran = ModelRegistry.retiredTry(key, xt5)
            XCTAssertTrue(ran?.lab == true && ran?.feature == key, "the retired \(key) try keeps its Lab variant")
            XCTAssertNil(ModelRegistry.retiredTry(key, .of(serial: nil, advertisedPid: "24431", advertisedWallMs: 1)), "only the XT5 Max: \(key)")
        }
        XCTAssertNil(ModelRegistry.retiredTry("prompt_tone", xt5))
        let ran = try XCTUnwrap(ModelRegistry.retiredTry("hill_descent_control", xt5))
        let off = Self.descent(false), on = Self.descent(true)
        XCTAssertEqual(ran.read(off), 0); XCTAssertEqual(ran.read(on), 1)
        // As 2.0.7 journalled it: tried On from Off, interrupted after sending.
        var e = TestJournal.Entry()
        e.testId = "retired"; e.profileId = "profile-A"; e.feature = "hill_descent_control"; e.variantId = ran.id
        e.pidPrefix = xt5.family; e.pidSource = xt5.pidSource.rawValue.lowercased(); e.meterFw = "2.0.3.1"
        e.kind = TestJournal.experimental; e.layer = "oem_group"; e.baseline = 0; e.target = 1; e.phase = "OUTSTANDING"
        // What Session.reviewTest passes: the try rule's variant now, which isn't the try's.
        let now = CapabilityResolver.decideTry("hill_descent_control", xt5, off, Self.runtime()).variant
        XCTAssertNotEqual(now?.id, e.variantId)
        let back = GuidedTest.review(e, profileId: "profile-A", ready: true, descriptor: xt5, status: off, nowMs: Self.T0 + 1000,
                                     variant: now, firmwareConfirmed: false)
        XCTAssertEqual(back.state, .alreadyRestored, "back on Off: already restored, not rules changed")
        XCTAssertFalse(back.restorable)
        XCTAssertFalse(ChargeAutoRecordPolicy.testHolds(back.state), "it no longer holds Record charges automatically")
        let still = GuidedTest.review(e, profileId: "profile-A", ready: true, descriptor: xt5, status: on, nowMs: Self.T0 + 1000,
                                      variant: now, firmwareConfirmed: false)
        XCTAssertEqual(still.state, .restoreNeeded); XCTAssertFalse(still.restorable, "Volt never writes a retired try back")
        XCTAssertEqual(GuidedTest.review(e, profileId: "profile-A", ready: true, descriptor: xt5, status: off, nowMs: Self.T0 + 8000,
                                         variant: now, firmwareConfirmed: false).state, .waiting, "a stale reading waits")
        let newer = xt5.withFirmware(DeviceDescriptor.Firmware(meter: "2.0.4.0", controller: nil, bms: nil, screen: nil, uwb: nil,
                                                               observedMs: Self.T0), thisSession: true)
        XCTAssertEqual(GuidedTest.review(e, profileId: "profile-A", ready: true, descriptor: newer, status: off, nowMs: Self.T0 + 1000,
                                         variant: now, firmwareConfirmed: false).state, .firmwareChanged)
        var test = e; test.kind = TestJournal.test
        XCTAssertEqual(GuidedTest.review(test, profileId: "profile-A", ready: true, descriptor: xt5, status: off, nowMs: Self.T0 + 1000,
                                         variant: now, firmwareConfirmed: false).state, .modelChanged, "a guided test isn't a retired try")
    }

    func testTheChargeLimitSentinelHasAShortFormForNarrowTiles() {
        let limit = ModelRegistry.oemChargeLimit
        XCTAssertEqual(limit.label(0), "Default (80%)")
        XCTAssertEqual(limit.sentinelShort, "80%")
        XCTAssertEqual(limit.sentinelShort, limit.label(80), "the 80 choice's own label")
        XCTAssertEqual(limit.narrowed("charge_limit.test", [80, 90], ["80%", "90%"]).sentinelShort, "80%", "copies keep it")
        XCTAssertEqual(ModelRegistry.oemTcs.sentinelShort, "", "no sentinel, no short form")
    }
}
