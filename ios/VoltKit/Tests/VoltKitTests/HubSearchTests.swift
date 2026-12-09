// Hub search's pure core, ported from Volt's tests/l10n/HubSearchTest.java (normalization, matching, ranking, groups,
// sources, gates, the review notes, rows findable by their titles, layout rules, the light zones in Spanish, shown names
// in another language), and the folding cases of DashboardFollowupsTest.folds / turkishPin and ControlsTextTest
// (SearchFold and NaveeModels.displayFold: Turkish dotted and dotless i, German ß, accents, other scripts' marks).
// Java's checks that read Android's own sources (MainActivity, MoreScreen, the tabletop pane) have no iPhone counterpart.
import XCTest
@testable import VoltKit

final class HubSearchTests: XCTestCase {
    struct G: HubSearch.Gates {
        var rowOn: (String) -> Bool = { _ in true }
        var labOn: (String) -> Bool = { _ in false }
        var pageOn: (String) -> Bool = { _ in true }
        var wordsFor: (String) -> [String?]? = { _ in nil }
        var named = true
        func row(_ id: String) -> Bool { rowOn(id) }
        func lab(_ key: String) -> Bool { labOn(key) }
        func page(_ page: String) -> Bool { pageOn(page) }
        func words(_ id: String) -> [String?]? { wordsFor(id) }
        func settingTitle(_ tag: String) -> String? { named ? HubSearch.screenSettingTitleKey(tag).map { TextCatalog.string($0) } : nil }
        func pageRowTitles(_ page: String) -> [String]? {
            guard named else { return nil }
            let titles = HubSearch.pageRowTitleKeys(page).map { TextCatalog.string($0) }
            return titles.isEmpty ? nil : titles
        }
    }
    let all = G()
    let none = G(rowOn: { _ in false }, pageOn: { _ in false }, named: false)
    let lab = G(rowOn: { _ in false }, labOn: { _ in true })

    private func entry(_ kind: HubSearch.Kind, _ english: String, _ shown: String) -> HubSearch.Entry {
        HubSearch.Entry(kind: kind, page: HubPages.battery, english: english, shown: shown, anchor: nil, target: .page)
    }
    private func everything(_ g: HubSearch.Gates? = nil) -> [HubSearch.Entry] {
        let g = g ?? all
        return HubSearch.pages(g) + HubSearch.controls(g, experimental: { "Experimental" }) + HubSearch.rows(g) + HubSearch.settings(g)
    }
    private func pages(_ found: [HubSearch.Entry]) -> Set<String> { Set(found.map(\.page)) }
    private func firstPage(_ index: [HubSearch.Entry], _ query: String) -> String { HubSearch.search(index, query).first?.page ?? "?" }

    /// Faster live readings (Lab, #996/#997): Experimental controls' own words name it, and the page lists its row title
    /// (HubSearchTables.pageOwnWords, HubText.pageRowTitles), so a search finds the page by the switch's name.
    func testFasterLiveReadingsFindsExperimentalControls() {
        let found = HubSearch.search(everything(), "faster live readings")
        XCTAssertTrue(pages(found).contains(HubPages.serviceExperimental), "\(pages(found))")
        XCTAssertEqual(firstPage(everything(), TextCatalog.string("more_lab_faster_readings")), HubPages.serviceExperimental)
    }

    func testNormalize() {
        XCTAssertEqual(HubSearch.normalize("Top speed_max-SPEED"), "topspeedmaxspeed")
        XCTAssertEqual(HubSearch.normalize(nil), "")
        XCTAssertEqual(HubSearch.normalize("  "), "")
        XCTAssertEqual(HubSearch.normalize("İ"), "İ".lowercased(), "root locale lower case")
    }

    func testMatching() {
        let charger = entry(.setting, "Charger for estimates charger auto stock", "Charger for estimates")
        XCTAssertTrue(HubSearch.matches(charger, "charger"))
        XCTAssertTrue(HubSearch.matches(charger, "Auto Stock"), "spaces and case don't matter")
        XCTAssertTrue(HubSearch.matches(charger, "for-est"), "inside words, across a space")
        XCTAssertFalse(HubSearch.matches(charger, "brake"))
        XCTAssertFalse(HubSearch.matches(charger, "   "), "a blank query matches nothing")
        XCTAssertTrue(HubSearch.search([charger], "").isEmpty)
        XCTAssertTrue(HubSearch.search(nil, "charger").isEmpty)
    }

    func testRanking() {
        let english = entry(.setting, "alarm battery", "Charge alert")
        XCTAssertEqual(HubSearch.rank(entry(.setting, "x", "Alarm sound"), "alarm"), 0, "the name starts with it")
        XCTAssertEqual(HubSearch.rank(entry(.setting, "x", "Low alarm"), "alarm"), 1, "a word starts with it")
        XCTAssertEqual(HubSearch.rank(entry(.setting, "x", "Scheduledalarm"), "alarm"), 2, "the name holds it")
        XCTAssertEqual(HubSearch.rank(english, "alarm"), 3, "only the English words hold it")
        let index = [entry(.setting, "nothing", "Headlight"), english, entry(.setting, "scheduledalarm", "Scheduledalarm"),
                     entry(.setting, "low alarm", "Low alarm"), entry(.setting, "alarm sound", "Alarm sound")]
        XCTAssertEqual(HubSearch.search(index, "Alarm").map(\.shown), ["Alarm sound", "Low alarm", "Scheduledalarm", "Charge alert"])
        let same = HubSearch.search([entry(.setting, "b one", "B one"), entry(.setting, "a one", "A one")], "one")
        XCTAssertEqual(same.map(\.shown), ["B one", "A one"], "ties keep the index's order")
    }

    func testGrouping() {
        let index = [entry(.ride, "battery ride", "Battery ride"), entry(.reading, "battery level", "Battery level"),
                     entry(.setting, "battery alert", "Battery alert"), entry(.page, "battery page", "Battery page")]
        XCTAssertEqual(HubSearch.search(index, "battery").map(\.kind), [.page, .setting, .reading, .ride])
        XCTAssertEqual(HubSearch.Kind.allCases, [.page, .setting, .reading, .ride])
        var many = (0..<(HubSearch.max + 20)).map { entry(.ride, "ride \($0)", "Ride \($0)") }
        many.append(entry(.page, "ride page", "Ride page"))
        let capped = HubSearch.search(many, "ride")
        XCTAssertEqual(capped.count, HubSearch.max)
        XCTAssertEqual(capped.first?.kind, .page, "a page beats rides even when it was indexed last")
    }

    /// Every source's entry opens a known page that isn't Home or search, with a name and English words.
    func testSources() {
        let pageEntries = HubSearch.pages(all)
        for e in everything() {
            XCTAssertTrue(HubPages.known(e.page), e.page)
            XCTAssertEqual(e.page, HubPages.canonical(e.page))
            XCTAssertTrue(e.page != HubPages.home && e.page != HubPages.search, e.id)
            XCTAssertFalse(e.shown?.isEmpty ?? true, e.id)
            XCTAssertFalse(e.english.isEmpty, e.id)
        }
        for e in pageEntries { XCTAssertTrue(e.kind == .page && e.anchor == nil) }
        XCTAssertEqual(Set(pageEntries.map(\.page)), Set(HubPages.all.filter { $0 != HubPages.home && $0 != HubPages.search }))
        XCTAssertEqual(HubSearch.rows(all).count, HubSearchTables.rows.count, "every hand-built row")
        for row in HubSearchTables.rows {
            XCTAssertNotNil(HubSearchTables.rowPage(row), row)
            XCTAssertNotNil(HubSearchTables.rowWords(row), row)
            XCTAssertEqual(HubSearchTables.rowAnchor(row) == nil, ControlsPages.retired.contains(row), row)
            if let page = ControlsPages.pageOf(row) { XCTAssertEqual(page, HubSearchTables.rowPage(row), row) }
        }
        XCTAssertEqual(HubSearchTables.rowPage(HubSearchTables.rowMaintenance), HubPages.serviceMaintenance)
        XCTAssertEqual(HubSearchTables.rowPage(HubSearchTables.rowTopSpeed), HubPages.controls)
        XCTAssertEqual(HubSearchTables.rowPage(HubSearchTables.rowChargeDoneBy), ControlsPages.pageOf("timed_charging"))
        XCTAssertEqual(HubSearch.settings(all).count, HubSearchTables.settings.count + HubSearchTables.screenNamedSettings.count)
        XCTAssertEqual(HubSearch.settings(none).count, HubSearchTables.settings.count, "a row the gates don't name is not listed")
        for tag in HubSearchTables.settings + HubSearchTables.screenNamedSettings {
            XCTAssertNotNil(HubSearchTables.settingPage(tag), tag)
            XCTAssertNotNil(HubSearchTables.settingWords(tag), tag)
            if tag.hasPrefix("preference_riding_") && tag != HubSearchTables.settingRidingAutoRecord {
                XCTAssertEqual(HubSearchTables.settingPage(tag), HubPages.rideRiding, tag)
            }
        }
        XCTAssertEqual(HubSearchTables.settingPage(HubSearchTables.settingRidingAutoRecord), HubPages.rideRecording)
        XCTAssertEqual(HubSearchTables.settingPage(HubSearchTables.settingReportIssue), HubPages.serviceReports)
        XCTAssertNil(HubSearchTables.settingPage("not-a-row")); XCTAssertNil(HubSearchTables.rowWords("not-a-row"))
        for e in HubSearch.controls(all, experimental: { "Experimental" }) {
            XCTAssertEqual(e.kind, .setting)
            guard let anchor = e.anchor else { XCTAssertEqual(e.page, HubPages.security); continue }
            if let page = ControlsPages.pageOf(anchor) { XCTAssertEqual(page, e.page, anchor) }
        }
        let reading = HubSearch.reading("battery_percent", english: "Battery level", shown: "Battery level", value: { "80 %" }, live: { false })
        XCTAssertTrue(reading.page == HubPages.data && reading.target == .reading && reading.english.contains("batterypercent"))
        XCTAssertEqual(reading.live?(), false)
        XCTAssertNil(HubSearch.rows(all)[0].live)
        let ride = HubSearch.ride("r1", english: "Commute Mar 3", shown: "Commute", value: { "Mar 3" })
        XCTAssertTrue(ride.page == HubPages.rideRides && ride.target == .ride && ride.anchor == "r1")
        XCTAssertEqual(firstPage(HubSearch.rows(all), "deadline"), HubPages.battery, "deadline finds Done by")
        XCTAssertEqual(firstPage(HubSearch.rows(all), "km/h"), HubPages.controls, "km/h finds the top speed card")
        XCTAssertEqual(firstPage(HubSearch.settings(all), "backup"), HubPages.settings)
        XCTAssertEqual(firstPage(HubSearch.pages(all), "live stats"), HubPages.data)
    }

    func testGates() {
        XCTAssertTrue(HubSearch.rows(none).isEmpty)
        let lockOnly = HubSearch.controls(none, experimental: { "Experimental" })
        XCTAssertEqual(lockOnly.count, 1, "only the lock bar, always")
        XCTAssertEqual(lockOnly.first?.page, HubPages.security)
        let shownPages = pages(HubSearch.pages(none))
        XCTAssertFalse(shownPages.contains(HubPages.lightsLine) || shownPages.contains(HubPages.lightsStar))
        XCTAssertTrue(shownPages.contains(HubPages.lights), "subjects stay")
        for e in HubSearch.controls(lab, experimental: { "Experimental" }) where e.anchor != nil {
            XCTAssertEqual(e.value?(), "Experimental", e.anchor!)
            if let page = ControlsPages.pageOf(e.anchor!) {
                XCTAssertTrue(e.target == .page && e.page == page, e.anchor!)
            } else {
                XCTAssertTrue(e.target == .inspect && e.page == HubPages.serviceExperimental, e.anchor!)
            }
        }
        for e in HubSearch.controls(all, experimental: { "Experimental" }) { XCTAssertNil(e.value, e.id) }
    }

    func testReviewNotes() {
        let pageEntries = HubSearch.pages(all)
        let star = pages(HubSearch.search(pageEntries, "star"))
        XCTAssertTrue(star.contains(HubPages.lightsStar) && !star.contains(HubPages.lightsLine), "\"star\" lists Star lights only")
        XCTAssertEqual(firstPage(pageEntries, "line lights"), HubPages.lightsLine)
        XCTAssertEqual(firstPage(pageEntries, "star lights"), HubPages.lightsStar)
        let zones = pages(HubSearch.search(pageEntries, "zones"))
        XCTAssertTrue(zones.contains(HubPages.lightsLine) && zones.contains(HubPages.lightsStar))
        for e in pageEntries where HubSearch.sharedPageWords(e.page) { XCTAssertTrue(e.words.isEmpty, "in English no shared words: " + e.page) }
        for word in ["export", "recordings", "email"] {
            XCTAssertTrue(pages(HubSearch.search(pageEntries, word)).contains(HubPages.batteryHistory), word)
        }
        let history = pageEntries.first { $0.page == HubPages.batteryHistory }
        XCTAssertNotNil(history?.words.first ?? nil, "its words in the current language match too")
        let noAssists = G(pageOn: { $0 != HubPages.controlsAssists && $0 != HubPages.controls })
        let listed = pages(HubSearch.pages(noAssists))
        XCTAssertFalse(listed.contains(HubPages.controlsAssists), "a sub-page with nothing to show is left out")
        XCTAssertTrue(listed.contains(HubPages.controls), "a subject is never left out")
        let labs = HubSearch.controls(lab, experimental: { "Experimental" })
        let acceleration = HubSearch.search(labs, "acceleration").first { $0.anchor == "acceleration" }
        XCTAssertEqual(acceleration?.page, HubPages.controls)
        XCTAssertEqual(acceleration?.target, .page)
    }

    /// The council's early review of #393: words one by one, accents, one result per thing, captions, saved readings.
    func testEarlyReview() {
        let index = everything()
        let max = entry(.setting, "maximum speed sport", "Maximum speed · Sport")
        XCTAssertTrue(HubSearch.matches(max, "max speed") && HubSearch.matches(max, "speed max"))
        XCTAssertFalse(HubSearch.matches(max, "max brake"))
        XCTAssertTrue(HubSearch.matches(entry(.page, "cafe racer", "Cafe racer"), "café"), "a query's accents fold for the English words")
        XCTAssertEqual(HubSearch.unaccented("batería"), "bateria"); XCTAssertEqual(HubSearch.unaccented(nil), "")
        // Marks go only from Latin, Greek and Cyrillic letters: Japanese keeps its dakuten, Hindi its vowel signs.
        XCTAssertEqual(HubSearch.unaccented("がっこう Café"), "がっこう Cafe")
        XCTAssertEqual(HubSearch.unaccented("सवारी"), "सवारी")
        XCTAssertEqual(HubSearch.unaccented("Ελλάδα й"), "Ελλαδα и")
        let ride = HubSearch.ride("r1", english: "がっこう", shown: "がっこう", value: { nil })
        XCTAssertFalse(HubSearch.matches(ride, "かっこう"), "a ride named が isn't found by か")
        XCTAssertTrue(HubSearch.matches(ride, "がっこう"))
        XCTAssertLessThanOrEqual(HubSearch.search(index, "pin").filter { $0.shown == "PIN & proximity unlock" }.count, 1)
        let units = HubSearch.search(index, "units")
        let named = units.filter { $0.shown == "Units" }
        XCTAssertEqual(named.count, 1, "Units is listed once")
        XCTAssertTrue(named.first?.kind == .page && named.first?.page == HubPages.settingsUnits, "as its page")
        XCTAssertEqual(HubSearch.captionPages(entry(.setting, "x", "Low battery mode")), [HubPages.battery])
        let modes = HubSearch.Entry(kind: .setting, page: HubPages.batteryModes, english: "x", shown: "Low battery mode", anchor: nil, target: .page)
        XCTAssertEqual(HubSearch.captionPages(modes), [HubPages.battery, HubPages.batteryModes])
        let modesPage = HubSearch.Entry(kind: .page, page: HubPages.batteryModes, english: "x", shown: "Battery modes", anchor: nil, target: .page)
        XCTAssertEqual(HubSearch.captionPages(modesPage), [HubPages.battery])
        XCTAssertEqual(HubSearch.captionPages(HubSearch.Entry(kind: .page, page: HubPages.battery, english: "x", shown: "B", anchor: nil, target: .page)), [])
        XCTAssertEqual(HubSearch.captionPages(HubSearch.reading("speed_kmh", english: "Speed", shown: "Speed", value: { "0" }, live: { true })), [HubPages.data])
        XCTAssertEqual(HubSearch.captionPages(HubSearch.ride("r1", english: "C", shown: "C", value: { nil })), [HubPages.ride, HubPages.rideRides])
        let saved = HubSearch.reading("battery_percent", english: "Battery level", shown: "Battery level", value: { "80 %" }, live: { false },
                                      note: { "Last seen 2 h ago" })
        XCTAssertEqual(saved.note?(), "Last seen 2 h ago")
    }

    /// Service › Maintenance by its English words, among the first results for "maintenance".
    func testMaintenanceFindable() {
        let index = everything()
        for word in ["maintenance", "Maintenance", "service", "tyre", "tire", "reminder", "reminders"] {
            XCTAssertTrue(HubSearch.search(index, word).contains { $0.page == HubPages.serviceMaintenance }, word)
        }
        XCTAssertTrue(HubSearch.search(index, "maintenance").prefix(3).contains { $0.page == HubPages.serviceMaintenance })
    }

    /// About's Privacy policy row (iPhone only) is found by its title and by "privacy", and opens About & permissions.
    func testPrivacyPolicyRowIsFound() {
        let index = everything()
        for query in ["Privacy policy", "privacy"] {
            XCTAssertTrue(HubSearch.search(index, query).contains { $0.page == HubPages.settingsAbout }, query)
        }
        XCTAssertTrue(HubSearch.pageRowTitleKeys(HubPages.settingsAbout).contains("ios_about_privacy_policy"))
    }

    /// Every settings row the maintainers walked is found by the title written on it (#393 emulator check).
    func testSettingsRowsFindable() {
        let index = everything()
        let walked = [
            "Open riding mode", "Ride backups", "Compare two rides", "Keep screen awake", "End rides automatically",
            "Start recording in the background", "Background recording", "Map settings", "Auto-save rides", "Folder",
            "GPS route", "Barometer elevation", "Motion sensors", "Record this charge", "Export charge recordings",
            "Clear this scooter's charge recordings", "Email to Volt", "Live Update status", "PIN unlock",
            "Set or change PIN", "Pair this phone with scooter", "Unlock without phone", "Diagnostics & connection activity",
            "Controls to try", "Command evidence", "Clear try results", "Favorites", "Save readings history",
            "Clear this scooter's history", "Clear all readings history", "Haptic feedback", "Show charging automatically",
            "Show the last ride after riding", "Stay connected in background", "Nearby devices", "Location", "Notifications",
            "Online map", "Privacy policy", "Connection activity", "Licenses & attribution", "Connect selected scooter", "Compatibility checker",
            "Simulate scooter as connected", "Simulated model", "Appearance", "Screen rotation",
        ]
        let missing = walked.filter { title in !HubSearch.search(index, title).contains { $0.kind == .page || $0.kind == .setting } }
        XCTAssertEqual(missing, [], "rows not found by their titles")
        // Each page's English row titles are its row-name keys' English, one for one (HubSearchRowsTest.oneForOne).
        for page in HubPages.all {
            let titles = HubSearchTables.pageRows(page), keys = HubSearch.pageRowTitleKeys(page)
            XCTAssertGreaterThanOrEqual(keys.count, titles.count, page)
            for (title, key) in zip(titles, keys) { XCTAssertEqual(TextCatalog.render(key, language: "en"), title, page) }
        }
    }

    func testLayoutRules() {
        let live = HubSearch.reading("speed_kmh", english: "Speed", shown: "Speed", value: { "0" }, live: { true })
        let saved = HubSearch.reading("battery_percent", english: "Battery", shown: "Battery", value: { "80 %" }, live: { false })
        let page = HubSearch.pages(all)[0]
        XCTAssertTrue(HubSearch.readingsAllSaved([page, saved]))
        XCTAssertFalse(HubSearch.readingsAllSaved([saved, live]))
        XCTAssertFalse(HubSearch.readingsAllSaved([page]))
        XCTAssertFalse(HubSearch.readingsAllSaved([HubSearch.reading("x", english: "X", shown: "X", value: { "1" }, live: nil)]))
        // A row's content: the window less the page's gutters (18, or 24 wide), the card's 14 pt padding and the value's
        // 10 pt gap; with a chevron, 23 pt less. Spelled out (Linux's type checker gives up on the sums).
        let phone: Float = 270, phoneChevron: Float = 247, wide: Float = 639, phone412: Float = 315
        for scale: Float in [1, 1.4] {
            let serial: Float = 266 * scale, voltage: Float = 52 * scale, rideValue: Float = 118 * scale
            XCTAssertTrue(HubSearch.valueBelow(serial, phone) && HubSearch.valueBelow(serial, wide))
            XCTAssertFalse(HubSearch.valueBelow(voltage, phone) || HubSearch.valueBelow(voltage, wide))
            XCTAssertTrue(HubSearch.valueBelow(rideValue, phoneChevron))
            XCTAssertEqual(HubSearch.valueBelow(rideValue, phone412), scale > 1)
            XCTAssertFalse(HubSearch.valueBelow(rideValue, wide - 23))
            for content in [phone, phoneChevron, phone412, wide] {
                for value in [voltage, rideValue, serial] where !HubSearch.valueBelow(value, content) {
                    XCTAssertGreaterThanOrEqual(content - value, content * 0.6)
                }
            }
        }
        XCTAssertFalse(HubSearch.valueBelow(500, 0))
        let nb = "\u{a0}"
        XCTAssertEqual(HubSearch.captionText(["Battery & charging", "Battery modes"]) { _ in true },
                       "Battery" + nb + "&" + nb + "charging" + nb + "› Battery" + nb + "modes")
        XCTAssertEqual(HubSearch.captionText(["Battery & charging"]) { _ in true }, "Battery & charging")
        XCTAssertNil(HubSearch.captionText([]) { _ in true }); XCTAssertNil(HubSearch.captionText(["", nil]) { _ in true })
        var asked: [String] = []
        let long = HubSearch.captionText(["Batteria e ricarica", "Cronologia ricariche e registrazioni"]) { asked.append($0); return !$0.hasPrefix("Cronologia") }
        XCTAssertEqual(long, "Batteria" + nb + "e" + nb + "ricarica" + nb + "› Cronologia ricariche e registrazioni")
        XCTAssertTrue(asked.contains("Batteria e ricarica ›") && asked.contains("Cronologia ricariche e registrazioni ›"))
        XCTAssertTrue(HubSearch.valueStrong(.reading) && !HubSearch.valueStrong(.ride))
        XCTAssertTrue(HubSearch.countShown(0) && !HubSearch.countShown(1) && !HubSearch.countShown(29))
        XCTAssertTrue(HubSearch.headerHidden(hasCancel: false, fieldFocused: true, query: ""))
        XCTAssertTrue(HubSearch.headerHidden(hasCancel: false, fieldFocused: false, query: "batt"))
        XCTAssertFalse(HubSearch.headerHidden(hasCancel: false, fieldFocused: false, query: "   "))
        XCTAssertTrue(HubSearch.headerHidden(hasCancel: true, fieldFocused: false, query: ""))
        // The field's room for text: 344 or 725 less the gutters, 70 for Cancel and 46 for padding and the magnifier.
        let hint: Float = 232, phoneField: Float = 192, wideField: Float = 561
        XCTAssertTrue(HubSearch.longHintFits(hint, wideField) && HubSearch.longHintFits(hint * 1.4, wideField))
        XCTAssertFalse(HubSearch.longHintFits(hint * 1.4, phoneField))
        XCTAssertFalse(HubSearch.longHintFits(hint, 110), "part 13's 262 pt pane")
        XCTAssertTrue(HubSearch.longHintFits(hint, 0))
    }

    /// The light pages carry the zones words in Spanish as the catalog ships them; a family's name reaches only its page.
    func testZonesInSpanish() {
        TextCatalog.withLanguage("es") {
            let pageEntries = HubSearch.pages(all)
            let found = pages(HubSearch.search(pageEntries, "zonas"))
            XCTAssertEqual(found, [HubPages.lightsLine, HubPages.lightsStar], "\"zonas\" finds both light pages and no other")
            XCTAssertTrue(pages(HubSearch.search(pageEntries, "zones")).isSuperset(of: [HubPages.lightsLine, HubPages.lightsStar]))
            let star = pages(HubSearch.search(pageEntries, "estrella"))
            XCTAssertTrue(star.contains(HubPages.lightsStar) && !star.contains(HubPages.lightsLine), "\(star)")
            let line = pages(HubSearch.search(pageEntries, "línea"))
            XCTAssertTrue(line.contains(HubPages.lightsLine) && !line.contains(HubPages.lightsStar), "\(line)")
            XCTAssertTrue(pages(HubSearch.search(pageEntries, "luces")).isSuperset(of: [HubPages.lightsLine, HubPages.lightsStar]))
            XCTAssertTrue(HubSearch.otherFamilyOnly(HubPages.lightsLine, "Estrella") && !HubSearch.otherFamilyOnly(HubPages.lightsStar, "Estrella"))
        }
    }

    /// In another language the shown name and its words match too, folded; ranking reads the shown name.
    func testShownInAnotherLanguage() {
        TextCatalog.withLanguage("de") {
            XCTAssertFalse(SearchFold.legacy)
            let charger = entry(.setting, "charger for estimates", "Ladegerät für Schätzungen")
            XCTAssertTrue(HubSearch.matches(charger, "ladegerät"))
            XCTAssertTrue(HubSearch.matches(charger, "Schatz"), "accents fold")
            XCTAssertTrue(HubSearch.matches(charger, "charger"), "the English words still match")
            XCTAssertEqual(HubSearch.rank(charger, "schätz"), 1)
            XCTAssertTrue(HubSearch.matches(entry(.page, "battery", "Batería y carga"), "bateria carga"))
            let translated = HubSearch.reading("speed_kmh", english: "Speed Ride", shown: "Velocidade", words: ["Velocidade", "Condução"],
                                               value: { "0" }, live: { true })
            XCTAssertTrue(HubSearch.matches(translated, "conducao"))
            XCTAssertFalse(HubSearch.search(HubSearch.rows(all), "ladegerät").isEmpty, "rows match by the names they show")
            let words = G(wordsFor: { ["Schnellladegerät " + $0] })
            let found = HubSearch.search(HubSearch.rows(words), "schnellladegerät " + HubSearchTables.rowCharger)
            XCTAssertEqual(found.first?.page, HubSearchTables.rowPage(HubSearchTables.rowCharger))
            XCTAssertTrue(HubSearch.search(HubSearch.rows(all), "schnellladegerätx").isEmpty)
            XCTAssertFalse(HubSearch.search(HubSearch.controls(words, experimental: { nil }), "schnellladegerät").isEmpty)
            let described = HubSearch.Entry(kind: .setting, page: HubPages.battery, english: "charger", shown: "Ladegerät",
                                            words: ["Zeit bis voll"], anchor: nil, target: .page)
            XCTAssertTrue(HubSearch.matches(described, "bis voll"))
            XCTAssertEqual(HubSearch.rank(described, "bis voll"), 3)
        }
        // In English a shown name adds nothing: only the English words find.
        XCTAssertFalse(HubSearch.matches(entry(.setting, "charger", "Ladegerät"), "ladegerät"))
    }

    // MARK: Folding (SearchFold, displayFold)

    func testSearchFold() {
        let fr = Locale(identifier: "fr_FR"), de = Locale(identifier: "de_DE"), tr = Locale(identifier: "tr")
        XCTAssertFalse(SearchFold.holds("Café", "cafe"), "English folding keeps the accent")
        XCTAssertEqual(SearchFold.fold("CAFÉ", locale: fr, legacy: false), "cafe")
        XCTAssertEqual(SearchFold.fold("Éa", locale: fr, legacy: false), "ea")
        XCTAssertEqual(SearchFold.fold("ÜBER", locale: de, legacy: false), "uber")
        // Turkish: dotless I lower-cases to ı, dotted İ to i.
        XCTAssertEqual(SearchFold.fold("I", locale: tr, legacy: false), "ı")
        XCTAssertEqual(SearchFold.fold("İ", locale: tr, legacy: false), "i")
        XCTAssertEqual(SearchFold.fold("CAFÉ", locale: SearchFold.root, legacy: true), "café")
        XCTAssertTrue(SearchFold.fold("Bremse Fahren", locale: de, legacy: false).contains(SearchFold.fold("SE FA", locale: de, legacy: false)))
        // German ß stays ß (lower case, not expanded), and the capital ẞ lower-cases to it.
        XCTAssertEqual(SearchFold.fold("Straße", locale: de, legacy: false), "straße")
        XCTAssertEqual(SearchFold.fold("STRAẞE", locale: de, legacy: false), "straße")
        XCTAssertTrue(SearchFold.holds("Fußbremse", SearchFold.fold("FUẞ", locale: de, legacy: false), locale: de, legacy: false))
        XCTAssertTrue(SearchFold.legacy, "English is the legacy path")
        // An English name keeps its root reading in Turkish: "pin" finds PIN, though Turkish lower-cases it to "pın".
        for name in ["Handlebar PIN", "PIN & proximity"] {
            let typed = name.hasPrefix("PIN") ? "pin" : "handlebar pin"
            XCTAssertTrue(SearchFold.holds(name, SearchFold.fold(typed, locale: tr, legacy: false), locale: tr, legacy: false), name)
            XCTAssertTrue(SearchFold.holds(name, SearchFold.fold(typed.uppercased(), locale: tr, legacy: false), locale: tr, legacy: false), name)
        }
        XCTAssertFalse(SearchFold.holds("Handlebar PIN", SearchFold.fold("proximity", locale: tr, legacy: false), locale: tr, legacy: false))
        XCTAssertFalse(SearchFold.holds("Café", "cafe", locale: SearchFold.root, legacy: true))
        XCTAssertTrue(SearchFold.holds("Handlebar PIN", "bar pin", locale: SearchFold.root, legacy: true))
        XCTAssertFalse(SearchFold.holdsShown("Lock", group: "Security", "lock"), "in English a shown name adds nothing")
    }

    func testDisplayFold() {
        XCTAssertEqual(SearchFold.displayFold("Kids"), ScooterModels.fold("Kids"))
        XCTAssertEqual(SearchFold.displayFold("Niños"), "ninos")
        XCTAssertEqual(SearchFold.displayFold("Ελληνικά Ёжик Tiếng"), ScooterModels.fold("ελληνικα ежик tieng"), "Greek, Cyrillic, Vietnamese")
        let distinct = ["काम", "कम", "किम", "कुम"]
        for i in distinct.indices { for j in distinct.indices where j > i {
            XCTAssertNotEqual(SearchFold.displayFold(distinct[i]), SearchFold.displayFold(distinct[j]), "Devanagari vowel signs stay")
        } }
        XCTAssertEqual(SearchFold.displayFold("सस्ता"), "सस्ता", "the virama stays")
        XCTAssertEqual(SearchFold.displayFold("ที่"), "ที่", "Thai marks stay")
        XCTAssertEqual(SearchFold.displayFold("が"), "が", "the dakuten stays, recomposed")
        XCTAssertNotEqual(SearchFold.displayFold("が"), SearchFold.displayFold("か"))
        XCTAssertEqual(SearchFold.displayFold("Straße"), "straße", "ß is a letter, not an accent")
        TextCatalog.withLanguage("tr") {
            // In Turkish, "İçin" and "için" fold the same; a capital I is ı.
            XCTAssertEqual(SearchFold.displayFold("Çocuklar İçin"), SearchFold.displayFold("çocuklar için"))
            XCTAssertTrue(SearchFold.displayFold("İÇİN") == SearchFold.displayFold("için"))
            XCTAssertTrue(SearchFold.folded("cocuk", ["Çocuklar İçin"]), "an unaccented query finds it")
            XCTAssertTrue(SearchFold.matchesShown("için", ["Çocuklar İçin"]))
            XCTAssertEqual(SearchFold.displayFold("I"), "ı")
        }
        XCTAssertFalse(SearchFold.matchesShown("kids", ["Kids"]), "English matches by its own words only")
        XCTAssertFalse(SearchFold.folded("  ", ["x"]), "an empty query matches nothing")
    }
}
