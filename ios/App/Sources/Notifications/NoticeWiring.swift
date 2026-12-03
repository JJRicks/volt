// Connects the posting layer to the features that owe notices, from one place, so the shared files carry one line each
// (AppModel: `notices` and its first touch). Maintenance's book, the ride controller and the charge schedule's hub call
// in at the points Android's ScooterService does; this file hears Volt come and go.

import BackgroundTasks
import Foundation
import UIKit
import VoltKit

extension AppModel {
    /// Tests replace iOS's notification center with their stand-in before making a model.
    static var makeNoticeCenter: () -> NoticeCenter = { SystemNoticeCenter() }

    func makeNotices() -> Notices {
        let notices = Notices(center: AppModel.makeNoticeCenter(), defaults: settings)
        let maintenanceNotices = MaintenanceNotices(
            notices: notices, book: maintenance,
            name: { [weak self] profile in
                guard let self, let s = self.saved.first(where: { $0.id.uuidString == profile }) else { return "" }
                return self.displayName(s)
            },
            saved: { [weak self] in self?.saved.map(\.id.uuidString) ?? [] })
        notices.maintenance = maintenanceNotices
        // ScooterService.maintenanceChanged: the page changed a scope's reminders, or a scooter was forgotten (every
        // notice about it goes: maintenance, charging, rides).
        maintenance.keeper.listener = { [weak maintenanceNotices] scope, forgotten in
            maintenanceNotices?.changed(scope, forgotten: forgotten)
        }
        // observeMaintenance's check points: the first reading of a connection or one that changed the count, and the end.
        maintenance.checkPoint = { [weak maintenanceNotices] scope, ended in
            if ended { maintenanceNotices?.connectionEnded(scope) } else { maintenanceNotices?.check(scope) }
        }

        let rideNotices = RideNotices(notices: notices,
                                      scope: { [weak self] in self?.rideFacts().profile ?? "" },
                                      visible: { [weak notices] in notices?.visibleSource() ?? false },
                                      zone: { TimeZone.current })
        notices.rides = rideNotices
        rides.onCountdown = { [weak rideNotices] wall in rideNotices?.countdown(wall) }
        rides.onStopped = { [weak rideNotices] outcome in rideNotices?.stopped(outcome) }
        // A ride's end checks maintenance (what it rode may have made a check due); a ride's start withdraws the last
        // automatic end's notice.
        let recordingChanged = rides.onRecordingChanged
        var wasRecording = rides.recording
        rides.onRecordingChanged = { [weak self, weak maintenanceNotices, weak rideNotices] in
            recordingChanged?()
            guard let self else { return }
            let now = self.rides.recording
            if now && !wasRecording { rideNotices?.began() }
            if !now && wasRecording, self.connection?.phase == .ready {
                maintenanceNotices?.check(MaintenanceBook.scope(active: self.activeScooter?.id, simulating: self.connection?.isSimulated == true))
            }
            wasRecording = now
        }

        // Volt comes to the front: the permission again (Settings may have changed it), and the ride's plan goes. Volt
        // leaves: a running countdown's end is planned.
        let center = NotificationCenter.default
        notices.observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak notices] _ in
                notices?.refresh(); notices?.rides?.cameOnScreen()
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak notices] _ in
                notices?.rides?.wentOffScreen()
            },
            // The phone's zone or day changed: what is planned by date follows.
            center.addObserver(forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main) { [weak maintenanceNotices] _ in
                maintenanceNotices?.plan()
            },
        ]

        // The daily check's background refresh: registered before launch ends (iOS requires it), iOS's center only.
        if notices.center is SystemNoticeCenter {
            MaintenanceJob.register { [weak maintenanceNotices] in maintenanceNotices?.checkAll() }
            maintenanceNotices.jobNeeded = { MaintenanceJob.schedule($0) }
        }
        // At launch: a ride's plan from an earlier run goes (the recovery decides afresh), notices about scooters no
        // longer saved go, and maintenance is planned again (MaintenanceNotices.plan in ScooterService.onCreate).
        notices.tidy(saved: Set(saved.map(\.id.uuidString)))
        maintenanceNotices.plan()
        return notices
    }
}

/// The daily maintenance check as a background refresh (Android's MaintenanceJobService, 24 h with 6 h of flex). iOS
/// decides when, and whether, it runs: it is asked for no sooner than 18 hours ahead while a scooter needs it
/// (MaintenanceNotify.needsJob) and cancelled otherwise. The planned notifications don't depend on it.
enum MaintenanceJob {
    static let identifier = "com.jjricks.volt.maintenance-check"
    private static var registered = false
    /// The current model's check. iOS takes one handler per process, so it calls whichever model is current: after Back
    /// up & restore builds the model again (AppSession.restart), the new one's.
    private(set) static var run: (() -> Void)?

    /// While Back up & restore is open no check runs (the model under it is stopped, AppModel.stopForBackup).
    static var paused = false

    static func register(_ run: @escaping () -> Void) {
        MaintenanceJob.run = run
        paused = false
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            fire()
            task.setTaskCompleted(success: true)
        }
    }

    /// The background refresh ran: the current model's check.
    static func fire() { if !paused { run?() } }

    static func schedule(_ needed: Bool) {
        guard needed else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier); return }
        // One already asked for is left alone, so its day isn't restarted by every change (as MaintenanceNotices.plan).
        BGTaskScheduler.shared.getPendingTaskRequests { pending in
            guard !pending.contains(where: { $0.identifier == identifier }) else { return }
            let request = BGAppRefreshTaskRequest(identifier: identifier)
            request.earliestBeginDate = Date(timeIntervalSinceNow: Double(MaintenanceNotify.periodMs - MaintenanceNotify.flexMs) / 1000)
            try? BGTaskScheduler.shared.submit(request)
        }
    }
}
