// The app's backup stores and its launch recovery (VoltKit's AppBackupStorage, AppStartup). VoltApp calls launch()
// first, before AppModel or anything else opens a store or reads a setting, a scooter, a ride or a recording: an
// interrupted restore is rolled back (or its record cleaned) and an interrupted settings write finished.
//
// DEBUG builds also take launch arguments, for tests and the coordinator, with no screen:
//   -voltBackupRestore <file> [-voltBackupPassword <text>] [-voltBackupReplace YES]   stage, plan with every suggested
//       destination (Add) or Replace everything, and apply, writers paused; the outcome goes to the log
//   -voltBackupWrite <file> -voltBackupPassword <text>                                 a complete backup of this phone
import Foundation
import os
import VoltKit

enum AppBackupHost {
    private(set) static var storage: AppBackupStorage?
    /// Set when launch recovery couldn't finish: the app keeps its stores closed and says so (tests set it).
    static var recoveryError: Error?
    private static let log = Logger(subsystem: "com.jjricks.volt", category: "backup")

    /// Android's files dir on the iPhone: Application Support (RideController keeps rides in its rides folder).
    static func root() -> URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// The app's stores: Application Support, the standard settings, the Keychain, and the saved scooter list the model
    /// uses too (UserDefaultsScooterListStorage over the same settings; the storage reads it afresh before every backup and
    /// restore, and a SavedScooterStore writes only onto the list as stored). The version code is Android's
    /// (AppBackup.ANDROID_VERSION_CODE), never the iPhone's build number.
    static func makeStorage(root: URL = root(), defaults: UserDefaults = .standard, secrets: SecretBackend = KeychainSecretBackend()) throws -> AppBackupStorage {
        try AppBackupStorage(root: root, defaults: defaults, scooters: SavedScooterStore(storage: UserDefaultsScooterListStorage(defaults: defaults), secrets: secrets),
                             secrets: secrets, versionCode: AppBackup.ANDROID_VERSION_CODE, history: SQLiteHistoryDatabase(), layouts: DashboardTransferLayoutReader())
    }

    /// The first call at launch.
    static func launch() {
        recover()
        #if DEBUG
        // Off the main thread, as every backup and restore runs (BackupFlow's worker); launch waits for it.
        let done = DispatchSemaphore(value: 0)
        BackupFlow.queue.async { debugActions(); done.signal() }
        done.wait()
        #endif
    }

    /// Launch recovery: at launch, and again when Back up & restore closes (AppSession.restart), so a restore whose
    /// rollback failed is finished or rolled back before a model opens the stores, as at a start. Also removes picked
    /// files' private copies an ended Volt left behind (BackupFlow.removeStaleSessions).
    static func recover() {
        BackupFlow.removeStaleSessions()
        do { storage = try AppStartup.recoverBeforeStores { try makeStorage() }; recoveryError = nil }
        catch { storage = nil; recoveryError = error; log.error("Backup recovery needs attention: \(String(describing: error), privacy: .public)") }
    }

    /// The app's writers, paused around every backup and restore (ScooterService.prepareDataMaintenance). A ride being
    /// recorded refuses both with Android's words (dataMaintenanceUnavailable), as do a Ride library still opening and
    /// the charging schedule's work (busy, measuring, a test). A pause ends the connection, its counted maintenance and
    /// readings written first (AppModel.dropConnection), so nothing writes settings or readings meanwhile. As on Android,
    /// the app starts afresh after a restore (the screens' job). Called once the model exists.
    static func register(_ model: AppModel) {
        let onMain = { (work: @escaping () -> Void) in if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) } }
        storage?.writers.register(BackupWriters.Writer(name: "app", busy: { [weak model] in
            var reason: String?
            onMain { reason = model.flatMap(busy) }
            return reason
        }, pause: { [weak model] in
            // Every backup and restore runs off the main thread (BackupFlow's worker): there the pause can wait for the
            // recorder's queue, and a ride start caught midway has reported itself on the main thread before busy is
            // asked again. A pause on the main thread would miss it, so it's a programming error.
            assert(!Thread.isMainThread, "Back up & restore must run off the main thread")
            // A promotion left open finishes first, so the backup reads each key with its own role (#789 r4).
            onMain { model?.dropConnection(); model?.finishPromotions() }
            // No automatic ride copy starts from here, and one that slipped in finishes first (it reads the ride stores).
            onMain { model?.rides.autoExport.pauseForBackup() }
            if !Thread.isMainThread { model?.rides.autoExport.waitForPass() }
            // The phone recorder last: a ride's stop hands it its final batch and STOP, which a backup right after copies.
            if !Thread.isMainThread { model?.rides.drain(); model?.charges.drain(); model?.phone.drain() }
            // The readings history's file is copied or replaced next: closed, its new work held until resume.
            model?.history.pauseForBackup()
        }, resume: { [weak model] in
            model?.history.resumeAfterBackup()
            DispatchQueue.main.async { model?.rides.autoExport.resumeAfterBackup() }
        }))
    }

    /// ScooterService.dataMaintenanceUnavailable's checks the iPhone has, in its order.
    static func busy(_ model: AppModel) -> String? {
        if model.rides.awaitingLibrary { return "service_maintenance_in_progress" }
        if model.rides.recording || model.charges.recording { return "service_stop_recording_first" }
        // rideAutoExportBusy: a ride's automatic copy is being written (it reads the ride stores a restore replaces).
        if model.rides.autoExport.busy { return "service_wait_auto_save" }
        let schedule = model.chargeSchedule
        if model.charges.exporting { return "service_finish_charge_export" }
        if schedule.controller.busy() { return "service_wait_charging_schedule" }
        if schedule.measure.measuring() { return "service_wait_measuring" }
        if schedule.controller.testing() { return "service_wait_schedule_test" }
        return nil
    }

    #if DEBUG
    private static func debugActions() {
        guard let storage else { return }
        let args = UserDefaults.standard
        let password = args.string(forKey: "voltBackupPassword")
        if let path = args.string(forKey: "voltBackupRestore"), !path.isEmpty {
            do {
                let prepared = try AppBackup.stage(storage, file: URL(fileURLWithPath: path), password: password)
                let replace = args.bool(forKey: "voltBackupReplace")
                var chosen = OrderedMap<String>()
                if !replace { for d in try AppBackup.destinations(storage, prepared, BackupArchive.CATEGORIES) { chosen.put(d.source, d.suggested ?? BackupArchive.SKIP) } }
                let plan = try AppBackup.plan(storage, prepared, prepared.categories.keys, replace: replace, chosen: replace ? nil : chosen)
                try AppBackup.apply(storage, plan)
                log.notice("Debug restore applied: \(plan.lines.count) review lines")
            } catch { log.error("Debug restore refused: \(String(describing: error), privacy: .public)") }
        }
        if let path = args.string(forKey: "voltBackupWrite"), !path.isEmpty, let password {
            do { try AppBackup.write(storage, to: URL(fileURLWithPath: path), password: password, categories: BackupArchive.CATEGORIES); log.notice("Debug backup written") }
            catch { log.error("Debug backup refused: \(String(describing: error), privacy: .public)") }
        }
    }
    #endif
}
