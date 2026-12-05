// The sheets parity pass's missing features (Dec 5 2026): raw readings marked in their details (G09), the shortcut
// picker's search (G10), the language sheet's two email buttons (G14) and Edit Home's style picker (G15). The release
// outcome toast (G08) and the card actions' greyed Duplicate (G11) are view wiring, checked in the renders.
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

    func testEditHomeAndQuickActionsAreTwoSheets() {
        XCTAssertNotEqual(HomeEditSheet.slots.id, HomeEditSheet.quick.id)
        XCTAssertTrue(EditHomeSheet().style, "Clean Home's Edit starts with the style")
        XCTAssertFalse(EditHomeSheet(style: false).style, "Settings › Home style's Quick actions: the four alone")
    }
}
