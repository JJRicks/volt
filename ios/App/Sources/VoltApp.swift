// Volt for iPhone, phase 1 ("Connect"): saved scooters, Add a scooter, a read-only dashboard, and Simulation.

import SwiftUI
import VoltKit

@main
struct VoltApp: App {
    @StateObject private var model: AppModel

    init() {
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
        _model = StateObject(wrappedValue: model)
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

/// The pages under Home (Android's HubPages.PARENTS: Home is the root; Settings, and My scooters and Units under it;
/// Controls and Data's readings under Home). Only the pages the iPhone has (work/ios-port/nav-STATE.md lists the rest).
enum Route: Hashable {
    /// Settings › My scooters (HubPages.SETTINGS_SCOOTERS): the switcher, Add a scooter, Connect automatically.
    case scooters
    case add
    case addKey(UUID)
    /// Data's readings (the iPhone's More readings).
    case moreReadings
    case controls
    /// HubPages.SETTINGS.
    case settings
    /// Settings › Units (HubPages.SETTINGS_UNITS).
    case units
    /// Settings › Developer options (HubPages.SETTINGS_DEVELOPER): where Android enters Simulation.
    case developer
}

final class Router: ObservableObject {
    @Published var path: [Route] = []
    #if DEBUG
    /// Renders only: open Forget's sheet for this scooter.
    @Published var renderForget: UUID?
    #endif
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var router = Router()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $router.path) {
            HomeScreen()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .scooters: ScootersView()
                    case .add: AddScooterView()
                    case .addKey(let id): OwnerKeyView(sightingID: id)
                    case .moreReadings: MoreReadingsView()
                    case .controls: ControlsView()
                    case .settings: SettingsView()
                    case .units: UnitsSettingsView()
                    case .developer: DeveloperOptionsView()
                    }
                }
        }
        .environmentObject(router)
        // Opening the app connects to the active scooter when auto_connect is on (ScooterService: connectLast while
        // visible and disconnected). Renders never connect on their own.
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active else { return }
            #if DEBUG
            if RenderSetup.current != nil { return }
            #endif
            model.autoConnectOnOpen()
        }
        #if DEBUG
        .onAppear { RenderSetup.current?.prepare(model: model, router: router) }
        #endif
    }
}
