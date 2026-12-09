// PRIMETIME-GAPS Q6: the text catalog is read once, on first use, in cold launch and in the Bluetooth background
// relaunch: every language through JSONSerialization. This logs how long that takes here (a timing log, not a gate:
// the time depends on the machine) and fails only far past the budget, so a catalog that grew tenfold is noticed.

import Foundation
import XCTest
@testable import VoltKit

final class TextCatalogTimingTests: XCTestCase {
    func testCatalogParseTime() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Volt.xcstrings", withExtension: "json"))
        let data = try Data(contentsOf: url)
        var times: [Double] = []
        var json: [Double] = []
        for _ in 0..<5 {
            let start = Date()
            _ = try JSONSerialization.jsonObject(with: data)
            json.append(Date().timeIntervalSince(start) * 1000)
            let whole = Date()
            let store = try XCTUnwrap(TextCatalog.parse(data))
            times.append(Date().timeIntervalSince(whole) * 1000)
            XCTAssertEqual(store.languages.count, 11)
        }
        let median = times.sorted()[times.count / 2], jsonMedian = json.sorted()[json.count / 2]
        print("TextCatalog parse: \(Int(median.rounded())) ms median of 5 (JSONSerialization alone \(Int(jsonMedian.rounded())) ms), "
              + "\(data.count) bytes, \(TextCatalog.keys.count) keys, \(TextCatalog.catalogLanguages.count) languages")
        XCTAssertLessThan(median, 2000, "the catalog parse is far past its budget (PRIMETIME-GAPS Q6)")
    }
}
