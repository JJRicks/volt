// Home's Find it nearby (FindNearby.offerHome, entry A): the tally of failed attempts at the saved address
// (FindNearby.Timeouts, fed as BleController feeds it), each stay on Home (MainActivity.watchHome), and whether Home
// offers the card now (BleController.findNearbyOffered with ScooterService's recording).

import SwiftUI
import VoltKit

extension AppModel {
    /// Feeds the tally from this scooter's connection: each attempt, each failed one (with the saved address it is
    /// compared to) and each connection that reached ready.
    func wireFindTally(_ c: ScooterConnection, _ id: UUID) {
        let profile = id.uuidString
        // BleController.findNearbyOffered's timeouts.active: another scooter's connection starts the tally again.
        changeTally { $0.active(profile) }
        c.onAttempt = { [weak self] attempt in
            guard let self else { return }
            let savedMac = self.saved.first { $0.id == id }?.hardwareAddress
            self.changeTally { t in
                switch attempt {
                case .began: t.attempt(profile)
                case .failed(let reason, let neverConnected, let address):
                    t.failed(profile, attemptMac: address, savedMac: savedMac, reason: reason, neverConnected: neverConnected)
                case .ready: t.connected()
                }
            }
        }
    }

    /// Home is (true) or is no longer (false) the page shown with Volt in front (BleController.homeShown): only attempts
    /// begun and ended in one such stay count for the card.
    func homeShown(_ shown: Bool) { changeTally { $0.home(shown) } }

    /// Publishes only a real change, so a refresh telling it the same thing redraws nothing.
    private func changeTally(_ change: (inout FindNearby.Timeouts) -> Void) {
        var t = findTimeouts
        change(&t)
        if t != findTimeouts { findTimeouts = t }
    }

    /// Whether Home offers Find it nearby now (BleController.findNearbyOffered): a saved scooter with an address and a
    /// serial that Volt is trying to reach, two failed attempts at its saved address in this stay on Home, and nothing
    /// else going on (not connected, no link up at the saved address, no simulation, no recording, no change in flight;
    /// recording is BleController's flag: a ride, a charge recording or a measuring hold). A link that came up counts as
    /// connected (BleController.answeringAt: the link at the saved address, MTU asked for, while its services are still
    /// being discovered too), so a card drawn before the scooter answered is stale.
    /// BleController.answeringAt(p.mac): a link up (or the owner check) at the saved address. Find it nearby's pick is a
    /// link at another address, so it never counts (#863 r1).
    static func answeringAtSaved(linkIsUp: Bool, phase: ScooterConnection.Phase, findPick: UUID?) -> Bool {
        findPick == nil && (linkIsUp || phase == .checkingOwner)
    }

    /// The card's `connected() || answeringAt(p.mac)`: BleController.connected() is an authenticated link at any address
    /// (gatt != null && authenticated), so ready and the opening count for a find pick too (#873 r1); only the link and
    /// the owner check before it are tied to the saved address.
    static func connectedForFind(linkIsUp: Bool, phase: ScooterConnection.Phase, findPick: UUID?) -> Bool {
        phase == .ready || phase == .opening || answeringAtSaved(linkIsUp: linkIsUp, phase: phase, findPick: findPick)
    }

    func homeFindOffered() -> Bool {
        guard let s = activeScooter, let c = connection, c.scooterID == s.id else { return false }
        let wanted = ScooterConnection.trying(c.phase)
        let connected = AppModel.connectedForFind(linkIsUp: c.linkIsUp, phase: c.phase, findPick: c.findPick)
        return FindNearby.offerHome(savedMac: s.hardwareAddress, savedSerial: s.serial, wanted: wanted,
                                    stuck: findTimeouts.stuckOnHome(s.id.uuidString), connected: connected,
                                    simulating: c.isSimulated, recording: checkBlockedByRecording, pending: c.session?.pendingChange != nil)
    }
}

#if DEBUG
extension AppModel {
    /// The find renders' card (home-find-nearby, home-find-nearby-sheet): shown from the scene's name for the saved
    /// scooter until the render's own scooter is connected, then gone, as the app's card goes (connectedForFind;
    /// #938 F03).
    func renderFindCard(_ screen: String?) -> Bool {
        guard screen == "home-find-nearby" || screen == "home-find-nearby-sheet", activeScooter != nil else { return false }
        guard let c = connection else { return true }
        return !AppModel.connectedForFind(linkIsUp: c.linkIsUp, phase: c.phase, findPick: c.findPick)
    }
}
#endif

/// MainActivity.watchHome: Home is the page shown (nothing pushed over it, no riding mode, a saved scooter's Home rather
/// than setup's Welcome) while Volt is in front. Any change of that starts a new stay.
struct HomeStayWatch: ViewModifier {
    let path: [Route]
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var riding = RidingHost.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let shown = HomeStayWatch.shown(path: path, active: scenePhase == .active, riding: riding.model != nil,
                                        scooter: model.activeScooter != nil || model.connection?.isSimulated == true)
        content.onChange(of: shown, initial: true) { _, now in model.homeShown(now) }
    }

    static func shown(path: [Route], active: Bool, riding: Bool, scooter: Bool) -> Bool {
        path.isEmpty && active && !riding && scooter
    }
}
