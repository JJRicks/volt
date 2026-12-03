// Export charge recordings, byte for byte: each recording folder of the charging views' cases (charging-views-v1.json,
// "exports": the journals with their names and file times as Java's store kept them) is laid out again and exported by
// ChargeLibrary.exportJson, and compared with Android's ChargeSessionStore.exportJson, with the first difference
// printed on a failure. The owner's own tools read these exports.

import Foundation
import XCTest
@testable import VoltKit

final class ChargeExportParityTests: XCTestCase {
    func testExportsMatchAndroidsByteForByte() throws {
        let all = try Parity.load("charging-views-v1.json")
        let exports = try XCTUnwrap(all["exports"] as? [[String: Any]])
        XCTAssertEqual(exports.count, 8, "eight folders, ten recordings")
        for case_ in exports {
            let name = case_["name"] as! String
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("export-parity-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            for file in case_["files"] as! [[String: Any]] {
                let url = dir.appendingPathComponent(file["file"] as! String)
                try Data((file["journal"] as! String).utf8).write(to: url)
                ChargeLibrary.setModified(url, (file["modified"] as! NSNumber).int64Value)
            }
            let library = try ChargeLibrary(directory: dir)
            let (json, count) = try library.exportJson("one")
            XCTAssertEqual(count, (case_["count"] as! NSNumber).intValue, "\(name): count")
            let expected = case_["json"] as! String
            if json != expected { XCTFail("\(name): \(Self.firstDifference(json, expected))") }
        }
    }

    /// Where two texts first differ, with some context from each.
    static func firstDifference(_ actual: String, _ expected: String) -> String {
        let a = Array(actual.utf8), e = Array(expected.utf8)
        var i = 0
        while i < a.count && i < e.count && a[i] == e[i] { i += 1 }
        func around(_ bytes: [UInt8]) -> String {
            let from = max(0, i - 40), to = min(bytes.count, i + 40)
            return String(decoding: bytes[from..<to], as: UTF8.self)
        }
        return "first difference at byte \(i) of \(a.count) (expected \(e.count)): iPhone …\(around(a))… Android …\(around(e))…"
    }
}
