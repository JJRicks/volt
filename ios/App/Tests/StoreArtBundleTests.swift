// The built app's scooter pictures (Config/scooter-art.sh's build phase): the bundle says which set it holds, holds
// exactly that set, and a store-flavour build (VOLT_STORE_ART=1) holds no NAVEE photo. The default suite checks the photo
// build; run this class on a store build to prove the store flavour (store-art/README.md).
import XCTest
import VoltKit
@testable import Volt

final class StoreArtBundleTests: XCTestCase {
    /// The repository's folders, read from the simulator through the Mac's file system.
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../..").standardizedFileURL

    private func webps(_ dir: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where name.hasSuffix(".webp") {
            out[name] = try Data(contentsOf: dir.appendingPathComponent(name))
        }
        return out
    }

    func testTheBundleHoldsTheSetItNames() throws {
        let mark = Bundle.main.object(forInfoDictionaryKey: "VoltScooterArt") as? String
        XCTAssertTrue(mark == "photos" || mark == "drawings", "the build phase marks the app (\(mark ?? "nil"))")
        XCTAssertEqual(ScooterArt.bundled.rawValue, mark)
        let bundled = try webps(Bundle.main.bundleURL)
        XCTAssertEqual(bundled.count, 57, "every scooter picture")
        let photosDir = Self.root.appendingPathComponent("res/drawable-nodpi")
        guard FileManager.default.fileExists(atPath: photosDir.path) else { throw XCTSkip("the repository isn't readable here") }
        let photos = try webps(photosDir)
        let set = ScooterArt.bundled == .drawings ? try webps(Self.root.appendingPathComponent("store-art/res/drawable-nodpi")) : photos
        XCTAssertEqual(bundled, set, "exactly the \(ScooterArt.bundled.rawValue)")
        if ScooterArt.bundled == .drawings {
            let leaked = bundled.filter { _, data in photos.values.contains(data) }.keys.sorted()
            XCTAssertEqual(leaked, [], "no NAVEE photo in the store flavour")
        }
    }

    func testTheFoldedStillsUseTheirSetsRows() {
        let st3 = ChargeFolded.forKey("st3pro", art: ScooterArt.bundled)
        XCTAssertEqual(st3?.tyreY, ScooterArt.bundled == .drawings ? 471 : 474)
        XCTAssertEqual(ChargePictureKind.forKey("st3pro"), .folded("st3pro"), "the cut-out is its table's size")
        XCTAssertEqual(ChargePictureKind.forKey("ut5max"), .wire("ut5max"))
    }
}
