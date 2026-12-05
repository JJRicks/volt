// DEBUG renders of Back up & restore (-voltRender backup-<step>), on made-up data only: a "source" phone in a private
// folder (two scooters, one with a made-up owner key, a few settings, three rides) writes a backup with VoltKit's own
// writer, and the page restores it onto a "this phone" with one scooter of its own, step by step, with the worker
// run inline so each step is drawn as it stands. Nothing here touches the app's stores, the Keychain or real files.
//
//   -voltRender backup-restore | backup-password | backup-password-error | backup-categories | backup-categories-replace |
//               backup-scooters | backup-review | backup-review-replace | backup-refused | backup-busy | backup-done |
//               backup-form | backup-form-error | backup-forget-owner | backup-forget-saved
#if DEBUG
import Foundation
import VoltKit

enum BackupRenders {
    static let password = "a made-up render password"
    static let renderKey = "860012345678"
    static let mine = UUID(uuidString: "C0000000-0000-4000-8000-00000000000C")!

    /// The page for a backup-* render, or nil for any other screen.
    static func flow(_ screen: String) -> BackupFlow? {
        guard screen.hasPrefix("backup-"), !screen.hasPrefix("backup-forget") else { return nil }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("volt-render-backup", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        guard let file = try? sourceBackup(root), let phone = try? storage(root.appendingPathComponent("phone"), suite: "volt-render-backup-phone") else { return nil }
        try? phone.keys.save(renderKey, for: mine)
        phone.scooters.put(SavedScooter(id: mine, name: "Commuter", hardwareAddress: "02:00:00:00:00:0C", serial: "N2538000US0000009"))
        if screen.hasPrefix("backup-form") {
            let f = BackupFlow(mode: .backUp, storage: phone, folder: root.appendingPathComponent("session"))
            if screen == "backup-form-error" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { f.createBackup(password: "short", repeated: "short") }
            }
            return f
        }
        let f = BackupFlow(mode: .restore, storage: phone, folder: root.appendingPathComponent("session"))
        f.worker = { $0() }
        f.toMain = { $0() }
        if screen == "backup-restore" { return f }
        if screen == "backup-busy" { f.worker = { _ in } }
        f.picked(file)
        switch screen {
        case "backup-password": return f
        case "backup-password-error": f.open(password: "not the password"); return f
        case "backup-busy": f.open(password: password); return f
        default: break
        }
        f.open(password: password)
        if screen == "backup-categories" { return f }
        if screen == "backup-categories-replace" { f.setReplaceAll(true); return f }
        if screen == "backup-refused" { f.setReplaceAll(true); f.next(); return f }
        f.setReplaceAll(false)
        f.next()
        if screen == "backup-scooters" { return f }
        if screen == "backup-review-replace" {
            UserDefaultsPrefStorage(phone.defaults).set(nil, "app_settings", "key_backup" + mine.uuidString)
            AppBackup.recordSaved(settings: phone.defaults, keys: phone.keys, mine)
            let g = BackupFlow(mode: .restore, storage: phone, folder: root.appendingPathComponent("session-2"))
            g.worker = { $0() }; g.toMain = { $0() }
            g.picked(file); g.open(password: password); g.setReplaceAll(true); g.next()
            return g
        }
        f.reviewChoices()
        if screen == "backup-review" { return f }
        // backup-close: Close on the review step, nothing changed yet: its question.
        if screen == "backup-close" { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { f.confirmingClose = true }; return f }
        if screen == "backup-done" { f.apply() }
        return f
    }

    static func storage(_ root: URL, suite: String) throws -> AppBackupStorage {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return try AppBackupStorage(root: root, defaults: defaults, scooters: SavedScooterStore(storage: InMemoryScooterListStorage()),
                                    secrets: InMemorySecretBackend(), versionCode: AppBackup.ANDROID_VERSION_CODE,
                                    history: FixtureHistoryDatabase(), layouts: DashboardTransferLayoutReader())
    }

    /// The source phone's complete backup: "Fold UT5" (with the made-up key) and "Spare", three rides, a few settings.
    static func sourceBackup(_ root: URL) throws -> URL {
        let source = try storage(root.appendingPathComponent("source"), suite: "volt-render-backup-source")
        let fold = UUID(uuidString: "A0000000-0000-4000-8000-00000000000A")!, spare = UUID(uuidString: "B0000000-0000-4000-8000-00000000000B")!
        try source.keys.save("ABCDEF012345", for: fold)
        source.scooters.put(SavedScooter(id: fold, name: "Fold UT5", hardwareAddress: "02:00:00:00:00:0A", serial: "N2538000US0000001"))
        source.scooters.put(SavedScooter(id: spare, name: "Spare", hardwareAddress: "02:00:00:00:00:0B"))
        let prefs = UserDefaultsPrefStorage(source.defaults)
        prefs.set(.string("km"), "app_settings", "units")
        prefs.set(.string("dark"), "app_settings", "theme")
        prefs.set(.boolean(true), "app_settings", "haptics_enabled")
        seedRides(source.files, scooter: fold.uuidString)
        let file = root.appendingPathComponent("volt-full-render.voltbackup")
        try AppBackup.write(source, to: file, password: password, categories: BackupArchive.CATEGORIES, record: false)
        return file
    }

    static func seedRides(_ files: URL, scooter: String) {
        guard let library = try? RideLibrary(directory: files.appendingPathComponent("rides", isDirectory: true)) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000), day: Int64 = 86_400_000
        for (i, start) in [now - day, now - 3 * day, now - 9 * day].enumerated() {
            guard (try? library.start(scooterId: scooter, label: "", wallMs: start, monoMs: 0)) != nil else { continue }
            let seconds = 300 + i * 120
            for t in stride(from: 0, to: seconds, by: 5) {
                let ms = Int64(t) * 1000
                try? library.sample(wallMs: start + ms, monoMs: ms, readings: [
                    ("speed_kmh", RideJournal.Reading(number: 18.5, sourceCmd: 0x92, updatedMonoMs: ms)),
                    ("odometer_km", RideJournal.Reading(number: 100 + Double(t) * 0.005, sourceCmd: 0x92, updatedMonoMs: ms))])
            }
            _ = try? library.stop(wallMs: start + Int64(seconds) * 1000, monoMs: Int64(seconds) * 1000)
        }
    }
}
#endif
