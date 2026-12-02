// Replays ios/Parity/controls-ui-v1.json (tests/ParityExportControlsUi.java): ControlsPages and the rows a model
// offers give Java's answers. All exact (no floating point).
import XCTest
@testable import VoltKit

final class ControlsUiParityTests: XCTestCase {
    private func load() throws -> [String: Any] { try Parity.load("controls-ui-v1.json") }

    func testPagesMatchJava() throws {
        let json = try load()
        XCTAssertEqual(ControlsPages.never, json["never"] as? [String])
        let pages = json["pages"] as! [[String: Any]]
        XCTAssertEqual(ControlsPages.pages(), pages.map { $0["page"] as! String })
        for page in pages {
            let spec = ControlsPages.spec(page["page"] as? String)!
            XCTAssertEqual(spec.rows, page["rows"] as! [String], spec.page)
            XCTAssertEqual(spec.topSpeed, page["topSpeed"] as! Bool, spec.page)
            XCTAssertEqual(spec.search, page["search"] as! Bool, spec.page)
            XCTAssertEqual(ControlsPages.cards(spec), page["cards"] as! [[String]], spec.page)
            XCTAssertEqual(ControlsPages.linksCardFrom(spec), page["linksCardFrom"] as! Int, spec.page)
        }
        for item in json["pageOf"] as! [[String: Any]] {
            XCTAssertEqual(ControlsPages.pageOf(item["id"] as! String), item["page"] as? String, "\(item)")
        }
        for row in json["labEntryShown"] as! [[Bool]] {
            XCTAssertEqual(ControlsPages.labEntryShown(row[0], row[1], row[2]), row[3], "\(row)")
        }
    }

    func testRowsEachModelOffersMatchJava() throws {
        let models = try load()["models"] as! [[String: Any]]
        XCTAssertGreaterThan(models.count, 40)
        var cases = 0
        for m in models {
            let serial = m["serial"] as! String, pid = m["advertisedPid"] as! String
            let d = DeviceDescriptor.of(serial: serial, advertisedPid: pid, advertisedWallMs: pid.isEmpty ? 0 : 1)
            let lab = ModelRegistry.experimental(d)
            XCTAssertEqual(lab, m["lab"] as! [String], "\(serial) \(pid)")
            XCTAssertEqual(ControlsPages.topSpeedCard(d), m["topSpeedCard"] as! Bool, "\(serial) \(pid)")
            for row in m["rows"] as! [[String: Any]] {
                let key = row["key"] as! String
                XCTAssertEqual(ControlsPages.rowOffered(key, d), row["rowOffered"] as! Bool, "\(serial) \(pid) \(key)")
                XCTAssertEqual(ControlsPages.labOffered(key, d, lab: lab), row["labOffered"] as! Bool, "\(serial) \(pid) \(key)")
                cases += 1
            }
            for link in m["links"] as! [[String: Any]] {
                let page = link["page"] as! String
                let shown = ControlsPages.linkShown(page) { id in
                    ScooterCommands.known(id) && (ControlsPages.rowOffered(id, d) || id == "maximum_speed" && ControlsPages.topSpeedCard(d)
                        || ControlsPages.labOffered(id, d, lab: lab))
                }
                XCTAssertEqual(shown, link["shown"] as! Bool, "\(serial) \(pid) \(page)")
                cases += 1
            }
        }
        XCTAssertGreaterThan(cases, 2000)
    }
}
