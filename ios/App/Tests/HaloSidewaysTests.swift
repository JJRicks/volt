import SwiftUI
import UIKit
import VoltKit
import XCTest
@testable import Volt

/// #947 F01: the power readout's caption climbs Android's ladder (RidingScreen.captionRung): inferred power's "direction
/// unknown" while it fits, else the short unconfirmed cue, else the plain caption with the size alone; any other caption
/// is the full one while it fits, else the brief one. Halo's left column sideways (~170 pt) is narrower than the full
/// caption, which the iPhone used to drop.
@MainActor
final class HaloSidewaysTests: XCTestCase {
    private let inferred = [TextCatalog.string("riding_power_unknown"), TextCatalog.string("rides_direction_chip_unconfirmed"),
                            TextCatalog.string("riding_power_regen_peak_short")]

    private func width(_ text: String) -> CGFloat {
        let font = RidingType.uiFont(.regular, RidingMetrics.labelSize, .large)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    func testTheInferredCaptionClimbsDownWithTheRoom() {
        let full = width(inferred[0]), cue = width(inferred[1])
        XCTAssertGreaterThan(full, cue, "the cue is the shorter rung")
        XCTAssertEqual(RidingPowerReadout.rung(inferred, room: 400, typeSize: .large), RidingPowerCue.FULL)
        XCTAssertEqual(RidingPowerReadout.rung(inferred, room: full, typeSize: .large), RidingPowerCue.FULL, "exactly its width fits")
        XCTAssertEqual(RidingPowerReadout.rung(inferred, room: full - 1, typeSize: .large), RidingPowerCue.CUE)
        XCTAssertEqual(RidingPowerReadout.rung(inferred, room: cue, typeSize: .large), RidingPowerCue.CUE)
        XCTAssertEqual(RidingPowerReadout.rung(inferred, room: cue - 1, typeSize: .large), RidingPowerCue.NONE)
        XCTAssertEqual(RidingPowerReadout.rung(inferred, room: 0, typeSize: .large), RidingPowerCue.NONE, "unmeasured")
    }

    func testOnlyInferredPowerHasThreeRungs() {
        let plain = [TextCatalog.string("riding_power_draw_peak_short"), TextCatalog.string("riding_power_draw_peak_short")]
        XCTAssertEqual(RidingPowerReadout.rung(plain, room: 1, typeSize: .large), RidingPowerCue.FULL, "its own ladder decides")
    }

    func testTheNoneRungClaimsNoDirection() {
        XCTAssertEqual(RidingPowerCue.shownWatts(-310, .REGEN_INFERRED, rung: RidingPowerCue.NONE), 310)
        XCTAssertEqual(RidingPowerCue.shownWatts(-310, .REGEN_INFERRED, rung: RidingPowerCue.CUE), -310)
    }
}
