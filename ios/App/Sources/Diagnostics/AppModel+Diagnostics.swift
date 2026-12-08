// The report diagnostics in the app (Android's BleController.recordDiagnostic / commands.record and
// ScooterService.diagnosticsBundle): the connection and command logs fed from each connection, and the diagnostics file
// built when a report is prepared, read from every source once and checked by DiagnosticsBundle.json before it goes
// anywhere. Nothing is sent: the owner reads the email and presses Send.
import CoreBluetooth
import SwiftUI
import UIKit
import VoltKit

extension AppModel {
    /// Application Support/diagnostics (the logs) and the crash note; never in a backup (Android's no-backup folder).
    static func diagnosticsFolder(_ root: URL?) -> URL {
        (root ?? RideController.applicationSupport()).appendingPathComponent("diagnostics", isDirectory: true)
    }
    /// The Experimental tries' journal (Android's no-backup compat-tests), beside the logs.
    static func testJournalURL(_ root: URL?) -> URL { diagnosticsFolder(root).appendingPathComponent("compat-tests") }
    /// Makes the logs' folder and keeps it out of iCloud backups, as Android keeps them in no-backup storage.
    static func prepareDiagnosticsFolder(_ folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        RideController.excludeFromBackup(folder)
    }
    static var crashFile: URL { diagnosticsFolder(nil).appendingPathComponent(CrashRecord.FILE_NAME) }

    static var appVersion: String { AppVersionName.name }
    static var buildNumber: Int64 { Int64(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0 }
    static var iosVersion: String { UIDevice.current.systemVersion }
    /// The model identifier ("iPhone16,1"): the phone's kind, never its name.
    static var phoneModel: String {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        // The simulator reports the Mac's architecture; it names the iPhone it simulates here.
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty { return simulated }
        return machine.isEmpty ? "unknown" : machine
    }

    /// Feeds the two logs from this connection: its connection events (real scooters only, as BleController skips a
    /// simulation's) and every change's end or refusal, after a session header naming the model and firmware.
    func wireDiagnostics(_ c: ScooterConnection, _ id: UUID?) {
        let connections = connectionLog, commands = commandLog, journal = connectJournal
        let profile = id?.uuidString
        if let profile { journal.attempt(profile) }
        c.onDiagnostic = { [weak self, weak c] reason, code, phase in
            guard let c, !c.isSimulated else { return }
            let r = ConnectionEventLog.Record(wallMs: Int64(Date().timeIntervalSince1970 * 1000), elapsedMs: AppModel.uptimeMs(), reason: reason,
                                              statusCode: code, visible: UIApplication.shared.applicationState == .active,
                                              recording: self?.workReasons.recording == true, phase: phase, statusAgeMs: -1, frameAgeMs: -1)
            guard let r else { return }
            connections.record(r)
            journal.record(profile, r)
        }
        // The activity lines the Couldn't connect report may share (ConnectionReport.safe keeps only protocol steps and
        // fixed notices), real scooters only.
        c.onLinkMtu = { [weak c] mtu in
            guard let c, !c.isSimulated else { return }
            journal.linkMtu(profile, mtu)
        }
        c.onActivityLine = { [weak c] line in
            guard let c, !c.isSimulated else { return }
            journal.line(profile, line)
        }
        // One session header per session, again once its firmware is known (BleController.commandSession).
        var headed: (session: ObjectIdentifier, firmware: Bool)?
        c.onCommand = { [weak c] session, outcome, refused in
            guard let c else { return }
            let wall = Int64(Date().timeIntervalSince1970 * 1000)
            if let session {
                let d = session.descriptor
                let key = ObjectIdentifier(session)
                if headed?.session != key || (!headed!.firmware && d.firmwareThisSession),
                   let header = CommandLog.session(d, appVersion: AppModel.appVersion, wallMs: wall, simulated: c.isSimulated) {
                    commands.record(header)
                    headed = (key, d.firmwareThisSession)
                }
            }
            if let refused { commands.record(refused) }
            // A release's own end (reply, timeout, closed, dropped unsent) is the session's: ChangeOutcome.release doesn't carry it.
            // The change's own origin: a try is TRY / GUIDED_TEST, a Set back RESTORE / GUIDED_RESTORE (commandKind).
            if let outcome, let event = CommandLog.command(for: outcome, wallMs: wall, origin: session?.finishingOrigin ?? .user,
                                                           release: session?.releaseEnd) { commands.record(event) }
        }
    }

    /// Milliseconds since the phone started (Android's elapsedRealtime), for the log's clock-change check.
    static func uptimeMs() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

    /// ScooterService.diagnosticsBundle: the file a report email attaches, or nil when it would carry a private value
    /// (or can't be built). Main thread; it reads only what is in memory and the small log and crash files.
    /// report: the compatibility report this file goes with (its email), else the connection's last finished check.
    func diagnosticsFile(report: CompatibilityReport? = nil) -> String? {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let c = connection
        let simulated = c?.isSimulated == true && c?.phase != .closed
        let selected = activeScooter
        let events = connectionLog.snapshot()
        let live = c?.diagnosticReadings
        let bundle = DiagnosticsBundle(appVersion: AppModel.appVersion, createdWallMs: now, simulated: simulated)
            .phone(iosVersion: AppModel.iosVersion, model: AppModel.phoneModel)
        bundle.app(versionCode: AppModel.buildNumber, installer: AppModel.installSource).phoneState(diagnosticsDevice())
        bundle.settings(settings.dictionaryRepresentation(), profileId: selected?.id.uuidString)
            .scooterSetup(diagnosticsSetup())
            .report((report ?? c?.compatibilityReport())?.tree)
            .connections(events, loaded: connectionLog.loaded, healthy: connectionLog.storageHealthy)
            .commands(commandLog.snapshot(), loaded: commandLog.loaded, healthy: commandLog.storageHealthy)
            .readings(live?.metrics ?? [], nowElapsedMs: live?.nowMs ?? 0)
            .tally(live?.tally, simulated: simulated)
            .pushFrames(nil)
            .chargeSchedule(chargeSchedule.controller.diagnostics())
        var recordings = DiagnosticsBundle.Recordings()
        recordings.nowWallMs = now
        // The folders the recorders use (Application Support, or a test's own root).
        let root = rides.root
        recordings.rideFolder = root.appendingPathComponent("rides"); recordings.phoneRideFolder = root.appendingPathComponent("phone-rides")
        recordings.chargeFolder = charges.root.appendingPathComponent("charge-recordings")
        // The summaries in memory, the ride recording now first (RideStore.listCached keeps the active ride's live summary
        // with the finished ones), so the newest age is that ride's.
        if rides.history == .loaded {
            let active = rides.active
            recordings.rides = (active.map { [$0] } ?? []) + rides.rides.filter { $0.id != active?.id }
        }
        recordings.rideActive = rides.recording
        recordings.chargeActive = charges.recording
        recordings.chargeActiveSamples = Int64(charges.active?.samples ?? -1)
        bundle.recordings(recordings)
        let free = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage)
        bundle.storage(freeBytes: free, rideStoreOpen: rides.storageReady, rideWriteFailed: rides.storageReady ? rides.recordingError != nil : nil,
                       chargeStoreOpen: charges.storageReady)
            .crash(CrashRecord.read(AppModel.crashFile))
            .clockChanges(events)
        var identities: [String] = [], names: [String] = []
        for s in store.scooters {
            identities.append(s.id.uuidString)
            if let serial = s.serial { identities.append(serial) }
            if let address = s.hardwareAddress { identities.append(address); identities.append(address.replacingOccurrences(of: ":", with: "")) }
            identities += keys.keysForForget(s.id)
            names.append(s.name)
        }
        return bundle.json(identities: identities, names: names)
    }

    /// How Volt was installed: the App Store, TestFlight (a sandbox receipt) or a developer's build.
    static var installSource: String {
        #if DEBUG
        return "development"
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" ? "testflight" : "app_store"
        #endif
    }

    private func diagnosticsSetup() -> DiagnosticsBundle.ScooterSetup {
        var s = DiagnosticsBundle.ScooterSetup()
        s.saved = store.scooters.count
        guard let p = activeScooter else { return s }
        s.selected = true
        s.role = 0
        s.keySaved = keys.hasKey(for: p.id)
        s.addressSaved = p.hardwareAddress?.isEmpty == false
        s.serialSaved = p.serial?.isEmpty == false
        s.advertisedPid = p.advertisedPid
        return s
    }

    /// The report's font scale (Android's Configuration.fontScale): the iPhone's text size exactly, as the page column
    /// reads it (VoltPageColumn.systemScale: 19/17 at xLarge), not UIFontMetrics' value rounded to the display's pixels.
    /// An unspecified size counts as the default.
    static func diagnosticsFontScale(_ category: UIContentSizeCategory) -> Float {
        Float(VoltPageColumn.systemScale(DynamicTypeSize(category) ?? .large))
    }

    private func diagnosticsDevice() -> DiagnosticsBundle.Device {
        var d = DiagnosticsBundle.Device()
        d.phoneLocale = Locale.preferredLanguages.first
        d.appLocale = Bundle.main.preferredLocalizations.first
        let traits = UITraitCollection.current
        d.fontScale = AppModel.diagnosticsFontScale(traits.preferredContentSizeCategory)
        d.dark = traits.userInterfaceStyle == .dark
        // Volt's window and the display it's on (Android's screenWidthDp and density): on the iPhone Duo open, the inner
        // display, never UIScreen.main, which is always the outer one.
        if let screen = VoltScene.screen() {
            let window = VoltScene.windowSize()
            d.widthPt = Int(window.width.rounded()); d.heightPt = Int(window.height.rounded()); d.scale = Int(screen.scale.rounded())
        }
        d.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        d.backgroundRefreshAvailable = UIApplication.shared.backgroundRefreshStatus == .available
        d.bluetoothEnabled = bluetooth.availability == .unknown ? nil : bluetooth.availability == .ready
        d.permissions["bluetooth"] = CBManager.authorization == .allowedAlways
        return d
    }
}
