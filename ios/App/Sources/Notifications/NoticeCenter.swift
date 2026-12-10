// The one place Volt talks to iOS's notification center (UNUserNotificationCenter), behind NoticeCenter so tests run every
// rule on a stand-in (FakeNoticeCenter in the tests). Android's notices (ScooterService.post, MaintenanceNotices) become
// requests with a stable identifier per notice and scooter: posting again replaces, withdrawing removes it whether it is
// showing or still waiting for its time. Android's channels are all quiet ones ("scooter" and "maintenance" are
// IMPORTANCE_LOW: no sound, no pop-up), so every request is passive: it goes to Notification Center and the lock screen
// without a sound or a banner, and nothing here is time-sensitive. The lock screen shows the text only as the phone's
// Show Previews setting allows (iOS's default is "When Unlocked", as Android's VISIBILITY_PRIVATE hides the text).

import Foundation
import UIKit
import UserNotifications

/// Which notice (Android's notification ids 72 to 75 and 80; the rest are part 2 or not on the iPhone).
enum NoticeKind: String, CaseIterable {
    /// 72, AUTO_STOP: a ride ended automatically.
    case autoStop = "auto_stop"
    /// 73, CHARGE_DONE: Charge done by's measuring result, or a confirmed start ("Safe to disconnect").
    case chargeDone = "charge_done"
    /// 74, MISSED_START.
    case missedStart = "missed_start"
    /// 75, SCHEDULE_TEST.
    case scheduleTest = "schedule_test"
    /// 80, one per scooter (tag = scope): maintenance due.
    case maintenance
    /// 76, CHARGE_ALERT: a battery alert (Charge alert, Full, Low battery), with Stop while its alarm sounds.
    case chargeAlert = "charge_alert"
    /// 77, ALERT_PAUSED: a watched charge alert that lost its scooter or its time limit.
    case alertPaused = "alert_paused"
    /// 79, CHARGE_LIVE_DONE: Live charging's charge finished at its target out of sight.
    case chargeLive = "charge_live"
    /// 78, AUTO_EXPORT_NOTICE: a ride's automatic copy failed while Volt was out of sight (one for the app, scope
    /// RideAutoExportNotices.scope).
    case autoExport = "auto_export"
}

/// One notice as iOS will hold it.
struct NoticeRequest: Equatable {
    let kind: NoticeKind
    /// The scooter it is about: its saved id (Android's profile scope), never shown.
    let scope: String
    let title: String
    let body: String
    /// When it should appear: nil now; else the wall time as local date and time fields, so a notice planned for a day
    /// follows the phone's zone, as Android's daily check does.
    var at: DateComponents?
    /// How it interrupts: passive (Android's quiet channels, every notice but the battery alerts), active (the battery
    /// alerts' channel, IMPORTANCE_HIGH) or time-sensitive (the sounding alarm, the owner's choice for the battery alarm).
    var level: NoticeLevel = .passive
    /// The phone's default notification sound (the battery alarm only; never the critical sound, which needs Apple's
    /// permission).
    var sound = false
    /// Tells apart several planned notices of one kind and scooter (maintenance: the wall time each is for).
    var tag = ""

    var id: String { NoticeRequest.id(kind, scope) + (tag.isEmpty ? "" : "@" + tag) }
    static func id(_ kind: NoticeKind, _ scope: String) -> String { "volt." + kind.rawValue + "." + scope }
}

/// iOS's interruption levels as Volt uses them.
enum NoticeLevel: Equatable {
    case passive, active, timeSensitive
}

/// The phone's answer for Volt's notifications.
enum NoticePermission: Equatable {
    /// iOS hasn't asked yet (it asks once, ever).
    case notAsked
    case allowed
    case denied
}

protocol NoticeCenter: AnyObject {
    func permission(_ answer: @escaping (NoticePermission) -> Void)
    /// Whether iOS's Sounds setting for Volt's notifications is on (the battery alarm's sound needs it).
    func soundsOn(_ answer: @escaping (Bool) -> Void)
    /// Shows iOS's one prompt with these options (Notices.askOptions: alerts and sounds, no badge).
    func ask(_ options: UNAuthorizationOptions, _ answer: @escaping (Bool) -> Void)
    /// Posts now, or plans for `at`; a request with the same id replaces the one waiting.
    func add(_ request: NoticeRequest)
    /// Removes what is showing.
    func removeDelivered(_ ids: [String])
    /// Removes what is still waiting for its time.
    func removePending(_ ids: [String])
    /// The ids showing and waiting (to tidy up after a relaunch).
    func current(_ answer: @escaping (_ delivered: [String], _ pending: [String]) -> Void)
    /// A tap on one of Volt's notices: its kind, scope, title and text.
    var tapped: ((NoticeKind, String, String, String) -> Void)? { get set }
}

extension NoticeCenter {
    /// A center that can't tell (a test stand-in that doesn't say): sounds on.
    func soundsOn(_ answer: @escaping (Bool) -> Void) { answer(true) }
}

/// iOS's notification center. The only code that imports UserNotifications' center.
final class SystemNoticeCenter: NSObject, NoticeCenter, UNUserNotificationCenterDelegate {
    private let center = UNUserNotificationCenter.current()
    var tapped: ((NoticeKind, String, String, String) -> Void)? {
        didSet { if let held = heldTap, let tapped { heldTap = nil; tapped(held.0, held.1, held.2, held.3) } }
    }
    /// A tap that launched Volt before anyone listened.
    private var heldTap: (NoticeKind, String, String, String)?

    /// The sounding battery alarm's notice: Stop (ScooterService's STOP_CHARGE_ALARM) and its swipe (DISMISS_CHARGE_ALERT).
    static let alarmCategory = "volt.alarm"
    /// A Stop or swipe reaches `tapped` with its scope prefixed (Notices.tapped tells them from a tap that opens Volt).
    static let stopPrefix = "stop:", dismissPrefix = "dismiss:"

    override init() {
        super.init()
        // Set at launch, before the app finishes launching, so a tap that opened Volt is heard.
        center.delegate = self
        SystemNoticeCenter.registered = true
        center.setNotificationCategories(SystemNoticeCenter.categories())
    }

    /// The categories in the language shown now: the sounding alarm's Stop. iOS keeps an action's title as registered.
    static func categories() -> Set<UNNotificationCategory> {
        let stop = UNNotificationAction(identifier: "stop", title: L.alarmStop, options: [])
        return [UNNotificationCategory(identifier: alarmCategory, actions: [stop], intentIdentifiers: [], options: [.customDismissAction])]
    }

    /// Whether iOS's center was set up (the app's; tests with a stand-in center never touch iOS's).
    private static var registered = false

    /// The shown language changed (AppSettingsState.languageChanged): the categories again, in it (#1036 r1 F05).
    static func languageChanged() {
        guard registered else { return }
        UNUserNotificationCenter.current().setNotificationCategories(categories())
    }

    func permission(_ answer: @escaping (NoticePermission) -> Void) {
        center.getNotificationSettings { settings in
            let p: NoticePermission
            switch settings.authorizationStatus {
            case .notDetermined: p = .notAsked
            case .denied: p = .denied
            default: p = .allowed
            }
            DispatchQueue.main.async { answer(p) }
        }
    }

    func soundsOn(_ answer: @escaping (Bool) -> Void) {
        center.getNotificationSettings { settings in
            let on = settings.soundSetting != .disabled
            DispatchQueue.main.async { answer(on) }
        }
    }

    func ask(_ options: UNAuthorizationOptions, _ answer: @escaping (Bool) -> Void) {
        center.requestAuthorization(options: options) { ok, _ in DispatchQueue.main.async { answer(ok) } }
    }

    func add(_ request: NoticeRequest) {
        let content = UNMutableNotificationContent()
        content.title = request.title
        content.body = request.body
        switch request.level {
        case .passive: content.interruptionLevel = .passive
        case .active: content.interruptionLevel = .active
        case .timeSensitive: content.interruptionLevel = .timeSensitive
        }
        if request.sound { content.sound = .default }
        if request.kind == .chargeAlert && request.sound { content.categoryIdentifier = SystemNoticeCenter.alarmCategory }
        content.threadIdentifier = request.kind.rawValue
        content.userInfo = ["kind": request.kind.rawValue, "scope": request.scope]
        let trigger = request.at.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: false) }
        center.add(UNNotificationRequest(identifier: request.id, content: content, trigger: trigger))
    }

    func removeDelivered(_ ids: [String]) { if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) } }
    func removePending(_ ids: [String]) { if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) } }

    func current(_ answer: @escaping ([String], [String]) -> Void) {
        center.getDeliveredNotifications { delivered in
            self.center.getPendingNotificationRequests { pending in
                let d = delivered.map(\.request.identifier), p = pending.map(\.identifier)
                DispatchQueue.main.async { answer(d, p) }
            }
        }
    }

    // Volt in front: a notice that comes then (a planned one) goes to the list quietly, as Android's low channels do. The
    // battery alarm's sounds (Volt shows its own dialog for the alert).
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(notification.request.content.sound != nil ? [.sound] : [.list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let info = content.userInfo
        // A tap opens Volt; the battery alarm's Stop and its swipe come with their scope prefixed (Notices.tapped).
        let prefix: String? = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? ""
            : response.actionIdentifier == "stop" ? SystemNoticeCenter.stopPrefix
            : response.actionIdentifier == UNNotificationDismissActionIdentifier ? SystemNoticeCenter.dismissPrefix : nil
        if let prefix, let raw = info["kind"] as? String, let kind = NoticeKind(rawValue: raw), let found = info["scope"] as? String {
            let scope = prefix + found
            DispatchQueue.main.async {
                if let tapped = self.tapped { tapped(kind, scope, content.title, content.body) }
                else { self.heldTap = (kind, scope, content.title, content.body) }
            }
        }
        completionHandler()
    }
}
