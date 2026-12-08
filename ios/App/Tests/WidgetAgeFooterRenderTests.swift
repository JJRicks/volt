// The stale-age footer on an idle scooter: which cards carry it (always run) and their renders. The scooter's history
// snapshot (the header's "last seen") is three hours old; its temperature and its own range were last read five hours
// ago. The Readings card and a Battery card showing the temperature say "5 h"; the Single reading card (charge, three
// hours: the header's own time) and the Scooter overview (never) carry no footer. Renders light and dark, written only
// when RENDER_DIR is set (remote-test.sh --renders).

import Combine
import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class WidgetAgeFooterRenderTests: XCTestCase {
    private var suite: String!
    private var root: URL!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-age-footer-renders-\(UUID().uuidString)"
        root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-age-footer-" + UUID().uuidString, isDirectory: true)
        let clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                         settings: UserDefaults(suiteName: suite)!, makeScheduler: { clock }, policyClock: clock, ridesRoot: root)
    }

    override func tearDown() {
        model.connection?.close()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The idle scooter: its history snapshot (the header's "last seen") three hours old, the temperature and the
    /// scooter's own range read five hours ago.
    @MainActor
    private func idleScooter() throws -> ScooterConnection {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        let wall = Int64(Date().timeIntervalSince1970 * 1000) - 3 * 3_600_000
        var readings = OrderedMap<HistoryReading>()
        for (key, number, unit, ago) in [("battery_percent", 64.0, "%", Int64(0)), ("voltage_v", 51.2, "V", 0),
                                         ("temperature_c", 18.0, "°C", 2 * 3_600_000), ("remaining_range_km", 20.0, "km", 2 * 3_600_000)] {
            readings.put(key, HistoryReading(key: key, label: key, group: "Battery", value: JavaFormat.fixed(number, 1) + " " + unit,
                                             unit: unit, number: number, capturedWallMs: wall - ago, live: true))
        }
        model.history.record(scooter.id.uuidString, HistorySnapshot(readings: readings, features: OrderedMap(), capturedWallMs: wall),
                             session: 1, enabled: true)
        model.history.drain()
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        // The kept readings come from the history's latest snapshot, read on its worker and handed to the main queue
        // (AppModel.seedFromHistory). Wait for the read itself, then for its hand-off: a fixed two seconds ran out on a
        // loaded GitHub runner (run 47481304130: no readings, so no footer at all; neither the clock nor the zone), and
        // so did a 30 s poll of the readings on the slow suite (Dec 5 2026). The read has queued its hand-off once
        // drain() returns, so a marker queued on the main queue after that runs after the hand-off: the order, not time.
        model.history.drain()
        XCTAssertTrue(MainQueueWait.drain(), "the main queue ran the history's hand-off")
        MainQueueWait.until { c.readings.batteryPercent != nil }
        XCTAssertNotNil(c.readings.batteryPercent, "the history's kept readings never arrived")
        return c
    }

    private static func widgets() -> (metric: DashboardConfig.Widget, list: DashboardConfig.Widget, overview: DashboardConfig.Widget,
                                      battery: DashboardConfig.Widget) {
        let metric = DashboardConfig.Widget(id: "m", type: "metric")
        metric.metric = "battery_percent"
        let list = DashboardConfig.Widget(id: "r", type: "readings")
        list.keys = ["battery_percent", "voltage_v", "temperature_c"]
        let battery = DashboardConfig.Widget(id: "b", type: "battery")
        battery.keys = ["voltage_v", "temperature_c"]
        return (metric, list, DashboardConfig.Widget(id: "o", type: "overview"), battery)
    }

    /// Which cards of an idle scooter carry the footer, and what it says; a learned range is dated by the battery reading.
    @MainActor
    func testFootersOnAnIdleScooter() throws {
        let c = try idleScooter()
        let w = WidgetAgeFooterRenderTests.widgets()
        let state = DashboardState(c)
        let fiveHours = TextCatalog.string("dashboard_age_hours", "5")
        XCTAssertEqual(WidgetCard.age(w.battery, c, state)?.shown, fiveHours)
        XCTAssertEqual(WidgetCard.age(w.list, c, state)?.shown, fiveHours)
        XCTAssertNil(WidgetCard.age(w.metric, c, state), "the header's own time")
        XCTAssertNil(WidgetCard.age(w.overview, c, state), "the newer cards never carry it")
        // The minute tick's date is the minute's start: the footer ages to the clock's own time, so a reading exactly five
        // hours old never shows "4 h".
        let clock = Date()
        let minuteStart = Date(timeIntervalSince1970: (clock.timeIntervalSince1970 / 60).rounded(.down) * 60)
        XCTAssertEqual(WidgetCard.footerNow(minuteStart, clock: clock), clock)
        XCTAssertEqual(WidgetCard.age(w.list, c, state, now: WidgetCard.footerNow(minuteStart.addingTimeInterval(-59)))?.shown, fiveHours)
        // #858 r1: the footer ticks from the oldest reading's own minute: its start is that reading's capture time.
        let temperatureWall = try XCTUnwrap(DataReadings(c)["temperature_c"]?.capturedWallMs)
        XCTAssertEqual(WidgetCard.footerStart(w.list, c), Date(timeIntervalSince1970: Double(temperatureWall) / 1000))
        XCTAssertNil(WidgetCard.footerStart(w.overview, c), "nothing to age")
        // An hour on, with Home untouched, the footer's clock says six hours.
        XCTAssertEqual(WidgetCard.age(w.list, c, state, now: Date().addingTimeInterval(3_600))?.shown,
                       TextCatalog.string("dashboard_age_hours", "6"))
        // The scooter's own range, read five hours ago; Volt's learned range follows the battery reading (three hours,
        // the header's time).
        let range = DashboardConfig.Widget(id: "g", type: "metric")
        range.metric = "remaining_range_km"
        XCTAssertFalse(c.rangeLearned)
        XCTAssertEqual(WidgetCard.age(range, c, state)?.shown, fiveHours)
        // #858 r1: rangeLearned is published, once per change, so the card redraws its date when the learned range
        // takes over.
        var changes: [Bool] = []
        let watch = c.$rangeLearned.dropFirst().sink { changes.append($0) }
        c.learnedRangeKm = { _ in 30 }
        c.refresh()
        c.refresh()
        XCTAssertTrue(c.rangeLearned)
        XCTAssertEqual(changes, [true], "published once, not on every refresh")
        watch.cancel()
        XCTAssertNil(WidgetCard.age(range, c, DashboardState(c)), "dated by the battery reading")
    }

    /// The rule across the day's change, in whatever zone the run has (GitHub's UTC, this Mac's Boise): a reading five
    /// hours old against a header three hours old keeps its footer at every hour around midnight, when one or both
    /// times gain their date ("04 DEC · 11:57 PM" against "1:57 AM"); only the same shown time hides it.
    func testTheFooterHoldsAcrossMidnight() {
        // A pinned zone and both clock styles (#905 r1 P3): the GitHub runner's UTC on a 12-hour clock, and a western zone
        // on a 24-hour clock, so the hours around midnight are the same whatever the runner's own settings.
        for (zoneName, use24Hour) in [("UTC", false), ("UTC", true), ("America/Denver", false), ("America/Denver", true)] {
            let zone = TimeZone(identifier: zoneName)!
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            let midnight = calendar.startOfDay(for: Date())
            let list = DashboardConfig.Widget(id: "r", type: "readings")
            list.keys = ["temperature_c"]
            for hours in [-3.0, -0.5, 0, 0.5, 1, 2, 3, 4.95, 5, 5.5, 6] {
                let now = midnight.addingTimeInterval(hours * 3_600)
                let reading = HistoryReading(key: "temperature_c", label: "temperature_c", group: "Battery", value: "18.0 °C", unit: "°C",
                                             number: 18, capturedWallMs: Int64(now.timeIntervalSince1970 * 1000) - 5 * 3_600_000, live: false)
                let footer = WidgetAgeFooter.text(list, reading: { $0 == "temperature_c" ? reading : nil },
                                                  headerSeen: now.addingTimeInterval(-3 * 3_600), now: now, zone: zone, use24Hour: use24Hour)
                XCTAssertEqual(footer?.shown, TextCatalog.string("dashboard_age_hours", "5"),
                               "\(hours) h from midnight, \(zoneName), \(use24Hour ? "24" : "12")-hour")
            }
        }
    }

    @MainActor
    func testRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let c = try idleScooter()
        let w = WidgetAgeFooterRenderTests.widgets()
        for (name, widget, size) in [("metric", w.metric, CGSize(width: 175, height: 182)), ("readings", w.list, CGSize(width: 361, height: 246)),
                                     ("overview", w.overview, CGSize(width: 361, height: 246)),
                                     ("battery", w.battery, CGSize(width: 361, height: 246))] {
            for scheme in [ColorScheme.light, .dark] {
                let image = render(widget, c, size: size, scheme: scheme)
                try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("age-footer-\(name)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }

    /// Item 8: a card too narrow for its age keeps the clock alone (Tile's footer through ui.statusRungs). The footer line
    /// at narrowing widths, and a narrow Readings card, in English and German at the default and the largest text size.
    @MainActor
    func testNarrowFooterRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let c = try idleScooter()
        let list = WidgetAgeFooterRenderTests.widgets().list
        for language in ["en", "de"] {
            let shown = TextCatalog.render("dashboard_age_minutes", language: language, args: [.text("45")])
            let spoken = TextCatalog.render("dashboard_last_seen", language: language, args: [.text("9:41")])
            for (tag, type) in [("default", DynamicTypeSize.large), ("ax5", DynamicTypeSize.accessibility5)] {
                for width in [16, 24, 32, 40, 56, 80, 120] as [CGFloat] {
                    let line = WidgetAgeFooterLine(shown: shown, spoken: spoken)
                        .frame(width: width).frame(width: 140, height: 90, alignment: .topLeading)
                        .environment(\.dynamicTypeSize, type)
                    try XCTUnwrap(draw(line, size: CGSize(width: 140, height: 90), scheme: .dark).pngData()).write(to: URL(fileURLWithPath: dir)
                        .appendingPathComponent("age-footer-line-\(Int(width))-\(language)-\(tag).png"))
                }
                let card = WidgetCard(widget: list, state: DashboardState(c), connection: c, actions: WidgetActions(), size: CGSize(width: 80, height: 182))
                    .frame(width: 80, height: 182).environment(\.dynamicTypeSize, type).environmentObject(model)
                try XCTUnwrap(draw(card, size: CGSize(width: 80, height: 182), scheme: .dark).pngData()).write(to: URL(fileURLWithPath: dir)
                    .appendingPathComponent("age-footer-narrow-card-\(language)-\(tag).png"))
            }
        }
    }

    @MainActor
    private func render(_ widget: DashboardConfig.Widget, _ c: ScooterConnection, size: CGSize, scheme: ColorScheme) -> UIImage {
        let card = WidgetCard(widget: widget, state: DashboardState(c), connection: c, actions: WidgetActions(), size: size)
            .frame(width: size.width, height: size.height)
            .environmentObject(model)
        return draw(card, size: size, scheme: scheme)
    }

    @MainActor
    private func draw<V: View>(_ view: V, size: CGSize, scheme: ColorScheme) -> UIImage {
        let card = view
            .background(scheme == .dark ? Color(white: 0.07) : Color(white: 0.95))
        let host = UIHostingController(rootView: card)
        host.safeAreaRegions = []
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.4)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}
