// Release this scooter, app side (MoreScreen.releaseReady, releaseScooter, releaseEnded; ScooterService.releaseScooter;
// BleController's release holds; MainActivity's held-release sheet).
//
// Offered for an owner scooter (every iPhone profile is the owner's). It needs this scooter connected (not the
// simulation), parked, with no recording and no change waiting: Session's RELEASE gate decides and says why in Android's
// words. The iPhone adds one rule (the owner's no-lockout rule): a release that works removes the scooter and its owner
// key, so the key must be in a saved backup first, as Forget needs (KeyBackups), and a pending new key must not be at
// risk. A confirmed release removes the scooter at once; one sent but unconfirmed keeps it and holds every automatic
// reconnect (ReleaseHolds, saved on this phone, never in a backup) until the owner answers the held sheet: Remove from
// Volt (Forget, with its backup rule) or Reconnect.

import Combine
import Foundation
import UIKit
import VoltKit

extension AppModel {
    /// The holds as saved in app_settings (release_held, release_owed).
    func makeReleaseHolds() -> ReleaseHolds {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        let held = prefs.get(PrefsRegistry.App.releaseHeld).map { Array($0).sorted() }
        let owed = prefs.get(PrefsRegistry.App.releaseOwed).map { Array($0).sorted() }
        return ReleaseHolds(savedHeld: held, savedOwed: owed) { held, owed in
            _ = prefs.set(PrefsRegistry.App.releaseHeld, Set(held))
            _ = prefs.set(PrefsRegistry.App.releaseOwed, Set(owed))
        }
    }

    /// Why Release can't start for this scooter now (MoreScreen.releaseReady and the iPhone's backup rule), or nil.
    func releaseRefusal(_ id: UUID) -> String? {
        // MoreScreen.canChangeScooter: while a ride records (or the library starts), its own words.
        if let why = scooterChangeUnavailable() { return why }
        // An automatic ride start under way (its library read): Release waits for it, so the two never cross (#761 r2 F04).
        if rides.autoStartUnderWay { return TextCatalog.string("ble_wait_current_change") }
        guard let c = connection, c.scooterID == id, !c.isSimulated, c.phase == .ready, let s = c.session else {
            return SecurityText.releaseConnectFirst
        }
        // The gate's RECORDING (BleController.recording): a ride recording on this link.
        s.recording = rides.recording
        let decision = s.releaseDecision
        if !decision.available { return Session.refusalNotice(MutationGate.Request(.release, OwnerRelease.KEY, 1, .user), decision, warning: 0) }
        return nil
    }

    /// The iPhone's no-lockout rule for Release: a saved backup holds this scooter's owner key, and no pending new key
    /// waits unsaved. Checked when the sheet opens and again at the tap.
    func releaseKeySafe(_ id: UUID) -> Bool {
        (!keys.hasKey(for: id) || backupHoldsKeys(id)) && !pendingKeyAtRisk(id)
    }

    /// Sends the release (the sheet's Release). `done` hears the outcome once; the words for it are releaseWords.
    func release(_ id: UUID, done: @escaping (OwnerRelease.Outcome) -> Void) {
        if let why = releaseRefusal(id) { connection?.securityMessage = why; DispatchQueue.main.async { done(.NOT_SENT) }; return }
        guard releaseKeySafe(id), let c = connection else { DispatchQueue.main.async { done(.NOT_SENT) }; return }
        c.releaseOwner { [weak self] outcome in
            // The outcome is known (its own alert, or the held sheet): a "Releasing…" still waiting behind a sheet would
            // only arrive stale, after the answer, and one already up would stay over the answer for its 3.5 s.
            MainActor.assumeIsolated {
                HeldSecurityNotice.shared.withdraw(SecurityText.releasing)
                AppModel.live(self)?.rides.withdrawMessage(SecurityText.releasing)
            }
            done(outcome)
        }
    }

    /// MoreScreen.releaseEnded's words for an outcome (the held sheet speaks for NOT_CONFIRMED).
    static func releaseWords(_ outcome: OwnerRelease.Outcome) -> String? {
        switch outcome {
        case .RELEASED: return SecurityText.released
        case .REJECTED: return SecurityText.releaseRefused
        case .NOT_CONFIRMED: return nil
        case .NOT_SENT: return SecurityText.releaseNotSent
        }
    }

    /// The connection's release wiring (makeConnection).
    func wireRelease(_ c: ScooterConnection, _ id: UUID) {
        c.onReleased = { [weak self] in self?.forgetReleased(id) }
        c.onReleaseHeld = { [weak self] in self?.releaseHolds.ended(id.uuidString, releaseSent: true); self?.objectWillChange.send() }
        c.releaseHeld = { [weak self] in self?.releaseHeld(id) ?? false }
        c.onReleaseWaiting = { [weak self] waiting in self?.rides.releaseWaitingChanged(waiting) }
        wireSecurityNotices(c)
        // No automatic reconnect reaches a held scooter (BleController.heldBack, retries).
        let earlier = c.mayReconnect
        c.mayReconnect = { [weak self] in !(self?.releaseHolds.held(id.uuidString) ?? false) && earlier() }
    }

    /// A confirmed release: the scooter forgot its owner key, so Volt forgets the scooter (ScooterService.forgetProfile).
    /// The key's backup was saved before the release was sent (releaseKeySafe).
    private func forgetReleased(_ id: UUID) {
        if connection?.scooterID == id { dropConnection() }
        try? keys.remove(for: id)
        LastKnownStore(defaults: settings).remove(id)
        KeyTie.forget(defaults: settings, id.uuidString) // the identifier and address kept beside its key's tie (#869 r1)
        maintenance.forget(id)
        odometerCarry.forget(id.uuidString, serial: store.scooter(id)?.serial)
        store.remove(id)
        releaseHolds.prune(store.scooters.map(\.id.uuidString))
    }

    /// Every Security message (a PIN or proximity outcome, a refusal, Release's words) goes to the app's message line as
    /// it arrives, as Android's toast does, so one that lands after the rider left the Security page is still seen. The
    /// line draws under a sheet, so one that arrives while a sheet is up waits for it to close (HeldSecurityNotice).
    func wireSecurityNotices(_ c: ScooterConnection) {
        c.securityWatch = c.$securityMessage.compactMap { $0 }.sink { [weak self] text in
            // The connection publishes on the main thread (its words come from its own main-thread work).
            MainActor.assumeIsolated {
                // "Releasing…" arrives while the Release sheet is still closing (one tap closes it and sends), so it waits
                // like every outcome; Release's outcome withdraws it if it comes first (#761 r3).
                HeldSecurityNotice.shared.show(text) { [weak self] words in
                    // The ride controller is found when the words are shown: a backup's restart may have replaced the
                    // model meanwhile (#761 r2 F01).
                    guard let rides = AppModel.live(self)?.rides else { return }
                    SecuritySection.announce(words, rides)
                }
            }
        }
    }

    /// A ride can't start while Release waits for the scooter's reply: a release that works ends the link and removes
    /// the scooter, so the ride would end with it.
    func releaseRideGate() -> String? {
        releaseWaiting ? TextCatalog.string("ble_wait_current_change") : nil
    }

    /// Release this scooter was sent and waits for the scooter's reply: no ride or charge recording starts (by hand or
    /// automatically) until it ends.
    var releaseWaiting: Bool { connection?.releaseDone != nil }

    /// This scooter's release went out unconfirmed: no connection reaches it until the owner chooses.
    func releaseHeld(_ id: UUID) -> Bool { releaseHolds.held(id.uuidString) }

    /// The held release whose question is owed, if any (BleController.releaseAsk).
    var releaseOwed: UUID? {
        releaseHolds.prune(store.scooters.map(\.id.uuidString))
        return releaseHolds.owed(store.scooters.map(\.id.uuidString)).flatMap(UUID.init(uuidString:))
    }

    /// The owner answered the held sheet (closed it, or picked an action): the hold stays.
    func releaseAsked(_ id: UUID) {
        releaseHolds.asked(id.uuidString)
        objectWillChange.send()
    }

    /// Reconnect: the hold ends, and the scooter connects when it's the current one (MainActivity.reconnectHeldRelease).
    func reconnectHeldRelease(_ id: UUID) {
        releaseHolds.asked(id.uuidString)
        releaseHolds.end(id.uuidString)
        objectWillChange.send()
        if activeScooter?.id == id { connect(id) }
    }
}

extension AppModel {
    /// The model words should reach now: this one while it runs, else the one Back up & restore's restart made (the old
    /// one stopped when the page opened).
    static func live(_ model: AppModel?) -> AppModel? {
        if let model, !model.stoppedForBackup { return model }
        return AppSession.current?.model
    }
}

/// A Security outcome that arrives while a sheet is up waits until none is (#761 r1 F01): the app's message line draws
/// under presented sheets and clears after 3.5 s, so it would go unseen. The newest one waiting is the one shown, except
/// that progress ("Releasing…") never replaces an outcome waiting; Release's outcome withdraws a "Releasing…" still
/// waiting behind the closing Release sheet.
@MainActor
final class HeldSecurityNotice {
    static let shared = HeldSecurityNotice()
    /// Whether a sheet is up over what shows the message line: over the app, or over riding mode's cover, which has its
    /// own line (#761 r2 F02) but not under a sheet presented over it, such as its editor (#761 r3).
    static let defaultPresenting: @MainActor () -> Bool = { HeldSecurityNotice.sheetUp(ridingCover: RidingHost.shared.model != nil) }
    var presenting: @MainActor () -> Bool = HeldSecurityNotice.defaultPresenting

    /// A control's failure words (Home's charge bar, ScooterConnection.change's announce): they wait while a sheet is up
    /// (Edit Home, a choice sheet) or while Volt isn't in front, then show once, the newest one (#844 r1 F01/F02).
    static func controls() -> HeldSecurityNotice {
        let held = HeldSecurityNotice()
        held.presenting = { HeldSecurityNotice.defaultPresenting() || UIApplication.shared.applicationState != .active }
        return held
    }
    /// How often a held notice looks again.
    var poll: TimeInterval = 0.5
    private(set) var held: String?

    func show(_ text: String, _ deliver: @escaping (String) -> Void) {
        guard presenting() else { held = nil; deliver(text); return }
        let waiting = held != nil
        // An outcome waiting (a missing PIN's words, say) outranks progress: the progress's own answer follows (#825 r1).
        if let held, !Self.progress(held), Self.progress(text) { return }
        held = text
        if !waiting { wait(deliver) }
    }

    /// Words that say something is under way rather than how it ended.
    static func progress(_ text: String) -> Bool { text == SecurityText.releasing }

    /// Drops `text` if it is the one waiting (a progress line whose outcome has come).
    func withdraw(_ text: String) { if held == text { held = nil } }

    /// The deepest stack of view controllers presented over any of Volt's windows, against what counts as a sheet: any
    /// at all, or with riding mode up, one more than its full-screen cover.
    static func sheetUp(ridingCover: Bool) -> Bool {
        let depth = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).map { window in
            presentedDepth(window.rootViewController?.presentedViewController)
        }.max() ?? 0
        return HeldSecurityNotice.sheetUp(depth: depth, ridingCover: ridingCover)
    }

    static func sheetUp(depth: Int, ridingCover: Bool) -> Bool { depth > (ridingCover ? 1 : 0) }

    static func presentedDepth(_ first: UIViewController?) -> Int {
        var depth = 0
        var next = first
        while let shown = next { depth += 1; next = shown.presentedViewController }
        return depth
    }

    private func wait(_ deliver: @escaping (String) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + poll) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let text = self.held else { return }
                if self.presenting() { self.wait(deliver) } else { self.held = nil; deliver(text) }
            }
        }
    }
}
