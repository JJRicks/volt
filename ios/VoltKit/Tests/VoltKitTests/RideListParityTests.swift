// Replays the rides list's golden cases (ios/Parity/rides-list-v1.json, written from Volt's Java by
// tests/ParityExportRideList.java): All rides' route thumbnails (RidesScreen.readThumb's outline of a phone journal, bit
// for bit, and RouteThumb's drawing in its 52 x 40 square) and the count line's stored size (storageSize,
// updateHistoryCount). Every string and float matches exactly.
import Foundation
import XCTest
@testable import VoltKit

final class RideListParityTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-list-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testRouteThumbnailsMatchJava() throws {
        let journals = try Parity.load("rides-list-v1.json")["journals"] as! [[String: Any]]
        XCTAssertEqual(journals.count, 10)
        var floats = 0
        for journal in journals {
            let name = journal["name"] as! String
            let url = folder.appendingPathComponent(name + "-phone.csv")
            try Data((journal["journal"] as! String).utf8).write(to: url)
            let outline = RouteThumbnail.read(url)
            let expected = (journal["outline"] as! [NSNumber]).map { Float(bitPattern: UInt32(truncatingIfNeeded: $0.int64Value)) }
            XCTAssertEqual(outline.map(\.bitPattern), expected.map(\.bitPattern), name)
            floats += expected.count
            let drawing = journal["drawing"] as! [String: Any]
            let points = (drawing["points"] as? [Any] ?? []).map { Parity.double($0)! }
            switch (drawing["kind"] as! String, RouteThumbnail.drawing(outline, width: 52, height: 40, inset: 7)) {
            case ("placeholder", .placeholder): break
            case ("dot", .dot(let x, let y)): XCTAssertEqual([x, y], points, name)
            case ("line", .line(let line)): XCTAssertEqual(line.flatMap { [$0.x, $0.y] }, points, name)
            case (let kind, let got): XCTFail("\(name): Java draws \(kind), Swift \(got)")
            }
        }
        XCTAssertEqual(floats, 498)
    }

    func testStoredSizeAndCountMatchJava() throws {
        let sizes = try Parity.load("rides-list-v1.json")["sizes"] as! [[String: Any]]
        XCTAssertEqual(sizes.count, 21)
        for row in sizes {
            let bytes = (row["bytes"] as! NSNumber).int64Value
            XCTAssertEqual(RideHistoryText.storageSize(bytes), row["size"] as? String, "\(bytes)")
            let counts = row["counts"] as! [String]
            for (i, saved) in [0, 1, 2, 12].enumerated() {
                XCTAssertEqual(RideHistoryText.historyCount(saved, storedBytes: bytes), counts[i], "\(saved) rides, \(bytes) bytes")
            }
        }
    }
}

final class RideListLogicTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("volt-ride-list-logic-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// readThumb: no file, a folder, and a journal over 16 MB are no route; a missing or empty journal too.
    func testUnreadableJournalsAreNoRoute() throws {
        XCTAssertEqual(RouteThumbnail.read(folder.appendingPathComponent("missing-phone.csv")), [])
        XCTAssertEqual(RouteThumbnail.read(folder), [])
        let big = folder.appendingPathComponent("big-phone.csv")
        try Data("GPS,1,1,45.5,-122.6,3,0,0,0\n".utf8).write(to: big)
        XCTAssertEqual(RouteThumbnail.read(big).count, 4, "one fix")
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(RouteThumbnail.maxBytes) + 1)
        try handle.close()
        XCTAssertEqual(RouteThumbnail.read(big), [], "over 16 MB")
        let edge = folder.appendingPathComponent("edge-phone.csv")
        try Data("GPS,1,1,45.5,-122.6,3,0,0,0\n".utf8).write(to: edge)
        let edgeHandle = try FileHandle(forWritingTo: edge)
        try edgeHandle.truncate(atOffset: UInt64(RouteThumbnail.maxBytes))
        try edgeHandle.close()
        XCTAssertEqual(RouteThumbnail.read(edge).count, 4, "exactly 16 MB is read")
    }

    /// RouteThumb's sizes: the 52 x 40 square, 9 corner, 7 inset, 2.2 stroke, 2.5 dot, 18 glyph, 12 to the words.
    func testThumbnailSizesAreAndroids() {
        XCTAssertEqual([RouteThumbnail.width, RouteThumbnail.height, RouteThumbnail.corner, RouteThumbnail.inset,
                        RouteThumbnail.stroke, RouteThumbnail.dot, RouteThumbnail.glyph, RouteThumbnail.wordsGap],
                       [52, 40, 9, 7, 2.2, 2.5, 18, 12])
        XCTAssertEqual(RouteThumbnail.cacheSize, 96)
        XCTAssertEqual(RouteThumbnail.maxPoints, 64)
    }

    /// A wide route fills the width inside the inset and is centred in the height.
    func testDrawingFitsTheInsetAndCentres() {
        // A route twice as wide as tall: width 1, height 0.5, from (0, 0.5) to (1, 0).
        guard case .line(let points) = RouteThumbnail.drawing([1, 0.5, 0, 0.5, 1, 0], width: 52, height: 40, inset: 7) else {
            return XCTFail("a line")
        }
        // Width room 38, height room 26: scale min(38, 52) = 38; height drawn 19, centred: 7 + (26 - 19) / 2 = 10.5.
        XCTAssertEqual(points[0].x, 7, accuracy: 1e-5); XCTAssertEqual(points[0].y, 10.5 + 19, accuracy: 1e-5)
        XCTAssertEqual(points[1].x, 45, accuracy: 1e-5); XCTAssertEqual(points[1].y, 10.5, accuracy: 1e-5)
        XCTAssertEqual(RouteThumbnail.drawing([], width: 52, height: 40, inset: 7), .placeholder)
        XCTAssertEqual(RouteThumbnail.drawing([0, 0, 0, 0, 0, 0], width: 52, height: 40, inset: 7), .dot(x: 26, y: 20))
    }

    /// RidesScreen.bytes: files added up through four folder levels, nothing deeper; a lone file is its size.
    func testStoredBytesAddUpFoursLevels() throws {
        let fm = FileManager.default
        var deep = folder!
        for level in 0..<6 {
            deep = deep.appendingPathComponent("l\(level)", isDirectory: true)
            try fm.createDirectory(at: deep, withIntermediateDirectories: true)
            try Data(count: 100 * (level + 1)).write(to: deep.appendingPathComponent("f"))
        }
        // Folders are listed down to depth 3 (root 0, l0 1, l1 2, l2 3), so l0/f, l1/f and l2/f count; l3 (depth 4) isn't
        // listed.
        XCTAssertEqual(RouteThumbnail.bytes(folder), 100 + 200 + 300)
        XCTAssertEqual(RouteThumbnail.bytes(folder.appendingPathComponent("l0/f")), 100)
        XCTAssertEqual(RouteThumbnail.bytes(folder.appendingPathComponent("nothing")), 0)
    }

    /// RideTotalsView.styled: everything outside the numbers (the space, the unit, the partial mark) takes 11.5 and the
    /// muted colour; show() dashes only an unmeasured period (no rides reads "0.0 mi").
    func testTotalsDistanceSpansAreAndroids() {
        XCTAssertEqual(RideTotals.unitTextSp, 11.5)
        var p = RideTotals.Period()
        p.rides = 2; p.measured = 2; p.km = 19.79
        let miles = RideTotals.shownDistance(p, units: "mi")!
        XCTAssertEqual(miles.text, "12.3 mi")
        XCTAssertEqual(miles.outsideNumbers, [4..<7])
        let dual = RideTotals.shownDistance(p, units: "dual")!
        XCTAssertEqual(dual.text, "12.3 mi / 19.8 km")
        XCTAssertEqual(dual.outsideNumbers, [4..<10, 14..<17])
        p.measured = 1
        let partial = RideTotals.shownDistance(p, units: "km")!
        XCTAssertEqual(partial.text, "≥19.8 km")
        XCTAssertEqual(partial.outsideNumbers, [0..<1, 5..<8])
        p.measured = 0
        XCTAssertNil(RideTotals.shownDistance(p, units: "mi"), "unmeasured: the dash")
        let none = RideTotals.shownDistance(RideTotals.Period(), units: "mi")!
        XCTAssertEqual(none.text, "0.0 mi", "no rides: Android leaves the distance")
    }
}
