// #723 review follow-ups (council review of the charging logic): an oversized evidence file is refused by its size, a
// version 2 own write with an unknown key makes the book unhealthy instead of trapping, and the learned card's minutes
// take the locale Java's Fmt.decimal takes.

import Foundation
import XCTest
@testable import VoltKit

final class ChargeLogicReviewTests: XCTestCase {
    typealias E = ChargeEvidence

    private func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("evidence-review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    /// F02: a file over MAX_FILE_BYTES reads as an empty, unhealthy book (its size is checked before it is loaded).
    func testOversizedFileIsUnhealthy() throws {
        let file = try folder().appendingPathComponent("big.bin")
        var bytes = E.encode(E.Book())
        bytes.append(Data(count: E.MAX_FILE_BYTES))
        try bytes.write(to: file)
        let book = E.read(file)
        XCTAssertFalse(book.healthy)
        XCTAssertTrue(book.intentions.isEmpty)
        // A file of the right size still reads.
        try E.encode(E.Book()).write(to: file)
        XCTAssertTrue(E.read(file).healthy)
    }

    /// A version 2 file with no rows but one own write whose key is `key`, its CRC matching.
    private func version2(ownKey key: Int64) -> Data {
        var out = Data()
        func int(_ v: Int32) { withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) } }
        func long(_ v: Int64) { withUnsafeBytes(of: v.bigEndian) { out.append(contentsOf: $0) } }
        func header(_ count: Int, _ columns: Int) {
            withUnsafeBytes(of: UInt16(count).bigEndian) { out.append(contentsOf: $0) }
            out.append(UInt8(columns))
        }
        int(E.MAGIC); int(E.VERSION_2)
        header(0, E.I_COLUMNS_V2); header(0, E.X_COLUMNS); header(0, E.T_COLUMNS); header(0, E.O_COLUMNS); header(0, E.C_COLUMNS)
        header(0, E.W_COLUMNS)
        header(E.Watched.allCases.count, E.F_COLUMNS_V2)
        for _ in E.Watched.allCases { for _ in 0..<E.F_COLUMNS_V2 { long(E.NONE) } }
        header(0, E.S_COLUMNS)
        out.append(0)
        header(1, E.OW_COLUMNS_V2)
        long(key); long(1); long(1_800_000_000_000)
        let crc = UInt64(ChargeEvidenceCRC.crc32(out))
        withUnsafeBytes(of: crc.bigEndian) { out.append(contentsOf: $0) }
        return out
    }

    /// F03: an own write whose key is NONE (valid() lets it through) refuses the book; a known key still reads.
    func testVersion2OwnWriteWithUnknownKeyIsRefused() throws {
        XCTAssertNil(E.decode(version2(ownKey: E.NONE)))
        let known = try XCTUnwrap(E.decode(version2(ownKey: 0)))
        XCTAssertEqual(known.own.count, 1)
        let file = try folder().appendingPathComponent("v2.bin")
        try version2(ownKey: E.NONE).write(to: file)
        XCTAssertFalse(E.read(file).healthy)
    }

    /// F05: the minutes per 1% in a comma language's locale, and in English's.
    func testLearnedMinutesFollowTheLocale() {
        XCTAssertEqual(LearnedCurveWords.minutes(2.5, locale: Locale(identifier: "de_DE")), TextCatalog.string("stats_charge_duration_minutes", "2,5"))
        XCTAssertEqual(LearnedCurveWords.minutes(2.5, locale: Locale(identifier: "en_US")), TextCatalog.string("stats_charge_duration_minutes", "2.5"))
        // Whole values stay whole, whatever the locale.
        XCTAssertEqual(LearnedCurveWords.minutes(3, locale: Locale(identifier: "de_DE")), TextCatalog.string("stats_charge_duration_minutes", "3"))
        // A shown language's display locale (Fmt.displayLocale) gives its separator.
        XCTAssertEqual(Fmt.symbols(.phone, language: "de", current: Locale(identifier: "en_US")).decimal(0.25, 1), "0,3")
        TextCatalog.withLanguage("de") {
            XCTAssertEqual(LearnedCurveWords.minutes(2.5), TextCatalog.string("stats_charge_duration_minutes", "2,5"))
        }
    }
}
