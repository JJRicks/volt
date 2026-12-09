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
import SwiftUI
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
        // Nothing is released from a held list, as nothing is forgotten: its record couldn't be removed after and would
        // stay with a key the scooter no longer knows (#993 r1 F22). Refused before anything is sent.
        if let why = heldRefusal() { return why }
        // An automatic ride start under way (its library read): Release waits for it, so the two never cross (#761 r2 F04).
        if rides.autoStartUnderWay { return TextCatalog.string("ble_wait_current_change") }
        guard let c = connection, c.scooterID == id, !c.isSimulated, c.phase == .ready, let s = c.session else {
            return SecurityText.releaseConnectFirst
        }
        // The gate's RECORDING (BleController.recording: a ride or charge recording, or a measuring hold).
        c.syncRecording()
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
            // A release the scooter confirmed whose record a held list kept (forgetReleased) is held from reconnects
            // and reported as not confirmed, so the held sheet asks (Android's releaseHeld, #993 r1 F22).
            done(outcome == .RELEASED && AppModel.live(self)?.store.scooter(id) != nil ? .NOT_CONFIRMED : outcome)
        }
    }

    /// MoreScreen.releaseEnded's toast: Released, Refused or Not sent on the app's message line, a short message as
    /// Android's toast. It goes through HeldSecurityNotice as every other Security message does, so a sheet opened while
    /// the scooter answers can't hide it (#943 F05); NOT_CONFIRMED says nothing here (the held sheet speaks for it).
    func announceRelease(_ outcome: OwnerRelease.Outcome) {
        guard let words = AppModel.releaseWords(outcome) else { return }
        // The sheet's callback runs on the main thread (ReleaseSheet's own outcome, posted there).
        MainActor.assumeIsolated {
            HeldSecurityNotice.shared.show(words) { [weak self] shown in
                // Found when shown: a backup's restart may have replaced the model meanwhile (#761 r2 F01).
                AppModel.live(self)?.rides.notify(shown)
            }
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
        // A held list keeps the record (and so the key): held from every reconnect until the owner answers the sheet.
        store.reload()
        if store.held {
            releaseHolds.ended(id.uuidString, releaseSent: true)
            objectWillChange.send()
            return
        }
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
        c.onSecurityProgressEnded = { text in MainActor.assumeIsolated { HeldSecurityNotice.shared.withdraw(text) } }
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

/// The app's held notices: a Security outcome, or a control's failure words (Home's charge bar, ScooterConnection.change's
/// announce), that arrive while they can't be seen wait until they can (#761 r1 F01, #844 r1): the app's message line
/// draws under presented sheets and clears after a moment, so it would go unseen behind a sheet or with Volt not in front.
/// One holder for both, so they never release over each other into the one line (#852 r1): what waited is shown in the
/// order it came, each given its time on the line before the next. Security keeps one slot, the newest one waiting,
/// except that progress ("Releasing…") never replaces an outcome waiting; Release's outcome withdraws a "Releasing…"
/// still waiting behind the closing Release sheet. A control keeps one slot per feature, withdrawn when a newer change of
/// it is sent (#852 r1). It lives with the app, not a model, so a backup's restart keeps what waits (#852 r1).
@MainActor
final class HeldSecurityNotice {
    static let shared = HeldSecurityNotice()
    /// Whether the message line can't be seen now: a sheet up over what shows it (over the app, or over riding mode's
    /// cover, which has its own line (#761 r2 F02) but not under a sheet presented over it, such as its editor (#761 r3)),
    /// or Volt not in front.
    static let defaultPresenting: @MainActor () -> Bool = {
        HeldSecurityNotice.sheetUp(ridingCover: RidingHost.shared.model != nil) || !HeldSecurityNotice.shared.inFront
    }
    var presenting: @MainActor () -> Bool = HeldSecurityNotice.defaultPresenting
    /// Volt is in front (active, by the app's scene phase: RootView): while it isn't, what arrives waits.
    var inFront = true
    /// Whether a scene phase counts as in front: active only. Inactive (Control Center, Notification Center, the app
    /// switcher) covers the message line too, and a short message would clear under it unseen (#844 r1 F02, #888 r1 F05).
    static func inFront(_ phase: ScenePhase) -> Bool { phase == .active }
    /// The message on the app's line now, by its serial (nil: none). A notice released after another's turn waits while
    /// the line shows a newer message the holder didn't put there (a Security row's explanation, said at once through
    /// SecuritySection.announce), rather than cutting it short (#888 r1 F02).
    var lineSerial: @MainActor () -> Int? = { AppSession.current?.model?.rides.message?.serial }
    /// The line's message right after the holder's last delivery.
    private var deliveredSerial: Int?
    /// How often a held notice looks again.
    var poll: TimeInterval = 0.5
    /// Tests: the time each released notice keeps the line before the next (nil: its own, a moment more than it shows).
    var spacing: TimeInterval?

    private struct Slot {
        /// The control feature it is about; nil for a Security notice.
        let control: String?
        let text: String
        /// How long its line shows (the message's own time).
        let lasts: TimeInterval
        let deliver: (String) -> Void
    }
    private var slots: [Slot] = []
    private var waiting = false
    /// Moves only in clear() (tests): a look scheduled before it belongs to an earlier test and does nothing.
    private var generation = 0

    /// The newest notice waiting, if any.
    var held: String? { slots.last?.text }

    /// A Security notice (shown for Android's long toast's 3.5 s).
    func show(_ text: String, _ deliver: @escaping (String) -> Void) {
        if let i = slots.firstIndex(where: { $0.control == nil }) {
            // An outcome waiting (a missing PIN's words, say) outranks progress: the progress's own answer follows (#825 r1).
            if !Self.progress(slots[i].text), Self.progress(text) { return }
            slots.remove(at: i)
        }
        add(Slot(control: nil, text: text, lasts: 3.5, deliver: deliver))
    }

    /// A control's failure words for `feature` (shown for a short message's 2 s); an older one waiting for it goes.
    func show(control feature: String, _ text: String, _ deliver: @escaping (String) -> Void) {
        slots.removeAll { $0.control == feature }
        add(Slot(control: feature, text: text, lasts: 2, deliver: deliver))
    }

    /// Words that say something is under way rather than how it ended.
    static func progress(_ text: String) -> Bool { text == SecurityText.releasing }

    /// Drops `text` if it is the Security notice waiting (a progress line whose outcome has come).
    func withdraw(_ text: String) { slots.removeAll { $0.control == nil && $0.text == text } }

    /// A newer change of `feature` was sent: an older one's failure words still waiting would now be wrong (#852 r1).
    func withdraw(control feature: String) { slots.removeAll { $0.control == feature } }

    /// Tests: nothing waiting and Volt in front, as at launch (the test host's own scene may be in the background). A
    /// look still scheduled from before is forgotten: the next notice schedules its own rather than waiting behind it
    /// (up to a held notice's 3.7 s spacing on a loaded runner: the slow suite, Dec 5 2026), and when the old look comes
    /// it does nothing. No app path calls this.
    func clear() { slots.removeAll(); inFront = true; deliveredSerial = nil; waiting = false; generation += 1 }

    private func add(_ slot: Slot) {
        slots.append(slot)
        guard !waiting else { return }
        // Nothing waiting before this one: shown at once where it can be seen.
        if presenting() { look(after: poll) } else { release() }
    }

    /// Shows the oldest notice waiting; any after it wait for its time on the line.
    private func release() {
        guard !slots.isEmpty else { return }
        let slot = slots.removeFirst()
        slot.deliver(slot.text)
        deliveredSerial = lineSerial()
        if !slots.isEmpty { look(after: spacing ?? slot.lasts + 0.2) }
    }

    /// The line shows a message the holder didn't deliver, newer than its last (nothing showing: free).
    private var lineTaken: Bool {
        guard let now = lineSerial() else { return false }
        return now != deliveredSerial
    }

    private func look(after delay: TimeInterval) {
        waiting = true
        let scheduled = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == scheduled else { return }
                self.waiting = false
                guard !self.slots.isEmpty else { return }
                if self.presenting() || self.lineTaken { self.look(after: self.poll) } else { self.release() }
            }
        }
    }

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
}
