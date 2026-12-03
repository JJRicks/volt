// Opening and leaving riding mode (MainActivity.openRiding, closeRiding, riderClosedRiding, dropRiding): one riding mode
// for the process, over every page as a full-screen cover, kept across a scene rebuild with its session (Android keeps
// it across recreation). The phone's changes go through RidingPhone.shared, their one owner.

import SwiftUI
import UIKit
import VoltKit

/// The interface orientations the app allows now: portrait everywhere, as before, and riding mode's own while it's open
/// (Android's riding mode works sideways; the rest of the iPhone app stays portrait).
enum RidingOrientation {
    static var allowed: UIInterfaceOrientationMask = .portrait
}

/// The app delegate's one job: the orientations above (UIApplicationDelegate's supportedInterfaceOrientationsFor).
final class VoltAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        RidingOrientation.allowed
    }
}

/// UIKit's side of RidingPhone: the screen's brightness, the idle timer and the orientation.
final class UIKitRidingPhone: RidingPhoneControls, RidingPhoneMemory {
    private let memory = UserDefaults(suiteName: "volt.riding.phone")

    var brightness: Double {
        get { Double(UIScreen.main.brightness) }
        set { UIScreen.main.brightness = CGFloat(newValue) }
    }

    func setIdleTimerDisabled(_ disabled: Bool) { UIApplication.shared.isIdleTimerDisabled = disabled }

    func holdOrientation(_ hold: Bool) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if hold, let scene {
            RidingOrientation.allowed = UIKitRidingPhone.mask(scene.interfaceOrientation)
        } else {
            RidingOrientation.allowed = RidingHost.shared.model != nil ? .allButUpsideDown : .portrait
        }
        guard let scene else { return }
        scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: RidingOrientation.allowed)) { _ in }
    }

    static func mask(_ o: UIInterfaceOrientation) -> UIInterfaceOrientationMask {
        switch o {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }

    var savedBrightness: Double? {
        get { memory?.object(forKey: "brightnessBeforeRiding") as? Double }
        set { if let newValue { memory?.set(newValue, forKey: "brightnessBeforeRiding") } else { memory?.removeObject(forKey: "brightnessBeforeRiding") } }
    }
}

final class RidingHost: ObservableObject {
    static let shared = RidingHost()
    @Published private(set) var model: RidingModel?
    /// What riding mode needs to come back after a scene rebuild (Android's Resume in the saved state).
    private(set) var resume: RidingSession.Resume?
    private var attached = false
    /// Tests: the phone and settings to use (the app's otherwise).
    var phone: RidingPhone = .shared
    var makeControls: () -> (RidingPhoneControls & RidingPhoneMemory)? = { UIKitRidingPhone() }

    /// Once at launch: a brightness left by a run that ended inside riding mode is put back.
    func attachPhone() {
        guard !attached, let controls = makeControls() else { return }
        attached = true
        keptControls = controls
        phone.attach(controls, memory: controls)
    }
    private var keptControls: AnyObject?

    /// Home's Riding mode tile, the DEBUG launch argument and auto ride mode: opens riding mode (does nothing while open).
    @discardableResult
    func open(_ app: AppModel) -> RidingModel? {
        if let model { return model }
        attachPhone()
        RidingOrientation.allowed = .allButUpsideDown
        let m = RidingModel(app: app, clock: app.rides.clock, settings: app.settings, phone: phone, resume: resume)
        resume = nil
        m.onLeave = { [weak self] in self?.drop() }
        model = m
        m.start()
        return m
    }

    /// The rider's own exit (Back or the back disc): Android's riderClosedRiding, which also holds auto ride mode.
    func riderClosed() {
        riderLeftAt = model?.clock.nowMs
        close()
    }
    /// The last time the rider left riding mode (auto ride mode's hold).
    private(set) var riderLeftAt: Int64?

    /// Leaving without the rider (the link lost on return, an automatic end): Android's dropRiding.
    func drop() { resume = nil; close() }

    private func close() {
        guard let m = model else { return }
        m.close()
        model = nil
        RidingOrientation.allowed = .portrait
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in }
        }
    }

    /// The scene is going away (rebuilt, or the app ended): the phone is put back and the session kept for the next scene.
    func sceneTornDown() {
        guard let m = model else { return }
        resume = m.session.resume()
        m.close()
        model = nil
    }
}

/// RootView's one line (`.ridingMode()`): riding mode over every page, its phone settings and its life with the scene.
struct RidingModeHost: ViewModifier {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var host = RidingHost.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .environmentObject(host)
            .fullScreenCover(isPresented: Binding(get: { host.model != nil }, set: { if !$0 { host.riderClosed() } })) {
                if let model = host.model { RidingScreenCover(model: model, leave: { host.riderClosed() }) }
            }
            .onChange(of: scenePhase) { _, phase in
                host.model?.setForeground(phase == .active)
            }
            .onAppear {
                host.attachPhone()
                #if DEBUG
                RidingLaunch.openIfAsked(app, host)
                #endif
            }
            .onDisappear { host.sceneTornDown() }
    }
}

extension View {
    func ridingMode() -> some View { modifier(RidingModeHost()) }
}

/// The cover: riding mode's view with the status bar by Android's setting and the home indicator hidden (Android hides
/// the navigation bar in riding mode).
struct RidingScreenCover: View {
    @ObservedObject var model: RidingModel
    let leave: () -> Void
    @AppStorage(RidingBars.HIDE_STATUS_BAR_KEY) private var hideStatusBar = false

    var body: some View {
        RidingView(model: model, leave: leave)
            .statusBarHidden(RidingBars.hidesStatusBar(hideStatusBar))
            .persistentSystemOverlays(.hidden)
    }
}

/// The Ride page's Riding mode tile (RidesScreen's filled red tile beside Record ride): "Open riding mode".
struct RidingModeTile: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var host: RidingHost
    var body: some View {
        Button { host.open(app) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "speedometer").font(.system(size: 26, weight: .semibold))
                Text(TextCatalog.string("riding_display_section")).font(Saira.font(.semibold, 15, relativeTo: .body))
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16).fill(VoltPalette.accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TextCatalog.string("hub_ride_open_riding"))
    }
}
