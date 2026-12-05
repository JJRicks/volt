// Replays Widgets Home's golden cases (ios/Parity/dashboard-v1.json, from tests/ParityExportDashboard.java, which runs
// Android's DashboardLayout, DashboardConfig, DefaultDashboard, AllWidgetsDashboard and ModelTiles): every layout, size
// and span exactly (floats by their bits), each model's Setting tiles, and the scripted DashboardConfig cases, comparing
// every stored value after every operation byte for byte, so the saved form is Android's.

import Foundation
import XCTest
@testable import VoltKit

final class DashboardParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("dashboard-v1.json") }

    private func cells(_ text: String) -> [DashboardLayout.Cell?] {
        guard !text.isEmpty else { return [] }
        return text.split(separator: ";", omittingEmptySubsequences: false).map { part in
            let f = part.split(separator: " ").map(String.init)
            return DashboardLayout.Cell(f[0], Int(f[1])!, Int(f[2])!, Int(f[3])!, Int(f[4])!)
        }
    }

    private func text(_ cells: [DashboardLayout.Cell]) -> String {
        cells.map { "\($0.id) \($0.x) \($0.y) \($0.w) \($0.h)" }.joined(separator: ";")
    }

    private func float(_ hex: String) -> Float { Float(bitPattern: UInt32(hex, radix: 16)!) }
    private func bits(_ f: Float) -> String { let h = String(f.bitPattern, radix: 16); return String(repeating: "0", count: 8 - h.count) + h }

    func testLayouts() throws {
        let cases = try XCTUnwrap(json()["layouts"] as? [[String: Any]])
        XCTAssertGreaterThan(cases.count, 500)
        for c in cases {
            let input = cells(c["in"] as! String)
            let columns = c["columns"] as! Int
            let priority = c["priority"] as? String
            let label = "\(c["in"]!) \(columns) \(priority ?? "-")"
            XCTAssertEqual(text(try DashboardLayout.settle(input, columns, priority)), c["settle"] as? String, "settle " + label)
            XCTAssertEqual(text(try DashboardLayout.preview(input, columns, priority)), c["preview"] as? String, "preview " + label)
            XCTAssertEqual(text(DashboardLayout.withoutLeadingRows(input.compactMap { $0 })), c["lead"] as? String, "lead " + label)
        }
    }

    func testRescaleOverlapsEditor() throws {
        let j = try json()
        for line in try XCTUnwrap(j["rescale"] as? [String]) {
            let parts = line.split(separator: "=")
            let a = parts[0].split(separator: " ").map { Int($0)! }
            let c = DashboardLayout.rescale(DashboardLayout.Cell("r", a[0], a[1], a[2], a[3]), a[4], a[5])
            XCTAssertEqual("\(c.x) \(c.y) \(c.w) \(c.h)", String(parts[1]), line)
        }
        for line in try XCTUnwrap(j["overlaps"] as? [String]) {
            let parts = line.split(separator: "=")
            let p = parts[0].split(separator: " ").map { Int($0)! }
            let got = DashboardLayout.overlaps(DashboardLayout.Cell("a", p[0], p[1], p[2], p[3]), DashboardLayout.Cell("b", p[4], p[5], p[6], p[7]))
            XCTAssertEqual(String(got), String(parts[1]), line)
        }
        for line in try XCTUnwrap(j["editorAtEnd"] as? [String]) {
            let parts = line.split(separator: "=")
            let p = parts[0].split(separator: " ").map { Int($0)! }
            XCTAssertEqual(String(DashboardLayout.editorAtEnd(p[0], p[1], p[2], p[3])), String(parts[1]), line)
        }
    }

    func testWidthsSpansAndColumns() throws {
        let j = try json()
        for line in try XCTUnwrap(j["maximumColumns"] as? [String]) {
            let parts = line.split(separator: "=")
            XCTAssertEqual(String(DashboardLayout.maximumColumns(float(String(parts[0])))), String(parts[1]), line)
        }
        for line in try XCTUnwrap(j["minimumWidth"] as? [String]) {
            let parts = line.split(separator: "="), a = parts[0].split(separator: " ").map(String.init)
            XCTAssertEqual(bits(DashboardLayout.minimumWidgetWidthDp(a[0], float(a[1]))), String(parts[1]), line)
        }
        for line in try XCTUnwrap(j["gridWidth"] as? [String]) {
            let parts = line.split(separator: "="), a = parts[0].split(separator: " ").map(String.init)
            XCTAssertEqual(bits(DashboardLayout.minimumGridWidthDp(a[0], Int(a[1])!, float(a[2]), float(a[3]))), String(parts[1]), line)
        }
        let spans = try XCTUnwrap(j["minimumSpan"] as? [String])
        for line in spans {
            let parts = line.split(separator: "="), a = parts[0].split(separator: " ").map(String.init)
            XCTAssertEqual(String(DashboardLayout.minimumSpan(a[0], Int(a[1])!, float(a[2]), float(a[3]), float(a[4]))), String(parts[1]), line)
        }
        XCTAssertGreaterThan(spans.count, 10_000)
    }

    func testEveryWidgetTypesDefaultsAndSizes() throws {
        let types = try XCTUnwrap(json()["types"] as? [[String: Any]])
        XCTAssertEqual(types.map { $0["type"] as! String }, DashboardConfig.types)
        for t in types {
            let type = t["type"] as! String
            let w = DashboardConfig.Widget(id: "x", type: type)
            XCTAssertEqual(DashboardConfig.names[DashboardConfig.types.firstIndex(of: type)!], t["name"] as? String)
            XCTAssertEqual(w.title, t["title"] as? String, type)
            XCTAssertEqual(w.metric, t["metric"] as? String, type)
            XCTAssertEqual(w.windowMs, (t["window"] as! NSNumber).int64Value, type)
            XCTAssertEqual(w.keys.joined(separator: ","), t["keys"] as? String, type)
            XCTAssertEqual(w.quickActions.joined(separator: ","), t["quick"] as? String, type)
            XCTAssertEqual(w.showDisconnect, t["showDisconnect"] as? Bool, type)
            XCTAssertEqual(w.defaultHeight(), t["defaultHeight"] as? Int, type)
            XCTAssertEqual(w.minimumHeight(), t["minimumHeight"] as? Int, type)
            w.showDisconnect.toggle()
            XCTAssertEqual(w.minimumHeight(), t["minimumHeightToggled"] as? Int, type)
            w.showDisconnect.toggle()
            XCTAssertEqual((-1...8).map { w.defaultWidth($0) }, t["defaultWidth"] as? [Int], type)
            for line in t["minimumHeightAt"] as! [String] {
                let parts = line.split(separator: "=")
                XCTAssertEqual(String(w.minimumHeight(float(String(parts[0])))), String(parts[1]), type + " " + line)
            }
            XCTAssertEqual("\(DashboardConfig.minimumShortcuts(type)) \(DashboardConfig.maximumShortcuts(type))", t["shortcuts"] as? String)
        }
    }

    func testEachModelsSettingTiles() throws {
        let models = try XCTUnwrap(json()["modelTiles"] as? [[String: Any]])
        XCTAssertGreaterThan(models.count, 20)
        for m in models {
            let serial = m["serial"] as! String, pid = m["pid"] as! String
            let d = DeviceDescriptor.of(serial: serial.isEmpty ? nil : serial, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
            XCTAssertEqual(ModelTiles.settingTiles(d).joined(separator: ","), m["tiles"] as? String, "\(serial) \(pid)")
            XCTAssertEqual(ModelTiles.previousSettingTiles(d)?.joined(separator: ","), m["previous"] as? String, "\(serial) \(pid)")
        }
    }

    func testSlotNames() throws {
        let names = try XCTUnwrap(json()["slotNames"] as? [[String: Any]])
        for n in names {
            let input = n["in"] as? String
            XCTAssertEqual(DashboardConfig.slotName(input, n["index"] as! Int), n["out"] as? String, String(describing: input))
        }
    }

    // MARK: DashboardConfig over the scripted operations

    /// The Java snapshot's form: key \u{1} type \u{1} value \u{2}, sorted by key.
    private func snapshot(_ store: MemoryDashboardStore) -> String {
        var out = ""
        for key in store.values.keys.sorted(by: { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }) {
            switch store.values[key]! {
            case .string(let s): out += key + "\u{1}s\u{1}" + s + "\u{2}"
            case .int(let i): out += key + "\u{1}i\u{1}" + String(i) + "\u{2}"
            case .bool(let b): out += key + "\u{1}b\u{1}" + (b ? "true" : "false") + "\u{2}"
            }
        }
        return out
    }

    private func load(_ snapshot: String, into store: MemoryDashboardStore) {
        for entry in snapshot.split(separator: "\u{2}", omittingEmptySubsequences: true) {
            let f = entry.split(separator: "\u{1}", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            switch f[1] {
            case "s": store.values[f[0]] = .string(f[2])
            case "i": store.values[f[0]] = .int(Int32(f[2])!)
            case "b": store.values[f[0]] = .bool(f[2] == "true")
            default: XCTFail("type " + f[1])
            }
        }
    }

    private func slotText(_ slot: DashboardConfig.SavedSlot?, _ index: Int) -> String {
        guard let slot else { return "none" }
        return "\(slot.name)|\(slot.savedAtMs)|\(slot.widgetCount)|\(slot.columns)|"
            + (DashboardConfig.voltSlotName(slot, index) == nil ? "owner" : "volt") + "|" + DashboardConfig.displaySlotName(slot, index)
    }

    func testScriptedConfigsMatchAndroidsStoredValues() throws {
        let configs = try XCTUnwrap(json()["configs"] as? [[String: Any]])
        var compared = 0
        for c in configs {
            let name = c["name"] as! String, profile = c["profile"] as! String
            let store = MemoryDashboardStore()
            load(c["initial"] as! String, into: store)
            var plain = 0, example = 0
            let newId: () -> String = { defer { plain += 1 }; return String(format: "00000000-0000-4000-8000-%012d", plain) }
            let newExampleId: () -> String = { defer { example += 1 }; return String(format: "566f6c74-0000-8000-8000-%012d", example) }
            var config: DashboardConfig!
            let editor = DashboardEditReplay()
            var previous = c["initial"] as! String
            for row in c["ops"] as! [[Any]] {
                let line = row[0] as! String
                let expected = row[row.count - 2] as? String
                var after = row[row.count - 1] as! String
                if after == "=" { after = previous }
                previous = after
                let a = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                var result: String? = nil
                switch a[0] {
                case "open":
                    let expanded = a.count > 1 && a[1] == "expanded"
                    let tiles: [String]? = a.count > 2 ? a[2].split(separator: ",").map(String.init) : nil
                    config = DashboardConfig(store: store, profileId: profile, expanded: expanded, modelTiles: tiles,
                                             newId: newId, newExampleId: newExampleId, nowMs: { 1_765_000_000_000 })
                    result = config.widgetsJson()
                case "layout":
                    result = text(config.layout(Int(a[1])!, a[2] == "-" ? nil : a[2]))
                case "measured":
                    result = text(config.layout(Int(a[1])!, a[2] == "-" ? nil : a[2], availableWidthDp: Float(a[3])!, gapDp: Float(a[4])!,
                                                textScale: Float(a[5])!))
                case "save": config.save(); result = config.widgetsJson()
                case "reset": config.reset(); result = config.widgetsJson()
                case "saveSlot":
                    let slotName: String? = a[2] == "-" ? nil : a[2].replacingOccurrences(of: "_", with: " ")
                    result = String(config.saveSlot(Int(a[1])!, slotName, Int(a[3])!))
                case "restoreSlot": result = "\(config.restoreSlot(Int(a[1])!)) " + config.widgetsJson()
                case "slot":
                    let index = Int(a[1])!
                    result = "\(config.slotExists(index)) " + slotText(config.slot(index), index)
                case "adapt":
                    let tiles = a[1].split(separator: ",").map(String.init)
                    let previous: [String]? = a.count > 2 ? a[2].split(separator: ",").map(String.init) : nil
                    let changed = config.adaptSettingTiles(tiles, previous)
                    if changed { config.save() }
                    result = "\(changed) " + config.widgetsJson()
                case "forceExample": result = String(config.forceExampleSlot())
                case "columns": result = String(config.columnPreference())
                case "failCommits": store.failCommits = a[1] == "on"
                case "parse":
                    var stored: String? = nil
                    if case .string(let s)? = store.values[a[1]] { stored = s }
                    result = DashboardConfig.parseWidgets(stored).map { String($0.count) } ?? "null"
                default:
                    guard let edited = try editor.run(a, config) else { XCTFail(line); break }
                    result = edited
                }
                XCTAssertEqual(result, expected, name + ": " + line)
                XCTAssertEqual(snapshot(store), after, name + ": stored values after " + line)
                compared += 1
            }
        }
        XCTAssertGreaterThan(compared, 300)
    }

    // MARK: the org.json reader and writer on their own

    func testAndroidJSONForms() throws {
        let parsed = try AndroidJSON.object("{\"a\":1,\"b\":2147483648,\"c\":1.5,\"d\":1e2,\"e\":-0,\"f\":\"x/y\",\"a\":3}")
        XCTAssertEqual(parsed.keys, ["a", "b", "c", "d", "e", "f"], "a name put again keeps its place")
        XCTAssertEqual(parsed.text, "{\"a\":3,\"b\":2147483648,\"c\":1.5,\"d\":100,\"e\":0,\"f\":\"x\\/y\"}")
        XCTAssertEqual(parsed.opt("b"), .long(2_147_483_648))
        XCTAssertEqual(parsed.opt("d"), .double(100))
        XCTAssertEqual(try AndroidJSON.array("[010, 0x1F, 'q', unquoted, NULL, ,]"), [.int(8), .int(31), .string("q"), .string("unquoted"), .null, .javaNull, .javaNull])
        XCTAssertEqual(AndroidJSON.number(-0.0), "-0")
        XCTAssertEqual(AndroidJSON.number(1e21), "1.0E21")
        XCTAssertEqual(AndroidJSON.number(0.1), "0.1")
        XCTAssertEqual(AndroidJSON.quote("a\u{1}\t\u{2028}"), "\"a\\u0001\\t\u{2028}\"")
        let pretty = try AndroidJSON.object("{\"a\":[1,{}],\"b\":[]}")
        XCTAssertEqual(AndroidJSON.object(pretty).text(indent: 2), "{\n  \"a\": [\n    1,\n    {}\n  ],\n  \"b\": []\n}")
    }

    /// Android itself wrote tests/fixtures/legacy/dashboards-v1.json (Volt 1.3.1): read and written back, byte for byte.
    func testAndroidsOwnLayoutFileRoundTrips() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("tests/fixtures/legacy/dashboards-v1.json")
        var text = try String(contentsOf: url, encoding: .utf8)
        if text.hasSuffix("\n") { text.removeLast() }
        XCTAssertEqual(AndroidJSON.object(try AndroidJSON.object(text)).text(indent: 2), text)
    }
}
