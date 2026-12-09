// The iPhone screen halves of Android 2.0.8's controls follow-up (#979) in VoltKit: the Limited controls banner and its
// Identify on an identity conflict (IdentifyModel.limited = ModelRegistry.limitedBanner, with Identify always beside it),
// and the charge limit's labelled sentinel on Quick access tiles (QuickAccessActions.sentinelShort, sentinelRefused,
// refusedNote). Java's QuickAccessActionsTest.sentinelForms and ModelRegistryTest hold the same cases. Also #988's try
// sheet: energy recovery Off's "why" line is the standard caveat, never an empty line.
import XCTest
@testable import VoltKit

final class ControlsFollowupScreenTests: XCTestCase {
    private static let T0: Int64 = 80_000

    /// CapabilityResolverTest.full(): a whole 0x70 status, the charge limit (byte 31) at 90.
    private static func full() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 44)
        d[1] = 3; d[2] = 0; d[3] = 1; d[4] = 1; d[5] = 60; d[6] = 2; d[7] = 1; d[8] = 1; d[10] = 0x81; d[11] = 1; d[12] = 0; d[13] = 0
        d[15] = 1; d[16] = 0x01; d[17] = 0x82; d[18] = 0x10; d[19] = 3; d[20] = 0x99; d[21] = 2; d[25] = 40; d[26] = 0; d[27] = 0x01
        d[28] = 0x02; d[29] = 0x03; d[30] = 0x04; d[31] = 90; d[32] = 0; d[33] = 1; d[34] = 2; d[37] = 5; d[38] = 0; d[39] = 0
        d[42] = 0x8f
        return d
    }
    private static func status(limit: UInt8) -> StatusFields {
        var payload = full()
        payload[31] = limit
        return StatusFields.of(try! Wire.parse(Wire.encode(cmd: 0x70, data: [0] + payload, lengthPresent: true, flag: 0)), observedMs: T0)
    }
    /// CapabilityResolverTest.parked().
    private static func parked() -> CapabilityResolver.Runtime {
        var rt = CapabilityResolver.Runtime()
        rt.ready = true; rt.stationary = true; rt.motionSeen = true; rt.owner = true; rt.bonded = true; rt.pinEnabledFresh = true
        rt.nowMs = T0 + 1000
        return rt
    }
    private static let groupS = DeviceDescriptor.of(serial: nil, advertisedPid: "24431", advertisedWallMs: 1)

    // MARK: #979 (a): the banner and Identify on an identity conflict

    func testTheBannerShowsOnAnIdentityConflictToo() {
        let conflict = DeviceDescriptor.of(serial: "Q2547ZZ9US7777777", advertisedPid: "25381", advertisedWallMs: 1)
        XCTAssertTrue(ModelRegistry.resolve(conflict).conflict)
        XCTAssertTrue(IdentifyModel.limited(conflict, ready: true), "an identity conflict: the banner, with Identify")
        XCTAssertFalse(IdentifyModel.limited(conflict, ready: false), "not ready: no banner")
        XCTAssertFalse(IdentifyModel.offered(conflict), "the Compatibility page's Identify stays modelUnidentified's")
        let listed = DeviceDescriptor.of(serial: "Q2401ZZ9US7777777", advertisedPid: "24431", advertisedWallMs: 1)
        XCTAssertTrue(IdentifyModel.limited(listed, ready: true), "a listed advertised ID that conflicts with its serial")
        XCTAssertTrue(IdentifyModel.limited(.of(serial: "Q2547ZZ9US7777777", advertisedPid: nil), ready: true), "not identified yet")
        let ut5Disagrees = DeviceDescriptor.of(serial: "Q2538ZZ9US7777777", advertisedPid: "25471", advertisedWallMs: 1)
        XCTAssertFalse(IdentifyModel.limited(ut5Disagrees, ready: true), "a UT5 MAX an advertisement disagrees with keeps its controls")
        for pid in ["24431", "25292", "39991"] {
            XCTAssertFalse(IdentifyModel.limited(.of(serial: nil, advertisedPid: pid, advertisedWallMs: 1), ready: true), "identified: \(pid)")
        }
        XCTAssertFalse(IdentifyModel.limited(nil, ready: true))
        // The banner is BleController.limitedBanner exactly, for every case Java's ModelRegistryTest holds.
        for d in [conflict, listed, ut5Disagrees, Self.groupS, .of(serial: "", advertisedPid: nil)] {
            XCTAssertEqual(IdentifyModel.limited(d, ready: true), ModelRegistry.limitedBanner(d), "\(d)")
        }
    }

    // MARK: #979 (b): the charge limit's labelled sentinel on Quick access tiles

    func testTheSentinelsShortFormIsEightyPercent() throws {
        let offline = CapabilityResolver.decide("charge_limit", Self.groupS, nil, nil)
        let variant = try XCTUnwrap(offline.variant)
        XCTAssertEqual(variant.sentinel, 0)
        let short = try XCTUnwrap(QuickAccessActions.sentinelShort(variant, 0))
        XCTAssertEqual(short, "80%")
        XCTAssertEqual(short, offline.label(80), "the short form reads as the 80% choice does")
        XCTAssertNotEqual(short, offline.label(0))
        XCTAssertTrue(offline.label(0).contains(short), "shorter and part of the full label, never a cut one")
        for v in [80, 85, 90, 95, 100, 1, 87, 255] { XCTAssertNil(QuickAccessActions.sentinelShort(variant, v), "only the sentinel: \(v)") }
        XCTAssertNil(QuickAccessActions.sentinelShort(nil, 0), "no variant, no short form")
        let speed = CapabilityResolver.decide("maximum_speed", Self.groupS, nil, nil)
        XCTAssertNil(QuickAccessActions.sentinelShort(speed.variant, 0), "a variant without a sentinel has no short form")
    }

    func testTheUnsetLimitFreshlyReadIsRefusedInTheRowsWords() {
        let refused = CapabilityResolver.decide("charge_limit", Self.groupS, Self.status(limit: 0), Self.parked())
        XCTAssertEqual(refused.reason, .valueUnknown)
        XCTAssertTrue(QuickAccessActions.sentinelRefused(refused, 0), "the unset 0, freshly read, is refused")
        XCTAssertEqual(refused.rowRefusal, refused.reasonText, "the Controls row says it")
        XCTAssertEqual(refused.reasonText, "Unknown value · can't change safely")
        XCTAssertEqual(QuickAccessActions.refusedNote(refused), "unknown value · can't change safely", "lower-cased in English, as Android's row")
        let usable = CapabilityResolver.decide("charge_limit", Self.groupS, Self.status(limit: 90), Self.parked())
        XCTAssertTrue(usable.available)
        XCTAssertFalse(QuickAccessActions.sentinelRefused(usable, 90), "an offered limit isn't refused")
        let odd = CapabilityResolver.decide("charge_limit", Self.groupS, Self.status(limit: 87), Self.parked())
        XCTAssertEqual(odd.reason, .valueUnknown)
        XCTAssertFalse(QuickAccessActions.sentinelRefused(odd, 87), "an unlabelled 87 is unreadable, not a refused sentinel")
        let offline = CapabilityResolver.decide("charge_limit", Self.groupS, nil, nil)
        XCTAssertFalse(QuickAccessActions.sentinelRefused(offline, 0), "not connected: last seen, not refused")
        XCTAssertFalse(QuickAccessActions.sentinelRefused(nil, 0))
        var stale = Self.parked(); stale.nowMs = Self.T0 + CapabilityResolver.statusMaxAgeMs + 1
        XCTAssertFalse(QuickAccessActions.sentinelRefused(CapabilityResolver.decide("charge_limit", Self.groupS, Self.status(limit: 0), stale), 0),
                       "a stale status is last seen, not refused")
    }

    func testTheRefusedNoteKeepsItsCaseOutsideEnglish() {
        let refused = CapabilityResolver.decide("charge_limit", Self.groupS, Self.status(limit: 0), Self.parked())
        TextCatalog.withLanguage("de") {
            XCTAssertEqual(QuickAccessActions.refusedNote(refused), refused.reasonText, "only English lower-cases (Fmt.legacy)")
            XCTAssertNotEqual(refused.reasonText, "Unknown value · can't change safely")
        }
    }

    /// P4 (port I's follow-up): the Controls row's spoken note and chip are lower-cased in English, as Android's row
    /// (MainActivity.rowStateNote's lowerInEnglish), and keep their case in other languages.
    func testTheRowsSpokenNoteIsLowerCasedInEnglishOnly() {
        let refused = CapabilityResolver.decide("charge_limit", Self.groupS, Self.status(limit: 0), Self.parked())
        let words = refused.reasonText
        XCTAssertNotEqual(words, words.lowercased(), "a note with capitals: \(words)")
        XCTAssertEqual(ControlsText.rowStateNote(words), ControlsText.stateNote(words.lowercased(with: SearchFold.root)))
        TextCatalog.withLanguage("de") {
            let german = refused.reasonText
            XCTAssertEqual(ControlsText.rowStateNote(german), ControlsText.stateNote(german), "only English lower-cases (Fmt.legacy)")
        }
    }

    // MARK: #988: the try sheet's "why" line

    /// Android's labWhy (version 22) gives energy recovery Off beside a Low–High settings row the standard caveat
    /// (more_lab_why_none), never "offered on N other models"; the sheet draws it as every try's, so there is no empty line.
    func testEnergyRecoveryOffsWhyIsTheStandardCaveat() {
        let d = CompatibilityReportTests.fixture
        XCTAssertTrue(ModelRegistry.energyOffBesideOrdinary(d))
        let why = ExperimentalPage.whyWords("energy_recovery", d)
        XCTAssertFalse(why.isEmpty)
        XCTAssertEqual(why, TextCatalog.string("more_lab_why_none"))
    }
}
