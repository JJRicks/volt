// Look A, "Volt": close to the Android app's Home (its tiles, colours, Saira type and spacing; references in the
// 2.0.7 dashboard validation renders). Readings dim while the scooter isn't live, as Android's do.

import QuartzCore
import SwiftUI
import VoltKit

struct VoltDashboard: View {
    let state: DashboardState
    let retry: () -> Void
    let exitSimulation: () -> Void
    /// Lock (true) or unlock (false), through ScooterConnection.lock.
    var lock: (Bool) -> Void = { _ in }
    var switchChargeTime: () -> Void = {}
    /// The lock card's Cancel while connecting (Android's busy connection action).
    var cancel: (() -> Void)? = nil
    /// Closes the held note (a refused key's), which stays through the automatic reconnect until then.
    var dismissNote: () -> Void = {}
    /// Home's header (CleanHomeScreen): the name switches scooter (My scooters), the gear opens Settings.
    var openScooters: (() -> Void)? = nil
    var openSettings: (() -> Void)? = nil
    /// Clean Home's search button (CleanHomeScreen's, before Settings): opens Search with its field focused. Widgets Home's
    /// header has none: its dock's All sheet lists Search first (WidgetsDock).
    var openSearch: (() -> Void)? = nil
    /// Clean Home's four quick actions (CleanHomeQuick), built over the connection.
    var quickActions: AnyView? = nil
    /// The connection the status line's details describe (MainActivity.showConnectionDetails), and Allow Bluetooth.
    var connection: ScooterConnection? = nil
    var allowBluetooth: () -> Void = {}
    /// Widgets Home (Settings › Home style): the scooter's dashboard in place of Clean's top area, lock bar, quick actions
    /// and subjects, with the header's Ride button and the subjects' dock (Views/Widgets). Nil is Clean Home.
    var widgets: WidgetsEditor? = nil
    var widgetActions = WidgetActions()
    var openRide: (() -> Void)? = nil
    /// Settings › Home style (the Layout sheet's first row).
    var openHomeStyle: () -> Void = {}
    /// Home's Find it nearby card (DashboardScreen.newFindCard): its words and the button's action, while Home offers it
    /// (AppModel.homeFindOffered); nil hides it.
    var findNearby: (text: String, find: () -> Void)? = nil
    /// Widgets Home is being edited: the status line, the gear and RIDE step aside for Undo, Redo and Done.
    private var editing: Bool { widgets?.editing ?? false }
    @State private var showingDetails = false
    /// The header's rename pencil opened the scooter's name (MainActivity.renameScooter).
    @State private var renaming = false
    /// The header's width, for its stacking while editing (WidgetsHeaderLayout).
    @State private var headerWidth: CGFloat = 0
    /// The name row's width (the name and, while editing, its rename pencil), in the header's one row and stacked: the
    /// name's lines are laid out in it. One each, as both rows are on screen while one gives way to the other (Edit, Done),
    /// and the outgoing one's width (beside Undo, Redo and Done) mustn't become the incoming one's room.
    @State private var nameRowWidth: CGFloat = 0
    @State private var stackedNameRowWidth: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @EnvironmentObject private var model: AppModel
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var recordingMomentOn = true
    @AppStorage(PrefsRegistry.App.homeMomentCharging.name) private var chargingMomentOn = true
    @AppStorage(PrefsRegistry.App.homeMomentRide.name) private var rideMomentOn = true
    @AppStorage(PrefsRegistry.App.homeJustBackDismissed.name) private var dismissedRide = ""
    /// Which moment shows over refreshes, with the recording moment's hold until Just back finds its ride.
    @StateObject private var moments = HomeMomentKeeper()
    /// Widgets Home's charging takeover (WidgetsTakeoverKeeper) and the charging view's measured height while it opens.
    @StateObject private var takeover = WidgetsTakeoverKeeper()
    @State private var takeoverHeight: CGFloat = 0
    /// Counts crossfade ends: each redraws the top area once the fade is over.
    @State private var fadeEnded = 0
    /// The whole window (system bars included, as Android's Configuration gives it): TopArea's height follows it.
    @State private var window: CGSize = .zero
    /// The charging view's own height (its stand-in's while hidden): the area never cuts it.
    @State private var chargingHeight: CGFloat = 0
    /// The battery card's content width (ParkedCardFit, TopArea.parkedPhotoDp).
    @State private var cardWidth: CGFloat = 0
    /// The battery card's top row (the label, percentage and range line) and its readings, with the growth they were
    /// measured at: the photo grows into what they leave, and the gaps share the rest (OverviewCard.spread).
    @State private var rowHeight: CGFloat = 0
    @State private var readingsHeight: CGFloat = 0
    @State private var measuredGrowth: Float = 0
    /// The fit the grown sizes didn't fit (a line would give way): it stays at the 344 dp sizes until something changes.
    @State private var grownCostsLines: FitKey? = nil
    @State private var showingCarry = false
    /// Plug in's places (PlugIn.space): the charging view's, and the battery card's photo box and percentage digits.
    @State private var heroPlaces: PlugIn.Hero? = nil
    @State private var parkedPhotoBox: CGRect = .zero
    @State private var parkedDigits: CGRect = .zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Widgets Home's dock and the All sheet it grows into (WidgetsDockSheet).
    @StateObject private var dockSheet = WidgetsDockSheet()
    @Environment(\.scenePhase) private var scenePhase

    static let lockBarID = "lock-bar"
    /// CleanHomeScreen.MAX_WIDTH_DP.
    static let cleanMaxWidth: CGFloat = 560
    private var columns: Int { typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : 3 }

    /// The page's sides: 24 on a wide window (the iPhone Duo open), 18 on a phone (MainActivity: the page scroll's
    /// expanded ? 24 : 18; parity A23).
    static func pageSide(windowWidth: CGFloat, textScale: CGFloat) -> CGFloat {
        WidgetsDockRule.wide(windowWidth: windowWidth, textScale: textScale) ? 24 : VoltMetrics.pageSide
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                if let widgets, let connection {
                    // Widgets Home keeps its own header (status line, name, RIDE, Settings: DashboardScreen's toolbar).
                    widgetsHeader
                    // Add widget and Layout under the header while editing (DashboardScreen's tools row).
                    if widgets.editing {
                        WidgetsEditTools(editor: widgets, openHomeStyle: openHomeStyle)
                            .transition(WidgetsEditMotion.handleTransition(delayMs: 0, reduce: reduceMotion))
                    }
                    if let note = state.homeNote { noteTile(note.text, dismissable: note.dismissable) }
                    // Not while editing (DashboardScreen.refresh: find = !editing && ...).
                    if let findNearby, !editing { FindNearbyCard(text: findNearby.text, find: findNearby.find) }
                    // Widgets' charging view sits above the grid while charging (DashboardScreen's ChargingHero.refresh),
                    // opening and closing as its takeover (widgetsHero).
                    widgetsHero
                    WidgetsGrid(editor: widgets, state: state, connection: connection, actions: widgetActions)
                        .padding(.top, 12 - VoltMetrics.cardGap)
                } else {
                    CleanHomeHeader(state: state, connection: connection, connect: retry, allowBluetooth: allowBluetooth,
                                    openScooters: openScooters, openSettings: openSettings, openSearch: openSearch)
                    // Clean Home has no status card (CleanHomeScreen): connecting shows on the status line with its spinner,
                    // and Bluetooth off or a stopped connection's reason in the connection's details, which the line opens.
                    if let note = state.homeNote { noteTile(note.text, dismissable: note.dismissable) }
                    // Find it nearby, under the header (CleanHomeScreen: the card above the top area).
                    if let findNearby { FindNearbyCard(text: findNearby.text, find: findNearby.find) }
                    // The top area sits right under the header (CleanHeaderFit.BOTTOM_DP is its only gap).
                    topArea.padding(.top, state.homeNote == nil && findNearby == nil ? -VoltMetrics.cardGap : 0)
                    LockBarView(bar: state.lockBar, connect: state.canConnect ? retry : nil, connectTitle: state.connectTitle, toggle: lock,
                                cancel: state.busy && !state.isSimulated ? cancel : nil,
                                connectingTo: state.busy ? state.title : nil, compact: true)
                        .id(VoltDashboard.lockBarID)
                        .padding(.top, 12 - VoltMetrics.cardGap)
                    if let quickActions { quickActions.padding(.top, 12 - VoltMetrics.cardGap) }
                    CleanSubjectsList().padding(.top, 16 - VoltMetrics.cardGap).id("home-subjects")
                }
            }
            // Clean Home keeps to one 560 pt column inside the page's side padding, centred (CleanHomeScreen's MaxWidth: a
            // wide window where the two-pane Home doesn't fit; the iPhone has no two-pane Home yet). Widgets Home keeps the
            // window, as Android's. The scroll view and its background keep the window either way; on a phone (narrower
            // than 560) nothing moves.
            .frame(maxWidth: widgets == nil ? VoltDashboard.cleanMaxWidth : .infinity)
            .padding(.horizontal, VoltDashboard.pageSide(windowWidth: window.width, textScale: WidgetsGrid.textScale(typeSize)))
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
            #if DEBUG
            .onAppear {
                // Renders of the lock bar (and of the Bluetooth states' lock card with -voltScrollLock YES): bring it on screen
                // once the readings (and the charging view above it) are in.
                // Renders of Home's subjects (a check due: Service's dot) bring the list's foot on screen.
                if RenderSetup.current?.screen == "home-odometer-carry-sheet" || RenderSetup.current?.screen == "home-odometer-carry-undo" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { showingCarry = true }
                }
                if let screen = RenderSetup.current?.screen, screen.hasPrefix("widgets-all@") || screen == "widgets-capacity-details" {
                    let type = screen.hasPrefix("widgets-all@") ? String(screen.dropFirst("widgets-all@".count)) : "capacity"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { proxy.scrollTo("widget-type-" + type, anchor: UnitPoint(x: 0.5, y: 0.08)) }
                }
                if RenderSetup.current?.screen == "widgets-named-edit-rename" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { renaming = true }
                }
                if RenderSetup.current?.screen == "home-due" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { proxy.scrollTo("home-subjects", anchor: .bottom) }
                }
                if let screen = RenderSetup.current?.screen,
                   screen.hasPrefix("lock-") || (screen.hasPrefix("bluetooth-") && UserDefaults.standard.bool(forKey: "voltScrollLock")) {
                    for delay in [1.5, 3.0, 5.0, 7.5, 8.6] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo(VoltDashboard.lockBarID, anchor: .center) }
                    }
                }
            }
            #endif
        }
        // Home shows no scroll bar, in either style (owner, 17 Nov: HubPages.pageScrollBar; parity A15).
        .scrollIndicators(.hidden)
        #if DEBUG
        // Renders only (-voltScroll charging | charging-tiles): scroll the charging view into sight at large text.
        .onChange(of: state.charging != nil, initial: true) { _, charging in
            guard charging, let anchor = UserDefaults.standard.string(forKey: "voltScroll"), !anchor.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(anchor, anchor: .top) }
        }
        #endif
        }
        // HubDock's hidden supplier: the dock goes while the dashboard is being edited (dashboard::editing).
        // It goes and comes at once (HubDock.applyHidden before the frame), never with the edit transition's glide.
        .safeAreaInset(edge: .bottom, spacing: 0) { if let widgets, !widgets.editing { WidgetsDock(sheet: dockSheet).transition(.identity) } }
        // Restore default widgets' notice, at the foot of the page (DashboardScreen.showNotice).
        .overlay(alignment: .bottom) {
            if let widgets { WidgetsNoticeLayer(editor: widgets) }
        }
        // The dock's All sheet, drawn over Home edge to edge while it shows (DragSheet over the window).
        .overlay { if widgets != nil { WidgetsDockSheetLayer(sheet: dockSheet) } }
        // The dock's wide rule reads the window, not its own width (HubDock: expanded = Ui.wideLayout()).
        .environment(\.widgetsWindowWidth, window.width)
        // The window's size, system bars included (Android 15's Configuration.screenWidthDp/screenHeightDp): TopArea.
        .onGeometryChange(for: CGSize.self) { p in
            CGSize(width: p.size.width + p.safeAreaInsets.leading + p.safeAreaInsets.trailing,
                   height: p.size.height + p.safeAreaInsets.top + p.safeAreaInsets.bottom)
        } action: { window = $0 }
        .background(VoltPalette.background.ignoresSafeArea())
        // Clean Home has no bar: its own header (status line, name, Settings) is the top of the page.
        .toolbar(.hidden, for: .navigationBar)
    }

    /// Clean Home's top area (CleanHomeScreen's top): the battery card, or the charging view while charging, in one
    /// height for both (the taller of the two, the charging view sized by a stand-in while hidden), so the Lock bar and
    /// everything under it never move when charging starts or ends.
    private var topArea: some View {
        // Observes the ride controller itself, so a recovered recording reaches the top area as it starts.
        RidesObserver(rides: model.rides) { _ in
            // Looks again on the clock too: Just back's hour ends, and the hand-off hold's few seconds.
            // Every second while held, and from the stop itself (the hold begins inside this draw, after the interval
            // is chosen), so the hold ends on time.
            TimelineView(.periodic(from: .now, by: moments.held || model.rides.stopRecent ? 1 : 30)) { context in
                topArea(now: Int64(context.date.timeIntervalSince1970 * 1000))
            }
        }
        .id("charging") // renders: -voltScroll charging
    }

    private func topArea(now: Int64) -> some View {
        // HomeMoment.choose: charging first (while its switch is on), then the ride being recorded, then Just back, else
        // the battery card; the recording held a moment after it stops (HomeMomentKeeper).
        let chosen = moments.next(chargingOn: chargingMomentOn, charging: state.charging != nil, recordingOn: recordingMomentOn,
                                  rideOn: rideMomentOn, rides: model.rides, dismissed: dismissedRide, now: now)
        let moment = chosen.moment
        if moment == .charging, let shown = state.charging { moments.lastCharging = shown }
        // A change crossfades (CleanHomeScreen.show): never on Home's first show or with Reduce Motion on. Parked to
        // charging and back plays Plug in instead (ChargeTransition), for the same scooter only.
        // Read here, so each change's end (fadeEnded) draws the area again and its timeline pauses.
        _ = fadeEnded
        let scooter = (state.isSimulated ? "simulation:" : "") + (model.activeScooter?.id.uuidString ?? "")
        let fading = moments.show(moment, nowMs: frameClock(), motion: !reduceMotion, scooter: scooter,
                                  level: (state.charging ?? moments.lastCharging)?.level)
        let fit = parkedFit
        let area = areaHeight(fit)
        return TimelineView(.animation(paused: !fading)) { _ in
            topArea(chosen: chosen, fit: fit, area: area, at: frameClock())
        }
        // Each change, when it begins, asks for a draw just after its end (a crossfade's, or Plug in's with its bay light).
        .onChange(of: moments.busyUntilMs) { _, until in
            let left = Double(until - VoltDashboard.steadyMs()) / 1000 + 0.02
            guard left > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + left) { fadeEnded &+= 1 }
        }
        .frame(minHeight: area, alignment: .top)
    }

    /// The top area at one moment of a crossfade (or at rest): each moment at its opacity, the one leaving with its last
    /// content and out of VoiceOver's reach, and no touches while the change runs (Motion.ignoreTouchesWhileChanging).
    private func topArea(chosen: (moment: HomeMoment.Moment, ride: RideStore.Summary?), fit: ParkedCardLayout, area: CGFloat,
                         at nowMs: Int64) -> some View {
        let moment = chosen.moment
        let fade = moments.fade
        let leaving = fade.leavingNow(nowMs)
        // Plug in under way: both moments show, each part where the change has it (PlugIn.frame).
        let parts = moments.plug.parts(nowMs, level: (moment == .charging ? state.charging : moments.lastCharging)?.level)
        let plugging = parts != nil
        let charging: ChargingDisplay? = moment == .charging ? state.charging : leaving == .charging || plugging ? moments.lastCharging : nil
        let chargingShows = moment == .charging || leaving == .charging || plugging
        let photo = ParkedPhoto.image(for: model.homeDescriptor)
        let parked = PlugIn.Parked(photo: photo != nil && cardWidth > 0 && fit.side > 0 ? photo.flatMap { PlugIn.fitted($0.size, in: parkedPhotoBox) } : nil,
                                   digits: parkedDigits.height > 0 && state.r.batteryPercent != nil ? parkedDigits : nil)
        let plug = parts.map { PlugIn.frame($0, hero: heroPlaces, parked: parked) }
        return ZStack(alignment: .top) {
            batteryTile(fit, area: area, photoShown: plug?.parkedPhoto ?? true, number: plug?.parkedNumber ?? 1)
                .opacity(parts?.card ?? fade.opacity(.parked, nowMs: nowMs))
                .accessibilityHidden(moment != .parked)
            if moment == .recording || leaving == .recording {
                // Leaving after a kept stop, it keeps its last ride in its saved look (RecordingView keeps its last bind);
                // a ride too short to keep never shows "Ride saved", even for the fade (#776 r1 F03).
                HomeRecordingMoment(area: area, textScale: textScale,
                                    held: moments.held || (moment != .recording && model.rides.stopRecent),
                                    leaving: moment != .recording)
                    .opacity(fade.opacity(.recording, nowMs: nowMs))
                    .accessibilityHidden(moment != .recording)
            }
            if moment == .justBack || leaving == .justBack, let ride = chosen.ride {
                JustBackMoment(ride: ride, area: area, textScale: textScale)
                    .opacity(fade.opacity(.justBack, nowMs: nowMs))
                    .accessibilityHidden(moment != .justBack)
            }
            // The charging view's own height, measured on a hidden copy: the area takes at least that.
            // Without the keep-on lines: they show only where the area has room for them (ChargingHero.fitted).
            ChargingHero(display: charging ?? .layoutStandIn(), preferred: state.chargeTimePreferred, switchTime: {})
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chargingHeight = $0 }
                .hidden()
                .accessibilityHidden(true)
            ChargingHero(display: charging ?? .layoutStandIn(), preferred: state.chargeTimePreferred, switchTime: switchChargeTime,
                         area: area, photoKey: ModelRegistry.photo(model.homeDescriptor), photo: photo,
                         photoLabel: ParkedPhoto.label(for: model.homeDescriptor),
                         screen: window, animates: charging != nil && scenePhase == .active, interactive: charging != nil,
                         look: plug?.look ?? .rest, placed: { heroPlaces = $0 },
                         below: keepOnLines(charging))
                .frame(height: area, alignment: .top)
                .opacity(chargingShows && charging != nil ? (plugging ? 1 : fade.opacity(.charging, nowMs: nowMs)) : 0)
                .allowsHitTesting(moment == .charging && charging != nil)
                .accessibilityHidden(moment != .charging || charging == nil)
        }
        // The parked photo's copy on its way, over everything (ChargeTransition.Flight).
        .overlay(alignment: .topLeading) {
            if let rect = plug?.flight, let photo { PlugInFlight(image: photo, rect: rect, alpha: plug?.flightAlpha ?? 0) }
        }
        .coordinateSpace(.named(PlugIn.space))
        .allowsHitTesting(!fade.running(nowMs) && !moments.plug.moving(nowMs))
        .frame(minHeight: area, alignment: .top)
    }

    /// Widgets Home's charging view above the grid: it opens when charging is freshly reported and closes when it isn't
    /// (ChargeTransition's WidgetsParts), with Keep the scooter on's line and the estimate tip under its readings.
    private var widgetsHero: some View {
        let charging = state.charging
        if let charging { takeover.lastCharging = charging }
        _ = fadeEnded
        let scooter = (state.isSimulated ? "simulation:" : "") + (model.activeScooter?.id.uuidString ?? "")
        let changing = takeover.show(charging != nil, nowMs: frameClock(), motion: !reduceMotion, scooter: scooter,
                                     level: (charging ?? takeover.lastCharging)?.level)
        return TimelineView(.animation(paused: !changing)) { _ in widgetsHero(at: frameClock()) }
            .onChange(of: takeover.busyUntilMs) { _, until in
                let left = Double(until - VoltDashboard.steadyMs()) / 1000 + 0.02
                guard left > 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + left) { fadeEnded &+= 1 }
            }
    }

    @ViewBuilder
    private func widgetsHero(at nowMs: Int64) -> some View {
        let parts = takeover.run.widgetsParts(nowMs, level: (state.charging ?? takeover.lastCharging)?.level)
        let moving = takeover.run.moving(nowMs)
        if let shown = state.charging ?? (moving ? takeover.lastCharging : nil) {
            let whole = moving ? parts?.whole ?? 1 : 1
            ChargingHero(display: shown, preferred: state.chargeTimePreferred, switchTime: switchChargeTime,
                         photoKey: ModelRegistry.photo(model.homeDescriptor), photo: ParkedPhoto.image(for: model.homeDescriptor),
                         photoLabel: ParkedPhoto.label(for: model.homeDescriptor),
                         screen: window, animates: state.charging != nil && scenePhase == .active,
                         look: WidgetsTakeoverKeeper.look(parts), below: keepOnLines(shown), widgets: true)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { takeoverHeight = $0 }
                .opacity(whole)
                .offset(y: -16 * (1 - whole))
                .frame(height: moving ? takeoverHeight * (parts?.height ?? 1) : nil, alignment: .top)
                // Clipped only while it opens or closes, or while editing: at rest the wire picture's cable runs off the
                // screen's edge past the page margin (ChargePictureFit.atRest / unclipped; #828 r1).
                .modifier(TakeoverClip(on: moving || editing))
                // Opening or closing it takes no touches; closing, VoiceOver skips it (ChargeTransition.quiet).
                .allowsHitTesting(!moving)
                .accessibilityHidden(moving && !takeover.run.arriving)
        }
    }

    /// The moment changes' clock: ms on the steady clock (never the wall clock, which can be set back: #776 r2).
    static func steadyMs() -> Int64 { Int64((CACurrentMediaTime() * 1000).rounded(.down)) }

    /// The clock the top area's changes run on; renders hold a crossfade (-voltFadeAt 0.5) or Plug in (-voltPlugAt 0.5)
    /// at that share of its time.
    private func frameClock() -> Int64 {
        #if DEBUG
        if let held = UserDefaults.standard.string(forKey: "voltFadeAt").flatMap(Double.init), moments.fade.leaving != nil {
            return moments.fade.startMs + Int64(held * Double(MotionTiming.CROSSFADE_MS))
        }
        // -voltPlugLeaving YES holds a leaving only (the simulation connects parked, so it arrives first).
        if let held = UserDefaults.standard.string(forKey: "voltPlugAt").flatMap(Double.init), moments.plug.active,
           !moments.plug.arriving || !UserDefaults.standard.bool(forKey: "voltPlugLeaving") {
            return moments.plug.startMs + Int64(held * Double(moments.plug.durationMs))
        }
        if let held = UserDefaults.standard.string(forKey: "voltPlugAt").flatMap(Double.init), takeover.run.active,
           !takeover.run.arriving || !UserDefaults.standard.bool(forKey: "voltPlugLeaving") {
            return takeover.run.startMs + Int64(held * Double(takeover.run.durationMs))
        }
        #endif
        return VoltDashboard.steadyMs()
    }

    /// Keep the scooter on's line and suggestion under the charging view's tiles, while charging shows.
    private func keepOnLines(_ charging: ChargingDisplay?) -> ((Bool) -> AnyView)? {
        guard charging != nil else { return nil }
        let hub = model.keepOn, minutesLeft = connection?.minutesLeft
        return { shown in AnyView(KeepOnHomeLines(hub: hub, minutesLeft: minutesLeft, shown: shown)) }
    }

    /// Volt's own text size times the system's (Android's ui.textScale times fontScale), as the body style scales.
    private var textScale: Float {
        let scale: CGFloat = VoltPageColumn.systemScale(typeSize) * VoltTextScale.factor(for: .body)
        return Float(scale)
    }

    /// TopArea.heightDp for this window (CleanHomeScreen.topHeight; a phone, nothing shown over the area), 0 until the
    /// window is measured.
    private var areaTarget: Int {
        guard window.width > 0, window.height > 0 else { return 0 }
        return TopArea.heightDp(screenWidthDp: Int(window.width.rounded()), screenHeightDp: Int(window.height.rounded()),
                                wide: false, textScale: textScale)
    }

    /// What the battery card's fit depends on: a change of any of it fits the grown sizes again.
    private struct FitKey: Equatable {
        let area: Int, width: Int, scale: Float, line: String?, keys: [String], photo: Bool
    }

    private var fitKey: FitKey {
        FitKey(area: areaTarget, width: Int(cardWidth.rounded()), scale: textScale, line: state.rangeLine,
               keys: model.homeReadingKeys(), photo: ParkedPhoto.image(for: model.homeDescriptor) != nil)
    }

    /// OverviewCard.onMeasure's choice for Clean: the content grown with the card from the 344 dp phone, unless that would
    /// cost a line, the photo or the range line's end.
    private var parkedFit: ParkedCardLayout {
        let line = state.rangeLine
        return ParkedCardLayout.fit(areaDp: areaTarget, contentDp: Float(cardWidth), textScale: textScale,
                                    photoAllowed: ParkedPhoto.image(for: model.homeDescriptor) != nil, rangeWanted: line != nil,
                                    linesFitGrown: grownCostsLines != fitKey) { g in
            line.map { VoltDashboard.width(of: $0, VoltDashboard.grown(VoltType.rangeLine, by: ParkedCardFit.smallGrowth(g))) } ?? 0
        }
    }

    /// The card's lines (top row, bar and readings with the bar's room around it), as measured at `fit`'s growth.
    private func linesHeight(_ fit: ParkedCardLayout) -> Int {
        let readings = Int(readingsHeight.rounded(.up))
        let below = readings > 0 ? 2 * fit.around + Int(VoltMetrics.batteryBar) + readings : fit.around + Int(VoltMetrics.batteryBar)
        return Int(rowHeight.rounded(.up)) + below
    }

    /// The top area's height: TopArea's, or more where the charging view or the card's lines need it (the iPhone's
    /// largest text sizes are larger than Android's, and nothing here is cut to fit).
    private func areaHeight(_ fit: ParkedCardLayout) -> CGFloat {
        let parked = CGFloat(linesHeight(fit)) + 2 * VoltDashboard.parkedPaddingVertical
        return max(CGFloat(areaTarget), chargingHeight, parked)
    }

    /// The battery card's padding above and below its content (Tile.onMeasure: 12 dp; 14 at the sides).
    static let parkedPaddingVertical: CGFloat = 12

    /// A type role at `factor` times its size (the parked card's growth): rounded where Android's FittedValue.grow
    /// rounds (the percentage and the readings' values), as set where a TextView's size is set (the label, range line).
    static func grown(_ spec: VoltTypeSpec, by factor: Float, rounded: Bool = false) -> VoltTypeSpec {
        if factor <= 1 { return spec }
        let size: Float = Float(spec.size) * factor
        return VoltTypeSpec(spec.weight, rounded ? CGFloat(TopArea.round(size)) : CGFloat(size), spec.style)
    }

    /// Widgets Home's header (DashboardScreen's toolbar): the status line (a tap opens the connection's details), the
    /// name (My scooters), the RIDE pill and Settings.
    private var widgetsHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            // A tap opens the connection's details (Android's status line is a button); hidden while editing, as Android's.
            // Its tooltip: "Connection details" (DashboardScreen.statusLine; parity A19).
            TooltipButton(tooltip: TextCatalog.string("dashboard_connection_details"), action: { showingDetails = connection != nil }) {
                HomeStatusText(state: state).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .opacity(editing ? 0 : 1)
            .disabled(editing)
            .accessibilityHidden(editing)
            .sheet(isPresented: $showingDetails) {
                if let connection { ConnectionDetailsSheet(connection: connection, connect: retry, allowBluetooth: allowBluetooth) }
            }
            if headerStacked {
                // Editing on a narrow screen, the toolbar stacks (DashboardScreen's toolbar.onMeasure: under 520 dp times
                // the text size): the name and its pencil take the whole width, Undo, Redo and Done go under them at the end.
                nameRow(stacked: true)
                if let widgets {
                    WidgetsHeaderActions(editor: widgets, openRide: openRide, rideInline: true)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 6)
                }
            } else {
                headerRow
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
        .onGeometryChange(for: CGFloat.self) { (p: GeometryProxy) -> CGFloat in p.size.width } action: { (w: CGFloat) in headerWidth = w }
        .sheet(isPresented: $renaming) { WidgetTextSheet.rename(model) }
    }

    /// The header's one row: the name (with its pencil while editing), RIDE or the edit controls, and Settings.
    private var headerRow: some View {
        HStack(alignment: .center, spacing: 8) {
            nameRow(stacked: false)
            // Widgets Home's header has the Ride button (DashboardScreen's header ride pill), which steps down to its icon
            // alone on a tight header (RidingScreen.entry), as Android's: it never takes a line of its own.
            // Widgets Home's pencil, or Undo, Redo and Done while editing (DashboardScreen's header actions).
            if let widgets { WidgetsHeaderActions(editor: widgets, openRide: openRide, rideInline: true) }
            // No Settings or Search here: Android's Widgets header is the status line, the name, RIDE and the pencil
            // (DashboardScreen's toolbar); Search and Settings are the first rows of the dock's All sheet (HubDock.allSheet,
            // WidgetsAllPages here), so the name keeps its room.
        }
    }

    /// The name, and while editing with a saved scooter the rename pencil right after it (DashboardScreen's nameRow),
    /// never pushed off the edge: the name keeps what the pencil leaves (its setMaxWidth(width - 48 dp)).
    private func nameRow(stacked: Bool) -> some View {
        Group {
            if showsRename {
                HStack(spacing: 0) {
                    // First call on the row: its lines already fit the room, so the Spacer gets only what they leave.
                    headerName(fill: false).layoutPriority(1)
                    WidgetsRenamePencil { renaming = true }
                        .transition(WidgetsEditMotion.handleTransition(delayMs: 0, reduce: reduceMotion))
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                headerName(fill: true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { (p: GeometryProxy) -> CGFloat in p.size.width } action: { (w: CGFloat) in
            if stacked { stackedNameRowWidth = w } else { nameRowWidth = w }
        }
    }

    /// Editing on a narrow screen: the name row over Undo, Redo and Done (WidgetsHeaderLayout).
    private var headerStacked: Bool {
        WidgetsHeaderLayout.stacked(editing: editing, width: headerWidth, textScale: WidgetsGrid.textScale(typeSize))
    }

    /// The room for the name's lines: the shown row less the rename pencil's 48 pt target while it shows.
    private var nameRoom: CGFloat {
        let rowWidth: CGFloat = headerStacked ? stackedNameRowWidth : nameRowWidth
        guard rowWidth > 0 else { return 0 }
        return max(48, rowWidth - (showsRename ? 48 : 0))
    }

    /// DashboardScreen's renameControl: shown while editing with a scooter saved (profiles.active()). Not in the
    /// simulation, whose scooter isn't a saved one, as the options' Scooter name row (#813 r1 F02).
    private var showsRename: Bool {
        WidgetsRenamePencil.shown(editing: editing, saved: model.activeScooter != nil, simulating: connection?.isSimulated == true)
    }

    /// The header's name: a button to My scooters where there is one; `fill` takes the row's width (else the pencil
    /// follows it).
    @ViewBuilder private func headerName(fill: Bool) -> some View {
        if let openScooters {
            Button(action: openScooters) {
                name.frame(maxWidth: fill ? .infinity : nil, minHeight: VoltMetrics.buttonMinHeight, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityLabel(L.switchScooterDescription(state.title))
        } else {
            name.frame(maxWidth: fill ? .infinity : nil, alignment: .leading)
        }
    }

    /// DashboardScreen.nameLine: 23 pt bold, at most two lines broken where the system allows (never inside a word), the end cut with "…", never smaller.
    private var name: some View {
        HomeNameText(title: state.title, room: nameRoom)
    }

    private func noteTile(_ note: String, dismissable: Bool) -> some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                Text(note)
                    .font(VoltType.cardHeading.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                if dismissable {
                    Button(action: dismissNote) {
                        Text(L.dismiss)
                            .font(VoltType.button.font)
                            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal).padding(.vertical, VoltMetrics.buttonPaddingVertical)
                            .background(Capsule().fill(VoltPalette.raised))
                            .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                            .foregroundStyle(VoltPalette.text)
                    }
                    .buttonStyle(.voltPill)
                }
            }
        }
    }

    /// Clean's battery card (DashboardScreen.OverviewCard with `fill`): the label, percentage and range line stacked
    /// left of the photo, the 8 dp bar, then the readings, filling the top area: the content grown with the card
    /// (TopArea.parkedTextGrowth), the photo grown into the spare height up to its side, and what's left spread over
    /// four gaps (TopArea.parkedGaps), none of them a band.
    private func batteryTile(_ fit: ParkedCardLayout, area: CGFloat, photoShown: Bool = true, number: Double = 1) -> some View {
        let budget = Int(area.rounded(.down)) - 2 * Int(VoltDashboard.parkedPaddingVertical)
        let spread = fit.spread(budgetDp: budget, rowDp: Int(rowHeight.rounded(.up)), barDp: Int(VoltMetrics.batteryBar),
                                readingsDp: Int(readingsHeight.rounded(.up)))
        let gaps = spread.gaps.map { CGFloat($0) }
        let around = CGFloat(fit.around)
        let keys = model.homeReadingKeys()
        return VoltTile(padding: VoltMetrics.cardPadding, vertical: VoltDashboard.parkedPaddingVertical) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: CGFloat(ParkedCardFit.photoGapDp)) {
                    VStack(alignment: .leading, spacing: 0) {
                        batteryLabel(fit)
                        percentAndRange(fit, number: number)
                    }
                    // One description for the card's words, as Android's (overviewSpoken): the drawn range line is short,
                    // so the spoken slot names the range left.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.batterySpoken)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeight = $0; measuredGrowth = fit.growth }
                    parkedPhoto(fit, height: spread.photoHeight).opacity(photoShown ? 1 : 0)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cardWidth = $0 }
                .padding(.top, gaps[0])
                HomeBatteryBar(level: state.r.batteryPercent, live: state.r.batteryLive, charging: state.r.charging == true)
                    .padding(.top, around + gaps[1])
                // The two overview readings (Settings › Home style; Odometer and Drive mode unless changed).
                if !keys.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(keys, id: \.self) { readingCell($0, small: fit.small).frame(maxWidth: .infinity, alignment: .leading) }
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(keys, id: \.self) { readingCell($0, small: fit.small) }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { readingsHeight = $0 }
                    .padding(.top, around + gaps[2])
                }
                Spacer(minLength: gaps[3])
            }
            .frame(height: area - 2 * VoltDashboard.parkedPaddingVertical, alignment: .top)
        }
        // Lines measured at the grown sizes that don't fit the card: it fits at the 344 dp sizes instead (OverviewCard).
        .onChange(of: fit.growth > 1 && measuredGrowth == fit.growth && linesHeight(fit) > areaTarget - 24, initial: true) { _, over in
            if over { grownCostsLines = fitKey }
        }
        .onChange(of: keys.isEmpty, initial: true) { _, none in if none { readingsHeight = 0 } }
        #if DEBUG
        .onChange(of: "\(Int(area)) \(areaTarget) \(fit) \(spread.photoHeight) \(spread.gaps) \(rowHeight) \(readingsHeight) \(window)", initial: true) { _, line in
            // Renders: the card's measures, for the size table against Android's (home-card-STATE.md).
            if RenderSetup.current != nil { NSLog("volt-homecard %@", line) }
        }
        #endif
    }

    /// The percentage and the range line, left of the photo (the battery card's top row), at the card's growth: the
    /// percentage 58 sp times it (FittedValue.grow), the range line 15 sp times half of it (TopArea.parkedSmallGrowth).
    @ViewBuilder private func percentAndRange(_ fit: ParkedCardLayout, number: Double = 1) -> some View {
        let hero = VoltDashboard.grown(VoltType.heroPercent, by: fit.growth, rounded: true)
        let sign = VoltTypeSpec(VoltType.heroPercentSign.weight, (hero.size * 0.42).rounded(), VoltType.heroPercentSign.style)
        let range = VoltDashboard.grown(VoltType.rangeLine, by: fit.small)
        // The language's percent template says where the smaller sign sits: "74%", "%74" in Turkish (#1036 r1 F03).
        let parts = state.r.batteryPercent.map(BatteryCellLook.percentParts)
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            if let before = parts?.before, !before.isEmpty { Text(before).font(sign.font) }
            Text(state.batteryText)
                .font(hero.font)
                .monospacedDigit()
                // Plug in's number travels from here (PlugIn.Parked.digits).
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PlugIn.space)) } action: { parkedDigits = $0 }
                // Saira's line box is tall: pull the hero's empty space in a little.
                .padding(.vertical, -6 * hero.size / VoltType.heroPercent.size)
            if let unit = parts?.unit, !unit.isEmpty {
                Text(unit).font(sign.font)
            }
        }
        // While Plug in's number travels, the card's own is hidden.
        .opacity(number)
        .foregroundStyle(state.r.batteryLive ? VoltPalette.text : VoltPalette.muted)
        .minimumScaleFactor(0.6)
        .lineLimit(1)
        if let line = state.rangeLine {
            // The range estimate ages by its own rule too: a stale one is fainter and read as last known.
            Text(line)
                .font(range.font)
                .foregroundStyle(state.r.range.live || state.r.charging == true ? VoltPalette.muted : VoltPalette.stale(drawing: VoltType.rangeLine, at: typeSize))
        }
    }

    /// The model's photo right of the words (TopArea.parkedPhotoDp: 144 pt on the 344 dp phone, growing with the card,
    /// while the words keep their room), `height` tall (TopArea.parkedPhotoHeight); nothing for a model without one, or
    /// where there's no room.
    @ViewBuilder private func parkedPhoto(_ fit: ParkedCardLayout, height: Int) -> some View {
        if let image = ParkedPhoto.image(for: model.homeDescriptor), cardWidth > 0, fit.side > 0 {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: CGFloat(fit.side), height: CGFloat(max(height, Int(rowHeight.rounded(.up)))))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PlugIn.space)) } action: { parkedPhotoBox = $0 }
                .accessibilityHidden(true)
        }
    }

    /// VoiceOver's words for a carried odometer: both units when both are drawn (ValueText.joined), with the
    /// carry-over's spoken cue until it's been opened.
    static func carriedOdometerSpoken(_ value: ValueText, cue: Bool) -> String {
        let reading = L.odometer + ", " + value.joined
        return cue ? TextCatalog.string("dashboard_odometer_carry_spoken", reading) : reading
    }

    /// A line's width (pt) at a type spec's current size.
    static func width(of text: String, _ spec: VoltTypeSpec) -> Float {
        let size: CGFloat = UIFontMetrics(forTextStyle: .body).scaledValue(for: spec.size * VoltTextScale.factor(for: spec.style))
        let font = UIFont(name: spec.weight.rawValue, size: size) ?? .systemFont(ofSize: size)
        return Float(ceil((text as NSString).size(withAttributes: [.font: font]).width))
    }

    /// One overview reading: Odometer and Drive mode as before; any other as Data's readings show it (MoreReadingsView).
    /// A battery-card reading; the odometer, while anything is carried over from before a reset, opens the
    /// explanation on a tap and, until opened once, has the orange cue (DashboardScreen.markOdometer).
    @ViewBuilder private func readingCell(_ key: String, small: Float) -> some View {
        let pair = reading(key).grown(small)
        if key == HomeReadings.odometer, let record = model.odometerRecord, record.carriedKm > 0 {
            let moving = state.r.speed.live && (state.r.speed.raw ?? 0) > 0
            let style = OdometerAttention.style(unacknowledged: record.unacknowledged, opens: true, motion: !reduceMotion, riding: false, moving: moving)
            Button { showingCarry = true } label: {
                Pair(label: pair.label, value: pair.value, accent: pair.accent, short: pair.short, icon: pair.icon, cue: style, small: pair.small)
                    .frame(minHeight: 48, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.voltRow)
            .accessibilityLabel(Text(VoltDashboard.carriedOdometerSpoken(pair.value, cue: style != .NONE)))
            .sheet(isPresented: $showingCarry) { OdometerCarrySheet() }
        } else {
            pair
        }
    }

    private func reading(_ key: String) -> Pair {
        let icon = HomeReadingGlyph.key(key)
        if key == HomeReadings.odometer {
            return Pair(label: L.odometer, value: ValueText(state.r.odometer), short: ScooterReadingLabels.compact(key, fallback: L.odometer), icon: icon)
        }
        if key == HomeReadings.driveMode {
            return Pair(label: L.driveMode, value: modeValue, accent: true, short: ScooterReadingLabels.compact(key, fallback: L.driveMode), icon: icon)
        }
        let readings = connection?.readings
        let metric = readings?.groups.lazy.flatMap(\.metrics).first { $0.key == key }
        guard let metric, let readings else {
            let name = HomeStylePage.name(key)
            return Pair(label: name, value: ValueText(text: L.noReading, live: false), short: ScooterReadingLabels.compact(key, fallback: name), icon: icon)
        }
        let text = VoltDashboard.readingValue(metric, signed: readings.currentSigned)
        let names = VoltDashboard.cardNames(key)
        return Pair(label: names.normal, value: ValueText(text: text, live: readings.liveKeys.contains(key)),
                    short: names.compact, icon: icon, spoken: names.full)
    }

    /// A reading's names on Home's cards (DashboardScreen.readingCaption): the full name it is spoken by (cardLabel), the
    /// name shown where it fits (ScooterReadingLabels.label), then the compact one. Android's Home never adds a direction
    /// to them, signed or not (#795 r1: Data keeps its own label with "direction unknown").
    static func cardNames(_ key: String) -> (full: String, normal: String, compact: String) {
        let full = cardLabel(key)
        let normal = ScooterReadingLabels.label(key, fallback: full)
        return (full, normal, ScooterReadingLabels.compact(key, fallback: normal))
    }

    /// DashboardScreen.cardLabel: the full name, the short one for a signed reading (its English name's " (signed)"
    /// marker left out) and for Drive mode.
    static func cardLabel(_ key: String) -> String {
        if key == "remaining_range_km" { return TextCatalog.string("dashboard_estimated_range") }
        if key == HomeReadings.driveMode { return L.driveMode }
        guard let m = Telemetry().metrics.first(where: { $0.key == key }) else { return key }
        let signed = " (signed)"
        return m.label.hasSuffix(signed) ? ScooterReadingLabels.label(key, fallback: m.label.replacingOccurrences(of: signed, with: ""))
            : ScooterReadingLabels.full(key, fallback: m.label)
    }

    /// A reading's value as Data's readings show it (MoreReadingsView's ReadingsSection.value): a direction-less current or
    /// power shows its magnitude; units from the unit settings. The stored text as Home shows it, not Live Stats'
    /// wording (Android's DashboardScreen.format has no Telemetry.displayValue).
    static func readingValue(_ m: Metric, signed: Bool) -> String {
        ReadingText.liveStats(key: m.key, value: ReadingsSection.value(m, signed: signed),
                              number: ReadingsSection.number(m, signed: signed), units: UnitPreferences.units(),
                              temperature: UnitPreferences.temperature(), worded: false) ?? L.noReading
    }

    private var modeValue: ValueText { ValueText(text: state.r.driveMode ?? L.noReading, live: state.r.driveModeLive) }

    private func batteryLabel(_ fit: ParkedCardLayout) -> some View {
        Text(L.battery)
            .font(VoltDashboard.grown(VoltType.cardCaption, by: fit.small).font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize()
    }


}

/// Redraws its content whenever the ride controller changes (a recording started, stopped or recovered).
private struct RidesObserver<Content: View>: View {
    @ObservedObject var rides: RideController
    @ViewBuilder let content: (Bool) -> Content
    var body: some View { content(rides.recording) }
}

struct VoltTile<Content: View>: View {
    var padding: CGFloat = VoltMetrics.cardPadding
    /// Above and below, where it differs from the sides (the battery card's 12 dp).
    var vertical: CGFloat? = nil
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, padding)
            .padding(.vertical, vertical ?? padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
    }
}

private struct Pair: View {
    let label: String
    let value: ValueText
    var accent = false
    /// The name's shorter rung and icon (DashboardCaption with fitOneLine): the name keeps to one line, taking the
    /// shorter name and then the icon alone where it doesn't fit; VoiceOver reads the full name.
    var short: String? = nil
    var icon: String? = nil
    /// The name VoiceOver reads (DashboardScreen.cardLabel), where it isn't the one shown.
    var spoken: String? = nil
    /// The odometer carry-over's cue (OdometerSonar): just past the number's end, level with the top of its digits.
    var cue: OdometerAttention.Style = .NONE
    /// Clean's battery card grows its readings half as much as its percentage (TopArea.parkedSmallGrowth): the name
    /// 12.5 sp and the value's largest size 20 sp times this.
    var small: Float = 1
    @ScaledMetric(relativeTo: .title3) private var capHeight: CGFloat = 15

    /// The same reading at the card's growth.
    func grown(_ factor: Float) -> Pair {
        var pair = self
        pair.small = factor
        return pair
    }

    var body: some View {
        let valueSpec = VoltDashboard.grown(VoltType.readingValue, by: small, rounded: true)
        VStack(alignment: .leading, spacing: 0) {
            name
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.number).font(valueSpec.font).monospacedDigit()
                if !value.unit.isEmpty { Text(value.unit).font(VoltType.unit(of: valueSpec).font) }
                if cue != .NONE {
                    // Just past the number's end, its top level with the digits' top (cap height above the baseline).
                    OdometerCarryDot(ringing: cue == .SONAR)
                        .alignmentGuide(.firstTextBaseline) { $0[.top] + capHeight * valueSpec.size / VoltType.readingValue.size }
                        .padding(.leading, 1)
                }
            }
            .foregroundStyle(!value.live ? VoltPalette.muted
                             : accent && value.number != L.noReading ? VoltPalette.accentText : VoltPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)

            // Both units: the metric reading on its own line under the imperial one, its unit small too.
            if let second = value.secondary {
                SecondaryReading(value: second, size: VoltType.secondaryReading.size, unitSize: VoltType.unit(of: VoltType.secondaryReading).size)
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((spoken ?? label) + ", " + value.joined)
        .accessibilityValue(value.accessibilityValue ?? "")
    }

    /// One line: the name, its shorter rung, then its icon (Android's 18 dp glyph in the muted colour).
    private var name: some View {
        let font = VoltDashboard.grown(VoltType.readingLabel, by: small).font
        return ViewThatFits(in: .horizontal) {
            Text(label).font(font).lineLimit(1).fixedSize()
            if let short, short != label { Text(short).font(font).lineLimit(1).fixedSize() }
            if let icon { HomeReadingGlyph.view(icon) } else { Text(short ?? label).font(font).lineLimit(1).truncationMode(.tail) }
        }
        .foregroundStyle(VoltPalette.muted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A reading's icon on Home's card and in the reading picker (DashboardScreen.readingGlyph over Ui.featureIcon): Android's
/// line icon where VoltLineIcon draws it, else the nearest SF Symbol.
enum HomeReadingGlyph {
    static func key(_ reading: String) -> String {
        if reading == "remaining_range_km" { return "route" }
        if reading == "power_w" { return "bolt" }
        if reading == "battery_health_percent" { return "heart" }
        if reading == "temperature_c" { return "temperature" }
        if reading == "odometer_km" || reading == "trip_km" { return "route" }
        return featureIcon(reading)
    }

    /// Ui.featureIcon.
    static func featureIcon(_ k: String) -> String {
        if k.contains("speed") || k == "cruise_control" || k == "driving_mode" { return "speed" }
        if k.contains("charge") || k.contains("battery") || k == "low_power" || k == "long_range_mode" { return "battery" }
        if k == "energy_recovery" { return "recovery" }
        if k == "headlight" || k == "auto_sensor" || k.hasPrefix("line_") { return "lights" }
        if k.hasPrefix("star_") { return "star" }
        if k.contains("lock") || k == "pin" || k == "proximity_key" { return "lock" }
        if k.contains("sound") || k == "prompt_tone" { return "sound" }
        if k == "traction_control" { return "shield" }
        if k.contains("assist") || k.contains("hill") { return "hill" }
        if k.contains("unit") || k.contains("distance") || k.contains("odometer") { return "ruler" }
        if k.contains("temperature") { return "temperature" }
        if k.contains("power") || k.contains("voltage") || k.contains("current") { return "energy" }
        if k.contains("range") { return "route" }
        return "tune"
    }

    /// Stand-ins for Android icons VoltLineIcon doesn't draw yet.
    static let fallback: [String: String] = ["heart": "heart", "temperature": "thermometer.medium", "recovery": "arrow.triangle.2.circlepath",
                                             "lights": "lightbulb", "star": "star", "sound": "speaker.wave.2", "hill": "mountain.2",
                                             "ruler": "ruler", "tune": "slider.horizontal.3"]

    static func view(_ icon: String, size: CGFloat = 18) -> some View {
        VoltLineIcon(key: icon, size: size, fallback: fallback[icon])
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// With both units, the metric reading under the imperial one: its number, and its unit drawn small.
private struct SecondaryReading: View {
    let value: ShownValue
    let size: CGFloat
    let unitSize: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            // Through VoltTypeSpec, so Volt's own text size reaches the second line as it does the first.
            Text(value.number).font(VoltTypeSpec(.bold, size, .title3).font).monospacedDigit()
            if !value.unit.isEmpty { Text(value.unit).font(VoltTypeSpec(.semibold, unitSize, .caption).font) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

private struct SmallTile: View {
    @ScaledMetric(relativeTo: .subheadline) private var iconHeight: CGFloat = VoltMetrics.tileIcon
    let symbol: String
    let label: String
    let value: ValueText
    /// A small line under the value (current and power: "direction unknown").
    var note: String? = nil
    /// A word (Charging), not a number with a unit.
    var isText = false

    var body: some View {
        // DashboardScreen.ReadingTiles (:5486-5540): an 18 dp icon, the name 6 dp under it, the value 2 dp under that.
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol)
                .voltSymbol(VoltMetrics.tileIcon, relativeTo: .subheadline)
                .foregroundStyle(VoltPalette.accentText)
                .frame(height: iconHeight, alignment: .leading)
                .padding(.bottom, VoltMetrics.tileIconGap - 2)
                .accessibilityHidden(true)
            Text(label)
                .font(VoltType.readingLabel.font)
                .foregroundStyle(VoltPalette.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if isText {
                Text(value.number)
                    .font(VoltType.tileWord.font)
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value.number).font(VoltType.tileValue.font).monospacedDigit()
                    Text(value.unit).font(VoltType.unit(of: VoltType.tileValue).font)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                // Both units: imperial, then metric on a second line, each with its unit small (never cut to one line).
                if let second = value.secondary {
                    SecondaryReading(value: second, size: VoltType.secondaryTileReading.size,
                                     unitSize: VoltType.unit(of: VoltType.secondaryTileReading).size)
                        .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                }
            }
            if let note {
                Text(note)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, VoltMetrics.tilePaddingHorizontal)
        .padding(.vertical, VoltMetrics.tilePaddingVertical)
        .frame(maxWidth: .infinity, minHeight: 0, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.tileRadius, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .combine)
        .accessibilityValue(value.accessibilityValue ?? "")
    }
}

/// The battery card's 8 dp bar (OverviewCard's Bar): the raised track, filled to the level (never narrower than it is
/// tall) in the accent; orange under 15% unless charging, as the battery cell; dim while the level is last known.
struct HomeBatteryBar: View {
    let level: Int?
    let live: Bool
    let charging: Bool

    enum Fill: Equatable { case none, dim, orange, accent }

    /// Bar.onDraw's colour: nothing for no level (or 0), then dim, orange or the accent.
    static func fill(level: Int?, live: Bool, charging: Bool) -> Fill {
        guard let level, level > 0 else { return .none }
        if !live { return .dim }
        return level < 15 && !charging ? .orange : .accent
    }

    private var color: Color {
        switch HomeBatteryBar.fill(level: level, live: live, charging: charging) {
        case .none, .accent: return VoltPalette.accent
        case .dim: return RidingColors.dim
        case .orange: return RidingColors.orange
        }
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.raised)
                if HomeBatteryBar.fill(level: level, live: live, charging: charging) != .none, let level {
                    Capsule().fill(color)
                        .frame(width: max(g.size.height, g.size.width * CGFloat(min(100, level)) / 100))
                }
            }
        }
        .frame(height: VoltMetrics.batteryBar)
        .accessibilityHidden(true)
    }
}

/// Home's Find it nearby card (DashboardScreen.newFindCard): the orange Bluetooth icon beside "<name> isn't answering…",
/// then the full-width Find it nearby button with its search icon, on the surface with an outline (18 corners, 16 by 14
/// padding). It comes and goes with a fade (Motion.reveal) while what sits below glides.
struct FindNearbyCard: View {
    let text: String
    let find: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VoltLineIcon(key: "bluetooth", size: 18)
                    .foregroundStyle(RidingColors.orange)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text(text)
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: find) {
                HStack(spacing: 8) {
                    VoltLineIcon(key: "search", size: 16).accessibilityHidden(true)
                    Text(L.findNearbyButton)
                }
            }
            .buttonStyle(VoltSecondaryButtonStyle())
            .accessibilityIdentifier(FindNearbyCard.buttonID)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(FindNearbyCard.cardID)
        .transition(.opacity)
    }

    /// DashboardScreen.FIND_CARD and FIND_BUTTON.
    static let cardID = "home_find_nearby", buttonID = "home_find_nearby_button"
}

/// Widgets' takeover clip: to its frame while `on` (opening or closing, editing), unbounded otherwise, so at rest the
/// wire picture's cable runs past the page margin. One clip whose shape changes, never a clip added or removed: either
/// would give the hero a new identity, resetting its state and restarting the picture (#848 r1).
struct TakeoverClip: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { content.clipShape(Bounds(bounded: on)) }

    struct Bounds: Shape {
        let bounded: Bool
        func path(in rect: CGRect) -> Path { Path(bounded ? rect : rect.insetBy(dx: -100_000, dy: -100_000)) }
    }
}
