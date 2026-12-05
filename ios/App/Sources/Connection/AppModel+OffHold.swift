// Android's off-reconnect hold (BleController.rideEndedAutomatically, applyHold, resumeReconnects, pushed): after a ride
// ended automatically with its scooter seen switched off on a live link, Volt stops reconnecting to it by itself while
// out of sight, until the rider connects, Volt is opened again, or the scooter pushes. The decisions are VoltKit's
// OffReconnectHold; this file only applies them to the connection. Nothing here sends anything to a scooter.

import Foundation
import VoltKit

extension AppModel {
    /// The ride controller's automatic end (ScooterService.autoStopRide's ble.rideEndedAutomatically).
    func rideEndedAutomatically(_ outcome: RideRecorder.StopOutcome) {
        guard let profile = outcome.profile,
              OffReconnectHold.pauses(outcome.reason, judged: powerJudged(profile), seenOff: outcome.seenOffWhileLinked) else { return }
        offHold.hold(profile)
        connection?.noteEvent("Ride ended with the scooter off or gone: reconnects paused until you connect or open Volt")
        // In sight the hold doesn't apply: leaving sight applies it (appVisible). Out of sight it applies now.
        applyOffHold()
    }

    /// BleController.powerJudged: this scooter's connection (never the simulation) was judged by ScooterPowerState.
    func powerJudged(_ profile: String) -> Bool {
        guard let c = connection, !c.isSimulated, c.scooterID?.uuidString == profile else { return false }
        return c.powerJudged
    }

    /// BleController.reconnectPaused: automatic reconnects to the active scooter are held now.
    var reconnectPaused: Bool {
        guard let id = connection?.scooterID ?? activeScooter?.id else { return false }
        return offHold.held(id.uuidString, visible: backgroundStop.visible)
    }

    /// BleController.applyHold: an attempt not yet past the owner check is closed and a waiting reconnect ends, so
    /// opening Volt connects again; a connection past the owner check stays.
    func applyOffHold() {
        guard let c = connection, !c.isSimulated, let id = c.scooterID,
              offHold.held(id.uuidString, visible: backgroundStop.visible) else { return }
        switch OffReconnectHold.drop(gattOpen: AppModel.attemptOpen(c.phase), authenticated: AppModel.passedOwnerCheck(c.phase),
                                     waiting: AppModel.waitingToReconnect(c.phase)) {
        case .closeAttempt: c.noteEvent("Reconnect attempt closed"); c.close(.offHold)
        case .stopWaiting: c.close(.offHold)
        case .none: break
        }
    }

    /// The rider connected: the hold on that scooter ends.
    func offHoldReleased(_ id: UUID) { if offHold.release(id.uuidString) { connection?.noteEvent("Reconnects resume") } }

    /// Volt opened again: every hold ends (BleController.visibility's releaseAll, with its line).
    func offHoldVoltOpened() { if offHold.releaseAll() { connection?.noteEvent("Volt opened: reconnects resume") } }

    /// The connection asks before it reopens a dropped link, and reports each push.
    func wireOffHold(_ c: ScooterConnection, _ id: UUID) {
        c.mayReconnect = { [weak self] in
            guard let self else { return true }
            return !self.offHold.held(id.uuidString, visible: self.backgroundStop.visible)
        }
        c.onPush = { [weak self, weak c] in
            if self?.offHold.release(id.uuidString) == true { c?.noteEvent("Scooter pushing again: reconnects resume") }
        }
    }

    /// Android's gatt != null: an attempt under way (connecting, the owner check, opening) or a ready link.
    static func attemptOpen(_ p: ScooterConnection.Phase) -> Bool {
        switch p {
        case .connecting, .checkingOwner, .opening, .ready: return true
        default: return false
        }
    }

    /// Android's authenticated: the owner check has passed, so the link is opening its readings or ready. A link past
    /// the owner check is never closed by the hold.
    static func passedOwnerCheck(_ p: ScooterConnection.Phase) -> Bool {
        switch p {
        case .opening, .ready: return true
        default: return false
        }
    }

    /// Android's WAITING: a dropped link's pending reconnect, a search, or a wait for Bluetooth.
    static func waitingToReconnect(_ p: ScooterConnection.Phase) -> Bool {
        switch p {
        case .reconnecting, .searching, .waitingForBluetooth: return true
        default: return false
        }
    }
}
