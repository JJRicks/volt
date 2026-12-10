// P54 H1 (parity census Dec 10: A N1, N2, N4, N5; the battery tile's mid-word break; #1058 r1 and #1062 r1 P3s): Widgets
// Home's editor glyphs, its plain-heading name, the overview's photo rule, the edit P3s, tooltips' hints and the dock's
// Service dot, as rules and source checks.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

@MainActor
final class HomeWidgetsPolishTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/" + path).standardized, encoding: .utf8)
    }

    // MARK: A N1, N4 the editor's glyphs

    /// DashboardScreen.drawGlyph's undo (a hooked arrow), redo (the same mirrored) and grid (four rounded squares).
    func testTheEditGlyphsAreAndroids() {
        for key in ["undo", "redo", "grid"] { XCTAssertTrue(VoltLineIcon.draws(key), key) }
        let undo = VoltLineIcon.paths("undo").strokes.boundingRect
        let redo = VoltLineIcon.paths("redo").strokes.boundingRect
        XCTAssertEqual(undo.minX, 4, accuracy: 0.001)
        XCTAssertEqual(undo.minY, 4, accuracy: 0.001)
        XCTAssertEqual(undo.maxY, 20, accuracy: 0.001)
        XCTAssertEqual(redo.maxX, 24 - undo.minX, accuracy: 0.001, "redo mirrors undo")
        XCTAssertEqual(redo.minX, 24 - undo.maxX, accuracy: 0.001)
        XCTAssertEqual(VoltLineIcon.paths("grid").strokes.boundingRect, CGRect(x: 3, y: 3, width: 18, height: 18))
        XCTAssertTrue(VoltLineIcon.paths("undo").fills.isEmpty)
        XCTAssertEqual(WidgetsEditLook.historyGlyph, 21)
        XCTAssertEqual(WidgetsEditLook.toolGlyph, 17)
        XCTAssertEqual(WidgetsEditLook.toolWords, VoltTypeSpec(.semibold, 13.5, .subheadline))
    }

    /// The tools row, Undo / Redo and the rename pencil use the line glyphs, not SF Symbols; the tools are outlined.
    func testTheEditorDrawsNoSymbolsInThoseControls() throws {
        let text = try source("Views/Widgets/WidgetsEditViews.swift")
        for symbol in ["arrow.uturn.backward", "arrow.uturn.forward", "square.grid.2x2", "Image(systemName: \"pencil\")"] {
            XCTAssertFalse(text.contains(symbol), symbol)
        }
        XCTAssertTrue(text.contains("VoltLineIcon(key: glyph, size: WidgetsEditLook.toolGlyph).foregroundStyle(VoltPalette.text)"))
        XCTAssertTrue(text.contains(".strokeBorder(VoltPalette.outline, lineWidth: 1))\n        .contentShape(Rectangle())"))
    }

    // MARK: A N2 the name

    /// Widgets Home's name is a plain heading (DashboardScreen.nameLine): no button to My scooters, no "Switch scooter".
    func testTheWidgetsNameIsAPlainHeading() throws {
        let text = try source("Views/VoltDashboard.swift")
        let start = try XCTUnwrap(text.range(of: "private func headerName(fill: Bool)"))
        let body = String(text[start.lowerBound...].prefix(300))
        XCTAssertFalse(body.contains("Button"))
        XCTAssertFalse(text.contains("switchScooterDescription"))
        let name = try source("Views/Home/HomeNameText.swift")
        XCTAssertTrue(name.contains(".accessibilityAddTraits(.isHeader)"))
    }

    // MARK: the battery tile at 320 pt with the largest text

    /// OverviewCard.fit: the photo only where the card less min(150, 42%) and the 10 pt gap leaves 116 pt times the
    /// text size, so "Battery" never breaks inside the word on a narrow card with large text.
    func testTheOverviewPhotoGivesWayToTheWords() {
        XCTAssertTrue(OverviewWidget.photoFits(width: 0, textScale: 3), "not measured yet: as before")
        XCTAssertTrue(OverviewWidget.photoFits(width: 307, textScale: 1))
        XCTAssertTrue(OverviewWidget.photoFits(width: 307, textScale: 1.4))
        XCTAssertFalse(OverviewWidget.photoFits(width: 252, textScale: 3.1), "320 pt at AX5")
        // 400: the photo is 150 (not 168), leaving 240: 116 x 2 fits, 116 x 2.1 doesn't.
        XCTAssertTrue(OverviewWidget.photoFits(width: 400, textScale: 2))
        XCTAssertFalse(OverviewWidget.photoFits(width: 400, textScale: 2.1))
        XCTAssertFalse(OverviewWidget.photoFits(width: 200, textScale: 0.8), "never under the 1x sizes: 200 - 84 - 10 = 106 < 116")
    }

    // MARK: #1058 r1 P3s

    /// The editor's tool sheets stop the jiggle (Grid.canJiggle: the window keeps its focus).
    func testToolSheetsCoverTheGrid() throws {
        let editor = WidgetsEditor(config: DashboardConfig(store: MemoryDashboardStore(), profileId: "h1"), editing: true)
        XCTAssertTrue(editor.covers.isEmpty)
        editor.cover("tools", true)
        editor.cover("rename", true)
        editor.cover("tools", true)
        XCTAssertEqual(editor.covers, ["tools", "rename"])
        editor.cover("tools", false)
        XCTAssertEqual(editor.covers, ["rename"])
        editor.cover("rename", false)
        XCTAssertTrue(editor.covers.isEmpty)
        let grid = try source("Views/Widgets/WidgetsGrid.swift")
        XCTAssertTrue(grid.contains("scenePhase == .active && editor.covers.isEmpty"))
        let tools = try source("Views/Widgets/WidgetsEditViews.swift")
        XCTAssertTrue(tools.contains("editor.cover(\"tools\", up)"))
        let home = try source("Views/VoltDashboard.swift")
        XCTAssertTrue(home.contains("widgets?.cover(\"rename\", up)"))
    }

    /// A touch on the grid (a plain tap on a card too) ends a reveal (Grid.dispatchTouchEvent); one beside it doesn't.
    func testATouchOnTheGridEndsTheReveal() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        scroll.contentSize = CGSize(width: 390, height: 3000)
        let marker = UIView(frame: CGRect(x: 18, y: 300, width: 354, height: 2000))
        scroll.addSubview(marker)
        let edge = WidgetEdgeScroll()
        edge.scroll = scroll
        edge.marker = marker
        let run = WidgetRevealRun()
        var ended = 0
        run.start(frame: CGRect(x: 0, y: 1500, width: 170, height: 118), edge: edge, reduce: false, glow: {}, cancelled: { ended += 1 })
        XCTAssertTrue(run.running)
        XCTAssertNotNil(run.touchWatch)
        XCTAssertTrue(scroll.gestureRecognizers?.contains { $0 === run.touchWatch } == true)
        run.touched(at: CGPoint(x: 10, y: 100))
        XCTAssertEqual(ended, 0, "above the grid (the header): the reveal goes on")
        run.touched(at: CGPoint(x: 100, y: 400))
        XCTAssertEqual(ended, 1, "on a card: it ends")
        XCTAssertFalse(run.running)
        XCTAssertNil(run.touchWatch)
        XCTAssertTrue(WidgetRevealRun.onGrid(CGPoint(x: 1, y: 1), grid: CGRect(x: 0, y: 0, width: 10, height: 10)))
        XCTAssertFalse(WidgetRevealRun.onGrid(CGPoint(x: 11, y: 1), grid: CGRect(x: 0, y: 0, width: 10, height: 10)))
    }

    /// A rotation (a width change) ends a reveal under way (WidgetReveal.valid(): the outer view's size changed).
    func testAWidthChangeEndsTheReveal() throws {
        let grid = try source("Views/Widgets/WidgetsGrid.swift")
        let start = try XCTUnwrap(grid.range(of: ".onChange(of: width) { (old: CGFloat, _: CGFloat) in"))
        let body = String(grid[start.lowerBound...].prefix(400))
        XCTAssertTrue(body.contains("guard old > 0 else { return }"))
        XCTAssertTrue(body.contains("revealRun.cancel()"))
    }

    /// "Defaults restored" is queued for VoiceOver; the dark Undo is at least 4.5:1 on the pill.
    func testTheRestoreNoticeIsHeardAndReadable() {
        let words = WidgetsNoticeLayer.announcement()
        XCTAssertEqual(words.string, TextCatalog.string("dashboard_defaults_restored"))
        XCTAssertEqual(words.attribute(.accessibilitySpeechQueueAnnouncement, at: 0, effectiveRange: nil) as? Bool, true)
        XCTAssertEqual(WidgetsNoticePill.darkUndoHex, 0xED7578, "blend(#E32B2F, white, .35)")
        XCTAssertLessThan(contrastRatio(0xE32B2F, 0x2A2B28), 3.2, "Android's dark Undo")
        XCTAssertGreaterThanOrEqual(contrastRatio(WidgetsNoticePill.darkUndoHex, 0x2A2B28), 4.5)
    }

    // MARK: #1062 r1 P3s

    /// A tooltip is spoken as the hint only where it says more than the button's name.
    func testTooltipsAreHeardWhereTheyAddSomething() throws {
        XCTAssertEqual(TooltipButton<EmptyView>.hint(tooltip: "Connection details", name: nil), "Connection details")
        XCTAssertNil(TooltipButton<EmptyView>.hint(tooltip: "Settings", name: "Settings"))
        // A name that already starts with the tooltip says it (#1078 r1 F01): "Service" isn't heard again after it.
        XCTAssertNil(TooltipButton<EmptyView>.hint(tooltip: "Service", name: "Service, maintenance due"))
        XCTAssertNil(TooltipButton<EmptyView>.hint(tooltip: "Service", name: SubjectRow.spokenName("Service", due: true)))
        XCTAssertEqual(TooltipButton<EmptyView>.hint(tooltip: "Service", name: "Maintenance"), "Service")
        XCTAssertNil(TooltipButton<EmptyView>.hint(tooltip: "", name: nil))
        // Every caller whose tooltip is its name says so, so nothing is heard twice.
        for (path, call) in [("Views/Home/CleanHomeHeader.swift", "TooltipButton(tooltip: spoken, name: spoken"),
                             ("Views/Home/JustBackRoutePanel.swift", "TooltipButton(tooltip: L.mapsBasemap, name: L.mapsBasemap"),
                             ("Views/Home/JustBackView.swift", "TooltipButton(tooltip: L.justBackClose, name: L.justBackClose"),
                             ("Views/Rides/RecordingMomentView.swift", "TooltipButton(tooltip: words, name: words"),
                             ("Views/Widgets/WidgetsDock.swift", "TooltipButton(tooltip: allName, name: SubjectRow.spokenName(allName, due: allDue)")] {
            XCTAssertTrue(try source(path).contains(call), path)
        }
    }

    /// Clean Home's status line has the connection-details tooltip, as Widgets Home's (both are Android's statusLine).
    func testCleanHomesStatusLineHasItsTooltip() throws {
        let text = try source("Views/Home/CleanHomeHeader.swift")
        XCTAssertTrue(text.contains("TooltipButton(tooltip: TextCatalog.string(\"dashboard_connection_details\"), action: { showingDetails = connection != nil })"))
    }

    // MARK: A N5 the dock's Service dot

    /// HubDock.refresh: Service's tile gets the 12 pt orange dot in a 2 pt ring while a check is due, and its name is said
    /// "…, maintenance due"; other subjects never.
    func testTheDocksServiceDot() throws {
        XCTAssertEqual(WidgetsDueDot.side, 12)
        XCTAssertEqual(WidgetsDueDot.ring, 2)
        XCTAssertEqual(SubjectRow.spokenName("Service", due: true), TextCatalog.string("maintenance_tab_due", "Service"))
        XCTAssertEqual(SubjectRow.spokenName("Service", due: false), "Service")
        let text = try source("Views/Widgets/WidgetsDock.swift")
        XCTAssertTrue(text.contains("let due = id == HubPages.service && serviceDue"))
        XCTAssertTrue(text.contains("name: SubjectRow.spokenName(name, due: due)"))
        XCTAssertTrue(text.contains("if due { WidgetsDueDot()"))
    }

    /// #1078 r1 F01: every language's "…, maintenance due" starts with the name, so the tooltip is never heard twice.
    func testEveryLanguagesDueNameStartsWithTheName() {
        for lang in TextCatalog.enabledLanguages {
            let words = TextCatalog.render("maintenance_tab_due", language: lang, args: [.text("Service")])
            XCTAssertTrue(words.hasPrefix("Service"), lang + ": " + words)
        }
    }

    /// #1078 r1 F02: the dock redraws on the phone's significant time change (midnight), so a reminder due with the new
    /// day shows its dot while Home stays open.
    func testTheDockRedrawsAtMidnight() throws {
        let text = try source("Views/Widgets/WidgetsDock.swift")
        XCTAssertTrue(text.contains("let _ = timeChanges"))
        XCTAssertTrue(text.contains("publisher(for: UIApplication.significantTimeChangeNotification)) { _ in\n            timeChanges &+= 1"))
    }

    /// #1078 r2 P3: a snooze ends at its clock time, mid-day, where no significant time change comes. The dock waits for
    /// the scope's next snooze end and draws again then, so the check due under it shows its dot.
    func testTheDockRedrawsWhenASnoozeEnds() async throws {
        let suite = "volt-dock-snooze-\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let book = MaintenanceBook(storage: UserDefaultsMaintenanceStorage(UserDefaults(suiteName: suite)!))
        let zone = TimeZone(identifier: "America/Denver")!
        let day: Int64 = 86_400_000
        let start: Int64 = 1_793_000_000_000
        var now = start
        book.now = { now }
        book.zone = { zone }
        let scope = "A"
        book.change(scope) { s in
            s.on = true
            _ = MaintenanceView.add(&s, task: "brakes", name: "", km: nil, days: 7, months: 0, notify: true, baseWall: start,
                                    typedRawKm: .nan, nowWall: start)
        }
        XCTAssertNil(book.nextSnoozeEnd(scope), "nothing snoozed")
        now = start + 9 * day + 3_600_000
        XCTAssertEqual(book.summary(scope)?.dot, true, "due")
        book.change(scope) { s in MaintenancePolicy.snooze(&s.reminders[0], days: 1, nowWall: now, accKmNow: .nan, zone: zone) }
        XCTAssertEqual(book.summary(scope)?.dot, false, "snoozed: no dot")
        let end = try XCTUnwrap(book.nextSnoozeEnd(scope))
        XCTAssertEqual(end, now + day, "a day on, the clock time kept")
        XCTAssertNil(book.nextSnoozeEnd(""), "no scope")

        // The wait: an early wake sleeps again; the dock draws once the clock reaches the end, and the dot is due then.
        var sleeps: [Int64] = []
        let reached = await WidgetsDockFace.waitPast(end, now: { now }, sleep: { ms in
            sleeps.append(ms)
            now += sleeps.count == 1 ? ms - 1 : ms
        })
        XCTAssertTrue(reached)
        XCTAssertEqual(sleeps, [day, 1], "the whole wait, then the last millisecond after the early wake")
        XCTAssertEqual(now, end)
        XCTAssertEqual(book.summary(scope)?.dot, true, "due again at the snooze's end")
        XCTAssertNil(book.nextSnoozeEnd(scope), "no later snooze: the dock's wait ends")
        // Gone from the screen: the cancelled sleep draws nothing.
        let cancelled = await WidgetsDockFace.waitPast(now + 1_000, now: { now }, sleep: { _ in throw CancellationError() })
        XCTAssertFalse(cancelled)
        // Reminders off: no wait.
        book.change(scope) { s in s.on = false; MaintenancePolicy.snooze(&s.reminders[0], days: 1, nowWall: now, accKmNow: .nan, zone: zone) }
        XCTAssertNil(book.nextSnoozeEnd(scope))

        let text = try source("Views/Widgets/WidgetsDock.swift")
        XCTAssertTrue(text.contains("let snoozeEnd = model.maintenance.nextSnoozeEnd(model.maintenanceScope)"))
        XCTAssertTrue(text.contains(".task(id: snoozeEnd) {"))
        XCTAssertTrue(text.contains("if await WidgetsDockFace.waitPast(snoozeEnd, now: model.maintenance.now) { timeChanges &+= 1 }"))
    }

    /// #1078 r1 F03, HubDock's `if (service == null) service = all`: Service under All puts the dot and
    /// "All subjects, maintenance due" on All; a shown Service keeps them.
    func testAllCarriesTheDotWhenServiceIsntShown() throws {
        let text = try source("Views/Widgets/WidgetsDock.swift")
        XCTAssertTrue(text.contains("let allDue = serviceDue && !shown.contains(HubPages.service)"))
        XCTAssertTrue(text.contains("width: itemWidth,\n                         due: allDue)"))
        let all = TextCatalog.string("hub_dock_all")
        XCTAssertEqual(SubjectRow.spokenName(all, due: true), TextCatalog.string("maintenance_tab_due", all))
        XCTAssertNil(TooltipButton<EmptyView>.hint(tooltip: all, name: SubjectRow.spokenName(all, due: true)))
        XCTAssertEqual(SubjectRow.spokenName(all, due: false), all)
    }
}
