// The replay kit's Swift helpers (ReplayDigest). The Java-against-Swift comparison itself runs in
// tools/ios/replay-check.sh on synthetic folders; these pin the pieces both sides must share.
import XCTest
@testable import VoltKit

final class ReplayDigestTests: XCTestCase {
    func testHashMatchesJava() {
        // RealDataDigest.hash("p-synthetic-1") in Java.
        XCTAssertEqual(ReplayDigest.hash("p-synthetic-1"), "h:1fbe16a014ea")
        XCTAssertEqual(ReplayDigest.hashKey("p-synthetic-1:STOCK"), "h:1fbe16a014ea:STOCK")
    }

    func testJavaStringOrder() {
        // UTF-16 code units, as Arrays.sort: "é" (U+00E9) sorts after "z", and a surrogate pair before U+FF5E.
        XCTAssertEqual(ReplayDigest.javaSorted(["é", "z", "A", "a", "\u{FF5E}", "😀"]), ["A", "a", "z", "é", "😀", "\u{FF5E}"])
    }

    func testLineIsJsonWithStringValues() throws {
        let line = ReplayDigest.line(name: "a\"b\\c\u{1}.csv", size: 12, readable: true, fields: [("x", "1"), ("y", "q\"")])
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(row["name"] as? String, "a\"b\\c\u{1}.csv")
        XCTAssertEqual(row["size"] as? String, "12")
        XCTAssertEqual(row["readable"] as? Bool, true)
        XCTAssertEqual((row["digest"] as? [String: String])?["y"], "q\"")
    }

    func testUnreadableFileStillOpensALibrary() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("replay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("00000001-0000-4000-8000-000000000000.csv")
        try Data("not a journal\n".utf8).write(to: file)
        let result = try ReplayDigest.charge(file: file, work: dir.appendingPathComponent("work"))
        XCTAssertFalse(result.readable)
        XCTAssertEqual(result.fields.first?.key, "libraryFiles")
        XCTAssertEqual(result.fields.first(where: { $0.key == "snapshotSessions" })?.value, "0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("work").path), "the scratch copy is removed")
    }
}
