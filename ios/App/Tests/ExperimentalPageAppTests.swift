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
        XCTAssertTrue(c.setBack("acceleration"))
        clock.advance(1_000)
        XCTAssertEqual(s.tryDecision("acceleration").current, before)
        // Never-tried controls are refused through the same path.
        XCTAssertFalse(c.tryValue("overspeed_control", to: 0))
        c.close()
    }

    /// Home's tile picker leaves out the controls the iPhone never tries (Android's UT5 MAX lists them as tries).
    func testNeverTriedControlsHaveNoHomeTile() throws {
        let clock = ManualScheduler()
        let model = makeModel(clock)
        let c = model.startSimulation()
        clock.advance(4_000)
        let d = try XCTUnwrap(c.session?.descriptor)
        for key in ["drive_speed_limit", "overspeed_control"] {
            XCTAssertTrue(ControlPanel.triedOnAndroidOnly(key, d), key)
            XCTAssertFalse(c.controls.sections.flatMap(\.rows).contains { $0.key == key }, key)
        }
        c.close()
    }
}
