// Setup's last step's Home style choice (OnboardingScreen.homeStyleChoice): Go to Home stores the style shown there as
// the owner's choice (HomeStylePrefs.markChosen), Clean preselected on a new installation; Skip chooses nothing; setup's
// end forgets a pick, and so does a new run; Back up Volt stores an explicit pick first (#833 review).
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
        SetupSession.shared.reset()
    }
    override func tearDownWithError() throws {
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
        let shown = HomeStyleChoice.setupChoice(pending: SetupSession.shared.homeStylePick, rerun: false, stored: settings.string(forKey: HomeStyleChoice.key))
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
        SetupSession.shared.homeStylePick = HomeStyleChoice.widgets
        XCTAssertEqual(stored, ["clean", nil, "install"], "a pick stores nothing until setup ends")
        let shown = HomeStyleChoice.setupChoice(pending: SetupSession.shared.homeStylePick, rerun: false, stored: settings.string(forKey: HomeStyleChoice.key))
        XCTAssertEqual(shown, "widgets")
        SetupDoneView.goHome(style: shown, model: m, router: Router(), session: SetupSession.shared)
        XCTAssertEqual(stored, ["widgets", "1", "install"])
        XCTAssertTrue(m.widgetsHome)
        XCTAssertNil(SetupSession.shared.homeStylePick, "setup's end forgets the pick")
    }

    /// Skip (and a rerun's Cancel) choose nothing: the style stays unchosen, and the pick is forgotten.
    func testSkipChoosesNothing() {
        _ = model()
        SetupSession.shared.homeStylePick = HomeStyleChoice.widgets
        SetupBack.finish(router: Router(), session: SetupSession.shared)
        XCTAssertEqual(stored, ["clean", nil, "install"])
        XCTAssertNil(SetupSession.shared.homeStylePick)
        SetupSession.shared.homeStylePick = HomeStyleChoice.widgets
        SetupBack.leave(router: Router(), session: SetupSession.shared)
        XCTAssertNil(SetupSession.shared.homeStylePick)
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

    /// A pick left behind by a setup that ended another way (Back up Volt, a notification, Back off the first page) is
    /// forgotten when the next run starts: it never preselects over the current style (#833 review F04).
    func testANewRunForgetsAnEarlierPick() {
        let m = model()
        SetupSession.shared.homeStylePick = HomeStyleChoice.widgets
        let router = Router()
        SetupSession.open(router: router, rerun: true)
        XCTAssertNil(SetupSession.shared.homeStylePick)
        let shown = HomeStyleChoice.setupChoice(pending: SetupSession.shared.homeStylePick, rerun: true,
                                                stored: settings.string(forKey: HomeStyleChoice.key))
        XCTAssertEqual(shown, "clean", "the current style, not the old pick")
        XCTAssertFalse(m.widgetsHome)
    }

    /// Back up Volt from the last page: closing the backup reopens the app on Home, so an explicit pick is stored first
    /// (#833 review F06); with nothing picked, nothing is stored.
    func testBackUpVoltKeepsAnExplicitPick() {
        let m = model()
        SetupDoneView.beforeBackup(model: m, session: SetupSession.shared)
        XCTAssertEqual(stored, ["clean", nil, "install"], "nothing picked: nothing stored, as Skip")
        SetupSession.shared.homeStylePick = HomeStyleChoice.widgets
        SetupDoneView.beforeBackup(model: m, session: SetupSession.shared)
        XCTAssertEqual(stored, ["widgets", "1", "install"], "Widgets picked: Home opens as Widgets after the backup")
        XCTAssertTrue(m.widgetsHome)
    }

    /// Back up Volt's step runs only when the backup page actually opens (Continue), never for a cancelled prompt, and
    /// never for a file opened in Volt afterwards (#840 review).
    func testTheBackupStepRunsOnlyWhenThePageOpens() throws {
        let session = AppSession(make: { AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: self.settings, ridesRoot: self.folder) })
        defer { session.flow = nil }
        var ran = 0
        session.askBackup(restore: true) { ran += 1 }
        session.prompt = nil                       // Cancel
        XCTAssertEqual(ran, 0, "a cancelled prompt runs nothing")
        let file = folder.appendingPathComponent("not-a-backup.zip")
        try Data("x".utf8).write(to: file)
        XCTAssertNotNil(session.begin(restore: true, preselect: nil, file: file), "a file opened in Volt")
        XCTAssertEqual(ran, 0, "never runs an earlier prompt's step")
        session.flow = nil
        session.askBackup(restore: true) { ran += 1 }
        XCTAssertNotNil(session.begin(restore: true, preselect: nil), "Continue")
        XCTAssertEqual(ran, 1, "runs once as the page opens")
        session.flow = nil
        XCTAssertNotNil(session.begin(restore: true, preselect: nil))
        XCTAssertEqual(ran, 1, "and only once")
    }
}

