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
        XCTAssertEqual(c.homeLockBar.word, ControlsText.lockUpdating, "and its spoken state")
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
