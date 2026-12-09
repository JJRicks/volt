// The sheets parity pass's missing features (Dec 5 2026): raw readings marked in their details (G09), the shortcut
// picker's search (G10), the language sheet's two email buttons (G14) and Edit Home's style picker (G15). The card
// actions' Duplicate (G11) is view wiring, checked in the renders: iOS's dialog drops a disabled action, so it's left out
// where it can't be done (#943 F07). #943's other P3s: the release outcome held behind sheets (F05), the shown style
// recorded (F02), search captions (F04), one greying (F01).
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class SheetFeaturesTests: XCTestCase {
    // MARK: #934 r1 F03 (a compact choice's freshness, segmented or rows)

    /// A compact control (Charge limit's five, drawn as rows from the accessibility sizes on) takes a tap only on a fresh
    /// readback, as its segmented control does: not on a last-known value or none. The rule has no text size in it, so
    /// the rows at AX3/AX5 and the segmented control at default text answer alike. A long radio list keeps `enabled`.
    func testCompactChoicesNeedAFreshReadbackAtEverySize() {
        XCTAssertTrue(ChoiceSheetRule.choosable(compact: true, enabled: true, current: 80, lastKnown: false))
        XCTAssertFalse(ChoiceSheetRule.choosable(compact: true, enabled: true, current: 80, lastKnown: true), "last known")
        XCTAssertFalse(ChoiceSheetRule.choosable(compact: true, enabled: true, current: nil, lastKnown: false), "no value")
        XCTAssertFalse(ChoiceSheetRule.choosable(compact: true, enabled: false, current: 80, lastKnown: false), "busy or offline")
        XCTAssertTrue(ChoiceSheetRule.choosable(compact: false, enabled: true, current: nil, lastKnown: true), "a radio list as before")
        XCTAssertFalse(ChoiceSheetRule.choosable(compact: false, enabled: false, current: 3, lastKnown: false))
        // Charge limit's labels are compact, so its AX rows follow the freshness rule.
        XCTAssertTrue(ChoiceSheetRule.compact(key: "charge_limit", labels: ["80%", "85%", "90%", "95%", "100%"]))
    }

    // MARK: G09 (StatsScreen.showMetricDetails)

    func testRawReadingsKeepTheirMarkerInTheDetails() {
        // A value Volt couldn't decode, or a reading stored under a raw name (Telemetry.rawReading).
        XCTAssertTrue(DataReadingDetail.raw(key: "tail_light", label: "Tail light setting (raw)", value: "3", number: 3, driveModeProduct: 0))
        XCTAssertTrue(DataReadingDetail.raw(key: "x", label: "Something", value: "1A2B (raw)", number: nil, driveModeProduct: 0))
        XCTAssertFalse(DataReadingDetail.raw(key: "battery_percent", label: "Battery", value: "92 %", number: 92, driveModeProduct: 0))
        XCTAssertFalse(DataReadingDetail.raw(key: "tail_light", label: "Tail light setting (raw)", value: nil, number: nil, driveModeProduct: 0),
                       "not reported is never raw")
        // A known drive mode is raw only when its code has no name on this model (UT5 MAX: 3 = SPORT, 7 = a raw code).
        XCTAssertFalse(DataReadingDetail.raw(key: "driving_mode", label: "Driving mode (raw)", value: "3", number: 3, driveModeProduct: 2538))
        XCTAssertTrue(DataReadingDetail.raw(key: "driving_mode", label: "Driving mode (raw)", value: "7", number: 7, driveModeProduct: 2538))
    }

    func testDetailLineWordsAndOneMarker() {
        XCTAssertEqual(DataReadingDetail.line(value: "1A2B (raw)", when: "", live: true, raw: true), L.statsDetailRawLive("1A2B"),
                       "the value's own marker goes: the line has one")
        XCTAssertEqual(DataReadingDetail.line(value: "7", when: "14:02", live: false, raw: true), L.statsDetailRawSeenWhen("7", "14:02"))
        XCTAssertEqual(DataReadingDetail.line(value: "92 %", when: "14:02", live: true, raw: false), L.statsDetailLiveWhen("92 %", "14:02"))
        XCTAssertEqual(DataReadingDetail.line(value: "92 %", when: "", live: false, raw: false), L.statsDetailSeen("92 %"))
        if TextCatalog.language == "en" {
            XCTAssertEqual(L.statsDetailRawLive("1A2B"), "1A2B (raw) · Live")
        }
    }

    // MARK: G10 (DashboardScreen.chooseQuickAction's search)

    private var groups: [(String, [QuickAccessActions.Entry])] {
        var out: [(String, [QuickAccessActions.Entry])] = []
        for entry in QuickAccessActions.catalog() {
            if let i = out.firstIndex(where: { $0.0 == entry.group }) { out[i].1.append(entry) } else { out.append((entry.group, [entry])) }
        }
        return out
    }

    func testSearchListsMatchesFlatWithTheirGroup() {
        let all = groups.flatMap(\.1)
        guard let some = all.first else { return XCTFail("an empty catalogue") }
        let name = EditHomeSheet.fullName(some)
        let found = QuickActionPicker.matches(groups, query: String(name.prefix(4)).uppercased())
        XCTAssertTrue(found.contains { $0.entry.id == some.id }, "a name's start, in any case")
        XCTAssertTrue(found.allSatisfy { item in groups.contains { $0.0 == item.group && $0.1.contains { $0.id == item.entry.id } } },
                      "each match keeps its own group")
        // Every match of a group's name, and nothing for words in no name or group.
        let group = groups[0].0
        XCTAssertGreaterThanOrEqual(QuickActionPicker.matches(groups, query: group).count, groups[0].1.count)
        XCTAssertTrue(QuickActionPicker.matches(groups, query: "zzqqxx").isEmpty)
        // The order is the sections' order.
        let ids = QuickActionPicker.matches(groups, query: " ").map(\.entry.id)
        XCTAssertTrue(ids.isEmpty || ids == all.map(\.id))
    }

    /// #943 F04: a search match is captioned with its own group (entry.groupLabel()): Battery alerts, listed with Clean's
    /// own under Ride, says Battery & charging; Ride and Record keep Ride.
    func testSearchCaptionsEachShortcutWithItsOwnGroup() throws {
        let own = HomeQuickActions.ownEntries(chargeAlertsOffered: true)
        let ride = TextCatalog.string("hub_subject_ride"), battery = TextCatalog.string("hub_subject_battery")
        let sections = [(ride, own)] + groups.map { ($0.0, $0.1.filter { e in !own.contains { $0.id == e.id } }) }
        let alerts = try XCTUnwrap(QuickActionPicker.matches(sections, query: "battery").first { $0.entry.id == HomeQuickActions.chargeAlerts })
        XCTAssertEqual(alerts.group, battery, "Battery & charging, not Ride")
        XCTAssertNotEqual(alerts.group, ride)
        let record = try XCTUnwrap(QuickActionPicker.matches(sections, query: EditHomeSheet.fullName(try XCTUnwrap(HomeQuickActions.entry(HomeQuickActions.record))))
            .first { $0.entry.id == HomeQuickActions.record })
        XCTAssertEqual(record.group, ride)
        XCTAssertTrue(QuickActionPicker.matches(sections, query: " ").allSatisfy { $0.group == $0.entry.group }, "every match: its own")
    }

    // MARK: G14 (LanguageSheet.email)

    func testTranslationErrorDraft() {
        let d = LanguageSheet.draft(translation: true, choice: "", preferred: ["en-US"], appVersion: "2.0.8", iosVersion: "26.1")
        XCTAssertEqual(d.subject, IssueReport.translationSubject("en"))
        XCTAssertEqual(d.body, IssueReport.translationBody(appVersion: "2.0.8", iosVersion: "26.1", language: "en", beta: false, systemDefault: true))
        XCTAssertNil(d.file, "nothing attached")
        // A stored choice names the language Volt shows for it: the iPhone's own gate decides (a language it hasn't
        // finished shows English), and Beta follows that language's status.
        let shown = AppLanguages.shown(choice: "de", preferred: ["en-US"])
        let i = AppLanguages.indexOf(shown)
        let beta = AppLanguages.iosStatuses()[i] == "beta"
        let de = LanguageSheet.draft(translation: true, choice: "de", preferred: ["en-US"], appVersion: "2.0.8", iosVersion: "26.1")
        XCTAssertEqual(de.subject, IssueReport.translationSubject(shown))
        XCTAssertEqual(de.body, IssueReport.translationBody(appVersion: "2.0.8", iosVersion: "26.1", language: shown, beta: beta, systemDefault: false))
        // With Android's statuses (German in beta), a German choice is a beta one.
        let finishedDe = LanguageSheet.draft(translation: true, choice: "", preferred: ["en-US"], appVersion: "2.0.8", iosVersion: "26.1",
                                             statuses: AppLanguages.androidStatuses)
        XCTAssertFalse(finishedDe.body.contains(", beta"), "English is stable")
    }

    func testLanguageRequestDraft() {
        let d = LanguageSheet.draft(translation: false, choice: "", preferred: ["de-DE", "en-US"], appVersion: "2.0.8")
        XCTAssertEqual(d.subject, IssueReport.languageRequestSubject())
        XCTAssertEqual(d.body, IssueReport.languageRequestBody(appVersion: "2.0.8", phoneLanguage: "de-DE"))
        XCTAssertNil(d.file)
    }

    // MARK: G15 (CleanHomeScreen.showEdit / HomeStyleScreen.showSlots)

    /// #953 F01: the style cards stack whenever a name's longest word can't fit whole beside its radio in a half card
    /// (the narrow-label ladder), even where Android's rule alone (pickerSideBySide: 1.5 text scale) keeps them side by
    /// side. Italian's "Essenziale" at xxLarge with Volt's 120% fits at 375 pt by the iPhone's own metrics (the review's
    /// 114 pt in 112.5 is within a point, so that exact case wants a render) and doesn't at 320 pt; English's names fit.
    func testTheStyleCardsStackWhenANameCantFitWhole() {
        let saved = VoltTextScale.factor
        defer { VoltTextScale.factor = saved }
        let italian = ["Essenziale", "Widget"]
        let english = [TextCatalog.string("home_style_clean"), TextCatalog.string("home_style_widgets")]
        VoltTextScale.factor = 1
        XCTAssertTrue(HomeStylePicker.namesFitBeside(width: 375, names: italian, typeSize: .large))
        XCTAssertFalse(HomeStylePicker.namesFitBeside(width: 375, names: [String(repeating: "W", count: 14)], typeSize: .large),
                       "a word wider than its room stacks the cards")
        VoltTextScale.factor = 1.2
        XCTAssertTrue(HomeStyleChoice.pickerSideBySide(width: 320, textScale: Double(WidgetsGrid.textScale(.xxLarge))),
                      "Android's rule alone keeps them side by side at 320 pt")
        XCTAssertFalse(HomeStylePicker.namesFitBeside(width: 320, names: italian, typeSize: .xxLarge), "Essenziale would break")
        XCTAssertTrue(HomeStylePicker.namesFitBeside(width: 375, names: english, typeSize: .xxLarge))
    }

    /// #943 F02: a tap on the style already shown is still the owner's choice (HomeStylePicker.java: picked.accept on
    /// every tap), so a later pre-Hub restore keeps it; only a new style closes the sheet.
    func testTappingTheShownStyleRecordsTheChoice() {
        let suite = "volt-sheet-style-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
        XCTAssertFalse(model.widgetsHome)
        XCTAssertFalse(settings.bool(forKey: HomeStyleChoice.chosenKey), "a new installation: unchosen")
        XCTAssertFalse(EditHomeSheet.pickStyle(false, model), "Clean again: the sheet stays")
        XCTAssertTrue(settings.bool(forKey: HomeStyleChoice.chosenKey), "chosen")
        XCTAssertEqual(settings.string(forKey: HomeStyleChoice.key), HomeStyleChoice.clean)
        XCTAssertTrue(EditHomeSheet.pickStyle(true, model), "a new style closes it")
        XCTAssertTrue(model.widgetsHome)
    }

    /// #943 F01: a compact control's choices with no fresh readback are greyed once: the whole set fades to half, as the
    /// greyed segmented control, its rows in their own ink inside it; a radio list mutes its rows and doesn't fade.
    func testStaleCompactChoicesAreGreyedOnce() {
        XCTAssertEqual(ChoiceSheetRule.greying(compact: true, choosable: false), .init(faded: true, mutedRows: false))
        XCTAssertEqual(ChoiceSheetRule.greying(compact: true, choosable: true), .init(faded: false, mutedRows: false))
        XCTAssertEqual(ChoiceSheetRule.greying(compact: false, choosable: false), .init(faded: false, mutedRows: true))
        XCTAssertEqual(ChoiceSheetRule.greying(compact: false, choosable: true), .init(faded: false, mutedRows: false))
        // Charge limit only last known: compact, not choosable, so one fade.
        let compact = ChoiceSheetRule.compact(key: "charge_limit", labels: ["80%", "85%", "90%", "95%", "100%"])
        let choosable = ChoiceSheetRule.choosable(compact: compact, enabled: true, current: 80, lastKnown: true)
        let greying = ChoiceSheetRule.greying(compact: compact, choosable: choosable)
        XCTAssertTrue(greying.faded != greying.mutedRows, "never both")
    }

    /// #943 F05: Release's outcome waits for an open sheet like every Security message (HeldSecurityNotice), then shows.
    func testTheReleaseOutcomeWaitsForAnOpenSheet() {
        let suite = "volt-sheet-release-\(UUID().uuidString)"
        let settings = UserDefaults(suiteName: suite)!
        defer { settings.removePersistentDomain(forName: suite) }
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: settings)
        let held = HeldSecurityNotice.shared
        held.clear()
        var sheet = true
        held.presenting = { sheet }
        held.poll = 0.05
        held.lineSerial = { model.rides.message?.serial }
        defer { held.presenting = HeldSecurityNotice.defaultPresenting; held.poll = 0.5; held.clear()
                held.lineSerial = { AppSession.current?.model?.rides.message?.serial } }
        model.announceRelease(.RELEASED)
        XCTAssertEqual(held.held, SecurityText.released, "held while a sheet is up")
        XCTAssertNotEqual(model.rides.message?.text, SecurityText.released, "not drawn under it")
        sheet = false
        let end = Date().addingTimeInterval(30) // returns early; only bounds a hang
        while model.rides.message?.text != SecurityText.released && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertEqual(model.rides.message?.text, SecurityText.released, "shown once the sheet closes")
        XCTAssertNil(held.held)
        model.announceRelease(.NOT_CONFIRMED)
        XCTAssertNil(held.held, "the held release's sheet speaks for an unconfirmed one")
    }

    func testEditHomeAndQuickActionsAreTwoSheets() {
        XCTAssertNotEqual(HomeEditSheet.slots.id, HomeEditSheet.quick.id)
        XCTAssertTrue(EditHomeSheet().style, "Clean Home's Edit starts with the style")
        XCTAssertFalse(EditHomeSheet(style: false).style, "Settings › Home style's Quick actions: the four alone")
    }
}
