// Setup's last step's Home style choice (OnboardingScreen.homeStyleChoice): Go to Home stores the style shown there as
// the owner's choice (HomeStylePrefs.markChosen), Clean preselected on a new installation; Skip chooses nothing; setup's
// end forgets a pick.
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SetupHomeStyleTests: XCTestCase {
    private var suite: String!
    private var settings: UserDefaults!
    private var folder: URL!

    override func setUpWithError() throws {
        suite = "volt-setup-style-\(UUID().uuidString)"
        settings = UserDefaults(suiteName: suite)!
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SetupHomeStyle.pending = nil
    }
    override func tearDownWithError() throws {
        SetupHomeStyle.pending = nil
        SetupSession.shared.reset()
        settings.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func model() -> AppModel {
        AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder)
    }

    private var stored: [String?] {
        [settings.string(forKey: HomeStyleChoice.key), settings.object(forKey: HomeStyleChoice.chosenKey).map { "\($0)" },
         settings.string(forKey: HomeStyleChoice.originKey)]
    }

    /// A new installation: the launch seed stored Clean, unchosen; the step preselects Clean, and Go to Home keeps it as a
    /// choice.
    func testANewInstallationsSetupChoosesCleanAtGoToHome() {
        let m = model()
        XCTAssertEqual(stored, ["clean", nil, "install"], "the seed: Clean, unchosen, origin install")
        let shown = HomeStyleChoice.setupChoice(pending: SetupHomeStyle.pending, rerun: false, stored: settings.string(forKey: HomeStyleChoice.key))
        XCTAssertEqual(shown, "clean", "Clean preselected")
        let router = Router()
        router.path = [.setup(.done)]
        SetupDoneView.goHome(style: shown, model: m, router: router, session: SetupSession.shared)
        XCTAssertEqual(stored, ["clean", "1", "install"], "Go to Home records Clean as the owner's choice")
        XCTAssertTrue(router.path.isEmpty, "and opens Home")
        XCTAssertFalse(m.widgetsHome)
    }

    /// Widgets picked on the step: held until Go to Home, then stored, chosen; setup's end forgets the pick.
    func testAWidgetsPickIsStoredAtGoToHome() {
        let m = model()
        SetupHomeStyle.pending = HomeStyleChoice.widgets
        XCTAssertEqual(stored, ["clean", nil, "install"], "a pick stores nothing until setup ends")
        let shown = HomeStyleChoice.setupChoice(pending: SetupHomeStyle.pending, rerun: false, stored: settings.string(forKey: HomeStyleChoice.key))
        XCTAssertEqual(shown, "widgets")
        SetupDoneView.goHome(style: shown, model: m, router: Router(), session: SetupSession.shared)
        XCTAssertEqual(stored, ["widgets", "1", "install"])
        XCTAssertTrue(m.widgetsHome)
        XCTAssertNil(SetupHomeStyle.pending, "setup's end forgets the pick")
    }

    /// Skip (and a rerun's Cancel) choose nothing: the style stays unchosen, and the pick is forgotten.
    func testSkipChoosesNothing() {
        _ = model()
        SetupHomeStyle.pending = HomeStyleChoice.widgets
        SetupBack.finish(router: Router(), session: SetupSession.shared)
        XCTAssertEqual(stored, ["clean", nil, "install"])
        XCTAssertNil(SetupHomeStyle.pending)
        SetupHomeStyle.pending = HomeStyleChoice.widgets
        SetupBack.leave(router: Router(), session: SetupSession.shared)
        XCTAssertNil(SetupHomeStyle.pending)
    }

    /// A rerun shows the current style (Widgets here), and an earlier owner's restored style is kept.
    func testARerunShowsTheCurrentStyle() {
        let m = model()
        m.setWidgetsHome(true)
        let shown = HomeStyleChoice.setupChoice(pending: nil, rerun: true, stored: settings.string(forKey: HomeStyleChoice.key))
        XCTAssertEqual(shown, "widgets")
        SetupDoneView.goHome(style: shown, model: m, router: Router(), session: SetupSession.shared)
        XCTAssertEqual(stored, ["widgets", "1", "install"], "unchanged: the same style, still chosen, origin kept")
    }
}
