// Service's Diagnostics & connection activity row (HubSubjects.DIAGNOSTICS, MainActivity.openDiagnostics): it opens Data
// on its Diagnostics section above Service, even after a long time away from Data, and Hub search finds it under Service
// by its name (HubText.pageRowTitles).
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class ServiceDiagnosticsRowTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var root: URL!

    override func setUpWithError() throws {
        suite = "volt-service-diag-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    /// The row opens Data above Service on Diagnostics. A Data clock that would expire (another boot) is judged and cleared
    /// first, so Data's own return check (DataChoices.returned) keeps Diagnostics instead of going back to Overview.
    func testTheRowOpensDataOnDiagnosticsAboveService() {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        _ = prefs.set(PrefsRegistry.App.statsSection, "Charts")
        DataChoices.markAway(settings, nowMs: 1_000, boot: DataChoices.bootID - 1)
        let router = Router()
        router.path = [.service]
        ServiceDiagnosticsRow.open(settings, router)
        XCTAssertEqual(router.path, [.service, .moreReadings], "Data opens above Service, so Back returns to Service")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsSection), StatsKeys.diagnostics)
        XCTAssertEqual(StatsKeys.diagnostics, "Diagnostics", "StatsScreen.SECTIONS' stored id")
        XCTAssertEqual(prefs.get(PrefsRegistry.App.statsAwayElapsed), -1, "the away clock is cleared")
        let choices = DataChoices(settings: settings)
        choices.returned()
        XCTAssertEqual(choices.section, "Diagnostics", "Data shows Diagnostics, not Overview")
    }

    /// HubNav.open: a Data already in the stack closes the pages above it rather than opening a second Data.
    func testADataAlreadyInTheStackIsReused() {
        let router = Router()
        router.path = [.moreReadings, .dataStorage, .service]
        ServiceDiagnosticsRow.open(settings, router)
        XCTAssertEqual(router.path, [.moreReadings])
        XCTAssertEqual(Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.statsSection), "Diagnostics")
    }

    /// Hub search finds the row by its name under Service (Android's page entry with HubText.pageRowTitles' words), and
    /// the result opens Service, where the row is drawn now.
    func testSearchFindsTheRowUnderService() {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             ridesRoot: root)
        let index = model.searchIndex(units: "mi", temperature: "c")
        XCTAssertEqual(L.serviceDiagnostics, "Diagnostics & connection activity")
        for query in ["connection activity", "diagnostics"] {
            let found = HubSearch.search(index, query).filter { $0.kind == .page && $0.page == HubPages.service }
            XCTAssertEqual(found.count, 1, query)
            XCTAssertEqual(found.first.flatMap { SearchDestination.place($0) }?.route, .service, query)
        }
    }
}
