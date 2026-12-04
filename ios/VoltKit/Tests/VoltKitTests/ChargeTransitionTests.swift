// Clean Home's "Plug in" (ChargeTransition.java): each part's share of the change's progress, the bay's light carried
// across a turn (Fill, DRAIN), and a change over time: its duration scaled by how far is left, a quick unplug turning it
// back, the pulse held while it arrives, and the bay's light fading after the arrival (fadeFill). The curve values are
// the curves' own (HomeCrossfadeTests): STANDARD at .2 is .5, FADE at .5 is .5.

import XCTest
@testable import VoltKit

final class ChargeTransitionTests: XCTestCase {
    private typealias T = ChargeTransition

    func testTheConstantsAndSegments() {
        XCTAssertEqual(T.IN_MS, 560)
        XCTAssertEqual(T.OUT_MS, 360)
        XCTAssertEqual(T.FILL_FADE_MS, 700)
        XCTAssertEqual(T.Fill.DRAIN, 0.3)
        XCTAssertEqual(T.seg(0.5, 0.4, 0.6), 0.5, accuracy: 1e-12)
        XCTAssertEqual(T.seg(0.1, 0.4, 0.6), 0)
        XCTAssertEqual(T.seg(0.9, 0.4, 0.6), 1)
    }

    func testThePartsAtEachEnd() {
        let parked = T.clean(0, into: true, level: 55, fill: T.Fill())
        XCTAssertEqual(parked.card, 1)
        XCTAssertEqual(parked.images, 0)
        XCTAssertEqual(parked.glow, 0)
        XCTAssertEqual(parked.line, 0)
        XCTAssertEqual(parked.rows, 0)
        XCTAssertEqual(parked.plug, 0)
        XCTAssertNil(parked.charge)
        XCTAssertEqual(parked.fill, 0)
        XCTAssertEqual(parked.photo, 1)
        XCTAssertEqual(parked.glide, 0)
        XCTAssertEqual(parked.number, 0)
        XCTAssertEqual(parked.numbers, 0)

        let charging = T.clean(1, into: true, level: 55, fill: T.Fill())
        XCTAssertEqual(charging.card, 0)
        XCTAssertEqual(charging.images, 1)
        XCTAssertEqual(charging.glow, 1)
        XCTAssertEqual(charging.line, 1)
        XCTAssertEqual(charging.rows, 1)
        XCTAssertEqual(charging.plug, 1)
        XCTAssertNil(charging.charge, "the dash has reached the bay")
        XCTAssertEqual(charging.fill, 0.55, accuracy: 1e-12, "the bay lit to the percent")
        XCTAssertEqual(charging.photo, 0)
        XCTAssertEqual(charging.glide, 1)
        XCTAssertEqual(charging.number, 1)
        XCTAssertEqual(charging.numbers, 1)
    }

    func testEachPartsShare() {
        let f = T.Fill()
        // The card fades over p 0 to .3 (half at .15), the picture over .15 to .5 (half at .325).
        XCTAssertEqual(T.clean(0.15, into: true, level: 55, fill: f).card, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.325, into: true, level: 55, fill: f).images, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.55, into: true, level: 55, fill: f).glow, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.66, into: true, level: 55, fill: f).line, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.76, into: true, level: 55, fill: f).rows, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.285, into: true, level: 55, fill: f).photo, 0.5, accuracy: 1e-9)
        // STANDARD's shares: the cable over .4 to .68, the glide over 0 to .62, the number over .05 to .6.
        XCTAssertEqual(T.clean(0.456, into: true, level: 55, fill: f).plug, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.124, into: true, level: 55, fill: f).glide, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.16, into: true, level: 55, fill: f).number, 0.5, accuracy: 1e-9)
        // The dash runs in over .58 to .82, arriving only.
        XCTAssertEqual(T.clean(0.7, into: true, level: 55, fill: f).charge ?? -1, 0.5, accuracy: 1e-9)
        XCTAssertNil(T.clean(0.7, into: false, level: 55, fill: f).charge)
        XCTAssertNil(T.clean(0.5, into: true, level: 55, fill: f).charge, "not yet on the cable")
        // The bay fills over .76 to 1 to the percent, arriving only; no percent, no light.
        XCTAssertEqual(T.clean(0.808, into: true, level: 55, fill: f).fill, 0.275, accuracy: 1e-9)
        XCTAssertEqual(T.clean(0.808, into: false, level: 55, fill: f).fill, 0)
        XCTAssertEqual(T.clean(0.9, into: true, level: nil, fill: f).fill, 0)
        XCTAssertEqual(T.fillFor(1, into: true, level: 130), 1, "a percent over 100 lights the whole bay")
    }

    func testTheBayLightDrainsAcrossATurn() {
        // Unplugged at p .9 with the bay lit to .4: the light drains within DRAIN of progress, and is gone by the end.
        var fill = T.Fill()
        fill.turn(0.9, into: false, lit: 0.4, level: 55)
        XCTAssertEqual(fill.at(0.9, into: false, level: 55), 0.4, accuracy: 1e-9)
        XCTAssertEqual(fill.at(0.75, into: false, level: 55), 0.2, accuracy: 1e-9, "half drained, half the way")
        XCTAssertEqual(fill.at(0.6, into: false, level: 55), 0, accuracy: 1e-9)
        XCTAssertEqual(fill.at(0, into: false, level: 55), 0)
        // The other direction is its own share.
        XCTAssertEqual(fill.at(0.9, into: true, level: 55), T.fillFor(0.9, into: true, level: 55), accuracy: 1e-12)
        // Before any turn: the change's own share.
        XCTAssertEqual(T.Fill().at(0.9, into: true, level: 55), T.fillFor(0.9, into: true, level: 55), accuracy: 1e-12)
    }

    func testAnArrivalOverTime() {
        var run = T.Run()
        XCTAssertNil(run.parts(0, level: 55), "at rest")
        run.change(toCharging: true, nowMs: 1000, level: 55)
        XCTAssertEqual(run.durationMs, 560)
        XCTAssertEqual(run.progress(1000), 0)
        XCTAssertEqual(run.progress(1280), 0.5, accuracy: 1e-12)
        XCTAssertTrue(run.moving(1559))
        XCTAssertTrue(run.parts(1280, level: 55)?.holdPulse ?? false, "the pulse waits for the arrival")
        // Arrived: everything at rest but the bay's light, which fades out over 700 ms as the pulse takes over.
        XCTAssertFalse(run.moving(1560))
        let arrived = run.parts(1560, level: 55)
        XCTAssertEqual(arrived?.fill ?? -1, 0.55, accuracy: 1e-9)
        XCTAssertEqual(arrived?.card, 0)
        XCTAssertEqual(arrived?.holdPulse, false)
        XCTAssertEqual(run.parts(1910, level: 55)?.fill ?? -1, 0.275, accuracy: 1e-9)
        XCTAssertTrue(run.animating(2259))
        XCTAssertNil(run.parts(2260, level: 55))
        XCTAssertFalse(run.animating(2260))
        XCTAssertEqual(run.endMs, 2260)
        // Without a percent there is no light to fade: at rest once arrived.
        var dark = T.Run()
        dark.change(toCharging: true, nowMs: 0, level: nil)
        XCTAssertNil(dark.parts(560, level: nil))
    }

    func testAQuickUnplugTurnsBack() {
        var run = T.Run()
        run.change(toCharging: true, nowMs: 0, level: 55)
        // Unplugged half way: it goes back from .5 in half the leaving's time, the pulse still held.
        run.change(toCharging: false, nowMs: 280, level: 55)
        XCTAssertEqual(run.from, 0.5, accuracy: 1e-12)
        XCTAssertEqual(run.durationMs, 180)
        XCTAssertEqual(run.progress(370), 0.25, accuracy: 1e-12)
        XCTAssertEqual(run.parts(370, level: 55)?.holdPulse, true, "turned back mid-arrival, it never started")
        XCTAssertNil(run.parts(460, level: 55), "parked at rest: leaving has no light to fade")
        // Plugged in again from rest, then unplugged at rest: leaving from rest, the pulse runs on under the fade.
        run.change(toCharging: true, nowMs: 1000, level: 55)
        XCTAssertEqual(run.from, 0)
        run.change(toCharging: false, nowMs: 5000, level: 55)
        XCTAssertEqual(run.from, 1)
        XCTAssertEqual(run.durationMs, 360)
        XCTAssertEqual(run.parts(5100, level: 55)?.holdPulse, false)
    }

    func testTheBayLightCarriesIntoALeaving() {
        var run = T.Run()
        run.change(toCharging: true, nowMs: 1000, level: 55)
        // Unplugged while the bay's light fades (.275 lit): the leaving starts from that light and drains it.
        run.change(toCharging: false, nowMs: 1910, level: 55)
        XCTAssertEqual(run.parts(1910, level: 55)?.fill ?? -1, 0.275, accuracy: 1e-9)
        // p .85 (54 ms of 360): half drained (FADE at .5), and .85 of the way left.
        XCTAssertEqual(run.parts(1964, level: 55)?.fill ?? -1, 0.1375, accuracy: 1e-9)
        XCTAssertEqual(run.parts(2018, level: 55)?.fill ?? -1, 0, accuracy: 1e-9)
    }

    func testSettlingEndsItAtOnce() {
        var run = T.Run()
        run.change(toCharging: true, nowMs: 0, level: 55)
        run.settle()
        XCTAssertNil(run.parts(100, level: 55))
        XCTAssertFalse(run.moving(100))
        XCTAssertEqual(run.litNow(100, level: 55), 0)
        // A change after a settle starts from rest.
        run.change(toCharging: false, nowMs: 200, level: 55)
        XCTAssertEqual(run.from, 1)
    }

    // MARK: Widgets' takeover (styleWidgets, showAnimated's WIDGETS_ durations)

    func testWidgetsTakeoverParts() {
        XCTAssertEqual(T.WIDGETS_IN_MS, 600)
        XCTAssertEqual(T.WIDGETS_OUT_MS, 300)
        // It opens over p 0 to .45 (half at .225), before its parts arrive.
        XCTAssertEqual(T.widgetsHeight(0), 0)
        XCTAssertEqual(T.widgetsHeight(0.225), 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.widgetsHeight(0.45), 1)
        let closed = T.widgets(0, into: true, level: 55, fill: T.Fill())
        XCTAssertEqual(closed.height, 0)
        XCTAssertEqual(closed.whole, 0)
        XCTAssertEqual(closed.stage, 0)
        XCTAssertEqual(closed.percent, 0)
        XCTAssertEqual(closed.rows, 0)
        XCTAssertEqual(closed.plug, 0)
        let open = T.widgets(1, into: true, level: 55, fill: T.Fill())
        XCTAssertEqual(open.height, 1)
        XCTAssertEqual(open.whole, 1)
        XCTAssertEqual(open.stage, 1)
        XCTAssertEqual(open.percent, 1)
        XCTAssertEqual(open.glow, 1)
        XCTAssertEqual(open.line, 1)
        XCTAssertEqual(open.rows, 1)
        XCTAssertEqual(open.plug, 1)
        XCTAssertNil(open.charge)
        XCTAssertEqual(open.fill, 0.55, accuracy: 1e-12)
        // Each part's own share, half way through it.
        let f = T.Fill()
        XCTAssertEqual(T.widgets(0.175, into: true, level: 55, fill: f).whole, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.widgets(0.34, into: true, level: 55, fill: f).stage, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.widgets(0.5, into: true, level: 55, fill: f).percent, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.widgets(0.6, into: true, level: 55, fill: f).glow, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.widgets(0.45, into: true, level: 55, fill: f).line, 0.5, accuracy: 1e-9)
        XCTAssertEqual(T.widgets(0.725, into: true, level: 55, fill: f).rows, 0.5, accuracy: 1e-9)
        XCTAssertNil(T.widgets(0.5, into: false, level: 55, fill: f).charge, "no dash runs while it closes")
    }

    func testWidgetsTakeoverOverTime() {
        var run = T.Run()
        XCTAssertNil(run.widgetsParts(0, level: 55))
        run.change(toCharging: true, nowMs: 1000, level: 55, inMs: T.WIDGETS_IN_MS, outMs: T.WIDGETS_OUT_MS)
        XCTAssertEqual(run.durationMs, 600)
        XCTAssertEqual(run.widgetsParts(1300, level: 55)?.height ?? -1, T.widgetsHeight(0.5), accuracy: 1e-12)
        XCTAssertEqual(run.widgetsParts(1300, level: 55)?.holdPulse, true)
        // Opened: at rest but the bay's light fading, as Clean's.
        let opened = run.widgetsParts(1600, level: 55)
        XCTAssertEqual(opened?.height, 1)
        XCTAssertEqual(opened?.fill ?? -1, 0.55, accuracy: 1e-9)
        XCTAssertEqual(run.endMs, 2300)
        XCTAssertNil(run.widgetsParts(2300, level: 55))
        // Unplugged at rest: it closes in 300 ms; turned back half way, in half that.
        run.change(toCharging: false, nowMs: 5000, level: 55, inMs: T.WIDGETS_IN_MS, outMs: T.WIDGETS_OUT_MS)
        XCTAssertEqual(run.durationMs, 300)
        run.change(toCharging: true, nowMs: 5150, level: 55, inMs: T.WIDGETS_IN_MS, outMs: T.WIDGETS_OUT_MS)
        XCTAssertEqual(run.from, 0.5, accuracy: 1e-12)
        XCTAssertEqual(run.durationMs, 300)
    }
}
