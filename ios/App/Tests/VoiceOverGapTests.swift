// What VoiceOver hears where Android's TalkBack has its own words (setContentDescription / setStateDescription), for
// the screens added since the dashboard pass: riding mode's trace chart, the Single reading and Gauge cards, the Add a
// card list, the layout slots, the Widgets shortcut picker, the security switches, the charge-history cursor cells and
// the Scooter card's picture. Each sentence is Android's own catalog string. Synthetic data only.
import XCTest
import VoltKit
@testable import Volt

final class VoiceOverGapTests: XCTestCase {
    func testTheRidingTraceChartSaysWhatItShows() {
        XCTAssertEqual(RidingChart.spoken, "Speed and power over the last minute")
    }

    func testSingleReadingAndGaugeCardsUseAndroidsSentences() {
        let live = WidgetReadings.Value(shown: ShownValue(number: "12", unit: "mph"), text: "12 mph", live: true, has: true)
        let old = WidgetReadings.Value(shown: ShownValue(number: "12", unit: "mph"), text: "12 mph", live: false, has: true)
        let none = WidgetReadings.Value(shown: ShownValue(number: L.noReading, unit: ""), text: L.noReading, live: false, has: false)
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: live, seen: "9:41 AM"), "Speed, 12 mph",
                       "a live reading has no time")
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: old, seen: "9:41 AM"),
                       "Speed, 12 mph, last seen 9:41 AM")
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: old, seen: nil), "Speed, 12 mph, " + L.lastKnown,
                       "no time of its own: last known, as before")
        XCTAssertEqual(WidgetReadings.sentence("speed_mph", label: "Speed", value: none, seen: "9:41 AM"),
                       TextCatalog.string("dashboard_reading", "Speed", L.noReading), "nothing read yet: no time")
        let sport = WidgetReadings.Value(shown: ShownValue(number: "Sport", unit: ""), text: "Sport", live: true, has: true)
        let oldSport = WidgetReadings.Value(shown: ShownValue(number: "Sport", unit: ""), text: "Sport", live: false, has: true)
        XCTAssertEqual(WidgetReadings.sentence("driving_mode", label: "Drive mode", value: sport, seen: nil), "Drive mode, Sport")
        XCTAssertEqual(WidgetReadings.sentence("driving_mode", label: "ignored", value: oldSport, seen: "9:41 AM"),
                       "Drive mode, Sport, last seen 9:41 AM")
    }

    func testTheSeenTimeIsTheLastKnownReadingsOwn() {
        let at: Int64 = 1_764_800_000_000
        func reading(value: String?, live: Bool, at wallMs: Int64 = at) -> HistoryReading {
            HistoryReading(key: "power_w", label: "Power", group: "Battery", value: value, unit: "W", number: 1,
                           capturedWallMs: wallMs, live: live)
        }
        XCTAssertEqual(WidgetReadings.seenMs(reading(value: "15 W", live: false)), at)
        XCTAssertNil(WidgetReadings.seenMs(reading(value: "15 W", live: true)), "live")
        XCTAssertNil(WidgetReadings.seenMs(reading(value: nil, live: false)), "not reported")
        XCTAssertNil(WidgetReadings.seenMs(reading(value: "15 W", live: false, at: 0)), "undated")
        XCTAssertNil(WidgetReadings.seenMs(nil))
    }

    func testTheLockAlreadyOnHomeSaysSo() {
        XCTAssertEqual(WidgetsPaletteSheet.state(present: true), "Already on Home")
        XCTAssertEqual(WidgetsPaletteSheet.state(present: false), "")
    }

    func testRestoreNamesItsSlot() throws {
        let config = DashboardConfig(store: MemoryDashboardStore(), profileId: "voiceover")
        XCTAssertTrue(config.saveSlot(1, "Commute", 2))
        XCTAssertEqual(WidgetsLayoutSheet.restoreSpoken(0, config.slot(0)), "Restore slot 1")
        XCTAssertEqual(WidgetsLayoutSheet.restoreSpoken(1, try XCTUnwrap(config.slot(1))), "Restore slot 2, Commute")
    }

    func testWidgetsShortcutChoicesSayTheirGroupAndState() {
        XCTAssertEqual(QuickActionPicker.spoken("Lights", group: "Controls", selected: false, toggle: false), "Lights, Controls")
        XCTAssertEqual(QuickActionPicker.spoken("Lights", group: "Controls", selected: false, toggle: true), "Lights, Controls, toggle")
        XCTAssertEqual(QuickActionPicker.spoken("Lights", group: "Controls", selected: true, toggle: true), "Lights, Controls, selected",
                       "one already on the card")
    }

    func testASwitchWithNoReportedStateSaysSo() {
        XCTAssertEqual(SwitchStateNotReported.words, "Not reported")
    }

    func testChargeCursorCellsUseAndroidsSentence() {
        XCTAssertEqual(ReadingsAtCursor.cellSpoken("Voltage", reading: "41.2 V", stamp: TextCatalog.string("stats_charge_sample_at", "12:03")),
                       "Voltage: 41.2 V, At 12:03")
    }

    func testTheScooterCardsPictureIsNamed() {
        XCTAssertEqual(ScooterWidget.pictureSpoken(photo: false, nil), "Scooter")
        XCTAssertEqual(ScooterWidget.pictureSpoken(photo: true, nil), TextCatalog.string("ui_photo_scooter"))
        // #882 r1 F05: a known model's photo is named as ScooterPhotos names it.
        let ut5 = DeviceDescriptor.of(serial: nil, advertisedPid: "25382", advertisedWallMs: 1)
        XCTAssertEqual(ScooterWidget.pictureSpoken(photo: true, ut5), ParkedPhoto.label(for: ut5))
        XCTAssertNotEqual(ParkedPhoto.label(for: ut5), TextCatalog.string("ui_photo_scooter"), "the model is named")
    }

    // MARK: #882 round 1's follow-ups

    /// A kept reading with its own time says "last seen" that time; an older cache entry with no time of its own (dated
    /// only by its snapshot) says "last known"; the odometer goes through the carry record's time (wired for a saved
    /// scooter); Volt's learned range is dated by the battery reading it follows. The Scooter card's readings say the
    /// same sentences.
    @MainActor
    func testLastKnownReadingsAreDatedByTheirOwnTime() throws {
        let suite = "volt-voiceover-seen-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { settings.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: root)
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        let snapshot: Int64 = 1_764_800_000_000, battery = snapshot - 60_000, temperature = snapshot - 120_000, odometer = snapshot - 180_000
        let kept = LastKnownReadings(capturedWallMs: snapshot, entries: [
            .init(key: "battery_percent", value: "64 %", number: 64, sourceCmd: 0x72, capturedWallMs: battery),
            .init(key: "voltage_v", value: "51.2 V", number: 51.2, sourceCmd: 0x72),
            .init(key: "temperature_c", value: "18 °C", number: 18, sourceCmd: 0x72, capturedWallMs: temperature),
            .init(key: "odometer_km", value: "1234.5 km", number: 1234.5, sourceCmd: 0x91, capturedWallMs: odometer),
            .init(key: "remaining_range_km", value: "20 km", number: 20, sourceCmd: 0x72, capturedWallMs: temperature),
        ])
        LastKnownStore(defaults: settings).save(kept, for: scooter.id)
        let c = try XCTUnwrap(model.makeConnection(scooter.id, addPick: nil))
        defer { c.close() }
        let readings = WidgetReadings(connection: c, state: DashboardState(c))
        XCTAssertEqual(readings.seenMs("battery_percent"), battery)
        XCTAssertEqual(readings.seenMs("temperature_c"), temperature)
        XCTAssertNil(readings.seenMs("voltage_v"), "no time of its own: never the snapshot's")
        XCTAssertEqual(readings.spoken("voltage_v"), TextCatalog.string("dashboard_reading", readings.label("voltage_v"),
                                                                        readings.value("voltage_v").spoken))
        XCTAssertTrue(readings.spoken("voltage_v").hasSuffix(L.lastKnown))
        XCTAssertNotNil(c.odometerShownWall, "a saved scooter's odometer goes through its carry record")
        XCTAssertEqual(readings.seenMs("odometer_km"), odometer, "no carry: the reading's own time")
        XCTAssertEqual(readings.seenMs("remaining_range_km"), temperature, "the scooter's own range")
        c.learnedRangeKm = { _ in 30 }
        c.refresh()
        XCTAssertTrue(c.rangeLearned)
        XCTAssertEqual(WidgetReadings(connection: c, state: DashboardState(c)).seenMs("remaining_range_km"), battery,
                       "Volt's learned range: the battery reading's time")
        XCTAssertTrue(WidgetReadings.ownTime(updatedMs: 5, keptOwn: false))
        XCTAssertTrue(WidgetReadings.ownTime(updatedMs: 0, keptOwn: true))
        XCTAssertFalse(WidgetReadings.ownTime(updatedMs: 0, keptOwn: false))
    }
}
