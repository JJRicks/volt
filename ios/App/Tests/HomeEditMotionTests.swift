// RA1a (parity A1-A3, A5-A11, A17, A18, A20, A22): Widgets Home's edit mode and dock as Android draws them. The rules
// are proven here on their numbers (EditTransition, Grid.jiggleFrame, WidgetReveal, WidgetRemovalEffect, HubDock,
// Ui.nav, RidingScreen.entry), and the editor's moments (the notice, the reveal, the ghost) on its state, never on a
// clock. HomeEditRenderTests draws them.

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HomeEditMotionTests: XCTestCase {
    private func editor(_ store: MemoryDashboardStore = MemoryDashboardStore(), editing: Bool = true) -> WidgetsEditor {
        let e = WidgetsEditor(config: DashboardConfig(store: store, profileId: "ra1a"), editing: editing)
        e.grid = DashboardEdits.GridContext(columns: 2, widthDp: 357, textScale: 1)
        e.displayed = e.config.layout(2, nil)
        return e
    }

    // MARK: A7 entering and leaving

    /// EditTransition: at most 20 ms between cards on the way in, the stagger kept within 350 ms less the 240 ms fade
    /// (Java's long division), none on the way out; the transition lasts its last card's fade, at least the 210 ms glide.
    func testTheTransitionsStaggerAndLengthAreAndroids() {
        XCTAssertEqual(WidgetsEditMotion.stagger(count: 1, leaving: false), 0)
        XCTAssertEqual(WidgetsEditMotion.stagger(count: 2, leaving: false), 20)
        XCTAssertEqual(WidgetsEditMotion.stagger(count: 7, leaving: false), 18, "110 / 6")
        XCTAssertEqual(WidgetsEditMotion.stagger(count: 12, leaving: false), 10)
        XCTAssertEqual(WidgetsEditMotion.stagger(count: 7, leaving: true), 0)
        XCTAssertEqual(WidgetsEditMotion.duration(count: 7, leaving: false), 240 + 18 * 6)
        XCTAssertEqual(WidgetsEditMotion.duration(count: 1, leaving: false), 240)
        XCTAssertEqual(WidgetsEditMotion.duration(count: 7, leaving: true), 250, "70 lead + 180")
        XCTAssertEqual(WidgetsEditMotion.contentDelayMs(index: 3, count: 7, leaving: false), 54)
        XCTAssertEqual(WidgetsEditMotion.contentDelayMs(index: 3, count: 7, leaving: true), 70)
        XCTAssertEqual(WidgetsEditMotion.popScale, 0.85)
        XCTAssertEqual([WidgetsEditMotion.popMs, WidgetsEditMotion.leaveHandlesMs, WidgetsEditMotion.glideMs], [200, 160, 210])
        XCTAssertEqual(WidgetsEditMotion.dim, 0.4)
    }

    /// The cards wake in reading order: by top, then left.
    func testTheTransitionsOrderIsTopThenLeft() {
        let cells = [DashboardLayout.Cell("c", 1, 1, 1, 1), DashboardLayout.Cell("a", 0, 0, 2, 1),
                     DashboardLayout.Cell("b", 0, 1, 1, 2)]
        XCTAssertEqual(WidgetsEditMotion.order(cells), ["a", "b", "c"])
    }

    /// Each card's content fades on its cause's clock: in with the stagger, out after the lead; the lifted card's in 140 ms,
    /// its drop in 200 ms. The lifted card's content shows in full while editing.
    func testTheContentFadeFollowsItsCause() {
        XCTAssertEqual(WidgetsGrid.contentOpacity(editing: true, inGesture: false), 0.4)
        XCTAssertEqual(WidgetsGrid.contentOpacity(editing: true, inGesture: true), 1)
        XCTAssertEqual(WidgetsGrid.contentOpacity(editing: false, inGesture: false), 1)
        let e = editor()
        let widget = try! XCTUnwrap(e.config.widgets.first)
        e.begin(widget, resize: false)
        XCTAssertEqual(e.contentCause, .lifted(widget.id))
        e.finishGesture(commit: false)
        XCTAssertEqual(e.contentCause, .dropped(widget.id))
        e.toggleEditing()
        XCTAssertEqual(e.contentCause, .leaving)
        e.toggleEditing()
        XCTAssertEqual(e.contentCause, .entering)
        e.follow(editing: false)
        XCTAssertEqual(e.contentCause, .leaving)
        XCTAssertEqual(WidgetsEditMotion.liftedOpacity, 0.94)
        XCTAssertEqual([WidgetsEditMotion.liftContentMs, WidgetsEditMotion.dropContentMs, WidgetsEditMotion.dropMs], [140, 200, 180])
    }

    // MARK: A8 reflow

    func testReflowTimingsAreAndroids() {
        XCTAssertEqual([WidgetsEditMotion.reflowMs, WidgetsEditMotion.resizeMs, WidgetsEditMotion.previewMs], [210, 140, 150])
    }

    // MARK: A5 jiggle

    /// Grid.jiggleFrame: .2° at most, a 620 ms period, each card's phase from its id's Java hash, ramping in over 160 ms.
    func testTheJiggleIsAndroids() {
        XCTAssertEqual(WidgetsEditMotion.javaHash("abc"), 96_354)
        XCTAssertEqual(WidgetsEditMotion.javaHash(""), 0)
        XCTAssertEqual(WidgetsEditMotion.javaHash("widget-é"), Int32(truncatingIfNeeded: "widget-é".utf16.reduce(Int64(0)) { ($0 &* 31 &+ Int64($1)) & 0xffff_ffff }))
        let id = "w-1234"
        XCTAssertEqual(WidgetsEditMotion.jiggleAngle(elapsedMs: 0, id: id), 0, "the ramp starts at nothing")
        let phase = Double(WidgetsEditMotion.javaHash(id) & 255) * .pi / 128
        XCTAssertEqual(WidgetsEditMotion.jiggleAngle(elapsedMs: 80, id: id), 0.2 * 0.5 * sin(80 * .pi / 310 + phase), accuracy: 1e-12)
        for t in stride(from: 160.0, through: 2_000, by: 37) {
            XCTAssertEqual(WidgetsEditMotion.jiggleAngle(elapsedMs: t, id: id), WidgetsEditMotion.jiggleAngle(elapsedMs: t + 620, id: id), accuracy: 1e-9)
            XCTAssertLessThanOrEqual(abs(WidgetsEditMotion.jiggleAngle(elapsedMs: t, id: id)), 0.2 + 1e-12)
        }
        XCTAssertNotEqual(WidgetsEditMotion.jiggleAngle(elapsedMs: 400, id: "a"), WidgetsEditMotion.jiggleAngle(elapsedMs: 400, id: "b"),
                          "each card at its own phase")
    }

    // MARK: A9 reveal

    /// WidgetReveal: the glow rises over its first quarter and falls over the rest, eased; Reduce Motion holds it at .8
    /// for 850 ms.
    func testTheGlowsCurve() {
        XCTAssertEqual(WidgetsEditMotion.glowStrength(elapsedMs: 0), 0)
        XCTAssertEqual(WidgetsEditMotion.glowStrength(elapsedMs: 125), 0.5, accuracy: 1e-12)
        XCTAssertEqual(WidgetsEditMotion.glowStrength(elapsedMs: 250), 1)
        XCTAssertEqual(WidgetsEditMotion.glowStrength(elapsedMs: 625), 0.5, accuracy: 1e-12)
        XCTAssertEqual(WidgetsEditMotion.glowStrength(elapsedMs: 1_000), 0)
        XCTAssertEqual(WidgetsEditMotion.glowStrength(elapsedMs: 5_000), 0)
        XCTAssertEqual([WidgetsEditMotion.revealScrollMs, WidgetsEditMotion.glowMs, WidgetsEditMotion.reducedGlowMs, WidgetsEditMotion.revealLifetimeMs],
                       [320, 1_000, 850, 1_900])
        XCTAssertEqual(WidgetsEditMotion.reducedGlow, 0.8)
    }

    /// WidgetReveal.begin: a card that shows at all stays put; one off screen comes to 12 pt under the viewport's top,
    /// never past the content's ends.
    func testTheRevealsScroll() {
        // A 700 pt view, 50 pt inset at the top and 80 at the bottom, 2,000 pt of content, scrolled to 0.
        func offset(_ card: CGRect, at y: CGFloat = 0) -> CGFloat? {
            WidgetsEditMotion.revealOffset(card: card, offset: y, viewHeight: 700, insetTop: 50, insetBottom: 80, contentHeight: 2_000)
        }
        XCTAssertNil(offset(CGRect(x: 0, y: 300, width: 100, height: 100)), "on screen")
        XCTAssertNil(offset(CGRect(x: 0, y: 600, width: 100, height: 100)), "partly on screen (the viewport ends at 620)")
        XCTAssertEqual(offset(CGRect(x: 0, y: 900, width: 100, height: 100)), 900 - 50 - 12)
        XCTAssertEqual(offset(CGRect(x: 0, y: 1_950, width: 100, height: 50)), 2_000 + 80 - 700, "at most the content's end")
        XCTAssertEqual(offset(CGRect(x: 0, y: 10, width: 100, height: 20), at: 600), -50, "above: back to the top")
    }

    /// The reveal waits for the options sheet to close, and only for a card the palette added.
    func testTheRevealFollowsTheNewCardsOptions() throws {
        let e = editor()
        let draft = try XCTUnwrap(e.draft("note"))
        XCTAssertTrue(e.optionsSave(draft, adding: true))
        XCTAssertNil(e.reveal, "not while the options sheet still shows")
        e.optionsClosed()
        XCTAssertEqual(e.reveal?.id, draft.id)
        let serial = try XCTUnwrap(e.reveal?.serial)
        e.revealEnded(serial - 1)
        XCTAssertNotNil(e.reveal, "an older reveal's end leaves it")
        e.revealEnded(serial)
        XCTAssertNil(e.reveal)
        // An existing card's Save, or a close with nothing added: nothing to reveal.
        XCTAssertFalse(e.optionsSave(draft, adding: false))
        e.optionsClosed()
        XCTAssertNil(e.reveal)
        // A later change cancels a reveal under way (render: cancelWidgetReveal).
        let second = try XCTUnwrap(e.draft("note"))
        e.optionsSave(second, adding: true)
        e.optionsClosed()
        XCTAssertNotNil(e.reveal)
        e.chooseColumns(1)
        XCTAssertNil(e.reveal)
        // Done before the sheet closed: nothing.
        let third = try XCTUnwrap(e.draft("note"))
        e.optionsSave(third, adding: true)
        e.toggleEditing()
        e.optionsClosed()
        XCTAssertNil(e.reveal)
    }

    // MARK: A10 removal ghost

    /// removeWidget: the card's ghost where it was shown; never for a card leaving another way (Undo, Restore).
    func testTheGhostIsOnlyForRemove() throws {
        let e = editor()
        let widget = try XCTUnwrap(e.config.widgets.last)
        let cell = try XCTUnwrap(e.displayed.first { $0.id == widget.id })
        e.remove(widget)
        XCTAssertTrue(e.removal?.widget === widget)
        XCTAssertEqual(e.removal?.cell, cell)
        let serial = try XCTUnwrap(e.removal?.serial)
        e.removalEnded(serial)
        XCTAssertNil(e.removal)
        // Undo brings it back; Redo removes it again without a ghost.
        e.step(forward: false)
        XCTAssertNil(e.removal)
        e.step(forward: true)
        XCTAssertNil(e.removal, "Redo: no ghost")
        // A second remove replaces the first ghost; any later change drops it.
        e.displayed = e.config.layout(2, nil)
        let one = try XCTUnwrap(e.config.widgets.last)
        e.remove(one)
        let first = try XCTUnwrap(e.removal?.serial)
        e.displayed = e.config.layout(2, nil)
        e.remove(try XCTUnwrap(e.config.widgets.last))
        XCTAssertNotEqual(e.removal?.serial, first)
        e.chooseColumns(1)
        XCTAssertNil(e.removal)
        XCTAssertNil(WidgetsEditor(config: e.config).removal)
    }

    /// WidgetRemovalEffect's ghost: shrinks 16% as it fades; eight puffs bloom from t = .08 to 1, out from 42% of the
    /// card's half-size by up to 14 pt, 9 pt at most, at most 105/255.
    func testTheGhostsPuffs() {
        let size = CGSize(width: 200, height: 100)
        XCTAssertEqual(WidgetsEditMotion.puffs(t: 0.05, size: size), [])
        XCTAssertEqual(WidgetsEditMotion.puffs(t: 1, size: size), [])
        let mid = WidgetsEditMotion.puffs(t: 0.54, size: size)
        XCTAssertEqual(mid.count, 8)
        XCTAssertEqual(mid[0].radius, 9 * (0.45 + 0.8 * 0.5), accuracy: 1e-9)
        XCTAssertEqual(mid[0].alpha, 105.0 / 255, accuracy: 1e-9)
        XCTAssertEqual(mid[0].center.x, 100 + CGFloat(cos(Double.pi * 0.125)) * (84 + 7), accuracy: 1e-9)
        XCTAssertEqual(mid[0].center.y, 50 + CGFloat(sin(Double.pi * 0.125)) * (42 + 7), accuracy: 1e-9)
        XCTAssertEqual(WidgetsEditMotion.removalMs, 200)
        XCTAssertEqual(WidgetsEditMotion.ghostShrink, 0.16)
    }

    // MARK: A11 the notice

    /// Restore default widgets: the notice with Undo when the restore joined Undo, without it when nothing changed; Undo
    /// undoes the restore; any later change, Done or its time ends it; a relaunch offers it again.
    func testTheRestoreNotice() throws {
        let store = MemoryDashboardStore()
        let e = editor(store)
        e.remove(try XCTUnwrap(e.config.widgets.last))
        let custom = e.config.widgets.map(\.id)
        XCTAssertTrue(e.restoreDefaults())
        XCTAssertEqual(e.notice?.undo, true)
        XCTAssertEqual(WidgetsEditor.noticeSeconds(try XCTUnwrap(e.notice)), 5)
        e.noticeUndo()
        XCTAssertNil(e.notice)
        XCTAssertEqual(e.config.widgets.map(\.id), custom, "Undo puts the old cards back")
        // A restore that joins no Undo step shows the words alone, for 2.5 s (showNotice without an action).
        XCTAssertEqual(WidgetsEditor.noticeSeconds(WidgetsEditor.Notice(undo: false, serial: 0)), 2.5)
        XCTAssertTrue(e.restoreDefaults())
        let serial = try XCTUnwrap(e.notice?.serial)
        e.noticeEnded(serial - 1)
        XCTAssertNotNil(e.notice, "an older notice's timer leaves it")
        e.noticeEnded(serial)
        XCTAssertNil(e.notice)
        // A later change ends it; a move under way doesn't until it records a step (recordEdit), and one put back
        // without a step leaves it.
        e.remove(try XCTUnwrap(e.config.widgets.last))
        XCTAssertTrue(e.restoreDefaults())
        e.displayed = e.config.layout(2, nil)
        let moved = try XCTUnwrap(e.config.widgets.last)
        e.begin(moved, resize: false)
        e.drag(column: 0, row: 0)
        XCTAssertNotNil(e.notice, "not while a card moves")
        e.finishGesture(commit: false)
        XCTAssertNotNil(e.notice, "a move put back records nothing")
        e.begin(moved, resize: false)
        e.drag(column: 0, row: 0)
        e.finishGesture(commit: true)
        XCTAssertNil(e.notice, "a move that lands ends it")
        XCTAssertTrue(e.restoreDefaults())
        e.chooseColumns(1)
        XCTAssertNil(e.notice)
        // A relaunch while the restore's Undo waits offers it again; Done ends it.
        e.remove(try XCTUnwrap(e.config.widgets.last))
        XCTAssertTrue(e.restoreDefaults())
        let relaunched = WidgetsEditor(config: DashboardConfig(store: store, profileId: "ra1a"), editing: true)
        XCTAssertEqual(relaunched.notice?.undo, true)
        relaunched.toggleEditing()
        XCTAssertNil(relaunched.notice)
        XCTAssertNil(WidgetsEditor(config: DashboardConfig(store: store, profileId: "ra1a"), editing: false).notice, "not while viewing")
        // Undo after editing ended does nothing.
        let late = editor()
        late.remove(try XCTUnwrap(late.config.widgets.last))
        late.restoreDefaults()
        let before = late.config.widgets.map(\.id)
        late.toggleEditing()
        late.noticeUndo()
        XCTAssertEqual(late.config.widgets.map(\.id), before)
    }

    // MARK: A1-A3, A20, A22 the dock

    /// HubDock's measures: 14 + 4 at the sides on a phone, 4 alone when wide; the row 4 + 10 over the home indicator;
    /// items at least 64; a wide dock at most 96 an item, with 24 margins.
    func testTheDocksMeasuresAreAndroids() {
        XCTAssertEqual(WidgetsDockRule.sidePadding(wide: false), 18)
        XCTAssertEqual(WidgetsDockRule.sidePadding(wide: true), 4)
        XCTAssertEqual(WidgetsDockRule.paddingPt + WidgetsDockRule.liftPt, 14)
        XCTAssertEqual(WidgetsDockRule.itemMinPt, 64)
        XCTAssertEqual(WidgetsDockRule.width(windowWidth: 393, room: 393, wide: false, items: 6), 393)
        XCTAssertEqual(WidgetsDockRule.width(windowWidth: 951, room: 951, wide: true, items: 8), 8 * 96 + 8)
        XCTAssertEqual(WidgetsDockRule.width(windowWidth: 700, room: 700, wide: true, items: 8), 700 - 48)
        XCTAssertEqual(WidgetsDockRule.width(windowWidth: 852, room: 734, wide: true, items: 8), 734, "a sideways iPhone's safe area")
        XCTAssertEqual(WidgetsDockRule.width(windowWidth: 852, room: 734, wide: false, items: 5), 734, "a phone dock fills its room")
        XCTAssertEqual(WidgetsDockRule.caption.size, 10)
        XCTAssertEqual(WidgetsDockRule.captionGap, 5)
        XCTAssertEqual(WidgetsDockRule.captionLines, 2)
    }

    /// WideLayout on the window: the Duo open is wide, a phone isn't, and large text turns the Duo back to a phone.
    func testTheDockGoesWideOnTheDuoOpen() {
        XCTAssertTrue(WidgetsDockRule.wide(windowWidth: 951, textScale: 1))
        XCTAssertFalse(WidgetsDockRule.wide(windowWidth: 440, textScale: 1))
        XCTAssertFalse(WidgetsDockRule.wide(windowWidth: 951, textScale: 1.5))
        XCTAssertFalse(WidgetsDockRule.wide(windowWidth: 0, textScale: 1))
        let all = Set(HubPages.subjects)
        XCTAssertEqual(WidgetsDockRule.shown(room: 951, wide: true, textScale: 1, available: all), HubPages.subjects, "all seven")
        XCTAssertEqual(WidgetsDockRule.shown(room: 393, wide: false, textScale: 1, available: all),
                       WidgetsDockRule.subjects(width: 393 - 36, textScale: 1, available: all))
    }

    /// HubPages.wideDockNames: full names only when every one fits its item's caption on one line.
    func testWideDockNames() {
        // 8 items in 903 pt: (776 - 8) / 8 - 4 = 92 pt a caption.
        XCTAssertTrue(WidgetsDockRule.wideNames([92, 40], room: 903, items: 8))
        XCTAssertFalse(WidgetsDockRule.wideNames([92.5, 40], room: 903, items: 8))
        // Narrower room: the dock shrinks to it.
        XCTAssertFalse(WidgetsDockRule.wideNames([80], room: 600, items: 8), "(600 - 8) / 8 - 4 = 70")
        XCTAssertFalse(WidgetsDockRule.wideNames([], room: 600, items: 0))
    }

    /// Ui.nav's ladder: the first rung that keeps to two lines of whole words, else the icon alone.
    func testTheCaptionLadder() {
        let measure: (String) -> CGFloat = { CGFloat($0.count) * 6 }
        XCTAssertTrue(WidgetsDockRule.wholeLines("Lights & sound", room: 48, lines: 2, measure: measure), "Lights & / sound")
        XCTAssertFalse(WidgetsDockRule.wholeLines("Lights & sound", room: 40, lines: 2, measure: measure), "Lights / & / sound")
        XCTAssertFalse(WidgetsDockRule.wholeLines("Battery & charging", room: 48, lines: 2, measure: measure), "three lines")
        XCTAssertFalse(WidgetsDockRule.wholeLines("Sicherheit", room: 40, lines: 2, measure: measure), "a word too wide is never cut")
        XCTAssertEqual(WidgetsDockRule.captionRung(["Battery & charging", "Battery"], room: 48, measure: measure), "Battery")
        XCTAssertNil(WidgetsDockRule.captionRung(["Sicherheit"], room: 40, measure: measure), "the icon alone")
        XCTAssertEqual(WidgetsDockRule.captionRung(["Ride"], room: 40, measure: measure), "Ride")
    }

    /// HubDock's edge: the 1 pt hairline is the text over the surface at .12 (light) or .14 (dark); the shadow's ambient
    /// and spot are the window's .12 and .36 times .35 and .4 light, in full dark.
    func testTheDocksEdge() {
        XCTAssertEqual(WidgetsDockRule.hairStrength(dark: false), 0.12)
        XCTAssertEqual(WidgetsDockRule.hairStrength(dark: true), 0.14)
        XCTAssertEqual(WidgetsDockRule.shadow(dark: true).ambient, 0.12)
        XCTAssertEqual(WidgetsDockRule.shadow(dark: true).spot, 0.36)
        XCTAssertEqual(WidgetsDockRule.shadow(dark: false).ambient, 0.042, accuracy: 1e-12)
        XCTAssertEqual(WidgetsDockRule.shadow(dark: false).spot, 0.144, accuracy: 1e-12)
        for scheme in [ColorScheme.dark, .light] {
            let c = WidgetsDockColours(scheme: scheme)
            XCTAssertEqual(c.hair >> 24, 255, "opaque, as Android's")
            XCTAssertEqual(c.hair, SheetMorph.mix(c.dock, scheme == .dark ? 0xFFF4F5F0 : 0xFF161716, scheme == .dark ? 0.14 : 0.12))
            XCTAssertNotEqual(c.hair, c.dock)
        }
    }

    /// Ui.nav's press: the accent at 30/255 in 18 pt corners, shrinking to 98%.
    func testTheDockItemsPress() {
        XCTAssertEqual(WidgetsDockFace.press.shape, .rounded(18))
        XCTAssertTrue(WidgetsDockFace.press.scales)
    }

    // MARK: A17 the header's controls

    /// RidingScreen.entry: the labelled pill while it takes at most 34% of the window less 36; else the icon alone.
    func testRidesLabelStepsDownToItsIcon() {
        XCTAssertTrue(WidgetsRideButton.labelled(wordWidth: 32, windowWidth: 375), "92 <= .34 x 339")
        XCTAssertFalse(WidgetsRideButton.labelled(wordWidth: 60, windowWidth: 375), "120 > 115.3")
        XCTAssertFalse(WidgetsRideButton.labelled(wordWidth: 32, windowWidth: 300))
        XCTAssertTrue(WidgetsRideButton.labelled(wordWidth: 500, windowWidth: 0), "no window measured yet")
        XCTAssertEqual(WidgetsRideButton.tracking, 0.84, accuracy: 1e-9)
        XCTAssertEqual(WidgetsRideButton.word.size, 14)
    }

    /// RIDE stays in the header row at every text size (it no longer takes its own line).
    func testRideNeverTakesItsOwnLine() throws {
        let text = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../Sources/Views/VoltDashboard.swift").standardized, encoding: .utf8)
        XCTAssertFalse(text.contains("typeSize.isAccessibilitySize { WidgetsRideButton"))
        XCTAssertFalse(text.contains("rideInline: !typeSize.isAccessibilitySize"))
    }

    // MARK: A18 the editor bar's glyphs

    /// EditorBar.overlay: Android's 17 pt line glyphs (the 2 x 3 dot grip, gear, copy, trash) on the 30 pt squares; the
    /// trash in accentDeep (dark) or the danger red 40% toward white (light).
    func testTheEditorBarsGlyphsAreAndroids() {
        for key in ["grip", "gear", "copy", "trash", "more"] { XCTAssertTrue(VoltLineIcon.drawn.contains(key), key) }
        XCTAssertEqual(WidgetEditSquareLook.glyph, 17)
        let grip = VoltLineIcon.paths("grip")
        XCTAssertTrue(grip.strokes.isEmpty)
        XCTAssertEqual(grip.fills.boundingRect, CGRect(x: 6.5, y: 3.5, width: 11, height: 17))
        func hex(_ style: UIUserInterfaceStyle) -> UInt32 {
            WidgetsDockColours.argb(WidgetEditSquareLook.removeInk, UITraitCollection(userInterfaceStyle: style)) & 0xffffff
        }
        XCTAssertEqual(hex(.dark), 0xB81B22)
        XCTAssertEqual(hex(.light), 0xDA7982)
    }
}
