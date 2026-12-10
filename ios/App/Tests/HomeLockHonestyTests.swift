// Home's lock is honest (owner, Dec 10 2026): no lock control shows Locked or Unlocked before the scooter confirms. While a
// change waits (held by Home's LockTapQueue, or sent and waiting for its readback) Home's bars (Clean's, the Widgets lock
// bar and lock card, Security's) say Updating… in the confirmed state's colours, the knob on the asked side; the quick
// action and the Setting tile show it waiting too. Only a readback changes the word; every other end goes back to the
// confirmed words at once. Lock sends exactly what main sends. Through the app's connection on the simulation with a
// ManualScheduler (nothing waits on real time). Renders are written only with RENDER_DIR set (remote-test.sh --renders).

import SwiftUI
import UIKit
import XCTest
import VoltKit
@testable import Volt

final class HomeLockHonestyTests: XCTestCase {
    private func simulation() -> (ScooterConnection, ManualScheduler) {
        let clock = ManualScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: clock),
                                  scheduler: clock, saved: { nil }, keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.start()
        clock.advance(4_000)
        XCTAssertEqual(c.phase, .ready)
        return (c, clock)
    }

    private func lockFrames(_ c: ScooterConnection) -> Int {
        (c.simulationScene?.scooter.changes ?? []).filter { $0.request.feature == "lock" }.count
    }

    /// The colours a bar draws (true: locked), from the side its knob rests on (LockBarView.restingPosition).
    private func looksLocked(_ bar: ControlPanel.LockBar) -> Bool {
        LockWaitLook.looksLocked(knobLocked: bar.pendingLocks ?? (bar.state != .unlocked), bar: bar)
    }

    private var updatingTile: String { TextCatalog.string("dashboard_model_tile_updating") }

    /// A Home tap sent and waiting for its readback reads Updating… in the confirmed state's colours, the knob on the asked
    /// side, VoiceOver the confirmed state; the readback brings the new word. Both ways (locked → unlocked keeps the
    /// neutral look while waiting; unlocked → locked keeps the red one). Each tap sends exactly one lock frame.
    func testHomesLockSaysUpdatingUntilTheScooterConfirms() throws {
        let (c, clock) = simulation()
        XCTAssertEqual(c.controls.lock.state, .locked)
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        scooter.writeDelayMs = 1_000
        c.homeLockTap(false)
        XCTAssertEqual(lockFrames(c), 1, "one tap, one lock frame, at once as on main")
        var bar = DashboardState(c).lockBar
        XCTAssertTrue(bar.pending)
        XCTAssertEqual(bar.pendingLocks, false, "the knob on the asked side")
        XCTAssertEqual(bar.word, ControlsText.lockUpdating, "never Unlocked before the readback")
        XCTAssertTrue(looksLocked(bar), "the confirmed (locked) colours")
        XCTAssertFalse(LockWaitLook.looksUnlocked(bar), "the full bar's track stays the locked one")
        XCTAssertEqual(bar.accessibilityLabel, ControlsText.lockSwitchLocked, "VoiceOver: the confirmed state")
        XCTAssertNil(bar.accessibilityHint)
        XCTAssertEqual(SettingTileWords.lock(c.homeLockBar), updatingTile, "the Setting tile waits too")
        XCTAssertEqual(c.controls.lock.word, ControlsText.lockUpdating, "Security's bar (the scooter's own) too")
        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        bar = DashboardState(c).lockBar
        XCTAssertFalse(bar.pending)
        XCTAssertEqual(bar.state, .unlocked)
        XCTAssertEqual(bar.word, ControlsText.lockUnlocked, "the new word, on its readback")
        XCTAssertFalse(looksLocked(bar))
        XCTAssertTrue(LockWaitLook.looksUnlocked(bar))
        XCTAssertEqual(lockFrames(c), 1)

        c.homeLockTap(true)
        // Right after a change Home's queue may hold the tap a moment (as on main); it goes out once.
        for _ in 0..<20 where lockFrames(c) < 2 { clock.advance(100) }
        XCTAssertEqual(lockFrames(c), 2, "one more tap, one more frame")
        bar = DashboardState(c).lockBar
        XCTAssertEqual(bar.word, ControlsText.lockUpdating)
        XCTAssertFalse(looksLocked(bar), "the confirmed (unlocked) colours while Lock waits")
        XCTAssertTrue(LockWaitLook.looksUnlocked(bar))
        XCTAssertEqual(bar.pendingLocks, true)
        XCTAssertEqual(bar.accessibilityLabel, ControlsText.lockSwitchUnlocked)
        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockLocked)
        XCTAssertEqual(lockFrames(c), 2)
    }

    /// A Home tap held behind another write reads Updating… on Home's bar, the Setting tile and the quick action (their
    /// bar, homeLockBar), while the scooter's own bar (what the quick action's and Security's taps read) is unchanged, so
    /// those taps do what they did on main. It goes out once when the other write settles.
    func testAHeldHomeTapReadsUpdatingEverywhereOnHome() {
        let (c, clock) = simulation()
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting, "held")
        XCTAssertEqual(lockFrames(c), 0)
        let bar = DashboardState(c).lockBar
        XCTAssertTrue(bar.pending)
        XCTAssertEqual(bar.word, ControlsText.lockUpdating)
        XCTAssertTrue(looksLocked(bar), "the confirmed (locked) colours, knob on the unlocked side")
        XCTAssertEqual(bar.pendingLocks, false)
        XCTAssertEqual(bar.accessibilityLabel, ControlsText.lockSwitchLocked)
        XCTAssertTrue(c.homeLockBar.pending, "the quick action's spinner")
        XCTAssertEqual(c.homeLockBar.word, ControlsText.lockUpdating)
        XCTAssertEqual(SettingTileWords.lock(c.homeLockBar), updatingTile)
        XCTAssertFalse(c.controls.lock.pending, "the scooter's bar: nothing sent yet, taps elsewhere unchanged")
        for _ in 0..<6 { clock.advance(500) }
        XCTAssertEqual(lockFrames(c), 1, "sent once")
        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockUnlocked)
        XCTAssertEqual(lockFrames(c), 1)
    }

    /// Every end but a readback goes back to the confirmed words at once: a held tap's hold running out, a take-back, a
    /// refusal, no readback (the change's timeout), and a dropped link (the last-known words, never a bare Locked). Each
    /// from a fresh connection (locked, nothing in flight).
    func testEveryOtherEndGoesBackToTheConfirmedWordsAtOnce() throws {
        // Held behind another write that never ends, then the hold runs out.
        do {
            let (c, clock) = simulation()
            try XCTUnwrap(c.simulationScene?.scooter).acknowledgesChanges = false
            guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
            c.homeLockTap(false)
            XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockUpdating)
            clock.advance(LockTapQueue.holdMs + 200)
            let bar = DashboardState(c).lockBar
            XCTAssertFalse(bar.pending)
            XCTAssertEqual(bar.word, ControlsText.lockLocked, "timed out: the confirmed word")
            XCTAssertEqual(bar.note, TextCatalog.string("ble_lock_not_ready"))
            XCTAssertEqual(lockFrames(c), 0)
        }
        // Held, then taken back with a second tap.
        do {
            let (c, clock) = simulation()
            guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
            c.homeLockTap(false)
            XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockUpdating)
            c.homeLockTap(true)
            let bar = DashboardState(c).lockBar
            XCTAssertFalse(bar.pending, "taken back")
            XCTAssertEqual(bar.word, ControlsText.lockLocked)
            for _ in 0..<10 { clock.advance(500) }
            XCTAssertEqual(lockFrames(c), 0, "nothing sent")
        }
        // Sent and refused.
        do {
            let (c, clock) = simulation()
            try XCTUnwrap(c.simulationScene?.scooter).refusesChanges = 1
            c.homeLockTap(false)
            XCTAssertEqual(lockFrames(c), 1)
            XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockUpdating)
            for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
            let bar = DashboardState(c).lockBar
            XCTAssertFalse(bar.pending)
            XCTAssertEqual(bar.word, ControlsText.lockLocked, "refused: the confirmed word")
            XCTAssertNotNil(bar.note)
        }
        // Sent, no readback: the change's timeout.
        do {
            let (c, clock) = simulation()
            try XCTUnwrap(c.simulationScene?.scooter).acknowledgesChanges = false
            c.homeLockTap(false)
            XCTAssertEqual(lockFrames(c), 1)
            XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockUpdating)
            for _ in 0..<80 where c.controls.lock.pending { clock.advance(250) }
            let bar = DashboardState(c).lockBar
            XCTAssertFalse(bar.pending)
            XCTAssertNotEqual(bar.word, ControlsText.lockUnlocked, "never the asked side's word")
            XCTAssertNotEqual(bar.word, ControlsText.lockUpdating)
            XCTAssertEqual(lockFrames(c), 1)
        }
        // Held while the link drops: put back, the last-known words.
        do {
            let (c, _) = simulation()
            guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
            c.homeLockTap(false)
            XCTAssertEqual(DashboardState(c).lockBar.word, ControlsText.lockUpdating)
            c.close()
            let bar = DashboardState(c).lockBar
            XCTAssertFalse(bar.pending)
            XCTAssertNotEqual(bar.word, ControlsText.lockLocked, "offline: the last-known words, never a bare Locked")
            XCTAssertNotEqual(bar.word, ControlsText.lockUnlocked)
            XCTAssertNotEqual(bar.word, ControlsText.lockUpdating)
            XCTAssertEqual(lockFrames(c), 0)
        }
    }

    // MARK: #1066 follow-ups (F01, F02, F03)

    private func lockItem(_ c: ScooterConnection) throws -> CleanQuickItem {
        let entry = try XCTUnwrap(QuickAccessActions.find("feature:lock"))
        return CleanHomeQuickLogic.item("feature:lock", entry, connection: c, recording: false)
    }

    /// #1066 F02: while a lock change waits (a tap Home's queue holds, then the same tap sent and waiting for its readback),
    /// the Clean quick action and the Widgets Setting tile tell VoiceOver the confirmed state, then Updating, as the lock
    /// switch does; the tile still draws Updating…. Once confirmed, the new state alone.
    func testTheLockShortcutsSpeakTheConfirmedStateThenUpdating() throws {
        let (c, clock) = simulation()
        XCTAssertEqual(c.controls.lock.state, .locked)
        XCTAssertEqual(try lockItem(c).spokenState, L.locked, "idle: the state")
        XCTAssertEqual(SettingTile.spokenValue(SettingTile.lockLook(c.homeLockBar)), L.locked)
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting, "held")
        XCTAssertEqual(try lockItem(c).spokenState, "Locked, Updating", "the quick action: the confirmed state, then Updating")
        XCTAssertTrue(try lockItem(c).pending)
        let tile = SettingTile.lockLook(c.homeLockBar)
        XCTAssertEqual(tile.value, updatingTile, "the tile draws Updating…")
        XCTAssertEqual(SettingTile.spokenValue(tile), "Locked, Updating", "and says the confirmed state, then Updating")
        // Sent, waiting for its readback.
        for _ in 0..<20 where lockFrames(c) == 0 { clock.advance(250) }
        XCTAssertEqual(lockFrames(c), 1)
        if c.controls.lock.pending {
            // The bar's state as the lock switch says it (its label), then Updating.
            let spoken = SettingTileWords.confirmedLock(c.homeLockBar) + ", Updating"
            XCTAssertEqual(c.homeLockBar.accessibilityLabel, c.homeLockBar.state == .locked ? ControlsText.lockSwitchLocked : ControlsText.lockSwitchUnlocked)
            XCTAssertEqual(try lockItem(c).spokenState, spoken)
            XCTAssertEqual(SettingTile.spokenValue(SettingTile.lockLook(c.homeLockBar)), spoken)
        }
        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        XCTAssertEqual(try lockItem(c).spokenState, L.unlocked, "confirmed: the new state alone")
        XCTAssertEqual(SettingTile.spokenValue(SettingTile.lockLook(c.homeLockBar)), L.unlocked)
        XCTAssertEqual(lockFrames(c), 1)
    }

    /// #1066 F01: the lock note riding mode would float (homeShownLockNote) is none while Home's queue holds a tap, as
    /// Home's own bar shows none then; the bar's note comes back once nothing waits.
    func testNoLockNoteIsShownWhileHomesQueueHolds() throws {
        let (c, clock) = simulation()
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        scooter.refusesChanges = 1
        c.lock(false)
        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        let note = try XCTUnwrap(c.controls.lock.note, "refused: the bar's note")
        XCTAssertEqual(c.homeShownLockNote?.words, note)
        scooter.refusesChanges = nil
        scooter.acknowledgesChanges = false
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        XCTAssertEqual(c.controls.lock.note, note, "the bar's note still there")
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting, "held behind the other write")
        XCTAssertNil(DashboardState(c).lockBar.note, "Home's bar shows no note while its tap waits")
        XCTAssertNil(c.homeShownLockNote, "so none is shown to riding mode either")
        c.homeLockTap(true)
        XCTAssertFalse(c.homeLockQueue.waiting, "taken back")
        XCTAssertEqual(c.homeShownLockNote?.words, c.controls.lock.note, "nothing waits: the bar's note again")
        XCTAssertEqual(lockFrames(c), 1, "only the refused change")
    }

    /// #1066 F03: a waiting quick action's spinner is white on an on-state circle (the accent fill, which the accent text
    /// colour matches in the light theme), the accent text colour on every other circle.
    func testTheQuickActionSpinnerShowsOnAnOnCircle() {
        func rgba(_ color: Color, _ style: UIUserInterfaceStyle) -> [CGFloat] {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&r, green: &g, blue: &b, alpha: &a)
            return [r, g, b, a].map { ($0 * 255).rounded() }
        }
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertEqual(rgba(CleanQuickActions.spinnerTint(on: true), style), [255, 255, 255, 255], "white on the on-state circle")
            XCTAssertNotEqual(rgba(CleanQuickActions.spinnerTint(on: true), style), rgba(VoltPalette.accent, style))
            XCTAssertEqual(rgba(CleanQuickActions.spinnerTint(on: false), style), rgba(VoltPalette.accentText, style), "as before elsewhere")
        }
        XCTAssertEqual(rgba(VoltPalette.accentText, .light), rgba(VoltPalette.accent, .light),
                       "why: in light the old tint was the on-state fill itself")
    }

    /// #1066 F03 renders: quick actions waiting (the spinner) on on-state circles (Lock locked, Cruise on) and off-state ones
    /// (Lock unlocked, Lights), dark and light. hl-quick-pending-<scheme>.png
    // MARK: P54 R1a: what VoiceOver hears while a change waits (Android's LockWaitLook.hint)

    /// A Home tap held (unsent): the switch says the confirmed state and that a double-tap cancels it ("Electronic lock,
    /// locked. Double-tap to cancel unlocking"), Updating as its value, and a double-tap takes it back. Once it has gone
    /// out: "… Waiting for the scooter to unlock", and no tap is offered (the queue refuses it). The readback brings the
    /// usual words and hint. Disabled (Widgets edit mode), never the cancel or the wait. Both directions.
    func testTheLockSwitchSaysWhatADoubleTapDoesWhileAChangeWaits() throws {
        let (c, clock) = simulation()
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        scooter.writeDelayMs = 1_000
        var bar = c.homeLockBar
        XCTAssertEqual(bar.state, .locked)
        XCTAssertEqual(bar.waitHint, .none)
        XCTAssertEqual(bar.spokenLabel(enabled: true), ControlsText.lockSwitchLocked, "idle: the state")
        XCTAssertEqual(bar.accessibilityHint, ControlsText.lockActionUnlock)

        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockQueue.waiting)
        XCTAssertFalse(c.homeLockQueue.isSent)
        bar = c.homeLockBar
        XCTAssertEqual(bar.waitHint, .cancel)
        XCTAssertEqual(bar.spokenLabel(enabled: true), "Electronic lock, locked. Double-tap to cancel unlocking")
        XCTAssertEqual(bar.spokenLabel(enabled: false), ControlsText.lockSwitchLocked, "disabled: never the cancel")
        XCTAssertNil(bar.accessibilityHint, "the sentence says it; no second hint")
        XCTAssertEqual(LockBarGesture.tap(bar), true, "a double-tap asks for the confirmed side: the take-back")

        for _ in 0..<20 where lockFrames(c) == 0 { clock.advance(250) }
        XCTAssertEqual(lockFrames(c), 1, "sent once")
        XCTAssertTrue(c.controls.lock.pending)
        bar = c.homeLockBar
        XCTAssertEqual(bar.waitHint, .sent)
        XCTAssertEqual(bar.spokenLabel(enabled: true), "Electronic lock, locked. Waiting for the scooter to unlock")
        XCTAssertEqual(bar.spokenLabel(enabled: false), ControlsText.lockSwitchLocked, "disabled: never the wait")
        XCTAssertNil(LockBarGesture.tap(bar), "gone out: a tap does nothing until the readback")
        XCTAssertNil(bar.accessibilityHint)

        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        bar = c.homeLockBar
        XCTAssertEqual(bar.state, .unlocked)
        XCTAssertEqual(bar.waitHint, .none)
        XCTAssertEqual(bar.spokenLabel(enabled: true), ControlsText.lockSwitchUnlocked)
        XCTAssertEqual(bar.accessibilityHint, ControlsText.lockActionLock)

        // The other way, sent at once (nothing ahead of it): the wait.
        clock.advance(4_000)
        c.homeLockTap(true)
        for _ in 0..<20 where lockFrames(c) < 2 { clock.advance(100) }
        XCTAssertEqual(lockFrames(c), 2)
        bar = c.homeLockBar
        XCTAssertEqual(bar.waitHint, .sent)
        XCTAssertEqual(bar.spokenLabel(enabled: true), "Electronic lock, unlocked. Waiting for the scooter to lock")
        // Security's bar (the scooter's own, a direct send) says the same.
        XCTAssertEqual(c.controls.lock.waitHint, .sent)
        for _ in 0..<20 where c.controls.lock.pending { clock.advance(250) }
        XCTAssertEqual(c.homeLockBar.waitHint, .none)
        XCTAssertEqual(lockFrames(c), 2)
    }

    /// The held unlocked side too: "Electronic lock, unlocked. Double-tap to cancel locking".
    func testAHeldLockFromUnlockedOffersTheCancel() throws {
        let (c, clock) = simulation()
        c.homeLockTap(false)
        for _ in 0..<20 where c.controls.lock.pending || c.homeLockQueue.waiting { clock.advance(250) }
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        clock.advance(4_000)
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(true)
        XCTAssertTrue(c.homeLockQueue.waiting)
        let bar = c.homeLockBar
        XCTAssertEqual(bar.waitHint, .cancel)
        XCTAssertEqual(bar.spokenLabel(enabled: true), "Electronic lock, unlocked. Double-tap to cancel locking")
        XCTAssertEqual(LockBarGesture.tap(bar), false)
    }

    /// #1068: with no live link a waiting change's state is the last known one, never said as current: the switch says
    /// "Last known lock state: locked. Reconnect to verify." with no cancel or wait, and the quick action and Setting tile
    /// "Last known: Locked, Updating". With no state at all, no take-back is offered (the queue would refuse it).
    func testAWaitWithNoLiveLinkIsSaidAsTheLastKnownState() throws {
        let (c, _) = simulation()
        c.close()
        let stale = c.controls.lock
        XCTAssertFalse(stale.live)
        XCTAssertEqual(stale.state, .locked, "the last known state")
        let waiting = stale.holding(false)
        XCTAssertTrue(waiting.pending)
        XCTAssertEqual(waiting.waitHint, .none)
        XCTAssertEqual(waiting.spokenLabel(enabled: true), ControlsText.lockLastKnownFullLocked)
        XCTAssertEqual(SettingTileWords.lockWaitingSpoken(waiting), "Last known: Locked, Updating")
        let unknown = ControlPanel.Snapshot.empty.lock.holding(true)
        XCTAssertNil(unknown.target, "no confirmed state: no take-back drawn")
        XCTAssertNil(LockBarGesture.tap(unknown))
        XCTAssertEqual(unknown.waitHint, .none)
        XCTAssertEqual(unknown.spokenLabel(enabled: true), ControlsText.lockSwitchUnavailable)
        XCTAssertEqual(SettingTileWords.lockWaitingSpoken(unknown), L.noReading + ", Updating", "the dash, never a guessed state")
    }

    /// What VoiceOver reads from the hosted switch (the SwiftUI accessibility tree VoiceOver walks), on Clean's compact
    /// bar and the full switch: an unsent hold offers the cancel, a sent one the wait, both with Updating as the value
    /// and no second hint; disabled (Widgets edit mode), the plain state; idle, the state with its action.
    @MainActor func testVoiceOverReadsTheWaitFromTheHostedSwitch() throws {
        let (c, clock) = simulation()
        try XCTUnwrap(c.simulationScene?.scooter).writeDelayMs = 1_000
        let idle = c.homeLockBar
        guard case .sent = c.change("charge_limit", to: 90) else { return XCTFail("charge limit refused") }
        c.homeLockTap(false)
        let held = c.homeLockBar
        for _ in 0..<20 where lockFrames(c) == 0 { clock.advance(250) }
        let sent = c.homeLockBar
        XCTAssertEqual(held.waitHint, .cancel)
        XCTAssertEqual(sent.waitHint, .sent)
        let cancel = "Electronic lock, locked. Double-tap to cancel unlocking"
        let wait = "Electronic lock, locked. Waiting for the scooter to unlock"
        let cases: [(ControlPanel.LockBar, Bool, Bool, String, String, String)] = [
            (idle, true, true, ControlsText.lockSwitchLocked, "", ControlsText.lockActionUnlock),
            (held, true, true, cancel, "Updating", ""),
            (held, false, true, cancel, "Updating", ""),
            (sent, true, true, wait, "Updating", ""),
            (sent, false, true, wait, "Updating", ""),
            (held, false, false, ControlsText.lockSwitchLocked, "Updating", ""),
            (sent, true, false, ControlsText.lockSwitchLocked, "Updating", ""),
        ]
        for (bar, compact, enabled, label, value, hint) in cases {
            let read = try XCTUnwrap(hostedLock(bar, compact: compact, enabled: enabled), "the switch's element")
            let what = "compact \(compact), enabled \(enabled), \(bar.waitHint)"
            XCTAssertEqual(read.label, label, what)
            XCTAssertEqual(read.value, value, what)
            XCTAssertEqual(read.hint, hint, what)
        }
    }

    /// The lock switch hosted in a window, as VoiceOver reads it: its element's label, value and hint.
    @MainActor private func hostedLock(_ bar: ControlPanel.LockBar, compact: Bool, enabled: Bool) -> (label: String, value: String, hint: String)? {
        let view = LockBarView(bar: bar, connect: nil, toggle: { _ in }, compact: compact).disabled(!enabled).padding(16)
        let host = UIHostingController(rootView: view)
        let window = PageHeaderRenderTests.sceneWindow(width: 375, height: 200)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        return withAccessibility {
            let end = Date().addingTimeInterval(0.5)
            while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            let found = elements(window).filter { $0.isAccessibilityElement && ($0.accessibilityLabel ?? "").hasPrefix("Electronic lock") }
            guard found.count == 1, let e = found.first else { return nil }
            return (e.accessibilityLabel ?? "", e.accessibilityValue ?? "", e.accessibilityHint ?? "")
        }
    }

    /// Every accessibility element under `root`, depth first (CompareChooserTests' walk).
    private func elements(_ root: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 60 else { return [] }
        var out: [NSObject] = [root]
        if let list = root.accessibilityElements as? [NSObject] {
            for e in list where e !== root { out += elements(e, depth: depth + 1) }
        } else if let view = root as? UIView {
            for s in view.subviews { out += elements(s, depth: depth + 1) }
        }
        return out
    }

    /// The app's accessibility on for the body (as VoiceOver turns it on), so SwiftUI builds its tree.
    private func withAccessibility<T>(_ body: () throws -> T) rethrows -> T {
        typealias Set = @convention(c) (UInt8) -> Void
        typealias Get = @convention(c) () -> UInt8
        guard let lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let setter = dlsym(lib, "_AXSApplicationAccessibilitySetEnabled"),
              let getter = dlsym(lib, "_AXSApplicationAccessibilityEnabled") else { return try body() }
        let set = unsafeBitCast(setter, to: Set.self)
        let was: UInt8 = unsafeBitCast(getter, to: Get.self)()
        set(1)
        defer { set(was) }
        return try body()
    }

    /// P54 R1a renders (RENDER_DIR): Clean Home's bar, the Widgets lock card and Security's switch while Unlock waits
    /// (Updating…, the confirmed colours) and confirmed, at 375 and 393 pt, default / xxxLarge / AX5, light and dark; and
    /// the full switch's speed trail behind its knob mid-settle (the trail seeded 30 ms back at the other end).
    @MainActor func testTheR1aLockRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        let (c, clock) = simulation()
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        let sizes: [(DynamicTypeSize, UIContentSizeCategory, String)] = [(.large, .large, "default"),
            (.xxxLarge, .extraExtraExtraLarge, "xxxl"), (.accessibility5, .accessibilityExtraExtraExtraLarge, "ax5")]
        func shoot(_ state: String) throws {
            for width: CGFloat in [375, 393] {
                for scheme in [ColorScheme.light, .dark] {
                    for (type, category, tag) in sizes {
                        let name = "r1a-\(state)-w\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)"
                        let bar = c.homeLockBar
                        let page = VStack(alignment: .leading, spacing: 16) {
                            LockBarView(bar: bar, connect: nil, toggle: { _ in }, compact: true)
                            LockCardHarness(connection: c)
                        }
                        .padding(.top, 16)
                        .background(VoltPalette.background)
                        .environment(\.dynamicTypeSize, type)
                        try write(draw(page, width: width, height: type.isAccessibilitySize ? 900 : 560, scheme: scheme, category: category),
                                  out, name)
                    }
                }
            }
        }
        scooter.acknowledgesChanges = false
        c.homeLockTap(false)
        XCTAssertTrue(c.homeLockBar.pending)
        try shoot("waiting")
        for _ in 0..<80 where c.controls.lock.pending { clock.advance(250) }
        scooter.acknowledgesChanges = true
        for _ in 0..<40 where c.phase != .ready || c.controls.busy { clock.advance(500) }
        clock.advance(4_000)
        c.homeLockTap(false)
        for _ in 0..<40 where c.homeLockQueue.waiting || c.controls.lock.pending { clock.advance(250) }
        XCTAssertEqual(c.controls.lock.state, .unlocked)
        try shoot("confirmed")
        // The trail: the knob settling from the unlocked end to the locked one, 30 ms in.
        for scheme in [ColorScheme.light, .dark] {
            for (locked, tag) in [(true, "tolocked"), (false, "tounlocked")] {
                let geometry = LockSliderGeometry(width: 343, height: 58, maximumDiameter: 58, inset: 5)
                let box = LockTrailBox()
                box.nowMs = { 10_000 }
                box.trail.record(locked ? 0 : 1, 10_000 - 30)
                let fill: Color = locked ? (scheme == .dark ? .white : VoltPalette.text) : VoltPalette.accent
                let thumb = ZStack(alignment: .leading) {
                    Capsule().fill(VoltPalette.surface)
                    Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1)
                    FullLockThumb(geometry: geometry, position: locked ? 0.75 : 0.25, size: CGSize(width: 343, height: 58), available: true,
                                  ink: fill, trail: box, motion: true, knob: Circle().fill(fill))
                }
                .frame(width: 343, height: 58)
                .padding(16)
                .background(VoltPalette.background)
                try write(draw(thumb, width: 375, height: 120, scheme: scheme, category: .large), out,
                          "r1a-trail-\(tag)-\(scheme == .dark ? "dark" : "light")")
            }
        }
    }

    @MainActor private func draw<V: View>(_ view: V, width: CGFloat, height: CGFloat, scheme: ColorScheme, category: UIContentSizeCategory) -> UIImage {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = category
        let window = PageHeaderRenderTests.sceneWindow(width: width, height: height)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.3)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }

    @MainActor func testTheQuickActionSpinnerRenders() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        let catalog = QuickAccessActions.catalog()
        func entry(_ key: String) throws -> QuickAccessActions.Entry { try XCTUnwrap(catalog.first { $0.featureKey == key }, key) }
        let on = QuickActionLayout.State(look: .on, dimmed: false, open: false)
        let off = QuickActionLayout.State(look: .off, dimmed: false, open: false)
        let items = [
            CleanQuickItem(id: "lock-on", entry: try entry("lock"), state: QuickActionLayout.lock(1, live: true), pending: true, spokenState: nil),
            CleanQuickItem(id: "cruise-on", entry: try entry("cruise_control"), state: on, pending: true, spokenState: nil),
            CleanQuickItem(id: "lock-off", entry: try entry("lock"), state: QuickActionLayout.lock(0, live: true), pending: true, spokenState: nil),
            CleanQuickItem(id: "light-off", entry: try XCTUnwrap(catalog.first { $0.id == "lights" }), state: off, pending: true, spokenState: nil),
        ]
        for scheme in [ColorScheme.dark, .light] {
            let view = CleanQuickActions(items: items, tap: { _ in }).padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(VoltPalette.background)
            try write(draw(view, width: 375, height: 140, scheme: scheme, type: .large), out,
                      "hl-quick-pending-\(scheme == .dark ? "dark" : "light")")
        }
    }

    // MARK: renders

    /// Home's lock waiting (Updating…), confirmed, refused and timed out (no readback), on Clean Home, Widgets Home (its
    /// lock bar) and the lock card's full bar (Widgets' lock card and Security's bar), at 320, 375 and 440 pt, dark and
    /// light, default and the largest text. hl-<scene>-<state>-w<width>-<scheme>-<text>.png
    @MainActor func testTheLockStatesRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["RENDER_DIR"] else { throw XCTSkip("RENDER_DIR not set") }
        let out = URL(fileURLWithPath: dir)
        for width: CGFloat in [320, 375, 440] {
            for scheme in [ColorScheme.dark, .light] {
                for (type, tag) in [(DynamicTypeSize.large, "default"), (.accessibility5, "largest")] {
                    try renderStates(width: width, scheme: scheme, type: type,
                                     name: "w\(Int(width))-\(scheme == .dark ? "dark" : "light")-\(tag)", out: out)
                }
            }
        }
    }

    @MainActor private func renderStates(width: CGFloat, scheme: ColorScheme, type: DynamicTypeSize, name: String, out: URL) throws {
        let suite = "volt-home-lock-renders-\(UUID().uuidString)"
        let clock = ManualScheduler()
        let model = AppModel(storage: InMemoryScooterListStorage(), secrets: InMemorySecretBackend(), settings: UserDefaults(suiteName: suite)!,
                             makeScheduler: { clock }, policyClock: clock)
        defer { model.connection?.close(); UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let c = model.startSimulation(charge: SimulationScene.Charge(pluggedIn: false))
        clock.advance(6_000)
        let scooter = try XCTUnwrap(c.simulationScene?.scooter)
        func shoot(_ state: String) throws {
            for (scene, widgets) in [("clean", false), ("widgets", true)] {
                model.setWidgetsHome(widgets)
                let page = NavigationStack { HomeScreen() }
                    .environmentObject(model).environmentObject(model.bluetooth).environmentObject(Router())
                    .environment(\.dynamicTypeSize, type)
                try write(draw(page, width: width, height: 1_400, scheme: scheme, type: type), out, "hl-\(scene)-\(state)-\(name)")
            }
            try write(draw(LockCardHarness(connection: c).environment(\.dynamicTypeSize, type), width: width, height: 420, scheme: scheme,
                           type: type), out, "hl-card-\(state)-\(name)")
        }
        // Waiting: Unlock sent, its readback held back.
        scooter.acknowledgesChanges = false
        c.homeLockTap(false)
        XCTAssertTrue(DashboardState(c).lockBar.pending)
        try shoot("waiting")
        // Timed out: no readback.
        for _ in 0..<80 where c.controls.lock.pending { clock.advance(250) }
        XCTAssertFalse(DashboardState(c).lockBar.pending)
        try shoot("timedout")
        scooter.acknowledgesChanges = true
        for _ in 0..<40 where c.phase != .ready || c.controls.busy { clock.advance(500) }
        // Refused.
        scooter.refusesChanges = 1
        c.homeLockTap(c.controls.lock.state != .locked)
        for _ in 0..<40 where c.homeLockQueue.waiting || c.controls.lock.pending { clock.advance(250) }
        XCTAssertFalse(DashboardState(c).lockBar.pending)
        try shoot("refused")
        scooter.refusesChanges = nil
        // Confirmed: the readback of the change.
        clock.advance(4_000)
        c.homeLockTap(c.controls.lock.state != .locked)
        for _ in 0..<40 where c.homeLockQueue.waiting || c.controls.lock.pending { clock.advance(250) }
        XCTAssertFalse(DashboardState(c).lockBar.pending)
        try shoot("confirmed")
    }

    private func write(_ image: UIImage, _ dir: URL, _ name: String) throws {
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent(name + ".png"))
    }

    @MainActor private func draw<V: View>(_ view: V, width: CGFloat, height: CGFloat, scheme: ColorScheme, type: DynamicTypeSize) -> UIImage {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        host.traitOverrides.preferredContentSizeCategory = type == .large ? .large : .accessibilityExtraExtraExtraLarge
        let window = PageHeaderRenderTests.sceneWindow(width: width, height: height)
        window.overrideUserInterfaceStyle = host.overrideUserInterfaceStyle
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        let end = Date().addingTimeInterval(0.8)
        while Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format).image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        window.isHidden = true
        window.rootViewController = nil
        return image
    }
}

/// The full bar as Widgets' lock card draws it (its heading word over the slider; WidgetCard "lock") and as Security's
/// bar draws it (the word inside), for the renders.
private struct LockCardHarness: View {
    @ObservedObject var connection: ScooterConnection
    var body: some View {
        let bar = DashboardState(connection).lockBar
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                Text(bar.word).font(VoltTypeSpec(.bold, 15, .headline).font).foregroundStyle(VoltPalette.text).lineLimit(1)
                LockBarView(bar: bar, connect: nil, toggle: { _ in }, wordInside: false)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.surface))
            LockBarView(bar: connection.controls.lock, connect: nil, toggle: { _ in })
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(VoltPalette.background)
    }
}
