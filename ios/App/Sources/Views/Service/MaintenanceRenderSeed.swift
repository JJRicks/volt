// Renders only: made-up reminders for the active scooter, so the Service and Maintenance renders show a reminder due,
// one coming up soon, one snoozed, one waiting and one done before (no real scooter's data).

#if DEBUG
import Foundation
import VoltKit

enum MaintenanceRenderSeed {
    static func seed(_ model: AppModel, on: Bool = true, reminders: Bool = true) {
        let scope: String = model.maintenanceScope
        let now: Int64 = model.maintenance.now()
        let zone: TimeZone = model.maintenance.zone()
        let day: Int64 = 86_400_000
        model.maintenance.change(scope) { x in
            x.on = on
            _ = x.distance.observe(2009.4, 32, now - 40 * day)
            _ = x.distance.observe(2347.5, 32, now - 2 * 3_600_000)
            let acc: Double = x.distance.accumulatedKm
            guard reminders else { return }
            func add(_ r: MaintenancePolicy.Reminder?) { if let r { _ = MaintenancePolicy.add(&x.reminders, r) } }
            add(MaintenancePolicy.create(id: "brakes", task: MaintenanceDefaults.brakes, name: "", km: 482.8032, days: 0, months: 0,
                                         notify: true, baseWall: now - 60 * day, baseAccKm: acc - 500, nowWall: now - 60 * day))
            add(MaintenancePolicy.create(id: "pressure", task: MaintenanceDefaults.tirePressure, name: "", km: nil, days: 14, months: 0,
                                         notify: true, baseWall: now - 12 * day, baseAccKm: .nan, nowWall: now - 12 * day))
            var steering = MaintenancePolicy.create(id: "steering", task: MaintenanceDefaults.steering, name: "", km: 1000, days: 0, months: 12,
                                                    notify: true, baseWall: now - 200 * day, baseAccKm: acc - 120, nowWall: now - 200 * day)
            if steering != nil {
                MaintenancePolicy.markDone(&steering!, doneWall: now - 30 * day, accKmThen: acc - 90, nowWall: now - 30 * day)
            }
            add(steering)
            var bolts = MaintenancePolicy.create(id: "bolts", task: MaintenanceDefaults.boltsFolding, name: "", km: nil, days: 0, months: 3,
                                                 notify: true, baseWall: now - 95 * day, baseAccKm: .nan, nowWall: now - 95 * day)
            if bolts != nil { _ = MaintenancePolicy.snooze(&bolts!, days: 3, nowWall: now - day, accKmNow: acc, zone: zone) }
            add(bolts)
            add(MaintenancePolicy.create(id: "kickstand", task: "", name: "Kickstand spring", km: nil, days: 0, months: 6,
                                         notify: false, baseWall: now - 20 * day, baseAccKm: .nan, nowWall: now - 20 * day))
        }
    }
}
#endif
