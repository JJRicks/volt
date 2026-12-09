import Foundation
import XCTest
@testable import VoltKit

/// Ported from tests/l10n/NarrowLabelLadderTest.java (statusRungs), tests/l10n/DashboardFollowupsTest.java (statusLine
/// and statusSpoken), tests/LockThumbInkTest.java and tests/TopAreaTest.java (the parked photo), with a case for each of
/// QuickAccessGrid's charge blocked reasons and the round glyph.
final class HomeStatusLineTests: XCTestCase {
    func testRungsAsNarrowLabelLadderTest() {
        let seen = "14:05", mode = "Sport"
        XCTAssertEqual(HomeStatusLine.rungs(ready: true, mode: mode, lastSeen: nil), ["Connected · Sport", "Connected"])
        XCTAssertEqual(HomeStatusLine.rungs(ready: true, mode: nil, lastSeen: nil), ["Connected"])
        XCTAssertEqual(HomeStatusLine.rungs(ready: false, mode: nil, lastSeen: seen),
                       ["Disconnected · last seen 14:05", "Disconnected · 14:05", "Disconnected", "Disconnected"])
        XCTAssertEqual(HomeStatusLine.rungs(ready: false, mode: nil, lastSeen: nil), ["Disconnected", "Disconnected"])
        for ready in [true, false] {
            for m in [nil, mode] {
                for s in [nil, seen] {
                    XCTAssertEqual(HomeStatusLine.rungs(ready: ready, mode: m, lastSeen: s).first,
                                   HomeStatusLine.line(ready: ready, mode: m, lastSeen: s), "the ladder starts with the line itself")
                }
            }
        }
    }

    func testLineAndSpoken() {
        // Connected: the mode only when ready; the last-seen time only when not.
        XCTAssertEqual(HomeStatusLine.line(ready: true, mode: "Sport", lastSeen: "14:05"), "Connected · Sport")
        XCTAssertEqual(HomeStatusLine.line(ready: false, mode: "Sport", lastSeen: nil), "Disconnected")
        XCTAssertEqual(HomeStatusLine.spoken(ready: true, connecting: false, mode: "Sport", lastSeen: nil), "Connected, Sport mode. Connection details")
        XCTAssertEqual(HomeStatusLine.spoken(ready: true, connecting: false, mode: nil, lastSeen: nil), "Connected. Connection details")
        XCTAssertEqual(HomeStatusLine.spoken(ready: false, connecting: true, mode: nil, lastSeen: "x"), "Connecting. Connection details")
        XCTAssertEqual(HomeStatusLine.spoken(ready: false, connecting: false, mode: nil, lastSeen: "Dec 2, 14:05"),
                       "Disconnected, last seen Dec 2, 14:05. Connection details")
        XCTAssertEqual(HomeStatusLine.spoken(ready: false, connecting: false, mode: nil, lastSeen: nil), "Disconnected. Connection details")
        XCTAssertEqual(HomeStatusLine.connecting, "Connecting…")
        XCTAssertEqual(HomeStatusLine.scooterOffRungs, ["Scooter off · Turn the scooter on to use it", "Scooter off"])
        XCTAssertEqual(HomeStatusLine.scooterOffSpoken, "Scooter off. Turn the scooter on to use it. Connection details")
        // The owner check's words never reach the line.
        for line in [HomeStatusLine.line(ready: true, mode: nil, lastSeen: nil), HomeStatusLine.line(ready: true, mode: "Sport", lastSeen: nil)] {
            XCTAssertFalse(line.contains("Owner"), line)
        }
    }

    func testModeWord() {
        // DashboardScreen.updateStatus: capitals only, as the scooter shows its mode, become a word; anything else none.
        XCTAssertEqual(HomeStatusLine.modeWord("SPORT"), "Sport")
        XCTAssertEqual(HomeStatusLine.modeWord("ECO"), "Eco")
        XCTAssertEqual(HomeStatusLine.modeWord("D"), "D")
        XCTAssertNil(HomeStatusLine.modeWord("D+"))
        XCTAssertNil(HomeStatusLine.modeWord("Mode 3"))
        XCTAssertNil(HomeStatusLine.modeWord("3"))
        XCTAssertNil(HomeStatusLine.modeWord(""))
        XCTAssertNil(HomeStatusLine.modeWord(nil))
    }

    func testFirstFittingRung() {
        let width: (String) -> Float = { Float($0.count) }
        let rungs = HomeStatusLine.rungs(ready: true, mode: "Sport", lastSeen: nil)
        XCTAssertEqual(HomeStatusLine.first(rungs, room: 40, width: width), "Connected · Sport")
        XCTAssertEqual(HomeStatusLine.first(rungs, room: 12, width: width), "Connected", "the mode drops first")
        XCTAssertEqual(HomeStatusLine.first(rungs, room: 3, width: width), "Connected", "none fits: the last rung")
    }
}

final class HomeChargeQuickTests: XCTestCase {
    /// #735 F02/F03: QuickAccessGrid's alpha (65% unless featureLive) and state words for the four charge actions.
    func testDimmingAndStateWordsAsQuickAccessGrid() {
        let clock: (Int64) -> String = { "T\($0)" }, minute: (Int) -> String = { "M\($0)" }
        let plain = HomeChargeQuick.Plan(doneByMinuteOfDay: 450)
        XCTAssertFalse(HomeChargeQuick.dimmed(.doneTime, plan: plain, live: false, measuring: false), "Charge done time works offline")
        XCTAssertTrue(HomeChargeQuick.dimmed(.manual, plan: plain, live: false, measuring: false), "Charge on/off needs the link")
        XCTAssertFalse(HomeChargeQuick.dimmed(.manual, plan: plain, live: true, measuring: false))
        XCTAssertTrue(HomeChargeQuick.dimmed(.doneTime, plan: nil, live: true, measuring: false), "no schedule")
        XCTAssertTrue(HomeChargeQuick.dimmed(.doneTime, plan: HomeChargeQuick.Plan(timeBlockedReason: "x"), live: true, measuring: false))
        XCTAssertEqual(HomeChargeQuick.stateWords(.doneTime, plan: plain, measuring: false, clock: clock, minuteClock: minute), "M450")
        XCTAssertEqual(HomeChargeQuick.stateWords(.manual, plan: plain, measuring: false, clock: clock, minuteClock: minute), "Off")
        XCTAssertEqual(HomeChargeQuick.stateWords(.manual, plan: HomeChargeQuick.Plan(manualEnabled: true), measuring: false, clock: clock, minuteClock: minute), "On")
        XCTAssertEqual(HomeChargeQuick.stateWords(.manual, plan: HomeChargeQuick.Plan(manualEnabled: true, startWallMs: 9), measuring: false,
                                                  clock: clock, minuteClock: minute), "On • T9")
        XCTAssertEqual(HomeChargeQuick.stateWords(.doneBy, plan: HomeChargeQuick.Plan(doneByEnabled: true, doneByMinuteOfDay: 450, doneByWallMs: 7),
                                                  measuring: false, clock: clock, minuteClock: minute), "On • T7")
        XCTAssertEqual(HomeChargeQuick.stateWords(.doneBy, plan: plain, measuring: true, clock: clock, minuteClock: minute), "Measuring")
        XCTAssertEqual(HomeChargeQuick.stateWords(.startTime, plan: plain, measuring: false, clock: clock, minuteClock: minute), "Not scheduled")
        XCTAssertEqual(HomeChargeQuick.stateWords(.manual, plan: HomeChargeQuick.Plan(busy: true), measuring: false, clock: clock, minuteClock: minute), "Updating…")
        XCTAssertEqual(HomeChargeQuick.stateWords(.doneTime, plan: nil, measuring: false, clock: clock, minuteClock: minute), "—")
        XCTAssertNil(HomeChargeQuick.stateWords(.manual, plan: nil, measuring: false, clock: clock, minuteClock: minute))
    }

    typealias C = ChargeScheduleController

    func testKinds() {
        XCTAssertEqual(HomeChargeQuick.kind("charge_done_by"), .doneBy)
        XCTAssertEqual(HomeChargeQuick.kind("charge_done_time"), .doneTime)
        XCTAssertEqual(HomeChargeQuick.kind("feature:timed_charging"), .manual)
        XCTAssertEqual(HomeChargeQuick.kind("feature:charge_start"), .startTime)
        XCTAssertNil(HomeChargeQuick.kind("feature:cruise_control"))
    }

    func testNoSchedule() {
        XCTAssertEqual(HomeChargeQuick.blocked(.doneTime, plan: nil, live: true, measuring: false), "Select a scooter first")
        for kind in [HomeChargeQuick.Kind.doneBy, .manual, .startTime] {
            XCTAssertEqual(HomeChargeQuick.blocked(kind, plan: nil, live: true, measuring: false), "Connect a charger first")
        }
        XCTAssertNil(HomeChargeQuick.look(.doneBy, plan: nil, live: true, measuring: false), "no schedule: the plain circle")
    }

    /// The owner's case on the real iPhone: 100%, not charging. Charge done by is blocked (connect the charger) and dimmed.
    func testDoneByWithoutChargerIsDimmed() {
        let plan = HomeChargeQuick.Plan(doneByBlockedReason: C.CONNECT_CHARGER)
        XCTAssertEqual(HomeChargeQuick.blocked(.doneBy, plan: plan, live: true, measuring: false), "Connect a charger first")
        XCTAssertEqual(HomeChargeQuick.look(.doneBy, plan: plan, live: true, measuring: false),
                       QuickActionLayout.State(look: .off, dimmed: true, open: false))
    }

    func testEachReasonPicksItsOwnField() {
        let plan = HomeChargeQuick.Plan(doneByBlockedReason: "a", timeBlockedReason: "b", manualBlockedReason: "c", manualTimeBlockedReason: "d")
        XCTAssertEqual(HomeChargeQuick.blocked(.doneBy, plan: plan, live: true, measuring: false), C.reasonText("a"))
        XCTAssertEqual(HomeChargeQuick.blocked(.doneTime, plan: plan, live: true, measuring: false), C.reasonText("b"))
        XCTAssertEqual(HomeChargeQuick.blocked(.manual, plan: plan, live: true, measuring: false), C.reasonText("c"))
        XCTAssertEqual(HomeChargeQuick.blocked(.startTime, plan: plan, live: true, measuring: false), C.reasonText("d"))
        // The schedule's own reasons, through its words.
        let busy = HomeChargeQuick.Plan(doneByBlockedReason: C.WAIT_CHANGE)
        XCTAssertEqual(HomeChargeQuick.blocked(.doneBy, plan: busy, live: true, measuring: false), C.reasonText(C.WAIT_CHANGE))
        XCTAssertNotNil(C.reasonText(C.WAIT_CHANGE))
    }

    func testArmedPlanKeepsItsOffAction() {
        let armed = HomeChargeQuick.Plan(doneByEnabled: true, doneByBlockedReason: C.CONNECT_CHARGER)
        XCTAssertNil(HomeChargeQuick.blocked(.doneBy, plan: armed, live: true, measuring: false), "an armed plan pauses charging on purpose")
        XCTAssertEqual(HomeChargeQuick.look(.doneBy, plan: armed, live: true, measuring: false),
                       QuickActionLayout.State(look: .on, dimmed: false, open: false))
        XCTAssertEqual(HomeChargeQuick.blocked(.doneBy, plan: armed, live: false, measuring: false), "Connect your scooter first")
        XCTAssertEqual(HomeChargeQuick.look(.doneBy, plan: armed, live: false, measuring: false),
                       QuickActionLayout.State(look: .on, dimmed: true, open: false), "armed and offline: filled, dimmed")
        var waiting = armed
        waiting.busy = true
        XCTAssertEqual(HomeChargeQuick.blocked(.doneBy, plan: waiting, live: true, measuring: false), "Wait for the current change to finish")
    }

    func testMeasuringBlocksNothing() {
        let plan = HomeChargeQuick.Plan(doneByBlockedReason: C.CONNECT_CHARGER)
        XCTAssertNil(HomeChargeQuick.blocked(.doneBy, plan: plan, live: true, measuring: true))
        XCTAssertEqual(HomeChargeQuick.look(.doneBy, plan: plan, live: true, measuring: true),
                       QuickActionLayout.State(look: .off, dimmed: false, open: false))
        XCTAssertEqual(HomeChargeQuick.blocked(.manual, plan: HomeChargeQuick.Plan(manualBlockedReason: "c"), live: true, measuring: true),
                       C.reasonText("c"), "only Charge done by opens the measuring choice")
    }

    func testAvailability() {
        let open = HomeChargeQuick.Plan()
        XCTAssertEqual(HomeChargeQuick.available(.doneBy, plan: open, live: true, measuring: false), true)
        XCTAssertEqual(HomeChargeQuick.available(.doneBy, plan: open, live: false, measuring: false), false, "needs the link")
        XCTAssertEqual(HomeChargeQuick.available(.doneTime, plan: open, live: false, measuring: false), true, "Volt's own setting: offline too")
        XCTAssertNil(HomeChargeQuick.available(.manual, plan: nil, live: true, measuring: false))
        XCTAssertNil(HomeChargeQuick.look(.manual, plan: open, live: true, measuring: false), "only Charge done by shows a plan")
    }

    func testRoundGlyph() {
        XCTAssertEqual(HomeQuickActions.roundGlyph(HomeQuickActions.riding, "speed"), "speed")
        XCTAssertEqual(HomeQuickActions.roundGlyph("feature:cruise_control", "speed"), "speed_max")
        XCTAssertEqual(HomeQuickActions.roundGlyph("charge_done_by", "clock"), "clock")
    }
}

final class HomeLockAndPhotoTests: XCTestCase {
    func testLockThumbInkAsLockThumbInkTest() {
        for dark in [true, false] {
            XCTAssertEqual(LockThumbInk.thumb(available: true, locked: true, dark: dark), dark ? .white : .text)
            XCTAssertEqual(LockThumbInk.glyph(available: true, locked: true, dark: dark), dark ? .background : .surface)
            XCTAssertEqual(LockThumbInk.thumb(available: true, locked: false, dark: dark), .accent)
            XCTAssertEqual(LockThumbInk.glyph(available: true, locked: false, dark: dark), .onAccent)
            XCTAssertEqual(LockThumbInk.thumb(available: false, locked: true, dark: dark), .dim)
            XCTAssertEqual(LockThumbInk.glyph(available: false, locked: true, dark: dark), .surface)
            XCTAssertEqual(LockThumbInk.thumb(available: false, locked: false, dark: dark), .dim)
        }
    }

    /// LockThumbInkTest's Unlocked word (#965): at least 4.5:1 on the unlocked track (the accent at alpha 82, 51 and 20
    /// over the card, page and raised colours) in both themes, and still a red. Ui.java's colours, as VoltPalette's.
    func testUnlockedWordContrastAsLockThumbInkTest() {
        typealias Theme = (dark: Bool, accent: UInt32, accentText: UInt32, unders: [UInt32])
        let themes: [Theme] = [(false, 0xD3252A, 0xD3252A, [0xFFFFFF, 0xF3F3F0, 0xECECE8]),
                               (true, 0xE32B2F, 0xFF8A8C, [0x1F201E, 0x111211, 0x2A2B28])]
        XCTAssertEqual(LockThumbInk.unlockedWordLight, 0x941216)
        for t in themes {
            let word = LockThumbInk.unlockedWord(dark: t.dark, accentText: t.accentText)
            XCTAssertEqual(word, t.dark ? 0xFF8A8C : 0x941216)
            for under in t.unders {
                for alpha in [82, 51, 20] {
                    let track = Self.over(t.accent, alpha, under)
                    let ratio = Self.contrast(word, track)
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "dark \(t.dark): alpha \(alpha) over \(String(under, radix: 16)): \(ratio)")
                }
            }
            let r = Int((word >> 16) & 255), g = Int((word >> 8) & 255)
            XCTAssertTrue(r > 2 * g || (t.dark && r == 255), "still a red")
        }
    }

    /// A colour at this alpha (0–255) over an opaque one (LockThumbInkTest.over: rounded per channel).
    private static func over(_ top: UInt32, _ alpha: Int, _ under: UInt32) -> UInt32 {
        var out: UInt32 = 0
        for shift: UInt32 in [16, 8, 0] {
            let t = Double((top >> shift) & 255), u = Double((under >> shift) & 255)
            let mixed: Double = (t * Double(alpha) + u * Double(255 - alpha)) / 255
            out |= UInt32(Float(mixed).rounded()) << shift
        }
        return out
    }

    /// WCAG 2 contrast (LockThumbInkTest.contrast).
    private static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func linear(_ v: UInt32) -> Double {
            let c = Double(v & 255) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        func lum(_ h: UInt32) -> Double { 0.2126 * linear(h >> 16) + 0.7152 * linear(h >> 8) + 0.0722 * linear(h) }
        let x = lum(a), y = lum(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testLockBarHeight() {
        XCTAssertEqual(HomeLockBarFit.heightDp(scale: 1), 54, "64 dp less its 10 dp gap")
        XCTAssertEqual(HomeLockBarFit.heightDp(scale: 0.8), 54, "never shrunk")
        XCTAssertEqual(HomeLockBarFit.heightDp(scale: 1.4), 80, "grown with large text: round(89.6) - 10")
        let g = LockSliderGeometry(width: 300, height: 54, maximumDiameter: HomeLockBarFit.maxDiameterDp, inset: HomeLockBarFit.insetDp)
        XCTAssertEqual(g.diameter, 54)
        XCTAssertEqual(g.radius, 22)
    }

    func testParkedPhotoAsTopAreaTest() {
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1, textGrowth: 1, wordsDp: 0), 144, "344 dp at 1x")
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1.4, textGrowth: 1, wordsDp: 0), 102, "344 dp at 1.4x")
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 180, cardDp: 280, textScale: 1.4, textGrowth: 1, wordsDp: 0), 0)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 100, cardDp: 280, textScale: .nan, textGrowth: 1, wordsDp: 0), 0)
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 532, cardDp: 230, textScale: 1, textGrowth: 1, wordsDp: 0), 144, "725x604 at 1x")
        // A long range line keeps its width; the photo gets narrower instead.
        XCTAssertEqual(ParkedCardFit.photoSideDp(contentDp: 280, cardDp: 280, textScale: 1, textGrowth: 1, wordsDp: 150), 120)
        XCTAssertEqual(ParkedCardFit.growth(contentDp: 600, cardDp: 600), 1.3)
        XCTAssertEqual(ParkedCardFit.growth(contentDp: 200, cardDp: 400), 1)
        XCTAssertEqual(ParkedCardFit.growth(contentDp: .nan, cardDp: 300), 1)
        XCTAssertEqual(ParkedCardFit.smallGrowth(1), 1)
        XCTAssertEqual(ParkedCardFit.smallGrowth(1.3), 1.15, accuracy: 1e-6)
        XCTAssertEqual(ParkedCardFit.smallGrowth(0.5), 1)
        XCTAssertGreaterThan(ParkedCardFit.textGrowth(contentDp: 400, cardDp: 400, textScale: 1.15), 1)
        XCTAssertLessThanOrEqual(ParkedCardFit.textGrowth(contentDp: 400, cardDp: 400, textScale: 1.15), 1.3 / 1.15 + 1e-6)
        XCTAssertEqual(ParkedCardFit.textGrowth(contentDp: 400, cardDp: 400, textScale: 1.4), 1, "large text keeps its size")
        // Growth with the card: the photo keeps its share (TopAreaTest's phones, by content and card).
        let side = ParkedCardFit.photoSideDp(contentDp: 348, cardDp: 340, textScale: 1, textGrowth: 1.2, wordsDp: 0)
        XCTAssertLessThanOrEqual(abs(Float(side) - 144 * ParkedCardFit.growth(contentDp: 348, cardDp: 340)), 1)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 90, spare: 30, side: 144), 120)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 90, spare: 100, side: 144), 144)
        XCTAssertEqual(ParkedCardFit.photoHeight(row: 160, spare: 0, side: 144), 160, "the words' height at least")
    }

    /// Every photo the iPhone names is one of Android's bundled files (res/drawable-nodpi), as ModelRegistryTest checks
    /// every key has one; the UT5 MAX's is its own.
    func testPhotoFilesExist() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let folder = repo.appendingPathComponent("res/drawable-nodpi")
        let present = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let keys = ["ut5max", "ut5ultrax", "ut5ultra", "e20lite", "e25go", "e60pro", "e45pro", "easyride20", "easyride25pro", "g5", "g5max",
                    "g5pro", "gt3max", "gt3", "gt3pro", "gt5max", "gt5pro", "k100", "k100max", "k100pro", "n65i", "v60ipro", "n65iii", "nt3max",
                    "s2_26142", "s60", "nt5max", "nt5maxplus", "nt5ultra", "nt5ultrax", "s2", "s40", "st3pro", "st3", "st5max", "st5pro",
                    "ut3max", "ut3pro", "v25iproii", "v25proseries", "v25series", "v3pro", "v40iproii", "v40series", "v45i", "v50ipro",
                    "v50iproii", "xt5max", "xt5pro", "xt5ultra"]
        for key in keys {
            let file = try XCTUnwrap(ScooterPhotoFiles.file(key), key)
            XCTAssertTrue(present.contains(file + ".webp"), key + " → " + file)
        }
        XCTAssertNil(ScooterPhotoFiles.file(""), "a model without a photo")
        XCTAssertNil(ScooterPhotoFiles.file("unknown"))
    }
}

/// HomeMoment.choose's order (tests/HomeMomentTest.java's cases for it).
final class HomeMomentTests: XCTestCase {
    private func choose(chargingOn: Bool = true, charging: Bool = false, recordingOn: Bool = true, rideOn: Bool = true, recording: Bool = false,
                        last: String? = nil, end: Int64 = 0, dismissed: String? = nil, now: Int64 = 10_000_000) -> HomeMoment.Moment {
        HomeMoment.choose(chargingOn: chargingOn, charging: charging, recordingOn: recordingOn, rideOn: rideOn, recording: recording,
                          lastRideId: last, lastRideEndWall: end, dismissedId: dismissed, now: now)
    }

    func testOrder() {
        XCTAssertEqual(choose(), .parked)
        XCTAssertEqual(choose(charging: true), .charging)
        XCTAssertEqual(choose(chargingOn: false, charging: true), .parked, "home_moment_charging off: the battery card while charging")
        XCTAssertEqual(choose(charging: true, recording: true), .charging, "charging wins over a recording")
        XCTAssertEqual(choose(recording: true), .recording)
        XCTAssertEqual(choose(recordingOn: false, recording: true), .parked)
        XCTAssertEqual(choose(last: "r1", end: 10_000_000 - 1_000), .justBack)
        XCTAssertEqual(choose(rideOn: false, last: "r1", end: 10_000_000 - 1_000), .parked)
        XCTAssertEqual(choose(last: "r1", end: 10_000_000 - 1_000, dismissed: "r1"), .parked)
        XCTAssertEqual(choose(last: "r1", end: 10_000_000 - HomeMoment.justBackMs), .parked, "an hour on: the battery card")
        XCTAssertEqual(choose(recording: true, last: "r1", end: 10_000_000 - 1_000), .recording, "never Just back while recording")
    }
}

/// MainActivity.showConnectionDetails' state words, tones and main action, case by case.
final class ConnectionDetailsTests: XCTestCase {
    typealias D = ConnectionDetails

    func testStateWords() {
        XCTAssertEqual(D.state(.noPermission, simulated: false, scooterOff: false).word, "No permission")
        XCTAssertEqual(D.state(.noPermission, simulated: false, scooterOff: false).tone, .dim)
        XCTAssertEqual(D.state(.starting, simulated: false, scooterOff: false).tone, .muted)
        XCTAssertEqual(D.state(.ready, simulated: false, scooterOff: false).word, "Connected")
        XCTAssertEqual(D.state(.ready, simulated: true, scooterOff: false).word, "Simulated")
        XCTAssertEqual(D.state(.ready, simulated: false, scooterOff: false).tone, .ok)
        XCTAssertEqual(D.state(.ready, simulated: false, scooterOff: true).word, "Scooter off")
        XCTAssertEqual(D.state(.ready, simulated: false, scooterOff: true).tone, .orange)
        XCTAssertEqual(D.state(.retrying, simulated: false, scooterOff: false).word, "Retrying…")
        XCTAssertEqual(D.state(.searching, simulated: false, scooterOff: false).word, "Searching…")
        XCTAssertEqual(D.state(.checkingOwner, simulated: false, scooterOff: false).word, "Checking owner…")
        XCTAssertEqual(D.state(.connecting, simulated: false, scooterOff: false).word, "Connecting…")
        XCTAssertEqual(D.state(.bluetoothOff, simulated: false, scooterOff: false).word, "Bluetooth off")
        XCTAssertEqual(D.state(.notConnected, simulated: false, scooterOff: false).word, "Not connected")
        XCTAssertEqual(D.state(.notConnected, simulated: false, scooterOff: false).tone, .dim)
    }

    func testMainAction() {
        for link in [D.Link.ready, .retrying, .searching, .checkingOwner, .connecting] {
            XCTAssertEqual(D.action(link, savedScooter: true, simulated: false), .disconnect, "\(link)")
        }
        XCTAssertEqual(D.action(.noPermission, savedScooter: true, simulated: false), .allowBluetooth)
        XCTAssertEqual(D.action(.bluetoothOff, savedScooter: true, simulated: false), .turnOnBluetooth)
        XCTAssertEqual(D.action(.notConnected, savedScooter: false, simulated: false), .addScooter)
        XCTAssertEqual(D.action(.notConnected, savedScooter: false, simulated: true), .connect)
        XCTAssertEqual(D.action(.notConnected, savedScooter: true, simulated: false), .connect)
        XCTAssertEqual(D.title(.disconnect), "Disconnect")
        XCTAssertEqual(D.title(.addScooter), "Add scooter")
    }
}
