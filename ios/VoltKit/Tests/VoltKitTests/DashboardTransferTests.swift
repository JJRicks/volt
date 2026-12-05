// Layout files (DashboardConfig's exportLayouts / inspectLayouts / transferValues / importLayouts). Replays
// ios/Parity/dashboard-transfer-v1.json (tests/ParityExportDashboardTransfer.java): every file Java takes or refuses, with
// its words; Java's exports byte for byte; Java's imports' stored values. tests/fixtures/iphone/dashboard-layouts-v1.json
// is the iPhone's own export, which the Java exporter reads (its cases name it "iphone"), and the iPhone still writes
// it byte for byte. Synthetic data only.
import Foundation
import XCTest
@testable import VoltKit

final class DashboardTransferTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("dashboard-transfer-v1.json") }

    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    static let iphoneFile = root.appendingPathComponent("tests/fixtures/iphone/dashboard-layouts-v1.json")

    /// The iPhone's exporting scooter: the default dashboard, four columns, a slot saved as "Commute", the example in
    /// slot 3, with ids and the slot time made in order (as the Java parity cases name them).
    static func iphoneConfig() -> (DashboardConfig, MemoryDashboardStore) {
        let store = MemoryDashboardStore()
        var ids = 0, examples = 0
        let config = DashboardConfig(store: store, profileId: "iphone",
                                     newId: { ids += 1; return String(format: "00000000-0000-4000-8000-%012d", ids) },
                                     newExampleId: { examples += 1; return String(format: "566f6c74-0000-8000-8000-%012d", examples) },
                                     nowMs: { 1_765_000_000_000 })
        config.restoreColumnPreference(4)
        XCTAssertTrue(config.saveSlot(0, "Commute", 4))
        return (config, store)
    }

    /// The committed file is what the iPhone writes now. VOLT_WRITE_IPHONE_LAYOUTS=1 writes it again (then rerun
    /// tests/parity-export.sh so the Java reads the new one).
    func testTheIPhonesExportIsTheCommittedFile() throws {
        let text = try Self.iphoneConfig().0.exportLayouts() + "\n"
        if ProcessInfo.processInfo.environment["VOLT_WRITE_IPHONE_LAYOUTS"] == "1" {
            try FileManager.default.createDirectory(at: Self.iphoneFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: Self.iphoneFile, atomically: true, encoding: .utf8)
        }
        XCTAssertEqual(try String(contentsOf: Self.iphoneFile, encoding: .utf8), text)
    }

    // MARK: Java's cases

    private func full(_ file: [String: Any]) -> String {
        let text = (file["bom"] as? Bool == true ? "\u{FEFF}" : "") + (file["text"] as! String)
        guard let r = file["repeat"] as? [String: Any] else { return text }
        let unit = r["unit"] as! String, times = (r["times"] as! NSNumber).intValue
        return text.replacingOccurrences(of: r["marker"] as! String, with: String(repeating: unit, count: times))
    }

    private func store(_ dump: [String: Any]) -> MemoryDashboardStore {
        let store = MemoryDashboardStore()
        for (key, value) in dump {
            let pair = value as! [Any]
            switch pair[0] as! String {
            case "s": store.values[key] = .string(pair[1] as! String)
            case "i": store.values[key] = .int(Int32((pair[1] as! NSNumber).intValue))
            default: store.values[key] = .bool((pair[1] as! NSNumber).boolValue)
            }
        }
        return store
    }

    private func dump(_ store: MemoryDashboardStore) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in store.values {
            switch value {
            case .string(let s): result[key] = "s " + s
            case .int(let i): result[key] = "i " + String(i)
            case .bool(let b): result[key] = "b " + String(b)
            }
        }
        return result
    }

    private func dump(_ json: [String: Any]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in json {
            let pair = value as! [Any]
            switch pair[0] as! String {
            case "s": result[key] = "s " + (pair[1] as! String)
            case "i": result[key] = "i " + String((pair[1] as! NSNumber).intValue)
            default: result[key] = "b " + String((pair[1] as! NSNumber).boolValue)
            }
        }
        return result
    }

    /// Every file Java takes (its preview and stored values) or refuses (its words, where they are Volt's own), through
    /// inspectLayouts, transferValues and the backup's reader.
    func testEveryFileIsTakenOrRefusedAsJavaDoes() throws {
        let files = try json()["files"] as! [[String: Any]]
        XCTAssertGreaterThan(files.count, 50)
        for file in files {
            let name = file["name"] as! String, text = full(file)
            if let refused = file["refused"] as? String {
                XCTAssertThrowsError(try DashboardConfig.inspectLayouts(text), name) { error in
                    if refused != "other" { XCTAssertEqual((error as? AndroidJSONError)?.message, refused, name) }
                }
                XCTAssertThrowsError(try DashboardConfig.transferValues(text), name)
                XCTAssertThrowsError(try DashboardTransferLayoutReader().layout(text), name) { error in
                    XCTAssertEqual((error as? BackupError)?.key, "backup_engine_not_dashboard_layout_file", name)
                }
            } else {
                let info = try DashboardConfig.inspectLayouts(text)
                let transfer = (file["transfer"] as! [NSNumber]).map(\.intValue)
                XCTAssertEqual([info.columns, info.widgetCount, info.savedSlotCount], transfer, name)
                let values = (file["values"] as! [Any]).map { $0 as? String }
                XCTAssertEqual(try DashboardConfig.transferValues(text), values, name)
                XCTAssertEqual(try DashboardTransferLayoutReader().layout(text), values, name)
            }
        }
    }

    /// Java's exports of the same stored values, byte for byte; a damaged or newer slot refuses the export.
    func testExportsAreJavasBytes() throws {
        for case_ in try json()["exports"] as! [[String: Any]] {
            let name = case_["name"] as! String
            let config = DashboardConfig(store: store(case_["stored"] as! [String: Any]), profileId: "p1")
            if let expected = case_["export"] as? String {
                XCTAssertEqual(try config.exportLayouts(), expected, name)
            } else {
                XCTAssertThrowsError(try config.exportLayouts(), name)
            }
        }
    }

    /// Java's imports: taken or not, every stored value after, and the dashboard the config then holds. A refused file
    /// or a failed commit leaves everything as it was.
    func testImportsStoreWhatJavaStores() throws {
        let files = try json()["files"] as! [[String: Any]]
        for case_ in try json()["imports"] as! [[String: Any]] {
            let name = (case_["file"] as! String) + ((case_["failCommit"] as! Bool) ? " (failed commit)" : "")
            let file = files.first { $0["name"] as? String == case_["file"] as? String }!
            let s = store(case_["before"] as! [String: Any])
            let config = DashboardConfig(store: s, profileId: "p1")
            XCTAssertEqual(dump(s), dump(case_["before"] as! [String: Any]), name + ": opening changes nothing")
            s.failCommits = case_["failCommit"] as! Bool
            XCTAssertEqual(config.importLayouts(full(file)), case_["taken"] as! Bool, name)
            XCTAssertEqual(dump(s), dump(case_["after"] as! [String: Any]), name)
            XCTAssertEqual(config.widgetsJson(), case_["widgets"] as! String, name)
        }
    }

    /// An export imported into another scooter exports again byte for byte, and the scooter shows what was exported.
    func testAnExportRoundTrips() throws {
        let (config, _) = Self.iphoneConfig()
        let file = try config.exportLayouts()
        let other = MemoryDashboardStore()
        other.values[DashboardConfig.columnKey] = .int(2)
        let target = DashboardConfig(store: other, profileId: "other")
        XCTAssertTrue(target.importLayouts(file))
        XCTAssertEqual(try target.exportLayouts(), file)
        XCTAssertEqual(target.widgetsJson(), config.widgetsJson())
        XCTAssertEqual(target.columnPreference(), 4)
        XCTAssertEqual(target.slot(0)?.name, "Commute")
        XCTAssertNil(target.slot(1))
        XCTAssertEqual(target.slot(2)?.example, true)
        XCTAssertEqual(other.values["dashboard_empty_example_v1_other"], .bool(false))
        // Reopened, the scooter reads the same dashboard back.
        XCTAssertEqual(DashboardConfig(store: other, profileId: "other").widgetsJson(), config.widgetsJson())
    }

    /// A picked file's text (LayoutFileDocument): strictly UTF-8 and at most 1 MiB, as the restore path reads one.
    func testAPickedFilesTextIsStrictUTF8() {
        XCTAssertEqual(DashboardConfig.transferText(Array("{\"a\":\"é😀\"}".utf8)), "{\"a\":\"é😀\"}")
        XCTAssertNil(DashboardConfig.transferText([0x7B, 0xFF, 0x7D]), "an invalid byte")
        XCTAssertNil(DashboardConfig.transferText([0x22, 0xC3, 0x22]), "a sequence cut short")
        XCTAssertNil(DashboardConfig.transferText([0xC0, 0xAF]), "an overlong form")
        XCTAssertNil(DashboardConfig.transferText([0xED, 0xA0, 0x80]), "a surrogate")
        XCTAssertEqual(DashboardConfig.transferText([UInt8](repeating: 0x20, count: DashboardConfig.maxTransferBytes))?.utf8.count,
                       DashboardConfig.maxTransferBytes)
        XCTAssertNil(DashboardConfig.transferText([UInt8](repeating: 0x20, count: DashboardConfig.maxTransferBytes + 1)), "past 1 MiB")
    }

    /// The editor's limit (InputFilter.LengthFilter): only what an edit inserts, in UTF-16 units (#840 review).
    func testTheEditorLimitsOnlyWhatIsTyped() {
        func f(_ old: String, _ new: String, _ limit: Int = 80) -> String { WidgetOptions.lengthFiltered(old: old, new: new, limit: limit) }
        let a79 = String(repeating: "a", count: 79), a80 = a79 + "a", long = String(repeating: "b", count: 100)
        XCTAssertEqual(f("Commute", "Commuter"), "Commuter", "room left: taken as typed")
        XCTAssertEqual(f(a79, a79 + "x"), a79 + "x", "the 80th unit is taken")
        XCTAssertEqual(f(a80, a80 + "x"), a80, "at the limit, typing at the end is refused")
        XCTAssertEqual(f(a80, "x" + a80), a80, "and at the start: the title's last character stays")
        XCTAssertEqual(f("ab" + String(repeating: "c", count: 78), "abX" + String(repeating: "c", count: 78)),
                       "ab" + String(repeating: "c", count: 78), "and in the middle")
        XCTAssertEqual(f(long, long + "x"), long, "an earlier build's longer title: typing refused, nothing cut")
        XCTAssertEqual(f(long, String(long.dropLast())), String(long.dropLast()), "deleting from it goes through")
        XCTAssertEqual(f("", String(repeating: "z", count: 90)), String(repeating: "z", count: 80), "a paste is cut to the room left")
        let emoji = String(repeating: "😀", count: 41)   // 82 UTF-16 units, 41 characters
        XCTAssertEqual(f("", emoji), String(repeating: "😀", count: 40))
        XCTAssertEqual(f("a", "a" + String(repeating: "😀", count: 40)), "a" + String(repeating: "😀", count: 39),
                       "a pair the room would split stays out whole")
        XCTAssertEqual(f("hello world", "hello there world", 13), "hello thworld", "a paste in the middle is cut to the room, both sides kept")
        XCTAssertEqual(f("abcdef", "abXYZef", 6), "abXYef", "a replaced selection frees its room")
        XCTAssertEqual(f("e\u{301}" + a79, "e\u{301}" + a79 + "q"), "e\u{301}" + a79, "combining marks count as units (81 already)")
        let a77 = String(repeating: "a", count: 77), a78 = a77 + "a"
        XCTAssertEqual(f("e\u{301}" + a77, "e\u{301}" + a78), "e\u{301}" + a78, "the 80th unit after two for \"é\"")
    }
}
