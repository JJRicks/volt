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

enum Route: Hashable {
    case dashboard(UUID)
    case simulation
    case add
    case addKey(UUID)
    case moreReadings
    case controls
    case units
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

    var body: some View {
        NavigationStack(path: $router.path) {
            ScootersView()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .dashboard(let id): DashboardScreen(scooterID: id)
                    case .simulation: DashboardScreen(scooterID: nil)
                    case .add: AddScooterView()
                    case .addKey(let id): OwnerKeyView(sightingID: id)
                    case .moreReadings: MoreReadingsView()
                    case .controls: ControlsView()
                    case .units: UnitsSettingsView()
                    }
                }
        }
        .environmentObject(router)
        #if DEBUG
        .onAppear { RenderSetup.current?.prepare(model: model, router: router) }
        #endif
    }
}
