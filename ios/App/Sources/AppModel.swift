// The app's state: saved scooters (UserDefaults, no keys), owner keys (Keychain), the Bluetooth hub and the one active
// connection, real or simulated.

import Combine
import Foundation
import os
import VoltKit

final class AppModel: ObservableObject {
    @Published private(set) var saved: [SavedScooter] = []
    @Published private(set) var connection: ScooterConnection?

    let store: SavedScooterStore
    let keys: OwnerKeyStore
    let bluetooth: BluetoothHub
    /// Android's app_settings and the profiles' "active" id: auto_connect, and which saved scooter Home shows.
    let settings: UserDefaults
    /// Maintenance reminders (Android's ScooterService.maintenance), in the same settings.
    let maintenance: MaintenanceBook
    /// Ride recording and the recent rides (RideController).
    let rides: RideController
    /// The phone's GPS, barometer and motion in a ride (PhoneSensors).
    let phone: PhoneSensors
    /// The readings history (Android's TelemetryHistory): Application Support/databases/telemetry-history.db, the file a
    /// backup carries (AppBackupStorage.database). Display data only.
    let history: TelemetryHistory
    /// The report diagnostics' always-on logs (Android's files/connection-events.bin and command-events.bin, never in
    /// a backup): Application Support/diagnostics/. AppModel+Diagnostics feeds them.
    let connectionLog: ConnectionEventLog
    let commandLog: CommandLog
    /// Experimental controls tries' journal (TestJournal): every try's write is recorded here before it goes out, and an
    /// unfinished one stays for review across launches.
    let testJournal: TestJournal
    /// This app session's attempts on the scooter connected last (ConnectionReport.Journal), for lane P8's offer.
    let connectJournal = ConnectionReport.Journal()
    /// BleController's events and commandResults for the app's life (Data › Diagnostics, About › Connection activity):
    /// every connection this model makes writes here, so a fresh connect keeps them. AppSession.restart hands it to the
    /// next model: an iPhone difference, since Android ends its process on every way out of Back up & restore
    /// (closeProcess), events and results with it, while the iPhone keeps its process (IOS-ANDROID-DIFFERENCES).
    var activity = ConnectionActivityRecord()
    private var simulationNoted = false

    /// BleController.setSimulation's notice: "Simulation on" or "Simulation off" in the event list, in English as every
    /// event line is (ConnectionText.english), so a simulation's lines are bracketed in the app's one list.
    private func noteSimulation(_ on: Bool) {
        // Once each way: an "off" only ends an "on" (the model may drop a simulation that already closed).
        guard on != simulationNoted else { return }
        simulationNoted = on
        objectWillChange.send()
        activity.notice(on ? "ble_simulation_on" : "ble_simulation_off", wallMs: Int64(Date().timeIntervalSince1970 * 1000))
    }
    /// Find it nearby's tally (BleController's FindNearby.Timeouts, in memory only): failed attempts at the saved address,
    /// and those in this stay on Home. Connection/AppModel+FindNearby.swift feeds it.
    @Published var findTimeouts = FindNearby.Timeouts()
    /// Saved scooters whose EU models note was dismissed while simulating: this session only, never stored
    /// (EuModelsNote.stored; MainActivity's euNotesHiddenInSimulation).
    @Published var euNotesHiddenInSimulation: Set<String> = []
    /// What feeds it from the connection (ScooterService.observeTelemetry and persistHistory); "history_enabled" (Data &
    /// history's switch, default on) decides the timelines, never the latest snapshot.
    private(set) lazy var historyObserver: HistoryObserver = { [settings, history] in
        HistoryObserver(enabled: { Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.historyEnabled) ?? true }) { profile, snapshot, session, enabled in
            history.record(profile, snapshot, session: session, enabled: enabled)
        }
    }()
    /// The rider's Disconnects (BleController.intentionalDisconnectSequence): each cancels a ride's automatic end.
    private(set) var riderDisconnects: Int64 = 0
    private let makeScheduler: () -> SessionScheduler
    /// The background stop's clock and timer (SessionScheduler.nowMs: Android's elapsedRealtime).
    private let policyClock: SessionScheduler
    /// The ten-second stop's state (ScooterService.applyVisibility and backgroundStop).
    private(set) var backgroundStop = BackgroundStop()
    /// Android's OffReconnectHold: no automatic reconnect out of sight after a ride ended with the scooter off.
    let offHold = OffReconnectHold()
    /// Each armed stop's timer carries this; a later arm or a cancel makes older ones do nothing.
    private var stopToken = 0
    /// iOS suspends an app soon after it leaves the screen, and a suspended app's timers don't run: the ten seconds are
    /// asked for as background time (UIApplication.beginBackgroundTask). Its expiry handler ends the connection at once
    /// rather than late. Returns the hold's release, or nil when iOS grants no background time (then the connection
    /// ends at once: the timer couldn't run). Tests: nil hook (the ManualScheduler runs the timer).
    var holdBackgroundTime: ((_ expired: @escaping () -> Void) -> (() -> Void)?)?
    private var releaseBackgroundTime: (() -> Void)?
    /// Tests: a stand-in for the Bluetooth transport of a saved scooter's connection.
    var makeTransport: ((_ scooter: UUID, _ scheduler: SessionScheduler) -> ConnectionTransport)?
    /// The home-screen widgets' writer (Widgets/HomeWidgets.swift): the app's own model only, never a test's or a
    /// render's, so only Volt itself writes the App Group's snapshot.
    var homeWidgets: HomeWidgets?
    private var connectionWatch: AnyCancellable?
    /// Scheduled charging and Charge done by (the Battery & charging page): one controller, a record per scooter.
    private(set) lazy var chargeSchedule = ChargeScheduleHub(model: self, defaults: settings)
    private(set) lazy var estimateTips = EstimateTips(model: self) // Home's estimate tips (Charging/EstimateTips.swift)
    /// Email to Volt's mailbox (Views/Battery/ChargeEmailViews.swift): the prepared email waits for the app's root.
    let chargeEmails = ChargeEmailPost()
    private(set) lazy var chargeAlerts = ChargeAlertHub(model: self, defaults: settings) // battery alerts (Views/Battery/ChargeAlertHub.swift)
    private(set) lazy var keepOn = KeepOnHub(model: self, defaults: settings) // keep on while charging (Views/Battery/KeepOnHub.swift)
    /// Range follows the drive mode (Home/RangeFollowHub.swift: ScooterService.followRangeMode).
    private(set) lazy var rangeFollow = RangeFollowHub(model: self)
    /// Charge recording, Charge history and what the saved charges teach (ChargeRecordingController; AppModel+Charging).
    private(set) lazy var charges = makeCharges()
    private(set) lazy var chargeLive = ChargeLiveHub(model: self, defaults: settings) // Live charging (Charging/ChargeLiveHub.swift)
    private(set) lazy var usableEnergy = UsableEnergyHub(model: self) // Usable ride energy (Charging/UsableEnergyHub.swift)
    private(set) lazy var notices: Notices = makeNotices() // notifications (Notifications/NoticeWiring.swift)
    private(set) lazy var restoration = RestorationHost(model: self) // Bluetooth state restoration (Connection/Restoration.swift)
    private(set) lazy var releaseHolds = makeReleaseHolds() // unconfirmed releases (Connection/AppModel+Release.swift)
    private var refreshTimer: Timer?
    private let log = Logger(subsystem: "com.jjricks.volt", category: "app")

    init(storage: ScooterListStorage, secrets: SecretBackend, bluetooth: BluetoothHub = BluetoothHub(),
         settings: UserDefaults = .standard,
         makeScheduler: @escaping () -> SessionScheduler = { DispatchSessionScheduler() },
         policyClock: SessionScheduler? = nil, ridesRoot: URL? = nil, phoneHardware: PhoneSensorHardware? = nil) {
        self.settings = settings
        // Home style's seed (HomeStyleChoice.seed): a new installation stores Clean, unchosen, origin install.
        for (key, value) in HomeStyleChoice.seed(storedStyle: settings.string(forKey: HomeStyleChoice.key),
                                                 storedOrigin: settings.string(forKey: HomeStyleChoice.originKey)) { settings.set(value, forKey: key) }
        // A fresh start of Volt opens Data on Overview unless it left Data under ten seconds ago (MainActivity.onCreate's
        // expireStatsSection(saved != null): the iPhone never restores a page stack).
        DataChoices.expireSection(settings, retainActive: false)
        maintenance = MaintenanceBook(storage: UserDefaultsMaintenanceStorage(settings))
        self.policyClock = policyClock ?? DispatchSessionScheduler()
        rides = RideController(root: ridesRoot ?? RideController.applicationSupport(), settings: settings, clock: self.policyClock)
        phone = PhoneSensors(root: ridesRoot ?? RideController.applicationSupport(), settings: settings, clock: self.policyClock,
                             hardware: phoneHardware ?? DevicePhoneSensors(clock: self.policyClock))
        rides.phone = phone
        history = TelemetryHistory(file: (ridesRoot ?? RideController.applicationSupport()).appendingPathComponent("databases/" + TelemetryHistory.NAME))
        let diagnostics = AppModel.diagnosticsFolder(ridesRoot)
        AppModel.prepareDiagnosticsFolder(diagnostics)
        connectionLog = ConnectionEventLog.open(diagnostics.appendingPathComponent(ConnectionEventLog.FILE_NAME))
        commandLog = CommandLog.open(diagnostics.appendingPathComponent(CommandLog.FILE_NAME))
        // Android's no-backup files/compat-tests: the tries' journal, this phone only (TestJournal.file: synced, renamed
        // into place, kept out of device backups).
        testJournal = TestJournal(TestJournal.file(AppModel.testJournalURL(ridesRoot)))
        store = SavedScooterStore(storage: storage, secrets: secrets)
        // An owner's model answer an earlier restore left among the profile's other fields moves onto its scooter.
        AppBackupStorage.liftOwnerModels(defaults: settings, scooters: store)
        keys = OwnerKeyStore(backend: secrets)
        AppModel.finishPromotions(keys: keys, settings: settings)
        self.bluetooth = bluetooth
        self.makeScheduler = makeScheduler
        saved = store.scooters
        store.onChange = { [weak self] in self?.saved = self?.store.scooters ?? [] }
        bluetooth.isSaved = { [store] id, address in AppModel.savedMatch(id, address, among: store.scooters) } // AppModel+Identify
        rides.facts = { [weak self] in self?.rideFacts() ?? RideController.Facts() }
        rides.onRecordingChanged = { [weak self] in self?.objectWillChange.send(); self?.applyWorkPolicy() }
        rides.onChargeEndHoldEnded = { [weak self] in self?.applyWorkPolicy() }
        // A ride the library's open recovers is a recording that began without a start (no onRecordingChanged): a check
        // running by then stops, as for any recording (a retried open can land mid-check, #788 r2 P3). The library now
        // open also ends scooterChangeUnavailable's "starting" reason: pages that read it through the model (My scooters'
        // notice) redraw (#1061 r1 P3).
        rides.onRecovered = { [weak self] _, _ in
            self?.objectWillChange.send(); self?.connection?.syncRecording(); self?.stopCheckForRecording()
        }
        // Every recording that starts or ends, by any path, sets the gate's recording flag at once (BleController's).
        rides.onRecordingFlag = { [weak self] in
            guard let self else { return }
            self.connection?.syncRecording()
            // Faster readings in ride recordings: a start drops what the link held; an end stops the offers, and the reads
            // riding mode doesn't hold stop within SHOWN_HOLD_MS (ScooterService's beginRide and stop).
            if let s = self.connection?.session { if self.rides.recording { s.fastRecordingClear() } else { s.fastRecordingEnded() } }
        }
        rides.fastDrain = { [weak self] mono in self?.connection?.session?.fastRecordingDrain(mono) ?? [] }
        rides.fastClear = { [weak self] in self?.connection?.session?.fastRecordingClear() }
        rides.fastTick = { [weak self] in self?.connection?.session?.fastRecordingTick() }
        rides.backgroundTime = { [weak self] in self?.holdBackgroundTime }
        rides.onAutoEnded = { [weak self] in self?.rideEndedAutomatically($0) }
        wirePhoneSaving() // a phone ride's save is one of the work reasons (AppModel+Rides.swift)
        _ = chargeSchedule // follows every connection from launch (observe only: it never writes at connect)
        charges.open() // Android opens its charge store when its service starts: an interrupted recording is closed now
        _ = notices // the launch replan and a tap that opened Volt (Notifications/NoticeWiring.swift)
        _ = keepOn // follows every connection from launch: a restore owed from an earlier run goes at the next connection
        _ = rangeFollow // follows every connection from launch, as Android's service does (followRangeMode)
        recoverTests() // an Experimental controls try cut short by the last run waits for review (BleController.recoverTests)
    }

    #if DEBUG
    /// DEBUG builds: the one-time key import for a real-iPhone test (VoltKit's DevKeyImport). Release has none.
    func runDevKeyImport(documents: URL) {
        DevKeyImport.run(documents: documents, scooters: store, keys: keys) { [log] line in log.notice("\(line, privacy: .public)") }
    }
    #endif

    /// The shown language changed (AppSettingsState.languageChanged): the connection's controls, whose rows keep their
    /// words, are worded again at once, not at its next report (#1036 r1 F08); the maintenance reminders already handed
    /// to iOS are planned again in it, so one that comes later says the new words (r2 F01). Nothing goes to the scooter.
    func languageChanged() {
        connection?.publishControls()
        notices.maintenance?.planAll()
    }

    // MARK: scooters

    func displayName(_ s: SavedScooter) -> String { AppModel.displayName(s) }

    /// The scooter's name as the app shows it: the typed one, else the model's, else "Scooter".
    static func displayName(_ s: SavedScooter) -> String {
        if !s.name.isEmpty { return s.name }
        let model = s.modelName
        return model.isEmpty ? L.genericScooter : model
    }

    enum AddError: Error, Equatable {
        /// The scooter has a new key waiting for its owner check (the scooter may already hold it), and this Add would
        /// replace or drop it: the owner must see it and confirm they've saved it first (pendingKeyAtRisk).
        case pendingKeyNotSaved
        /// Adding would change the active scooter while that isn't allowed (scooterChangeUnavailable's words).
        case changeUnavailable(String)
        /// A shared rider's key for a scooter saved with the owner's key: it would replace the owner's key once the
        /// scooter accepts it as a shared rider's, which never proves the owner's key is gone (no owner-key lockout).
        case sharedOverOwner(String)
    }

    /// The new key already waiting for this scooter's owner check that adding `keyText` would replace or drop, so Add
    /// shows it (masked, with reveal and Copy) and waits for the owner to confirm they've saved it. Nil: nothing at risk
    /// (no pending key, or the same key typed again, which just keeps it).
    /// The key and its role count together (#777 r3): the same bytes given in the other role would change the waiting
    /// key's role, so it is shown too. `role` nil: a bare key, which keeps the waiting key's role.
    func pendingKeyAtRisk(_ sighting: ScanSighting, keyText: String, role: Int? = nil) -> String? {
        guard let existing = ScooterMatcher.match(sighting.candidate, among: store.scooters)?.scooter,
              let pending = keys.pendingKeyText(for: existing.id) else { return nil }
        guard pending == OwnerKeyText.normalize(keyText) else { return pending }
        if let role, role != AppBackupStorage.pendingRole(defaults: settings, existing.id) { return pending }
        return nil
    }

    /// A shared rider's key for a scooter saved with the owner's key: the words it is refused with (sharedOverOwner),
    /// checked before anything else is shown (#777 r3: never behind the replace-waiting-key sheet).
    func sharedOverOwner(_ sighting: ScanSighting, role: Int?) -> String? {
        guard role == 1, let existing = ScooterMatcher.match(sighting.candidate, among: store.scooters)?.scooter,
              keys.hasKey(for: existing.id), AppBackupStorage.profileRole(defaults: settings, existing.id) == 0 else { return nil }
        return TextCatalog.string("ios_add_shared_over_owner", displayName(existing))
    }

    /// Add a scooter: saves the picked scooter (identifier, address, model ID) and its key, then connects to it.
    /// For a scooter that's already saved with a key, the new key waits (OwnerKeyStore.savePending) until it passes the
    /// owner check, so a mistyped key never replaces the one that works. A key already waiting is replaced or dropped
    /// only once the owner confirms they've saved it (pendingKeyAtRisk); otherwise this throws pendingKeyNotSaved.
    @discardableResult
    /// Finishes promotions a stop or a locked Keychain left open (AppBackupStorage.PROMOTING): at launch, when the
    /// Keychain becomes readable (Restoration), before a backup reads roles (AppBackupHost's pause), and before a key
    /// edit or Forget, so nothing reads a new key with the old role or puts the journal's role on another key (#789 r4).
    func finishPromotions() { AppModel.finishPromotions(keys: keys, settings: settings) }

    /// The steps after a promotion that onOpened takes, for each one finished here: a copy still waiting is the saved
    /// key's bytes, so it goes (its role with it, once it's gone); the profile's made-key record goes with the key it
    /// replaced (MadeKeyPromptHost.retired); an account number's key gets its route word (AccountKeyOffers.promoted).
    static func finishPromotions(keys: OwnerKeyStore, settings: UserDefaults) {
        guard AppBackupStorage.promotionsOpen(defaults: settings) else { return }
        AppBackupStorage.finishPromotions(defaults: settings, promoted: { id in
            let done = keys.promoted(id)
            if done == true { keys.discardPending(for: id) }
            return done
        }, savedKey: { try keys.readKeyText(for: $0) }, pendingGone: { keys.pendingGone($0) }, finished: { id, key in
            // Before the journal goes (#829 r1 F01): a stop here finishes them at the next launch.
            MadeKeyPromptHost.retired(id, settings: settings)
            AccountKeyOffers.promoted(defaults: settings, id, key: key)
        })
    }

    /// `role`: the key's role when the rider gave one (a backup line's); nil for a bare key, which is the owner's,
    /// except the saved key typed again, which keeps its saved role (and a waiting key typed again, its own).
    func add(_ sighting: ScanSighting, keyText: String, name: String, pendingKeySaved: Bool = false, id: UUID? = nil,
             role: Int? = nil) throws -> SavedScooter {
        // MoreScreen.canChangeScooter first: nothing is saved and the active scooter stays while a ride records.
        if let why = scooterChangeUnavailable() { throw AddError.changeUnavailable(why) }
        // Nothing is added to a held list, and no key is saved first (OnboardingScreen's held check, design A).
        if let why = heldRefusal() { throw AddError.changeUnavailable(why) }
        finishPromotions() // a promotion left open finishes before keys or roles change
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let added = try addScooter(sighting, keyText: keyText, trimmedName: trimmedName, pendingKeySaved: pendingKeySaved, id: id,
                                   given: role.map { $0 == 1 ? 1 : 0 })
        // Android's ScooterProfiles.create selects the new profile: it becomes the one Home shows.
        select(added.id)
        return added
    }

    /// The key's role (0 the owner's, 1 a shared rider's) always goes with the key: a new scooter is saved with it; on a
    /// saved scooter a new key waits with its own role (AppBackupStorage.pendingRole), the owner check sends that role,
    /// and the profile takes it only when the key passes. A shared rider's key never waits to replace an owner's key.
    private func addScooter(_ sighting: ScanSighting, keyText: String, trimmedName: String, pendingKeySaved: Bool, id: UUID?,
                            given: Int?) throws -> SavedScooter {
        if let existing = ScooterMatcher.match(sighting.candidate, among: store.scooters)?.scooter {
            let typedKey = OwnerKeyText.normalize(keyText)
            // A bare key keeps the role it already has here: a waiting key's own first (the newer intent), then the
            // saved key's, then, for a profile with no key yet (a restored one), the profile's; else the owner's.
            let role = given ?? (typedKey != nil && keys.pendingKeyText(for: existing.id) == typedKey
                ? AppBackupStorage.pendingRole(defaults: settings, existing.id)
                : typedKey != nil && keys.keyText(for: existing.id) == typedKey || !keys.hasKey(for: existing.id)
                    ? AppBackupStorage.profileRole(defaults: settings, existing.id) : 0)
            if let why = sharedOverOwner(sighting, role: role) { throw AddError.sharedOverOwner(why) }
            if pendingKeyAtRisk(sighting, keyText: keyText, role: given) != nil,
               !ForgetGate.mayForget(hasKey: true, ownerConfirmedSaved: pendingKeySaved) {
                throw AddError.pendingKeyNotSaved
            }
            let typed = OwnerKeyText.normalize(keyText)
            let savedRole = AppBackupStorage.profileRole(defaults: settings, existing.id)
            if !keys.hasKey(for: existing.id) {
                // No saved key (none yet, or a Forget interrupted with only a pending key left): the typed key becomes
                // the saved one, with its role, and a pending key goes (shown and confirmed above when it differs).
                let before = AppBackupStorage.profileRole(defaults: settings, existing.id)
                AppBackupStorage.setProfileRole(defaults: settings, existing.id, role: role)
                do { try keys.save(keyText, for: existing.id) } catch {
                    AppBackupStorage.setProfileRole(defaults: settings, existing.id, role: before)
                    throw error
                }
                keys.discardPending(for: existing.id)
                AppBackupStorage.setPendingRole(defaults: settings, existing.id, role: nil)
            } else if typed != nil, keys.pendingKeyText(for: existing.id) == typed {
                // The same new key again: it keeps waiting for the owner check, now in the role it was given.
                AppBackupStorage.setPendingRole(defaults: settings, existing.id, role: role)
            } else if keys.keyText(for: existing.id) == typed, role == savedRole {
                // The saved key in its own role: nothing waits.
                keys.discardPending(for: existing.id)
                AppBackupStorage.setPendingRole(defaults: settings, existing.id, role: nil)
            } else {
                // A new key, or the saved key in the other role (an owner's key typed for a shared rider's record):
                // it waits for the owner check with its role; the saved key and role stay until it passes.
                // The role first: a stop between the two leaves a role with no waiting key, which nothing reads.
                let before = AppBackupStorage.pendingRoleEntry(defaults: settings, existing.id)
                AppBackupStorage.setPendingRole(defaults: settings, existing.id, role: role)
                do { try keys.savePending(keyText, for: existing.id) } catch {
                    // The key that was waiting (if any) still is, in its own role.
                    AppBackupStorage.setPendingRole(defaults: settings, existing.id, role: before)
                    throw error
                }
            }
            store.record(existing.id, peripheralID: sighting.id, address: sighting.address, advertisedPid: sighting.advertisedPid)
            if !trimmedName.isEmpty, var s = store.scooter(existing.id) {
                s.name = trimmedName; store.put(s)
                AppBackupStorage.nameTyped(defaults: settings, existing.id, scooters: store)
            }
            return store.scooter(existing.id) ?? existing
        }
        // id: setup's made key has its record written under the new scooter's ID first (NewOwnerKey.recordNew).
        let scooter = SavedScooter(id: id ?? UUID(), name: trimmedName, peripheralID: sighting.id, hardwareAddress: sighting.address?.text,
                                   advertisedPid: sighting.advertisedPid ?? "")
        try keys.save(keyText, for: scooter.id)
        // A shared rider's key is saved as role 1 (ScooterProfiles.create(name, identity, role)), before any connection.
        AppBackupStorage.setNewProfileRole(defaults: settings, scooter.id, role: given ?? 0)
        store.put(scooter)
        return scooter
    }

    /// Saved scooter data Volt can't read (SavedScooterStore.held, design A): Add a scooter, a new key, setup's key,
    /// Forget and Release are refused with these words until the rider sets it aside in My scooters; nil otherwise.
    func heldRefusal() -> String? {
        store.reload()
        return store.held ? TextCatalog.string("more_scooters_unreadable_first") : nil
    }

    /// My scooters' Set it aside (MoreScreen.setAsideUnreadable), after its confirm: the data Volt can't read moves, byte
    /// for byte, to the Keychain, and the list works normally. A scooter whose entry went aside ends its link. False
    /// (nothing changed) when it couldn't be written.
    @discardableResult
    func setAsideUnreadable() -> Bool {
        if refuseScooterChange() { return false }
        guard AppBackupStorage.setAside(store, defaults: settings) else { rides.notify(SetupText.newSaveFailed); return false }
        if let id = connection?.scooterID, store.scooter(id) == nil {
            if connection?.isSimulated == true { exitSimulation() }
            dropConnection()
        }
        objectWillChange.send()
        return true
    }

    /// Every key Forget would delete (the saved one, and a pending new one if any), shown on Forget's sheet to copy
    /// (masked until revealed).
    func keysToSaveBeforeForgetting(_ id: UUID) -> [(key: String, pending: Bool)] {
        let saved = keys.keyText(for: id)
        return keys.keysForForget(id).map { ($0, $0 != saved) }
    }

    /// Android's evidence for Forget (KeyBackups): a backup saved on this phone holds the scooter's owner key. Its time
    /// (ms), else 0.
    func backupHeldAt(_ id: UUID) -> Int64 { AppBackup.backedUpAt(settings: settings, keys: keys, id) }
    func backupHoldsKeys(_ id: UUID) -> Bool { backupHeldAt(id) > 0 }

    /// A new owner key typed for this scooter and waiting for its owner check (iPhone only). No backup ever holds it,
    /// so a backup of the saved key never covers it: Forget needs the owner's word that they've saved it.
    func pendingKeyAtRisk(_ id: UUID) -> Bool { keysToSaveBeforeForgetting(id).contains { $0.pending } }

    /// Forgets a scooter and its keys. Refused (false) for an owner scooter until a saved backup holds its key
    /// (MoreScreen.forgetOwner, KeyBackups), and while a pending new key waits until the owner confirms they've saved
    /// it (pendingKeySaved): no path drops an owner key without a saved copy.
    @discardableResult
    func forget(_ id: UUID, pendingKeySaved: Bool = false) -> Bool {
        // Nothing leaves a held list (MoreScreen.forgetScooter): the key stays with its record; set the rest aside first.
        if let why = heldRefusal() { rides.notify(why); return false }
        finishPromotions() // a promotion left open finishes before keys or roles change
        guard AppBackup.mayForget(hasKey: keys.hasKey(for: id), backedUp: backupHoldsKeys(id)) else { return false }
        guard !pendingKeyAtRisk(id) || pendingKeySaved else { return false }
        if refuseScooterChange() { return false }
        if connection?.scooterID == id { dropConnection() }
        try? keys.remove(for: id)
        LastKnownStore(defaults: settings).remove(id)
        KeyTie.forget(defaults: settings, id.uuidString) // the identifier and address kept beside its key's tie (#869 r1)
        maintenance.forget(id)
        keepOn.forget(id.uuidString) // its pending lock-duration restore goes with it (ScooterService.forget)
        // Its odometer record goes, kept by serial so setting the same scooter up again still carries a reset over.
        odometerCarry.forget(id.uuidString, serial: store.scooter(id)?.serial)
        store.remove(id)
        return true
    }

    /// ScooterService.clearHistory: readings reported before now are never written again for those scooters, then the
    /// history's rows and snapshots go (nil: every scooter). Home's last readings go with them, as Android's display
    /// cache does: the kept ones, and an offline connection's.
    func clearHistory(_ profile: String?, completion: @escaping () -> Void) {
        historyObserver.cleared(profile, monoNow: connection?.nowMs ?? 0)
        let lastKnown = LastKnownStore(defaults: settings)
        if let profile { if let id = UUID(uuidString: profile) { lastKnown.remove(id) } } else { lastKnown.removeAll() }
        if let c = connection, let id = c.scooterID, profile == nil || profile == id.uuidString { c.historyCleared() }
        history.clear(profile, completion)
    }

    // MARK: connections

    /// The connection for this saved scooter, starting one if needed. Connecting a scooter makes it the active one
    /// (Android's My scooters: Connect uses that profile), so Home shows it.
    @discardableResult
    func connect(_ id: UUID, addPick: UUID? = nil, fresh: Bool = false, findAt: UUID? = nil) -> ScooterConnection? {
        if stoppedForBackup { return nil }
        guard store.scooter(id) != nil else { return nil }
        // BleController.heldBack: a release went out unconfirmed, so nothing connects until the owner chooses Reconnect
        // or Remove from Volt; asking to connect asks the held sheet's question again.
        if releaseHeld(id) {
            releaseHolds.ended(id.uuidString, releaseSent: true)
            objectWillChange.send()
            return nil
        }
        // A change of scooter (not the one connected, or with none, not the selected one) waits for the ride library and
        // never ends a recording.
        let changing: Bool = connection.map { $0.scooterID != id } ?? (activeScooter?.id != id)
        if changing, refuseScooterChange() { return nil }
        // The rider connects: automatic reconnects resume (BleController.resumeReconnects).
        offHoldReleased(id)
        select(id)
        if let connection, connection.scooterID == id, !fresh {
            if connection.phase == .closed || connection.phase == .idle || isStopped(connection.phase) { connection.start() }
            return connection
        }
        let c = makeConnection(id, addPick: addPick, findAt: findAt) // findAt: Find it nearby's confirmed pick (Views/Setup)
        use(c)
        c.start()
        return c
    }

    /// Home for a saved scooter that isn't connected: its connection, idle (nothing starts, no Bluetooth), so Home shows
    /// Android's offline dashboard with the lock card's Connect. Does nothing while any connection is in use.
    func showIdle(_ id: UUID) {
        guard connection == nil, store.scooter(id) != nil else { return }
        use(makeConnection(id, addPick: nil))
    }

    func makeConnection(_ id: UUID, addPick: UUID?, findAt: UUID? = nil) -> ScooterConnection {
        let scooter = store.scooter(id)!
        dropConnection()
        let store = self.store, keys = self.keys, settings = self.settings
        let scheduler = makeScheduler()
        let transport = makeTransport?(id, scheduler)
            ?? BluetoothTransport(hub: bluetooth, saved: { store.scooter(id) }, allSaved: { store.scooters }, target: findAt)
        let c = ScooterConnection(scooterID: id, title: displayName(scooter), transport: transport, scheduler: scheduler,
                                  saved: { store.scooter(id) }, allSaved: { store.scooters },
                                  keyFor: { keys.keyForOwnerCheck(id) },
                                  keyUnreadable: { keys.keyStateForOwnerCheck(id) == .unreadable }, addPick: addPick, findPick: findAt)
        c.activity = activity // the app's one event list and results (this scooter's kept, another's cleared)
        c.madeKeys = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings))) // setup screens: the made-key tie
        c.accountKeys = AccountKeyOffers.Records(settings) // and any other key setup gave (#773, #823 r1 F02)
        c.testJournal = testJournal // Experimental controls tries, journalled before every write
        c.tieDefaults = settings // each tie's peripheral identifier beside it (KeyTie, #831 r2)
        // The role of the key being offered (BleController.authenticate's Protocol.auth(identity, 1, role)): a new key
        // waiting for its check goes with its own role, else the profile's (ScooterProfiles.Profile.role).
        c.roleFor = {
            let role = keys.hasPending(for: id) ? AppBackupStorage.pendingRole(defaults: settings, id)
                : AppBackupStorage.profileRole(defaults: settings, id)
            return role == 1 ? .sharedUser : .owner
        }
        // Setup's recovery never removes or strips a scooter whose key passed an owner check (SetupAcceptance).
        c.onOwnerAccepted = {
            SetupAcceptance.record(id, settings: settings)
            // A made key given to a restored profile may have its popup now (MadeKeyPromptHost.newKey).
            if !keys.hasPending(for: id) { MadeKeyPromptHost.accepted(id, settings: settings) }
        }
        // The key offered is a pending one (a key update), never the profile's made key: a refusal or a tie is about
        // the made key only (#756 r3).
        c.offeringPending = { keys.hasPending(for: id) }
        c.onFindRefused = { serial, candidate in
            FindNearbyModel.otherSaved(id, serial: serial, candidate: candidate, store: store)
                .map { TextCatalog.string("ble_failed_other_saved", AppModel.displayName($0)) }
        }
        c.onOpened = { [weak c] serial, candidate, pid in
            SetupAcceptance.record(id, settings: settings)
            // The owner check passed: a new key from Add becomes the saved one, and its role the profile's, journalled
            // (setPromoting) so a stop between the two is finished at launch: the profile's role changes only after the
            // key did, and never labels the old key. A promoted key is never one Volt made, so a made-key record the
            // profile held goes with the key it replaced (#785).
            if keys.hasPending(for: id) {
                let role = AppBackupStorage.pendingRole(defaults: settings, id)
                // The waiting key's text, read before its promotion: an account number's key gets its route word once
                // it is the saved key (AccountKeyOffers.pendingRoute, #773).
                let promoting = keys.pendingKeyText(for: id)
                AppBackupStorage.setPromoting(defaults: settings, id, role: role, key: promoting)
                keys.promotePending(for: id)
                // Not known (a key couldn't be read): the journal stays, and the next launch finishes it (#789 r2).
                if let done = keys.promoted(id) {
                    if done {
                        keys.discardPending(for: id) // the same bytes as the saved key now, when only the delete failed
                        AppBackupStorage.finishPromotion(defaults: settings, id, role: role, pendingGone: keys.pendingGone(id))
                        MadeKeyPromptHost.retired(id, settings: settings)
                        if let promoting { AccountKeyOffers.promoted(defaults: settings, id, key: promoting) }
                    }
                    AppBackupStorage.setPromoting(defaults: settings, id, role: nil)
                }
            } else {
                // The saved key passed (a Find it nearby connection too, which skips onOwnerAccepted): a made key
                // waiting for its owner check may have its popup now (#785 r1).
                MadeKeyPromptHost.accepted(id, settings: settings)
            }
            store.record(id, peripheralID: candidate?.peripheralID, address: candidate?.hardwareAddress, advertisedPid: pid, serial: serial)
            // The model ID or serial just kept can name the scooter now (it then goes by the identified model, not the
            // owner's answer): Home's title follows, as My scooters' card does (#977 r1 F01).
            if let c, !c.isSimulated, let s = store.scooter(id) { c.renamed(AppModel.displayName(s)) }
            // Reached (BleController's ready path: profile.lastConnected), which the Couldn't connect report reads, at once
            // rather than with the first readings.
            if c?.isSimulated != true {
                AppBackupStorage.markConnected(defaults: settings, id, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
            }
            // Find it nearby: the saved serial answered at the new address, which replaces the old (Views/Setup).
            if c?.findPick != nil { FindNearbyModel.saveFound(id, serial: serial, candidate: candidate, store: store) }
        }
        // Home's last-known readings (Android's TelemetryHistory "latest"): kept per scooter, shown after a restart.
        let lastKnown = LastKnownStore(defaults: settings)
        // While the scooter's own readings arrive (connected, never a simulation), its profile's lastConnected is kept
        // current, as BleController saves it (My scooters' "Last connected", carried by backups).
        let defaults = settings
        c.onLastKnown = { snapshot in
            lastKnown.save(snapshot, for: id)
            AppBackupStorage.markConnected(defaults: defaults, id, nowMs: snapshot.capturedWallMs)
        }
        // The readings history (Android's TelemetryHistory, fed as ScooterService.observeTelemetry feeds it).
        let observer = historyObserver
        c.onHistory = { metrics, linkUp, mono in
            observer.observe(profile: id.uuidString, linkUp: linkUp, metrics: metrics, monoNow: mono, wallNow: Int64(Date().timeIntervalSince1970 * 1000))
        }
        c.onOdometer = { [weak maintenance] km, bits in maintenance?.observe(id.uuidString, km: km, bits: bits) }
        wireOffHold(c, id)
        wireRelease(c, id) // after wireOffHold: it keeps the off hold's rule
        wireOdometerCarry(c, id)
        wireLearnedRange(c, id)
        wireIdentify(c) // Connection/AppModel+Identify.swift
        wireDiagnostics(c, id) // Diagnostics/AppModel+Diagnostics.swift
        wireFindTally(c, id) // Connection/AppModel+FindNearby.swift
        // Telemetry refresh, read at every poll tick (BleController.pollTick): BleController's recording flag is
        // isRecording() || isChargeRecording() || holding() (ScooterService.bleVisibility's argument).
        c.recordingNow = { [weak self] in self?.checkBlockedByRecording ?? false }
        // Faster live readings (Lab; FastSpeedReads): the switch in this app's settings, read at each tick.
        let fasterSettings = Prefs(UserDefaultsPrefStorage(settings))
        c.fasterReadingsEnabled = { fasterSettings.get(PrefsRegistry.App.fasterLiveReadings) ?? FastSpeedReads.DEFAULT_ON }
        // Its automatic check's verdicts (FastVerify), per scooter, in the same settings (this phone's only).
        c.fasterVerifyLoad = { id in PrefsRegistry.App.fasterVerify(id).flatMap { fasterSettings.get($0) } }
        c.fasterVerifySave = { id, record in if let pref = PrefsRegistry.App.fasterVerify(id) { _ = fasterSettings.set(pref, record) } }
        c.batteryReadIntervalMs = { [weak self] in
            let r = self?.workReasons ?? .none
            return ConnectionSettings.batteryReadIntervalMs(storedMs: ConnectionSettings.refreshMs(settings),
                                                            recording: r.recording || r.chargeRecording || r.holding)
        }
        // The kept readings go up once everything above is wired, so the odometer is drawn with its carry-over from the
        // first frame (never the raw reading first).
        if let kept = lastKnown.load(id) { c.restore(kept) } else { seedFromHistory(c, id) }
        c.onStopped = { failure in
            // A new key is dropped only when the scooter refused it; any other stop (another scooter, unsupported
            // firmware...) keeps it for the next attempt and shows the real failure. The saved key was never touched.
            guard case .ownerRejected = failure, keys.hasPending(for: id) else { return nil }
            // The key goes first, then its role: a key that survives a failed removal keeps the role it is sent with.
            keys.discardPending(for: id)
            if !keys.hasPending(for: id) { AppBackupStorage.setPendingRole(defaults: settings, id, role: nil) }
            // "Volt kept the key that worked before" only when it did work: setup saw the saved key pass an owner check
            // (SetupAcceptance). Otherwise the stop says the scooter refused this key (#831 r1 F01).
            // A saved serial isn't proof: a restored profile's serial can be older than the key saved since (#831 r2).
            let worked = SetupAcceptance.accepted(id, settings: settings)
            return keys.hasKey(for: id) && worked ? L.keptPreviousKey : nil
        }
        return c
    }

    /// #738 r1 F02: no readings kept on this phone (a restored backup, cleared settings): Home's last readings come from
    /// the history's latest snapshot, as Android's display cache loads it (ScooterService.ensureDisplayCache). It arrives
    /// from the history's worker; a session that has reported by then keeps its own (restore() takes none over it).
    private func seedFromHistory(_ c: ScooterConnection, _ id: UUID) {
        history.load(id.uuidString) { [weak c] snapshot in
            guard let c, let kept = LastKnownReadings(history: snapshot) else { return }
            c.restore(kept)
        }
    }

    /// Developer options › Simulated model (BleController.simulationModel and simulationRegion): the model the next
    /// simulation answers as; nil is the UT5 MAX simulator. Memory only; it never reaches a saved scooter.
    private(set) var simulatedModel: SimulatorModels.Entry?

    /// A picker entry's model (BleController.setSimulationModel): a running simulation starts again as that model, so
    /// its session, its rows and any check's results are the new model's; nothing is saved.
    func chooseSimulatedModel(_ entry: SimulatorModels.Entry) {
        guard entry != (simulatedModel ?? SimulatorModels.find(nil, nil)) else { return }
        simulatedModel = entry
        objectWillChange.send()
        guard let c = connection, c.isSimulated, c.phase != .closed else { return }
        let scene = c.simulatedScene
        dropConnection()
        let next = startSimulation(charge: .start)
        if let scene { next.setSimulatedScene(scene) }
    }

    @discardableResult
    func startSimulation(charge: SimulationScene.Charge = SimulationScene.Charge()) -> ScooterConnection {
        if let connection, connection.isSimulated, connection.phase != .closed { return connection }
        if let connection, refuseScooterChange() { return connection }
        dropConnection()
        keepOn.forget(KeepOnHub.simulationScope) // a simulation starts with no keep-on note (ScooterService.setSimulation)
        rangeFollow.simulationToggled() // the simulator's range-follow tries start over (ScooterService.setSimulation)
        let scheduler = makeScheduler()
        let c = ScooterConnection(scooterID: nil, title: L.simulatedScooter, transport: SimulatedTransport(scheduler: scheduler, charge: charge, model: simulatedModel),
                                  scheduler: scheduler, saved: { nil },
                                  keyFor: { OwnerIdentity(hex: SimulationScene.ownerKey) })
        c.activity = activity // the app's one event list; a simulation starts with no results (setSimulation)
        // The simulated ride counts on the active scooter's simulation scope, in memory only (Android's maintenanceScope).
        let scope = MaintenanceBook.scope(active: activeScooter?.id, simulating: true)
        c.onOdometer = { [weak maintenance] km, bits in maintenance?.observe(scope, km: km, bits: bits) }
        wireDiagnostics(c, nil)
        use(c)
        // "Simulation on" before the simulation's own lines ("Connecting"), as setSimulation's notice comes first.
        noteSimulation(true)
        c.start()
        // The queued auto start reads the link as last published: publish the simulation now.
        rides.linkChanged()
        return c
    }

    /// Leaves the simulation (the banner's Exit, Developer options' switch): Home goes back to the active scooter, and
    /// connects to it as opening the app would.
    func exitSimulation() {
        guard connection?.isSimulated == true else { return }
        dropConnection()
        autoConnectOnOpen()
    }

    /// The owner's Disconnect or Cancel. A saved scooter's connection closes but stays, so Home keeps its last readings,
    /// lock state and notes, dimmed with "Disconnected · last seen", as Android's last-known values do; Connect reuses
    /// it. A simulation ends.
    func disconnect() {
        guard let connection else { return }
        if connection.isSimulated { dropConnection(); return }
        riderDisconnects += 1
        connection.close()
    }

    /// Identify's disconnect is an intentional one too (BleController.identifyModel: intentionalDisconnectSequence++).
    func countIntentionalDisconnect() { riderDisconnects += 1 }

    /// Back up & restore is open (Android stops its service for BackupActivity's whole life, prepareDataMaintenance):
    /// the connection ends now, and from here this model connects to nothing and writes nothing (no maintenance
    /// write-out, no ride store, no background check) until the page closes and a new model replaces it.
    private(set) var stoppedForBackup = false

    func stopForBackup() {
        guard !stoppedForBackup else { return }
        dropConnection()
        cancelBackgroundStop()
        stoppedForBackup = true
        MaintenanceJob.paused = true
        // Nothing of this model reacts any more (#724 r2): no replan on a clock or zone change and no "seen" written
        // (F01), no background refresh cancelled or asked for under the model that replaces it (F03), and a tap waits
        // for that model (F04).
        for observer in notices.observers { NotificationCenter.default.removeObserver(observer) }
        notices.observers = []
        notices.maintenance?.jobNeeded = nil
        notices.holdTaps = true
    }

    /// Another scooter, a simulation or Forget replaces the connection: the old one closes and goes.
    func dropConnection() {
        if stoppedForBackup { return }
        // The simulator's keep-on note never outlives its session (ScooterService.setSimulation).
        let simulationEnds = connection?.isSimulated == true
        if simulationEnds {
            // A simulated ride ends with its simulation (Exit, Disconnect, a model switch), as the rider's Stop, while
            // its link is still up: it never goes on into a real scooter's connection.
            // A stop that can't be written (.notStopped) sets the ride aside with its simulation (held with its phone
            // files, never saved: #1028 r2 F01); only if even that fails does it stay for Retry save, and the phone's
            // sensors go off all the same: no GPS records on without the simulation (#1028 r1 F01).
            if rides.recordingSimulation, rides.stop() == .notStopped, !rides.abandonSimulated() { phone.rideStopped(discarded: nil) }
            keepOn.forget(KeepOnHub.simulationScope)
            chargeAlerts.simulationEnded() // the simulation's alert choices end with it, also on a model switch
            rangeFollow.simulationToggled() // and its range-follow tries (ScooterService.setSimulation)
        }
        // Simulation stopping clears the results it made (setSimulation's commandResults.clear()); the events stay.
        if simulationEnds { activity.clearResults() }
        maintenance.flush()
        connection?.close(.replaced)
        if simulationEnds { noteSimulation(false) }
        connection = nil
        connectionWatch = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func use(_ c: ScooterConnection) {
        connection = c
        // When a lock note appears, against the app's messages (riding mode's early note: RidingModel.start).
        c.messageCount = { [weak rides] in rides?.lastMessageSerial ?? 0 }
        // The charge recording's part in the charger in effect and in a charger choice (AppModel+Charging).
        wireCharging(c)
        // A change's failure said wherever Volt is (Home's charge bar: ScooterConnection.change's announce), held with the
        // Security notices while a sheet is up or Volt isn't in front, then shown once (HeldSecurityNotice; #844 r1,
        // #852 r1); a newer change of the feature sent withdraws its words still waiting. The connection reports on the
        // main thread.
        c.onChangeWords = { [weak self] feature, words in
            MainActor.assumeIsolated {
                HeldSecurityNotice.shared.show(control: feature, words) { [weak self] shown in AppModel.live(self)?.rides.notify(shown) }
            }
        }
        c.onChangeRequested = { feature in MainActor.assumeIsolated { HeldSecurityNotice.shared.withdraw(control: feature) } }
        // The scooter list shows the connection's state.
        connectionWatch = c.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
            // A Bluetooth event that wakes a suspended app runs an overdue background stop (the timer couldn't), after
            // this change has been published.
            DispatchQueue.main.async { self?.checkBackgroundStopOnWake(); self?.charges.linkChanged(); self?.rides.linkChanged() }
        }
        // The charging rule ages its readings: re-read them every few seconds even if nothing arrives.
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak c] _ in c?.refresh() }
    }

    private func isStopped(_ p: ScooterConnection.Phase) -> Bool { if case .stopped = p { return true } else { return false } }

    // MARK: the active scooter and connecting automatically

    /// Android's ScooterProfiles: the "active" profile id (select), and active(): that profile, else the first saved.
    static let activeKey = "active"
    /// Android's auto_connect (MoreScreen's My scooters › Connection & recording), on by default.
    static let autoConnectKey = PrefsRegistry.App.autoConnect.name
    static let autoConnectDefault = PrefsRegistry.App.autoConnect.defaultValue!
    /// Android's background_connection (the row after it): stay connected out of sight. Off by default.
    static let backgroundConnectionKey = PrefsRegistry.App.backgroundConnection.name
    #if DEBUG
    /// Launched for the DEBUG hardware sweep: opening the app never connects by itself, so the sweep's own pick is the
    /// only connection.
    var sweepHoldsConnection = HardwareSweep.Options.parse(ProcessInfo.processInfo.arguments) != nil
    #endif

    /// The scooter Home shows: the one last selected (added or connected), else the first saved; nil with none saved.
    var activeScooter: SavedScooter? {
        ActiveScooter.pick(id: settings.string(forKey: AppModel.activeKey), among: saved)
    }

    func select(_ id: UUID) {
        guard settings.string(forKey: AppModel.activeKey) != id.uuidString else { return }
        settings.set(id.uuidString, forKey: AppModel.activeKey)
        objectWillChange.send()
    }

    var autoConnect: Bool {
        get { Prefs(UserDefaultsPrefStorage(settings)).get(PrefsRegistry.App.autoConnect) ?? AppModel.autoConnectDefault }
        set {
            Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.App.autoConnect, newValue)
            objectWillChange.send()
            // Android's preference listener applies it at once (ScooterService: applyWorkPolicy(true)): turning it on
            // connects to the active scooter without leaving the page.
            if newValue { autoConnectOnOpen() }
        }
    }

    /// Android's background_connection. Changing it applies at once, as Android's preference listener does
    /// (applyWorkPolicy): turning it on cancels a pending background stop.
    var backgroundConnection: Bool {
        get { ConnectionSettings.backgroundConnection(settings) }
        set {
            Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.App.backgroundConnection, newValue)
            objectWillChange.send()
            applyWorkPolicy()
        }
    }

    /// Android's poll_interval_ms (My scooters › Connection & recording › Telemetry refresh): 2000, 5000 or 10000 ms.
    /// Saved at once under Android's key; the session reads it at its next poll tick, as BleController does.
    var refreshMs: Int {
        get { ConnectionSettings.refreshMs(settings) }
        set {
            ConnectionSettings.setRefreshMs(settings, newValue)
            objectWillChange.send()
        }
    }

    // MARK: keeping the connection out of sight (ScooterService's work policy)

    /// The work that keeps the connection out of sight (Android's ScooterService.reasons()). None of it runs on the
    /// iPhone yet: each line becomes its feature's state when that feature arrives.
    var workReasons: WorkReasons {
        if let workReasonsSource { return workReasonsSource() }
        return WorkReasons(recording: rides.recording, // isRecording(): ride recording
                    chargeRecording: charges.recording, // isChargeRecording(): charge recording
                    // holding(): Charge done by measuring, a schedule test, a charge that just ended the ride. Keep-on isn't a
                    // reason, as on Android: its restore defers the stop itself (keepOnDefersStop).
                    holding: chargeSchedule.holding || rides.chargeEndHolds(nowMs: policyClock.nowMs, chargeRecording: charges.recording),
                    chargeAlertHold: chargeAlerts.hold,  // chargeAlertHold(): a watched charge alert or its alarm
                    chargeLiveHold: chargeLive.holding, // chargeLiveHold(): Live charging
                    phoneSaving: phone.isSaving) // phoneSaving(): a phone ride's stop still writing
    }

    /// The Background connection as the policy sees it. DEBUG: a hardware sweep's connection is kept out of sight too,
    /// so locking the phone never cuts a sweep between a change and its restore.
    private var policyBackgroundConnection: Bool {
        #if DEBUG
        if sweepHoldsConnection { return true }
        #endif
        return backgroundConnection
    }

    /// Tests: stands in for the reasons above.
    var workReasonsSource: (() -> WorkReasons)?

    /// Volt came to the front (true) or left it (false): the iPhone's scene is active, as Android's onResume to
    /// onPause. Leaving with no reason and the Background connection off ends the connection after ten seconds
    /// (BleController.suspend); coming back cancels that and connects with auto_connect on (applyWorkPolicy(true)).
    func appVisible(_ visible: Bool) {
        if stoppedForBackup { return }
        // iOS may end a hidden app without notice: the distance counted so far is written first.
        if !visible { maintenance.writeOut() }
        // Android opens its ride store and warms the ride list when its service starts: here when Volt first comes up.
        if visible { rides.open(); rides.cameOnScreen(); phone.cameOnScreen() } else { rides.wentOffScreen() }
        // Volt opened again: every off-reconnect hold ends (BleController.visibility).
        if visible { offHoldVoltOpened() }
        let shown = backgroundStop.setVisible(visible, nowMs: policyClock.nowMs, reasons: workReasons,
                                              backgroundConnection: policyBackgroundConnection)
        switch shown {
        case .returned:
            cancelBackgroundStop()
            autoConnectOnOpen()
        case .armed(let deadline):
            armBackgroundStop(deadline)
        case .none:
            if visible { autoConnectOnOpen() } else { cancelBackgroundStop() }
        }
        // Leaving sight with a hold recorded applies it to the link as it stands.
        if !visible { applyOffHold() }
        // BleController.visibility: Volt leaving the screen drops a switch change waiting for its PIN read (one tap).
        if !visible { connection?.securityLeft() }
    }

    /// Android's applyWorkPolicy(false) after a reason or the setting changed.
    func applyWorkPolicy() {
        // BleController.visibility: the recording flag the gate refuses tries, Set back and Release by.
        connection?.syncRecording()
        stopCheckForRecording()
        switch backgroundStop.reconsider(nowMs: policyClock.nowMs, reasons: workReasons, backgroundConnection: policyBackgroundConnection) {
        case .keep: cancelBackgroundStop()
        case .stop: pauseInBackground()
        case .wait, .none: break
        }
    }

    private func armBackgroundStop(_ deadline: Int64) {
        stopToken += 1
        let token = stopToken
        if releaseBackgroundTime == nil, let hold = holdBackgroundTime {
            let release = hold { [weak self] in
                // iOS is about to suspend Volt before the ten seconds are up: end the connection now, not late, whichever
                // arm (inactive, then background) took the time.
                guard let self, !self.backgroundStop.visible, self.backgroundStop.deadlineMs > 0 else { return }
                self.runBackgroundStop(force: true)
            }
            guard let release else {
                // No background time at all: the ten-second timer can't run once Volt is suspended.
                runBackgroundStop(force: true)
                return
            }
            releaseBackgroundTime = release
        }
        policyClock.after(max(0, deadline - policyClock.nowMs)) { [weak self] in
            guard let self, self.stopToken == token else { return }
            self.runBackgroundStop(force: false)
        }
    }

    private func cancelBackgroundStop() {
        stopToken += 1
        releaseBackgroundTime?()
        releaseBackgroundTime = nil
    }

    /// Android's backgroundStop.run. `force`: iOS's background time ran out first.
    private func runBackgroundStop(force: Bool) {
        let now = force ? max(policyClock.nowMs, backgroundStop.deadlineMs) : policyClock.nowMs
        switch backgroundStop.due(nowMs: now, reasons: workReasons, backgroundConnection: policyBackgroundConnection,
                                  simulating: connection?.isSimulated == true) {
        case .keep, .none: cancelBackgroundStop()
        case .wait(let ms):
            let token = stopToken
            policyClock.after(ms) { [weak self] in
                guard let self, self.stopToken == token else { return }
                self.runBackgroundStop(force: false)
            }
        case .stop: pauseInBackground()
        }
    }

    private func checkBackgroundStopOnWake() {
        // A Bluetooth event woke Volt: the charge schedule's measuring window checks the clock first, so an overdue window
        // arms or ends now, and its hold is judged before the stop below.
        chargeSchedule.tick()
        guard !backgroundStop.visible, backgroundStop.deadlineMs > 0, policyClock.nowMs >= backgroundStop.deadlineMs else { return }
        runBackgroundStop(force: false)
    }

    /// stopIdleWork: BleController.suspend ends the link; the connection stays (closed, "Paused in background") with
    /// its last readings. The simulation is left alone, as Android's suspend leaves it. Every stop Volt makes on its own
    /// comes here, so keep-on's restore after a complete charge goes first (keepOnDefersStop).
    private func pauseInBackground() {
        if keepOnDefersStop() { return }
        cancelBackgroundStop()
        connection?.pause()
    }

    /// The work policy's clock now (the keep-on hold's end is on it).
    var policyNowMs: Int64 { policyClock.nowMs }
    /// Tests: the stops keep-on deferred.
    private(set) var keepOnDeferrals = 0

    /// ScooterService.keepOnDefersStop and backgroundStop's keep-on wait: while keep-on holds the link (its restore after
    /// a complete charge due or in flight, at most KeepOnCharging.sleepHoldMs after the charge completed), the stop waits,
    /// checked every second, and goes ahead as soon as the restore is settled or the hold's end comes. The rider's
    /// Disconnect, a backup or a scooter change end the hold first, so those stop at once. Not one of the work reasons:
    /// Android's holding() doesn't count keep-on either.
    private func keepOnDefersStop() -> Bool {
        guard !backgroundStop.visible, keepOn.holds else { return false }
        keepOnDeferrals += 1
        let until = keepOn.holdEnd
        stopToken += 1
        let token = stopToken
        func check() {
            policyClock.after(1_000) { [weak self] in
                guard let self, self.stopToken == token, !self.backgroundStop.visible else { return }
                // Work that keeps the connection began meanwhile (backgroundStop's first check): no stop.
                if self.workReasons.keepsServiceUp(visible: false, backgroundConnection: self.policyBackgroundConnection,
                                                   simulating: self.connection?.isSimulated == true) {
                    self.cancelBackgroundStop()
                    return
                }
                if self.keepOn.holds && self.policyClock.nowMs < until { check(); return }
                self.cancelBackgroundStop()
                self.connection?.pause()
            }
        }
        check()
        return true
    }

    /// What BleController.connectLast did.
    enum ConnectLast: Equatable {
        /// Simulating: the simulation stays (Android's connectSimulation).
        case simulation
        /// No saved scooter (Android's NO_PROFILE notice).
        case noScooter
        /// The active scooter has no owner key (Profile.configured() is false): nothing to connect with.
        case notConfigured
        /// Already connecting to, or connected to, the active scooter.
        case alreadyConnecting
        case connecting(UUID)
    }

    /// Android's BleController.connectLast: connects to the active scooter, with its refusals. Its "held back" refusal (a
    /// release that went out unconfirmed) is connect's own: nothing connects, and the held sheet asks again.
    @discardableResult
    func connectLast() -> ConnectLast {
        if let connection, connection.isSimulated, connection.phase != .closed { return .simulation }
        guard let p = activeScooter else { return .noScooter }
        // A key the locked Keychain can't read yet is still a key (the owner check waits for the unlock).
        guard keys.keyStateForOwnerCheck(p.id) != .absent else { return .notConfigured }
        if let connection, connection.scooterID == p.id, !AppModel.disconnected(connection.phase) { return .alreadyConnecting }
        connect(p.id)
        return .connecting(p.id)
    }

    /// The app came to the front (ScooterService.applyWorkPolicy while visible): with auto_connect on and nothing
    /// connecting or connected (Android's BleController.State.DISCONNECTED), connectLast. Nil: auto_connect is off or a
    /// connection is already under way.
    @discardableResult
    func autoConnectOnOpen() -> ConnectLast? {
        #if DEBUG
        // The DEBUG hardware sweep chooses and opens the one connection itself (HardwareSweepScreen).
        if sweepHoldsConnection { return nil }
        #endif
        guard autoConnect, !stoppedForBackup else { return nil }
        if let connection, !AppModel.disconnected(connection.phase) { return nil }
        return connectLast()
    }

    /// Android's DISCONNECTED: not searching, connecting, checking the owner or connected.
    static func disconnected(_ p: ScooterConnection.Phase) -> Bool {
        switch p {
        case .idle, .closed, .stopped: return true
        default: return false
        }
    }

    // MARK: the scooter list

    func rows() -> [ScooterRow] {
        ScooterRow.rows(saved: saved, name: displayName, active: connection.flatMap { c in c.scooterID.map { ($0, c.phase) } },
                        shared: { [settings] in AppBackupStorage.profileRole(defaults: settings, $0.id) == 1 })
    }
}

/// One line of the scooter list.
struct ScooterRow: Identifiable, Equatable {
    let id: UUID
    let title: String
    let model: String
    let status: String
    let live: Bool

    /// `shared`: a shared rider's scooter (role 1), whose model line ends " · Shared rider" (MoreScreen's card).
    static func rows(saved: [SavedScooter], name: (SavedScooter) -> String,
                     active: (id: UUID, phase: ScooterConnection.Phase)?, shared: (SavedScooter) -> Bool = { _ in false }) -> [ScooterRow] {
        saved.map { s in
            let phase = active?.id == s.id ? active!.phase : nil
            let model = (s.modelName.isEmpty ? L.unknownModel : s.modelName) + (shared(s) ? TextCatalog.string("more_scooters_shared_suffix") : "")
            return ScooterRow(id: s.id, title: name(s), model: model,
                              status: phase.map(ScooterRow.status) ?? L.notConnected, live: phase == .ready)
        }
    }

    static func status(_ phase: ScooterConnection.Phase) -> String {
        switch phase {
        case .idle, .closed: return L.notConnected
        case .waitingForBluetooth(let why):
            switch why {
            case .off: return L.bluetoothOff
            case .unauthorized: return L.bluetoothDenied
            case .unsupported: return L.bluetoothUnsupported
            case .unknown, .ready: return L.waitingForBluetooth
            }
        case .searching: return L.searching
        case .connecting: return L.connecting
        case .reconnecting: return L.reconnecting
        case .checkingOwner: return L.checkingOwner
        case .opening: return L.opening
        case .ready: return L.connected
        case .stopped(let why): return why
        }
    }
}

/// Android's ScooterProfiles.active(): the profile whose id is stored as "active", else the first saved one (also what
/// remove() falls back to when the active one goes), else none.
enum ActiveScooter {
    static func pick(id: String?, among saved: [SavedScooter]) -> SavedScooter? {
        if let id, let match = saved.first(where: { $0.id.uuidString == id }) { return match }
        return saved.first
    }
}
