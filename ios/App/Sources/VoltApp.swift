// Volt for iPhone, phase 1 ("Connect"): saved scooters, Add a scooter, a read-only dashboard, and Simulation.

import SwiftUI
import VoltKit

@main
struct VoltApp: App {
    @StateObject private var session: AppSession
    @UIApplicationDelegateAdaptor(VoltAppDelegate.self) private var appDelegate

    init() {
        // Before anything opens a store or reads a setting, a scooter, a ride or a recording (AppBackupHost).
        AppBackupHost.launch()
        // Made now, not when SwiftUI first reads it (StateObject's wrappedValue is an autoclosure): the model, and with it
        // VoltAppDelegate.model, must exist before didFinishLaunching makes the one Bluetooth central (#732).
        let session = AppSession(make: VoltApp.makeModel)
        _session = StateObject(wrappedValue: session)
    }

    /// The app's one Bluetooth hub (its central carries the restore identifier, so there is only ever one): a model
    /// rebuilt after Back up & restore uses the same.
    static let bluetooth = BluetoothHub()

    /// The app's model; made again after Back up & restore closes (AppSession.restart).
    static func makeModel() -> AppModel {
        let model: AppModel
        #if DEBUG
        if let demo = RenderSetup.current {
            model = demo.makeModel()
        } else {
            model = AppModel(storage: UserDefaultsScooterListStorage(), secrets: KeychainSecretBackend(), bluetooth: VoltApp.bluetooth)
        }
        if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            model.runDevKeyImport(documents: documents)
        }
        #else
        model = AppModel(storage: UserDefaultsScooterListStorage(), secrets: KeychainSecretBackend(), bluetooth: VoltApp.bluetooth)
        #endif
        AppBackupHost.register(model)
        // A model rebuilt after Back up & restore (AppSession.restart) keeps the unlock watch for a waiting owner check;
        // the first one's is made with the central at launch (VoltAppDelegate's didFinishLaunching).
        if VoltAppDelegate.model != nil { _ = model.restoration }
        VoltAppDelegate.model = model // its didFinishLaunching makes the one Bluetooth central (Connection/Restoration.swift)
        return model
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
            AppSessionRoot(session: session)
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
    /// Battery & charging (HubPages.BATTERY).
    case battery
    /// HubPages.SETTINGS.
    case settings
    /// Settings › Units (HubPages.SETTINGS_UNITS).
    case units
    /// Settings › Developer options (HubPages.SETTINGS_DEVELOPER): where Android enters Simulation.
    case developer
    /// HubPages.RIDE: the Ride page (RidesScreen's summary).
    case ride
    /// HubPages.RIDE_RIDES (All rides & compare) and a ride's details.
    case rides
    case rideDetail(String)
    /// Settings › About & permissions (HubPages.SETTINGS_ABOUT).
    case about
    /// Service (HubPages.SERVICE) and its Maintenance reminders (HubPages.SERVICE_MAINTENANCE).
    case service
    case maintenance
}

final class Router: ObservableObject {
    @Published var path: [Route] = [] {
        // An owner-key form's entry lives while its page is in the stack.
        didSet { ownerKeyEntries = ownerKeyEntries.filter { path.contains(.addKey($0.key)) } }
    }
    /// The owner-key forms' entries (what's typed), kept here rather than in the page, so a rebuild of the page stack
    /// (Settings › Text size or Language) never clears a half-typed key or name.
    private var ownerKeyEntries: [UUID: OwnerKeyEntry] = [:]
    /// Settings' open sheet, presented from the root (SettingsSheetView), so a rebuilt page stack never closes it.
    @Published var settingsSheet: SettingsSheet?
    /// Maintenance's open sheet, held here for the same reason.
    @Published var maintenanceSheet: MaintenanceSheet?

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
        NavigationStack(path: $router.path) {
            HomeScreen()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .scooters: ScootersView()
                    case .add: AddScooterView()
                    case .addKey(let id): OwnerKeyView(sightingID: id)
                    case .moreReadings: MoreReadingsView()
                    case .controls: ControlsView()
                    case .battery: BatteryView()
                    case .settings: SettingsView()
                    case .units: UnitsSettingsView()
                    case .developer: DeveloperOptionsView()
                    case .ride: RidePageView()
                    case .rides: AllRidesView()
                    case .rideDetail(let id): RideDetailView(id: id)
                    case .about: AboutView()
                    case .service: ServiceView()
                    case .maintenance: MaintenanceScreenView()
                    }
                }
        }
        .modifier(AppSettingsRoot())
        .sheet(item: $router.settingsSheet) { SettingsSheetView(which: $0) }
        .sheet(item: $router.maintenanceSheet) { MaintenanceSheetView(which: $0) }
        .environmentObject(router)
        // The short-ride Undo bar and the ride messages, over every page (ShortRideUndoBar sits in the window's decor).
        .overlay(alignment: .bottom) { RideOverlay() }
        // A missed scheduled start, on whichever page Volt is showing (MainActivity.maybeShowMissedStart).
        .modifier(MissedStartAlert(hub: model.chargeSchedule))
        .modifier(NoticeTaps(notices: model.notices, model: model, router: router)) // a tapped notice's page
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
            if phase == .active && !model.stoppedForBackup { model.chargeSchedule.cameToFront() }
        }
        #if DEBUG
        .onAppear { RenderSetup.current?.prepare(model: model, router: router) }
        #endif
    }
}
