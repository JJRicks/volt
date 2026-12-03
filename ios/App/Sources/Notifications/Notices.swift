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
import VoltKit

final class Notices: ObservableObject {
    @Published private(set) var permission: NoticePermission = .notAsked
    /// A tapped notice waiting for the root to open its page (NoticeTaps).
    @Published var opened: Opened?
    struct Opened: Equatable { let kind: NoticeKind; let scope: String }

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
    var observers: [NSObjectProtocol] = []
    /// Volt is in front (tests replace it).
    var visibleSource: () -> Bool = { UIApplication.shared.applicationState == .active }

    init(center: NoticeCenter, defaults: UserDefaults) {
        self.center = center
        self.defaults = defaults
        center.tapped = { [weak self] kind, scope in self?.tapped(kind, scope) }
        refresh()
    }

    var allowed: Bool { permission == .allowed }
    /// iOS showed its prompt (or the rider answered it some other way).
    var asked: Bool { permission != .notAsked || defaults.bool(forKey: Notices.promptedKey) }

    /// The phone's answer now: at launch and every time Volt comes to the front (Settings may have changed it).
    func refresh(_ then: (() -> Void)? = nil) {
        center.permission { [weak self] p in
            guard let self else { return }
            if self.permission != p {
                self.permission = p
                // Turned off in Settings: iOS stops showing them; nothing Volt believes is showing stays believed.
                if p != .allowed { self.showing = [:] }
                // Allowed now (iOS's answer arrives after launch, or Settings changed it): what is owed by date is planned.
                else { self.maintenance?.plan() }
            }
            // A notice swiped away (or gone with a relaunch) is no longer showing: the next one posts again.
            self.center.current { [weak self] delivered, _ in
                guard let self else { return }
                let still = Set(delivered)
                self.showing = self.showing.filter { still.contains($0.key) }
                then?()
            }
        }
    }

    /// The rider tapped something that needs notifications: iOS's prompt, the first time only. `then` hears whether
    /// they are allowed now. Never at launch, never from a restore: only from a tap.
    func askFromTap(_ then: ((Bool) -> Void)? = nil) {
        guard permission == .notAsked, !defaults.bool(forKey: Notices.promptedKey) else { then?(allowed); return }
        defaults.set(true, forKey: Notices.promptedKey)
        center.ask { [weak self] _ in self?.refresh { then?(self?.allowed ?? false) } }
    }

    /// The "Notifications are off" state's action: the prompt if iOS never asked, else iOS's Settings for Volt.
    func allowTapped() {
        if !asked { askFromTap(); return }
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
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
        center.add(r)
    }

    /// Takes a notice back, showing and planned.
    func withdraw(_ kind: NoticeKind, _ scope: String) {
        let id = NoticeRequest.id(kind, scope)
        showing[id] = nil
        log.append("withdraw " + id)
        center.removeDelivered([id])
        center.removePending([id])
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
    func tapped(_ kind: NoticeKind, _ scope: String) {
        for (prefix, dismissed) in [(SystemNoticeCenter.stopPrefix, false), (SystemNoticeCenter.dismissPrefix, true)] where scope.hasPrefix(prefix) {
            let found = String(scope.dropFirst(prefix.count))
            if dismissed { showing[NoticeRequest.id(kind, found)] = nil }
            alarmAction?(found, dismissed)
            return
        }
        showing[NoticeRequest.id(kind, scope)] = nil
        opened = Opened(kind: kind, scope: scope)
    }

    func clearLog() { log = [] }

    /// At launch: a ride's plan from an earlier run goes (the recovery decides afresh), and anything about a scooter that
    /// is no longer saved goes.
    func tidy(saved: Set<String>) {
        center.current { [weak self] delivered, pending in
            guard let self else { return }
            for id in Set(delivered + pending) {
                guard id.hasPrefix("volt.") else { continue }
                let rest = id.dropFirst("volt.".count)
                guard let dot = rest.firstIndex(of: "."), let kind = NoticeKind(rawValue: String(rest[..<dot])) else { continue }
                let scope = String(rest[rest.index(after: dot)...])
                if !saved.contains(MaintenanceKeeper.profileOf(scope)) { self.withdraw(kind, scope) }
                else if kind == .autoStop && pending.contains(id) { self.withdrawPlanned(kind, scope) }
            }
        }
    }
}
