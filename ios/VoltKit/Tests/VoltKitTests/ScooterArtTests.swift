// The charging pictures' geometry per picture set (ScooterArt): the photos keep Android's tables; the store flavour's
// drawings use the rows re-measured on them (store-art/tools/measure-geometry.py).
import XCTest
@testable import VoltKit

final class ScooterArtTests: XCTestCase {
    func testTheBuiltAppsMarkPicksTheSet() {
        XCTAssertEqual(ScooterArt.named("drawings"), .drawings)
        XCTAssertEqual(ScooterArt.named("photos"), .photos)
        XCTAssertEqual(ScooterArt.named(nil), .photos, "an app without the mark is a photo build")
        XCTAssertEqual(ScooterArt.named("1"), .photos)
    }

    func testThePhotosKeepAndroidsFoldedTable() {
        for m in ChargeFolded.all() {
            XCTAssertEqual(ChargeFolded.forKey(m.key, art: .photos), m, m.key)
        }
        XCTAssertNil(ChargeFolded.forKey("st3", art: .photos))
        XCTAssertNil(ChargeFolded.forKey(nil, art: .drawings))
    }

    func testTheDrawingsUseTheirOwnTyreRows() {
        let rows = ["st3pro": 471, "n65i": 350, "n65iii": 521]
        for m in ChargeFolded.all() {
            let d = ChargeFolded.forKey(m.key, art: .drawings)
            XCTAssertEqual(d?.width, m.width, m.key)
            XCTAssertEqual(d?.height, m.height, m.key)
            XCTAssertEqual(d?.tyreY, rows[m.key] ?? m.tyreY, m.key)
        }
        XCTAssertNil(ChargeFolded.forKey("ut5max", art: .drawings), "the wire models have no folded picture")
    }

    func testTheDrawingsTyresStandWhereThePhotosDo() {
        // Placed by its own row, the drawing's tyres stand on the same floor as the photo's.
        let photo = ChargeFolded.ST3_PRO, drawing = ChargeFolded.forKey("st3pro", art: .drawings)!
        let a = ChargeFolded.place(photo, 360, 200, 1), b = ChargeFolded.place(drawing, 360, 200, 1)
        XCTAssertEqual(a.top + Float(photo.tyreY) * a.scale, 200, accuracy: 1e-3)
        XCTAssertEqual(b.top + Float(drawing.tyreY) * b.scale, 200, accuracy: 1e-3)
        XCTAssertGreaterThan(b.top, a.top, "the drawing's tyres sit 3 px higher in its picture, so it draws lower")
    }

    func testBothSetsShareTheWireTable() {
        for m in ChargeWireModels.all() {
            for art in ScooterArt.allCases {
                let d = ChargeWireModels.forKey(m.key, art: art)
                XCTAssertEqual(d?.wire, m.wire, m.key)
                XCTAssertEqual(d?.cells, m.cells, m.key)
                XCTAssertEqual(d?.width, m.width, m.key)
                XCTAssertEqual(d?.height, m.height, m.key)
                XCTAssertEqual(d?.tyreGapDp, m.tyreGapDp, m.key)
            }
        }
        XCTAssertNil(ChargeWireModels.forKey("gt3max", art: .drawings))
    }
}
