// Clean Home's charging stage (DashboardScreen.ChargingHero.onMeasure, Clean): which picture a model gets
// (ChargePicture.create), that every bundled cut-out loads at its table's size, and where the stage's parts go for the
// charging picture, the model's photo, and a model with neither, on the iPhone 14's top area.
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
}
