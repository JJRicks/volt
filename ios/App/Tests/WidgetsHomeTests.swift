// Widgets Home on the iPhone (Views/Widgets, Home/AppModel+Widgets): Home style's choice under Android's keys, each
// scooter's dashboard stored in Android's text (the simulation's in memory only), the grid's columns and frames, the
// dock's subjects and the Setting tiles' names, against the Java's rules.

import XCTest
import SwiftUI
import VoltKit
@testable import Volt

final class WidgetsHomeTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUp() {
        suite = "volt-widgets-tests-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        clock = ManualScheduler()
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { [unowned self] in self.clock }, policyClock: clock)
    }

    override func tearDown() { settings.removePersistentDomain(forName: suite) }

    func testHomeStyleIsStoredUnderAndroidsKeys() {
        XCTAssertFalse(model.widgetsHome, "a new iPhone installation: Clean")
        XCTAssertEqual(settings.string(forKey: "home_style"), "clean", "the launch seed stores Clean (#745 review: pre-Hub restores)")
        XCTAssertEqual(settings.string(forKey: "home_style_origin"), "install")
        XCTAssertFalse(settings.bool(forKey: "home_style_chosen"), "unchosen, as a new Android phone whose setup skipped the style")
        model.setWidgetsHome(true)
        XCTAssertTrue(model.widgetsHome)
        XCTAssertEqual(settings.string(forKey: "home_style"), "widgets")
        XCTAssertEqual(settings.string(forKey: "home_style_origin"), "install")
        XCTAssertTrue(settings.bool(forKey: "home_style_chosen"))
        model.setWidgetsHome(false)
        XCTAssertEqual(settings.string(forKey: "home_style"), "clean")
        XCTAssertEqual(settings.string(forKey: "home_style_origin"), "install", "a known origin is never rewritten")
        settings.removeObject(forKey: "home_style")
        settings.set("update", forKey: "home_style_origin")
        XCTAssertTrue(model.widgetsHome, "a restored earlier owner's origin keeps Widgets, as Android's seed")
    }

    func testASavedScootersDashboardIsStoredInAndroidsText() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        let config = model.dashboard(for: c)
        XCTAssertEqual(config.widgets.map(\.type), ["overview", "lockbar", "tiles", "shortcuts", "ride", "capacity"])
        let stored = try XCTUnwrap(settings.string(forKey: "dashboard_v1_" + scooter.id.uuidString))
        XCTAssertEqual(stored, config.widgetsJson())
        XCTAssertTrue(stored.hasPrefix("[{\"id\":\""))
        XCTAssertTrue(stored.contains("\"min\":0,\"max\":100,\"advertisedWh\":0"), "Android's number forms")
        XCTAssertEqual(settings.integer(forKey: "dashboard_columns"), 5, "a first dashboard: five columns")
        XCTAssertNotNil(settings.string(forKey: "dashboard_slot_v1_" + scooter.id.uuidString + "_2"), "the example in slot 3")
        let reread = DashboardConfig(store: UserDefaultsDashboardStore(settings), profileId: scooter.id.uuidString)
        XCTAssertEqual(reread.widgetsJson(), stored, "read back unchanged")
        XCTAssertTrue(model.dashboard(for: c) === config, "one config per scooter")
    }

    func testTheSimulationsDashboardStaysInMemory() {
        let c = model.startSimulation()
        let config = model.dashboard(for: c)
        XCTAssertEqual(config.widgets.count, 6)
        XCTAssertFalse(settings.dictionaryRepresentation().keys.contains { $0.hasPrefix("dashboard_") }, "nothing in Volt's settings")
        c.close()
    }

    func testUserDefaultsStoreKeepsAndroidsTypes() {
        let store = UserDefaultsDashboardStore(settings)
        XCTAssertTrue(store.commit([("dashboard_columns", .int(3)), ("dashboard_empty_example_v1_p", .bool(true)), ("dashboard_v1_p", .string("[]"))]))
        XCTAssertEqual(store.value("dashboard_columns"), .int(3))
        XCTAssertEqual(store.value("dashboard_empty_example_v1_p"), .bool(true))
        XCTAssertEqual(store.value("dashboard_v1_p"), .string("[]"))
        XCTAssertEqual(Set(store.keys()), ["dashboard_columns", "dashboard_empty_example_v1_p", "dashboard_v1_p"])
        store.commit([("dashboard_v1_p", nil)])
        XCTAssertNil(store.value("dashboard_v1_p"))
    }

    /// DashboardScreen.Grid: Adaptive is a column per 150, one to four; a choice stays within maximumColumns.
    func testColumnsAndFramesAsTheGrid() {
        XCTAssertEqual(WidgetsGrid.columns(requested: 0, width: 357), 2)
        XCTAssertEqual(WidgetsGrid.columns(requested: 0, width: 100), 1)
        XCTAssertEqual(WidgetsGrid.columns(requested: 0, width: 900), 4)
        XCTAssertEqual(WidgetsGrid.columns(requested: 5, width: 357), 5)
        XCTAssertEqual(WidgetsGrid.columns(requested: 6, width: 357), 5, "six columns from 480 only")
        XCTAssertEqual(WidgetsGrid.columns(requested: 6, width: 600), 6)
        XCTAssertEqual(WidgetsGrid.columns(requested: 5, width: 240), 1)
        // Five columns on 357 pt: a column is (357 + 10) / 5 = 73.4; a card spans its cells less the 10 pt gap.
        let f = WidgetsGrid.frame(DashboardLayout.Cell("a", 3, 2, 2, 1), columnWidth: 73.4, rowHeight: 64)
        XCTAssertEqual(f.minX, 220)
        XCTAssertEqual(f.width, 367 - 220 - 10)
        XCTAssertEqual(f.minY, 128)
        XCTAssertEqual(f.height, 54)
    }

    /// HubPages.dockSubjects: as many of the dock order as fit beside All at 60 pt each, shown in Home's order.
    func testDockSubjectsAsHubPages() {
        let all = Set(HubPages.subjects)
        XCTAssertEqual(WidgetsDockRule.subjects(width: 357, textScale: 1, available: all), ["ride", "battery", "controls", "data"])
        XCTAssertEqual(WidgetsDockRule.subjects(width: 376, textScale: 1, available: all), ["ride", "battery", "controls", "lights", "data"],
                       "Android's 412 dp phone: five beside All")
        XCTAssertEqual(WidgetsDockRule.subjects(width: 480, textScale: 1, available: all), HubPages.subjects)
        XCTAssertEqual(WidgetsDockRule.subjects(width: 357, textScale: 2, available: all), ["ride"])
        XCTAssertEqual(WidgetsDockRule.subjects(width: 30, textScale: 1, available: all), ["ride"], "always at least one")
        XCTAssertEqual(WidgetsDockRule.shortName(HubPages.battery), TextCatalog.string("hub_subject_battery_short"))
    }

    func testCardsNamesAsAndroid() {
        XCTAssertEqual(WidgetCard.untitled("overview"), true)
        XCTAssertEqual(WidgetCard.untitled("metric"), false)
        XCTAssertEqual(WidgetCard.frameless("tiles"), true)
        XCTAssertEqual(DashboardRecorderWords.clock(65_000), "1:05")
        XCTAssertEqual(DashboardRecorderWords.clock(3_725_000), "1:02:05")
        XCTAssertEqual(WidgetReadings.limited(["a", "a", "b", "c", "d", "e"], 0), ["a", "b", "c", "d"])
        XCTAssertEqual(WidgetReadings.limited([], 1), ["power_w", "temperature_c", "battery_health_percent"])
    }

    func testShortcutColumnsAsQuickAccessGrid() {
        // A column per 72 pt of text plus the 6 pt gap, at most four and at most the count; four never as three and one.
        XCTAssertEqual(ShortcutsWidget.columns(count: 4, width: 120, textScale: 1), 1)
        XCTAssertEqual(ShortcutsWidget.columns(count: 4, width: 150, textScale: 1), 2)
        XCTAssertEqual(ShortcutsWidget.columns(count: 4, width: 240, textScale: 1), 2, "four in two rows, not three and one")
        XCTAssertEqual(ShortcutsWidget.columns(count: 3, width: 240, textScale: 1), 3)
        XCTAssertEqual(ShortcutsWidget.columns(count: 8, width: 400, textScale: 1), 4)
        XCTAssertEqual(ShortcutsWidget.columns(count: 4, width: 150, textScale: 2), 1, "text grows the columns")
        XCTAssertEqual(ShortcutsWidget.columns(count: 0, width: 300, textScale: 1), 1)
    }

    /// #907 r1 F03 / #900 r2 F01: the widest word is measured in the font, not counted in letters. "iiiiiiiiii" has the
    /// most letters but "WWWW" is wider: the text is never narrower than "WWWW", so no line break falls inside it.
    func testWordWrapMeasuresTheWidestWordNotTheLongest() {
        let font = UIFont.systemFont(ofSize: 17)
        func narrowest(_ view: some View) -> CGFloat {
            UIHostingController(rootView: view.font(.system(size: 17))).sizeThatFits(in: CGSize(width: 1, height: 10_000)).width
        }
        let wide = ("WWWW" as NSString).size(withAttributes: [.font: font]).width
        let many = ("iiiiiiiiii" as NSString).size(withAttributes: [.font: font]).width
        XCTAssertGreaterThan(wide, many, "the premise: fewer letters, wider")
        XCTAssertGreaterThanOrEqual(narrowest(WordWrapText(text: "iiiiiiiiii WWWW")), wide - 0.5)
        XCTAssertGreaterThanOrEqual(narrowest(WordWrapText(text: "iiiiiiiiii WWWW", lines: 2)), wide - 0.5)
        XCTAssertGreaterThanOrEqual(narrowest(WholeWordWrap(text: "iiiiiiiiii WWWW")), wide - 0.5)
        // The tooltip's ladder measures each word too.
        let measure = { (s: String, scale: CGFloat) in (s as NSString).size(withAttributes: [.font: font]).width * scale }
        XCTAssertEqual(WidgetTooltip.rung("iiiiiiiiii WWWW", short: nil, room: wide - 1, width: measure).scale, 0.8,
                       "WWWW doesn't fit at full size, though the longest word by letters would")
    }

    /// #745 review F16: a row picked in the dock's All sheet closes it and opens the page on Home's stack.
    @MainActor
    func testAllSheetOpensThePageOnHomesStack() {
        let router = Router()
        var closed = false
        let battery = Route(HubPages.battery)
        WidgetsDockRule.openFromAll(battery, router: router) { closed = true }
        XCTAssertTrue(closed)
        XCTAssertEqual(router.path, [battery])
    }

    /// #769 round 2: the All sheet starts with Search, then Settings (HubDock.allSheet), and Search from there is a fresh
    /// open: an empty field, so the keyboard comes up (SearchLanding.startFresh).
    @MainActor
    func testAllSheetListsSearchThenSettingsAndSearchOpensFresh() {
        XCTAssertEqual(WidgetsDockRule.allPages, [HubPages.search, HubPages.settings])
        for page in WidgetsDockRule.allPages { XCTAssertTrue(AreaRegistry.shared.hasPage(page), page) }
        SearchLanding.shared.query = "brake"
        let router = Router()
        WidgetsDockRule.openFromAll(Route(HubPages.search), router: router) {}
        XCTAssertEqual(router.path, [Route(HubPages.search)])
        XCTAssertEqual(SearchLanding.shared.query, "", "a fresh open never keeps the last query")
        SearchLanding.shared.query = "brake"
        WidgetsDockRule.openFromAll(Route(HubPages.settings), router: router) {}
        XCTAssertEqual(SearchLanding.shared.query, "brake", "only Search's own opens clear it")
        SearchLanding.shared.query = ""
    }

    /// #745 review F14: the gauge's arc is the metric reading against the metric bounds, whatever units are shown.
    func testGaugeArcIsMetric() {
        XCTAssertEqual(GaugeWidget.fraction(40.2336, minimum: 0, maximum: 50), 0.804672, accuracy: 0.000_001, "25 mph on a 0-50 km/h gauge")
        XCTAssertEqual(GaugeWidget.fraction(nil, minimum: 0, maximum: 50), 0)
        XCTAssertEqual(GaugeWidget.fraction(80, minimum: 0, maximum: 50), 1)
        XCTAssertEqual(GaugeWidget.fraction(-5, minimum: 0, maximum: 50), 0)
    }

    // MARK: editing (Widgets PR 2)

    private func savedEditor() throws -> (WidgetsEditor, SavedScooter) {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let editor = model.widgetsEditor(for: try XCTUnwrap(model.connection))
        editor.grid = DashboardEdits.GridContext(columns: 2, widthDp: 361, textScale: 1)
        editor.displayed = editor.config.layout(2, nil)
        return (editor, scooter)
    }

    /// #936 F03: an open Size or Position picker reads the card again from a new grid (the iPhone Duo folded under it),
    /// so Apply never saves a size or place picked against the old one.
    func testSizeAndPositionPickersReadANewGrid() throws {
        let (editor, _) = try savedEditor()
        editor.grid = DashboardEdits.GridContext(columns: 4, widthDp: 915, textScale: 1)
        editor.displayed = editor.config.layout(4, nil, availableWidthDp: 915, gapDp: 10, textScale: 1)
        let wide = try XCTUnwrap(editor.config.widgets.first { (editor.cell($0)?.w ?? 0) > 2 }, "a card wider than two columns")
        XCTAssertGreaterThan(WidgetSizeSheet.values(editor, wide).w, 2)
        editor.grid = DashboardEdits.GridContext(columns: 2, widthDp: 434, textScale: 1)
        editor.displayed = editor.config.layout(2, nil, availableWidthDp: 434, gapDp: 10, textScale: 1)
        let now = try XCTUnwrap(editor.cell(wide))
        XCTAssertEqual(WidgetSizeSheet.values(editor, wide).w, now.w, "the new grid's width for the card")
        XCTAssertLessThanOrEqual(WidgetSizeSheet.values(editor, wide).w, 2)
        let place = WidgetPositionSheet.values(editor, wide)
        XCTAssertEqual(place.column, now.x + 1)
        XCTAssertEqual(place.row, now.y + 1)
        XCTAssertLessThanOrEqual(place.column, 2)
    }

    /// The pencil and Done: editing is kept under Android's dashboard_editing; each session's history starts empty.
    func testEditingIsKeptAndEachSessionStartsAFreshHistory() throws {
        let (editor, scooter) = try savedEditor()
        XCTAssertFalse(editor.editing)
        editor.toggleEditing()
        XCTAssertTrue(editor.editing)
        XCTAssertTrue(settings.bool(forKey: "dashboard_editing"))
        let tiles = try XCTUnwrap(editor.config.widgets.first { $0.type == "tiles" })
        editor.move(tiles, column: 0, row: 0)
        XCTAssertTrue(editor.canUndo)
        editor.toggleEditing()
        XCTAssertFalse(settings.bool(forKey: "dashboard_editing"))
        XCTAssertFalse(editor.canUndo, "Done ends the history")
        model.forgetDashboards()
        settings.set(true, forKey: "dashboard_editing")
        model.showIdle(scooter.id)
        XCTAssertTrue(model.widgetsEditor(for: try XCTUnwrap(model.connection)).editing, "a relaunch keeps editing on")
    }

    /// A move is saved in Android's text, undone and redone (DashboardEditHistory), and nothing moves outside editing.
    func testMoveUndoRedoAreSaved() throws {
        let (editor, scooter) = try savedEditor()
        let key = "dashboard_v1_" + scooter.id.uuidString
        let before = try XCTUnwrap(settings.string(forKey: key))
        let tiles = try XCTUnwrap(editor.config.widgets.first { $0.type == "tiles" })
        editor.move(tiles, column: 0, row: 0)
        XCTAssertEqual(settings.string(forKey: key), before, "not editing: nothing moves")
        editor.toggleEditing()
        editor.move(tiles, column: 0, row: 0)
        let moved = try XCTUnwrap(settings.string(forKey: key))
        XCTAssertNotEqual(moved, before)
        XCTAssertEqual(editor.config.layout(2, nil).first { $0.id == tiles.id }?.y, 0)
        editor.step(forward: false)
        XCTAssertEqual(settings.string(forKey: key), before, "Undo saves the layout before the move")
        XCTAssertTrue(editor.canRedo)
        editor.step(forward: true)
        XCTAssertEqual(settings.string(forKey: key), moved)
    }

    /// Add widget puts the new card at the end, Remove and Duplicate are single steps, and the palette's limit holds.
    func testAddRemoveDuplicate() throws {
        let (editor, _) = try savedEditor()
        editor.toggleEditing()
        let count = editor.config.widgets.count
        let gauge = try XCTUnwrap(editor.add("gauge"))
        XCTAssertEqual(editor.config.widgets.count, count + 1)
        XCTAssertEqual(editor.config.widgets.last?.id, gauge.id)
        editor.duplicate(gauge)
        XCTAssertEqual(editor.config.widgets.count, count + 2)
        editor.remove(gauge)
        XCTAssertEqual(editor.config.widgets.count, count + 1)
        XCTAssertFalse(editor.config.widgets.contains { $0.id == gauge.id })
        editor.step(forward: false)
        XCTAssertTrue(editor.config.widgets.contains { $0.id == gauge.id }, "Undo brings the removed card back")
        while !editor.full { XCTAssertNotNil(editor.add("note")) }
        XCTAssertNil(editor.add("note"), "at the limit nothing is added")
    }

    /// #745 review: Setting tiles follow a model identified after Home first read the dashboard (never mid-edit).
    func testSettingTilesFollowALaterModel() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        let editor = model.widgetsEditor(for: c)
        let before = editor.config.widgets.first { $0.type == "shortcuts" }?.quickActions
        var known = scooter
        known.advertisedPid = "24431"
        model.store.put(known)
        let after = model.widgetsEditor(for: c).config.widgets.first { $0.type == "shortcuts" }?.quickActions
        XCTAssertNotEqual(before, after, "the GT3 Max's own Setting tiles")
        XCTAssertEqual(after, ModelTiles.settingTiles(model.homeDescriptor))
    }

    /// #745 review F04: Odometer and Range carry their metric number, so their gauges place it on the metric bounds.
    func testOdometerAndRangeCarryTheirMetricNumber() {
        let v = WidgetReadings.Value(ReadingValue(number: "12.4", unit: "mi", raw: 20, live: true))
        XCTAssertEqual(v.metric, 20)
        XCTAssertNil(WidgetReadings.Value(ReadingValue(number: nil, unit: "", raw: nil, live: false)).metric)
    }

    /// EditorBar.onMeasure: a short card keeps the resize lane; narrow cards fold Duplicate and Remove into a menu.
    func testEditorBarRules() {
        let lockbar = WidgetEditBar<EmptyView>.rule(width: 361, height: 54, type: "lockbar")
        XCTAssertEqual(lockbar.inset, 48, "a one-row card leaves the corner its lane")
        XCTAssertEqual(lockbar.columns, 4)
        XCTAssertFalse(lockbar.compact)
        XCTAssertFalse(lockbar.atEnd, "lock cards keep their controls where they were")
        let wide = WidgetEditBar<EmptyView>.rule(width: 361, height: 246, type: "overview")
        XCTAssertEqual(wide.inset, 0)
        XCTAssertTrue(wide.atEnd, "361 - 4 x 52 leaves the title its 96")
        XCTAssertEqual(wide.target, 52)
        let narrowShort = WidgetEditBar<EmptyView>.rule(width: 120, height: 54, type: "metric")
        XCTAssertTrue(narrowShort.single, "72 pt beside the lane: the grip alone")
        let twoColumns = WidgetEditBar<EmptyView>.rule(width: 120, height: 182, type: "metric")
        XCTAssertEqual(twoColumns.columns, 2)
        XCTAssertFalse(twoColumns.compact)
        XCTAssertEqual(twoColumns.target, 48)
    }

    /// The palette's pick (pendingAddedWidgetId): the new card stays off Home, out of Undo and unsaved until its
    /// options' Save; one lock card per dashboard.
    func testAddedCardJoinsAtItsOptionsSave() throws {
        let (editor, scooter) = try savedEditor()
        editor.toggleEditing()
        let key = "dashboard_v1_" + scooter.id.uuidString
        let before = try XCTUnwrap(settings.string(forKey: key))
        let gauge = try XCTUnwrap(editor.draft("gauge"))
        XCTAssertFalse(editor.config.widgets.contains { $0 === gauge })
        gauge.title = "Speed"
        XCTAssertEqual(settings.string(forKey: key), before, "an option set before Save stores nothing")
        XCTAssertFalse(editor.canUndo)
        XCTAssertTrue(editor.add(gauge))
        XCTAssertTrue(editor.config.widgets.contains { $0 === gauge })
        XCTAssertTrue(try XCTUnwrap(settings.string(forKey: key)).contains("Speed"))
        XCTAssertTrue(editor.canUndo, "Save is one Undo step")
        XCTAssertFalse(editor.add(gauge), "never twice")
        XCTAssertTrue(editor.hasLock)
        XCTAssertNil(editor.draft("lockbar"), "one lock card per dashboard")
    }

    /// changedWidget: a card already on Home saves each option at once, outside Undo.
    func testOptionsOfACardOnHomeSaveAtOnce() throws {
        let (editor, scooter) = try savedEditor()
        editor.toggleEditing()
        let key = "dashboard_v1_" + scooter.id.uuidString
        let note = try XCTUnwrap(editor.config.widgets.first { $0.type != "note" })
        note.title = "Mine"
        note.color = 2
        editor.optionsChanged()
        let stored = try XCTUnwrap(settings.string(forKey: key))
        XCTAssertTrue(stored.contains("Mine"))
        XCTAssertFalse(editor.canUndo, "options never join Undo, as on Android")
    }

    /// The rows each type's options show, in options' order.
    func testOptionRowsByType() {
        XCTAssertEqual(WidgetOptionsSheet.rows("gauge"), ["metric", "minimum", "maximum"])
        XCTAssertEqual(WidgetOptionsSheet.rows("scooter"), ["name", "readings"])
        XCTAssertEqual(WidgetOptionsSheet.rows("lock"), ["disconnect"])
        XCTAssertEqual(WidgetOptionsSheet.rows("lockbar"), ["disconnect"])
        XCTAssertEqual(WidgetOptionsSheet.rows("shortcuts"), ["quick"])
        XCTAssertEqual(WidgetOptionsSheet.rows("note"), ["note"])
        XCTAssertEqual(WidgetOptionsSheet.rows("capacity"), ["capacity"])
        XCTAssertEqual(WidgetOptionsSheet.rows("tiles"), ["readings"])
        XCTAssertEqual(WidgetOptionsSheet.rows("trip"), [])
    }

    /// F20: Restore defaults' Undo waits under dashboard_restore_undo_v1_ for a relaunch while editing; a newer step,
    /// Undo or Done ends it.
    func testRestoreDefaultsUndoSurvivesARelaunch() throws {
        let (editor, scooter) = try savedEditor()
        editor.toggleEditing()
        let undoKey = "dashboard_restore_undo_v1_" + scooter.id.uuidString
        editor.remove(try XCTUnwrap(editor.config.widgets.last))
        let custom = editor.config.widgets.map(\.id)
        XCTAssertTrue(editor.restoreDefaults())
        XCTAssertNotNil(settings.string(forKey: undoKey))
        model.forgetDashboards()
        let relaunched = model.widgetsEditor(for: try XCTUnwrap(model.connection))
        XCTAssertTrue(relaunched.editing)
        XCTAssertTrue(relaunched.canUndo, "the restore comes back into Undo")
        relaunched.step(forward: false)
        XCTAssertEqual(relaunched.config.widgets.map(\.id), custom)
        XCTAssertNil(settings.string(forKey: undoKey), "Undo ends the offer")
        XCTAssertTrue(relaunched.restoreDefaults())
        XCTAssertNotNil(settings.string(forKey: undoKey))
        relaunched.grid = DashboardEdits.GridContext(columns: 2, widthDp: 361, textScale: 1)
        relaunched.displayed = relaunched.config.layout(2, nil)
        relaunched.move(try XCTUnwrap(relaunched.config.widgets.last), column: 0, row: 0)
        XCTAssertNil(settings.string(forKey: undoKey), "a newer step ends the offer")
        XCTAssertTrue(relaunched.restoreDefaults())
        relaunched.toggleEditing()
        XCTAssertNil(settings.string(forKey: undoKey), "Done ends it")
    }

    /// Grid.scrollFrame: 9 pt a frame within 64 pt of the visible top or bottom.
    func testEdgeScrollBands() {
        XCTAssertEqual(WidgetEdgeScroll.speed(100, top: 50, bottom: 800), -9)
        XCTAssertEqual(WidgetEdgeScroll.speed(120, top: 50, bottom: 800), 0)
        XCTAssertEqual(WidgetEdgeScroll.speed(740, top: 50, bottom: 800), 9)
        XCTAssertEqual(WidgetEdgeScroll.speed(700, top: 50, bottom: 800), 0)
    }

    /// The overview card follows Home style's two while its list is the stock pair; forgetHomeReadings puts them back;
    /// Scooter name renames the scooter Home shows.
    func testHomeReadingsAndScooterName() throws {
        let (_, scooter) = try savedEditor()
        let other = try XCTUnwrap(HomeReadings.catalog.first { !HomeReadings.defaults.contains($0) })
        model.chooseHomeReading(0, other)
        XCTAssertEqual(model.homeReadingKeys().first, other)
        model.forgetHomeReadings()
        XCTAssertEqual(model.homeReadingKeys(), HomeReadings.defaults)
        XCTAssertTrue(model.renameActiveScooter("Red one"))
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "Red one")
        // #813 r1 F01: Home's header (the connection's title) follows at once.
        XCTAssertEqual(model.connection?.title, "Red one")
        XCTAssertEqual(DashboardState(try XCTUnwrap(model.connection)).title, "Red one")
        // F02: never in the simulation.
        _ = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        XCTAssertFalse(model.renameActiveScooter("Sim"))
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "Red one")
    }

    /// DashboardScreen.cardLabel: the cards add no "(direction unknown)" (#795 r1 F05); a signed reading takes its short name.
    func testCardLabelsAsAndroids() {
        XCTAssertFalse(WidgetReadings.cardLabel("power_w").contains("("))
        XCTAssertFalse(WidgetReadings.cardLabel("current_a").contains("("))
        // The narrow rungs too, whatever the scooter's current carries (the simulation's is unsigned until a sign is seen).
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        let readings = WidgetReadings(connection: c, state: DashboardState(c))
        for key in ["power_w", "current_a"] {
            XCTAssertFalse(readings.rungs(key).contains { $0.contains(L.directionUnknown) }, key)
        }
        XCTAssertEqual(WidgetReadings.cardLabel("remaining_range_km"), TextCatalog.string("dashboard_estimated_range"))
        XCTAssertEqual(WidgetReadings.cardLabel("driving_mode"), L.driveMode)
    }

    /// drawChart's caption: the reading and window; the window alone under a title that is the reading's own name; the
    /// scooter's range in its own words; the simulation's sample line.
    func testChartCaptions() {
        let chart = DashboardConfig.Widget(id: "c", type: "live")
        chart.metric = "power_w"
        chart.windowMs = 30 * 60_000
        let rungs = WidgetChartWidget.caption(chart, key: "power_w", simulating: false)
        XCTAssertEqual(rungs.first, VoltDashboard.cardLabel("power_w") + " · 30 minutes")
        chart.title = "Battery power"
        XCTAssertTrue(WidgetChartWidget.caption(chart, key: "power_w", simulating: false).contains("30 minutes"), "named: the window alone")
        chart.metric = "remaining_range_km"
        XCTAssertEqual(WidgetChartWidget.caption(chart, key: "remaining_range_km", simulating: false).first,
                       TextCatalog.string("dashboard_range_reported") + " · 30 minutes")
        XCTAssertEqual(WidgetChartWidget.caption(chart, key: "power_w", simulating: true).last, "Sample · 30 minutes")
        // #819 r2 F03: an unnamed chart's words always name the reading; past them WidgetLabel shows its icon with the
        // window, then the icon alone, never the window alone.
        chart.title = ""
        chart.metric = "power_w"
        let unnamed = WidgetChartWidget.caption(chart, key: "power_w", simulating: false)
        XCTAssertFalse(unnamed.contains("30 minutes"))
        XCTAssertTrue(unnamed.allSatisfy { $0.hasSuffix(" · 30 minutes") })
        XCTAssertEqual(WidgetChartWidget.englishLabel("power_w"), "Battery power")
        // #819 r2 F02: the chart's refresh task follows its reading and window, not only its id (restoreSlot keeps ids).
        let before = WidgetChartWidget.tickKey(chart)
        chart.metric = "speed_kmh"
        XCTAssertNotEqual(WidgetChartWidget.tickKey(chart), before)
        let reading = WidgetChartWidget.tickKey(chart)
        chart.windowMs = 60 * 60_000
        XCTAssertNotEqual(WidgetChartWidget.tickKey(chart), reading)
        // #819 r1 F06: Reported health's detail stacks under 220 pt times the text scale (layoutHealth).
        XCTAssertTrue(WidgetHealthTop.stacks(width: 175, textScale: 1))
        XCTAssertFalse(WidgetHealthTop.stacks(width: 361, textScale: 1))
        XCTAssertTrue(WidgetHealthTop.stacks(width: 300, textScale: 1.5))
        XCTAssertFalse(WidgetHealthTop.stacks(width: 230, textScale: 0.8), "a smaller text scale never narrows the rule")
        // #819 r1 F01: the charts' heights leave the plot room (PlotFrame's 40 pt top and 35 pt bottom).
        for type in ["live", "history", "health"] {
            XCTAssertTrue(DataChartCanvas.PlotFrame(size: CGSize(width: 175, height: WidgetChartWidget.chartHeight(type))).valid, type)
        }
    }

    /// #813 r1 F11: a Lock tile reads the lock bar, never a control row; F07: each colour draws differently.
    /// #819 r1 F05: clearing this scooter's history tells its connection, whose charts drop their points.
    /// #839 r1: a reading's tooltip is Android's label(key), cardLabel's full name, also before the scooter supplies it.
    func testTooltipsUseTheFullName() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        let readings = WidgetReadings(connection: c, state: DashboardState(c))
        for key in TripWidget.keys + ["battery_percent", "voltage_v", "power_w", "remaining_range_km", "driving_mode"] {
            XCTAssertEqual(readings.tooltip(key), WidgetReadings.cardLabel(key), key)
        }
        // A key with no template keeps the card's own name.
        XCTAssertEqual(readings.tooltip("no_such_key"), readings.label("no_such_key"))
    }

    /// #841 r1: the clear's cutoff is the connection's own session clock, taken at the clear: a reading reported before it
    /// stays out of every Live trend (one made after the clear too) until the scooter reports it again; never moved back.
    func testLiveTrendClearCutoffIsMonotonic() throws {
        let c = model.startSimulation()
        clock.advance(3_000)
        XCTAssertTrue(c.reportedSinceClear("battery_percent"), "no clear yet")
        let before = try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == "battery_percent" }?.updatedMs)
        c.historyCleared()
        let cut = try XCTUnwrap(c.historyClearedMs)
        XCTAssertGreaterThanOrEqual(cut, before)
        XCTAssertFalse(c.reportedSinceClear("battery_percent"), "reported before the clear")
        XCTAssertFalse(c.reportedSinceClear("no_such_key"))
        clock.advance(6_000)
        let after = try XCTUnwrap(c.readings.groups.flatMap(\.metrics).first { $0.key == "battery_percent" }?.updatedMs)
        XCTAssertGreaterThan(after, cut, "the simulation reported again")
        XCTAssertTrue(c.reportedSinceClear("battery_percent"))
        // #856 r1: in the clear's own millisecond, a report counts unless it is the one the reading had at the clear.
        XCTAssertTrue(ScooterConnection.reportedSince(5_000, cut: 5_000, atClear: 4_000), "reported again in that ms")
        XCTAssertTrue(ScooterConnection.reportedSince(5_000, cut: 5_000, atClear: nil), "first reported in that ms")
        XCTAssertFalse(ScooterConnection.reportedSince(5_000, cut: 5_000, atClear: 5_000), "the report the clear left out")
        XCTAssertFalse(ScooterConnection.reportedSince(4_999, cut: 5_000, atClear: 4_999))
        XCTAssertTrue(ScooterConnection.reportedSince(5_001, cut: 5_000, atClear: 5_000))
        // A later clear moves the cutoff on, never back.
        c.historyCleared()
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(c.historyClearedMs), cut)
    }

    /// #856 r1: a tooltip whose longest word can't fit steps down the narrow-label ladder (scaled, then the short name),
    /// never a mid-word break.
    func testTooltipLadder() {
        // 10 pt a letter at full size.
        let width: (String, CGFloat) -> CGFloat = { word, scale in CGFloat(word.count) * 10 * scale }
        let long = "Durchschnittsgeschwindigkeit"   // 28 letters: 280 at full size, 224 scaled
        XCTAssertTrue(WidgetTooltip.rung("Average speed", short: "Avg speed", room: 290, width: width) == ("Average speed", 1))
        XCTAssertTrue(WidgetTooltip.rung(long, short: "Ø km/h", room: 290, width: width) == (long, 1))
        XCTAssertTrue(WidgetTooltip.rung(long, short: "Ø km/h", room: 250, width: width) == (long, WidgetTooltip.smallest), "scaled first")
        XCTAssertTrue(WidgetTooltip.rung(long, short: "Ø km/h", room: 200, width: width) == ("Ø km/h", 1), "then the short name")
        // #874 r2: no short name (a not-reported sentence): smaller than 80% until the word fits, never under half.
        let squeezed = WidgetTooltip.rung(long, short: nil, room: 200, width: width)
        XCTAssertEqual(squeezed.text, long)
        XCTAssertEqual(squeezed.scale, 200.0 / 280, accuracy: 0.001, "no short name: the word fits whole")
        XCTAssertTrue(WidgetTooltip.rung(long, short: nil, room: 100, width: width) == (long, 0.5), "never under half")
        XCTAssertTrue(WidgetTooltip.rung(long, short: String(repeating: "x", count: 22), room: 200, width: width)
                      == (String(repeating: "x", count: 22), WidgetTooltip.smallest), "a long short name scaled too")
    }

    /// Gap items 10, 13 and 14: Reported health's controller caveat; Duplicate's tooltip says why it's off (one lock card,
    /// the widget limit), else names it (EditorBar).
    func testEditorAndHealthTooltips() {
        XCTAssertEqual(WidgetCard.healthTooltip("health"), TextCatalog.string("dashboard_controller_reported"))
        XCTAssertNil(WidgetCard.healthTooltip("history"))
        let limit = DashboardEdits.widgetLimit
        XCTAssertEqual(WidgetEditBar<EmptyView>.duplicateTooltip(type: "metric", count: 2), TextCatalog.string("dashboard_duplicate_widget"))
        XCTAssertEqual(WidgetEditBar<EmptyView>.duplicateTooltip(type: "lockbar", count: 2), TextCatalog.string("dashboard_one_lock_widget"))
        XCTAssertEqual(WidgetEditBar<EmptyView>.duplicateTooltip(type: "metric", count: limit), TextCatalog.string("dashboard_widget_limit"))
        XCTAssertEqual(WidgetEditBar<EmptyView>.duplicateTooltip(type: "lock", count: limit), TextCatalog.string("dashboard_one_lock_widget"),
                       "a lock card says so first")
    }

    /// #921 r1: a narrow Reported health card's title icon shows the controller caveat, other icons their title (F01);
    /// a chart tooltip's short form keeps the reading's name, also in the simulation and under a title naming the
    /// reading, where the caption's last rung is the window alone (F03).
    func testTooltipShortForms() {
        let caveat = TextCatalog.string("dashboard_controller_reported")
        XCTAssertEqual(WidgetCardTitle.iconTooltip("Reported health", tooltip: WidgetCard.healthTooltip("health")), caveat)
        XCTAssertEqual(WidgetCardTitle.iconTooltip("Weekly chart", tooltip: WidgetCard.healthTooltip("history")), "Weekly chart")
        let chart = DashboardConfig.Widget(id: "c", type: "live")
        chart.metric = "power_w"
        chart.windowMs = 30 * 60_000
        let compact = ScooterReadingLabels.compact("power_w", fallback: VoltDashboard.cardLabel("power_w"))
        XCTAssertEqual(WidgetChartWidget.tooltipShort(chart, key: "power_w", simulating: false), compact + " · 30 minutes")
        XCTAssertEqual(WidgetChartWidget.tooltipShort(chart, key: "power_w", simulating: true),
                       compact + " · " + TextCatalog.string("dashboard_sample_window", "30 minutes"))
        XCTAssertEqual(WidgetChartWidget.caption(chart, key: "power_w", simulating: true).last, "Sample · 30 minutes",
                       "the caption's last rung has no reading name in the simulation")
        chart.title = "Battery power"
        XCTAssertEqual(WidgetChartWidget.tooltipShort(chart, key: "power_w", simulating: false), compact + " · 30 minutes",
                       "named by its title: the tooltip still names the reading")
        XCTAssertEqual(WidgetChartWidget.tooltipShort(chart, key: "remaining_range_km", simulating: false),
                       TextCatalog.string("dashboard_scooter_range_compact") + " · 30 minutes")
    }

    /// Item 5: the rename pencil shows while editing with a saved scooter, never in the simulation; its sheet saves a
    /// trimmed name, refuses an empty one, and says so in the simulation (MainActivity.renameScooter). The header stacks
    /// while editing under 520 pt times the text size (toolbar.onMeasure).
    func testRenamePencilAndHeaderStacking() throws {
        XCTAssertTrue(WidgetsRenamePencil.shown(editing: true, saved: true, simulating: false))
        XCTAssertFalse(WidgetsRenamePencil.shown(editing: false, saved: true, simulating: false), "only while editing")
        XCTAssertFalse(WidgetsRenamePencil.shown(editing: true, saved: false, simulating: false), "no scooter saved")
        XCTAssertFalse(WidgetsRenamePencil.shown(editing: true, saved: true, simulating: true), "the simulation's isn't saved")
        let (_, scooter) = try savedEditor()
        XCTAssertEqual(WidgetTextSheet.renamed("   ", model), TextCatalog.string("main_rename_empty"))
        XCTAssertNil(WidgetTextSheet.renamed("  Blue one ", model))
        XCTAssertEqual(model.store.scooter(scooter.id)?.name, "Blue one")
        _ = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        XCTAssertEqual(WidgetTextSheet.renamed("Sim", model), TextCatalog.string("main_rename_first"))
        XCTAssertTrue(WidgetsHeaderLayout.stacked(editing: true, width: 393, textScale: 1), "an iPhone 16 while editing")
        XCTAssertFalse(WidgetsHeaderLayout.stacked(editing: false, width: 393, textScale: 1), "never while viewing")
        XCTAssertFalse(WidgetsHeaderLayout.stacked(editing: true, width: 669, textScale: 1), "an open iPhone Duo")
        XCTAssertTrue(WidgetsHeaderLayout.stacked(editing: true, width: 669, textScale: 2), "an open iPhone Duo, larger text")
        XCTAssertFalse(WidgetsHeaderLayout.stacked(editing: true, width: 0, textScale: 1), "not measured yet")
    }

    /// Item 6: while editing, a note card's note says it opens its editor ("<note>. Edit note", the empty note's own
    /// words), and the editor's Save keeps a saved note left as shown and saves the dashboard.
    func testNoteEditWhileEditing() throws {
        let (editor, _) = try savedEditor()
        if !editor.editing { editor.toggleEditing() }
        let note = try XCTUnwrap(editor.add("note"))
        XCTAssertEqual(NoteWidget.editSpoken(note), TextCatalog.string("dashboard_empty_note_edit"))
        let sheet = WidgetTextSheet.note(note, editor: editor)
        XCTAssertEqual(sheet.title, TextCatalog.string("dashboard_note"))
        XCTAssertEqual(sheet.save, TextCatalog.string("dashboard_save"))
        XCTAssertEqual(sheet.limit, WidgetOptions.noteLimit)
        XCTAssertNil(sheet.apply("Tyres at 50 psi"))
        XCTAssertEqual(note.note, "Tyres at 50 psi")
        XCTAssertEqual(NoteWidget.editSpoken(note), TextCatalog.string("dashboard_edit_note", "Tyres at 50 psi"))
        let reread = DashboardConfig(store: UserDefaultsDashboardStore(model.settings), profileId: editor.config.profileId)
        XCTAssertEqual(reread.widgets.first { $0.id == note.id }?.note, "Tyres at 50 psi", "saved at once (changedWidget)")
    }

    /// #927 r1: the note's target is at least 48 pt wide, kept in the card (F02); over the note, the editor's drawn
    /// squares keep their taps and their invisible margins yield to the note (F01).
    func testNoteTargetPlaceAndShape() {
        let card = CGRect(x: 0, y: 0, width: 170, height: 182)
        XCTAssertEqual(WidgetNoteTarget.place(CGRect(x: 18, y: 60, width: 9, height: 48), card: card), CGRect(x: 18, y: 60, width: 48, height: 48),
                       "a one-letter note still gets 48 pt")
        XCTAssertEqual(WidgetNoteTarget.place(CGRect(x: 150, y: 60, width: 9, height: 48), card: card), CGRect(x: 122, y: 60, width: 48, height: 48),
                       "kept inside the card")
        XCTAssertEqual(WidgetNoteTarget.place(CGRect(x: 18, y: 160, width: 120, height: 48), card: card).maxY, 182, "cut at the card's foot")
        let place = CGRect(x: 18, y: 30, width: 140, height: 60)
        // A drawn 30 pt square over the note's top right (its 52 pt touch area reaches further), and one off the note.
        let trash = CGRect(x: 120, y: 14, width: 30, height: 30)
        let shape = WidgetNoteTarget.shape(place: place, drawn: [trash, CGRect(x: 10, y: 120, width: 30, height: 30)])
        func takes(_ x: CGFloat, _ y: CGFloat) -> Bool { shape.contains(CGPoint(x: x - place.minX, y: y - place.minY), eoFill: true) }
        XCTAssertFalse(takes(135, 38), "on the drawn square: the control's")
        XCTAssertTrue(takes(112, 38), "beside the square, in its touch margin: the note's")
        XCTAssertTrue(takes(135, 50), "under the square, in its touch margin: the note's")
        XCTAssertTrue(takes(40, 60), "the note's text")
        XCTAssertTrue(takes(30, 88), "a square off the note leaves no hole in it")

        // #932 F01: the corner's round 26 pt disc cuts a circle, not its square: its square's corners are the note's.
        let disc = CGRect(x: 120, y: 64, width: 26, height: 26)
        let round = WidgetNoteTarget.shape(place: place, drawn: [trash], round: [disc])
        func roundTakes(_ x: CGFloat, _ y: CGFloat) -> Bool { round.contains(CGPoint(x: x - place.minX, y: y - place.minY), eoFill: true) }
        XCTAssertFalse(roundTakes(disc.midX, disc.midY), "the disc's centre: Size's")
        XCTAssertFalse(roundTakes(disc.midX + 10, disc.midY), "inside the circle: Size's")
        XCTAssertTrue(roundTakes(disc.minX + 2, disc.minY + 2), "the square's corner, outside the circle: the note's")
        XCTAssertTrue(roundTakes(disc.maxX - 2, disc.maxY - 2), "the square's other corner: the note's")
        XCTAssertFalse(roundTakes(135, 38), "the trash's drawn square is still the trash's")
        XCTAssertTrue(roundTakes(112, 38), "beside it, the note's")
        // Every half point over the disc's square: Size's inside the circle, the note's outside it (0.6 pt either side of
        // the rim and the place's own edge left out). The iPhone's Path.contains once gave a plain ellipse's centre row
        // to the note (WidgetNoteTarget.discOutline).
        var wrong: [String] = []
        for yi in 0...52 { for xi in 0...52 {
            let x: CGFloat = disc.minX + CGFloat(xi) / 2, y: CGFloat = disc.minY + CGFloat(yi) / 2
            let d: CGFloat = hypot(x - disc.midX, y - disc.midY)
            if abs(d - 13) < 0.6 || y > place.maxY - 0.6 { continue }
            if roundTakes(x, y) != (d > 13) { wrong.append("(\(x), \(y))") }
        } }
        XCTAssertEqual(wrong, [], "taps over the disc")

        // #932 F02: a long note's target stays in the card's scrolling body: never over the padding around it (where the
        // controls' margins reach) or lines scrolled out of sight.
        let viewport = CGRect(x: 14, y: 12, width: 142, height: 150)
        let long = WidgetNoteTarget.place(CGRect(x: 14, y: 12, width: 142, height: 600), card: card, viewport: viewport)
        XCTAssertEqual(long, viewport, "clipped to the body, not the card")
        XCTAssertEqual(WidgetNoteTarget.place(CGRect(x: 14, y: -200, width: 142, height: 600), card: card, viewport: viewport), viewport,
                       "scrolled: still only the body")
        XCTAssertFalse(long.contains(CGPoint(x: 6, y: 80)), "the card's side padding")
        XCTAssertFalse(long.contains(CGPoint(x: 80, y: 170)), "the card's foot")
        XCTAssertEqual(WidgetNoteTarget.place(CGRect(x: 150, y: 60, width: 9, height: 48), card: card, viewport: viewport),
                       CGRect(x: 108, y: 60, width: 48, height: 48), "48 pt wide, kept inside the body")
    }

    /// #932: a tap on the trash's drawn square over a long note is the trash's (the note's target leaves it): it removes
    /// the card, and Undo brings it back with its note.
    func testTheTrashOverANoteRemovesTheCardAndUndoRestoresIt() throws {
        let (editor, _) = try savedEditor()
        if !editor.editing { editor.toggleEditing() }
        let note = try XCTUnwrap(editor.add("note"))
        XCTAssertNil(WidgetTextSheet.note(note, editor: editor).apply(String(repeating: "Tyres at 50 psi. ", count: 30)))
        let card = CGRect(x: 0, y: 0, width: 170, height: 182)
        let place = WidgetNoteTarget.place(CGRect(x: 14, y: 12, width: 142, height: 600), card: card,
                                           viewport: CGRect(x: 14, y: 12, width: 142, height: 150))
        let trash = CGRect(x: 126, y: 12, width: 30, height: 30)
        let shape = WidgetNoteTarget.shape(place: place, drawn: [trash], round: [CGRect(x: 138, y: 150, width: 26, height: 26)])
        XCTAssertFalse(shape.contains(CGPoint(x: trash.midX - place.minX, y: trash.midY - place.minY), eoFill: true),
                       "the trash's square is not the note's")
        let ids = editor.config.widgets.map(\.id)
        editor.remove(note)
        XCTAssertFalse(editor.config.widgets.contains { $0.id == note.id }, "removed")
        XCTAssertTrue(editor.canUndo)
        editor.step(forward: false)
        XCTAssertEqual(editor.config.widgets.map(\.id), ids, "Undo restores it")
        XCTAssertEqual(editor.config.widgets.first { $0.id == note.id }?.note, note.note)
    }

    func testClearingHistoryReachesTheCharts() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertEqual(c.historyClears, 0)
        model.clearHistory(UUID().uuidString) {}
        XCTAssertEqual(c.historyClears, 0, "another scooter's history")
        model.clearHistory(scooter.id.uuidString) {}
        XCTAssertEqual(c.historyClears, 1)
        model.clearHistory(nil) {}
        XCTAssertEqual(c.historyClears, 2, "every scooter's")
    }

    func testLockTileAndColours() {
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        clock.advance(3_000)
        let bar = c.controls.lock
        XCTAssertEqual(SettingTileWords.lock(bar), bar.state == .locked ? L.locked : bar.state == .unlocked ? L.unlocked : L.noReading)
        XCTAssertNotEqual(bar.state, .unknown, "the simulation reports its lock")
        XCTAssertNotEqual(SettingTileWords.lock(bar), L.noReading)
        let w = DashboardConfig.Widget(id: "g", type: "gauge")
        let red = WidgetCard.ink(w)
        w.color = 1
        XCTAssertNotEqual(WidgetCard.ink(w), red)
        w.color = 9
        XCTAssertEqual(WidgetCard.ink(w), red, "an unknown colour draws as the first")
    }

    /// #813 r2 F06: a Lock tile's tap refused at once (another change in flight) says why, with no lock bar on Home to
    /// show it; the tap still goes through the lock bar's write (panel.lock).
    func testARefusedLockFromATileIsSaid() throws {
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 78, limit: 100))
        clock.advance(3_000)
        let row = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { r in
            r.kind == .toggle && r.current != nil && !r.pending && r.enabled
        })
        let target = row.current == row.options.first?.value ? row.options.last!.value : row.options.first!.value
        guard case .sent = c.change(row.key, to: target) else { return XCTFail("the other change didn't go") }
        let before = model.rides.message?.serial ?? 0
        CleanHomeQuickLogic.perform("feature:lock", connection: c, rides: model.rides, open: { XCTFail("opened \($0)") })
        XCTAssertEqual(model.rides.message?.text, ControlsText.waitCurrentChange)
        XCTAssertGreaterThan(model.rides.message?.serial ?? 0, before)
        XCTAssertFalse(c.controls.lock.pending, "nothing sent")
        // Once that change is done, the tap goes and says nothing.
        clock.advance(3_000)
        let said = model.rides.message?.serial
        CleanHomeQuickLogic.perform("feature:lock", connection: c, rides: model.rides, open: { XCTFail("opened \($0)") })
        XCTAssertTrue(c.controls.lock.pending)
        XCTAssertEqual(model.rides.message?.serial, said)
    }

    /// #813 r2 F03: a new overview card's Save resets Home style's two only when it still ends on the stock pair.
    func testANewCardResetsHomeOnlyOnTheStockPair() {
        let w = DashboardConfig.Widget(id: "o", type: "overview")
        w.keys = HomeReadings.defaults
        XCTAssertTrue(WidgetOptionsSheet.forgetsHome(armed: true, w))
        XCTAssertFalse(WidgetOptionsSheet.forgetsHome(armed: false, w))
        w.keys = Array(HomeReadings.defaults.reversed())
        XCTAssertFalse(WidgetOptionsSheet.forgetsHome(armed: true, w), "a later pick of another pair disarms it")
        let tiles = DashboardConfig.Widget(id: "t", type: "tiles")
        tiles.keys = HomeReadings.defaults
        XCTAssertFalse(WidgetOptionsSheet.forgetsHome(armed: true, tiles))
    }

    /// #813 r2 F07: the Range estimate tile shows the saved Range source with the scooter off, too.
    @MainActor func testRangeTileShowsTheSavedSourceOffline() throws {
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382")
        model.store.put(scooter)
        model.showIdle(scooter.id)
        let c = try XCTUnwrap(model.connection)
        XCTAssertNotEqual(c.phase, .ready)
        model.useLearnedRange(true)
        XCTAssertTrue(model.usesLearnedRange)
        let entry = try XCTUnwrap(QuickAccessActions.catalog().first { $0.featureKey == "range_algorithm" })
        SettingTile.drawn = [:]
        WidgetsHomeTests.host(SettingTile(entry: entry, lead: false, connection: c, alerts: model.chargeAlerts, tap: {}), model)
        XCTAssertEqual(SettingTile.drawn[entry.id], TextCatalog.string("dashboard_model_tile_range_learned"))
    }

    /// The stale-age footer (Tile's footer): classic cards with a last-known reading show its short age, unless it's
    /// the header's own "last seen"; the newer Home cards never do.
    func testStaleAgeFooter() {
        let now = Date(timeIntervalSince1970: 1_764_800_000)
        let nowMs: Int64 = 1_764_800_000_000
        func reading(_ key: String, ageMinutes: Int64, live: Bool) -> HistoryReading {
            HistoryReading(key: key, label: key, group: "Battery", value: "1", unit: "", number: 1,
                           capturedWallMs: nowMs - ageMinutes * 60_000, live: live)
        }
        let metric = DashboardConfig.Widget(id: "m", type: "metric")
        metric.metric = "power_w"
        // Live: no footer.
        XCTAssertNil(WidgetAgeFooter.text(metric, reading: { reading($0, ageMinutes: 5, live: true) }, headerSeen: nil, now: now))
        // Last known five minutes ago: "5 min", said as Last seen <time>.
        let stale = WidgetAgeFooter.text(metric, reading: { reading($0, ageMinutes: 5, live: false) }, headerSeen: nil, now: now)
        XCTAssertEqual(stale?.shown, TextCatalog.string("dashboard_age_minutes", "5"))
        XCTAssertEqual(stale?.spoken, TextCatalog.string("dashboard_last_seen",
                                                         DashboardState.lastSeenText(Date(timeIntervalSince1970: 1_764_800_000 - 300), now: now)))
        // The header already says that time: no footer.
        XCTAssertNil(WidgetAgeFooter.text(metric, reading: { reading($0, ageMinutes: 5, live: false) },
                                          headerSeen: Date(timeIntervalSince1970: 1_764_800_000 - 300), now: now))
        // The newer Home cards never carry it.
        let overview = DashboardConfig.Widget(id: "o", type: "overview")
        XCTAssertNil(WidgetAgeFooter.text(overview, reading: { reading($0, ageMinutes: 5, live: false) }, headerSeen: nil, now: now))
        // The oldest of the card's last-known readings; a missing value doesn't count.
        let battery = DashboardConfig.Widget(id: "b", type: "battery")
        battery.keys = ["remaining_range_km", "power_w"]
        let ages: [String: Int64] = ["battery_percent": 3, "remaining_range_km": 130, "power_w": 2]
        XCTAssertEqual(WidgetAgeFooter.oldestStale(WidgetAgeFooter.keys(battery)) { key in ages[key].map { reading(key, ageMinutes: $0, live: false) } },
                       nowMs - 130 * 60_000)
        XCTAssertEqual(WidgetAgeFooter.shortAge(nowMs - 130 * 60_000, nowMs: nowMs), TextCatalog.string("dashboard_age_hours", "2"))
        XCTAssertEqual(WidgetAgeFooter.shortAge(nowMs - 20_000, nowMs: nowMs), TextCatalog.string("dashboard_age_now"))
        XCTAssertEqual(WidgetAgeFooter.shortAge(nowMs - 3 * 86_400_000, nowMs: nowMs), TextCatalog.string("dashboard_age_days", "3"))
        XCTAssertEqual(WidgetAgeFooter.keys(DashboardConfig.Widget(id: "l", type: "live")), [], "charts carry none")
        // #849 r1: no footer under the Battery card's charging strip; other cards keep theirs while charging.
        XCTAssertNotNil(WidgetAgeFooter.text(battery, reading: { reading($0, ageMinutes: 5, live: false) }, headerSeen: nil, now: now))
        XCTAssertNil(WidgetAgeFooter.text(battery, reading: { reading($0, ageMinutes: 5, live: false) }, headerSeen: nil,
                                          charging: true, now: now))
        XCTAssertNotNil(WidgetAgeFooter.text(metric, reading: { reading($0, ageMinutes: 5, live: false) }, headerSeen: nil,
                                             charging: true, now: now))
        // #849 r1: a reading with no time to show (dated 0) never makes a "20,000 d" footer.
        let undated = HistoryReading(key: "power_w", label: "power_w", group: "Battery", value: "1", unit: "", number: 1,
                                     capturedWallMs: 0, live: false)
        XCTAssertNil(WidgetAgeFooter.oldestStale(["power_w"]) { _ in undated })
        XCTAssertNil(WidgetAgeFooter.text(metric, reading: { _ in undated }, headerSeen: nil, now: now))
    }

    /// The Battery overview card's cell (BatteryCell) and its readings strip, as Android draws and says them.
    func testBatteryCellAsAndroids() {
        XCTAssertEqual(BatteryCellLook.spoken(42, detail: "", charging: false, live: true),
                       TextCatalog.plural("dashboard_cell_percent_count", 42, "42"))
        XCTAssertEqual(BatteryCellLook.spoken(42.5, detail: "about 20 mi", charging: true, live: false),
                       TextCatalog.plural("dashboard_cell_percent_line_charging_stale_count", 43, "43", "about 20 mi"), "half up")
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "", charging: false, live: true), TextCatalog.string("dashboard_cell_not_reported"))
        // #838 r1 F01: no level was ever seen, so never the last-seen sentence.
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "", charging: false, live: false), TextCatalog.string("dashboard_cell_not_reported"))
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "y", charging: true, live: false),
                       TextCatalog.string("dashboard_cell_not_reported_line_charging", "y"))
        XCTAssertEqual(BatteryCellLook.spoken(140, detail: "x", charging: true, live: true),
                       TextCatalog.string("dashboard_cell_not_reported_line_charging", "x"), "out of range: not reported")
        XCTAssertEqual(BatteryCellLook.line(charging: true, detail: "about 20 mi"), TextCatalog.string("dashboard_charging"))
        XCTAssertEqual(BatteryCellLook.line(charging: false, detail: "about 20 mi"), "about 20 mi")
        // Orange under 15% unless charging; the stale fill is muted, never the accent.
        XCTAssertTrue(BatteryCellLook.low(14, charging: false))
        XCTAssertFalse(BatteryCellLook.low(14, charging: true))
        XCTAssertFalse(BatteryCellLook.low(15, charging: false))
        XCTAssertFalse(BatteryCellLook.low(nil, charging: false))
        let light = BatteryCellLook.Colors.of(dark: false)
        XCTAssertEqual(BatteryCellLook.paints(10, charging: false, live: true, dark: false).fill, light.orange)
        XCTAssertEqual(BatteryCellLook.paints(60, charging: false, live: true, dark: false).fill, light.accent)
        XCTAssertNotEqual(BatteryCellLook.paints(60, charging: false, live: false, dark: false).fill, light.accent)
        XCTAssertEqual(BatteryCellLook.paints(nil, charging: false, live: true, dark: false).track, light.raised, "unknown: a neutral track")
        XCTAssertEqual(BatteryCellLook.blend(0x000000, 0xFFFFFF, 0.5), 0x808080)
        let parts = BatteryCellLook.percentParts(50)
        XCTAssertEqual(parts.amount, "50")
        XCTAssertEqual(parts.before + parts.unit, "%")
        // IconReadingStrip.READINGS: up to four columns of 62 pt, four in two rows rather than three and one.
        XCTAssertEqual(BatteryReadingStrip.columns(count: 3, width: 300, textScale: 1), 3)
        XCTAssertEqual(BatteryReadingStrip.columns(count: 4, width: 200, textScale: 1), 2)
        XCTAssertEqual(BatteryReadingStrip.columns(count: 4, width: 300, textScale: 1), 4)
        XCTAssertEqual(BatteryReadingStrip.columns(count: 3, width: 100, textScale: 1), 1)
        XCTAssertEqual(BatteryReadingStrip.columns(count: 3, width: 300, textScale: 2), 2)
        XCTAssertGreaterThanOrEqual(BatteryCellLook.minimumHeight(textScale: 1, hasLine: false), 48)
        XCTAssertGreaterThan(BatteryCellLook.minimumHeight(textScale: 1, hasLine: true), BatteryCellLook.minimumHeight(textScale: 1, hasLine: false))
    }

    /// #874 r1: the range line's ladder: "about" goes, then the clock, then the shortest rung is scaled; the number is
    /// never cut.
    func testRangeLineLadder() {
        let width: (String) -> CGFloat = { CGFloat($0.count) * 6 }
        let rungs = BatteryCellLook.rangeRungs(TextCatalog.string("fmt_dual", "120 km", "75 mi"))
        let short = rungs.last!
        XCTAssertEqual(short, "120 km")
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 15, room: 500, measure: width) == (rungs[0], true, 1))
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 15, room: 15 + width(rungs[1]), measure: width) == (rungs[1], true, 1))
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 15, room: 15 + width(short), measure: width) == (short, true, 1),
                      "about goes before the clock")
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 15, room: width(short), measure: width) == (short, false, 1),
                      "then the clock")
        let squeezed = BatteryCellLook.rangeLine(rungs, clock: 15, room: width(short) * 0.9, measure: width)
        XCTAssertEqual(squeezed.text, short, "then scaled, never cut")
        XCTAssertFalse(squeezed.clock)
        XCTAssertEqual(squeezed.scale, 0.9, accuracy: 0.001)
        // #874 r2: no smaller than Android's 10 of 12 sp; below it, no line rather than tiny text.
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 15, room: width(short) / 2, measure: width) == ("", false, 1))
        // #874 r2 F01: "about" without the clock comes before the bare figure (a clock wider than "about ").
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 40, room: width(rungs[1]), measure: width) == (rungs[1], false, 1))
        XCTAssertTrue(BatteryCellLook.rangeLine(rungs, clock: 0, room: width(short), measure: width) == (short, false, 1))
    }

    /// #874 r1: on a 375 pt phone, five columns, a two-column Battery card: a last-known 120 km range keeps its whole
    /// number at the default and larger text sizes (the cell's line at its largest, 12 pt times the text scale).
    func testRangeLineKeepsTheNumberOnTheNarrowestCard() throws {
        let grid: CGFloat = 375 - 2 * VoltMetrics.pageSide
        XCTAssertEqual(WidgetsGrid.columns(requested: 5, width: grid), 5)
        let columnWidth = (grid + WidgetsGrid.gap) / 5
        let card = WidgetsGrid.frame(DashboardLayout.Cell("b", 0, 0, 2, 3), columnWidth: columnWidth, rowHeight: 64)
        let room = card.width - 24
        let rungs = BatteryCellLook.rangeRungs(TextCatalog.string("fmt_dual", "120 km", "75 mi"))
        for type in [DynamicTypeSize.large, .xxxLarge, .accessibility3] {
            let size = 12 * max(0.5, WidgetsGrid.textScale(type))
            let font = try XCTUnwrap(UIFont(name: Saira.Weight.medium.rawValue, size: size))
            let measure: (String) -> CGFloat = { ($0 as NSString).size(withAttributes: [.font: font]).width }
            let clock = (size + 3).rounded()
            let pick = BatteryCellLook.rangeLine(rungs, clock: clock, room: room, measure: measure)
            XCTAssertTrue(pick.text.contains("120"), "\(type): \(pick.text)")
            XCTAssertGreaterThanOrEqual(pick.scale, BatteryCellLook.rangeLineFloor, "\(type)")
            XCTAssertFalse(pick.text.contains("…"), "\(type)")
            XCTAssertLessThanOrEqual((pick.clock ? clock : 0) + measure(pick.text) * pick.scale, room + 0.5, "\(type)")
        }
    }

    /// #838 round 1 P3s: the dark-mode low fill's ink, the range's rungs, Power by direction.
    func testBatteryCardRoundOneFollowups() {
        // F02: dark mode's light orange carries dark text; light mode keeps white on its darker orange.
        let dark = BatteryCellLook.Colors.of(dark: true)
        XCTAssertEqual(BatteryCellLook.paints(10, charging: false, live: true, dark: true).inkInside, dark.bg)
        XCTAssertEqual(BatteryCellLook.paints(10, charging: false, live: true, dark: false).inkInside, 0xFFFFFF)
        XCTAssertEqual(BatteryCellLook.paints(60, charging: false, live: true, dark: true).inkInside, 0xFFFFFF)
        // F03: a two-unit range steps down to its first unit before any ellipsis.
        let both = TextCatalog.string("fmt_dual", "20 mi", "32 km")
        XCTAssertEqual(BatteryCellLook.rangeRungs(both), [UnitWords.about(both), UnitWords.about("20 mi"), "20 mi"])
        XCTAssertEqual(BatteryCellLook.rangeRungs("20 mi"), [UnitWords.about("20 mi"), "20 mi"])
        // F06: a live Power reading is green charging the battery, red drawing from it; never a stale one.
        XCTAssertEqual(BatteryWidget.powerTint(live: true, watts: -120, signed: true), .ok)
        XCTAssertEqual(BatteryWidget.powerTint(live: true, watts: 300, signed: true), .danger)
        XCTAssertNil(BatteryWidget.powerTint(live: true, watts: 0, signed: true))
        XCTAssertNil(BatteryWidget.powerTint(live: false, watts: 300, signed: true))
        XCTAssertNil(BatteryWidget.powerTint(live: true, watts: nil, signed: true))
        // #850 r1: an unsigned current (a GT3 Max's sign state 254) gives Power no direction, so no colour.
        XCTAssertNil(BatteryWidget.powerTint(live: true, watts: 300, signed: false))
        XCTAssertNil(BatteryWidget.powerTint(live: true, watts: -120, signed: false))
        // #860 r1: no level beside a last-known range takes Android's stale not-reported sentence; a live range or no range
        // the plain one (a never-seen level is never said as last seen, #838 r1 F01).
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "about 20 mi", charging: false, live: false, detailLive: false),
                       TextCatalog.string("dashboard_cell_not_reported_line_stale", "about 20 mi"))
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "about 20 mi", charging: true, live: false, detailLive: false),
                       TextCatalog.string("dashboard_cell_not_reported_line_charging_stale", "about 20 mi"))
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "about 20 mi", charging: false, live: false, detailLive: true),
                       TextCatalog.string("dashboard_cell_not_reported_line", "about 20 mi"))
        XCTAssertEqual(BatteryCellLook.spoken(nil, detail: "", charging: false, live: false, detailLive: false),
                       TextCatalog.string("dashboard_cell_not_reported"))
        // F09: a last-known range is said as last known even while the level is live; a live one plainly.
        XCTAssertEqual(BatteryCellView.spokenDetail(["about 20 mi"], live: true, levelLive: true), "about 20 mi")
        XCTAssertEqual(BatteryCellView.spokenDetail(["about 20 mi"], live: false, levelLive: true), "about 20 mi, " + L.lastKnown)
        XCTAssertEqual(BatteryCellView.spokenDetail([], live: false, levelLive: true), "")
        // #850 r1: with the level old too, the sentence says last seen once; the range isn't qualified again.
        XCTAssertEqual(BatteryCellView.spokenDetail(["about 20 mi"], live: false, levelLive: false), "about 20 mi")
    }

    /// While the scooter charges, the battery card's strip is charging power, the time and the battery temperature.
    /// Widgets Home's Charging card (buildCharging / refreshCharging): Charging power and the charge time from the
    /// connection's estimate, to the limit's own name while charging to one; muted dashes and the state when parked.
    func testChargingCard() throws {
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 74, limit: 80))
        clock.advance(6_000)
        let charging = c.chargingCard
        XCTAssertNotNil(charging.watts, "the simulation reports its charging power")
        XCTAssertEqual(charging.time.labels[0], TextCatalog.string("dashboard_charge_to_limit", ChargingText.percent("80")))
        XCTAssertTrue(charging.powerSpoken.hasPrefix(TextCatalog.string("dashboard_charging_power")))
        XCTAssertTrue(charging.timeSpoken.hasPrefix(charging.time.labels[0]))
        c.close()
        let parked = model.startSimulation(charge: .start)
        clock.advance(6_000)
        let idle = parked.chargingCard
        XCTAssertNil(idle.watts)
        XCTAssertTrue(idle.time.muted)
        XCTAssertNil(idle.time.status, "no diagnostic status while not charging")
        // InfoTiles: two columns from 280 pt times the text size; a tile below 170 pt times it loses its icon and half its inset.
        XCTAssertEqual(WidgetInfoTilesLayout.columns(width: 300, textScale: 1), 2)
        XCTAssertEqual(WidgetInfoTilesLayout.columns(width: 279, textScale: 1), 1)
        XCTAssertEqual(WidgetInfoTilesLayout.columns(width: 300, textScale: 1.2), 1)
        XCTAssertTrue(WidgetInfoCell.fit(width: 200, textScale: 1).icon)
        XCTAssertEqual(WidgetInfoCell.fit(width: 200, textScale: 1).insetDp, 12)
        XCTAssertFalse(WidgetInfoCell.fit(width: 160, textScale: 1).icon)
        XCTAssertEqual(WidgetInfoCell.fit(width: 160, textScale: 1).insetDp, 6)
    }

    /// #891 r1 F01: offline, a saved scooter's model decides the time's name: a GT3 Max (no charge limit of its own) says
    /// time to full, a UT5 MAX (a limit unknown while offline) Android's "if uncapped" name.
    func testOfflineChargingCardNamesTheModelsTime() throws {
        var gt3 = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:01", advertisedPid: "24182")
        gt3.serial = "N2418000US0000001"
        model.store.put(gt3)
        let c = model.makeConnection(gt3.id, addPick: nil)
        XCTAssertTrue(c.chargeLimitless)
        XCTAssertEqual(c.chargingCard.time.labels.first, ChargingTiles.widgetLabels(nil, noChargeLimit: true).first, "time to full")
        c.close()
        let ut5 = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:02", advertisedPid: "25382")
        model.store.put(ut5)
        let other = model.makeConnection(ut5.id, addPick: nil)
        XCTAssertFalse(other.chargeLimitless)
        XCTAssertEqual(other.chargingCard.time.labels.first, ChargingTiles.widgetLabels(nil, noChargeLimit: false).first, "if uncapped")
        other.close()
    }

    func testBatteryCardChargingStrip() throws {
        let c = model.startSimulation(charge: SimulationScene.Charge(startPercent: 41.5, limit: 100))
        clock.advance(6_000)
        let state = DashboardState(c)
        let charging = try XCTUnwrap(state.charging, "the simulation charges")
        let readings = WidgetReadings(connection: c, state: state)
        let cells = BatteryWidget.chargingCells(charging, readings: readings)
        XCTAssertEqual(cells.map(\.id), ["power", "time", "temperature"])
        XCTAssertEqual(cells[0].tint, charging.watts != nil ? .ok : nil)
        // #838 r1 first: the clock is the time to the scooter's limit, else to full, never an alert's countdown.
        XCTAssertEqual(BatteryWidget.chargeTime(charging), charging.limit != nil ? charging.readings.first : charging.readings.last)
        XCTAssertTrue(cells[0].spoken.hasPrefix(TextCatalog.string("dashboard_charging_power")))
        XCTAssertTrue(cells[2].spoken.hasPrefix(TextCatalog.string("dashboard_battery_temperature")))
        // F11: the temperature is said with its own spoken form (its last-known qualifier when old).
        XCTAssertTrue(cells[2].spoken.hasSuffix(readings.value("temperature_c").spoken))
        // F08: the level reaches the cell unrounded (41.5 rounds half up to 42, as Android's card shows it).
        if let raw = readings.number("battery_percent"), raw.truncatingRemainder(dividingBy: 1) >= 0.5 {
            XCTAssertEqual(BatteryCellLook.rounded(raw), Int(raw) + 1)
        }
        // Not charging: the chosen readings without the range, which the cell says.
        let plain = BatteryWidget.readingCells(["remaining_range_km", "voltage_v", "temperature_c"], readings)
        XCTAssertEqual(plain.map(\.id), ["voltage_v", "temperature_c"])
        // #860 r1: each cell's tooltip is its spoken sentence (Android's description as tooltip), so the charging time's
        // carries the estimate's status when it has one.
        if let time = cells.first(where: { $0.id == "time" }), let status = BatteryWidget.chargeTime(charging)?.status {
            XCTAssertTrue(time.spoken.contains(status))
        }
        XCTAssertFalse(cells.contains { $0.spoken.isEmpty })
        // #874 r1: a reading the scooter hasn't supplied is said (and shown on a long press) with its full name, so two
        // whose short names match stay apart.
        let supplied = Set(c.readings.groups.flatMap(\.metrics).filter { $0.value != nil }.map(\.key))
        let missing = try XCTUnwrap(Telemetry().metrics.map(\.key).first { !supplied.contains($0) && $0 != "remaining_range_km" })
        let cell = try XCTUnwrap(BatteryWidget.readingCells([missing], readings).first)
        XCTAssertEqual(cell.spoken, TextCatalog.string("dashboard_not_reported_named", readings.tooltip(missing)))
    }

    /// A view on screen in a window for a moment, so it draws and follows what it observes.
    @MainActor static func host<V: View>(_ view: V, _ model: AppModel, run: () -> Void = {}) {
        let host = UIHostingController(rootView: view.environmentObject(model).environmentObject(Router()))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 200))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        func spin() { let end = Date().addingTimeInterval(0.4); while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        spin()
        run()
        spin()
        window.isHidden = true
        window.rootViewController = nil
    }
}

