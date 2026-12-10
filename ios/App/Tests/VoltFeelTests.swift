import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// RX2 "Volt feel" (parity C03, D2, D3, D5, C11, C12): Android's press look, switch rows that flip on a tap anywhere,
/// fades for things that come and go, and the selector tick.
@MainActor
final class VoltFeelTests: XCTestCase {
    override func setUp() {
        super.setUp()
        VoltHaptics.played = []
    }

    // MARK: Press (C03, D2): Ui.pressFeedback and the ripple colours

    func testPressScaleAndTimingsAreAndroids() {
        XCTAssertEqual(VoltPress.pressScale, 0.98)
        XCTAssertEqual(VoltPress.downMs, 90)
        XCTAssertEqual(VoltPress.upMs, 140)
        // Down on ObjectAnimator's default ease-in-out, back on STANDARD (PathInterpolator .2, 0, 0, 1).
        XCTAssertEqual(VoltPress.animation(pressed: true), .easeInOut(duration: 0.09))
        XCTAssertEqual(VoltPress.animation(pressed: false), .timingCurve(0.2, 0, 0, 1, duration: 0.14))
    }

    func testRippleAlphasAreAndroids() {
        XCTAssertEqual(VoltPress.rowAlpha * 255, 26, accuracy: 1e-9)      // MoreScreen.clickable
        XCTAssertEqual(VoltPress.primaryAlpha * 255, 45, accuracy: 1e-9)  // Ui.button
        XCTAssertEqual(VoltPress.secondaryAlpha * 255, 30, accuracy: 1e-9) // Ui.secondaryButton
        XCTAssertEqual(VoltPress.dangerAlpha * 255, 30, accuracy: 1e-9)   // Ui.dangerButton
        XCTAssertEqual(VoltPress.cardAlpha * 255, 30, accuracy: 1e-9)     // ChargeHistoryCard, rideTile
        XCTAssertEqual(VoltPress.discAlpha * 255, 40, accuracy: 1e-9)     // Ui.chip, the round close
        XCTAssertEqual(VoltPress.segmentAlpha * 255, 28, accuracy: 1e-9)  // SegmentedSelector
        XCTAssertEqual(VoltPress.pillAlpha * 255, 45, accuracy: 1e-9)     // Ui.editToggle's done pill (Ui.java:727)
        XCTAssertEqual(VoltPress.rowRadius, 10)
    }

    func testOnlyControlsShrinkAndNeverWithReduceMotion() {
        XCTAssertEqual(VoltPress.scale(pressed: true, scales: true, reduceMotion: false), 0.98)
        XCTAssertEqual(VoltPress.scale(pressed: true, scales: true, reduceMotion: true), 1, "Reduce Motion: the tint only")
        XCTAssertEqual(VoltPress.scale(pressed: true, scales: false, reduceMotion: false), 1, "rows never shrink")
        XCTAssertEqual(VoltPress.scale(pressed: false, scales: true, reduceMotion: false), 1)
    }

    func testStylePresets() {
        let row = VoltPressStyle.voltRow
        XCTAssertEqual(row.shape, .rounded(10)); XCTAssertFalse(row.scales)
        XCTAssertEqual(VoltPressStyle.voltRow(radius: 20).shape, .rounded(20))
        XCTAssertEqual(VoltPressStyle.voltDisc.shape, .circle); XCTAssertFalse(VoltPressStyle.voltDisc.scales)
        XCTAssertEqual(VoltPressStyle.voltSegment.shape, .rounded(14))
        let tile = VoltPressStyle.voltTile()
        XCTAssertEqual(tile.shape, .rounded(VoltMetrics.cardRadius)); XCTAssertTrue(tile.scales)
        XCTAssertEqual(VoltPressStyle.voltTile(radius: 18).shape, .rounded(18))
    }

    /// Round and pill buttons press in their own outline (#1052 r1 F03): a disc in a circle, a pill in a capsule, and
    /// an accent-filled one in Android's white pill ripple, since the accent tint can't show on the accent.
    func testDiscAndPillPresets() {
        XCTAssertEqual(VoltPressStyle.voltDisc.tint, VoltPress.discTint)
        XCTAssertEqual(VoltPressStyle.voltDisc(onAccent: true).shape, .circle)
        XCTAssertEqual(VoltPressStyle.voltDisc(onAccent: true).tint, VoltPress.pillTint)
        XCTAssertEqual(VoltPressStyle.voltPill.shape, .capsule)
        XCTAssertEqual(VoltPressStyle.voltPill.tint, VoltPress.rowTint)
        XCTAssertEqual(VoltPressStyle.voltPill(onAccent: true).shape, .capsule)
        XCTAssertEqual(VoltPressStyle.voltPill(onAccent: true).tint, VoltPress.pillTint)
        XCTAssertFalse(VoltPressStyle.voltPill(onAccent: true).scales)
        XCTAssertEqual(VoltPressStyle.voltChip(radius: 12).shape, .rounded(12))
        XCTAssertEqual(VoltPressStyle.voltButton(filled: true).tint, VoltPress.primaryTint)
        XCTAssertEqual(VoltPressStyle.voltButton(filled: false).tint, VoltPress.secondaryTint)
        XCTAssertTrue(VoltPressStyle.voltButton(filled: true).scales)
    }

    /// No plain `.voltRow` (a 10 pt rounded tint) on a label drawn round or as a pill: the tint's corners would show
    /// outside a disc, and on an accent pill it wouldn't show at all. The scan reads the label's own modifier chain
    /// (the lines just above the Button's closing brace) for a Circle or Capsule fill, outline or hit shape, and the
    /// nearest parent's chain (the stack or row the Button sits in, through any if/else) for a Circle or Capsule
    /// background: a row tint on the riding alert's accent capsule wouldn't show either (#1052 r2, RB4 (c)).
    func testRoundAndPillButtonsDontUseTheRowsPress() throws {
        var offenders: [String] = [], checked = 0
        try forEachSource { path, text in
            let raw = text.components(separatedBy: "\n")
            for i in VoltFeelTests.roundRowPresses(raw, checked: &checked) { offenders.append("\(path):\(i + 1)") }
        }
        XCTAssertGreaterThan(checked, 50, "the scan found the app's row buttons")
        XCTAssertEqual(offenders, [], "use .voltDisc / .voltPill (or their onAccent:) for round and pill buttons")
    }

    /// The scan itself catches a row press inside a capsule parent through an if/else (the riding alert's close before
    /// RB4), and passes a row press in a plain row or a disc press on the capsule.
    func testTheRoundPressScanReadsTheParentsBackground() {
        let alert = """
                HStack(spacing: 0) {
                    Text("Title")
                    if sounding {
                        Button(action: close) {
                            Text("Stop")
                        }
                        .buttonStyle(.voltPill)
                    } else {
                        Button(action: close) {
                            Image("close")
                                .frame(width: 56, height: 56)
                        }
                        .buttonStyle(.voltRow)
                    }
                }
                .padding(.leading, 12)
                .background(Capsule().fill(VoltPalette.accent))
        """.components(separatedBy: "\n")
        var checked = 0
        XCTAssertEqual(VoltFeelTests.roundRowPresses(alert, checked: &checked), [12], "the close's row press on the capsule")
        XCTAssertEqual(checked, 1)
        let fixed = alert.map { $0.replacingOccurrences(of: ".buttonStyle(.voltRow)", with: ".buttonStyle(.voltDisc(onAccent: true))") }
        XCTAssertEqual(VoltFeelTests.roundRowPresses(fixed, checked: &checked), [])
        let plain = alert.map { $0.replacingOccurrences(of: ".background(Capsule().fill(VoltPalette.accent))", with: ".background(VoltPalette.surface)") }
        XCTAssertEqual(VoltFeelTests.roundRowPresses(plain, checked: &checked), [], "a row press in a plain row is right")
    }

    /// The `.buttonStyle(.voltRow)` lines (0-based) whose label, or nearest parent with modifiers, is drawn round.
    nonisolated static func roundRowPresses(_ raw: [String], checked: inout Int) -> [Int] {
        let lines = raw.map { $0.trimmingCharacters(in: .whitespaces) }
        func indent(_ s: String) -> Int { s.prefix { $0 == " " }.count }
        func round(_ link: String) -> Bool { link.contains("Circle()") || link.contains("Capsule()") }
        var found: [Int] = []
        for (i, line) in lines.enumerated() where line.hasPrefix(".buttonStyle(.voltRow)") {
            guard i >= 2, lines[i - 1] == "}" else { continue }
            checked += 1
            // The label's own chain, upward from the Button's closing brace.
            var j = i - 2, hit = false
            while j >= 0 {
                let link = lines[j]
                if round(link) { hit = true; break }
                if !link.hasPrefix(".") { break }
                j -= 1
            }
            // The nearest parent with a modifier chain, downward: the first closing brace less indented than the Button,
            // past an if's else branches and through bare braces (an if, a ViewBuilder) up to three levels.
            var level = indent(raw[i - 1]), k = i + 1, climbs = 0
            while !hit, k < lines.count, climbs < 3 {
                let t = lines[k], ind = indent(raw[k])
                if t.hasPrefix("}"), ind < level {
                    if t.hasPrefix("} else") {
                        level = ind + 1
                    } else {
                        var m = k + 1, chain: [String] = []
                        while m < lines.count, lines[m].hasPrefix(".") { chain.append(lines[m]); m += 1 }
                        if !chain.isEmpty {
                            hit = chain.contains { $0.hasPrefix(".background") && round($0) }
                            break
                        }
                        level = ind
                        climbs += 1
                    }
                }
                k += 1
            }
            if hit { found.append(i) }
        }
        return found
    }

    /// One shared style app-wide: no button keeps iOS's plain press or the old 80% fade (riding mode's and the charts'
    /// files included, now that #1046 and #1043 are on main).
    func testEveryPlainButtonUsesVoltsPress() throws {
        var plain: [String] = [], faded: [String] = [], seen: Set<String> = []
        try forEachSource { path, text in
            seen.insert(path)
            if text.contains(".buttonStyle(.plain)") { plain.append(path) }
            if text.contains("configuration.isPressed ? 0.8") { faded.append(path) }
        }
        XCTAssertTrue(seen.contains("Views/VoltPress.swift"), "the scan reads the app's sources")
        XCTAssertTrue(seen.contains("Views/Riding/RidingHost.swift"), "riding mode's files are scanned too")
        XCTAssertEqual(plain, [], "use .voltRow (or another VoltPressStyle) rather than .plain")
        XCTAssertEqual(faded, [], "button styles press through .voltPress, not an 80% fade")
    }

    /// The press looks #1043 and #1046 brought to main: the HISTORY card shrinks with the card tint, and the Ride
    /// page's Riding mode tile presses like Record ride beside it, in rideTile's white on the accent.
    func testTheHistoryCardAndRidingModeTilePressAsTiles() throws {
        var texts: [String: String] = [:]
        try forEachSource { path, text in texts[path] = text }
        let history = try XCTUnwrap(texts["Views/Battery/ChargeHistoryViews.swift"])
        XCTAssertTrue(history.contains(".buttonStyle(.voltTile())"), "the HISTORY card is a tile")
        let riding = try XCTUnwrap(texts["Views/Riding/RidingHost.swift"])
        XCTAssertTrue(riding.contains(".buttonStyle(VoltPressStyle(tint: VoltPress.primaryTint, shape: .rounded(18), scales: true))"),
                      "the Riding mode tile presses as a tile on the accent")
    }

    private func forEachSource(_ body: (String, String) throws -> Void) throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let path = url.path.components(separatedBy: "/App/Sources/").last ?? url.path
            try body(path, try String(contentsOf: url, encoding: .utf8))
        }
    }

    // MARK: Switch rows (D3)

    func testRowTapFlipsAnEnabledSwitchWithItsHaptic() {
        var on = false
        XCTAssertTrue(SwitchRow.tap(on: on, enabled: true) { on = $0 })
        XCTAssertTrue(on)
        XCTAssertTrue(SwitchRow.tap(on: on, enabled: true) { on = $0 })
        XCTAssertFalse(on)
        XCTAssertEqual(VoltHaptics.played, VoltHaptics.enabled ? ["toggle-on", "toggle-off"] : [])
    }

    /// The Haptic feedback row itself (#1052 r1 F02): the row saves first and then buzzes, as FeedbackSwitch does, so
    /// turning haptics on buzzes and turning them off is silent. The switch's own tap (VoltSwitchStyle) does the same.
    func testTheHapticFeedbackRowBuzzesWhenItTurnsHapticsOn() {
        let key = PrefsRegistry.App.hapticsEnabled.name
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(false, forKey: key)
        let set: (Bool) -> Void = { UserDefaults.standard.set($0, forKey: key) }
        XCTAssertTrue(SwitchRow.tap(on: false, enabled: true, set: set))
        XCTAssertTrue(VoltHaptics.enabled)
        XCTAssertEqual(VoltHaptics.played, ["toggle-on"], "turned on: the buzz plays")
        XCTAssertTrue(SwitchRow.tap(on: true, enabled: true, set: set))
        XCTAssertFalse(VoltHaptics.enabled)
        XCTAssertEqual(VoltHaptics.played, ["toggle-on"], "turned off: silent")
    }

    func testRowTapLeavesADisabledSwitch() {
        var on = false
        XCTAssertFalse(SwitchRow.tap(on: on, enabled: false) { on = $0 })
        XCTAssertFalse(on)
        XCTAssertEqual(VoltHaptics.played, [])
    }

    // MARK: Things that come and go (D5, C11): Motion.reveal

    func testRevealTimingsAreAndroids() {
        XCTAssertEqual(VoltReveal.exitMs, 150)   // Motion.EXIT_MS: a view that goes fades out
        XCTAssertEqual(VoltReveal.changeMs, 220) // Motion.CHANGE_MS: the glide, and the arrival's fade (Motion.java:502)
        XCTAssertEqual(VoltReveal.change, .timingCurve(0.2, 0, 0, 1, duration: 0.22))
        XCTAssertEqual(VoltReveal.exit, .timingCurve(0.2, 0, 0, 1, duration: 0.15))
        XCTAssertNil(VoltMotion.animation(VoltReveal.change, reduce: true), "Reduce Motion: an instant change")
    }

    func testWhatRevealsOnTheRidePages() {
        XCTAssertEqual(RidePageContent.reveals(active: true, connect: false), [true, false])
        XCTAssertNotEqual(RidePageContent.reveals(active: false, connect: true), RidePageContent.reveals(active: false, connect: false))
        XCTAssertNotEqual(LiveRideCard.reveals(gaps: false, recovered: false, error: false, disconnected: true),
                          LiveRideCard.reveals(gaps: false, recovered: false, error: false, disconnected: false))
    }

    // MARK: Selector tick (C12)

    func testANewChoiceTicksAndTheChosenOneDoesNothing() {
        var taken: [Int] = []
        XCTAssertFalse(SelectorTick.choose(1, chosen: 1) { taken.append($0) })
        XCTAssertEqual(taken, [])
        XCTAssertEqual(VoltHaptics.played, [])
        XCTAssertTrue(SelectorTick.choose(2, chosen: 1) { taken.append($0) })
        XCTAssertEqual(taken, [2])
        XCTAssertEqual(VoltHaptics.played, VoltHaptics.enabled ? ["tick"] : [])
    }
}
