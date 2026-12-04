// Clean Home's Plug in (ChargeTransition.Clean) on the iPhone: when it plays (a real change between parked and charging
// of the same scooter, with motion), and where its parts go: the parked photo's copy and the charging picture sharing a
// centre and a height on the way, the percentage travelling from the card's place and size, and the numbers crossfading
// where there is nothing to travel between. Times are scripted ms.

import XCTest
import VoltKit
@testable import Volt

final class PlugInTests: XCTestCase {
    func testWhenItPlays() {
        let keeper = HomeMomentKeeper()
        keeper.show(.charging, nowMs: 0, motion: true, scooter: "a", level: 55)
        XCTAssertFalse(keeper.plug.active, "never on Home's first show")
        XCTAssertTrue(keeper.show(.parked, nowMs: 1_000, motion: true, scooter: "a", level: 55), "unplugged: it plays")
        XCTAssertTrue(keeper.plug.moving(1_000))
        XCTAssertEqual(keeper.plug.to, 0)
        XCTAssertNil(keeper.fade.leaving, "never a crossfade")
        XCTAssertEqual(keeper.busyUntilMs, 1_360)
        XCTAssertFalse(keeper.show(.parked, nowMs: 1_400, motion: true, scooter: "a", level: 55), "over")
        // Plugged in again: it plays, the bay's light fading after the arrival.
        keeper.show(.charging, nowMs: 2_000, motion: true, scooter: "a", level: 55)
        XCTAssertEqual(keeper.plug.to, 1)
        XCTAssertEqual(keeper.busyUntilMs, 2_000 + 560 + 700)
        // Another scooter's change is instant.
        keeper.show(.parked, nowMs: 5_000, motion: true, scooter: "b", level: 55)
        XCTAssertFalse(keeper.plug.active)
        // Reduce Motion: instant, and a change under way ends at once.
        keeper.show(.charging, nowMs: 6_000, motion: false, scooter: "b", level: 55)
        XCTAssertFalse(keeper.plug.active)
        keeper.show(.parked, nowMs: 7_000, motion: true, scooter: "b", level: 55)
        XCTAssertTrue(keeper.plug.active)
        keeper.show(.parked, nowMs: 7_100, motion: false, scooter: "b", level: 55)
        XCTAssertFalse(keeper.plug.active)
        // Any other change settles it, and crossfades as before.
        keeper.show(.charging, nowMs: 8_000, motion: true, scooter: "b", level: 55)
        XCTAssertTrue(keeper.plug.moving(8_100))
        keeper.show(.recording, nowMs: 8_100, motion: true, scooter: "b", level: 55)
        XCTAssertFalse(keeper.plug.active)
        XCTAssertEqual(keeper.fade.leaving, .charging)
    }

    func testAQuickReplugTurnsBack() {
        let keeper = HomeMomentKeeper()
        keeper.show(.parked, nowMs: 0, motion: true, scooter: "a", level: 40)
        keeper.show(.charging, nowMs: 1_000, motion: true, scooter: "a", level: 40)
        keeper.show(.parked, nowMs: 1_280, motion: true, scooter: "a", level: 40)
        XCTAssertEqual(keeper.plug.from, 0.5, accuracy: 1e-9, "back from half way, never from the far end")
        XCTAssertEqual(keeper.plug.durationMs, 180)
    }

    /// The two moments' resting places (top area points): the stage at (16, 100), its picture at (100, 50) 200 x 100 and
    /// its number's top-left at (120, 20) at 80 pt; the card's photo 140 x 100 at (200, 20), its digits 48 tall at (30, 40)
    /// (40 pt at a line height of 1.2).
    private let hero = PlugIn.Hero(stage: CGRect(x: 16, y: 100, width: 358, height: 300),
                                   image: CGRect(x: 100, y: 50, width: 200, height: 100), percent: CGPoint(x: 120, y: 20), percentSize: 80)
    private let parked = PlugIn.Parked(photo: CGRect(x: 200, y: 20, width: 140, height: 100), digits: CGRect(x: 30, y: 40, width: 60, height: 48))

    func testTheFlightStartsOnTheCard() {
        let parts = ChargeTransition.clean(0, into: true, level: 55, fill: ChargeTransition.Fill())
        let f = PlugIn.frame(parts, hero: hero, parked: parked, lineShare: 1.2, ascenderShare: 0.8)
        XCTAssertEqual(f.flight, CGRect(x: 200, y: 20, width: 140, height: 100), "the copy on the card's photo")
        // The shade follows the number's baseline, unscaled (Android's Shade.draw): the card's baseline is 40 + .8 x 40,
        // the charging one 120 + .8 x 80.
        XCTAssertEqual(f.look.shadeShift.width, 30 - 136, accuracy: 1e-9)
        XCTAssertEqual(f.look.shadeShift.height, (40 + 32) - (120 + 64), accuracy: 1e-9)
        XCTAssertEqual(f.flightAlpha, 1)
        XCTAssertFalse(f.parkedPhoto)
        XCTAssertEqual(f.parkedNumber, 0)
        // The picture, at the photo's height, centred on it: its centre (200, 100) in the stage goes to (270, 70).
        XCTAssertEqual(f.look.imageScale, 1, accuracy: 1e-9)
        XCTAssertEqual(f.look.imageShift.width, 270 - 16 - 200, accuracy: 1e-9)
        XCTAssertEqual(f.look.imageShift.height, 70 - 100 - 100, accuracy: 1e-9)
        XCTAssertEqual(f.look.images, 0)
        // The number at the card's place and size.
        XCTAssertEqual(f.look.percent, 1)
        XCTAssertEqual(f.look.percentScale, 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.look.percentShift.width, 30 - 136, accuracy: 1e-9)
        XCTAssertEqual(f.look.percentShift.height, 40 - 120, accuracy: 1e-9)
        XCTAssertEqual(f.look.arrival.plug, 0)
        XCTAssertEqual(f.look.lineOffset, PlugIn.lineRise)
        XCTAssertEqual(f.look.rowsOffset, PlugIn.rowsRise)
    }

    func testTheFlightEndsInPlace() {
        let parts = ChargeTransition.clean(1, into: true, level: 55, fill: ChargeTransition.Fill())
        let f = PlugIn.frame(parts, hero: hero, parked: parked, lineShare: 1.2)
        // The copy at the picture's height and centre (216, 200), faded out; the picture and number at rest.
        XCTAssertEqual(f.flight, CGRect(x: 146, y: 150, width: 140, height: 100))
        XCTAssertEqual(f.flightAlpha, 0)
        XCTAssertEqual(f.look.imageScale, 1, accuracy: 1e-9)
        XCTAssertEqual(f.look.imageShift.width, 0, accuracy: 1e-9)
        XCTAssertEqual(f.look.imageShift.height, 0, accuracy: 1e-9)
        XCTAssertEqual(f.look.percentScale, 1, accuracy: 1e-9)
        XCTAssertEqual(f.look.percentShift.width, 0, accuracy: 1e-9)
        XCTAssertEqual(f.look.percentShift.height, 0, accuracy: 1e-9)
        XCTAssertEqual(f.look.shadeShift, .zero)
        XCTAssertEqual(f.look.arrival, ChargeArrival(plug: 1, charge: nil, fill: 0.55))
        XCTAssertEqual(f.look.lineOffset, 0)
    }

    func testNothingToTravelBetweenCrossfadesTheNumbers() {
        // No photo in the card (or no picture or photo in the stage), or either side's number the no-reading dash (it
        // reports no number, #802 r1): no copy, the card's own number fades with it.
        let parts = ChargeTransition.clean(0.15, into: true, level: 55, fill: ChargeTransition.Fill())
        for (h, p) in [(hero, PlugIn.Parked(photo: nil, digits: parked.digits)),
                       (PlugIn.Hero(stage: hero.stage, image: nil, percent: hero.percent, percentSize: 80), parked),
                       (PlugIn.Hero(stage: hero.stage, image: hero.image, percent: nil, percentSize: 0), parked),
                       (hero, PlugIn.Parked(photo: parked.photo, digits: nil))] {
            let f = PlugIn.frame(parts, hero: h, parked: p, lineShare: 1.2)
            XCTAssertNil(f.flight)
            XCTAssertTrue(f.parkedPhoto)
            XCTAssertEqual(f.parkedNumber, 1)
            XCTAssertEqual(f.look.percent, 0.5, accuracy: 1e-9, "half way through the card's fade")
            XCTAssertEqual(f.look.imageScale, 1)
            XCTAssertEqual(f.look.percentScale, 1)
        }
        XCTAssertNil(PlugIn.frame(parts, hero: nil, parked: parked).flight)
    }

    func testAPhotoFitsItsBox() {
        XCTAssertEqual(PlugIn.fitted(CGSize(width: 200, height: 100), in: CGRect(x: 0, y: 0, width: 100, height: 100)),
                       CGRect(x: 0, y: 25, width: 100, height: 50))
        XCTAssertNil(PlugIn.fitted(.zero, in: CGRect(x: 0, y: 0, width: 100, height: 100)))
    }
}
