// Volt for iPhone, phase 1 ("Connect"): saved scooters, Add a scooter, a read-only dashboard, and Simulation.

import SwiftUI
import VoltKit

@main
struct VoltApp: App {
    @StateObject private var model: AppModel
    @UIApplicationDelegateAdaptor(VoltAppDelegate.self) private var appDelegate

    init() {
        // Before anything opens a store or reads a setting, a scooter, a ride or a recording (AppBackupHost).
        AppBackupHost.launch()
        let model: AppModel
        #if DEBUG
        if let demo = RenderSetup.current {
            model = demo.makeModel()
        } else {
            model = AppModel(storage: UserDefaultsScooterListStorage(), secrets: KeychainSecretBackend())
        }
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            model.runDevKeyImport(documents: documents)
        }
        #else
        model = AppModel(storage: UserDefaultsScooterListStorage(), secrets: KeychainSecretBackend())
        #endif
        AppBackupHost.register(model)
        VoltAppDelegate.model = model // its didFinishLaunching makes the one Bluetooth central (Connection/Restoration.swift)
        _model = StateObject(wrappedValue: model)
    }

    /// The ten-second background stop's time: iOS suspends an app soon after it leaves the screen, so its timer runs
    /// inside a background task. The expiry handler (iOS ending that time early) ends the connection at once.
    static func holdBackgroundTime(_ expired: @escaping () -> Void) -> (() -> Void)? {
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "volt.background-stop") {
            expired()
            end()
        }
        return task == .invalid ? nil : end
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.bluetooth)
                #if DEBUG
                .hardwareSweepHook(model)
                #endif
        }
    }
}

// The pages, their routes (Route, in Areas/AreaRegistry.swift) and the sheets over the whole app are declared per area
// (Areas/*Area.swift): a new page touches no shared file.

final class Router: ObservableObject {
    @Published var path: [Route] = [] {
        // An owner-key form's entry lives while its page is in the stack.
        didSet { ownerKeyEntries = ownerKeyEntries.filter { path.contains(.addKey($0.key)) } }
    }
    /// The owner-key forms' entries (what's typed), kept here rather than in the page, so a rebuild of the page stack
    /// (Settings › Text size or Language) never clears a half-typed key or name.
    private var ownerKeyEntries: [UUID: OwnerKeyEntry] = [:]
    /// The areas' open sheets over the whole app (Settings' SettingsSheetView, Maintenance's), by area, kept here so a
    /// rebuilt page stack never closes them. Each area reads and writes its own (Router extensions in Areas/).
    @Published var sheets: [String: AnyHashable] = [:]

    func ownerKeyEntry(_ sighting: UUID) -> OwnerKeyEntry {
        if let entry = ownerKeyEntries[sighting] { return entry }
        let entry = OwnerKeyEntry()
        ownerKeyEntries[sighting] = entry
        return entry
    }
    #if DEBUG
    /// Renders only: open Forget's sheet for this scooter.
    @Published var renderForget: UUID?
    #endif
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var router = Router()
    @StateObject private var cues = ConnectionCues()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        AreaRegistry.shared.wrapRoot(AnyView(
            NavigationStack(path: $router.path) {
                HomeScreen()
                    .navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
            }
            .modifier(AppSettingsRoot())
        ))
        .environmentObject(router)
        // Volt in front or not (Android's onResume/onPause: ScooterService.applyVisibility). Opening the app connects to
        // the active scooter when auto_connect is on (connectLast while visible and disconnected); leaving it with no
        // work and Background connection off ends the connection after ten seconds. Renders never connect on their own.
        .onChange(of: scenePhase, initial: true) { _, phase in
            cues.attach(model)
            cues.setFocused(phase == .active)
            #if DEBUG
            if RenderSetup.current != nil { return }
            #endif
            if model.holdBackgroundTime == nil { model.holdBackgroundTime = VoltApp.holdBackgroundTime }
            model.appVisible(phase == .active)
            if phase == .active { model.chargeSchedule.cameToFront() }
        }
        #if DEBUG
        .onAppear {
            RenderSetup.current?.prepare(model: model, router: router)
            if let page = AreaRegistry.openOnLaunch(), let stack = AreaRegistry.shared.stack(to: page) { router.path = stack }
        }
        #endif
    }
}
