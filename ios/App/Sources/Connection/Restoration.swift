// Bluetooth state restoration's app side (iPhone only; VoltKit's Restoration.swift holds the decisions).
//
// At launch, once Bluetooth is allowed, the app's one central is made with a fixed restore identifier (BluetoothHub)
// before anything else touches Bluetooth. If iOS ended Volt out of sight while it held the scooter (a pending connect, or
// a connected link with its status notifications on), iOS keeps those and relaunches Volt in the background at the
// scooter's next event; the central's willRestoreState hands the peripherals back and `relaunched` runs:
//
// 1. the ride library opens without warming the recent rides (iOS gives a background launch about ten seconds), and an
//    unfinished ride is recovered by RideController's own recovery, as at any launch;
// 2. Relaunch.plan: the active scooter's restored peripheral is taken back by its connection (the same key boundary
//    and owner check as any connect); any other restored peripheral is let go, with no key offered; with nothing
//    restored, Volt connects only by Android's applyWorkPolicy (a recording ride, or the Background connection);
// 3. Volt counts as having left the screen: the ten-second stop is armed unless WorkReasons or the Background connection
//    keep the link, exactly as after leaving Volt.
//
// A Keychain that can't be read yet (before the first unlock after a restart: iOS doesn't relaunch before it anyway)
// never reads as "no key": the owner check waits for protectedDataDidBecomeAvailable.

import Foundation
import UIKit
import VoltKit

final class RestorationHost {
    private weak var model: AppModel?
    /// Relaunches this process handled (one at most: iOS restores once, at launch).
    private(set) var relaunches = 0
    /// The last relaunch's plan (tests, the wake log).
    private(set) var lastPlan: Relaunch.Plan?
    /// Lets a restored peripheral go (the hub cancels its connection). Tests record it.
    var releaseRestored: (UUID) -> Void
    /// Whether Volt runs out of sight now (UIApplication's state). Tests set it.
    var isBackground: () -> Bool = { UIApplication.shared.applicationState == .background }
    /// The background time the ten-second stop runs in (the scene isn't connected in a background launch, so RootView
    /// never set it). Tests: nil (their scheduler runs the timer).
    var backgroundTime: ((_ expired: @escaping () -> Void) -> (() -> Void)?)? = VoltApp.holdBackgroundTime
    /// Each handled relaunch: what was restored and the plan (the DEBUG wake log writes it).
    var onRelaunch: ((_ restored: [UUID], _ plan: Relaunch.Plan) -> Void)?
    private var unlockWatch: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
        let hub = model.bluetooth
        releaseRestored = { [weak hub] id in hub?.release(id) }
        // The phone unlocked: a promotion the locked Keychain left open finishes, and an owner check that waited for
        // the Keychain goes out.
        unlockWatch = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification,
                                                             object: nil, queue: .main) { [weak model] _ in
            model?.finishPromotions()
            model?.connection?.keyBecameReadable()
        }
    }

    deinit { if let unlockWatch { NotificationCenter.default.removeObserver(unlockWatch) } }

    /// The app's launch: the central now (when Bluetooth is allowed), so iOS can hand back what it kept for Volt.
    func startAtLaunch() {
        guard let model else { return }
        model.bluetooth.onRestored = { [weak self] restored, linked in self?.relaunched(restored: restored, linked: linked) }
        model.bluetooth.startAtLaunch()
    }

    /// iOS relaunched Volt for Bluetooth and restored these peripherals (possibly none); `linked`: those still
    /// connected when restored (the rest were pending connects).
    func relaunched(restored: [UUID], linked: Set<UUID> = []) {
        guard let model else { return }
        relaunches += 1
        if isBackground(), model.holdBackgroundTime == nil { model.holdBackgroundTime = backgroundTime }
        // The rider's Disconnects or Cancels so far: one made while the library opens wins over the plan's connect.
        let disconnects = model.riderDisconnects
        // The library opens first (an unfinished ride recovered, as at any launch); nothing slow on this path.
        model.rides.open(warmRecent: false) { [weak self] in self?.decide(restored, linked: linked, disconnectsAtRelaunch: disconnects) }
    }

    private func decide(_ restored: [UUID], linked: Set<UUID>, disconnectsAtRelaunch: Int64) {
        guard let model else { return }
        // A charge-end hold the ended process had keeps the link taken back to the end of its minute (#742 F04).
        model.rides.restoreChargeEndHold()
        // Read now, not at the relaunch: the rider may have opened Volt while the library opened.
        let background = isBackground()
        let active = model.activeScooter
        let key = active.map { model.keys.keyStateForOwnerCheck($0.id) } ?? .absent
        let facts = Relaunch.Facts(restored: restored, activePeripheral: active?.peripheralID, key: key,
                                   recording: model.rides.recording, backgroundConnection: model.backgroundConnection,
                                   autoConnect: model.autoConnect)
        let plan = Relaunch.plan(facts)
        lastPlan = plan
        for id in plan.release { releaseRestored(id) }
        let riderActed = model.riderDisconnects != disconnectsAtRelaunch
        let connects = plan.connect && model.connection?.isSimulated != true && !riderActed
        // The connection the rider's manual stop held auto-record on is still there (taken back while connected, not a
        // pending connect or a policy connect): so is the hold. Anything else is a new connection, as on Android: none.
        if connects, let active, let adopted = plan.adopt, linked.contains(adopted) {
            model.rides.restoreRiderHold(for: active.id.uuidString)
        } else {
            model.rides.forgetRiderHold()
        }
        if connects, let active { model.connect(active.id) }
        // Out of sight: as after leaving Volt (the ten-second stop unless something keeps the link).
        if background { model.appVisible(false) }
        onRelaunch?(restored, plan)
    }
}

/// The app delegate, for the launch itself (didFinishLaunching runs before any scene, in a background relaunch too):
/// the one central is made there, after the model, before anything else touches Bluetooth.
final class VoltAppDelegate: NSObject, UIApplicationDelegate {
    /// The model VoltApp made (VoltApp.init runs first, after the backup restore's own launch recovery).
    static var model: AppModel?
    /// Whether launch recovery finished (AppBackupHost.launch). If it needs the owner, the stores stay closed and
    /// nothing is restored: no central, no relaunch work.
    static var recovered: () -> Bool = { AppBackupHost.recoveryError == nil }

    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        guard let model = VoltAppDelegate.model, VoltAppDelegate.recovered() else { return true }
        // Not a Bluetooth relaunch: a new connection, so the rider's auto-record hold from an earlier one goes.
        if options?[.bluetoothCentrals] == nil { model.rides.forgetRiderHold() }
        #if DEBUG
        if RenderSetup.current != nil { return true } // renders never touch Bluetooth
        // iOS names the centrals it is restoring (bluetoothCentrals) when it relaunched Volt for them.
        RestorationDebug.launched(model, forBluetooth: options?[.bluetoothCentrals] != nil, state: application.applicationState)
        #endif
        model.restoration.startAtLaunch()
        return true
    }
}
