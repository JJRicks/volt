// The lock bar and the Controls page through the app's connection, on the simulation (a US UT5 MAX) with a
// ManualScheduler: every change goes to ScooterConnection.lock / change, then Session's gate and readback.
import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class ControlsTests: XCTestCase {
    private func simulation() -> (ScooterConnection, ManualScheduler) {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        return (c, clock)
    }

    private func row(_ c: ScooterConnection, _ key: String) -> ControlPanel.Row? {
        c.controls.sections.flatMap(\.rows).first { $0.key == key }
    }

    /// About › Connection activity on the simulator: as Android's, a change it applies leaves no result (slowSimulated
    /// records only a change that never confirms), so the dialog says "No changes yet"; the event log has its lines, and
    /// the dialog shows at most the last 35.
    func testConnectionActivityOnTheSimulator() {
        let (c, clock) = simulation()
        guard case .sent = c.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(1_500)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertTrue(c.panel.commandResults.isEmpty, "the simulator records no result for a change it applies")
        XCTAssertEqual(CommandEvidence.lines(c.panel.commandResults), [])
        XCTAssertFalse(c.events.lines.isEmpty)
        XCTAssertLessThanOrEqual(CommandEvidence.activity(c.events.lines).count, 35)
        XCTAssertEqual(TextCatalog.string("more_lab_no_changes"), "No changes yet")
        XCTAssertEqual(TextCatalog.string("more_about_activity"), "Connection activity")
    }

    func testLockBarUnlocksAndLocksWithConfirmation() {
        let (c, clock) = simulation()
        XCTAssertEqual(c.controls.lock.state, .locked)
        XCTAssertEqual(DashboardState(c).controls.lock.word, ControlsText.lockLocked)
        guard case .sent = c.lock(false) else { return XCTFail("unlock refused") }
        XCTAssertTrue(c.controls.lock.pending, "published at once")
        XCTAssertNil(c.controls.lock.target)
        clock.advance(1_500)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertEqual(c.controls.lock.confirmations, 1)
        XCTAssertEqual(c.readings.lock, .unlocked, "the dashboard's readings agree")
        clock.advance(3_000)
        guard case .sent = c.lock(true) else { return XCTFail("lock refused") }
        clock.advance(1_500)
        XCTAssertEqual(c.controls.lock.state, .locked)
        XCTAssertNil(c.controls.lock.note)
    }

    func testLockRefusedWhileMoving() {
        let (c, clock) = simulation()
        c.lock(false); clock.advance(1_500)
        c.simulationScene?.speedRaw = 140
        clock.advance(1_100)
        XCTAssertEqual(c.lock(true), .refused(.moving, ControlsText.reasonMoving))
        XCTAssertEqual(c.controls.lock.note, ControlsText.reasonMoving)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
    }

    func testLockNotConfirmedWhenTheLinkDrops() {
        let (c, clock) = simulation()
        c.simulationScene?.scooter.acknowledgesChanges = false
        guard case .sent = c.lock(false) else { return XCTFail("unlock refused") }
        clock.advance(6_700) // no answer: the change times out and the session ends
        XCTAssertNotEqual(c.phase, .ready)
        XCTAssertEqual(c.controls.lock.note, ControlsText.lockNotConfirmed, "said while the link is down")
        clock.advance(6_000)
        XCTAssertEqual(c.phase, .ready, "reconnected, as Android restarts after an unconfirmed change")
        XCTAssertNil(c.controls.lock.note, "gone on a status RESULT_CHIP_MS after it, from the new session")
        XCTAssertEqual(c.controls.lock.state, .locked, "a fresh simulated scooter, still locked")
    }

    func testASettingChangeIsConfirmedOnTheControlsPage() {
        let (c, clock) = simulation()
        let sections = c.controls.sections.map(\.page)
        XCTAssertEqual(sections.first, ControlsPages.controls)
        XCTAssertTrue(sections.contains(ControlsPages.security))
        XCTAssertEqual(row(c, "charge_limit")?.options.map(\.value), [80, 85, 90, 95, 100])
        XCTAssertEqual(row(c, "charge_limit")?.current, 80)
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        XCTAssertEqual(row(c, "charge_limit")?.pendingValue, 90)
        clock.advance(1_500)
        XCTAssertEqual(row(c, "charge_limit")?.current, 90)
        XCTAssertNil(row(c, "charge_limit")?.note, "success says nothing")
        XCTAssertNil(row(c, "timed_charging"), "Scheduled charging is the Battery page's (ChargeScheduleController), not a panel row")
    }

    func testOutOfBoundsValuesAreNeverOffered() {
        let (c, _) = simulation()
        XCTAssertEqual(row(c, "maximum_speed")?.options.map(\.value), [25, 32, 40, 50], "the official US speeds only")
        for r in c.controls.sections.flatMap(\.rows) where r.key.contains("speed") {
            XCTAssertTrue(r.options.allSatisfy { $0.value <= 50 }, r.key)
        }
        for (key, value) in [("maximum_speed", 55), ("start_speed", 9), ("charge_limit", 70)] {
            guard case .invalid = c.change(key, to: value) else { return XCTFail("\(key)=\(value) reached the session") }
        }
        XCTAssertEqual(c.simulationScene?.scooter.changes.count, 0)
    }

    func testAnUnknownModelOffersOnlyTheLock() {
        let clock = ManualScheduler()
        final class Unknown: ConnectionTransport {
            weak var events: TransportEvents?
            let scooter: SimulatedScooter
            init(_ clock: ManualScheduler) { scooter = SimulatedScooter(owner: "860012345678", serial: "N3999000US1234567", scheduler: clock) }
            var link: ScooterLink { scooter }
            var isSimulated: Bool { true }
            var candidate: ScooterCandidate? { nil }
            var advertisedPid: String? { "39991" }
            func open() { events?.transportConnecting(); events?.transportReady() }
            func attach(_ session: Session) { scooter.session = session }
            func shutdown() { scooter.close() }
        }
        let c = ScooterConnection(scooterID: nil, title: "", transport: Unknown(clock), scheduler: clock, saved: { nil },
                                  keyFor: { OwnerIdentity(hex: "860012345678") })
        c.start()
        clock.advance(3_000)
        XCTAssertEqual(c.phase, .ready)
        XCTAssertFalse(c.controls.hasControls)
        XCTAssertEqual(c.controls.lock.state, .locked)
        guard case .sent = c.lock(false) else { return XCTFail("the lock refused on an unknown model") }
        clock.advance(1_000)
        XCTAssertEqual(c.controls.lock.state, .unlocked)
    }

    // MARK: lane P6: feedback, banner, cards, haptics

    /// PendingControl through the connection: the controls are published again a second after the tap, so the spinner
    /// shows then even with no frame arriving; nothing new before it.
    func testTheSpinnerIsDueOneSecondAfterTheTap() {
        let (c, clock) = simulation()
        c.simulationScene?.scooter.appliesChanges = false
        guard case .sent = c.change("cruise_control", to: 1) else { return XCTFail("cruise refused") }
        clock.advance(999)
        XCTAssertEqual(row(c, "cruise_control")?.pending, true)
        XCTAssertEqual(row(c, "cruise_control")?.waiting, false, "the first second shows nothing new")
        clock.advance(1)
        XCTAssertEqual(row(c, "cruise_control")?.waiting, true, "the spinner at 1 s")
        XCTAssertEqual(row(c, "energy_recovery")?.enabled, false, "no row is usable while a change waits (BUSY), as Android's")
        XCTAssertTrue(c.controls.busy)
        XCTAssertEqual(ControlPanel.tapWords(c.change("energy_recovery", to: 60)), "Wait for the current change to finish.")
    }

    /// Lights & sound: the Line and Star lights links sit in the page's one card, after the lights and before Turn
    /// signal sound (ControlsPages.cards, linksCardFrom keeps one card); Controls keeps its links in a card of their own.
    func testLightsKeepTheirLinksInTheOneCard() {
        let (c, _) = simulation()
        let snapshot = c.controls
        let shown = Set(snapshot.sections.flatMap { s in s.rows.map(\.key) })
        let lights = snapshot.sections.filter { $0.page == HubPages.lights }.flatMap(\.rows)
        let cards = ControlsView.cards(HubPages.lights, rows: lights, shown: shown, clock: snapshot.clock)
        XCTAssertEqual(cards.count, 1, "one card")
        let order = cards[0].map { item -> String in
            switch item {
            case .row(let r): return r.key
            case .link(let page): return "link:" + page
            case .headlight: return ControlsPages.headlightInfo
            case .clock: return ControlsPages.clockSync
            }
        }
        // MainActivity: the read-only Headlight row heads the card, the Scooter clock row ends it.
        XCTAssertEqual(order.first, ControlsPages.headlightInfo, "\(order)")
        XCTAssertEqual(order.last, ControlsPages.clockSync, "\(order)")
        let firstLink = order.firstIndex { $0.hasPrefix("link:") }
        let sound = order.firstIndex(of: "turn_sound")
        if let firstLink, let sound {
            XCTAssertLessThan(firstLink, sound, "\(order)")
            XCTAssertGreaterThan(firstLink, order.firstIndex(of: "headlight") ?? -1, "\(order)")
        }
        let controls = snapshot.sections.filter { $0.page == HubPages.controls }.flatMap(\.rows)
        let controlCards = ControlsView.cards(HubPages.controls, rows: controls, shown: shown)
        XCTAssertGreaterThanOrEqual(controlCards.count, 2)
        XCTAssertTrue(controlCards.last!.allSatisfy { if case .link = $0 { return true } else { return false } }, "Controls' links card")
        XCTAssertFalse(controlCards.flatMap { $0 }.contains { if case .row(let r) = $0 { return r.kind == .topSpeed } else { return false } },
                       "the top speed card is drawn on its own")
    }

    /// The Scooter clock row (MainActivity's clockLine): offered and ready on the simulation; Sync goes through the gated
    /// clock write (pending, with the spinner), and the scooter's acknowledgement shows "Sent <time>" (no clock readback).
    /// Connection double only: the simulated scooter.
    func testScooterClockRowSyncsThroughTheGate() throws {
        let (c, clock) = simulation()
        let idle = try XCTUnwrap(c.controls.clock)
        XCTAssertTrue(idle.offered)
        XCTAssertTrue(idle.ready)
        XCTAssertFalse(idle.pending)
        XCTAssertNil(idle.sentWallMs)
        guard case .sent = c.syncClock() else { return XCTFail("the sync was refused") }
        XCTAssertEqual(c.controls.clock?.pending, true)
        XCTAssertNil(c.controls.clock?.sentWallMs, "not Sent while it waits")
        clock.advance(1_500)
        let sent = try XCTUnwrap(c.controls.clock)
        XCTAssertFalse(sent.pending)
        XCTAssertNotNil(sent.sentWallMs, "acknowledged: Sent <time>")
        XCTAssertNil(sent.chip)
        // While another change waits, the gate refuses a sync (BUSY) and says so; a refused sync keeps "Sent <time>"
        // (Android keeps the last acknowledgement until a sync goes out; #807 review).
        let sentAt = sent.sentWallMs
        guard case .sent = c.change("energy_recovery", to: 60) else { return XCTFail("change refused") }
        if case .sent = c.syncClock() { XCTFail("a second write while one waits") }
        XCTAssertEqual(c.controls.clock?.sentWallMs, sentAt, "a refused sync keeps Sent")
    }

    /// Option names in the shown language and Android's short words on the rows: "Scooter display units" with
    /// "Miles" or "Kilometers"; the Line and Star pages' "Pattern" and "Color".
    /// A language switch reaches the published rows when they are made again (AppModel.languageChanged publishes them
    /// at once): the lock duration's name and its warning in the new language, never the language the catalogue was
    /// first read in (#1036 r1 F08).
    func testALanguageSwitchRewordsTheControlsAndTheLockWarning() throws {
        let (c, _) = simulation()
        defer { TextCatalog.chosenLanguage = AppLanguages.english; c.publishControls() }
        let english = try XCTUnwrap(row(c, "lock_expiry"))
        XCTAssertEqual(english.label, TextCatalog.render("controls_feature_lock_expiry", language: "en"))
        XCTAssertEqual(english.explanation, TextCatalog.render("controls_feature_lock_expiry_about", language: "en"))
        TextCatalog.chosenLanguage = "de"
        c.publishControls()
        let german = try XCTUnwrap(row(c, "lock_expiry"))
        XCTAssertEqual(german.label, TextCatalog.render("controls_feature_lock_expiry", language: "de"))
        XCTAssertEqual(german.explanation, TextCatalog.render("controls_feature_lock_expiry_about", language: "de"))
        XCTAssertNotEqual(german.explanation, english.explanation)
        // What is sent is unchanged: the same choices, the same values.
        XCTAssertEqual(german.options.map(\.value), english.options.map(\.value))
    }

    func testRowsUseAndroidsShortWords() throws {
        let (c, _) = simulation()
        do {
            let units = try XCTUnwrap(row(c, "display_units"))
            XCTAssertEqual(units.rowName, "Scooter display units")
            XCTAssertTrue(["Miles", "Kilometers"].contains(units.currentText ?? ""), units.currentText ?? "nil")
            let rows = c.controls.sections.flatMap(\.rows)
            for r in rows where r.key.hasSuffix("_pattern") { XCTAssertEqual(r.rowName, "Pattern") }
            for r in rows where r.key.hasSuffix("_color") && !r.key.hasSuffix("_boost_color") { XCTAssertEqual(r.rowName, "Color") }
            XCTAssertTrue(rows.contains { $0.key.hasSuffix("_pattern") }, "the simulation has pattern rows")
        }
    }

    /// What the Line and Star lights rows draw (InlineLook, #807 review): usable while live; while another change waits
    /// (BUSY) the name is muted, the choices are disabled at half opacity and a tap does nothing, as Android's inline
    /// ControlRow; a value is never shown without its state.
    func testInlineLightRowsDrawTheirState() throws {
        let (c, _) = simulation()
        let pattern = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { $0.key.hasSuffix("_pattern") })
        let live = InlineLook(pattern)
        XCTAssertTrue(live.usable)
        XCTAssertTrue(live.tappable)
        XCTAssertEqual(live.choicesOpacity, 1)
        XCTAssertFalse(live.lineDimmed)
        XCTAssertEqual(live.sub, pattern.current == nil ? ControlsText.notReported : pattern.note)
        guard case .sent = c.change("energy_recovery", to: 60) else { return XCTFail("change refused") }
        let busyRow = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { $0.key == pattern.key })
        let busy = InlineLook(busyRow)
        XCTAssertFalse(busy.usable, "no row is usable while a change waits")
        XCTAssertFalse(busy.tappable)
        XCTAssertEqual(busy.choicesOpacity, 0.5)
        if let option = busyRow.options.first(where: { $0.value == busyRow.current }) {
            XCTAssertEqual(InlineLook.spokenValue(busyRow, option), busyRow.lastKnown ? ControlsText.lastKnownValue(option.label) : "")
        }
    }

    /// #807 r2 F02: after a disconnect an inline light row draws as Android's ControlRow.refresh does: the kept value
    /// stays chosen (displayFeatures), choices at 50% and not tappable, and the sub-line is the note, which controlNote
    /// leaves empty while the link isn't ready. Android marks nothing as last known there, so neither does the iPhone.
    func testInlineLightRowsAfterDisconnectKeepTheValueUnmarked() throws {
        let (c, clock) = simulation()
        let before = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { $0.key.hasSuffix("_pattern") })
        let kept = try XCTUnwrap(before.current, "the simulation reports a pattern")
        c.close()
        clock.advance(1_000)
        c.publishControls()
        let row = try XCTUnwrap(c.controls.sections.flatMap(\.rows).first { $0.key == before.key })
        XCTAssertEqual(row.current, kept, "the kept status's value stays chosen")
        XCTAssertFalse(row.lastKnown)
        let look = InlineLook(row)
        XCTAssertFalse(look.usable)
        XCTAssertFalse(look.tappable)
        XCTAssertFalse(look.lineDimmed)
        XCTAssertEqual(look.choicesOpacity, 0.5)
        XCTAssertNil(look.sub, "controlNote is null while the link isn't ready")
        let option = try XCTUnwrap(row.options.first { $0.value == kept })
        XCTAssertEqual(InlineLook.spokenValue(row, option), "")
    }

    /// #807 focused round F03: search's Headlight gate passes the clock row as the page does, so where the clock is the
    /// Headlight row's only companion on Lights (a real scooter not yet identified) search still lists the drawn row.
    func testTheHeadlightGateCountsTheClockRow() throws {
        let (c, _) = simulation()
        let clock = try XCTUnwrap(c.controls.clock)
        XCTAssertTrue(clock.offered, "the simulation offers clock_sync")
        var only = ControlPanel.Snapshot.empty
        only.clock = clock
        XCTAssertTrue(ControlsView.drawsHeadlight(only), "the clock row is beside it")
        XCTAssertFalse(ControlsView.drawsHeadlight(.empty), "alone, the Headlight row isn't drawn")
    }

    /// Haptics.tick and Haptics.toggle: a segmented choice ticks only on a new value; a switch's flip plays its side.
    @MainActor func testSegmentsTickAndSwitchesToggle() {
        UserDefaults.standard.set(true, forKey: "haptics_enabled")
        VoltHaptics.played = []
        var value = "mi"
        let binding = Binding(get: { value }, set: { value = $0 }).ticking()
        binding.wrappedValue = "mi"
        XCTAssertEqual(VoltHaptics.played, [], "the same choice: silent")
        binding.wrappedValue = "km"
        XCTAssertEqual(VoltHaptics.played, ["tick"])
        XCTAssertEqual(value, "km")
        VoltHaptics.toggle(true)
        VoltHaptics.toggle(false)
        XCTAssertEqual(VoltHaptics.played, ["tick", "toggle-on", "toggle-off"])
        UserDefaults.standard.set(false, forKey: "haptics_enabled")
        VoltHaptics.tick()
        XCTAssertEqual(VoltHaptics.played.count, 3, "Settings › Haptic feedback off: silent")
        UserDefaults.standard.removeObject(forKey: "haptics_enabled")
    }

    /// The top speed card's bars: Android's SignalBars heights, lit up to each speed's rank.
    func testTopSpeedBarsAreAndroids() {
        XCTAssertEqual(SignalBars.heights, [0.34, 0.58, 0.82, 1])
        XCTAssertEqual(SignalBars.bar, 3)
        XCTAssertEqual(SignalBars.gap, 2)
        let (c, _) = simulation()
        XCTAssertEqual(row(c, "maximum_speed")?.kind, .topSpeed)
        XCTAssertEqual(row(c, "maximum_speed")?.options.count, 4, "ranks 1 to 4")
        XCTAssertEqual(ControlsText.speedTitle, "Maximum speed · Sport")
    }
}
