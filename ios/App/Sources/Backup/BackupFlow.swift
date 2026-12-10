// Back up & restore's state, step by step as BackupActivity runs it: the two forms, the categories with Select all, the
// password, staging, Replace everything, the scooter picker, the review, applying, saving, and busy/retry/done. One
// operation at a time on one worker queue (BackupActivity.WORKER/OPERATIONS); the views only draw this and call it.
//
// After a restore (or a backup) the page closes and the app's model is built afresh (AppSession.restart), which reads
// every store again: the iPhone's equivalent of Android closing its process ("Close Volt").
import Foundation
import VoltKit

final class BackupFlow: ObservableObject {
    enum Mode { case backUp, restore }
    enum Page: Equatable { case counting, backUp, restore, categories, scooters, review, ended }

    struct Category: Identifiable, Equatable {
        let id: String
        let label: String
        let detail: String
        var enabled: Bool
        var checked: Bool
        /// The Scooters row on Back up: its count says the file holds the owner keys (BackupActivity.warn).
        var warn = false
    }
    struct Destination: Identifiable, Equatable {
        var id: String { source }
        let source: String
        let prompt: String
        let ownerChoice: Bool
        /// The choices, in Android's order: nil is "Choose a scooter…".
        let targets: [String?]
        let names: [String]
        var selection: Int
        let spokenName: String
        var resolved: Bool { targets[selection] != nil }
    }

    let mode: Mode
    let storage: AppBackupStorage
    let preselect: String?
    /// Where the restore's file and a written backup wait (the app's own temporary folder, one per session).
    let folder: URL

    @Published private(set) var page: Page
    @Published private(set) var title: String
    @Published var status = ""
    @Published private(set) var busy = false
    @Published private(set) var terminal = false
    @Published private(set) var categories: [Category] = []
    @Published private(set) var selectAll = true
    @Published private(set) var selectAllShown = false
    @Published private(set) var selectAllFrozen = false
    @Published private(set) var scope = ""
    @Published private(set) var estimate = ""
    /// The backup carries saved scooter data Volt can't read (AppBackup.keepsUnreadable): its note shows.
    @Published private(set) var keepsUnreadable = false
    /// The note shows while the backup keeps that data: only with Scooters ticked, since the text travels with Scooters
    /// (#1004 r2 F03; Android shows it whatever is ticked).
    var showsUnreadableNote: Bool { keepsUnreadable && categories.contains { $0.id == "scooters" && $0.checked } }
    /// Restore: the file's line, and the owner-only or partial note.
    @Published private(set) var fileLine = ""
    @Published private(set) var fileNote: String?
    @Published private(set) var ownerOnly = false
    /// nil when the file isn't complete (no switch).
    @Published private(set) var replaceAll: Bool?
    /// A restore was applied: the app's data is the backup's now (the session's restart clears what came before it).
    private(set) var restored = false
    @Published private(set) var destinations: [Destination] = []
    @Published private(set) var onlySkip = false
    /// The review (Plan.messages), rendered in the shown language when drawn.
    @Published private(set) var reviewLines: [BackupLine] = []
    @Published private(set) var reviewReplace = false
    /// Scooters the restore adds that this iPhone can't connect to yet (no address, a shared user), said plainly.
    @Published private(set) var reviewNotes: [String] = []
    @Published private(set) var askingPassword = false
    @Published var passwordError: String?
    @Published var repeatError: String?
    /// A written backup waiting for the rider to save it (Save backup).
    @Published private(set) var exported: URL?
    /// The copy of `exported` the save sheet moves (each Save backup makes one), so the prepared backup stays for another
    /// try until its saved file is checked (#998).
    @Published private(set) var moving: URL?
    /// Set when the rider asked to close before the end: the confirmation (Close Volt? Nothing has changed.).
    @Published var confirmingClose = false
    /// Set when the page wants the file picker (restore) or the save sheet (back up).
    @Published var picking = false
    @Published var saving = false
    /// The bar of the wait running now (opening the file, the review, the restore: 2.0.9); nil where the spinner shows.
    @Published private(set) var bar: RestoreBar?
    /// What the bar follows (the engine reports into it).
    private(set) var following: RestoreProgress?
    private var stopTicking: (() -> Void)?
    /// The screen's steady clock, in ms (tests script it).
    var clockMs: () -> Int64 = { Int64(ProcessInfo.processInfo.systemUptime * 1000) }
    /// Reads the wait every RestoreBar.tick seconds on the main queue until the returned stop runs (tests tick by hand).
    var ticker: (@escaping () -> Void) -> (() -> Void) = { tick in
        let timer = Timer(timeInterval: RestoreBar.tick, repeats: true) { _ in tick() }
        RunLoop.main.add(timer, forMode: .common)
        return { timer.invalidate() }
    }

    private var inventory: OrderedMap<[Int64]>?
    private var picked: URL?
    private(set) var staged: BackupPrepared?
    private var hasData = false
    private var chosenCategories: [String] = []
    private var plan: BackupPlan?
    private var reviewAgain: (() -> Void)?
    /// The prepared backup as checked before the save sheet (BackupSaveCheck.written): the saved file must match it.
    private var checked: BackupSaveCheck.Checked?
    /// Set when the page goes away: a read-back still running stops and records nothing.
    private let leaving = Flag()
    final class Flag: @unchecked Sendable {
        private let lock = NSLock(); private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
    /// Opens the saved file again (the provider's own coordinated read; tests read a plain file).
    var savedFile: (URL) -> BackupSavedFile = { CoordinatedSavedFile($0) }
    /// The read-back's clock (tests script it).
    var readBackClock = BackupSaveCheck.Clock.system
    private var exportedComplete = false
    private var operations = 0
    /// Set by the page when the rider closes it: the app's model is built again then.
    var onClose: (() -> Void)?

    var worker: (@escaping () -> Void) -> Void = { BackupFlow.queue.async(execute: $0) }
    var toMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    var now: () -> Date = Date.init
    var sizeText: (Int64) -> String = BackupFlow.shortSize
    /// Formatter.formatShortFileSize (FLAG_SHORTER): 1000-based, "0 B", "950 B", "1.2 kB", "34 MB"; under 1 two decimals,
    /// under 10 one, else none. Units are Android's English symbols.
    static func shortSize(_ bytes: Int64) -> String {
        var value = Double(bytes), unit = 0
        let units = ["B", "kB", "MB", "GB", "TB", "PB"]
        while value > 900 && unit < units.count - 1 { value /= 1000; unit += 1 }
        let digits = unit == 0 ? 0 : value < 1 ? 2 : value < 10 ? 1 : 0
        let number = NumberFormatter()
        number.locale = AppSettingsState.displayLocale
        number.minimumFractionDigits = digits
        number.maximumFractionDigits = digits
        return (number.string(from: NSNumber(value: value)) ?? String(Int(value))) + " " + units[unit]
    }
    static let queue = DispatchQueue(label: "volt.backup", qos: .userInitiated)

    init(mode: Mode, storage: AppBackupStorage, preselect: String? = nil, folder: URL? = nil) {
        self.mode = mode
        self.storage = storage
        self.preselect = preselect.flatMap { BackupArchive.CATEGORIES.contains($0) ? $0 : nil }
        self.folder = folder ?? FileManager.default.temporaryDirectory.appendingPathComponent("volt-backup-" + UUID().uuidString, isDirectory: true)
        page = mode == .restore ? .restore : .counting
        title = mode == .restore ? L.backupRestoreTitle : L.backupBackUpTitle
        if mode == .restore { status = "" } else { startCounting() }
    }

    // MARK: - building blocks

    private func submit(_ work: @escaping () -> Void) {
        operations += 1
        worker { [self] in
            work()
            toMain { self.operations -= 1 }
        }
    }
    private func show(_ update: @escaping () -> Void) { toMain(update) }
    var running: Bool { busy || operations > 0 }

    private func setBusy(_ message: String) { busy = true; status = message }
    private func retry(_ message: String) { untrack(); busy = false; status = message }
    private func done(_ message: String) { untrack(); busy = false; terminal = true; status = message; page = page == .counting ? .ended : page }
    private func reset(_ title: String, _ page: Page) {
        untrack()
        self.title = title; self.page = page; status = ""; categories = []; selectAllShown = false; replaceAll = nil
        destinations = []; reviewLines = []; reviewNotes = []; askingPassword = false; passwordError = nil; repeatError = nil; fileNote = nil; ownerOnly = false
    }
    /// A new wait's bar, in the spinner's place (BackupActivity.track); the engine reports into what it returns.
    private func track() -> RestoreProgress {
        untrack()
        let next = RestoreProgress()
        following = next
        bar = RestoreBar()
        tick()
        stopTicking = ticker { [weak self] in self?.tick() }
        return next
    }
    private func untrack() {
        stopTicking?()
        stopTicking = nil
        following = nil
        bar = nil
    }
    /// One look at the wait (BackupActivity.tick): the bar, the step's words and its count; gone once nothing waits.
    func tick() {
        guard let following, busy else { untrack(); return }
        var next = bar ?? RestoreBar()
        next.tick(following.now(), at: clockMs())
        if next != bar { bar = next }
    }
    private static func refusal(_ error: Error) -> String {
        if let e = error as? BackupError { return e.message }
        return L.backupFileUnreadable
    }
    /// With a password, a refusal reads as Android's "Wrong password or bad file.", except a backup from a newer Volt:
    /// that check sits inside the encrypted file, so reaching it proves the password was right, and the screen says to
    /// update instead (Android 2.0.9 still says wrong password; FOLLOWUPS "Backups: newer-version message").
    static func passwordRefusal(_ error: Error) -> String {
        if let e = error as? BackupError, e.key == "backup_engine_backup_needs_newer_app" { return e.message }
        return L.backupWrongPassword
    }

    // MARK: - Select all (BackupActivity.selectAll, BackupSelectAll)

    func setChecked(_ id: String, _ on: Bool) {
        guard !busy, !selectAllFrozen, let i = categories.firstIndex(where: { $0.id == id }), categories[i].enabled else { return }
        categories[i].checked = on
        sync()
    }
    func setSelectAll(_ on: Bool) {
        guard !busy, !selectAllFrozen else { return }
        for i in categories.indices where categories[i].enabled { categories[i].checked = on }
        selectAll = on
        sync()
    }
    private func sync() {
        selectAll = BackupSelectAll.checked(shown: selectAll, frozen: selectAllFrozen, enabled: categories.map(\.enabled), checked: categories.map(\.checked))
        if mode == .backUp && page == .backUp { refreshScope() }
    }

    // MARK: - Back up

    private func startCounting() {
        setBusy(L.backupCounting)
        submit { [self] in
            do {
                let counted = try AppBackup.inventory(storage)
                let kept = try AppBackup.keepsUnreadable(storage)
                show { self.busy = false; self.inventory = counted; self.keepsUnreadable = kept; self.backupCategories() }
            } catch { show { self.done(L.backupInventoryUnreadable) } }
        }
    }
    private func hasItems(_ id: String) -> Bool { inventory.map { BackupScreenText.hasItems($0[id] ?? [0, 0]) } ?? false }
    private func backupCategories() {
        reset(L.backupBackUpTitle, .backUp)
        guard let inventory else { return }
        categories = BackupArchive.CATEGORIES.map { id in
            let counts = inventory[id] ?? [0, 0]
            return Category(id: id, label: BackupScreenText.label(id),
                            detail: BackupScreenText.backupDetail(id, items: counts[0], bytes: counts[1], size: sizeText),
                            enabled: hasItems(id), checked: hasItems(id) && (preselect == nil || preselect == id),
                            warn: id == "scooters" && hasItems(id))
        }
        selectAllShown = true
        selectAll = true
        sync()
    }
    private func refreshScope() {
        guard let inventory else { return }
        var total: Int64 = 0, missing = 0
        for c in categories {
            if c.checked { total += inventory[c.id]?[1] ?? 0 } else if hasItems(c.id) { missing += 1 }
        }
        scope = missing == 0 ? L.backupScopeFull : L.backupScopeSelected(missing)
        estimate = L.backupEstimate(sizeText(total))
    }
    /// Every category with data checked makes a complete backup, empty categories included.
    private func selected() -> [String] {
        var result: [String] = [], every = true
        for c in categories { if c.checked { result.append(c.id) } else if c.enabled { every = false } }
        if every && !result.isEmpty { return categories.map(\.id) }
        return result
    }
    /// createBackup: the password's rules, then the file written on the worker with the writers paused.
    func createBackup(password: String, repeated: String) {
        guard !busy, !picking, !saving, !terminal, page == .backUp else { return }
        passwordError = nil; repeatError = nil
        let chosen = selected()
        if chosen.isEmpty { status = L.backupChooseWhat; return }
        // Counted in UTF-16 units, as Android's field and the backup engine count them.
        if password.utf16.count < 8 { passwordError = L.backupPasswordShort; return }
        // The bytes, not Swift's canonical equality: two spellings of one accent derive different keys.
        if Array(password.utf8) != Array(repeated.utf8) { repeatError = L.backupPasswordsDiffer; return }
        exportedComplete = Set(chosen).isSuperset(of: BackupArchive.CATEGORIES)
        selectAllFrozen = true
        for i in categories.indices { categories[i].enabled = false }
        setBusy(L.backupEncrypting)
        let name = (exportedComplete ? "volt-full-" : "volt-selected-") + Self.stamp(now()) + ".voltbackup"
        let folder = self.folder, storage = self.storage, stamp = now()
        submit { [self] in
            let file = folder.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let keys = try AppBackup.write(storage, to: file, password: password, categories: chosen, now: stamp, record: false)
                // While the password is still held: the copy stages as a restore would, or the backup failed (#998).
                show { self.status = L.backupCheckingBackup }
                let copy: BackupSaveCheck.Checked
                do { copy = try BackupSaveCheck.written(storage, file: file, password: password, categories: chosen, held: keys) }
                catch is BackupSaveCheck.NoRoom {
                    // No room to unpack the check's copy: say so ("Not enough free storage"), not "Backup failed".
                    try? FileManager.default.removeItem(at: file)
                    show {
                        self.selectAllFrozen = false
                        for i in self.categories.indices { self.categories[i].enabled = self.hasItems(self.categories[i].id) }
                        self.retry(L.backupNotEnoughStorage)
                    }
                    return
                }
                show {
                    self.checked = copy; self.exported = file; self.busy = false
                    self.launchSave()
                }
            } catch {
                try? FileManager.default.removeItem(at: file)
                show {
                    self.selectAllFrozen = false
                    for i in self.categories.indices { self.categories[i].enabled = self.hasItems(self.categories[i].id) }
                    self.retry(L.backupFailed)
                }
            }
        }
    }
    static func stamp(_ date: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmm"
        return f.string(from: date)
    }
    /// launchSave: Save backup, then the iPhone's save sheet (Files). The button stays to try again. The sheet moves the
    /// file it's given, so it gets a copy of the prepared backup (a clone on the iPhone's disk, in a folder of its own so
    /// the name is the same); the prepared one stays until its save is checked.
    func launchSave() {
        guard !busy, !terminal else { return }
        guard let exported, FileManager.default.fileExists(atPath: exported.path) else { retry(L.backupUnavailable); return }
        dropMoving()
        let copy = folder.appendingPathComponent("save-" + UUID().uuidString, isDirectory: true).appendingPathComponent(exported.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: exported, to: copy)
        } catch { try? FileManager.default.removeItem(at: copy.deletingLastPathComponent()); retry(L.backupUnavailable); return }
        moving = copy
        status = ""
        saving = true
    }
    private func dropMoving() {
        if let moving { try? FileManager.default.removeItem(at: moving.deletingLastPathComponent()) }
        moving = nil
    }
    /// The save sheet closed: saved where the rider chose, or cancelled (nil: nothing recorded; the prepared copy stays
    /// for Save backup until the page closes, as Android's). A save counts only once the saved file is read back and
    /// matches the checked copy (BackupSaveCheck, #998): then KeyBackups is recorded and the prepared copy removed. A saved
    /// file that is short, different, or that can't be read again (or stalls for 20 s) records nothing; the screen says
    /// so and Save backup stays offered with the prepared copy.
    func saveFinished(to saved: URL?) {
        saving = false
        dropMoving()
        guard let saved, let file = exported else { if exported != nil { status = L.backupNoFile }; return }
        setBusy(L.backupCheckingBackup)
        let copy = checked, storage = self.storage, stamp = now(), source = savedFile(saved), clock = readBackClock, leaving = self.leaving
        submit { [self] in
            let matched = BackupSaveCheck.matches(source, copy, cancelled: { leaving.isSet }, clock: clock)
            guard matched else { show { self.retry(L.backupSaveUnchecked) }; return }
            try? FileManager.default.removeItem(at: file)
            AppBackup.recordKeys(storage, BackupSaveCheck.evidence(copy, matched: matched), now: stamp)
            show { self.exported = nil; self.done(L.backupSaved) }
        }
    }
    var saveName: String { exported?.lastPathComponent ?? "" }
    /// A prepared backup waits for Save backup: it was encrypted with the password typed then, so the password fields
    /// are locked and a new password can't be typed and silently ignored (#1013 r2 F01, both apps).
    var passwordsLocked: Bool { page == .backUp && exported != nil }

    // MARK: - Restore

    /// choose: the file picker (Android's "*/*": any file; Volt's are recognised by their contents).
    func choose() {
        guard !busy, !picking, !terminal else { return }
        picking = true
    }
    /// The picker closed: nil when nothing was chosen. The file is copied into the app's own folder while access to it is
    /// held (Files, iCloud Drive and other providers end access when the picker closes).
    func picked(_ url: URL?) {
        picking = false
        guard !terminal else {
            if let url, Self.inInbox(url) { try? FileManager.default.removeItem(at: url) }
            return
        }
        guard let url else { status = L.backupNoFile; return }
        setBusy(L.backupCheckingFile)
        let folder = self.folder
        submit { [self] in
            let copy = folder.appendingPathComponent("picked-" + UUID().uuidString)
            var head: [UInt8] = []
            var refused: String?
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                var failure: Error?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: nil) { readable in
                    do {
                        // The header and size first, in place: a file that isn't Volt's is refused without a copy.
                        let handle = try FileHandle(forReadingFrom: readable)
                        head = [UInt8](try handle.read(upToCount: 64) ?? Data())
                        let size = (try? handle.seekToEnd()).map { Int64(clamping: $0) }
                        try? handle.close()
                        refused = BackupArchive.refusedBeforeCopy(head, size: size)
                        if refused == nil { try FileManager.default.copyItem(at: readable, to: copy) }
                    } catch { failure = error }
                }
                // iOS's own copy of a file opened in Volt (Documents/Inbox) goes once the page has its copy, or once it is
                // refused or unreadable (#724 r2 F07): nothing else would remove it.
                if Self.inInbox(url) { try? FileManager.default.removeItem(at: url) }
                if let failure { throw failure }
            } catch {
                try? FileManager.default.removeItem(at: copy)
                show { self.refuseFile(L.backupFileUnopenable) }
                return
            }
            if let refused {
                show { self.refuseFile(refused == "backup_engine_choose_volt_backup_file" ? L.backupChooseVoltFile : TextCatalog.string(refused)) }
                return
            }
            show {
                if let old = self.picked { try? FileManager.default.removeItem(at: old) }
                self.picked = copy
                switch BackupArchive.sniff(head) {
                case .unsupported: self.refuseFile(L.backupChooseVoltFile)
                case .encrypted: self.askPassword()
                default: self.stageFile(nil)
                }
            }
        }
    }
    /// Android's 128-character field counts UTF-16 units (InputFilter.LengthFilter): cut there, never inside a
    /// character's two units.
    static func cutPassword(_ text: String) -> String {
        guard text.utf16.count > 128 else { return text }
        var out = String.UnicodeScalarView(), units = 0
        for scalar in text.unicodeScalars {
            let width = scalar.utf16.count
            if units + width > 128 { break }
            out.append(scalar)
            units += width
        }
        return String(out)
    }

    /// Whether a file is iOS's copy in the app's Documents/Inbox (a file handed to Volt from Mail or another app).
    static func inInbox(_ url: URL) -> Bool {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return false }
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).resolvingSymlinksInPath().standardizedFileURL.path
        return url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(inbox + "/")
    }

    /// The private folders of pages an ended Volt left behind (a picked owner file in plain text, a written backup):
    /// removed at launch and whenever the page closes (AppBackupHost.recover).
    static func removeStaleSessions(in temporary: URL = FileManager.default.temporaryDirectory) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: temporary.path)) ?? []
        where name.hasPrefix("volt-backup-") && UUID(uuidString: String(name.dropFirst("volt-backup-".count))) != nil {
            try? fm.removeItem(at: temporary.appendingPathComponent(name))
        }
    }

    /// A file refused before any password: a password step left from an earlier file would blame the password.
    private func refuseFile(_ message: String) {
        if askingPassword { reset(L.backupRestoreTitle, .restore) }
        retry(message)
    }
    private func askPassword() {
        retry("")
        askingPassword = true
    }
    /// openEncrypted: at least 8 characters, then staged on the worker. The password is never kept.
    func open(password: String) {
        guard !busy, !terminal, picked != nil, askingPassword else { return }
        passwordError = nil
        if password.utf16.count < 8 { passwordError = L.backupPasswordShort; return }
        setBusy(L.backupCheckingBackup)
        stageFile(password)
    }
    private func stageFile(_ password: String?) {
        guard let file = picked else { return }
        if !busy { setBusy(L.backupCheckingFile) }
        let storage = self.storage, following = track()
        submit { [self] in
            do {
                let checked = try AppBackup.stage(storage, file: file, password: password, progress: following)
                let data = AppBackup.hasData(storage, checked)
                show {
                    if self.terminal { self.submit { try? BackupArchive.discard(storage, checked) }; return }
                    if let old = self.staged { self.submit { try? BackupArchive.discard(storage, old) } }
                    self.staged = checked; self.hasData = data; self.busy = false
                    self.restoreCategories()
                }
            } catch {
                show {
                    if password != nil { self.retry(Self.passwordRefusal(error)) } else { self.refuseFile(Self.refusal(error)) }
                }
            }
        }
    }
    private func restoreCategories() {
        guard let staged else { return }
        reset(L.backupRestoreTitle, .categories)
        let date = staged.createdAtMs > 0 ? DisplayTime.dateTime(wallMs: staged.createdAtMs, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale) : nil
        switch (staged.kind, date) {
        case ("owner", _): fileLine = L.backupFileOwner
        case ("layout", _): fileLine = L.backupFileLayout
        case ("rides", nil): fileLine = L.backupFileRides
        case ("rides", let d?): fileLine = L.backupFileRidesFrom(d)
        case (_, nil): fileLine = staged.complete ? L.backupFileFull : L.backupFileSelected
        case (_, let d?): fileLine = staged.complete ? L.backupFileFullFrom(d) : L.backupFileSelectedFrom(d)
        }
        if staged.kind == "owner" { fileNote = L.backupOwnerOnlyDetail; ownerOnly = true }
        else if !staged.complete { fileNote = L.backupPartialFile }
        let preselected = preselect != nil && staged.categories[preselect!] != nil
        categories = staged.categories.entries.map { id, count in
            Category(id: id, label: BackupScreenText.label(id), detail: BackupScreenText.restoreDetail(id, count),
                     enabled: count > 0, checked: count > 0 && (!preselected || preselect == id))
        }
        selectAllShown = categories.count > 1
        selectAll = true
        sync()
        if staged.complete {
            // A cleared or new phone gets an exact copy by default; a phone with data merges.
            replaceAll = false
            setReplaceAll(!hasData && !preselected)
        }
    }
    func setReplaceAll(_ on: Bool) {
        guard !busy, replaceAll != nil, let staged else { return }
        replaceAll = on
        for i in categories.indices {
            let has = (staged.categories[categories[i].id] ?? 0) > 0
            if on || !has { categories[i].checked = on }
            categories[i].enabled = !on && has
        }
        selectAllFrozen = on
        selectAll = BackupSelectAll.checked(shown: selectAll, frozen: false, enabled: categories.map(\.enabled), checked: categories.map(\.checked)) || on
    }
    private var replacing: Bool { replaceAll == true }
    /// next: the chosen categories, then Replace everything's review, or the scooters page when anything needs a scooter.
    func next() {
        guard !busy, let staged, page == .categories else { return }
        let chosen = replacing ? BackupArchive.CATEGORIES : categories.filter(\.checked).map(\.id)
        if chosen.isEmpty { status = L.backupChooseWhatRestore; return }
        chosenCategories = chosen
        if replacing { review(replace: true, chosen: nil, note: nil); return }
        setBusy(L.backupCheckingScooters)
        let storage = self.storage
        submit { [self] in
            do {
                let needed = try AppBackup.destinations(storage, staged, chosen)
                let local = storage.scooters.scooters.map { ($0.id.uuidString, AppModel.displayName($0)) }
                show { if needed.isEmpty { self.review(replace: false, chosen: OrderedMap(), note: nil) } else { self.scooters(needed, local) } }
            } catch { show { self.retry(Self.refusal(error)) } }
        }
    }
    private func scooters(_ needed: [BackupDestination], _ local: [(String, String)]) {
        busy = false
        reset(L.backupScootersTitle, .scooters)
        var allSkip = true
        destinations = needed.map { d in
            let accountChoice = !d.accountMatches.isEmpty
            var ids: [String?] = [], names: [String] = []
            if accountChoice { ids.append(nil); names.append(L.backupChooseScooterItem) }
            for (id, name) in local where !accountChoice || d.accountMatches.contains(id) { ids.append(id); names.append(name) }
            if d.addable { ids.append(d.source); names.append(accountChoice ? L.backupAddAnotherScooter : L.backupAddFromBackup) }
            ids.append(BackupArchive.SKIP); names.append(L.backupDontRestore)
            allSkip = allSkip && ids.count == 1
            let selection = accountChoice ? 0 : d.suggested == nil ? ids.count - 1 : max(0, ids.firstIndex(of: d.suggested) ?? 0)
            let isLayout = d.source == BackupArchive.LAYOUT_SOURCE
            // A backup scooter without a saved name: the engine keeps Java's English "Saved scooter" in d.name (data, as
            // Android shows it); the iPhone words it as ios_backup_saved_scooter.
            let unnamed = !isLayout && d.name == TextCatalog.render("ios_backup_saved_scooter", language: "en")
            let name = unnamed ? TextCatalog.string("ios_backup_saved_scooter") : d.name
            let prompt = accountChoice ? L.backupDestinationSetup : isLayout ? L.backupDestinationLayout : L.backupDestinationData(name)
            let spoken = isLayout && d.name == TextCatalog.render("backup_file_layout", language: "en") ? L.backupFileLayout : name
            return Destination(source: d.source, prompt: prompt, ownerChoice: accountChoice, targets: ids, names: names, selection: selection, spokenName: spoken)
        }
        onlySkip = allSkip
    }
    func choose(_ source: String, _ index: Int) {
        guard !busy, let i = destinations.firstIndex(where: { $0.source == source }), destinations[i].targets.indices.contains(index) else { return }
        destinations[i].selection = index
    }
    var reviewReady: Bool { destinations.allSatisfy(\.resolved) }
    /// Review on the scooters page.
    func reviewChoices() {
        guard !busy, page == .scooters else { return }
        var chosen = OrderedMap<String>()
        for d in destinations {
            guard let target = d.targets[d.selection] else { status = L.backupChooseScooterFirst; return }
            chosen.put(d.source, target)
        }
        review(replace: false, chosen: chosen, note: nil)
    }
    private func review(replace: Bool, chosen: OrderedMap<String>?, note: String?) {
        guard let current = staged else { return }
        let categories = chosenCategories, storage = self.storage
        setBusy(L.backupComparing)
        let following = track()
        submit { [self] in
            do {
                let checked = try AppBackup.plan(storage, current, categories, replace: replace, chosen: chosen, progress: following)
                show {
                    self.plan = checked
                    self.reviewAgain = { [weak self] in self?.review(replace: replace, chosen: chosen, note: L.backupChangedReview) }
                    self.showReview(checked, note)
                }
            } catch {
                show { if note != nil { self.restoreCategories() }; self.retry(Self.refusal(error)) }
            }
        }
    }
    private func showReview(_ plan: BackupPlan, _ note: String?) {
        busy = false
        let owner = staged?.kind == "owner"
        reset(L.backupReviewTitle, .review)
        ownerOnly = owner
        reviewLines = plan.messages
        reviewReplace = plan.replace
        reviewNotes = BackupScreenText.cantConnectYet(plan).map(L.backupNoAddress)
        if let note { status = note }
    }
    /// applyRestore: the approved plan, applied with every writer paused. A changed phone gets a fresh review, never the
    /// stale approval; no space keeps the review to try again; anything else rolls back and ends the session.
    func apply() {
        guard !busy, page == .review, let plan, let approved = staged else { return }
        setBusy(L.backupRestoring)
        let storage = self.storage, following = track()
        submit { [self] in
            do {
                try AppBackup.apply(storage, plan, progress: following)
                show { self.staged = nil; self.restored = true; self.done(L.backupRestored) }
            } catch {
                let e = error as? BackupError
                if e?.code == .changed { show { self.reviewAgain?() }; return }
                if e?.code == .noSpace { let text = e!.message; show { self.retry(text) }; return }
                // Refused before any change (writers busy: a ride recording): the review stays, with Android's words.
                if let e, e.key?.hasPrefix("service_") == true { let text = e.message; show { self.retry(text) }; return }
                try? BackupArchive.discard(storage, approved)
                show { self.staged = nil; self.done(L.restoreFailed) }
            }
        }
    }

    // MARK: - leaving

    /// requestClose: nothing while busy; at the end, close; before it, ask (Close Volt? Nothing has changed.).
    func requestClose() {
        guard !running else { return }
        if terminal { close() } else { confirmingClose = true }
    }
    /// closeProcess: the staged copy, a written backup and the picked file removed (behind any running work), then the page
    /// closes and the app's model is built again.
    func close() {
        guard !running else { return }
        confirmingClose = false
        busy = true
        let old = staged, storage = self.storage, folder = self.folder
        staged = nil; exported = nil; picked = nil; moving = nil
        submit { [self] in
            if let old { try? BackupArchive.discard(storage, old) }
            try? FileManager.default.removeItem(at: folder)
            show { self.busy = false; self.terminal = true; self.onClose?() }
        }
    }
    /// The page went away without Close (the app ended or the view was dismissed by the system): clean up behind any work.
    func abandon() {
        leaving.set()
        let old = staged, storage = self.storage, folder = self.folder
        staged = nil; exported = nil; picked = nil; moving = nil
        worker { if let old { try? BackupArchive.discard(storage, old) }; try? FileManager.default.removeItem(at: folder) }
    }
}
