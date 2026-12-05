// Ride auto-save's app wiring (ScooterService's rideAutoExport parts): the failure notice (AUTO_EXPORT_NOTICE, 78),
// passes only once the ride library is open, and, on the iPhone, a pass when Volt comes to the front with rides
// waiting (RideAutoExportRunner.cameToFront: iOS may have cut a background copy short).

import Foundation
import UIKit
import VoltKit

/// ScooterService.rideAutoExportFinished's notice: a success is silent and takes back an earlier failure's notice; a
/// failure shows on the settings row from the stored id and, while Volt is out of sight, posts once per failure kind
/// until the kind changes or a copy succeeds (RideAutoExport.notifies and notifiedAfter). Posted only when Volt may
/// already notify: this never asks.
final class RideAutoExportNotices {
    /// The notice is about the app, not a scooter: one scope for it.
    static let scope = "rides"
    private let notices: Notices
    private let visible: () -> Bool
    /// The failure kind posted for the current stored failure (ScooterService.autoExportNotified), for this run of Volt.
    private(set) var notified: RideAutoExport.Problem = .NONE

    init(notices: Notices, visible: @escaping () -> Bool) {
        self.notices = notices; self.visible = visible
    }

    func finished(before: RideAutoExport.Problem, after: RideAutoExport.Problem) {
        let shown = visible()
        let wanted = RideAutoExport.notifies(before: before, after: after, notified: notified, visible: shown)
        // Marked notified only once actually posted: with notifications not allowed nothing is shown, so the kind counts
        // as not posted (as while Volt is in front) and a later failure of it posts once they are.
        let posted = wanted && notices.allowed
        notified = RideAutoExport.notifiedAfter(before: before, after: after, notified: notified, visible: shown || (wanted && !posted))
        if after == .NONE { notices.withdraw(.autoExport, RideAutoExportNotices.scope) }
        else if posted { notices.post(RideAutoExportNotices.request(after)) }
    }

    /// ScooterService.showAutoExportNotice's words for a failure kind.
    static func request(_ problem: RideAutoExport.Problem) -> NoticeRequest {
        NoticeRequest(kind: .autoExport, scope: scope, title: L.autoSaveFailed,
                      body: problem == .FOLDER ? L.autoSaveFolderNotice : L.autoSaveWriteNotice)
    }
}

extension AppModel {
    /// From makeNotices, after its observers: the runner's notice, its gate (the library open, and never once Back up &
    /// restore has stopped this model: ScooterService.startRideAutoExport's dataMaintenance) and the front-of-screen
    /// retry, kept with the notices' observers so stopForBackup removes it with them.
    func wireAutoSave(_ notices: Notices) {
        let autoSave = RideAutoExportNotices(notices: notices, visible: { [weak notices] in notices?.visibleSource() ?? false })
        notices.autoSave = autoSave
        let runner = rides.autoExport
        runner.ready = { [weak self, weak rides] in rides?.storageReady == true && self?.stoppedForBackup == false }
        let earlier = runner.done
        runner.done = { [weak autoSave] before, after, again in
            earlier?(before, after, again)
            autoSave?.finished(before: before, after: after)
        }
        notices.observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                                        queue: .main) { [weak runner] _ in runner?.cameToFront() })
    }
}
