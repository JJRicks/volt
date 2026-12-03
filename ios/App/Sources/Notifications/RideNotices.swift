// A ride that ends by itself (Android's ScooterService.autoStopRide and showAutoStopNotice, id 72): the notice when Volt
// ended a ride automatically, withdrawn when a new ride begins.
//
// What iOS can't do and how it's handled: Android's service ticks every second, so a countdown (parked grace, went
// quiet, no motion) ends the ride on time even out of sight. A suspended iPhone app runs no timers: the ride is ended at
// the next wake, as of the countdown's deadline (RideController.overdueStop). So while a countdown runs and Volt is out of
// sight (about to be suspended), a notice is planned for the deadline, saying only that the ride ended ("Ride ended
// automatically", true whether the ride is then kept or too short to keep); it is withdrawn if the ride goes on. The stop
// itself, when Volt runs it, posts Android's notice in its place (or withdraws it for a ride too short to keep, which
// Android doesn't announce).

import Foundation
import VoltKit

final class RideNotices {
    private let notices: Notices
    /// The scooter a ride is being recorded on (its saved id), "" with none.
    private let scope: () -> String
    private let visible: () -> Bool
    private let zone: () -> TimeZone
    /// The running countdown's deadline as a wall time, nil with none.
    private(set) var deadlineWall: Int64?
    /// The scope a planned notice was planned for.
    private var plannedScope: String?
    /// The scope of the last notice posted (Android's single id 72: a new ride withdraws it whatever the scooter).
    private var postedScope: String?

    /// The ride being recorded (its id), nil with none.
    private let rideId: () -> String?
    /// Where the announced end is kept, so it outlives the process: recovery ends the ride as of that deadline once it
    /// has passed (RideController.announcedEnd), or takes the notice back when the ride resumes before it.
    private let defaults: UserDefaults?
    static let announcedKey = "ios_ride_end_announced"

    init(notices: Notices, scope: @escaping () -> String, visible: @escaping () -> Bool, zone: @escaping () -> TimeZone,
         rideId: @escaping () -> String? = { nil }, defaults: UserDefaults? = nil) {
        self.notices = notices; self.scope = scope; self.visible = visible; self.zone = zone
        self.rideId = rideId; self.defaults = defaults
    }

    /// The announced end kept for a ride: its deadline and the countdown's reason (nil when an earlier build kept none),
    /// nil when none was announced for it.
    func announcedEnd(_ ride: String) -> (deadline: Int64, reason: String?)? {
        guard let kept = announced, kept.ride == ride else { return nil }
        return (kept.deadline, kept.reason)
    }

    /// Recovery at launch is done: the ride that resumed (nil for none). A ride that resumed before its announced end
    /// takes the planned notice back (its countdown went with the old process); one ended as of it already posted the
    /// stop's notice (stopped). Either way the kept plan goes. A launch that recovers nothing (a background refresh)
    /// never gets here, so a plan for a ride still counting down is left alone (#721 r1 gate 5). A ride held by a failed
    /// save (`held`) keeps its announced end, so a later launch still ends it as of the deadline (#731 F10). A plan from
    /// a build that kept no announced end is taken back when the ride resumes (#731 F09).
    func recovered(_ resumed: String?, held: Bool = false) {
        guard !held else { return }
        guard let kept = announced else {
            let s = scope()
            if resumed != nil && !s.isEmpty { notices.withdrawPlanned(.autoStop, s) }
            return
        }
        if resumed == kept.ride || resumed == nil { notices.withdrawPlanned(.autoStop, kept.scope) }
        forgetAnnounced()
    }

    /// "ride|deadline|scope|reason" (an earlier build's has no reason).
    private var announced: (ride: String, deadline: Int64, scope: String, reason: String?)? {
        guard let text = defaults?.string(forKey: RideNotices.announcedKey) else { return nil }
        let parts = text.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 3, let deadline = Int64(parts[1]), !parts[0].isEmpty else { return nil }
        let reason = parts.count > 3 ? parts[3...].joined(separator: "|") : ""
        return (parts[0], deadline, parts[2], reason.isEmpty ? nil : reason)
    }
    private func forgetAnnounced() { defaults?.removeObject(forKey: RideNotices.announcedKey) }

    /// Each recording step: the running countdown's deadline (nil when none runs). Out of sight it is planned at once; a
    /// countdown that stopped (the ride went on) takes its plan back.
    func countdown(_ wall: Int64?, reason: String? = nil) {
        deadlineWall = wall
        deadlineReason = reason
        if let wall { if !visible() { plan(wall) } } else { withdrawPlan() }
    }
    /// The running countdown's reason (RideRecorder.countdownReason), kept with the announced end.
    private var deadlineReason: String?

    /// Volt left the screen (iOS will suspend it soon): a running countdown's end is planned.
    func wentOffScreen() { if let deadlineWall { plan(deadlineWall) } }
    /// Volt is in front: its own tick ends the ride on time, so the plan goes.
    func cameOnScreen() { withdrawPlan() }

    /// A ride began (beginRide: cancelAutoStopNotice).
    func began() {
        withdrawPlan()
        forgetAnnounced()
        for s in Set([postedScope, scope()].compactMap { $0 }) where !s.isEmpty { notices.withdraw(.autoStop, s) }
        postedScope = nil
    }

    /// A ride stopped. An automatic end that kept the ride posts Android's notice; one too short to keep says nothing (and
    /// a planned notice for it goes).
    func stopped(_ outcome: RideRecorder.StopOutcome?) {
        stopped(reason: outcome?.reason ?? "", ride: outcome?.summary, discarded: outcome?.discarded ?? false)
    }
    /// A stop: its reason ("" for the rider's), the ride read back, and whether it was too short to keep.
    func stopped(reason: String, ride: RideStore.Summary?, discarded: Bool) {
        let planned = plannedScope ?? announced?.scope
        withdrawPlan()
        forgetAnnounced()
        deadlineWall = nil
        guard !reason.isEmpty, reason != RideStore.stopCharging else { return }
        let rideScope = ride?.scooterId ?? planned ?? scope()
        if discarded {
            if let planned { notices.withdraw(.autoStop, planned) }
            return
        }
        let end = ride.map { L.clock($0.shownEndWallMs, zone: zone()) }
        notices.post(NoticeRequest(kind: .autoStop, scope: rideScope, title: L.rideAutoStopTitle,
                                   body: L.rideAutoStopText(reason: reason, ride: ride, shownEnd: end)))
        postedScope = rideScope
    }

    private func plan(_ wall: Int64) {
        let s = scope()
        guard !s.isEmpty else { return }
        if let old = plannedScope, old != s { notices.withdrawPlanned(.autoStop, old) }
        plannedScope = s
        if let ride = rideId() {
            defaults?.set(ride + "|" + String(wall) + "|" + s + "|" + (deadlineReason ?? ""), forKey: RideNotices.announcedKey)
        }
        notices.plan(NoticeRequest(kind: .autoStop, scope: s, title: L.rideEndedAutoTitle, body: "",
                                   at: MaintenanceNotices.fields(wall, zone: zone())))
    }

    /// Takes back the plan this process made (one kept from an earlier run waits for recovery).
    private func withdrawPlan() {
        guard let s = plannedScope else { return }
        plannedScope = nil
        forgetAnnounced()
        notices.withdrawPlanned(.autoStop, s)
    }
}
