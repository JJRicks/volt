// Connects the posting layer to the features that owe notices, from one place, so the shared files carry one line each
// (AppModel: `notices` and its first touch). Maintenance's book, the ride controller and the charge schedule's hub call
// in at the points Android's ScooterService does; this file hears Volt come and go.

import BackgroundTasks
import Combine
import Foundation
import UIKit
import VoltKit

extension AppModel {
    /// Tests replace iOS's notification center with their stand-in before making a model.
    static var makeNoticeCenter: () -> NoticeCenter = { SystemNoticeCenter() }
    /// Tests replace ActivityKit with their stand-in.
    static var makeLiveActivityCenter: () -> LiveActivityCenter = { SystemLiveActivityCenter() }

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
                                      zone: { TimeZone.current },
                                      rideId: { [weak self] in self?.rides.active?.id },
                                      defaults: settings)
        notices.rides = rideNotices
        rides.onCountdown = { [weak rideNotices] wall, reason in rideNotices?.countdown(wall, reason: reason) }
        rides.onStopped = { [weak rideNotices] outcome in rideNotices?.stopped(outcome) }
        rides.announcedEnd = { [weak rideNotices] ride in rideNotices?.announcedEnd(ride) }
        // The ongoing notice as a Live Activity (LiveActivity/LiveActivities.swift): after recovery an earlier run's
        // activity is kept or ended.
        let live = LiveActivities(center: AppModel.makeLiveActivityCenter(), model: self)
        notices.live = live
        let recovered = rides.onRecovered // the model's own (a recovered ride stops a running check)
        rides.onRecovered = { [weak rideNotices, weak live] resumed, held in
            recovered?(resumed, held)
            rideNotices?.recovered(resumed, held: held); live?.launched()
        }
        notices.liveWatches = [objectWillChange.sink { [weak live] _ in live?.changed() },
                               rides.objectWillChange.sink { [weak live] _ in live?.changed() },
                               chargeSchedule.objectWillChange.sink { [weak live] _ in live?.changed() },
                               $connection.map { $0?.objectWillChange.map { _ in () }.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher() }
                                   .switchToLatest().sink { [weak live] in live?.changed() }]
        // Set at launch, before an intent that launched Volt in the background runs (iOS runs it in this process).
        MainActor.assumeIsolated {
            VoltLiveActions.handler = { [weak live] action, key in _ = await live?.run(action: action, key: key) }
        }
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
            // Still in front for a moment: the last chance iOS gives to start a Live Activity for a hold.
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak live] _ in
                live?.leaving()
            },
            // The phone's zone or day changed: what is planned by date follows.
            center.addObserver(forName: UIApplication.significantTimeChangeNotification, object: nil, queue: .main) { [weak maintenanceNotices] _ in
                maintenanceNotices?.plan()
            },
        ]
        // Ride auto-save after the observers: its front-of-screen retry joins them, so stopForBackup removes it too.
        wireAutoSave(notices)

        // The daily check's background refresh: registered before launch ends (iOS requires it), iOS's center only.
        if notices.center is SystemNoticeCenter {
            MaintenanceJob.register { [weak notices, weak maintenanceNotices] done in
                guard let notices else { return done() }
                notices.afterFirstAnswer { maintenanceNotices?.checkAll(); done() }
            }
            maintenanceNotices.jobNeeded = { MaintenanceJob.schedule($0) }
        }
        // At launch, once iOS has said whether notifications are allowed: notices about scooters no longer saved go
        // (a ride's plan waits for recovery), a scooter whose planned maintenance notices iOS showed meanwhile is
        // checked so one notice stands for them, and maintenance is planned again (MaintenanceNotices.plan in
        // ScooterService.onCreate).
        notices.afterFirstAnswer { [weak self, weak notices, weak maintenanceNotices] in
            guard let self, let notices else { return }
            notices.tidy(saved: Set(self.saved.map(\.id.uuidString))) { fired in
                for scope in fired.sorted() { maintenanceNotices?.check(scope) }
                maintenanceNotices?.plan()
            }
        }
        return notices
    }
}

/// The daily maintenance check as a background refresh (Android's MaintenanceJobService, 24 h with 6 h of flex). iOS
/// decides when, and whether, it runs: it is asked for no sooner than 18 hours ahead while a scooter needs it
/// (MaintenanceNotify.needsJob) and cancelled otherwise. The planned notifications don't depend on it.
enum MaintenanceJob {
    /// The Info.plist's one permitted identifier (VOLT_MAINTENANCE_TASK_ID in Config/Volt.xcconfig).
    static let identifier = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?.first ?? ""
    private static var registered = false
    /// The current model's check. iOS takes one handler per process, so it calls whichever model is current: after Back
    /// up & restore builds the model again (AppSession.restart), the new one's.
    /// It calls `done` once its check has finished (after iOS's first permission answer: #721 r1 gate 4).
    private(set) static var run: ((_ done: @escaping () -> Void) -> Void)?

    /// While Back up & restore is open no check runs (the model under it is stopped, AppModel.stopForBackup).
    static var paused = false

    static func register(_ run: @escaping (_ done: @escaping () -> Void) -> Void) {
        MaintenanceJob.run = run
        paused = false
        guard !registered, !identifier.isEmpty else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            fire { task.setTaskCompleted(success: true) }
        }
    }

    /// The background refresh ran: the current model's check; `done` when it has finished (at once when paused).
    static func fire(_ done: @escaping () -> Void = {}) {
        guard !paused, let run else { done(); return }
        run(done)
    }

    static func schedule(_ needed: Bool) {
        guard !identifier.isEmpty else { return }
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
