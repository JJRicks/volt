// The one call the app makes at launch (DataMaintenance.ensureRecovered): finish or roll back an interrupted restore
// before anything reads a setting, a scooter, a ride or a recording. Order as Android's: the app-data transaction (and
// the older full restore's), then the ride-only transaction. A failure leaves every record in place for the next launch;
// the app must then keep its stores closed and say an interrupted restore needs recovery.
import Foundation

public enum BackupRecovery {
    /// Whether a restore or a staging was left behind (cheap: lists two folders, reads nothing else).
    public static func needed(_ app: BackupRestoreStorage, rides: RideRestoreStorage) -> Bool {
        BackupTransaction.needsRecovery(app) || RideArchive.needsRecovery(rides)
    }
    /// Recovers both transactions; true if a restore was rolled back. Repeatable.
    @discardableResult
    public static func atLaunch(_ app: BackupRestoreStorage, rides: RideRestoreStorage) throws -> Bool {
        let rolledBack = try BackupTransaction.recover(app)
        try RideArchive.recover(rides)
        return rolledBack
    }
}
