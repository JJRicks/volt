// The connected scooter's dashboard: connection and owner-check state, live readings, the lock bar (lock and unlock
// through the gated write path: ScooterConnection.lock), "Controls" and "More readings"
// Two looks behind a DEBUG-only switch until the owner picks one: (A) "Volt", close to the Android app, and (B) "iOS".

import SwiftUI
import VoltKit

struct DashboardScreen: View {
    let scooterID: UUID?
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    #if DEBUG
    @AppStorage(DashboardLook.storageKey) private var lookRaw = DashboardLook.volt.rawValue
    private var look: DashboardLook { DashboardLook(rawValue: lookRaw) ?? .volt }
    #else
    private let look = DashboardLook.volt
    #endif

    private var connection: ScooterConnection? {
        guard let c = model.connection else { return nil }
        return scooterID == nil ? (c.isSimulated ? c : nil) : (c.scooterID == scooterID ? c : nil)
    }

    var body: some View {
        Group {
            if let connection {
                DashboardContent(connection: connection, look: look)
            } else {
                notConnected
            }
        }
        .toolbar {
            #if DEBUG
            // The iOS look has no Home header: the same two routes, the scooter switcher and Settings.
            if look == .ios {
                ToolbarItem(placement: .topBarLeading) {
                    Button { router.path = [.settings, .scooters] } label: { Image(systemName: "scooter") }
                        .accessibilityLabel(L.switchScooterDescription(connection?.title ?? L.scooters))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.path = [.settings] } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(L.settings)
                }
            }
            #endif
        }
    }

    private var notConnected: some View {
        VStack(spacing: 16) {
            if let scooterID {
                // Home for a saved scooter: its idle connection, so the offline dashboard shows (with Connect).
                Color.clear.onAppear { model.showIdle(scooterID) }
            }
            Image(systemName: "scooter").voltSymbol(28, relativeTo: .title3).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
            Text(L.notConnected).font(VoltType.body.font)
            Button(L.connect) {
                if let scooterID { model.connect(scooterID) } else { model.startSimulation(charge: .start) }
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// What both looks show, from one connection.
struct DashboardState {
    /// The unit setting the readings are shown in ("mi", "km" or "dual").
    let units: String
    let title: String
    let status: String
    let live: Bool
    let busy: Bool
    let stoppedReason: String?
    /// The last stop's note, kept through the automatic reconnect until the owner dismisses it; nil while the stop
    /// itself is showing (stoppedReason).
    let heldNote: String?
    let ownerCheck: String
    /// Connected, but the scooter is switched off and only answering, and not charging (BleController.scooterOffShown).
    let scooterOff: Bool
    /// The connection is stopped by the background pause (the iPhone's ten-second stop), not by a failure.
    let paused: Bool
    /// Not connected or connecting, with a release held (DashboardScreen.updateStatus: "Release not confirmed").
    let held: Bool
    let isSimulated: Bool
    let lastSeen: Date?
    /// When the battery reading on show was read (DashboardScreen.overviewSpoken's charge.capturedWallMs): this session's
    /// own reading's time, else the kept level's (ScooterConnection.shownBatteryWallMs); nil without one.
    let batterySeen: Date?
    let r: DashboardReadings
    /// The lock bar and the Controls page (ControlPanel).
    let controls: ControlPanel.Snapshot
    /// Home's Lock bar: a tap Home's queue holds shows its side (ScooterConnection.homeLockTap), and its refusal.
    let lockBar: ControlPanel.LockBar
    /// Not connecting or connected: the lock bar offers Connect (or, with Bluetooth not allowed, Allow Bluetooth).
    let canConnect: Bool
    /// Why Bluetooth keeps the scooter from connecting (off, not allowed, unsupported), as Android's BLUETOOTH_OFF and
    /// NEARBY_NEEDED notices: nil otherwise. Home shows it and its action.
    let bluetooth: BluetoothAvailability?
    /// The lock card's action while Bluetooth isn't allowed: Allow Bluetooth (the Settings app), else Connect.
    var connectTitle: String { bluetooth == .unauthorized ? L.allowBluetooth : L.connect }
    /// Home's words for `bluetooth`.
    var bluetoothReason: String? {
        switch bluetooth {
        case .off: return L.homeBluetoothOff
        case .unauthorized: return L.homeBluetoothNeeded
        case .unsupported: return L.homeNoBluetooth
        default: return nil
        }
    }
    /// The charging view while the scooter charges (Android's charging hero), else nil.
    let charging: ChargingDisplay?
    /// The charging time tile's chosen reading (ChargeTimeReadings.LIMIT or FULL).
    let chargeTimePreferred: Int

    /// - Parameters: units, temperature: Android's "units" and "temperature_unit" settings (display only).
    /// - Parameter profileLastConnectedMs: the saved scooter's lastConnected (AppBackupStorage.profileLastConnected), which
    ///   Clear history leaves and a restore brings: Home's last seen is the newer of it and the readings' own time
    ///   (DashboardScreen.updateStatus: profile.lastConnected, then the newest captured reading). 0: none.
    init(_ c: ScooterConnection, units: String = UnitPreferences.units(), temperature: String = UnitPreferences.temperature(),
         profileLastConnectedMs: Int64 = 0) {
        self.units = units
        title = c.title
        live = c.phase == .ready
        switch c.phase {
        case .ready: status = c.isSimulated ? L.simulated : L.connected
        case .closed where c.pausedInBackground: status = L.pausedInBackground
        case .waitingForBluetooth(.off): status = L.homeBluetoothOff
        case .waitingForBluetooth(.unauthorized): status = L.homeBluetoothNeeded
        case .waitingForBluetooth(.unsupported): status = L.homeNoBluetooth
        default: status = ScooterRow.status(c.phase)
        }
        switch c.phase {
        case .searching, .connecting, .reconnecting, .checkingOwner, .opening, .waitingForBluetooth(.unknown): busy = true
        default: busy = false
        }
        if case .stopped(let why) = c.phase { stoppedReason = why } else { stoppedReason = nil }
        heldNote = stoppedReason == nil ? c.heldNote : nil
        switch c.phase {
        case .waitingForBluetooth(let why) where why == .off || why == .unauthorized || why == .unsupported: bluetooth = why
        default: bluetooth = nil
        }
        lastSeen = DashboardState.newerSeen(c.lastSeen, profileLastConnectedMs)
        batterySeen = c.shownBatteryWallMs.flatMap { wall in
            DisplayTime.shows(wall) ? Date(timeIntervalSince1970: Double(wall) / 1000) : nil
        }
        ownerCheck = L.ownerCheck(c.ownerCheckVariant)
        let rt: CapabilityResolver.Runtime? = c.phase == .ready ? c.session?.runtime : nil
        scooterOff = rt.map { $0.scooterOff && !$0.offWordsSuspended } ?? false
        if case .closed = c.phase, c.pausedInBackground { paused = true } else { paused = false }
        isSimulated = c.isSimulated
        held = !live && !busy && !c.isSimulated && c.releaseHeld()
        r = c.readings.shown(units: units, temperature: temperature)
        controls = c.controls
        lockBar = c.homeLockBar.noting(c.homeLockNote)
        switch c.phase {
        case .idle, .closed, .stopped: canConnect = true
        // Android: a Bluetooth-off failure leaves the link DISCONNECTED, and the lock card offers Connect (Allow Nearby
        // devices without the permission). Unsupported offers nothing: no Bluetooth to connect with.
        case .waitingForBluetooth(.off), .waitingForBluetooth(.unauthorized): canConnect = true
        default: canConnect = false
        }
        charging = c.charging
        chargeTimePreferred = c.chargeTimePreferred
    }

    var lockText: String {
        switch r.lock {
        case .locked: return L.locked
        case .unlocked: return L.unlocked
        case .unknown: return L.lockUnknown
        }
    }
    var lockSymbol: String { r.lock == .unlocked ? "lock.open.fill" : r.lock == .locked ? "lock.fill" : "lock.slash" }
    /// Android's rule: "Charging" only for a live charging_state of 1; no live state, no claim (a dash).
    var chargingText: String { r.charging == true ? L.charging : r.charging == false ? L.notCharging : L.noReading }
    /// The battery card's line under the percentage (OverviewCard): Charging while the scooter charges, else the range
    /// left, else none.
    var rangeLine: String? { r.charging == true ? L.charging : r.rangeLeftText }
    /// What Home says under its header (the iPhone's note card; Android toasts a failed connection and keeps its reason
    /// in the connection details): why the connection stopped (a refused key, another scooter, no key), else a held note
    /// the owner dismisses, else why Bluetooth can't connect. Only the held note has Dismiss; the Lock card's Connect (or
    /// Allow Bluetooth) is the way on from the others.
    var homeNote: (text: String, dismissable: Bool)? {
        DashboardState.homeNote(heldNote: heldNote, stoppedReason: stoppedReason, bluetoothReason: bluetoothReason)
    }

    static func homeNote(heldNote: String?, stoppedReason: String?, bluetoothReason: String?) -> (text: String, dismissable: Bool)? {
        if let stoppedReason { return (stoppedReason, false) }
        if let heldNote { return (heldNote, true) }
        if let bluetoothReason { return (bluetoothReason, false) }
        return nil
    }

    /// The battery card's one description (DashboardScreen.overviewSpoken): the level or "not reported", the spoken
    /// slot when there is one, and "last seen" with the battery reading's own time while the level is last known (#767 r1:
    /// not the connection's latest report, which a status report alone can make newer).
    var batterySpoken: String {
        let said = rangeSpoken
        let seen: String? = r.batteryPercent != nil && !r.batteryLive ? batterySeen.map { DashboardState.lastSeenText($0) }.flatMap { $0.isEmpty ? nil : $0 } : nil
        return DashboardState.overviewSpoken(level: r.batteryPercent, said: said, seen: seen)
    }

    static func overviewSpoken(level: Int?, said: String, seen: String?) -> String {
        guard let level else {
            if said.isEmpty { return seen.map { TextCatalog.string("dashboard_overview_not_reported_seen", $0) } ?? TextCatalog.string("dashboard_overview_not_reported") }
            return seen.map { TextCatalog.string("dashboard_overview_not_reported_line_seen", said, $0) } ?? TextCatalog.string("dashboard_overview_not_reported_line", said)
        }
        let amount = String(level)
        if said.isEmpty {
            return seen.map { TextCatalog.plural("dashboard_overview_percent_seen_count", level, amount, $0) }
                ?? TextCatalog.plural("dashboard_overview_percent_count", level, amount)
        }
        return seen.map { TextCatalog.plural("dashboard_overview_percent_line_seen_count", level, amount, said, $0) }
            ?? TextCatalog.plural("dashboard_overview_percent_line_count", level, amount, said)
    }

    /// The same slot as spoken (BatteryOverviewSpeech.line): Charging, "about 31 mi of range left", or empty.
    var rangeSpoken: String {
        DashboardState.rangeSpoken(charging: r.charging == true, figure: r.range.text, live: r.range.live)
    }

    /// The range ages by its own rule: a stale one is said as last known, as its drawn line is fainter.
    static func rangeSpoken(charging: Bool, figure: String?, live: Bool) -> String {
        if charging { return L.charging }
        guard let figure else { return "" }
        let said = TextCatalog.string("dashboard_range_left_spoken", UnitWords.about(figure))
        return live ? said : said + ", " + L.lastKnown
    }
    /// The newer of the readings' last-seen time and the profile's lastConnected; a lastConnected no phone could have
    /// written (DisplayTime.shows) counts as none.
    static func newerSeen(_ seen: Date?, _ profileMs: Int64) -> Date? {
        guard profileMs > 0, DisplayTime.shows(profileMs) else { return seen }
        let profile = Date(timeIntervalSince1970: Double(profileMs) / 1000)
        guard let seen else { return profile }
        return max(seen, profile)
    }

    /// Android's connection line when the link isn't live: "Disconnected · last seen 2:49 AM" (or Reconnecting…).
    var statusLine: String {
        // A last-seen time out of range (a damaged record) is unknown: the status alone.
        guard !live, let lastSeen, !DashboardState.lastSeenText(lastSeen).isEmpty else { return status }
        return L.lastSeen(status == L.notConnected ? L.disconnectedWord : status, DashboardState.lastSeenText(lastSeen))
    }

    /// Android's DisplayTime.recent: the time alone when it was today, else "01 DEC · " first, so yesterday's readings
    /// never look like today's; the clock in Settings' time format (Units › Time format).
    static func lastSeenText(_ date: Date, now: Date = Date(), zone: TimeZone = .current,
                             use24Hour: Bool = AppSettingsState.use24Hour, locale: Locale = AppSettingsState.displayLocale) -> String {
        guard let wall = DisplayTime.wallMs(date) else { return "" }
        let nowMs: Int64 = DisplayTime.wallMs(now) ?? wall
        return DisplayTime.recent(wallMs: wall, nowMs: nowMs, use24Hour: use24Hour, zone: zone, locale: locale)
    }

    /// When this scooter's current carries no direction (PowerSign), the Current and Power tiles say so.
    var directionNote: String? { r.currentSigned ? nil : L.directionUnknown }
    var batteryText: String { r.batteryPercent.map(String.init) ?? L.noReading }
}

struct DashboardContent: View {
    @ObservedObject var connection: ScooterConnection
    let look: DashboardLook
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    /// Home's Find it nearby (entry A): the scooter whose find sheet is open.
    @State private var findingHome: FindTarget?
    /// The Range estimate shortcut's Range source sheet (MainActivity.quickAction: showRangeSource), as on Clean.
    @State private var choosingRange = false

    var body: some View {
        let state = DashboardState(connection, units: units, temperature: temperature,
                                   profileLastConnectedMs: model.profileLastConnectedMs(connection))
        Group {
        switch look {
        case .volt:
            WidgetsRidesReader(rides: model.rides) { rides in
                if let editor = model.widgetsHome ? model.widgetsEditor(for: connection) : nil {
                    WidgetsEditorReader(editor: editor) { voltDashboard(state, rides, editor) }
                } else {
                    voltDashboard(state, rides, nil)
                }
            }
        case .ios: IOSDashboard(state: state, retry: retry, dismissNote: { connection.dismissNote() })
        }
        }
        .sheet(isPresented: $choosingRange) { RangeSourceSheetView() }
        // The connection's haptics are Android's connection cues (ConnectionCues, at the app's root).
        .sheet(item: $findingHome, onDismiss: { if model.connection?.findPick != nil { router.path = [] } }) { target in
            FindNearbySheet(scooterID: target.id).environmentObject(model).environmentObject(model.bluetooth)
        }
        #if DEBUG
        // home-find-nearby-sheet: Find it nearby's sheet for the saved scooter, as the card's tap opens it.
        .renderAsk("home-find-nearby-sheet", after: 2) { if let s = model.activeScooter { findingHome = FindTarget(id: s.id) } }
        #endif
    }

    /// DashboardScreen.refresh's Find it nearby card: shown while Home offers it (AppModel.homeFindOffered), with the
    /// scooter's name in its words. `recording` is read here so a ride starting redraws it away.
    private func findCard(recording: Bool) -> (text: String, find: () -> Void)? {
        #if DEBUG
        if model.renderFindCard(RenderSetup.current?.screen), let s = model.activeScooter {
            // Behind the sheet the card opens it again once it's closed (#923 r2 F04); home-find-nearby's card is a picture.
            let reopen: () -> Void = RenderSetup.current?.screen == "home-find-nearby-sheet" ? { findingHome = FindTarget(id: s.id) } : {}
            return (L.findNearbyText(model.displayName(s)), reopen)
        }
        #endif
        guard !recording, model.homeFindOffered(), let s = model.activeScooter else { return nil }
        return (L.findNearbyText(model.displayName(s)), homeFind)
    }

    /// MainActivity.findNearby(home: true): refused while the scooter can't change; a stale card (the scooter answered,
    /// a recording began) just redraws; otherwise the find sheet for the active scooter.
    private func homeFind() {
        if model.refuseScooterChange() { return }
        guard model.homeFindOffered(), let s = model.activeScooter else { return }
        findingHome = FindTarget(id: s.id)
    }

    private func voltDashboard(_ state: DashboardState, _ rides: RideController, _ editor: WidgetsEditor?) -> some View {
        VoltDashboard(state: state, retry: state.bluetooth == .unauthorized ? openSettings : retry, exitSimulation: { model.exitSimulation(); router.path = [] },
                      lock: { connection.homeLockTap($0) }, switchChargeTime: { connection.switchChargeTime() },
                      cancel: { model.disconnect() }, dismissNote: { connection.dismissNote() },
                      openScooters: { router.path = [.settings, .scooters] },
                      openSettings: { router.path = [.settings] },
                      openSearch: { SearchLanding.shared.startFresh(); router.path = [.search] },
                      quickActions: AnyView(CleanHomeQuick(connection: connection, rides: model.rides, schedule: model.chargeSchedule)),
                      connection: connection, allowBluetooth: openSettings,
                      widgets: editor,
                      widgetActions: widgetActions(state, rides, editor),
                      openRide: { RidingHost.shared.open(model) }, // DashboardScreen host::openRiding: riding mode
                      openHomeStyle: { router.path = [.settings, Route(HubPages.settingsHome)] },
                      findNearby: findCard(recording: rides.recording))
    }

    /// What Widgets Home's cards do (DashboardScreen's Actions): the lock, Connect and Cancel as the lock bar does them,
    /// a shortcut or setting tile as Clean's quick actions run it, and the recorder's disc as Record does.
    private func widgetActions(_ state: DashboardState, _ rides: RideController, _ editor: WidgetsEditor?) -> WidgetActions {
        var a = WidgetActions()
        // Android's dashboard lock is the same LockControl as Home's: its taps go through the lock queue
        // (LockControl.apply -> lockQueue.request -> pumpLockQueue), here ScooterConnection.homeLockTap.
        a.lock = { connection.homeLockTap($0) }
        a.connect = state.canConnect ? (state.bluetooth == .unauthorized ? openSettings : retry) : nil
        a.connectTitle = state.connectTitle
        a.cancel = state.busy && !state.isSimulated ? { model.disconnect() } : nil
        a.disconnect = state.live ? { if connection.isSimulated { model.exitSimulation(); router.path = [] } else { model.disconnect() } } : nil
        let open: (String) -> Void = { page in
            guard let shown = CleanHomeQuickLogic.target(page) else { return }
            if shown == HubPages.search { SearchLanding.shared.startFresh() }
            router.path = HubPages.path(shown).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        }
        a.quick = { id in
            // The scheduled-charging tile switches the schedule (MainActivity.toggleManualCharge), as the Battery page's row.
            if id == "feature:timed_charging" {
                WidgetActions.toggleManualCharge(model.chargeSchedule, say: rides.notify)
                return
            }
            CleanHomeQuickLogic.perform(id, connection: connection, rides: rides, open: open,
                                        ask: { ask in open(CleanHomeQuickLogic.pageOf(ask.key) ?? HubPages.controls) },
                                        askNotifications: { model.notices.askFromTap() }, alerts: model.chargeAlerts, rangeSource: {
                // No saved scooter: Android's "Choose a scooter first", as Clean and the Battery row say it.
                if model.activeScooter == nil { rides.notify(L.alertChooseScooter) } else { choosingRange = true }
            }, descriptor: model.homeDescriptor)
        }
        a.record = {
            if !rides.recording && !state.live && state.canConnect { retry(); return }
            CleanHomeQuickLogic.perform(HomeQuickActions.record, connection: connection, rides: rides, open: open,
                                        askNotifications: { model.notices.askFromTap() })
        }
        a.recording = rides.recording
        a.saving = model.phone.isSaving
        a.recordingClock = rides.active.map { DashboardRecorderWords.clock($0.elapsedMs) }
        a.recordingParts = rides.active.map {
            RecorderCardLook.parts(distanceKm: $0.distanceKm, measuredWh: $0.measuredThroughputWh, units: UnitPreferences.units(model.settings))
        } ?? []
        a.viewRides = { open(HubPages.ride) }
        a.descriptor = model.homeDescriptor
        a.homeReadings = model.homeReadingKeys()
        a.widgetsChanged = { editor?.optionsChanged() }
        return a
    }

    private func retry() {
        guard let id = connection.scooterID else { connection.start(); return }
        // Connect while Bluetooth is off: the waiting connection asks again and keeps its last readings.
        if case .waitingForBluetooth = connection.phase { connection.retryWaiting() } else { model.connect(id) }
    }

    /// Allow Bluetooth: iOS asks only once, so the route is the Settings app's page for Volt.
    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { SubPageAway.shared.opened(url) }
    }
}

/// Redraws Home as Widgets Home's editor changes (editing, undo and redo, the grid).
struct WidgetsEditorReader<Content: View>: View {
    @ObservedObject var editor: WidgetsEditor
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

/// A reading's number and unit, or a dash.
struct ValueText {
    let number: String
    let unit: String
    /// With both units, the metric reading as its own line, split for drawing ("25.0", "km/h"); nil otherwise.
    var secondary: ShownValue? = nil
    /// Live by the reading's own rule; a last-known value is drawn muted, as Android greys it.
    let live: Bool
    /// False for the dash: no value has arrived, so there's nothing "last known" to read.
    let hasValue: Bool
    init(_ v: ReadingValue) {
        number = v.number ?? L.noReading
        unit = v.number == nil ? "" : v.unit
        live = v.live
        hasValue = v.number != nil
        secondary = v.number == nil ? nil : v.secondary.map { ShownValue.gauge($0) }
    }
    var joined: String {
        let first = unit.isEmpty ? number : number + " " + unit
        return secondary.map { first + " / " + $0.text } ?? first
    }
    init(text: String, live: Bool) { number = text; unit = ""; self.live = live; hasValue = text != L.noReading }
    /// VoiceOver's value for a muted reading: it's read as last known, never as current. The dash adds nothing.
    var accessibilityValue: String? { live || !hasValue ? nil : L.lastKnown }
}
