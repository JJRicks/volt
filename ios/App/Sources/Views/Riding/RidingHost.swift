// Opening and leaving riding mode (MainActivity.openRiding, closeRiding, riderClosedRiding, dropRiding): one riding mode
// for the process, over every page as a full-screen cover, kept across a scene rebuild with its session (Android keeps
// it across recreation). The phone's changes go through RidingPhone.shared, their one owner.

import Combine
import SwiftUI
import UIKit
import VoltKit

/// The interface orientations the app allows now: every one but upside down, as Android's app turns with the phone
/// (owner, Dec 5: sideways like Android, the iPhone Duo's folded outer display included), and riding mode's held one
/// while its Lock on open holds it.
enum RidingOrientation {
    /// The app's own, outside riding mode's hold (Android's: no orientation lock outside riding mode).
    static let app: UIInterfaceOrientationMask = .allButUpsideDown
    static var allowed: UIInterfaceOrientationMask = startMask

    #if DEBUG
    /// Renders only: `-voltOrientation landscape` starts the app turned sideways (landscape right), as a phone held
    /// sideways shows it; the simulator can't be turned from a script.
    private static var startMask: UIInterfaceOrientationMask {
        UserDefaults.standard.string(forKey: "voltOrientation") == "landscape" ? .landscapeRight : app
    }
    #else
    private static var startMask: UIInterfaceOrientationMask { app }
    #endif

    /// Tells every view controller of the scene (the page and the cover over it) that the allowed set changed, then asks
    /// the scene for it.
    static func apply(_ scene: UIWindowScene?) {
        guard let scene else { return }
        for w in scene.windows {
            var vc = w.rootViewController
            while let c = vc { c.setNeedsUpdateOfSupportedInterfaceOrientations(); vc = c.presentedViewController }
        }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: allowed)) { _ in }
    }
}

/// Riding mode's part of the app delegate (Restoration.swift's VoltAppDelegate): the orientations above.
extension VoltAppDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        RidingOrientation.allowed
    }
}

/// The display riding mode's brightness is read from and written to (UIScreen; a stand-in in tests).
protocol RidingBrightnessScreen: AnyObject {
    var brightness: CGFloat { get set }
}

extension UIScreen: RidingBrightnessScreen {}

/// UIKit's side of RidingPhone: the screen's brightness, the idle timer and the orientation.
final class UIKitRidingPhone: RidingPhoneControls, RidingPhoneMemory {
    private let memory = UserDefaults(suiteName: "volt.riding.phone")

    /// Riding brightness stays on UIScreen.main, not the scene's display (#954 r1): UIKit's UIScreen.h documents
    /// `brightness` as "Only supported by main screen", and a brightness read on one display and put back after a fold
    /// on the other would leave the first one raised (the saved level carries no screen). So the display it's read from
    /// is kept, and every write, the put-back included, goes there.
    var screen: () -> RidingBrightnessScreen = { UIScreen.main }
    private var held: RidingBrightnessScreen?

    private var shown: RidingBrightnessScreen {
        if let held { return held }
        let s = screen()
        held = s
        return s
    }

    var brightness: Double {
        get { Double(shown.brightness) }
        set { shown.brightness = CGFloat(newValue) }
    }

    func setIdleTimerDisabled(_ disabled: Bool) { UIApplication.shared.isIdleTimerDisabled = disabled }

    func holdOrientation(_ hold: Bool) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        if hold, let scene {
            RidingOrientation.allowed = UIKitRidingPhone.mask(scene.interfaceOrientation)
        } else {
            RidingOrientation.allowed = RidingOrientation.app
        }
        RidingOrientation.apply(scene)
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
    /// Riding mode just left, drawn while it fades out over Home (Motion.crossfade's old window); nil once it's gone.
    @Published private(set) var fading: RidingModel?
    /// Leaving lands on Home (MainActivity.closeRiding: showPage(HubPages.HOME)); RootView's page stack sets it.
    var showHome: () -> Void = {}
    /// Leaving lands on a notice's page (below); RootView's page stack sets it, a rebuilt scene's stack included.
    var showPage: ([Route]) -> Void = { _ in }
    /// The page a tapped notice opened (NoticeTaps) while riding mode was up or waiting to be restored: leaving lands on
    /// it instead of Home, as Android's deferred maintenance tap opens once riding mode closes (pendMaintenance, then
    /// showMaintenanceFromNotice in the rebuild that follows closeRiding or dropRiding). The route itself is kept, not a
    /// flag (#1063 P3): a scene rebuilt while riding mode is open has a new page stack, which gets it again.
    private(set) var noticeRoute: [Route]?

    /// NoticeTaps opened a page: kept for riding mode's close when riding mode is up (or a rebuilt scene will bring it back).
    func noticeOpenedPage(_ route: [Route]) {
        if model != nil || resume != nil { noticeRoute = route }
    }
    /// Tests and Reduce Motion: whether the crossfade runs (Android: animations on).
    var motionOn: () -> Bool = { !UIAccessibility.isReduceMotionEnabled }
    /// Runs the fade's end after its seconds on the main queue; tests take it and run it themselves (no real-time waits).
    var afterFade: (TimeInterval, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }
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
    /// `active`: whether Volt is in front now (the scene's phase), which riding mode takes at once, so its brightness and
    /// keep-awake apply (or wait) whatever an earlier riding mode left.
    @discardableResult
    func open(_ app: AppModel, active: Bool = true) -> RidingModel? {
        if let model { return model }
        attachPhone()
        RidingOrientation.allowed = RidingOrientation.app
        watch(app)
        let m = RidingModel(app: app, clock: app.rides.clock, settings: app.settings, phone: phone, resume: resume, linkLog: linkLog)
        resume = nil
        m.onLeave = { [weak self] in self?.drop() }
        // An alert that fires while riding mode is open goes to its banner (ChargeAlertHub.showInRiding).
        app.chargeAlerts.ridingOpen = { [weak self] in self?.model != nil }
        // In place, no slide: riding mode crossfades in over the page (RidingCrossfade).
        RidingCrossfade.instantly { fading = nil; model = m }
        // The scene's phase goes in before the phone's changes start (#764 r2).
        m.start(inFront: active)
        m.setForeground(active)
        return m
    }

    /// The rider's own exit (Back or the back disc): Android's riderClosedRiding, which also holds auto ride mode.
    func riderClosed() {
        if let m = model {
            riderLeftAt = m.clock.nowMs
            // Backing out holds auto ride mode until the riding session really ends (AutoStartPolicy).
            m.app?.rides.autoStartPolicy.riderLeftRidingMode()
        }
        close()
    }

    /// Auto ride mode (MainActivity.maybeAutoOpenRiding): at most once per connection, only while Volt is in front with
    /// nothing over its page (no sheet, dialog or keyboard), the switch on and the scooter moving on a real link.
    @discardableResult
    func maybeAutoOpen(_ app: AppModel, active: Bool, covered: Bool, pageClear: Bool = true) -> Bool {
        guard model == nil else { return false }
        let f = app.rideFacts()
        let moving = !f.simulating && AutoStartPolicy.moving(connected: f.ready, speedRaw: f.speedRaw, sampleMs: f.speedMs, nowMs: app.rides.clock.nowMs)
        let clear = AutoStartPolicy.screenClear(resumed: active, windowFocused: !covered, ridingOpen: false, onboarding: false,
                                                inSetupOrEditor: !pageClear, textEntry: false)
        let policy = app.rides.autoStartPolicy
        guard policy.shouldOpenRidingMode(enabled: app.settings.bool(forKey: AutoStartPolicy.autoRideModeKey), moving: moving, screenClear: clear) else { return false }
        policy.rideModeOpened()
        open(app, active: active)
        return true
    }

    /// Whether anything of Volt's covers its page: a sheet, a dialog or a full-screen flow presented over it, the keyboard
    /// up, or Home's dock sheet showing (Android's window focus and sheetShowing, inSetupOrEditor and a text field in focus).
    @MainActor
    static func pageCovered() -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) else { return true }
        return pageCovered(window: window.rootViewController?.presentedViewController != nil || keyboardUp)
    }

    /// The window's own cover (a presented controller or the keyboard), or Home's dock sheet (All), which is drawn in Home's
    /// page rather than presented: it covers the page whenever it shows (pulled, opening, open, dragged, closing or let
    /// go: anything but gone), as Android's maybeAutoOpenRiding waits for !sheetShowing() (#1039 r1 F01).
    @MainActor
    static func pageCovered(window: Bool) -> Bool {
        window || HomeSheets.shared.shown != nil
    }
    static var keyboardUp = false

    /// HubPages.CLEAR_FOR_RIDING: Home, Ride, All rides, Data, Controls, Battery (and Lights, which the iPhone hasn't).
    /// Setup flows, settings, a ride's details and every other page are not clear (MainActivity.inSetupOrEditor).
    static func clearForRiding(_ path: [Route]) -> Bool {
        guard let page = path.last?.page else { return true }
        return clearPages.contains(page)
    }
    static let clearPages: Set<String> = [HubPages.home, HubPages.ride, HubPages.rideRides, HubPages.data, HubPages.controls,
                                          HubPages.battery, HubPages.lights]    /// The last time the rider left riding mode (auto ride mode's hold).
    private(set) var riderLeftAt: Int64?

    /// Keep screen awake (Ride › Recording settings, on by default) while a ride records and Volt is in front, outside
    /// riding mode too (MainActivity's KeepScreenOn.wanted look); riding mode keeps the screen on whatever it says.
    func keepAwakeForRecording(_ app: AppModel, active: Bool, recording: Bool? = nil) {
        attachPhone()
        lastActive = active
        let setting = app.settings.object(forKey: KeepScreenOn.SETTING_KEY) as? Bool ?? true
        phone.setRecordingAwake(KeepScreenOn.wanted(resumed: active, keepAwakeSetting: setting, recording: recording ?? app.rides.recording,
                                                    ridingShown: false))
    }
    /// Whether Volt was in front at the last look (the scene's phase).
    private var lastActive = false

    /// The connection's ups and downs for the whole process, as ScooterService.rideLink() keeps them: a rebuilt scene's
    /// riding mode is judged on the same log its leave was taken from (RidingSession.Resume.restoresHome).
    let linkLog = RidingLink.Log(process: Int64(ProcessInfo.processInfo.processIdentifier))
    private var watching: [AnyCancellable] = []
    private weak var watchedApp: AppModel?

    /// Once per app: the link log follows every change of the connection (riding mode open or not, across a scene
    /// rebuild), and Keep screen awake is judged again the moment its switch changes or a recording starts, ends or is
    /// recovered after a relaunch, not at the app's next change (the switch is also read on every refresh on Android).
    func watch(_ app: AppModel) {
        guard watchedApp !== app else { return }
        watchedApp = app
        watching = []
        app.objectWillChange.sink { [weak self, weak app] _ in
            DispatchQueue.main.async { if let self, let app { self.observeLink(app) } }
        }.store(in: &watching)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification, object: app.settings)
            .map { [weak app] _ in app?.settings.object(forKey: KeepScreenOn.SETTING_KEY) as? Bool ?? true }
            .prepend(app.settings.object(forKey: KeepScreenOn.SETTING_KEY) as? Bool ?? true)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak app] _ in if let self, let app { self.keepAwakeForRecording(app, active: self.lastActive) } }
            .store(in: &watching)
        app.rides.$active.map { $0 != nil }.removeDuplicates()
            .sink { [weak self, weak app] recording in
                if let self, let app { self.keepAwakeForRecording(app, active: self.lastActive, recording: recording) }
            }
            .store(in: &watching)
        observeLink(app)
    }

    private func observeLink(_ app: AppModel) {
        let c = app.connection
        linkLog.observe(connected: c.map { AppModel.linkUp($0.phase) } ?? false, ownPause: c?.pausedInBackground == true)
    }

    /// Leaving without the rider (the link lost on return, an automatic end): Android's dropRiding.
    func drop() { resume = nil; close() }

    private func close() {
        guard let m = model else { return }
        m.close()
        // Every way out lands on Home, under riding mode as it fades out (220 ms, Motion.CROSSFADE_MS), or on the page a
        // notice tapped while riding opened (noticeRoute): already under it, or put back under it in a rebuilt scene.
        let fades = motionOn()
        let route = noticeRoute
        noticeRoute = nil
        RidingCrossfade.instantly {
            if let route { showPage(route) } else { showHome() }
            model = nil; fading = fades ? m : nil
        }
        if fades {
            afterFade(RidingCrossfade.seconds) { [weak self, weak m] in
                guard let self, let m, self.fading === m else { return }
                RidingCrossfade.instantly { self.fading = nil }
            }
        }
        RidingOrientation.allowed = RidingOrientation.app
        RidingOrientation.apply(UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first)
    }

    /// The scene is going away (rebuilt, or the app ended): the phone is put back, the app's orientations go back to
    /// its own (no hold left behind), and the session is kept for the next scene, which opens riding mode again with it (Android keeps riding
    /// mode across a recreation).
    func sceneTornDown() {
        fading = nil
        guard let m = model else { return }
        resume = m.session.resume()
        m.close(rebuild: true)
        model = nil
        RidingOrientation.allowed = RidingOrientation.app
    }

    /// A scene appeared: riding mode comes back where a rebuild tore it down, with its kept session, unless the ride
    /// ended by itself or the link was lost while away, which shows Home instead (MainActivity's ridingRestore:
    /// RidingSession.Resume.restoresHome); nothing is kept after that. Riding mode then takes the scene's state (in front
    /// or not), so its brightness and keep-awake apply at once.
    @discardableResult
    func sceneAttached(_ app: AppModel, active: Bool) -> RidingModel? {
        watch(app)
        guard model == nil, let kept = resume else { return nil }
        observeLink(app)
        if RidingSession.Resume.restoresHome(kept, autoEndsNow: app.rides.autoEnds, now: linkLog.now(), recording: app.rides.recording,
                                             elapsedMs: app.rides.clock.nowMs) {
            resume = nil
            // Home, or the page a notice opened while riding mode was up or waited (a rebuilt scene's new stack gets it).
            if let route = noticeRoute { showPage(route) }
            noticeRoute = nil
            app.chargeAlerts.ridingModeClosed()
            return nil
        }
        return open(app, active: active)
    }
}

/// RootView's one line (`.ridingMode()`): riding mode over every page, its phone settings and its life with the scene.
struct RidingModeHost: ViewModifier {
    @EnvironmentObject private var app: AppModel
    /// RootView's page stack: auto ride mode opens only over the pages Android lists as clear (HubPages.CLEAR_FOR_RIDING).
    @EnvironmentObject private var router: Router
    @ObservedObject private var host = RidingHost.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .environmentObject(host)
            .fullScreenCover(isPresented: Binding(get: { host.model != nil || host.fading != nil }, set: { if !$0 { host.riderClosed() } })) {
                if let model = host.model ?? host.fading {
                    RidingScreenCover(model: model, leave: { host.riderClosed() }, leaving: host.model == nil).environmentObject(app)
                        // Over the page, so the crossfade shows it (the cover's own backdrop would hide it).
                        .presentationBackground(.clear)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                host.model?.setForeground(phase == .active)
                host.keepAwakeForRecording(app, active: phase == .active)
            }
            // Auto ride mode looks at every change of the app's state (ScooterService.changed), as Android's activity does.
            .onReceive(app.objectWillChange.receive(on: DispatchQueue.main)) { _ in
                host.keepAwakeForRecording(app, active: scenePhase == .active)
                guard scenePhase == .active, host.model == nil else { return }
                // Home in edit mode is busy (DashboardScreen.busy: editing), as a page that isn't clear for riding.
                let homeBusy = router.path.isEmpty && app.widgetsHomeEditing
                host.maybeAutoOpen(app, active: true, covered: RidingHost.pageCovered(), pageClear: RidingHost.clearForRiding(router.path) && !homeBusy)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in RidingHost.keyboardUp = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in RidingHost.keyboardUp = false }
            .onAppear {
                // This scene's page stack, set before sceneAttached, which may put a notice's page on it.
                host.showHome = { [weak router] in router?.path = [] }
                host.showPage = { [weak router] in router?.path = $0 }
                host.attachPhone()
                host.sceneAttached(app, active: scenePhase == .active)
                host.keepAwakeForRecording(app, active: scenePhase == .active)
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
    /// Riding mode has been left: it fades out over Home and takes no touches.
    var leaving = false
    @AppStorage(RidingBars.HIDE_STATUS_BAR_KEY) private var hideStatusBar = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var direction
    @Environment(\.ridingMessageFrame) private var messageFrame
    /// The crossfade's share shown (0 to 1).
    @State private var shown = 0.0

    var body: some View {
        RidingView(model: model, leave: leave)
            .background(VoltPalette.background.ignoresSafeArea())
            .opacity(shown)
            .allowsHitTesting(!leaving)
            .onAppear { fade(to: leaving ? 0 : 1) }
            .onChange(of: leaving) { _, out in fade(to: out ? 0 : 1) }
            // iOS's back swipe from the leading edge leaves riding mode, as Android's system back does (owner, Dec 9). Its
            // strip lies in the frame's own margin less the burn-in drift, so it never takes a touch from a control (a Lock
            // slide included) wherever the drift has moved them (#1046 r1 F05).
            .overlay(alignment: .leading) {
                Color.clear
                    .frame(width: RidingEdgeSwipe.width(drift: CGFloat(model.snapshot.driftX)))
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .global).onEnded { drag in
                        guard !leaving else { return }
                        if RidingEdgeSwipe.leaves(translation: drag.translation, predicted: drag.predictedEndTranslation,
                                                  rightToLeft: direction == .rightToLeft) { leave() }
                    })
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            // The ride messages and the too-short ride's Undo bar over riding mode, as Android's maybeShowUndoBar puts
            // them over it (the cover would otherwise hide RootView's own): the messages at the foot, or just above the
            // stopped controls while they show, never over Lock and never taking a touch (#1056 r1 F04), and the Undo bar
            // at the top under the status bar (ShortRideUndoBar's atTop in riding mode).
            .overlayPreferenceValue(RidingMessageFloor.Key.self, alignment: .bottom) { controls in
                GeometryReader { g in
                    let lift = RidingMessageFloor.lift(tops: controls.map { g[$0].minY }, height: g.size.height)
                    asRidingMode(RideOverlay(parts: .messages))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { messageFrame?($0) }
                        .padding(.bottom, lift)
                        .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
                }
                .allowsHitTesting(false)
            }
            .overlay(alignment: .top) { asRidingMode(RideOverlay(parts: .undoAtTop)) }
            .statusBarHidden(RidingBars.hidesStatusBar(hideStatusBar))
            .persistentSystemOverlays(.hidden)
    }

    private func fade(to target: Double) {
        // FADE over 220 ms; at once with Reduce Motion.
        VoltMotion.animate(reduce: RidingModel.reduceMotionOverride ?? reduceMotion, .timingCurve(0.4, 0, 0.6, 1, duration: RidingCrossfade.seconds)) {
            shown = target
        }
    }

    /// RidingView's night look for what sits over it: the same night-vision filter, and dark whenever night vision
    /// shows, so a Light-theme rider at night never gets a bright bar (#801 r1 F06).
    private func asRidingMode(_ content: some View) -> some View {
        content
            .nightVision(amount: model.snapshot.nightAmount)
            .environment(\.colorScheme, model.snapshot.night ? .dark : colorScheme)
    }
}

/// Where riding mode's floating message sits (#1056 r1 F04): at the foot, or, while the stopped controls show, its foot
/// 8 pt above their top, so a Lock refusal never hides the switch's state. It takes no touches either, so a retap on the
/// switch always lands. Android's toast floats over the window the same way, apart from its views.
enum RidingMessageFloor {
    /// The stopped controls' bounds (Lock and Record, each RidingStoppedOver showing them).
    struct Key: PreferenceKey {
        static let defaultValue: [Anchor<CGRect>] = []
        static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
    }

    /// The foot's padding under the overlay (which keeps its own 12 under the message), and the clearance over the controls.
    static let foot: CGFloat = 8, clear: CGFloat = 8

    /// The padding under the message overlay in a riding screen `height` tall: the foot, or enough that the message's foot
    /// is `clear` above the highest stopped control's top.
    static func lift(tops: [CGFloat], height: CGFloat) -> CGFloat {
        guard let top = tops.min(), top.isFinite else { return foot }
        return Swift.max(foot, height - top + clear - CGFloat(ShortRideUndoLayout.margin))
    }
}

private struct RidingMessageFrameKey: EnvironmentKey {
    static let defaultValue: ((CGRect) -> Void)? = nil
}

extension EnvironmentValues {
    /// Tests: riding mode's floating message in the window, as laid out.
    var ridingMessageFrame: ((CGRect) -> Void)? {
        get { self[RidingMessageFrameKey.self] }
        set { self[RidingMessageFrameKey.self] = newValue }
    }
}

/// The Ride page's Riding mode tile (RidesScreen's filled red tile beside Record ride): "Open riding mode". Its settings
/// page is the Ride page's Riding mode row (HubPages.RIDE_RIDING), under Recording settings.
struct RidingModeTile: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var host: RidingHost
    var body: some View {
        // RidesScreen.rideTile on the accent: the speed glyph and "Riding mode" (HubPages.RIDE_RIDING's title) in white.
        // A tap: Volt is in front.
        Button { host.open(app, active: true) } label: {
            RideTile(glyph: "speed", glyphColor: .white, fill: VoltPalette.accent) {
                Text(TextCatalog.string("hub_page_ride_riding")).font(VoltType.rideTileName.font).foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(VoltPressStyle(tint: VoltPress.primaryTint, shape: .rounded(18), scales: true))
        .accessibilityIdentifier("ride-open-riding")
        .accessibilityLabel(TextCatalog.string("hub_ride_open_riding"))
    }
}

/// Riding mode's way in and out (MainActivity.openRiding and closeRiding's transitionRebuild): a 220 ms crossfade in
/// place (Motion.CROSSFADE_MS) rather than iOS's full-screen cover sliding up and down.
enum RidingCrossfade {
    static let seconds = Double(MotionTiming.CROSSFADE_MS) / 1000

    /// A change of the cover's presence with no presentation animation (the crossfade is drawn instead).
    static func instantly(_ change: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, change)
    }
}

/// iOS's back swipe in riding mode (owner, Dec 9: Android's system back leaves riding mode, so the edge swipe does too): a
/// drag from the leading edge's strip that goes far enough, or is flung, toward the far side, mostly sideways.
enum RidingEdgeSwipe {
    /// The room the strip leaves before the frame's content.
    static let clear: CGFloat = 2
    /// The strip at the leading edge the swipe starts in, at this burn-in drift: inside the frame's own margin (16 pt
    /// upright, 20 sideways plus the safe area) less the drift either way, so no control lies under it at any point of the
    /// drift (#1046 r1 F05: at -4 pt the Lock bar starts 12 pt from the edge). 14 pt with no drift, 10 at the most.
    static func width(drift: CGFloat) -> CGFloat {
        max(0, RidingMetrics.margin - abs(drift) - clear)
    }
    /// Whether a touch that lands `x` from the leading edge starts in the strip.
    static func starts(at x: CGFloat, drift: CGFloat) -> Bool { x < width(drift: drift) }
    /// How far it must go, or be flung (predicted), toward the trailing side.
    static let distance: CGFloat = 80, fling: CGFloat = 160

    static func leaves(translation: CGSize, predicted: CGSize, rightToLeft: Bool) -> Bool {
        let along: CGFloat = rightToLeft ? -translation.width : translation.width
        let flung: CGFloat = rightToLeft ? -predicted.width : predicted.width
        // Mostly sideways: a slide down the edge isn't a back swipe.
        guard abs(translation.width) > abs(translation.height) else { return false }
        return along >= distance || flung >= fling
    }
}
