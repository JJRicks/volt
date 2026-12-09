// The app's model and the Back up & restore page over it. Android runs a backup or a restore as terminal maintenance:
// the service stops (ScooterService.prepareDataMaintenance), BackupActivity covers the app, and "Close Volt" ends the
// process so every store is read fresh on the next start. The iPhone keeps the process: the page covers the app, its
// writers are paused around each operation (AppBackupHost.register), and when the page closes the model is built again
// (restart), which reads every store afresh, after a restore, a backup or a cancel alike.
import SwiftUI
import VoltKit

final class AppSession: ObservableObject {
    /// The one session (the app's); nil in tests that build views without it.
    private(set) static weak var current: AppSession?

    /// The app's model; nil while launch recovery needs attention (only the recovery page runs, no store opens).
    @Published private(set) var model: AppModel?
    /// Bumped by restart, so every page is built again over the new model.
    @Published private(set) var generation = 0
    /// The open Back up & restore page, if any.
    @Published var flow: BackupFlow?
    /// MainActivity.dataBackup's dialogs, then a refusal (beginBackup's toast).
    @Published var prompt: BackupPrompt?

    private let make: () -> AppModel

    init(make: @escaping () -> AppModel) {
        self.make = make
        // The saved language and text size before anything is built: the model's notices (the alarm's Stop), and a
        // background launch's words (state restoration, the maintenance check, the widgets), which no page applies
        // (#1036 r1 F05).
        AppSettingsState.applyScaleAndLanguage()
        model = AppBackupHost.recoveryError == nil ? make() : nil
        AppSession.current = self
    }

    /// Launch recovery again (tests stand in for it).
    var recover: () -> Void = { AppBackupHost.recover() }

    /// The page closed: launch recovery runs again (a restore whose rollback failed is finished or rolled back, as at
    /// a start), then a fresh model reads every store again. The old one stopped when the page opened. Its readings
    /// history closes, as ScooterService.prepareDataMaintenance closes Android's (close, closeAndAwait): it takes no
    /// more writes, and the new model's history runs nothing until the old one's queued writes and close have run, so
    /// none lands after the new one's.
    /// What the prompt asked last (askBackup's onOpen) runs when its page opens.
    private var onOpen: (() -> Void)?

    /// - Parameter restored: a restore was applied, so the home-screen widgets' snapshot (another scooter's, perhaps)
    ///   goes with the old data; the new model writes them again from what was restored once it connects.
    func restart(restored: Bool = false) {
        // The old model's widget writer stops first: nothing of the old data is written after this.
        model?.homeWidgets?.stop()
        model?.dropConnection()
        model?.history.close()
        // The connection activity outlives the page, as the iPhone's process does (Android's closeProcess ends both;
        // IOS-ANDROID-DIFFERENCES).
        let activity = model?.activity
        recover()
        // A restore may bring another language or text size: applied before the new model is built, as at launch.
        AppSettingsState.applyScaleAndLanguage()
        model = AppBackupHost.recoveryError == nil ? make() : nil
        if let activity { model?.activity = activity }
        if restored {
            if let widgets = model?.homeWidgets { widgets.clear() } else { HomeWidgets.clearContainer() }
        }
        // A failed recovery leaves no model: the delegate doesn't keep the stopped one (#724 r2 F02).
        if model == nil { VoltAppDelegate.model = nil }
        generation += 1
    }

    // MARK: opening the page (MainActivity.dataBackup and beginBackup)

    enum BackupPrompt: Identifiable, Equatable {
        /// Back up & restore (or Ride backups): Back up, Restore, Cancel.
        case choose(preselect: String?)
        /// Back up? / Restore?: Cancel, Continue.
        case confirm(restore: Bool, preselect: String?)
        /// Why it can't start now.
        case refused(String)
        var id: String {
            switch self {
            case .choose(let p): return "choose" + (p ?? "")
            case .confirm(let r, let p): return "confirm\(r)" + (p ?? "")
            case .refused(let t): return "refused" + t
            }
        }
    }

    /// Settings › Back up & restore (preselect nil), or the Ride page's Ride backups (preselect "rides"), or Forget's Save
    /// backup first (straight to Back up with Scooters).
    /// `onOpen` runs once, only when the page this prompt leads to actually opens (Continue, and not refused): never on
    /// Cancel. Setup's last page stores its Home style pick there (#840 review).
    func askBackup(restore: Bool? = nil, preselect: String? = nil, onOpen: (() -> Void)? = nil) {
        guard flow == nil else { return }
        self.onOpen = onOpen
        if let restore { prompt = .confirm(restore: restore, preselect: preselect) } else { prompt = .choose(preselect: preselect) }
    }

    #if DEBUG
    /// Renders only (data-backup-ask): the question is a picture. Its answers open nothing: begin never reaches
    /// AppBackupHost.storage (the install's real data), so no backup or restore starts from a render.
    var promptsInert = false
    #endif

    /// beginBackup: refused (with Android's words) while something owns app data; otherwise the page opens.
    @discardableResult
    func begin(restore: Bool, preselect: String?, file: URL? = nil) -> BackupFlow? {
        #if DEBUG
        if promptsInert { prompt = nil; onOpen = nil; return nil }
        #endif
        guard flow == nil else { return nil }
        let opening = onOpen
        onOpen = nil
        guard let storage = AppBackupHost.storage else {
            prompt = .refused(TextCatalog.string("service_maintenance_failed")); return nil
        }
        guard let model else { return nil }
        if let reason = AppBackupHost.busy(model) { prompt = .refused(TextCatalog.string(reason)); return nil }
        let opened = BackupFlow(mode: restore ? .restore : .backUp, storage: storage, preselect: preselect)
        opened.onClose = { [weak self, weak opened] in
            guard let self, let opened, self.flow === opened else { return }
            self.flow = nil
            self.restart(restored: opened.restored)
        }
        // A file opened in Volt isn't the prompt's page: an earlier, cancelled prompt's step never runs for it.
        if file == nil { opening?() }
        // Android stops its service while BackupActivity is up: this model connects to nothing and writes nothing until
        // the page closes and restart replaces it.
        model.stopForBackup()
        flow = opened
        if let file { opened.picked(file) }
        return opened
    }

    /// A file handed to Volt (Open in Volt from Files, Mail or a share sheet): the Restore page with that file, as if
    /// chosen there. Refused with the reason while a ride is recording or another backup page is open.
    func open(_ url: URL) {
        // Volt's own links (the Lock bar widget's tap) only navigate; any other link that isn't a file is ignored.
        if VoltLinks.shared.open(url) { return }
        guard url.isFileURL else { return }
        if let flow {
            if flow.mode == .restore && flow.page == .restore && !flow.running { flow.picked(url); return }
            prompt = .refused(TextCatalog.string("service_wait_backup"))
        } else if begin(restore: true, preselect: nil, file: url) != nil {
            return
        }
        // Refused: iOS's copy of the file in Documents/Inbox would stay there for good (#724 r2 F07).
        if BackupFlow.inInbox(url) { try? FileManager.default.removeItem(at: url) }
    }
}

#if DEBUG
extension AppSession {
    /// Renders only: Back up & restore at one step (BackupRenders), over the app; data-backup-ask: its first question
    /// (Back up or Restore), as Settings' row asks it.
    func openRender() {
        if RenderSetup.current?.screen == "data-backup-ask" {
            // Inert: Back up or Restore, then Continue, closes the question and opens nothing (#923 r1 F04).
            promptsInert = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.prompt = .choose(preselect: nil) }
            return
        }
        guard flow == nil, let screen = RenderSetup.current?.screen, let rendered = BackupRenders.flow(screen) else { return }
        rendered.onClose = { [weak self] in self?.flow = nil }
        flow = rendered
    }
}
#endif

/// The app with its session: the model's pages, the Back up & restore page over them, its dialogs, and Open in Volt.
struct AppSessionRoot: View {
    @ObservedObject var session: AppSession

    var body: some View {
        if let model = session.model { app(model) } else { RecoveryFailedPage().modifier(AppSettingsRoot()) }
    }

    private func app(_ model: AppModel) -> some View {
        RootView()
            .environmentObject(model)
            .environmentObject(model.bluetooth)
            #if DEBUG
            .hardwareSweepHook(model)
            #endif
            .id(session.generation)
            .modifier(BackupPrompts(session: session))
            .fullScreenCover(item: $session.flow) { flow in
                BackupPage(flow: flow).modifier(AppSettingsRoot())
            }
            .onOpenURL { session.open($0) }
            #if DEBUG
            .onAppear { session.openRender() }
            #endif
            // The window, for the rules that read it (VoltWindow.swift), the backup page's cover and every sheet included.
            .modifier(VoltWindowReader())
    }
}

extension BackupFlow: Identifiable {
    var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// MainActivity.dataBackup's two dialogs and beginBackup's refusal.
struct BackupPrompts: ViewModifier {
    @ObservedObject var session: AppSession

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(get: { session.prompt != nil }, set: { if !$0 { session.prompt = nil } }), presenting: session.prompt) { prompt in
            switch prompt {
            case .choose(let preselect):
                // The next dialog after this one has gone (the alert's binding clears the prompt as it closes).
                Button(L.importBackUp) { DispatchQueue.main.async { session.prompt = .confirm(restore: false, preselect: preselect) } }
                Button(L.importRestore) { DispatchQueue.main.async { session.prompt = .confirm(restore: true, preselect: preselect) } }
                Button(L.cancel, role: .cancel) {}
            case .confirm(let restore, let preselect):
                Button(L.cancel, role: .cancel) {}
                Button(L.confirmContinue) { DispatchQueue.main.async { session.begin(restore: restore, preselect: preselect) } }
            case .refused:
                Button(L.close, role: .cancel) {}
            }
        } message: { prompt in
            switch prompt {
            case .choose(let preselect): Text(preselect == "rides" ? L.importRidesSummary : L.importAllSummary)
            case .confirm(let restore, _): Text(restore ? L.importRestoreBody : L.importPauseBody)
            case .refused(let text): Text(text)
            }
        }
    }

    private var title: String {
        switch session.prompt {
        case .choose(let preselect)?: return preselect == "rides" ? L.importRidesTitle : L.importAllTitle
        case .confirm(let restore, _)?: return restore ? L.importRestoreTitle : L.importBackUpTitle
        case .refused?, nil: return L.backupAndRestore
        }
    }
}
