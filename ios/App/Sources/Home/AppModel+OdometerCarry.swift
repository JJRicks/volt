// The odometer carry-over on the iPhone (ScooterService's OdometerCarry.Keeper use): each real scooter's lifetime
// odometer record in Volt's settings, fed by every new odometer reading, written when worth it and at each kept
// snapshot, adopted from a forgotten profile of the same scooter on its serial match. Home's odometer shows the record's
// total; the explanation and Remove are Home's (OdometerCarrySheet). Simulations never touch it.

import Foundation
import ObjectiveC
import VoltKit

extension AppModel {
    private static var odometerCarryKey: UInt8 = 0

    /// One keeper over the app's settings (Android's app_settings `odometer_record` + profile id).
    var odometerCarry: OdometerCarry.Keeper {
        if let k = objc_getAssociatedObject(self, &AppModel.odometerCarryKey) as? OdometerCarry.Keeper { return k }
        let k = OdometerCarry.Keeper(UserDefaultsMaintenanceStorage(settings))
        objc_setAssociatedObject(self, &AppModel.odometerCarryKey, k, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return k
    }

    /// The record of the scooter Home shows (nil for the simulation or no scooter).
    var odometerRecord: OdometerCarry? {
        guard let c = connection, !c.isSimulated, let id = c.scooterID else { return nil }
        return odometerCarry.load(id.uuidString)
    }

    func wireOdometerCarry(_ c: ScooterConnection, _ id: UUID) {
        let keeper = odometerCarry, profile = id.uuidString
        c.onOdometerReading = { [weak self] km, bits, extended, frame in
            let before = keeper.load(profile).carries.count
            keeper.observe(profile, km, bits: bits, extended: extended, frame: frame, wall: Int64(Date().timeIntervalSince1970 * 1000))
            if keeper.load(profile).carries.count != before { self?.objectWillChange.send() }
        }
        c.odometerShown = { raw, live, bits, extended, wall in
            let record = keeper.load(profile)
            return live ? record.shownKm(raw, capturedWallMs: wall, live: true, bits: bits, extended: extended)
                : record.shownKm(raw, capturedWallMs: wall, live: false)
        }
        c.odometerShownWall = { raw, live, wall in keeper.load(profile).shownWallMs(raw, capturedWallMs: wall, live: live) }
        let kept = c.onLastKnown
        c.onLastKnown = { snapshot in kept?(snapshot); keeper.flush(profile) }
        let opened = c.onOpened
        c.onOpened = { [weak self] serial, candidate, pid in
            opened?(serial, candidate, pid)
            if keeper.adopt(profile, serial: serial) { self?.objectWillChange.send() }
        }
    }

    /// The rider opened the explanation: the number stops asking for attention.
    func acknowledgeOdometerCarry() {
        guard let id = connection?.scooterID, odometerCarry.acknowledge(id.uuidString) else { return }
        objectWillChange.send()
        connection?.refresh()
    }

    /// Remove: the latest carry-over goes. Whether one did.
    @discardableResult
    func undoOdometerCarry() -> Bool {
        guard let id = connection?.scooterID, odometerCarry.undo(id.uuidString) else { return false }
        objectWillChange.send()
        connection?.refresh()
        return true
    }
}
