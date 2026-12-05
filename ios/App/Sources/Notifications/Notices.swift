// Volt's notices (Android's ScooterService.post and cancelNotice, NotificationPacer's one-per-id): the posting layer every
// feature uses, the permission and its one prompt, and a tap's destination. Nothing else talks to the notification center.
//
// Rules, as Android's:
// - One notice per kind and scooter (a stable id): posting again replaces it; the same text already showing is not posted
//   again (Android's setOnlyAlertOnce and NotificationPacer's one build per id), so nothing repeats.
// - A simulation never posts (Android's quiet: the simulator's scopes), and never leaves anything planned.
// - With notifications not allowed nothing is posted (Android drops a post on a blocked channel); what a feature owes is
//   still worked out, so allowing them later in Settings changes what posts from then on.
// - Permission is asked only from the rider's own tap that needs it (Notify me switched on, Measure first, starting a
//   recording), once ever (Android's notification_prompted); afterwards only iOS's Settings changes it, and Volt links
//   there ("Notifications are off").

import Combine
import Foundation
import UIKit
import UserNotifications
import VoltKit

final class Notices: ObservableObject {
    /// What the one prompt asks for: alerts, and sounds for the battery alarm (a notice plays one only where it sets its
    /// own sound, so every other notice stays quiet). No badge.
    static let askOptions: UNAuthorizationOptions = [.alert, .sound]

    @Published private(set) var permission: NoticePermission = .notAsked
    /// iOS's Sounds setting for Volt is off (an install that answered an alert-only prompt, or Settings): the battery
    /// alarm would be silent, and its row says so.
    @Published private(set) var soundsOff = false
    /// A tapped notice waiting for the root to open its page (NoticeTaps).
    @Published var opened: Opened?
    struct Opened: Equatable {
        let kind: NoticeKind; let scope: String
        /// The notice's own words (a test result's dialog is rebuilt from them after iOS ended Volt).
        var title = "", body = ""
    }

    let center: NoticeCenter
    private let defaults: UserDefaults
    /// Android's notification_prompted: the one prompt was shown.
    static let promptedKey = "notification_prompted"
    /// What Volt posted and believes is showing (id → request), so the same notice isn't posted twice.
    private(set) var showing: [String: NoticeRequest] = [:]
    /// Tests: the log of every call that reached the center.
    private(set) var log: [String] = []
    /// The features' posters (NoticeWiring).
    var maintenance: MaintenanceNotices?
    var rides: RideNotices?
    /// Ride auto-save's failure notice (AppModel+AutoSave).
    var autoSave: RideAutoExportNotices?
    /// The ongoing notice as a Live Activity, and its watches.
    var live: LiveActivities?
    var liveWatches: [AnyCancellable] = []
    var observers: [NSObjectProtocol] = []
    /// Volt is in front (tests replace it).
    var visibleSource: () -> Bool = { UIApplication.shared.applicationState == .active }

    init(center: NoticeCenter, defaults: UserDefaults) {
        self.center = center
        self.defaults = defaults
        center.tapped = { [weak self] kind, scope, title, body in self?.tapped(kind, scope, title: title, body: body) }
        refresh()
        // A tap heard while Back up & restore covered the app opens its page over the rebuilt model (#724 r2 F04).
        if let carried = Notices.carried { Notices.carried = nil; opened = carried }
    }

    /// Back up & restore is open (AppModel.stopForBackup): a tap waits here for the model that replaces this one.
    var holdTaps = false
    /// A tap held across the rebuild.
    static var carried: Opened?
    /// iOS has answered once whether notifications are allowed (it answers a moment after launch).
    private(set) var known = false
    private var whenKnown: [() -> Void] = []
    /// Runs `work` once the first answer is in (at once when it is): a check before it would mark reminders seen while
    /// their posts are dropped (#721 r1 gate 4).
    func afterFirstAnswer(_ work: @escaping () -> Void) { if known { work() } else { whenKnown.append(work) } }

    /// Planned notices Volt knows of (planned in this run, or found waiting at launch).
    private(set) var plannedIDs = Set<String>()
    /// Planned notices iOS has shown (found delivered at launch or on coming to the front): their time has come
    /// whatever the clock says now, so a clock moved back doesn't keep one beside the next (#739 r1 F07).
    private(set) var deliveredPlanned = Set<String>()

    var allowed: Bool { permission == .allowed }
    /// iOS showed its prompt (or the rider answered it some other way).
    var asked: Bool { permission != .notAsked || defaults.bool(forKey: Notices.promptedKey) }

    /// The phone's answer now: at launch and every time Volt comes to the front (Settings may have changed it).
    func refresh(_ then: (() -> Void)? = nil) {
        center.soundsOn { [weak self] on in if self?.soundsOff != !on { self?.soundsOff = !on } }
        center.permission { [weak self] p in
            guard let self else { return }
            let first = !self.known
            if self.permission != p {
                self.permission = p
                // Turned off in Settings: iOS stops showing them; nothing Volt believes is showing stays believed.
                if p != .allowed { self.showing = [:] }
                // Allowed in Settings while Volt runs: what is owed by date is planned (the first answer runs whenKnown).
                else if !first { self.maintenance?.plan() }
            }
            if first {
                self.known = true
                let work = self.whenKnown
                self.whenKnown = []
                work.forEach { $0() }
            }
            // A notice swiped away (or gone with a relaunch) is no longer showing: the next one posts again.
            self.center.current { [weak self] delivered, _ in
                guard let self else { return }
                let still = Set(delivered)
                self.showing = self.showing.filter { still.contains($0.key) }
                self.deliveredPlanned.formUnion(still.filter { self.plannedIDs.contains($0) })
                then?()
            }
        }
    }

    /// The rider tapped something that needs notifications: iOS's prompt, the first time only. `then` hears whether
    /// they are allowed now. Never at launch, never from a restore: only from a tap.
    func askFromTap(_ then: ((Bool) -> Void)? = nil) {
        guard permission == .notAsked, !defaults.bool(forKey: Notices.promptedKey) else { then?(allowed); return }
        defaults.set(true, forKey: Notices.promptedKey)
        center.ask(Notices.askOptions) { [weak self] _ in self?.refresh { then?(self?.allowed ?? false) } }
    }

    /// The "Notifications are off" state's action: the prompt if iOS never asked, else iOS's Settings for Volt.
    func allowTapped() {
        if !asked { askFromTap(); return }
        // Taps (and tests) call this on the main thread: SubPageAway marks the launch, then opens Settings.
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { MainActor.assumeIsolated { SubPageAway.shared.opened(url) } }
    }

    /// A simulation's scope (charging's "simulation:", maintenance's "simulation<id>").
    static func simulated(_ scope: String) -> Bool { scope.hasPrefix("simulation") }

    /// Posts now (replacing the same notice), or nothing when it is already showing word for word.
    func post(_ r: NoticeRequest) {
        guard r.at == nil, !Notices.simulated(r.scope), !r.scope.isEmpty, allowed else { return }
        if showing[r.id] == r { return }
        showing[r.id] = r
        log.append("post " + r.id)
        center.add(r)
    }

    /// Plans a notice for its time (replacing one planned before). Never for a simulation.
    func plan(_ r: NoticeRequest) {
        guard r.at != nil, !Notices.simulated(r.scope), !r.scope.isEmpty, allowed else { return }
        log.append("plan " + r.id)
        center.removePending([r.id])
        plannedIDs.insert(r.id)
        deliveredPlanned.remove(r.id)
        center.add(r)
    }

    /// Takes a notice back, showing and planned.
    func withdraw(_ kind: NoticeKind, _ scope: String) {
        let id = NoticeRequest.id(kind, scope)
        showing[id] = nil
        log.append("withdraw " + id)
        center.removeDelivered([id])
        center.removePending([id])
        // Planned ones of the same kind and scooter (tagged) go with it.
        let tagged = plannedIDs.filter { $0.hasPrefix(id + "@") }
        plannedIDs.subtract(tagged)
        deliveredPlanned.subtract(tagged)
        center.removeDelivered(Array(tagged))
        center.removePending(Array(tagged))
    }

    /// One planned notice, by its id.
    func withdrawPlanned(id: String) {
        log.append("withdraw-planned " + id)
        plannedIDs.remove(id)
        center.removePending([id])
    }

    /// Planned notices of this kind and scooter whose time has come (`due`, judged on the tag; shown by iOS while Volt
    /// wasn't running) are superseded by the notice Volt posts or withdraws now: they go, so one notice per scooter
    /// remains.
    func supersedePlanned(_ kind: NoticeKind, _ scope: String, due: (Substring) -> Bool) {
        let prefix = NoticeRequest.id(kind, scope) + "@"
        for id in plannedIDs where id.hasPrefix(prefix) {
            guard deliveredPlanned.contains(id) || due(id.dropFirst(prefix.count)) else { continue }
            plannedIDs.remove(id)
            deliveredPlanned.remove(id)
            center.removeDelivered([id])
            center.removePending([id])
        }
    }
    /// Only the one showing (a planned one stays).
    func withdrawShowing(_ kind: NoticeKind, _ scope: String) {
        let id = NoticeRequest.id(kind, scope)
        showing[id] = nil
        log.append("withdraw-showing " + id)
        center.removeDelivered([id])
    }
    /// Only the planned one.
    func withdrawPlanned(_ kind: NoticeKind, _ scope: String) {
        let id = NoticeRequest.id(kind, scope)
        log.append("withdraw-planned " + id)
        center.removePending([id])
    }

    /// A scooter forgotten: every notice about it goes, its simulation's too.
    func forget(_ scope: String) {
        guard !scope.isEmpty else { return }
        for kind in NoticeKind.allCases { withdraw(kind, scope) }
    }

    /// The sounding alarm's Stop (dismissed false) or its notice swiped away (true): the battery alerts' hub ends it.
    var alarmAction: ((_ scope: String, _ dismissed: Bool) -> Void)?

    /// A tap (auto-cancel, as Android's setAutoCancel): it is no longer showing; the root opens its page. The alarm's Stop
    /// and swipe arrive with their scope prefixed and open nothing.
    func tapped(_ kind: NoticeKind, _ scope: String, title: String = "", body: String = "") {
        for (prefix, dismissed) in [(SystemNoticeCenter.stopPrefix, false), (SystemNoticeCenter.dismissPrefix, true)] where scope.hasPrefix(prefix) {
            let found = String(scope.dropFirst(prefix.count))
            if dismissed { showing[NoticeRequest.id(kind, found)] = nil }
            alarmAction?(found, dismissed)
            return
        }
        showing[NoticeRequest.id(kind, scope)] = nil
        if holdTaps { Notices.carried = Opened(kind: kind, scope: scope, title: title, body: body); return }
        opened = Opened(kind: kind, scope: scope, title: title, body: body)
    }

    func clearLog() { log = [] }

    /// At launch: a ride's plan from an earlier run goes (the recovery decides afresh), and anything about a scooter that
    /// is no longer saved goes.
    /// `then` hears the scopes whose planned maintenance notices iOS showed while Volt wasn't running.
    func tidy(saved: Set<String>, then: ((Set<String>) -> Void)? = nil) {
        center.current { [weak self] delivered, pending in
            guard let self else { return }
            var fired = Set<String>()
            for id in Set(delivered + pending) {
                guard id.hasPrefix("volt.") else { continue }
                let rest = id.dropFirst("volt.".count)
                guard let dot = rest.firstIndex(of: "."), let kind = NoticeKind(rawValue: String(rest[..<dot])) else { continue }
                var scope = String(rest[rest.index(after: dot)...])
                let tagged = scope.contains("@")
                if let at = scope.firstIndex(of: "@") { scope = String(scope[..<at]) }
                if tagged { self.plannedIDs.insert(id) }
                if tagged && delivered.contains(id) { self.deliveredPlanned.insert(id) }
                // A ride's plan is left for recovery (RideNotices.recovered), which a background launch doesn't run.
                // The automatic copy's notice is about the app, not a scooter: it stays until a copy succeeds.
                if kind == .autoExport { continue }
                if !saved.contains(MaintenanceKeeper.profileOf(scope)) { self.withdraw(kind, scope) }
                else if tagged && kind == .maintenance && delivered.contains(id) { fired.insert(scope) }
                // A maintenance plan from a build before tagged plans: withdrawn (the plan that follows makes it again,
                // tagged), so marking a reminder done takes it back (#731 F08).
                else if !tagged && kind == .maintenance && pending.contains(id) { self.center.removePending([id]) }
            }
            then?(fired)
        }
    }
}
