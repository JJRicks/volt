// Units change only what's shown: every write the Controls page can make is byte for byte the same under miles,
// kilometres and both. Each run drives a real Session on the simulated US UT5 MAX (SimulationScene) through
// ControlPanel.change, picking each option from the snapshot as the page shows it in that unit (Snapshot.shown).
import XCTest
@testable import VoltKit

final class UnitsWriteTests: XCTestCase {
    private final class Forward: SessionDelegate {
        let panel: ControlPanel
        init(_ panel: ControlPanel) { self.panel = panel }
        func sessionStateChanged(_ session: Session) {}
        func sessionChangeFinished(_ session: Session, _ outcome: ChangeOutcome) { panel.finished(outcome, session: session) }
    }

    /// Every write, in order, for one units setting: each enabled row's options other than its current value.
    private func writes(units: String) -> (frames: [[UInt8]], picked: [String]) {
        let clock = ManualScheduler()
        let scene = SimulationScene(scheduler: clock)
        let session = Session(owner: OwnerIdentity(hex: SimulationScene.ownerKey)!, advertisedPid: SimulationScene.advertisedPid,
                              link: scene.scooter, scheduler: clock)
        let panel = ControlPanel()
        panel.attach(session)
        let forward = Forward(panel)
        session.delegate = forward
        scene.scooter.session = session
        session.linkReady()
        func run(_ seconds: Int) { for _ in 0..<seconds { scene.step(); clock.advance(1_000) } }
        run(3)
        XCTAssertEqual(session.state, .ready)
        var picked: [String] = []
        let keys = panel.snapshot().sections.flatMap(\.rows).map(\.key).filter { $0 != "lock" }
        for key in keys {
            guard let row = panel.snapshot().shown(units: units).sections.flatMap(\.rows).first(where: { $0.key == key }),
                  row.enabled else { continue }
            for option in row.options where option.value != row.current {
                guard case .sent = panel.change(key, to: option.value) else { continue }
                picked.append("\(key)=\(option.value)")
                run(2)
            }
        }
        _ = forward
        return (scene.scooter.changes.map(\.bytes), picked)
    }

    func testEveryWriteIsTheSameInEveryUnit() {
        let km = writes(units: "km"), mi = writes(units: "mi"), dual = writes(units: "dual")
        XCTAssertFalse(km.frames.isEmpty)
        XCTAssertTrue(km.picked.contains { $0.hasPrefix("maximum_speed=") }, "the speed card's values are among the writes: \(km.picked)")
        XCTAssertEqual(mi.picked, km.picked)
        XCTAssertEqual(dual.picked, km.picked)
        XCTAssertEqual(mi.frames, km.frames, "miles send exactly what kilometres send")
        XCTAssertEqual(dual.frames, km.frames)
    }

    func testShownSpeedRowsKeepTheirValues() {
        let panel = ControlPanel()
        let row = ControlPanel.Row(key: "maximum_speed", label: "Maximum speed", about: "", kind: .topSpeed, unit: "km/h",
                                   options: [20, 25, 30, 32].map { ControlPanel.Option(value: $0, label: "\($0) km/h") }, current: 25,
                                   currentText: "25 km/h", enabled: true, pendingValue: 30, note: nil)
        _ = panel
        for units in UnitPreferences.unitsValues {
            let shown = row.shown(units: units)
            XCTAssertEqual(shown.options.map(\.value), row.options.map(\.value))
            XCTAssertEqual(shown.current, row.current)
            XCTAssertEqual(shown.pendingValue, row.pendingValue)
            XCTAssertEqual(shown.enabled, row.enabled)
        }
        XCTAssertEqual(row.shown(units: "mi").options.map(\.label), ["12.4 mph", "15.5 mph", "18.6 mph", "19.9 mph"])
        XCTAssertEqual(row.shown(units: "km").options.map(\.label), ["20 km/h", "25 km/h", "30 km/h", "32 km/h"])
        // A row that isn't a speed is untouched.
        let other = ControlPanel.Row(key: "cruise_control", label: "Cruise", about: "", kind: .toggle, unit: "",
                                     options: [ControlPanel.Option(value: 0, label: "Off"), ControlPanel.Option(value: 1, label: "On")],
                                     current: 1, currentText: "On", enabled: true, pendingValue: nil, note: nil)
        XCTAssertEqual(other.shown(units: "mi"), other)
    }

    func testDashboardKeepsTheMetricNumbers() {
        var r = DashboardReadings.empty
        r.speed = ReadingValue(number: "25.0", unit: "km/h", raw: 25, live: true)
        r.odometer = ReadingValue(number: "707.1", unit: "km", raw: 707.1, live: true)
        r.temperature = ReadingValue(number: "24", unit: "°C", raw: 24, live: false)
        r.range = ReadingValue(number: nil, unit: "km", raw: nil, live: false)
        let mi = r.shown(units: "mi", temperature: "f")
        XCTAssertEqual([mi.speed.number, mi.speed.unit], ["15.5", "mph"])
        XCTAssertEqual([mi.odometer.number, mi.odometer.unit], ["439.37", "mi"])
        XCTAssertEqual([mi.temperature.number, mi.temperature.unit], ["75", "°F"])
        XCTAssertEqual(mi.temperature.live, false, "a last-known value stays last known")
        XCTAssertNil(mi.range.number, "no reading stays no reading")
        XCTAssertNil(mi.rangeLeftText)
        XCTAssertEqual([mi.speed.raw, mi.odometer.raw, mi.temperature.raw], [25, 707.1, 24], "raw stays metric")
        let km = r.shown(units: "km", temperature: "c")
        XCTAssertEqual([km.speed.number, km.speed.unit], ["25.0", "km/h"], "km/h is drawn small, as Android's gaugeParts")
        XCTAssertNil(km.speed.secondary)
        XCTAssertEqual([km.odometer.number, km.odometer.unit], ["707.10", "km"])
        // Both units: the imperial reading first, the metric one as its own line (never cut off on one line).
        let dual = r.shown(units: "dual", temperature: "c")
        XCTAssertEqual([dual.speed.number, dual.speed.unit, dual.speed.secondary], ["15.5", "mph", "25.0 km/h"])
        XCTAssertEqual([dual.odometer.number, dual.odometer.unit, dual.odometer.secondary], ["439.37", "mi", "707.10 km"])
        XCTAssertEqual(dual.speed.text, "15.5 mph / 25.0 km/h")
        XCTAssertEqual(ShownValue.gauge("15.5 mph / 25.0 km/h").secondaryParts, ShownValue(number: "25.0", unit: "km/h"))
    }
}
