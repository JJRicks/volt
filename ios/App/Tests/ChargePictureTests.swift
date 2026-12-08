// Clean Home's charging stage (DashboardScreen.ChargingHero.onMeasure, Clean): which picture a model gets
// (ChargePicture.create), that every bundled cut-out loads at its table's size, and where the stage's parts go for the
// charging picture, the model's photo, and a model with neither, on the iPhone 14's top area.
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class ChargePictureTests: XCTestCase {
    /// The iPhone 14 (390 x 844): TopArea's 342 pt area, the content 358 pt wide; the line, its short form and the
    /// readings row at default text.
    private let area: CGFloat = 342, width: CGFloat = 358, line: CGFloat = 26, short: CGFloat = 26, readings: CGFloat = 88
    private let percentFull: CGFloat = 60

    private func plan() -> ChargingFit.Plan {
        ChargingFit.plan(Int(area), Int(line), Int(short), PercentFont.height(percentFull), Int(readings), 1, keepLine: false)
    }

    func testEachModelGetsAndroidsPicture() {
        XCTAssertEqual(ChargePictureKind.forKey("ut5max"), .wire("ut5max"), "the UT5 MAX: the animated wire picture")
        XCTAssertEqual(ChargePictureKind.forKey("ut5ultrax"), .wire("ut5ultrax"))
        XCTAssertEqual(ChargePictureKind.forKey("gt3max"), .folded("gt3max"), "the GT3 Max: its folded still")
        XCTAssertNil(ChargePictureKind.forKey("nt5max"), "a model with neither keeps its photo")
        XCTAssertNil(ChargePictureKind.forKey(nil))
        XCTAssertEqual(ChargePictureKind.wire("ut5max").shade, ChargePercentShade.HALO)
        XCTAssertEqual(ChargePictureKind.folded("gt3max").shade, ChargePercentShade.CUTOFF)
    }

    func testEveryCutOutShipsAtItsTablesSize() {
        for m in ChargeWireModels.all() {
            XCTAssertNotNil(ChargePictureAsset.image(m.key + "_charge", m.width, m.height), m.key)
        }
        for m in ChargeFolded.all() {
            XCTAssertNotNil(ChargePictureAsset.image(m.key + "_folded", m.width, m.height), m.key)
        }
        XCTAssertNil(ChargePictureAsset.image("ut5max_charge", 1, 1), "a cut-out of another size than its table is refused")
    }

    /// Over the wire picture: the percentage and the picture as ChargePictureFit.cleanSlot sizes them, the tyres the
    /// prototype's gap above the 8 pt track, the halo behind the number and the glow under the tyres.
    func testTheWirePictureIsSizedWithThePercentage() {
        let plan = plan()
        XCTAssertTrue(plan.line && plan.photo && plan.track, "the 14's area has room for the line, the picture and the track")
        let s = StageLayout.make(plan, area: area, width: width, percentFull: percentFull, growth: 1, picture: .wire("ut5max"), photo: true,
                                 lineHeight: line, shortHeight: short, readingsHeight: readings)
        let stage = CGFloat(plan.stageHeight)
        let floor = (stage - 4 - CGFloat(8 + ChargeWireModels.UT5_MAX.tyreGapDp)).rounded()
        XCTAssertEqual(s.floor, floor)
        let fit = ChargePictureFit.cleanSlot(Int(area) - plan.kept, Int(line), Int(short), PercentFont.height(percentFull), Int(readings),
                                             Float(width), Float(stage - floor), 10, 0, PercentFont.baselineShare(percentFull),
                                             Float(percentFull), 1, 1, 1).fit
        XCTAssertEqual(s.box, CGFloat(fit.box))
        XCTAssertEqual(s.percentSize, CGFloat(fit.text))
        XCTAssertGreaterThan(s.box, 100, "a picture the width allows, not a sliver")
        XCTAssertLessThanOrEqual(s.percentSize, percentFull, "never larger than its full size")
        XCTAssertGreaterThanOrEqual(s.drop, 0)
        XCTAssertEqual(s.percentTop, -10 + s.drop, "lifted 10 into the line's gap, then down onto its picture")
        XCTAssertEqual(s.shade, ChargePercentShade.HALO)
        XCTAssertEqual(s.trackFoot, stage, "the track at the stage's foot")
        XCTAssertNotNil(s.glow)
        XCTAssertEqual(s.photoSide, 0, "the picture, not the photo")
    }

    func testTheFoldedStillGetsTheCutOff() {
        let s = StageLayout.make(plan(), area: area, width: width, percentFull: percentFull, growth: 1, picture: .folded("gt3max"), photo: true,
                                 lineHeight: line, shortHeight: short, readingsHeight: readings)
        XCTAssertEqual(s.shade, ChargePercentShade.CUTOFF)
        XCTAssertGreaterThan(s.box, 0)
        // At full size the still is 80% of the stage's width (ChargeFolded.place).
        let at = ChargeFolded.place(ChargeFolded.GT3_MAX, Int(width), Float(s.floor), 1)
        XCTAssertEqual(Double(at.scale), 0.8 * Double(width) / 1100, accuracy: 1e-4)
    }

    /// "Every other model keeps its photo": a square from the stage's top down to the wheels, the number at the top.
    func testAModelWithoutAPictureKeepsItsPhoto() {
        let plan = plan()
        let s = StageLayout.make(plan, area: area, width: width, percentFull: percentFull, growth: 1, picture: nil, photo: true,
                                 lineHeight: line, shortHeight: short, readingsHeight: readings)
        XCTAssertEqual(s.photoSide, min(CGFloat(plan.photoHeight), width))
        XCTAssertEqual(s.photoTop, CGFloat(plan.photoHeight) - s.photoSide)
        XCTAssertEqual(s.percentTop, 0)
        XCTAssertEqual(s.percentSize, percentFull * CGFloat(plan.percentScale))
        XCTAssertEqual(s.shade, ChargePercentShade.NONE)
        XCTAssertNotNil(s.glow)
        XCTAssertEqual(s.box, 0)
    }

    /// No photo at all: the percentage and the track centred together (ChargingFit.noPhotoTop), no glow.
    func testAModelWithoutAPhotoCentresThePercentageAndTheTrack() {
        let plan = plan()
        let s = StageLayout.make(plan, area: area, width: width, percentFull: percentFull, growth: 1, picture: nil, photo: false,
                                 lineHeight: line, shortHeight: short, readingsHeight: readings)
        let height = PercentFont.height(percentFull), under = 19
        let top = ChargingFit.noPhotoTop(plan.stageHeight, height, under)
        XCTAssertGreaterThan(top, 0)
        XCTAssertEqual(s.percentTop, CGFloat(top))
        XCTAssertEqual(s.trackFoot, CGFloat(top + height + under))
        XCTAssertEqual(CGFloat(plan.stageHeight) - s.trackFoot, CGFloat(top), accuracy: 1, "as much room under the track as over the number")
        XCTAssertNil(s.glow)
    }

    /// The glow breathes while charging shows (4.4 s with a picture, between 0.74 and 0.88; 3.2 s over the photo) and
    /// rests otherwise.
    func testTheGlowBreathes() {
        let picture = StageLayout.Glow(centre: .zero, rx: 10, ry: 4, picture: true)
        XCTAssertEqual(picture.alpha(nil), 0.85)
        XCTAssertEqual(picture.alpha(0), 0.88, accuracy: 1e-6)
        XCTAssertEqual(picture.alpha(2.2), 0.74, accuracy: 1e-6)
        let photo = StageLayout.Glow(centre: .zero, rx: 10, ry: 4, picture: false)
        XCTAssertEqual(photo.alpha(nil), 1)
        XCTAssertEqual(photo.alpha(1.6), 0.72, accuracy: 1e-6)
    }
    /// A frame of the wire picture's moving layer, drawn into a bitmap (RGBA bytes).
    private func frame(_ drawing: ChargeWireDrawing) -> [UInt8] {
        let w = 420, h = 300
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 1, y: -1)
            drawing.drawLive(ctx, layerWidth: CGFloat(w))
        }
        return bytes
    }

    private func wireDrawing() throws -> ChargeWireDrawing {
        let m = ChargeWireModels.UT5_MAX
        let cut = try XCTUnwrap(ChargePictureAsset.image(m.key + "_charge", m.width, m.height))
        let drawing = ChargeWireDrawing(model: m, cut: cut, dark: true)
        _ = drawing.place(width: 358, floor: 220, box: 160, edge: .nan)
        return drawing
    }

    /// #760 F04: with Reduce Motion (the picture not running) the moving layer draws nothing, whatever the power or the
    /// time: the still picture, as ChargeWireView.drawLive draws it at rest. Running, the pulses move.
    func testReduceMotionDrawsTheStillPicture() throws {
        #if DEBUG
        ChargePictureTour.seconds = nil
        ChargePictureTour.watts = nil
        #endif
        let drawing = try wireDrawing()
        drawing.running = false
        drawing.watts = 60
        let first = frame(drawing)
        Thread.sleep(forTimeInterval: 0.4)
        drawing.watts = 400
        let second = frame(drawing)
        XCTAssertEqual(first, second, "the same frame at another power and time")
        XCTAssertTrue(first.allSatisfy { $0 == 0 }, "nothing moving over the baked picture")
        drawing.running = true
        let a = frame(drawing)
        Thread.sleep(forTimeInterval: 0.4)
        let b = frame(drawing)
        XCTAssertNotEqual(a, b, "running, the pulses move")
    }

    /// Plug in's arrival on the wire picture (ChargeWireView.arrival): resting, the bay lights to its share and a dash
    /// runs in along the cable, each drawing over the still picture; the cable past the cut-out is hidden from its right
    /// edge to where it has been drawn in from the screen's edge (all of it at plug 0, none at 1).
    func testPlugInsArrivalDraws() throws {
        #if DEBUG
        ChargePictureTour.seconds = nil
        #endif
        let drawing = try wireDrawing()
        drawing.running = false
        XCTAssertTrue(frame(drawing).allSatisfy { $0 == 0 }, "at rest, nothing")
        drawing.arrival = ChargeArrival(plug: 1, charge: nil, fill: 0.5)
        let lit = frame(drawing)
        XCTAssertTrue(lit.contains { $0 != 0 }, "the bay lit half way")
        drawing.arrival = ChargeArrival(plug: 1, charge: nil, fill: 1)
        XCTAssertGreaterThan(frame(drawing).filter { $0 != 0 }.count, lit.filter { $0 != 0 }.count, "the whole bay lights more")
        drawing.arrival = ChargeArrival(plug: 1, charge: 0.5, fill: 0)
        XCTAssertTrue(frame(drawing).contains { $0 != 0 }, "the dash on the cable")

        let place = drawing.placement
        let cutRight = CGFloat(place.left) + CGFloat(drawing.model.width) * CGFloat(place.scale)
        drawing.arrival = ChargeArrival(plug: 1, charge: nil, fill: 0)
        XCTAssertNil(drawing.plugBand(layerWidth: 420), "all of the cable shows")
        drawing.arrival = ChargeArrival(plug: 0, charge: nil, fill: 0)
        let none = try XCTUnwrap(drawing.plugBand(layerWidth: 420))
        XCTAssertEqual(none.lowerBound, cutRight, accuracy: 1e-6)
        XCTAssertGreaterThanOrEqual(none.upperBound, 420, "hidden to past the layer's edge")
        drawing.arrival = ChargeArrival(plug: 0.5, charge: nil, fill: 0)
        let half = try XCTUnwrap(drawing.plugBand(layerWidth: 420))
        XCTAssertEqual(half.upperBound - cutRight, (none.upperBound - cutRight) / 2, accuracy: 1e-6, "half drawn in from the edge")
    }

    /// The pulses and the glow run only while charging shows, motion is allowed and the stage is on screen (#760 F04, F07).
    func testThePictureRunsOnlyOnScreenWithMotion() {
        XCTAssertTrue(ChargingHero.runs(animates: true, reduceMotion: false, onScreen: true))
        XCTAssertFalse(ChargingHero.runs(animates: true, reduceMotion: true, onScreen: true), "Reduce Motion rests it")
        XCTAssertFalse(ChargingHero.runs(animates: true, reduceMotion: false, onScreen: false), "scrolled away, it rests")
        XCTAssertFalse(ChargingHero.runs(animates: false, reduceMotion: false, onScreen: true), "not charging on screen")
        let screen = CGSize(width: 390, height: 844)
        XCTAssertTrue(ChargingHero.visible(CGRect(x: 16, y: 300, width: 358, height: 200), screen: screen))
        XCTAssertTrue(ChargingHero.visible(CGRect(x: 16, y: -150, width: 358, height: 200), screen: screen), "partly scrolled up: still on screen")
        XCTAssertFalse(ChargingHero.visible(CGRect(x: 16, y: -260, width: 358, height: 200), screen: screen), "scrolled past")
        XCTAssertTrue(ChargingHero.visible(CGRect(x: 16, y: -260, width: 358, height: 200), screen: .zero), "an unknown screen counts as on")
    }

    /// #760 F05: the display link runs only while wanted and in a window; leaving the window invalidates it, and its
    /// weak target never keeps a dropped view alive.
    func testTheDisplayLinkLeavesWithItsWindow() {
        let view = ChargeLiveView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        view.run(true)
        XCTAssertFalse(view.linked, "no window: no link")
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        window.addSubview(view)
        XCTAssertTrue(view.linked)
        view.removeFromSuperview()
        XCTAssertFalse(view.linked, "out of the window: invalidated")
        window.addSubview(view)
        XCTAssertTrue(view.linked, "back in the window while still wanted")
        view.run(false)
        XCTAssertFalse(view.linked)
        weak var dropped: ChargeLiveView?
        autoreleasepool {
            let other = ChargeLiveView(frame: .zero)
            window.addSubview(other)
            other.run(true)
            dropped = other
            other.removeFromSuperview()
        }
        XCTAssertNil(dropped, "a dropped view goes, link and all")
    }
    /// #760 r1 F02: the pair stays side by side unless a caption's longest word can't fit a paired tile at its least size
    /// (then the pair stacks rather than break the word).
    func testPairedCaptionsNeverBreakAWord() throws {
        XCTAssertTrue(ChargingHero.wordsFit(["Power", "To 80%"], width: 140, size: 12 * 0.85))
        XCTAssertFalse(ChargingHero.wordsFit(["Ladeleistungsanzeige"], width: 60, size: 30 * 0.85), "one long word, large text")
        XCTAssertTrue(ChargingHero.wordsFit(["Time to full"], width: 60, size: 12), "words wrap between them, each fits")
        // #786 P3: the caption never shrinks, so a word measured at full size decides, and the time tile's caption has
        // the dots beside it. Widths from the word itself, so the font's metrics don't matter.
        let font = try XCTUnwrap(UIFont(name: Saira.Weight.regular.rawValue, size: 16), "Saira is bundled")
        let word = ("Oplaadtijd" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertFalse(ChargingHero.captionsFit(power: ["Oplaadtijd"], time: [], inner: word * 0.9, dots: false, size: 16),
                       "a word that fits only at 0.85 stacks the pair")
        XCTAssertTrue(ChargingHero.captionsFit(power: ["Oplaadtijd"], time: [], inner: word + 1, dots: false, size: 16))
        // The time tile's caption: beside the row's gaps, and the dots with two readings (#790 r1 P3).
        for dots in [false, true] {
            let room = TimeCaptionLayout.room(dots: dots)
            XCTAssertFalse(ChargingHero.captionsFit(power: [], time: ["Oplaadtijd"], inner: word + room - 1, dots: dots, size: 16),
                           "the row's gaps\(dots ? " and dots" : "") leave too little")
            XCTAssertTrue(ChargingHero.captionsFit(power: [], time: ["Oplaadtijd"], inner: word + room + 1, dots: dots, size: 16))
        }
    }

    /// #790 r1 P3: the room captionsFit leaves for the time tile's gaps and dots is the laid-out one. The same row is laid
    /// out at a fixed width with a caption that takes all it can, and the caption's slot is measured.
    @MainActor func testTheTimeCaptionsRoomIsTheLaidOutOne() {
        final class Box { var width: CGFloat = -1 }
        for dots in [false, true] {
            let box = Box()
            let probe = Color.clear.frame(maxWidth: .infinity, minHeight: 10, maxHeight: 10)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { box.width = $0 }
                .layoutPriority(1)
            let row = TimeCaptionRow(caption: probe, dots: dots, current: 0).frame(width: 200)
            let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
            w.rootViewController = UIHostingController(rootView: row)
            w.makeKeyAndVisible()
            // Until laid out (a fixed second can run out on a loaded runner); 30 s only bounds a hang.
            XCTAssertTrue(MainQueueWait.until { box.width >= 0 }, "laid out")
            XCTAssertEqual(200 - box.width, TimeCaptionLayout.room(dots: dots), accuracy: 0.5, dots ? "two readings" : "one reading")
            w.isHidden = true
        }
    }

    /// #760 r2: a large sheet or a full-screen presentation covers Home (the picture rests behind it); a medium sheet or a
    /// popover doesn't.
    func testWhatCoversHome() {
        let full = UIViewController()
        full.modalPresentationStyle = .fullScreen
        XCTAssertTrue(CoverProbeView.covers(full))
        let large = UIViewController()
        large.modalPresentationStyle = .pageSheet
        large.sheetPresentationController?.detents = [.large()]
        XCTAssertTrue(CoverProbeView.covers(large))
        let medium = UIViewController()
        medium.modalPresentationStyle = .pageSheet
        medium.sheetPresentationController?.detents = [.medium(), .large()]
        XCTAssertFalse(CoverProbeView.covers(medium), "a medium sheet leaves Home's top in sight")
        let popover = UIViewController()
        popover.modalPresentationStyle = .popover
        XCTAssertFalse(CoverProbeView.covers(popover))
        XCTAssertFalse(CoverProbeView.covered(UIViewController()), "nothing presented")
    }

    /// #753's keep-on lines under the readings: as Android's keep-on line, they show only where they cost the area
    /// nothing but some of the stage's height (ChargingFit.extraFits); else they take no room.
    func testKeepOnLinesShowOnlyWhereTheyCostJustStageHeight() {
        func without(_ area: Int) -> ChargingFit.Plan { ChargingFit.plan(area, 30, 30, 96, 70, 1, keepLine: false) }
        func fit(_ area: Int) -> (plan: ChargingFit.Plan, below: Bool) {
            ChargingHero.fit(with: ChargingFit.plan(area, 30, 30, 96, 110, 1, keepLine: false), without: without(area))
        }
        XCTAssertTrue(fit(600).below, "room to spare: the lines show")
        XCTAssertEqual(fit(600).plan.stageHeight, without(600).stageHeight - 40, "and the stage gives up their height")
        let tight = (60...600).first { !fit($0).below }
        XCTAssertNotNil(tight, "somewhere they'd cost more than stage height")
        if let tight {
            XCTAssertEqual(fit(tight).plan.stageHeight, without(tight).stageHeight, "there they take no room")
            XCTAssertEqual(fit(tight).plan.percent, without(tight).percent)
        }
    }

    // MARK: Widgets' stage (DashboardScreen.ChargingHero.onMeasure, not clean)

    /// The wire picture on Widgets: ChargePictureFit.widgets with the 1.0x size Android uses (full over at least 1), the
    /// stage its floor plus the charge bar's 20 pt foot, the percentage on the picture no larger than its own size, and
    /// the bar 48 to 96 pt tall at the foot; phone and Fold-cover widths alike.
    func testWidgetsPictureStage() throws {
        for w: CGFloat in [343, 361, 408, 411] {
            let s = try XCTUnwrap(WidgetsStage.picture(width: w, percentFull: percentFull, growth: 1, kind: .wire("ut5max")))
            let fit = ChargePictureFit.widgets(Float(w), PercentFont.baselineShare(percentFull), Float(percentFull), Float(percentFull), 1, 1)
            XCTAssertEqual(s.floor, CGFloat(fit.floor).rounded(), "\(w)")
            XCTAssertEqual(s.height, s.floor + CGFloat(ChargePictureFit.WIDGETS_FOOT_DP), "\(w)")
            XCTAssertEqual(s.percentSize, CGFloat(fit.text), "\(w)")
            XCTAssertLessThanOrEqual(s.percentSize, percentFull, "\(w)")
            XCTAssertGreaterThan(s.box, 0)
            XCTAssertNotNil(s.glow, "the floor glow under the picture")
            XCTAssertEqual(WidgetsStage.barHeight(s.height), max(48, min(96, s.height)))
        }
        // Smaller text than 1.0x: its 1.0x size is still the full one (max(1, sizeGrowth)), as Android's.
        let small = try XCTUnwrap(WidgetsStage.picture(width: 361, percentFull: percentFull * 0.85, growth: 0.85, kind: .wire("ut5max")))
        let fit = ChargePictureFit.widgets(361, PercentFont.baselineShare(percentFull * 0.85), Float(percentFull * 0.85),
                                           Float(percentFull * 0.85), 0.85, 1)
        XCTAssertEqual(small.percentSize, CGFloat(fit.text))
    }

    /// No picture: the stage 236 pt (Android's least height), the photo 196 pt tall with 20 under it and the glow on the
    /// bar's line (0.42 of the width, 34 tall); no photo either: the bar's own least height.
    func testWidgetsPhotoStage() throws {
        let s = WidgetsStage.photo(width: 361, photo: true)
        XCTAssertEqual(s.photoHeight, 196)
        XCTAssertEqual(s.height, 236)
        let glow = try XCTUnwrap(s.glow)
        XCTAssertEqual(glow.centre.x, 180.5, accuracy: 0.01)
        XCTAssertEqual(glow.centre.y, 236 - 18)
        XCTAssertEqual(glow.rx, 361 * 0.42, accuracy: 0.01)
        XCTAssertEqual(glow.ry, 34)
        let none = WidgetsStage.photo(width: 361, photo: false)
        XCTAssertEqual(none.height, 48)
        XCTAssertNil(none.glow)
        XCTAssertEqual(none.photoHeight, 0)
    }

    /// #848 r1: the takeover's clip changing (its opening ending, editing starting or stopping) keeps the hero's identity:
    /// its state lives on (nothing made again), and at rest the clip reaches past the frame while moving it is the frame.
    @MainActor
    func testTheTakeoverClipKeepsTheHeroAcrossItsChanges() {
        let flag = ClipFlag()
        ClipProbe.made = 0
        ClipProbe.drawn = 0
        let host = UIHostingController(rootView: ClipHolder(flag: flag))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 400))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        ClipProbe.awaitDrawn(after: 0)
        XCTAssertEqual(ClipProbe.made, 1)
        // Each flip is drawn before the next: a fixed 0.1 s could pass without a redraw on a loaded runner, and then a
        // hero made again would go unseen (a false pass).
        for on in [false, true, false, true] {
            let drawn = ClipProbe.drawn
            flag.on = on
            ClipProbe.awaitDrawn(after: drawn)
        }
        XCTAssertEqual(ClipProbe.made, 1, "the hero was never made again")
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        XCTAssertEqual(TakeoverClip.Bounds(bounded: true).path(in: rect).boundingRect, rect)
        XCTAssertTrue(TakeoverClip.Bounds(bounded: false).path(in: rect).boundingRect.contains(CGRect(x: -5_000, y: -5_000, width: 10_000, height: 10_000)))
    }

    /// The wait above, in a forced order: the holder goes on screen only after 0.5 s, past the fixed 0.2 s the test
    /// used to allow (which then read no hero at all, as on the loaded runner). The wait sees the first draw whenever it
    /// comes, and a flip published late is drawn before the next is checked.
    @MainActor
    func testTheClipWaitHoldsForALateDraw() {
        let flag = ClipFlag()
        ClipProbe.made = 0
        ClipProbe.drawn = 0
        let host = UIHostingController(rootView: ClipHolder(flag: flag))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 400))
        defer { window.isHidden = true; window.rootViewController = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            window.rootViewController = host
            window.makeKeyAndVisible()
        }
        XCTAssertEqual(ClipProbe.drawn, 0, "not on screen yet")
        ClipProbe.awaitDrawn(after: 0)
        XCTAssertEqual(ClipProbe.made, 1)
        let drawn = ClipProbe.drawn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { flag.on = false }
        ClipProbe.awaitDrawn(after: drawn)
        XCTAssertFalse(flag.on, "the late flip is what was drawn")
        XCTAssertEqual(ClipProbe.made, 1)
    }
}

private final class ClipFlag: ObservableObject { @Published var on = true }
private final class ClipProbe: ObservableObject {
    @MainActor static var made = 0
    /// How many times the holder's body has been drawn: a flip is on screen once this has moved past its count before.
    @MainActor static var drawn = 0
    @MainActor init() { ClipProbe.made += 1 }

    /// Runs the main queue until the holder has been drawn past `count` times, 30 s at most (a ceiling, not a budget:
    /// the slow suite's fixed 0.2 s ran out before the first draw, Dec 5 2026; GitHub run 47549229353).
    @MainActor static func awaitDrawn(after count: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(MainQueueWait.until { drawn > count }, "drawn", file: file, line: line)
    }
}
private struct ClipProbeView: View {
    @StateObject private var probe = ClipProbe()
    var body: some View { Color.red.frame(height: 100) }
}
private struct ClipHolder: View {
    @ObservedObject var flag: ClipFlag
    var body: some View {
        ClipProbe.drawn += 1
        return ClipProbeView().modifier(TakeoverClip(on: flag.on))
    }
}
