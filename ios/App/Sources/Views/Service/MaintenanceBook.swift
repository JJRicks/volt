// The app's maintenance reminders (Android's ScooterService.maintenance and MaintenanceScreen's load and change): one
// MaintenanceKeeper over UserDefaults under Android's key names (maintenance_v1_<profile>, maintenance_seen_<profile>),
// fed by the connected scooter's odometer. Which document a page shows is Android's maintenanceScope: the active
// scooter's, or "simulation<id>" (kept in memory, never written) while the simulation runs.

import Combine
import Foundation
import VoltKit

/// The keeper's storage: the app's settings (Android's app_settings SharedPreferences).
final class UserDefaultsMaintenanceStorage: MaintenanceKeeper.Storage {
    private let defaults: UserDefaults
    init(_ defaults: UserDefaults) { self.defaults = defaults }
    func read(_ key: String) -> String? { defaults.string(forKey: key) }
    func write(_ key: String, _ value: String) { defaults.set(value, forKey: key) }
    func remove(_ key: String) { defaults.removeObject(forKey: key) }
}

final class MaintenanceBook: ObservableObject {
    let keeper: MaintenanceKeeper
    /// Bumped on every change, so pages showing a document redraw (Android's host.redraw()).
    @Published private(set) var revision = 0
    /// The scope the odometer last fed (Android's maintenanceFed): written out when the connection ends or moves on.
    private(set) var fed = ""
    /// Tests and renders: the clock and the zone (Android's System.currentTimeMillis and ZoneId.systemDefault).
    var now: () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
    var zone: () -> TimeZone = { TimeZone.current }
    /// The notifications lane's check points (ScooterService.observeMaintenance): a scope's first reading of a connection
    /// or a reading that changed the count (ended false), and the end of the connection that fed it (ended true).
    var checkPoint: ((_ scope: String, _ ended: Bool) -> Void)?

    init(storage: MaintenanceKeeper.Storage) { keeper = MaintenanceKeeper(storage) }

    /// Android's maintenanceScope(): the active scooter's id, or its simulation scope while one runs. A simulation with no
    /// saved scooter counts on the bare simulation scope ("simulation"), in memory; with neither there is no document.
    static func scope(active: UUID?, simulating: Bool) -> String {
        if simulating { return MaintenanceKeeper.simulationScope(active?.uuidString) }
        return active?.uuidString ?? ""
    }

    func load(_ scope: String) -> MaintenanceStore.Settings? { scope.isEmpty ? nil : keeper.load(scope) }

    /// Applies a change to a scope's document and redraws; false without a scope.
    @discardableResult
    func change(_ scope: String, _ change: (inout MaintenanceStore.Settings) -> Void) -> Bool {
        guard !scope.isEmpty else { return false }
        keeper.update(scope, change)
        revision += 1
        return true
    }

    func summary(_ scope: String) -> MaintenanceView.Summary? {
        scope.isEmpty ? nil : keeper.summary(scope, now(), zone())
    }

    /// When the scope's next snooze ends (the soonest snoozeUntil still ahead), or nil: a check due under it is due again
    /// then, so the dock draws again at that moment and shows its dot (#1078 r2 P3).
    func nextSnoozeEnd(_ scope: String) -> Int64? {
        guard let s = load(scope), s.on else { return nil }
        let now = now()
        return s.reminders.map(\.snoozeUntil).filter { $0 > now }.min()
    }

    /// One new odometer reading of the connected scooter (Android's observeMaintenance). A reading for another scope
    /// first writes out what the last one counted.
    @discardableResult
    func observe(_ scope: String, km: Double, bits: Int) -> MaintenanceDistance.Outcome? {
        guard !scope.isEmpty else { flush(); return nil }
        let first = scope != fed
        if first { flush(); fed = scope }
        let outcome = keeper.observe(scope, km, bits, now())
        if outcome != nil { revision += 1 }
        if first || outcome != nil { checkPoint?(scope, false) }
        return outcome
    }

    /// The connection ended: writes the distance counted and not yet written (Android's flushMaintenance).
    func flush() {
        guard !fed.isEmpty else { return }
        keeper.flush(fed)
        let ended = fed
        fed = ""
        checkPoint?(ended, true)
    }

    /// The app left the screen: writes what was counted, and goes on counting on the same scope.
    func writeOut() { if !fed.isEmpty { keeper.flush(fed) } }

    /// A forgotten scooter's reminders go with it (Android's MaintenanceKeeper.forget on Forget).
    func forget(_ id: UUID) {
        keeper.forget(id.uuidString)
        revision += 1
    }
}
