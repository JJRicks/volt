import SwiftUI
import UIKit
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

    /// One shared style app-wide: no button keeps iOS's plain press or the old 80% fade. The files still on `.plain`
    /// belong to open PRs this lane stays out of (#1046 riding mode, #1043 charts); they follow once those merge.
    func testEveryPlainButtonUsesVoltsPress() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let waiting: Set<String> = ["Views/LockBar.swift", "Views/Battery/ChargeHistoryViews.swift", "Views/Battery/KeepOnViews.swift",
                                    "Views/Rides/RideChartFullView.swift", "Views/Rides/RideGraphView.swift"]
        var plain: [String] = [], faded: [String] = [], seen: Set<String> = []
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in files where url.pathExtension == "swift" {
            let path = url.path.components(separatedBy: "/App/Sources/").last ?? url.path
            let text = try String(contentsOf: url, encoding: .utf8)
            seen.insert(path)
            if text.contains(".buttonStyle(.plain)"), !path.hasPrefix("Views/Riding/"), !waiting.contains(path) { plain.append(path) }
            if text.contains("configuration.isPressed ? 0.8") { faded.append(path) }
        }
        XCTAssertTrue(seen.contains("Views/VoltPress.swift"), "the scan reads the app's sources")
        XCTAssertEqual(plain, [], "use .voltRow (or another VoltPressStyle) rather than .plain")
        XCTAssertEqual(faded, [], "button styles press through .voltPress, not an 80% fade")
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
