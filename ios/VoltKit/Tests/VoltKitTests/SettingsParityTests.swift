// Replays Settings' golden cases (ios/Parity/settings-v1.json, written from Volt's Java by tests/ParityExportSettings.java)
// against VoltKit's ports. Every case is a displayed string, a Bool, an integer or a float's exact bits (Java's float
// arithmetic, + and × only), so all of them match exactly.
import Foundation
import XCTest
@testable import VoltKit

final class SettingsParityTests: XCTestCase {
    private func json() throws -> [String: Any] { try Parity.load("settings-v1.json") }
    private func list(_ key: String) throws -> [[String: Any]] { try XCTUnwrap(try json()[key] as? [[String: Any]], key) }
    private func float(_ bits: Any?) -> Float { Float(bitPattern: UInt32(truncatingIfNeeded: (bits as! NSNumber).int64Value)) }

    func testAppearanceValueAndTheme() throws {
        let cases = try list("appearance")
        XCTAssertEqual(cases.count, 14)
        for c in cases {
            let stored = c["stored"] as? String
            let systemDark = c["systemDark"] as! Bool
            XCTAssertEqual(Appearance.value(stored), c["value"] as? String, "\(String(describing: stored))")
            XCTAssertEqual(Appearance.isDark(stored, systemDark: systemDark), c["dark"] as? Bool, "\(String(describing: stored)) \(systemDark)")
            // The forced style agrees with the theme drawn: nil follows the phone.
            let forced = Appearance.forced(stored)
            XCTAssertEqual(forced ?? systemDark, c["dark"] as? Bool)
        }
        XCTAssertEqual(Appearance.themes, Appearance.pref.rule.choices)
        XCTAssertEqual(Appearance.pref.defaultValue, Appearance.fallback)
    }

    func testTextSizeSteps() throws {
        let steps = try list("textSteps")
        XCTAssertEqual(steps.count, TextSize.maxProgress + 1)
        for s in steps {
            let p = s["progress"] as! Int
            XCTAssertEqual(TextSize.scale(progress: p).bitPattern, float(s["scaleBits"]).bitPattern, "step \(p)")
            XCTAssertEqual(TextSize.percent(TextSize.scale(progress: p)), s["label"] as? String)
        }
        for s in try list("textStored") {
            let stored = float(s["storedBits"])
            XCTAssertEqual(TextSize.progress(stored: stored), s["progress"] as? Int, "\(stored)")
            XCTAssertEqual(TextSize.percent(stored), s["value"] as? String, "\(stored)")
            XCTAssertEqual(TextSize.applied(stored).bitPattern, float(s["appliedBits"]).bitPattern, "\(stored)")
        }
        XCTAssertEqual(TextSize.pref.defaultValue, TextSize.fallback)
    }

    func testTimeFormat() throws {
        let choices = try list("timeChoices")
        XCTAssertEqual(choices.map { $0["value"] as! String }, TimeFormat.values)
        XCTAssertEqual(choices.map { $0["label"] as! String }, TimeFormat.names)
        XCTAssertEqual(TimeFormat.values, TimeFormat.pref.rule.choices)
        XCTAssertEqual(TimeFormat.pref.defaultValue, TimeFormat.fallback)
        let cases = try list("is24Hour")
        XCTAssertEqual(cases.count, 14)
        for c in cases {
            XCTAssertEqual(DisplayTime.is24Hour(c["stored"] as? String, phone24Hour: c["phone24"] as! Bool), c["is24"] as? Bool, "\(c)")
        }
    }

    func testUnitsSummary() throws {
        let cases = try list("unitsSummary")
        XCTAssertEqual(cases.count, 24)
        for c in cases {
            XCTAssertEqual(UnitPreferences.summary(units: c["units"] as! String, temperature: c["temperature"] as! String,
                                                   hours24: c["hours24"] as! Bool), c["value"] as? String)
        }
    }

    func testDisplayLocale() throws {
        for c in try list("displayLocale") {
            let current = Locale(identifier: (c["current"] as! String).replacingOccurrences(of: "-", with: "_"))
            XCTAssertEqual(DisplayLocale.tag(language: c["language"] as! String, current: current), c["tag"] as? String, "\(c)")
        }
    }

    func testLanguageTableAndPicker() throws {
        let languages = try list("languages")
        XCTAssertEqual(languages.map { $0["tag"] as! String }, AppLanguages.tags)
        XCTAssertEqual(languages.map { $0["endonym"] as! String }, AppLanguages.endonyms)
        XCTAssertEqual(languages.map { $0["status"] as! String }, AppLanguages.androidStatuses)
        for p in try list("pickers") {
            let name = p["name"] as! String
            let statuses = p["statuses"] as! [String]
            if name != "android" {
                XCTAssertEqual(AppLanguages.iosStatuses(finished: name.split(separator: ",").map(String.init)), statuses, name)
            }
            XCTAssertEqual(AppLanguages.choices(statuses), p["choices"] as? [Int], name)
            XCTAssertEqual(AppLanguages.inProgress(statuses), p["inProgress"] as? [Int], name)
            XCTAssertEqual(AppLanguages.offered(statuses), p["offered"] as? Bool, name)
        }
        // Today's iPhone: every language is finished, with Android's statuses (English stable, the ten beta).
        XCTAssertEqual(AppLanguages.iosStatuses(), AppLanguages.androidStatuses)
        XCTAssertEqual(AppLanguages.choices(AppLanguages.iosStatuses()), Array(0..<11))
        XCTAssertEqual(AppLanguages.inProgress(AppLanguages.iosStatuses()), [])
        // A language beside English ships, so Settings has its Language row (LanguageSheet.offered).
        XCTAssertTrue(AppLanguages.offered())
    }

    func testLanguageValues() throws {
        for c in try list("languageValues") {
            let finished = (c["finished"] as! String).split(separator: ",").map(String.init)
            XCTAssertEqual(AppLanguages.value(choice: c["choice"] as! String, systemName: c["system"] as! String,
                                              statuses: AppLanguages.iosStatuses(finished: finished)), c["value"] as? String, "\(c)")
        }
        let template = try XCTUnwrap(try json()["inProgressDescription"] as? String)
        XCTAssertEqual(template.replacingOccurrences(of: "%1$s", with: "Deutsch"),
                       TextCatalog.string("more_language_in_progress_description", "Deutsch"))
    }

    func testConnectionFeedback() throws {
        let scripts = try list("feedback")
        XCTAssertEqual(scripts.count, 7)
        final class Link {}
        for script in scripts {
            var clock: Int64 = 0
            let state = ConnectionFeedbackState<ObjectIdentifier>(elapsed: { clock })
            let s1 = Link(), s2 = Link()
            for step in script["steps"] as! [[String: Any]] {
                let name = step["source"] as! String
                let source = name == "s1" ? ObjectIdentifier(s1) : name == "s2" ? ObjectIdentifier(s2) : nil
                clock = (step["time"] as! NSNumber).int64Value
                let connected = step["connected"] as! Bool, focused = step["focused"] as! Bool
                var event = "none"
                if step["op"] as! String == "b" { state.baseline(source, connected: connected) } else {
                    event = state.observe(source, connected: connected, focused: focused).rawValue
                }
                XCTAssertEqual(event, step["event"] as? String, "\(script["name"]!): \(step)")
            }
        }
    }

    /// Time formatting in a 12-hour and a 24-hour region, for each choice (Android's DateFormat.getBestDateTimePattern
    /// is Android-only, so these are the iPhone's own expectations of the same ICU skeletons).
    func testClockForEachChoiceAndRegion() {
        let zone = TimeZone(identifier: "UTC")!
        let wall: Int64 = 1_764_687_900_000 // 2025-12-02 15:05 UTC
        let us = Locale(identifier: "en_US"), gb = Locale(identifier: "en_GB")
        func clean(_ s: String) -> String { s.replacingOccurrences(of: "\u{202F}", with: " ") }
        for (choice, phone24, expectUS, expectGB) in [("system", false, "3:05 PM", "3:05 pm"), ("system", true, "15:05", "15:05"),
                                                      ("12h", true, "3:05 PM", "3:05 pm"), ("24h", false, "15:05", "15:05")] {
            let use24 = DisplayTime.is24Hour(choice, phone24Hour: phone24)
            XCTAssertEqual(clean(DisplayTime.clock(wallMs: wall, use24Hour: use24, zone: zone, locale: us)), expectUS, choice)
            // Linux's Foundation carries older CLDR day periods for English regions outside the US: en_GB and en_AU
            // print "PM" where Apple's ICU (and Android's) print "pm" from the same "h:mm a" pattern. DisplayTime asks
            // the platform for the locale's day-period words, as Android asks ICU, so only these region cases are
            // skipped on Linux; the 24-hour ones match everywhere.
            #if os(Linux)
            if !use24 { continue }
            #endif
            XCTAssertEqual(clean(DisplayTime.clock(wallMs: wall, use24Hour: use24, zone: zone, locale: gb)), expectGB, choice)
        }
        XCTAssertFalse(DisplayTime.phone24Hour(us))
        XCTAssertTrue(DisplayTime.phone24Hour(Locale(identifier: "de_DE")))
        XCTAssertEqual(DisplayTime.clock(wallMs: 0, use24Hour: true, locale: us), "")
        // A damaged time (beyond year 9999, or Int64's end) reads as unknown, never a trap.
        XCTAssertEqual(DisplayTime.clock(wallMs: Int64.max, use24Hour: true, locale: us), "")
        XCTAssertEqual(DisplayTime.recent(wallMs: Int64.max, nowMs: wall, use24Hour: true, locale: us), "")
        XCTAssertEqual(DisplayTime.dateTime(wallMs: DisplayTime.maxWallMs + 1, use24Hour: true, locale: us), "")
        XCTAssertNil(DisplayTime.wallMs(Date(timeIntervalSince1970: Double(Int64.max))))
        XCTAssertNil(DisplayTime.wallMs(Date(timeIntervalSince1970: .infinity)))
        XCTAssertEqual(DisplayTime.wallMs(Date(timeIntervalSince1970: 1.5)), 1500)
        // DisplayTime.recent: the same day is the clock alone; another day has the English "01 DEC · " first.
        XCTAssertEqual(clean(DisplayTime.recent(wallMs: wall, nowMs: wall + 3_600_000, use24Hour: false, zone: zone, locale: us)), "3:05 PM")
        XCTAssertEqual(DisplayTime.recent(wallMs: wall - 86_400_000, nowMs: wall, use24Hour: true, zone: zone, locale: us), "01 DEC · 15:05")
        XCTAssertEqual(clean(DisplayTime.dateTime(wallMs: wall, use24Hour: false, zone: zone, locale: us)), "Dec 2, 2025 · 3:05 PM")
    }

    func testShownLanguage() {
        // Only finished languages are shown; a stored unfinished one (an Android restore) shows English and keeps its value.
        XCTAssertEqual(AppLanguages.shown(choice: "de"), "de")
        XCTAssertEqual(AppLanguages.shown(choice: "xx"), "en", "a tag Volt doesn't know (a newer Android's) shows English")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["de-DE", "en-US"]), "de")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["xx"]), "en")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["zh-Hans-CN", "fr-CA", "en-US"]), "fr", "the first language Volt has")
        // Android's resources: values-pt-rBR for Brazil, values-pt (pt-PT) for every other Portuguese.
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["pt-BR"]), "pt-BR")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["pt-PT"]), "pt-PT")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["pt-AO"]), "pt-PT")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["es-MX"]), "es")
        XCTAssertEqual(AppLanguages.shown(choice: "", preferred: ["en-GB", "de-DE"]), "en")
        XCTAssertEqual(AppLanguages.systemName(Locale(identifier: "de_DE")), "Deutsch")
        XCTAssertEqual(AppLanguages.systemName(Locale(identifier: "en_US")), "English")
    }
}
