// Range follows the drive mode: Android's ScooterService.followRangeMode, driving VoltKit's RangeFollowPolicy for the
// connected scooter. With the scooter's "Follow riding mode" choice on (range_follow_mode_<id>, on unless turned off),
// a parked UT5 MAX's range estimate is set to match its drive mode: Sport → Sport estimate (3); Eco or Walk → Eco
// estimate (4), or D-mode (2) on firmware that offers only D/S. At most one try per scooter and drive mode, kept across
// reconnects, so a refused or unconfirmed write is never repeated.
//
// The trigger: every change of the connection (its reports included, Android's changed()) and a once-a-second tick
// (Android's service tick). The guards, in Android's order: Scheduled charging busy; Volt's own write of the range in
// progress (selectingRange); a running compatibility check (ble.discovering()) or Experimental controls try
// (ble.testing(): Session.testing). Then RangeFollowPolicy.next decides on
// the drive mode's reading being under 7 s old with a status under 7 s old, on the scooter Home shows (fresh); the
// link up (connected); up, owner-checked and parked (ready && stationary); no change of any control in flight (busy);
// and the choice (enabled).
//
// The only write: the range estimate (`range_algorithm`), through ScooterConnection.change with origin
// AUTOMATIC_RANGE_FOLLOW, the Controls page's own path, so MutationGate admits it only on the UT5 MAX layer and refuses
// it during a compatibility check or a guided test, and CapabilityResolver decides as for the rider's tap. Nothing else
// is ever written. The simulator's tries have their own key (RangeFollowPolicy.simulationKey), forgotten whenever a
// simulation starts or ends, so neither side's try carries into the other.
//
// iPhone differences (IOS-ANDROID-DIFFERENCES.md): "Parked" is the session's motion report for the
// simulation too (Android's simulation always counts as parked), as the gate itself judges it: a simulated ride waits
// until it stops, and isn't counted as a try meanwhile. And (#878 r1) the rider's lock tap goes first: nothing is asked
// for while one waits; a write queued behind a read in flight goes out only while the scooter is still parked and no
// lock tap waits, else it is cancelled unsent and not counted as the try (Session.holdUnsent); and a tap behind a write
// already out waits for that write's end (its 6.5 s change timeout at the latest; LockTapQueue's holdUntil).

import Combine
import Foundation
import VoltKit

final class RangeFollowHub {
    /// The feature the follower writes, and the only one.
    static let feature = "range_algorithm"
    /// ScooterService.followRangeMode's freshness bound for the drive mode's reading and the status (ms).
    static let freshMs: Int64 = 7000

    private weak var model: AppModel?
    /// What has been tried, per scooter and drive mode (ScooterService.rangeFollowPolicy).
    let policy = RangeFollowPolicy()
    /// The write is being asked for (ScooterService.selectingRange): no second look from inside it.
    private var selecting = false
    private var connectionWatch: AnyCancellable?, modelWatch: AnyCancellable?
    private var timer: Timer?

    /// Tests: every write asked for, in order (the range estimate's value).
    private(set) var log: [Int] = []
    /// Tests: stands in for the connection's change (the range estimate's value asked for).
    var changeSource: ((ScooterConnection, Int) -> ChangeRequest)?
    /// Tests: stands in for Session.testing (a try needs a saved scooter's journal, which the simulator has none of).
    var testingSource: ((Session) -> Bool)?

    init(model: AppModel) {
        self.model = model
        modelWatch = model.$connection.sink { [weak self] next in DispatchQueue.main.async { self?.attach(next) } }
    }

    private func attach(_ next: ScooterConnection?) {
        connectionWatch = next?.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.observe() } }
        timer?.invalidate()
        timer = next == nil ? nil : Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.observe() }
        observe()
    }

    /// ScooterService.setSimulation: a simulation started or ended; only the simulator's tries are forgotten.
    func simulationToggled() { policy.forgetSimulation() }

    /// ScooterService.followRidingMode: the choice changed; every try is forgotten and the follower looks at once.
    func choiceChanged() {
        policy.reset()
        observe()
    }

    /// ScooterService.followRangeMode.
    func observe() {
        // A backup or restore has Volt's service stopped on Android (destroyed): nothing is written.
        guard let model, !model.stoppedForBackup else { return }
        if model.chargeSchedule.controller.busy() { return }
        let c = model.connection, s = c?.session
        // A running compatibility check or guided test holds every automatic write (MutationGate refuses them too).
        if selecting || s?.discovering == true || s.map({ testingSource?($0) ?? $0.testing }) == true { return }
        // The rider's lock tap waiting to go out goes first (iPhone only, #878 r1).
        if lockTapWaiting() { return }
        let simulating = c?.isSimulated == true
        let profile = model.activeScooter
        // ble.profile(): the scooter the link is bound to (the simulation stands in for the one Home shows).
        let sameProfile = profile != nil && c != nil && (simulating || c?.scooterID == profile?.id)
        var mode: Double?
        var fresh = false
        if let s {
            let now = s.runtime.nowMs
            let metric = s.telemetry.metric("driving_mode")
            mode = metric?.numericValue
            let status = s.status
            let statusAge = status.observedMs <= 0 ? Int64.max : now - status.observedMs
            if let metric, sameProfile, metric.numericValue != nil, metric.updatedMs > 0, now >= metric.updatedMs,
               now - metric.updatedMs <= Self.freshMs, statusAge <= Self.freshMs {
                fresh = true
            }
        }
        let attempts = profile.map { simulating ? RangeFollowPolicy.simulationKey($0.id.uuidString) : $0.id.uuidString } ?? ""
        // modelDescriptor(profile): the simulation's live model, else the saved scooter's.
        let descriptor = simulating ? s?.descriptor : profile.map { DeviceDescriptor.of(serial: $0.serial, advertisedPid: $0.advertisedPid) }
        let decision = s?.decision(Self.feature)
        // ble.featureChoices / featureValue: the values offered now and the value the scooter last reported.
        let offered = decision?.values ?? []
        let current = s.flatMap { s in decision.flatMap { s.lastReported(Self.feature, $0) } }
        // ble.connected() and ble.ready(): the link is up and owner-checked; ble.stationary(): a fresh motion report shows
        // the scooter parked.
        let up = c?.phase == .ready && s?.state == .ready
        let target = policy.next(profile: attempts, pid: ModelRegistry.rangeFollowProduct(descriptor), mode: mode,
                                 offered: offered, current: current, connected: up, ready: up && s?.stationary == true,
                                 busy: s?.pendingChange != nil, fresh: fresh, enabled: model.followsRidingMode)
        guard let target, let c else { return }
        selecting = true
        defer { selecting = false }
        log.append(target)
        let request = changeSource?(c, target) ?? c.change(Self.feature, to: target, origin: .automaticRangeFollow)
        // The parked look above is the request's; a frame queued behind a read in flight goes out later. It goes out only
        // while the scooter is still parked and no lock tap waits; otherwise it is cancelled unsent, and as nothing
        // reached the scooter the try doesn't count (#878 r1; iPhone only, Android sends it as queued).
        // Which closed it is kept from the look that found it closed (the hold latches): moving reports MOVING; giving way
        // to the rider's lock tap is a plain cancel, no refusal and no row message (#914 r1).
        if case .sent = request, let s {
            let why = HoldReason()
            s.holdUnsent(Self.feature, condition: { [weak self, weak s] in
                let parked = s?.stationary == true, tap = self?.lockTapWaiting() == true
                if parked && !tap { return true }
                why.reason = Self.closedReason(moving: s?.moving == true)
                return false
            }, closed: { [weak self] in self?.policy.forgetUnsent(profile: attempts) }, reason: { why.reason })
        }
    }

    /// Why a held write's condition closed: the scooter moved (MOVING), or nil for a plain cancel.
    private final class HoldReason { var reason: CapabilityResolver.Reason? = .moving }

    /// What a held write's cancel reports when its condition closes (iPhone only; Android sends it as queued): MOVING
    /// only for real movement (Session.moving: a fresh motion report showing speed or a driving state). Anything else,
    /// a motion report merely gone stale or the rider's lock tap waiting, is a plain cancel (nil): logged CANCELLED with
    /// no refusal and nothing on the Range row, as nothing reached the scooter and following tries again once parked
    /// (#914 r1, r2, r3).
    static func closedReason(moving: Bool) -> CapabilityResolver.Reason? { moving ? .moving : nil }

    /// A lock tap waiting to go out, Home's or riding mode's (iPhone only, #878 r1): the rider's tap goes before range
    /// following's write, which neither starts nor leaves the phone meanwhile.
    func lockTapWaiting() -> Bool {
        model?.connection?.homeLockQueue.waiting == true || RidingHost.shared.model?.lockQueue.waiting == true
    }
}
