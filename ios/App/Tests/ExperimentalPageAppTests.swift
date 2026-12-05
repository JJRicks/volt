// Service › Experimental controls in the app, on the simulated UT5 MAX (no radio, no real scooter): the page and its
// Service row are registered, an Experimental entry, a Home tile or a search result opens the page on that control's
// try, a simulated try and Set back go through the connection, and the never-tried controls have no Home tile.
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class ExperimentalPageAppTests: XCTestCase {
    private let suite = "volt-experimental-page-tests"

    private func makeModel(_ clock: ManualScheduler) -> AppModel {
        let settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
        return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, makeScheduler: { clock },
                        ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true))
    }

    override func tearDown() {
        _ = SearchLanding.shared.takeInspect()
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
    }

    func testThePageIsRegisteredUnderService() {
        XCTAssertTrue(AreaRegistry.shared.hasPage(HubPages.serviceExperimental))
        XCTAssertEqual(AreaRegistry.shared.stack(to: HubPages.serviceExperimental), [.service, .experimental])
        XCTAssertEqual(HubRoutes.pageFor("more:Lab"), HubPages.serviceExperimental)
    }

    /// HubNav.Args.inspect: the route lands on the page and names the control whose sheet opens once it's on screen.
    func testAnExperimentalEntryOpensThePageOnItsTry() {
        let router = Router()
        router.path = [.service]
        ExperimentalRoute.open("acceleration", router)
        XCTAssertEqual(router.path, [.service, .experimental])
        XCTAssertEqual(SearchLanding.shared.takeInspect(), "acceleration")
        XCTAssertNil(SearchLanding.shared.takeInspect(), "taken once")
    }

    /// A search result for a Lab try with no page of its own lands on Experimental controls.
    func testASearchResultForALabTryLandsOnThePage() throws {
        let entry = HubSearch.Entry(kind: .setting, page: HubPages.serviceExperimental, english: "Acceleration", shown: "Acceleration",
                                    anchor: "acceleration", target: .inspect)
        let place = try XCTUnwrap(SearchDestination.place(entry))
        XCTAssertEqual(place.route, Route(HubPages.serviceExperimental))
    }

    /// A Home tile for a Lab try opens the page on its try (CleanHomeQuickLogic.perform).
    func testAHomeTileForALabTryOpensThePageOnItsTry() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let lab = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { $0.kind == .experimental })
        var opened: [String] = []
        CleanHomeQuickLogic.perform("feature:" + lab.key, connection: c, rides: model.rides) { opened.append($0) }
        XCTAssertEqual(opened, [HubPages.serviceExperimental])
        XCTAssertEqual(SearchLanding.shared.takeInspect(), lab.key)
        c.close()
    }

    /// On the simulator a try is a plain change of the simulated scooter, and Set back returns to the first value.
    func testASimulatedTryAndSetBackGoThroughTheConnection() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let s = try XCTUnwrap(c.session)
        let before = try XCTUnwrap(s.tryDecision("acceleration").current)
        let other = before == 5 ? 3 : 5
        XCTAssertTrue(c.tryValue("acceleration", to: other))
        clock.advance(1_000)
        XCTAssertEqual(s.tryDecision("acceleration").current, other)
        XCTAssertEqual(c.panel.setBackValue("acceleration"), before)
        let page = ExperimentalPage.page(experimentalInputs(c, model: model, units: "km"))
        XCTAssertEqual(page.tryRows.first { $0.key == "acceleration" }?.action, .setBack)
        // #887 r1 F05: the sheet keeps the value tried as its pick, so it offers Set back alone, no next try.
        let sheet = try XCTUnwrap(ExperimentalPage.sheet(experimentalInputs(c, model: model, units: "km"), "acceleration", selected: other))
        XCTAssertTrue(sheet.backShown)
        XCTAssertFalse(sheet.goShown)
        XCTAssertTrue(c.setBack("acceleration"))
        clock.advance(1_000)
        XCTAssertEqual(s.tryDecision("acceleration").current, before)
        // Top speed (never tried) and a value outside the try are refused through the same path.
        XCTAssertFalse(c.tryValue("maximum_speed", to: 40))
        XCTAssertFalse(c.tryValue("drive_speed_limit", to: 25))
        XCTAssertFalse(c.tryValue("drive_speed_limit", to: 3))
        // The UT5 MAX's overspeed control is Android's try there: tried and set back through the connection too.
        let osc = try XCTUnwrap(s.tryDecision("overspeed_control").current)
        XCTAssertTrue(c.tryValue("overspeed_control", to: 1 - osc))
        clock.advance(1_000)
        XCTAssertEqual(s.tryDecision("overspeed_control").current, 1 - osc)
        XCTAssertTrue(c.setBack("overspeed_control"))
        clock.advance(1_000)
        XCTAssertEqual(s.tryDecision("overspeed_control").current, osc)
        c.close()
    }

    /// The simulated UT5 MAX lists Android's drive-mode limit and overspeed control tries (owner, December 2026), and
    /// never top speed as a try.
    func testTheUt5MaxTriesAreListedAndTopSpeedIsNot() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let d = try XCTUnwrap(c.session?.descriptor)
        let rows = c.controls.sections.flatMap(\.rows)
        for key in ["drive_speed_limit", "overspeed_control"] {
            XCTAssertFalse(ControlPanel.triedOnAndroidOnly(key, d), key)
            XCTAssertTrue(rows.contains { $0.key == key && $0.kind == .experimental }, key)
        }
        XCTAssertFalse(rows.contains { $0.key == "maximum_speed" && $0.kind == .experimental })
        let page = ExperimentalPage.page(experimentalInputs(c, model: model, units: "mi"))
        XCTAssertTrue(page.tryRows.contains { $0.key == "drive_speed_limit" })
        XCTAssertFalse(page.tryRows.contains { $0.key == "maximum_speed" })
        c.close()
    }
}
