// Volt for iPhone, phase 1 ("Connect"): saved scooters, Add a scooter, a read-only dashboard, and Simulation.

import SwiftUI
import VoltKit

@main
struct VoltApp: App {
    @StateObject private var session: AppSession
    @UIApplicationDelegateAdaptor(VoltAppDelegate.self) private var appDelegate

    init() {
        // The next crash's note for a report's diagnostics file (CrashRecord.install; not under test, where XCTest's own
        // handlers stay).
        if NSClassFromString("XCTestCase") == nil { CrashReporter.install(file: AppModel.crashFile, appVersion: AppModel.appVersion) }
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

    /// A render (DEBUG's RenderSetup) is running: its demo model writes no widget snapshot.
    static var rendering: Bool {
        #if DEBUG
        return RenderSetup.current != nil
        #else
        return false
        #endif
    }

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
        // The home-screen widgets follow the real app's model (none under test or in a render). Renders of the widgets
        // themselves write a fixture instead (DEBUG's -voltWidgetFixture).
        var fixture = false
        #if DEBUG
        if let name = HomeWidgetFixtures.requested { HomeWidgetFixtures.run(name, model: model); fixture = true }
        #endif
        if !fixture, NSClassFromString("XCTestCase") == nil, !VoltApp.rendering, let folder = VoltWidgetStore.container() {
            let widgets = HomeWidgets(model: model, folder: folder)
            model.homeWidgets = widgets
            widgets.watch()
        }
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
                .modifier(HorizontalBars())
        }
    }
}

/// iOS 27.1's vertical toolbars turned off app-wide (owner, Dec 5: pages look like Android's). On the iPhone Duo's outer
/// display, and its inner display sideways, iOS would otherwise move a page's back button and toolbar into a bar down
/// the side under the status bar while the title stays top left. The modifier is compiled only against an SDK whose
/// SwiftUI is at least Xcode 27.2's (module version 8.1.13, checked to declare it), so an older SDK can't fail on a
/// missing symbol: Swift 6.4 with the iOS 27.0 SDK, which lacks it (#948 r1 F05), and GitHub's Xcode 16.4 build without
/// it. A build from those keeps iOS's own toolbar placement, which differs only on the iPhone Duo.
struct HorizontalBars: ViewModifier {
    func body(content: Content) -> some View {
        #if canImport(SwiftUI, _version: 8.1.13)
        if #available(iOS 27.1, *) {
            content.toolbarVerticalBehavior(.disabled)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// The pages, their routes (Route, in Areas/AreaRegistry.swift) and the sheets over the whole app are declared per area
// (Areas/*Area.swift): a new page touches no shared file.

final class Router: ObservableObject {
    @Published var path: [Route] = [] {
        // An owner-key form's entry lives while its page is in the stack.
        didSet {
            ownerKeyEntries = ownerKeyEntries.filter { path.contains(.addKey($0.key)) }
            handledOnce = handledOnce.filter { path.contains($0) }
        }
    }
    /// Pages in the stack whose one-time step on opening (the charge invite's Record this charge) has run, kept here
    /// rather than in the page, so a rebuild of the page stack never runs it again. A route leaving the stack forgets it.
    private var handledOnce: Set<Route> = []

    /// True the first time it's asked for a route in the stack, then false until that route leaves the stack.
    func once(_ route: Route) -> Bool {
        guard path.contains(route), !handledOnce.contains(route) else { return false }
        handledOnce.insert(route)
        return true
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
    /// Renders only: open Edit scooter (`model` false) or its "Which model is it?" sheet for this scooter.
    @Published var renderEdit: (id: UUID, model: Bool)?
    /// Renders only: Help support your model's "Name your drive modes" step on its own.
    @Published var renderDriveModes = false
    #endif
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var router = Router()
    @StateObject private var cues = ConnectionCues()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        AreaRegistry.shared.wrapRoot(AnyView(
            VStack(spacing: 0) {
                // The simulation's band above every page (MainActivity's shell), outside the pages' scroll; covered with the
                // page while Home's dock sheet shows (UnderHomeSheet).
                if model.connection?.isSimulated == true { SimulationBand(exit: { model.exitSimulation() }).underHomeSheet() }
                NavigationStack(path: $router.path) {
                    HomeScreen()
                        .navigationDestination(for: Route.self) { AreaRegistry.shared.view(for: $0) }
                }
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .modifier(AppSettingsRoot())
            // Email to Volt's prepared email, presented wherever Volt is (ChargeEmailHost).
            .modifier(ChargeEmailHost())
            // Find it nearby counts only failed attempts within one stay on Home (Connection/AppModel+FindNearby.swift).
            .modifier(HomeStayWatch(path: router.path))
        ))
        .environmentObject(router)
        // Volt's own links (VoltLinks: the Lock bar widget's tap) only navigate.
        .onReceive(VoltLinks.shared.$request) { request in if let request { VoltLinks.follow(request.place, router: router) } }
        // Volt in front or not (Android's onResume/onPause: ScooterService.applyVisibility). Opening the app connects to
        // the active scooter when auto_connect is on (connectLast while visible and disconnected); leaving it with no
        // work and Background connection off ends the connection after ten seconds. Renders never connect on their own.
        .onChange(of: scenePhase, initial: true) { old, phase in
            cues.attach(model)
            cues.setFocused(phase == .active)
            // Held notices wait while Volt isn't active: in the background, and under Control Center or Notification Center
            // (inactive), which cover the message line (#844 r1 F02, #888 r1 F05).
            HeldSecurityNotice.shared.inFront = HeldSecurityNotice.inFront(phase)
            #if DEBUG
            if RenderSetup.current != nil { return }
            #endif
            // A minute away closes open sub-pages back to their subject (Areas/SubPageAway.swift).
            SubPageAway.shared.phaseChanged(from: old, to: phase, router: router)
            if model.holdBackgroundTime == nil { model.holdBackgroundTime = VoltApp.holdBackgroundTime }
            model.appVisible(phase == .active)
            if phase == .active && !model.stoppedForBackup { model.chargeSchedule.cameToFront() }
        }
        #if DEBUG
        .onAppear {
            RenderSetup.current?.prepare(model: model, router: router)
            if let page = AreaRegistry.openOnLaunch(), let stack = AreaRegistry.shared.stack(to: page) { router.path = stack }
        }
        #endif
    }
}
