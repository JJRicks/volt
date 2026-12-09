// The store flavour's scooter pictures (ios/App/Config/scooter-art.sh): a build with VOLT_STORE_ART=1 bundles our own
// drawings (store-art/res/drawable-nodpi) and none of the NAVEE photos Android bundles (res/drawable-nodpi); every other
// build keeps the photos. The script runs here into temporary folders, and what it copies is compared byte for byte
// with every photo. Runs wherever bash is (macOS, Linux).
#if os(macOS) || os(Linux)
import Foundation
import XCTest

final class StoreArtScriptTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../..").standardizedFileURL
    private static let script = root.appendingPathComponent("ios/App/Config/scooter-art.sh")
    private static let photos = root.appendingPathComponent("res/drawable-nodpi")
    private static let drawings = root.appendingPathComponent("store-art/res/drawable-nodpi")
    private static let sources = root.appendingPathComponent("store-art/svg")
    private var work: URL!

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("volt-store-art-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: work) }

    /// Runs the script into a new folder under the work folder (or `into`), with VOLT_STORE_ART set to `store` (nil: unset).
    @discardableResult
    private func copy(store: String?, into: URL? = nil, plist: URL? = nil) throws -> (status: Int32, dest: URL, out: String) {
        let dest = into ?? work.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [Self.script.path, "--dest", dest.path] + (plist.map { ["--plist", $0.path] } ?? [])
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "VOLT_STORE_ART")
        if let store { env["VOLT_STORE_ART"] = store }
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, dest, String(decoding: data, as: UTF8.self))
    }

    private func webps(_ dir: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: dir.path) where name.hasSuffix(".webp") {
            out[name] = try Data(contentsOf: dir.appendingPathComponent(name))
        }
        return out
    }

    /// Every file in `got` that is byte for byte one of the photos, under any name.
    private func photosIn(_ got: [String: Data]) throws -> [String] {
        let photos = try webps(Self.photos)
        return got.compactMap { name, data in photos.contains { $0.value == data } ? name : nil }.sorted()
    }

    func testTheStoreFlavourCopiesEveryDrawingAndNoPhoto() throws {
        let photos = try webps(Self.photos)
        XCTAssertEqual(photos.count, 57, "Android bundles 57 scooter pictures")
        let r = try copy(store: "1")
        XCTAssertEqual(r.status, 0, r.out)
        let got = try webps(r.dest)
        XCTAssertEqual(Set(got.keys), Set(photos.keys), "one drawing for every photo, under the photo's name")
        XCTAssertEqual(try photosIn(got), [], "no NAVEE photo in a store build")
        XCTAssertEqual(got, try webps(Self.drawings), "the drawings, unchanged")
    }

    func testEveryOtherBuildKeepsThePhotos() throws {
        for store in [nil, "0", ""] {
            let r = try copy(store: store)
            XCTAssertEqual(r.status, 0, r.out)
            XCTAssertEqual(try webps(r.dest), try webps(Self.photos), "VOLT_STORE_ART=\(store ?? "unset") bundles the photos")
        }
    }

    func testSwitchingFlavoursInOneBuildFolderLeavesNoPhoto() throws {
        let dest = work.appendingPathComponent("app", isDirectory: true)
        XCTAssertEqual(try copy(store: "0", into: dest).status, 0)
        XCTAssertEqual(try photosIn(try webps(dest)).count, 57)
        XCTAssertEqual(try copy(store: "1", into: dest).status, 0)
        XCTAssertEqual(try photosIn(try webps(dest)), [], "an incremental store build replaces every photo")
        XCTAssertEqual(try copy(store: "0", into: dest).status, 0)
        XCTAssertEqual(try webps(dest), try webps(Self.photos), "and switching back restores them")
    }

    func testAnUnknownSettingIsRefused() throws {
        let r = try copy(store: "maybe")
        XCTAssertNotEqual(r.status, 0, "only 0 or 1")
        XCTAssertEqual(try webps(r.dest).count, 0, "nothing copied")
    }

    /// ChargePicture refuses a cut-out of any other size, and the square pictures lay out by their own size: each drawing
    /// is exactly its photo's size.
    func testEveryDrawingIsItsPhotosPixelSize() throws {
        let photos = try webps(Self.photos), drawings = try webps(Self.drawings)
        XCTAssertEqual(Set(drawings.keys), Set(photos.keys))
        for (name, photo) in photos {
            guard let drawing = drawings[name] else { continue }
            let a = try XCTUnwrap(Self.webpSize(photo), name), b = try XCTUnwrap(Self.webpSize(drawing), name)
            XCTAssertEqual(a.width, b.width, name)
            XCTAssertEqual(a.height, b.height, name)
        }
    }

    /// The drawings' hand-written sources: one per picture, with no lettering, embedded pictures or outside links (no
    /// wordmark or logo can hide in one).
    func testEveryDrawingHasAPlainSource() throws {
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.sources.path).filter { $0.hasSuffix(".svg") }
        XCTAssertEqual(Set(names.map { String($0.dropLast(4)) }), Set(try webps(Self.drawings).keys.map { String($0.dropLast(5)) }))
        for name in names {
            let svg = try String(contentsOf: Self.sources.appendingPathComponent(name), encoding: .utf8)
            for banned in ["<text", "<image", "<foreignObject", "@font-face", "data:", "href=\"http", "href='http"] {
                XCTAssertFalse(svg.contains(banned), "\(name) has \(banned)")
            }
        }
    }

    /// #1021 F02: the store flavour refuses any photo in the build, under any name, not only a drawing that is the photo
    /// of its own name: an extra file in store-art, a drawing that is another model's photo, and a photo an earlier build
    /// left in the build folder under a name neither set has now. A copy of the script runs in a small stand-in tree.
    func testTheStoreFlavourRefusesAPhotoUnderAnyName() throws {
        let tree = work.appendingPathComponent("tree", isDirectory: true)
        let config = tree.appendingPathComponent("ios/App/Config", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let script = config.appendingPathComponent("scooter-art.sh")
        try FileManager.default.copyItem(at: Self.script, to: script)
        let photos = tree.appendingPathComponent("res/drawable-nodpi", isDirectory: true)
        let drawings = tree.appendingPathComponent("store-art/res/drawable-nodpi", isDirectory: true)
        func put(_ dir: URL, _ name: String, _ text: String) throws {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: dir.appendingPathComponent(name))
        }
        func reset() throws {
            try? FileManager.default.removeItem(at: drawings)
            try put(photos, "a.webp", "photo a"); try put(photos, "b.webp", "photo b")
            try put(drawings, "a.webp", "drawing a"); try put(drawings, "b.webp", "drawing b")
        }
        /// The stand-in script's exit status and output, into `dest`, with VOLT_STORE_ART=`store`.
        func run(_ store: String, _ dest: URL) throws -> (status: Int32, out: String) {
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [script.path, "--dest", dest.path]
            var env = ProcessInfo.processInfo.environment
            env["VOLT_STORE_ART"] = store
            p.environment = env
            let out = Pipe()
            p.standardOutput = out
            p.standardError = out
            try p.run()
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        }
        var n = 0
        func fresh() -> URL { n += 1; return work.appendingPathComponent("dest-\(n)", isDirectory: true) }

        try reset()
        var r = try run("1", fresh())
        XCTAssertEqual(r.status, 0, "the stand-in's drawings pass: " + r.out)

        // A photo copied into store-art under a new name.
        try put(drawings, "a_new.webp", "photo a")
        r = try run("1", fresh())
        XCTAssertNotEqual(r.status, 0, "an extra file in store-art that is a photo: " + r.out)
        XCTAssertTrue(r.out.contains("a_new.webp"), r.out)
        XCTAssertEqual(try run("0", fresh()).status, 0, "the photo build isn't checked")

        // A drawing that is another model's photo, and one that is its own model's photo.
        try reset(); try put(drawings, "a.webp", "photo b")
        XCTAssertNotEqual(try run("1", fresh()).status, 0, "a drawing that is another photo")
        try reset(); try put(drawings, "b.webp", "photo b")
        XCTAssertNotEqual(try run("1", fresh()).status, 0, "a drawing that is its own photo")

        // A photo an earlier build left in the build folder under a name neither set has now (a renamed picture), at
        // the top or deeper, in any case of extension.
        for stale in ["old.webp", "old.WEBP", "PlugIns/Widgets.appex/old.webp"] {
            try reset()
            let dest = fresh(), file = dest.appendingPathComponent(stale)
            try put(file.deletingLastPathComponent(), file.lastPathComponent, "photo a")
            r = try run("1", dest)
            XCTAssertNotEqual(r.status, 0, "a stale photo in the build folder, \(stale): " + r.out)
            XCTAssertTrue(r.out.contains("old."), r.out)
        }
        // Anything that isn't a photo stays allowed.
        try reset()
        let dest = fresh()
        try put(dest, "other.webp", "not a photo")
        XCTAssertEqual(try run("1", dest).status, 0)
    }

    #if os(macOS)
    /// The script marks the built app with the set it copied (voltScooterArt in its Info.plist), which picks the matching
    /// geometry (ScooterArt).
    func testTheBuildIsMarkedWithItsSet() throws {
        for (store, set) in [("1", "drawings"), ("0", "photos")] {
            let plist = work.appendingPathComponent("Info-\(store).plist")
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Volt"], format: .xml, options: 0).write(to: plist)
            let r = try copy(store: store, plist: plist)
            XCTAssertEqual(r.status, 0, r.out)
            let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil) as? [String: Any]
            XCTAssertEqual(info?["voltScooterArt"] as? String, set)
        }
    }
    #endif

    /// A WebP's canvas size from its header (VP8X, VP8L or VP8).
    static func webpSize(_ d: Data) -> (width: Int, height: Int)? {
        let b = [UInt8](d.prefix(30))
        guard b.count >= 30, b[0] == 0x52, b[8] == 0x57 else { return nil }
        let chunk = String(decoding: b[12..<16], as: UTF8.self)
        func le24(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 }
        switch chunk {
        case "VP8X": return (le24(24) + 1, le24(27) + 1)
        case "VP8L":
            let bits = Int(b[21]) | Int(b[22]) << 8 | Int(b[23]) << 16 | Int(b[24]) << 24
            return ((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
        case "VP8 ": return ((Int(b[26]) | Int(b[27]) << 8) & 0x3FFF, (Int(b[28]) | Int(b[29]) << 8) & 0x3FFF)
        default: return nil
        }
    }
}
#endif
