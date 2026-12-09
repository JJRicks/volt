// Settings' choices on the iPhone: each is stored under Android's name with Android's value and default, changing one
// changes what the app draws without a restart, a value the app doesn't know is shown as Android shows it and never
// written back by opening a page, an unfinished language can't be shown, and haptics obey their switch.

import SwiftUI
import UIKit
import UserNotifications
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SettingsTests: XCTestCase {
    private let keys = ["theme", "text_scale", "time_format", "haptics_enabled", "app_language", "units", "temperature_unit"]
    private var saved: [String: Any] = [:]

    override func setUp() {
        let d = UserDefaults.standard
        for k in keys { saved[k] = d.object(forKey: k); d.removeObject(forKey: k) }
        AppSettingsState.applyScaleAndLanguage()
    }

    override func tearDown() {
        let d = UserDefaults.standard
        for k in keys { if let v = saved[k] { d.set(v, forKey: k) } else { d.removeObject(forKey: k) } }
        AppSettingsState.applyScaleAndLanguage()
    }

    /// Developer options › Test layouts › slot 3 (MoreScreen.developerOptions): no scooter saved, nothing is written
    /// (Android's "Choose a scooter first"); with one, the example goes over the owner's own slot 3 of that scooter's
    /// dashboard, and an open dashboard's slots list reads it at once.
    func testDeveloperSlot3SavesTheExampleOverTheActiveScootersSlot() throws {
        let name = "volt-developer-slot3-tests"
        let settings = try XCTUnwrap(UserDefaults(suiteName: name))
        settings.removePersistentDomain(forName: name)
        defer { settings.removePersistentDomain(forName: name) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { ManualScheduler() },
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true))
        XCTAssertNil(model.forceExampleSlot(), "no scooter: nothing to save into")
        let scooter = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:0a", advertisedPid: "25382")
        model.store.put(scooter)
        model.select(scooter.id)
        let config = DashboardConfig(store: UserDefaultsDashboardStore(settings), profileId: scooter.id.uuidString)
        XCTAssertTrue(config.saveSlot(2, "Mine", 4))
        XCTAssertEqual(config.slot(2)?.example, false, "the owner's slot 3")
        XCTAssertEqual(model.forceExampleSlot(), true)
        let after = DashboardConfig(store: UserDefaultsDashboardStore(settings), profileId: scooter.id.uuidString)
        XCTAssertEqual(after.slot(2)?.example, true, "the example again")
        XCTAssertEqual(after.slot(2)?.name, "All widgets", "EXAMPLE_SLOT_NAME")
        XCTAssertEqual(after.slot(2)?.columns, AllWidgetsDashboard.columns)
    }

    /// Developer options › Simulated model: a pick while simulating starts the simulation again as that model (its
    /// advertised ID, its rules, its drive modes), the next one too; and slot 3 then loads into the simulated dashboard
    /// Home shows (#842 review), never a saved scooter's.
    func testSimulatedModelRestartsTheSimulationAndSlot3LoadsThere() throws {
        let name = "volt-developer-model-tests"
        let settings = try XCTUnwrap(UserDefaults(suiteName: name))
        settings.removePersistentDomain(forName: name)
        defer { settings.removePersistentDomain(forName: name) }
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { clock },
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true))
        model.startSimulation(charge: .start)
        clock.advance(4_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        let gt3 = try XCTUnwrap(SimulatorModels.entries.first { $0.label == "GT3 Max (US)" })
        model.chooseSimulatedModel(gt3)
        clock.advance(4_000)
        let c = try XCTUnwrap(model.connection)
        XCTAssertTrue(c.isSimulated)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertEqual(c.session?.descriptor.rulePid, "24182", "the new simulation is the GT3 Max")
        XCTAssertEqual(c.simulatedDriveModes, [11, 2, 3, 5])
        c.setSimulatedDriveMode(2)
        XCTAssertEqual(c.simulatedDriveMode, 2)
        XCTAssertNil(c.simulatedCharger, "one charger family: nothing detected, as Android's")
        XCTAssertEqual(model.forceExampleSlot(), true, "no saved scooter needed while simulating")
        let simulated = model.widgetsEditor(for: c).config
        XCTAssertEqual(simulated.slot(2)?.example, true)
        XCTAssertEqual(simulated.slot(2)?.name, "All widgets", "EXAMPLE_SLOT_NAME")
        model.exitSimulation()
        XCTAssertEqual(model.simulatedModel, gt3, "kept for the next simulation, in memory")
    }

    /// #861 round 1: a simulated model with no charge limit offers the charge alert sheet; what it sets stays with the
    /// simulation (ChargeBar.simulatedAlert), never the selected scooter's saved alerts, and is gone when it ends.
    func testChargeAlertsSetWhileSimulatingStayInMemory() throws {
        let name = "volt-simulated-alerts-tests"
        let settings = try XCTUnwrap(UserDefaults(suiteName: name))
        settings.removePersistentDomain(forName: name)
        defer { settings.removePersistentDomain(forName: name) }
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings,
                             makeScheduler: { clock },
                             ridesRoot: FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true))
        let mine = SavedScooter(hardwareAddress: "02:00:00:00:00:09", advertisedPid: "25382") // a UT5 MAX: no alerts of its own
        model.store.put(mine)
        model.select(mine.id)
        model.chooseSimulatedModel(try XCTUnwrap(SimulatorModels.entries.first { $0.label == "GT3 Max (US)" }))
        model.startSimulation(charge: .start)
        clock.advance(4_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        let hub = model.chargeAlerts
        XCTAssertTrue(hub.offered, "the GT3 Max has no charge limit: alerts offered")
        // The simulation's dashboard has the GT3 Max's own Setting tiles (#865).
        func tiles() throws -> [String]? {
            let c = try XCTUnwrap(model.connection)
            return model.widgetsEditor(for: c).config.widgets.first { $0.type == "shortcuts" }?.quickActions
        }
        XCTAssertEqual(try tiles(), ModelTiles.simulationSettingTiles(model.connection?.session?.descriptor))
        XCTAssertNil(hub.showSheet())
        let chosen = ChargeAlertPolicy.Settings(true, 90, true, 15, true, false)
        XCTAssertTrue(hub.set(chosen))
        XCTAssertEqual(hub.settings, chosen, "the sheet shows what it set")
        let saved = { settings.dictionaryRepresentation().keys.filter { $0.contains("charge_alerts_") } }
        XCTAssertEqual(saved(), [], "nothing saved for the real scooter")
        // #865 round 1: another simulated model starts from the scooter's own alerts, not the last model's choices.
        let other = try XCTUnwrap(SimulatorModels.entries.first { $0.label != "GT3 Max (US)" && !$0.pid.isEmpty
            && !SimulatorModels.facts($0.descriptor)[0] })
        model.chooseSimulatedModel(other)
        clock.advance(4_000)
        XCTAssertEqual(model.connection?.phase, .ready)
        hub.update()
        XCTAssertEqual(hub.settings, .OFF, "\(other.label): the GT3 Max's choices went with it")
        // #865 round 1: the untouched tiles follow the new model.
        XCTAssertEqual(try tiles(), ModelTiles.simulationSettingTiles(model.connection?.session?.descriptor), other.label)
        XCTAssertTrue(hub.set(chosen))
        model.exitSimulation()
        hub.update()
        XCTAssertEqual(hub.settings, .OFF, "the simulation's choices end with it")
        XCTAssertEqual(saved(), [])
    }

    func testDefaultsAreAndroids() {
        let p = AppSettingsState.prefs
        XCTAssertEqual(p.get(Appearance.pref), "dark")
        XCTAssertEqual(p.get(TextSize.pref), 1)
        XCTAssertEqual(p.get(TimeFormat.pref), "system")
        XCTAssertEqual(p.get(PrefsRegistry.App.hapticsEnabled), true)
        XCTAssertEqual(p.get(PrefsRegistry.App.appLanguage), "")
        XCTAssertTrue(VoltHaptics.enabled)
        XCTAssertEqual(Appearance.forced(p.stored(Appearance.pref)), true, "Android's default theme is Dark")
    }

    func testStoredUnderAndroidsNamesAndTypes() throws {
        let p = AppSettingsState.prefs
        p.set(TextSize.pref, TextSize.scale(progress: 8))
        let n = try XCTUnwrap(UserDefaults.standard.object(forKey: "text_scale") as? NSNumber)
        XCTAssertTrue(CFNumberIsFloatType(n), "text_scale is Android's float")
        XCTAssertEqual(n.floatValue, TextSize.scale(progress: 8))
        XCTAssertEqual(p.raw("app_settings", "text_scale"), .float(TextSize.scale(progress: 8)))
        UserDefaults.standard.set("light", forKey: "theme")
        XCTAssertEqual(p.raw("app_settings", "theme"), .string("light"))
        UserDefaults.standard.set(false, forKey: "haptics_enabled")
        XCTAssertEqual(p.raw("app_settings", "haptics_enabled"), .boolean(false))
        XCTAssertFalse(VoltHaptics.enabled)
        UserDefaults.standard.set("24h", forKey: "time_format")
        XCTAssertTrue(AppSettingsState.use24Hour)
        UserDefaults.standard.set("12h", forKey: "time_format")
        XCTAssertFalse(AppSettingsState.use24Hour)
    }

    func testTextSizeChangesTheFontsAtOnce() {
        let before = VoltType.body.font
        AppSettingsState.prefs.set(TextSize.pref, Float(1.4))
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(VoltTextScale.factor, CGFloat(Float(1.4)), accuracy: 1e-6)
        XCTAssertNotEqual(VoltType.body.font, before)
        // Ui's clamp: a restored 3.0 draws at 1.8, a 0.5 at 0.75; the row still shows the stored value, as Android's.
        AppSettingsState.prefs.set(TextSize.pref, Float(3))
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(VoltTextScale.factor, CGFloat(Float(1.8)), accuracy: 1e-6)
        XCTAssertEqual(TextSize.percent(3), "300%")
        AppSettingsState.prefs.set(TextSize.pref, Float(0.5))
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(VoltTextScale.factor, 0.75, accuracy: 1e-6)
    }

    /// Two text sizes multiplied: Volt's 140% grows text only up to Dynamic Type's own largest size, never past it.
    func testVoltsSizeStopsAtDynamicTypesLargest() {
        let saved = (VoltTextScale.factor, VoltTextScale.contentSize)
        defer { VoltTextScale.factor = saved.0; VoltTextScale.contentSize = saved.1 }
        VoltTextScale.factor = CGFloat(TextSize.scale(progress: TextSize.maxProgress))
        VoltTextScale.contentSize = .large
        XCTAssertEqual(VoltTextScale.factor(for: .body), VoltTextScale.factor, accuracy: 1e-6)
        VoltTextScale.contentSize = .accessibilityExtraExtraExtraLarge
        XCTAssertEqual(VoltTextScale.factor(for: .body), 1, accuracy: 1e-6)
        VoltTextScale.contentSize = .accessibilityLarge
        XCTAssertGreaterThan(VoltTextScale.factor(for: .body), 1)
        XCTAssertLessThanOrEqual(VoltTextScale.factor(for: .body), VoltTextScale.factor)
        // Smaller than 100% always applies.
        VoltTextScale.factor = 0.8
        XCTAssertEqual(VoltTextScale.factor(for: .body), 0.8, accuracy: 1e-6)
    }

    /// A damaged last-known record (a capture time at Int64's end) is no last-seen time, and never traps.
    func testDamagedLastSeenTimeIsUnknown() {
        let record = LastKnownReadings(capturedWallMs: Int64.max, entries: [])
        XCTAssertFalse(DisplayTime.shows(record.capturedWallMs))
        XCTAssertEqual(DashboardState.lastSeenText(record.capturedDate), "")
        XCTAssertEqual(DashboardState.lastSeenText(Date(timeIntervalSince1970: .infinity)), "")
        XCTAssertFalse(DashboardState.lastSeenText(Date()).isEmpty)
    }

    /// The iPhone's text size rebuilds the pages only while Volt's own size is above 100%; at 100% a half-typed key
    /// (kept by the Router, not the page) and an open sheet stay.
    func testTextSizeChangeAt100KeepsTheStack() {
        let a = AppSettingsRoot.rebuildKey(scale: 1, language: "en", timeFormat: "", typeSize: .large)
        let b = AppSettingsRoot.rebuildKey(scale: 1, language: "en", timeFormat: "", typeSize: .accessibility5)
        XCTAssertEqual(a, b)
        XCTAssertEqual(AppSettingsRoot.rebuildKey(scale: 0.8, language: "en", timeFormat: "", typeSize: .large),
                       AppSettingsRoot.rebuildKey(scale: 0.8, language: "en", timeFormat: "", typeSize: .xxxLarge))
        XCTAssertNotEqual(AppSettingsRoot.rebuildKey(scale: 1.4, language: "en", timeFormat: "", typeSize: .large),
                          AppSettingsRoot.rebuildKey(scale: 1.4, language: "en", timeFormat: "", typeSize: .accessibility5))
        let router = Router()
        let id = UUID()
        router.path = [.add, .addKey(id)]
        let entry = router.ownerKeyEntry(id)
        entry.keyText = "8600 12"
        entry.name = "Commuter"
        XCTAssertTrue(router.ownerKeyEntry(id) === entry, "a rebuilt page gets the same entry back")
        XCTAssertEqual(router.ownerKeyEntry(id).keyText, "8600 12")
        router.path = [.add]
        XCTAssertFalse(router.ownerKeyEntry(id) === entry, "leaving the page drops its entry")
    }

    /// Above 100%, the iPhone's text size rebuilds the page stack, but Settings' sheets hang off the root: the Router
    /// keeps the open one, and the text-size sheet itself (and its pending step) is never rebuilt.
    func testOpenSettingsSheetSurvivesARebuild() {
        let router = Router()
        router.path = [.settings]
        router.settingsSheet = .textSize
        XCTAssertNotEqual(AppSettingsRoot.rebuildKey(scale: 1.4, language: "en", timeFormat: "", typeSize: .large),
                          AppSettingsRoot.rebuildKey(scale: 1.4, language: "en", timeFormat: "", typeSize: .xxxLarge))
        router.path = [.settings] // the stack rebuilt under the same path
        XCTAssertEqual(router.settingsSheet, .textSize)
    }

    /// The text-size sample is capped as the app is, and the stale colour follows the size actually drawn.
    func testSampleAndStaleColourFollowTheDrawnSize() {
        XCTAssertEqual(VoltTextScale.capped(1.4, for: .body, at: .accessibilityExtraExtraExtraLarge), 1, accuracy: 1e-6)
        XCTAssertEqual(VoltTextScale.capped(1.4, for: .body, at: .large), 1.4, accuracy: 1e-6)
        let saved = VoltTextScale.factor
        defer { VoltTextScale.factor = saved }
        VoltTextScale.factor = 1
        XCTAssertEqual(VoltPalette.stale(drawing: VoltType.rangeLine, at: .xxLarge), VoltPalette.staleSmall)
        XCTAssertEqual(VoltPalette.stale(drawing: VoltType.rangeLine, at: .xxxLarge), VoltPalette.stale)
        VoltTextScale.factor = 0.8 // 15 × 0.8 × 1.3 = 15.6 pt: not large text, so the 4.5:1 colour
        XCTAssertEqual(VoltPalette.stale(drawing: VoltType.rangeLine, at: .xxxLarge), VoltPalette.staleSmall)
        VoltTextScale.factor = 1.4
        XCTAssertEqual(VoltPalette.stale(drawing: VoltType.rangeLine, at: .xLarge), VoltPalette.stale)
    }

    /// Opening Settings, its Units page and the sheets never rewrites a value the app doesn't know.
    func testUnknownValuesAreShownAsAndroidButNeverWrittenBack() {
        let d = UserDefaults.standard
        d.set("amoled", forKey: "theme")
        d.set("bogus", forKey: "units")
        d.set("25h", forKey: "time_format")
        d.set("de", forKey: "app_language")
        XCTAssertEqual(Appearance.value("amoled"), L.lookDarkName)
        XCTAssertEqual(Appearance.forced("amoled"), false, "MainActivity.darkTheme draws an unknown theme light")
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                             settings: UserDefaults(suiteName: "volt-settings-tests-\(UUID().uuidString)")!)
        for view in [AnyView(SettingsView()), AnyView(UnitsSettingsView()), AnyView(AppearanceSheet()),
                     AnyView(LanguageSheet()), AnyView(TextSizeSheet(stored: 1)), AnyView(AboutView())] {
            let host = UIHostingController(rootView: NavigationStack { view }.environmentObject(model).environmentObject(Router()))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 812))
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            window.isHidden = true
        }
        XCTAssertEqual(d.string(forKey: "theme"), "amoled")
        XCTAssertEqual(d.string(forKey: "units"), "bogus")
        XCTAssertEqual(d.string(forKey: "time_format"), "25h")
        XCTAssertEqual(d.string(forKey: "app_language"), "de")
    }

    /// A stored language is shown (an Android restore's too); a tag Volt doesn't know (a newer Android's) shows English
    /// and keeps its value.
    func testStoredLanguageIsShownAndAnUnknownOneKeepsTheChoice() {
        UserDefaults.standard.set("de", forKey: "app_language")
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(TextCatalog.language, "de")
        XCTAssertEqual(AppSettingsState.displayLocale.identifier.hasPrefix("de"), true)
        XCTAssertEqual(Fmt.decimal(.us, 2.5, 1), "2,5")
        // Ride dates take the display locale's pattern outside English (RidesScreen.datePattern): 6 Dec 2025.
        XCTAssertTrue(RideFormat.monthDay(1_765_000_000_000).contains("Dez"), RideFormat.monthDay(1_765_000_000_000))
        UserDefaults.standard.set("xx", forKey: "app_language")
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(TextCatalog.language, "en")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "app_language"), "xx")
        // Android's eleven languages are all choices; none is In progress.
        XCTAssertEqual(AppLanguages.choices(AppLanguages.iosStatuses()).map { AppLanguages.tags[$0] }, AppLanguages.tags)
        UserDefaults.standard.set("en", forKey: "app_language")
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(TextCatalog.language, "en")
        XCTAssertEqual(AppSettingsState.displayLocale.identifier.hasPrefix("en"), true)
        XCTAssertEqual(RideFormat.monthDay(1_765_000_000_000).hasPrefix("Dec"), true, "English keeps its legacy pattern")
    }

    /// The saved language and text size are applied before the model is built: at launch, a background one too (no page
    /// is drawn there, so nothing else applies them), and after Back up & restore, whose restore may bring another. The
    /// model's notices (the sounding alarm's Stop) are made in it (#1036 r1 F05).
    func testTheSavedLanguageIsAppliedBeforeTheModelIsBuilt() throws {
        let name = "volt-language-at-launch-tests"
        let settings = try XCTUnwrap(UserDefaults(suiteName: name))
        settings.removePersistentDomain(forName: name)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        defer { settings.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        UserDefaults.standard.set("de", forKey: "app_language")
        UserDefaults.standard.set(TextSize.scale(progress: 8), forKey: "text_scale")
        // As a fresh process starts: English, the default size.
        TextCatalog.chosenLanguage = AppLanguages.english
        VoltTextScale.factor = 1
        var built: [(language: String, scale: CGFloat, stop: String)] = []
        let session = AppSession(make: {
            built.append((TextCatalog.language, VoltTextScale.factor, L.alarmStop))
            return AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings, ridesRoot: folder)
        })
        XCTAssertNotNil(session.model)
        XCTAssertEqual(built.count, 1)
        XCTAssertEqual(built.first?.language, "de")
        XCTAssertEqual(built.first?.scale, CGFloat(TextSize.applied(TextSize.scale(progress: 8))))
        XCTAssertEqual(built.first?.stop, TextCatalog.render("service_action_stop", language: "de"))
        XCTAssertNotEqual(built.first?.stop, TextCatalog.render("service_action_stop", language: "en"))
        // A restore brought French: applied before the new model.
        UserDefaults.standard.set("fr", forKey: "app_language")
        session.recover = {}
        session.restart()
        XCTAssertEqual(built.count, 2)
        XCTAssertEqual(built.last?.language, "fr")
        XCTAssertEqual(built.last?.stop, TextCatalog.render("service_action_stop", language: "fr"))
    }

    /// A change of the shown language registers the sounding alarm's Stop again in it (iOS keeps an action's title as
    /// registered) and words the published controls again; applying the same language again does neither (#1036 r1 F05).
    func testALanguageChangeRegistersTheAlarmsStopAgain() throws {
        var changes = 0
        let saved = AppSettingsState.languageChanged
        AppSettingsState.languageChanged = { changes += 1 }
        defer { AppSettingsState.languageChanged = saved }
        UserDefaults.standard.set("de", forKey: "app_language")
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(changes, 1)
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(changes, 1, "the same language: nothing again")
        func stop() -> String? { SystemNoticeCenter.categories().first { $0.identifier == SystemNoticeCenter.alarmCategory }?.actions.first?.title }
        XCTAssertEqual(stop(), TextCatalog.render("service_action_stop", language: "de"))
        UserDefaults.standard.set("tr", forKey: "app_language")
        AppSettingsState.applyScaleAndLanguage()
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(stop(), TextCatalog.render("service_action_stop", language: "tr"))
        // iOS's own center holds the new title after the change.
        AppSettingsState.languageChanged = saved
        let center = SystemNoticeCenter()
        UserDefaults.standard.set("fr", forKey: "app_language")
        AppSettingsState.applyScaleAndLanguage()
        let french = TextCatalog.render("service_action_stop", language: "fr")
        XCTAssertNotEqual(french, TextCatalog.render("service_action_stop", language: "tr"))
        final class Box: @unchecked Sendable { var title: String? }
        let box = Box()
        for _ in 0..<40 where box.title != french {
            let read = expectation(description: "categories")
            UNUserNotificationCenter.current().getNotificationCategories { categories in
                box.title = categories.first { $0.identifier == SystemNoticeCenter.alarmCategory }?.actions.first?.title
                read.fulfill()
            }
            wait(for: [read], timeout: 10)
            if box.title != french { RunLoop.main.run(until: Date().addingTimeInterval(0.25)) }
        }
        XCTAssertEqual(box.title, french)
        withExtendedLifetime(center) {}
    }

    /// A ride's number and unit split at the no-break space nine languages' fmt_quantity puts between them, as Android's
    /// RideText.numberAndRest: the live ride caption's distance (#1036 r1 F10). English as before.
    func testARidesNumberAndUnitSplitAtANoBreakSpace() {
        XCTAssertTrue(RideFormat.numberAndRest("12,34\u{00A0}km") == ("12,34", "km"))
        XCTAssertTrue(RideFormat.numberAndRest("12,34\u{202F}km") == ("12,34", "km"))
        XCTAssertTrue(RideFormat.numberAndRest("12.34 mi") == ("12.34", "mi"))
        XCTAssertTrue(RideFormat.numberAndRest("—") == ("—", ""))
    }

    func testConnectionCuesFollowAndroidsRules() {
        final class Link {}
        let a = Link(), b = Link()
        let cues = ConnectionCues()
        cues.setFocused(true)
        cues.observe(ObjectIdentifier(a), false) // a new link: a baseline
        cues.observe(ObjectIdentifier(a), true)
        XCTAssertEqual(cues.played, ["connected"])
        cues.observe(ObjectIdentifier(a), false)
        XCTAssertEqual(cues.played, ["connected", "disconnected"])
        cues.observe(ObjectIdentifier(a), true) // within five seconds of the loss: quiet
        XCTAssertEqual(cues.played.count, 2)
        cues.observe(ObjectIdentifier(b), true) // another link: a baseline, no cue
        XCTAssertEqual(cues.played.count, 2)
        cues.setFocused(false)
        cues.observe(ObjectIdentifier(b), false) // away from the screen: nothing
        XCTAssertEqual(cues.played.count, 2)
        cues.observe(nil, false) // a simulation (no source): nothing
        XCTAssertEqual(cues.played.count, 2)
    }

    func testHapticsOffSilencesTheCues() {
        UserDefaults.standard.set(false, forKey: "haptics_enabled")
        final class Link {}
        let a = Link()
        let cues = ConnectionCues()
        cues.setFocused(true)
        cues.observe(ObjectIdentifier(a), false)
        cues.observe(ObjectIdentifier(a), true)
        XCTAssertEqual(cues.played, [], "Haptic feedback off: no connection cue")
    }

    func testSimulationNeverCues() {
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(),
                             settings: UserDefaults(suiteName: "volt-settings-tests-\(UUID().uuidString)")!)
        let cues = ConnectionCues()
        cues.attach(model)
        cues.setFocused(true)
        model.startSimulation()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        XCTAssertEqual(cues.played, [])
        model.exitSimulation()
    }

    func testLastSeenFollowsTheTimeFormat() {
        let now = Date(timeIntervalSince1970: 1_796_198_400)
        let zone = TimeZone(identifier: "America/Boise")!
        UserDefaults.standard.set("24h", forKey: "time_format")
        XCTAssertEqual(DashboardState.lastSeenText(now.addingTimeInterval(-60), now: now, zone: zone,
                                                   locale: Locale(identifier: "en_US")), "00:59")
        UserDefaults.standard.set("12h", forKey: "time_format")
        XCTAssertEqual(DashboardState.lastSeenText(now.addingTimeInterval(-60), now: now, zone: zone,
                                                   locale: Locale(identifier: "en_US")).replacingOccurrences(of: "\u{202F}", with: " "), "12:59 AM")
    }
}

private extension L {
    static var lookDarkName: String { Appearance.names[0] }
}
