// Hub search on the iPhone: every result opens a place the iPhone has, its row is drawn where it lands (each page hosted
// on the simulated UT5 MAX), the rows named as not on the iPhone yet are indeed not drawn, a landing scrolls to its row
// and flashes it, and live readings carry their values and rides are found by name (synthetic render rides, no GPS).
import Combine
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SearchTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!
    private var clock: ManualScheduler!
    private var model: AppModel!

    override func setUpWithError() throws {
        suite = "volt-search-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        RenderRides.seedHistory(folder)
        let clock = ManualScheduler()
        self.clock = clock
        model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                         makeScheduler: { clock }, ridesRoot: folder)
    }

    override func tearDownWithError() throws {
        model.exitSimulation()
        model = nil
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func simulate() {
        let c = model.startSimulation()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
    }

    private func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end && !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }

    private func loadRides() {
        model.rides.open()
        spin(20) { !self.model.rides.rides.isEmpty }
        XCTAssertFalse(model.rides.rides.isEmpty, "the render rides were read")
    }

    private var index: [HubSearch.Entry] { model.searchIndex(units: "mi", temperature: "c") }

    /// The anchors a page draws, hosted as the app hosts it (AreaRegistry, with its page id). With `expecting`, it waits
    /// (generously: a busy runner is slow) until those anchors are drawn, and gives up only at the deadline, so a row drawn
    /// elsewhere still fails; without, it looks after a short while (rows that mustn't be drawn). Then it waits for the
    /// page's rows to report themselves gone.
    private func drawn(_ route: Route, expecting: Set<String> = []) -> Set<String> {
        SearchLanding.shared.forgetDrawnForTests()
        let host = UIHostingController(rootView: NavigationStack { AreaRegistry.shared.view(for: route) }
            .environmentObject(model).environmentObject(Router()))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 4000))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        if expecting.isEmpty { spin(0.6) } else { spin(30) { expecting.isSubset(of: SearchLanding.shared.drawn[route.page] ?? []) } }
        let anchors = SearchLanding.shared.drawn[route.page] ?? []
        window.isHidden = true
        window.rootViewController = nil
        // Its rows report themselves gone as it's taken down: wait for that, so a late report can't take a row off the next
        // page hosted (the same page, say: line_color after line_pattern).
        spin(30) { (SearchLanding.shared.drawn[route.page] ?? []).isEmpty }
        XCTAssertEqual(SearchLanding.shared.drawn[route.page] ?? [], [], route.page + "'s rows gone with it")
        return anchors
    }

    /// Every result opens a page the iPhone has; none opens Home or Search; the index has every kind.
    func testEveryResultOpensAPlaceTheIPhoneHas() {
        simulate()
        loadRides()
        let all = index
        XCTAssertEqual(Set(all.map(\.kind)), Set(HubSearch.Kind.allCases), "pages, settings, readings and rides")
        for entry in all {
            guard let place = SearchDestination.place(entry) else { XCTFail("no place for " + entry.id); continue }
            XCTAssertTrue(AreaRegistry.shared.hasPage(place.route.page), entry.id + " opens " + place.route.page)
            XCTAssertFalse(place.route.page == HubPages.home || place.route.page == HubPages.search, entry.id)
        }
        // Each control the iPhone's pages draw is in the index once, on the page that draws it.
        let controls = model.connection!.controls.shown(units: "mi").sections.flatMap { s in s.rows.map { (s.page, $0) } }
        for (page, row) in controls where row.kind != .topSpeed {
            let found = all.filter { $0.anchor == row.key && $0.kind == .setting }
            XCTAssertEqual(found.count, 1, row.key)
            let landed = found.first.flatMap { SearchDestination.place($0)?.route.page }
            XCTAssertEqual(landed, page, row.key)
        }
    }

    /// Both ways: every row a result lands on is drawn on that page, and every row named as not on the iPhone isn't.
    func testEveryLandingRowIsDrawnAndTheMissingOnesAreNot() {
        simulate()
        loadRides()
        var wanted: [String: Set<String>] = [:]
        var anchorless: [String] = []
        for entry in index {
            // Rides open their details; a reading opens Data with that row alone (testAReadingOpensDataWithThatRowAlone).
            guard let place = SearchDestination.place(entry), entry.target != .ride, entry.target != .reading else { continue }
            guard let anchor = place.anchor else {
                // A result for a row with nowhere to land would open its page without the row (round 1 F09).
                if entry.kind == .setting && !SearchDestination.wholePage.contains(entry.key ?? "") { anchorless.append(entry.id) }
                continue
            }
            wanted[place.route.page, default: []].insert(anchor)
        }
        XCTAssertEqual(anchorless, [], "results for a row that land on no row")
        XCTAssertFalse(wanted.isEmpty)
        var missing: [String] = []
        for (page, anchors) in wanted.sorted(by: { $0.key < $1.key }) {
            let have = drawn(Route(page), expecting: anchors)
            for anchor in anchors.sorted() where !have.contains(anchor) { missing.append(page + " › " + anchor) }
        }
        XCTAssertEqual(missing, [], "rows search lands on that their page doesn't draw")
        // The missing ones: on the page Android puts them, the iPhone draws no such row.
        for anchor in SearchDestination.notOnPhone {
            let page = HubSearchTables.rowPage(anchor) ?? HubSearchTables.settingPage(anchor)
                ?? (ControlsPages.never.contains(anchor) ? HubPages.security : nil)
            guard let page, AreaRegistry.shared.hasPage(page) else { continue }
            XCTAssertFalse(drawn(Route(page)).contains(anchor), anchor + " is drawn now: take it out of notOnPhone")
        }
    }

    /// #807's Lights rows: the inline pattern and colour rows land on their sub-page at their key, and the Headlight and
    /// Sync scooter clock rows on Lights & sound at their row ids (MainActivity.rowId), as Android's HubSearch lands them;
    /// each is drawn there (testEveryLandingRowIsDrawnAndTheMissingOnesAreNot hosts the pages).
    func testLightsInlineHeadlightAndClockRowsLandWhereTheyAreDrawn() {
        simulate()
        let all = index
        var expected: [(String, String)] = [(HubSearchTables.rowHeadlightInfo, HubPages.lights)]
        for key in ["line_pattern", "line_color", "line_boost_color"] where row("lights.line", key) { expected.append((key, HubPages.lightsLine)) }
        for key in ["star_pattern", "star_color", "star_boost_color"] where row("lights.star", key) { expected.append((key, HubPages.lightsStar)) }
        XCTAssertGreaterThan(expected.count, 1, "the simulation draws some Lights sub-page rows")
        for (anchor, page) in expected {
            let place = all.first { $0.anchor == anchor }.flatMap { SearchDestination.place($0) }
            XCTAssertEqual(place, SearchDestination.Place(route: Route(page), anchor: anchor), anchor)
            XCTAssertTrue(drawn(Route(page), expecting: [anchor]).contains(anchor), anchor + " drawn on " + page)
        }
        let offered = model.connection?.controls.clock?.offered == true
        let clock = all.first { $0.anchor == HubSearchTables.rowClockSync }.flatMap { SearchDestination.place($0) }
        if offered {
            XCTAssertEqual(clock, SearchDestination.Place(route: Route(HubPages.lights), anchor: HubSearchTables.rowClockSync))
            XCTAssertTrue(drawn(Route(HubPages.lights), expecting: [HubSearchTables.rowClockSync]).contains(HubSearchTables.rowClockSync))
        } else {
            XCTAssertNil(clock, "no clock row drawn, so no result for it")
        }
    }

    private func row(_ page: String, _ key: String) -> Bool {
        model.connection?.controls.sections.contains { $0.page == page && $0.rows.contains { $0.key == key } } ?? false
    }

    /// SearchFocus/revealAnchor: the page a result opens brings its row on screen and flashes it once.
    func testALandingReachesItsRowAndFlashesIt() {
        simulate()
        let limit = index.first { $0.anchor == "charge_limit" }
        let place = limit.flatMap { SearchDestination.place($0) }
        XCTAssertEqual(place?.route.page, HubPages.battery)
        SearchLanding.shared.ask(page: HubPages.battery, anchor: place?.anchor)
        var flashed: String?
        let watch = SearchLanding.shared.$flashing.sink { if let id = $0 { flashed = id } }
        defer { watch.cancel() }
        let host = UIHostingController(rootView: NavigationStack { AreaRegistry.shared.view(for: Route(HubPages.battery)) }
            .environmentObject(model).environmentObject(Router()))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = host
        window.makeKeyAndVisible()
        // Generous: the landing settles (SearchLanding.settleSeconds), scrolls, then flashes, slowly on a busy runner; spin
        // returns as soon as it has flashed.
        spin(30) { flashed != nil }
        XCTAssertNil(SearchLanding.shared.pending, "the landing was taken")
        XCTAssertEqual(flashed, "charge_limit")
        window.isHidden = true
        // A landing asked for another page is left for that page.
        SearchLanding.shared.ask(page: HubPages.controls, anchor: "cruise_control")
        XCTAssertNil(SearchLanding.shared.take(HubPages.battery))
        XCTAssertEqual(SearchLanding.shared.take(HubPages.controls), "cruise_control")
    }

    /// A reading is found with its value now; a ride by its name, with its date and distance; a control, a setting and a
    /// page by their words.
    func testReadingsWithValuesAndRidesByName() {
        simulate()
        loadRides()
        let voltage = HubSearch.search(index, "voltage").first { $0.kind == .reading }
        XCTAssertNotNil(voltage)
        XCTAssertFalse(voltage?.value?()?.isEmpty ?? true, "a live reading carries its value")
        XCTAssertEqual(voltage?.live?(), true)
        XCTAssertEqual(voltage.flatMap { SearchDestination.place($0) }, SearchDestination.Place(route: Route(HubPages.data), anchor: voltage?.anchor))
        let hill = HubSearch.search(index, "hill")
        let ride = hill.first { $0.kind == .ride }
        XCTAssertEqual(ride?.shown, "Hill loop")
        XCTAssertTrue(ride?.value?()?.contains(" · ") ?? false, "its date and distance")
        XCTAssertEqual(ride.flatMap { SearchDestination.place($0) }?.route, .rideDetail(ride?.anchor ?? ""))
        XCTAssertTrue(hill.contains { $0.anchor == "hill_start_assist" }, "a control")
        let haptic = HubSearch.search(index, "haptic").first
        XCTAssertEqual(haptic?.anchor, HubSearchTables.settingHaptics)
        XCTAssertEqual(haptic.flatMap { SearchDestination.place($0) }?.route, .settings)
        XCTAssertEqual(HubSearch.search(index, "units").first?.page, HubPages.settingsUnits)
        // Groups in order: pages, settings, readings, rides.
        let kinds = HubSearch.search(index, "battery").map(\.kind.rawValue)
        XCTAssertEqual(kinds, kinds.sorted())
    }

    /// Not connected: no control or reading results; pages, settings and rides still are.
    func testNotConnected() {
        loadRides()
        let all = index
        XCTAssertFalse(all.contains { $0.kind == .reading })
        XCTAssertTrue(all.contains { $0.kind == .page } && all.contains { $0.kind == .ride })
        XCTAssertFalse(all.contains { $0.anchor == "cruise_control" })
        XCTAssertNil(model.connection)
        let lock = all.first { $0.key == "lock" }
        XCTAssertEqual(lock.flatMap { SearchDestination.place($0) }, SearchDestination.Place(route: Route(HubPages.security), anchor: "lock"),
                       "Security's lock bar shows without a connection too")
        XCTAssertTrue(drawn(Route(HubPages.security), expecting: ["lock"]).contains("lock"))
    }

    /// #826 round 1 follow-up: Usable ride energy is found by name with or without a scooter, lands on Battery & charging's
    /// row (drawn there), and Estimates & charger, which that row opens, is listed with it.
    func testUsableRideEnergyIsFound() {
        loadRides()
        let all = index
        let shown = HubSearch.search(all, "usable ride energy").compactMap(\.key)
        XCTAssertTrue(shown.contains(HubSearchTables.rowUsableEnergy), "\(shown)")
        let row = all.first { $0.key == HubSearchTables.rowUsableEnergy }
        let place = row.flatMap { SearchDestination.place($0) }
        XCTAssertEqual(place, SearchDestination.Place(route: Route(HubPages.battery), anchor: HubSearchTables.rowUsableEnergy))
        XCTAssertEqual(row?.value?(), HubSearch.experimentalBadge, "marked Experimental, shown and spoken (#828 r1)")
        XCTAssertTrue(drawn(Route(HubPages.battery), expecting: [HubSearchTables.rowUsableEnergy]).contains(HubSearchTables.rowUsableEnergy))
        XCTAssertTrue(all.contains { $0.kind == .page && $0.page == HubPages.batteryEstimates }, "Estimates & charger is listed")
    }

    /// HubNav.Args.reading on Data (StatsScreen.pinned): Readings, with that row alone and its name in the field; nothing
    /// saved (the owner's own search and section stay as they were for the next visit).
    func testAReadingOpensDataWithThatRowAlone() {
        simulate()
        let voltage = index.first { $0.kind == .reading && $0.anchor == "voltage_v" } ?? index.first { $0.kind == .reading }
        guard let entry = voltage, let key = entry.anchor else { return XCTFail("no reading result") }
        XCTAssertEqual(SearchDestination.place(entry)?.route.page, HubPages.data)
        let savedQuery = settings.string(forKey: StatsKeys.query)
        SearchLanding.shared.askReading(key)
        let rows = drawn(Route(HubPages.data), expecting: [key])
        let readingKeys = Set(model.connection!.readings.groups.flatMap(\.metrics).map(\.key))
        XCTAssertEqual(rows.intersection(readingKeys), [key], "that row alone")
        XCTAssertNil(SearchLanding.shared.takeReading(), "taken once")
        XCTAssertEqual(settings.string(forKey: StatsKeys.query), savedQuery, "the owner's own search is kept")
    }

    /// Round 1 F09: what the iPhone doesn't draw is never listed, whatever the query; the lock lands on Security's lock
    /// bar. Census (Dec 5): the handlebar PIN, proximity unlock and the Security link are listed now, as Android's search
    /// lists them (Security draws the PIN and proximity rows): the PIN and proximity unlock land on their own rows on
    /// Security, and the Security link opens Security. Scooter name is listed once My scooters can rename (F3: Edit scooter)
    /// and opens My scooters.
    /// Every result for a row lands on a row its page draws (testEveryLandingRowIsDrawnAndTheMissingOnesAreNot) or stands
    /// for a whole page.
    func testRowsTheIPhoneDoesntDrawAreNeverListed() {
        simulate()
        let all = index
        for query in ["pin", "unlock", "rename", "proximity"] {
            let shown = HubSearch.search(all, query).compactMap(\.key)
            XCTAssertTrue(Set(shown).isDisjoint(with: SearchDestination.notOnPhone), query + ": \(shown)")
        }
        func place(_ key: String) -> SearchDestination.Place? { all.first { $0.key == key }.flatMap { SearchDestination.place($0) } }
        XCTAssertEqual(place("lock"), SearchDestination.Place(route: Route(HubPages.security), anchor: "lock"))
        for key in ["pin", "proximity_key"] {
            XCTAssertEqual(place(key), SearchDestination.Place(route: Route(HubPages.security), anchor: key), key)
        }
        XCTAssertEqual(place(HubSearchTables.rowSecurityLink), SearchDestination.Place(route: Route(HubPages.security), anchor: nil))
        XCTAssertEqual(place(HubSearchTables.rowScooterName), SearchDestination.Place(route: Route(HubPages.settingsScooters), anchor: nil),
                       "Scooter name opens My scooters, where each card's pencil renames")
        XCTAssertTrue(HubSearch.search(all, "pin").contains { $0.key == "pin" }, "PIN finds the handlebar PIN")
        XCTAssertTrue(HubSearch.search(all, "proximity").contains { $0.key == "proximity_key" })
        XCTAssertTrue(HubSearch.search(all, "rename").contains { $0.key == HubSearchTables.rowScooterName }, "rename lists Scooter name")
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "every result has its own id (round 1 F03)")
    }
}
