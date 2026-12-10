// What Clean Home's four quick actions show and do (CleanHomeScreen.quickAction, MainActivity.quickAction): a control
// that is a direct toggle flips through ScooterConnection.change (the gate decides, the readback confirms; a tap while
// its change is in flight is the same operation, so it does nothing); Record starts or ends a ride through the ride
// screens' recorder; every other id opens the page that holds it. The iPhone opens a page where Android opens a quick
// sheet (Lights, Ride settings, Battery settings, Line and Star lights, Dashboard & sound).

import SwiftUI
import VoltKit

struct CleanHomeQuick: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject var rides: RideController
    /// Charge done by and the other charge actions read the schedule (its blocked reasons dim them).
    @ObservedObject var schedule: ChargeScheduleHub
    @State private var asking: CleanHomeQuickLogic.Ask?
    /// The Range source sheet over Home (the Range estimate shortcut, MainActivity.showRangeSource).
    @State private var choosingRange = false
    /// Redraws when the battery alerts' choices change (the Alerts action shows them).
    @State private var alertsSeen = 0
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        let _ = alertsSeen
        let ids = model.homeQuickIDs()
        let items: [CleanQuickItem] = ids.compactMap { id in HomeQuickActions.entry(id).map { item(id, $0) } }
        CleanQuickActions(items: items, tap: perform, edit: { router.homeEdit = .slots })
            // The official app's caution (MainActivity.confirmChange): the same titled alert the Controls page and the charge
            // bar show, the control's name over the caution, Cancel and Continue; the change goes only after Continue.
            .controlCaution($asking, connection: connection) { _, request in CleanHomeQuickLogic.tell(request, say: rides.notify) }
            .onReceive(model.chargeAlerts.objectWillChange) { _ in DispatchQueue.main.async { alertsSeen &+= 1 } }
            .sheet(isPresented: $choosingRange) { RangeSourceSheetView() }
            #if DEBUG
            .onAppear {
                guard RenderSetup.current?.screen == "home-quick-caution" else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    let label = CleanHomeQuickLogic.row(connection, "traction_control")?.label ?? "traction_control"
                    asking = CleanHomeQuickLogic.Ask(key: "traction_control", label: label, value: 0,
                                                     caution: ControlsText.cautionTractionControl(ControlsText.cautionAsks))
                }
            }
            #endif
    }

    private func row(_ key: String?) -> ControlPanel.Row? { CleanHomeQuickLogic.row(connection, key) }

    private func item(_ id: String, _ entry: QuickAccessActions.Entry) -> CleanQuickItem {
        CleanHomeQuickLogic.item(id, entry, connection: connection, recording: rides.recording,
                                 plan: schedule.view.map(HomeChargeQuick.Plan.init), measuring: schedule.measuring,
                                 alerts: model.chargeAlerts, learnedRange: model.activeScooter == nil ? nil : model.usesLearnedRange,
                                 units: units)
    }

    private func perform(_ id: String) {
        CleanHomeQuickLogic.perform(id, connection: connection, rides: rides, open: { page in
            guard let shown = CleanHomeQuickLogic.target(page) else { return }
            if shown == HubPages.search { SearchLanding.shared.startFresh() }
            router.path = HubPages.path(shown).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
        }, ask: { asking = $0 }, askNotifications: { model.notices.askFromTap() },
           alerts: model.chargeAlerts, rangeSource: {
            // No saved scooter: Android's "Choose a scooter first", as the Battery row says it.
            if model.activeScooter == nil { rides.notify(L.alertChooseScooter) } else { choosingRange = true }
        }, descriptor: model.homeDescriptor)
    }
}

/// The quick actions' looks and taps, apart from the view so the app tests run them on the simulated scooter.
enum CleanHomeQuickLogic {
    static func row(_ connection: ScooterConnection, _ key: String?) -> ControlPanel.Row? {
        guard let key else { return nil }
        return connection.controls.sections.lazy.flatMap(\.rows).first { $0.key == key }
    }

    /// Android's ble.ready() for Home's controls: a ready session whose latest status is within its 7 s window
    /// (CapabilityResolver.statusMaxAgeMs). QuickAccessGrid gives Clean Home's circles and the Widgets setting tiles this
    /// one rule (featureLive), so both dim at the same moment (#933 F03/F04).
    static func statusLive(_ controls: ControlPanel.Snapshot) -> Bool { controls.live && controls.statusFresh }

    /// QuickAccessGrid's featureLive for a control row: statusLive, and the row's value is the scooter's latest reading,
    /// not a last known one.
    static func valueLive(_ row: ControlPanel.Row?, _ controls: ControlPanel.Snapshot) -> Bool {
        guard let row else { return false }
        return statusLive(controls) && !row.lastKnown
    }

    /// QuickAccessGrid's featureLive for a control shown by its name alone (a Clean circle with no state of its own, a
    /// Widgets Shortcuts square): its row's value is live by valueLive and reported; false with no row or no key.
    static func controlLive(_ connection: ScooterConnection, _ key: String?) -> Bool {
        row(connection, key).map { valueLive($0, connection.controls) && $0.current != nil } ?? false
    }

    /// The words a control row's value is said with (VoiceOver): its option's name, else the readback's own label (a
    /// value outside the offered choices, such as the charge limit's unset "Default (80%)"; #933 F02); nil with no value
    /// or an unreadable one (#941 F02).
    static func valueWords(_ row: ControlPanel.Row, _ variant: FeatureVariant? = nil) -> String? {
        guard let current = row.current, !unreadable(row, variant) else { return nil }
        return row.options.first { $0.value == current }?.label ?? row.currentText
    }

    /// QuickAccessGrid's unreadable: a choice's readback outside the offered choices with no label of its own, neither
    /// the variant's sentinel ("Default (80%)") nor a value it shows but never offers (a charge limit of 87 on 24431,
    /// which Controls marks value unknown). Shown as no value and said ", unreadable value", never as a bare number
    /// (#941 F02). Labelled sentinels stay said (the iPhone's reading of #933 F02), as Android's QuickAccessActions.labelled
    /// does since 2.0.8 (#965): a sentinel only with a label of its own.
    static func unreadable(_ row: ControlPanel.Row?, _ variant: FeatureVariant?) -> Bool {
        // QuickAccessGrid.offers: a choice control (by its command's type, as Android judges it) whose offered values don't
        // include the reading; with no values offered there is nothing to judge it by.
        guard let row, ScooterCommands.feature(row.key)?.type == .choice, let current = row.current, !row.options.isEmpty,
              !row.options.contains(where: { $0.value == current }) else { return false }
        if let variant, variant.shows(current) || (variant.sentinel >= 0 && current == variant.sentinel && !variant.sentinelLabel.isEmpty) { return false }
        return true
    }

    /// QuickAccessGrid's refused (#979 F06): the row shows a labelled sentinel the live decision refuses to change from
    /// (VALUE_UNKNOWN); the Controls row's words for it (QuickAccessActions.refusedNote), else nil.
    static func refusedNote(_ row: ControlPanel.Row?, _ decision: CapabilityResolver.Decision?, unknown: Bool = false) -> String? {
        guard !unknown, let current = row?.current, let decision, QuickAccessActions.sentinelRefused(decision, current) else { return nil }
        return QuickAccessActions.refusedNote(decision)
    }

    /// `learnedRange`: the active scooter's Range source (true: Learned), nil with no saved scooter.
    /// `units`: the rider's units, for what VoiceOver says of a speed (Row.shown, as the Widgets tile shows it).
    static func item(_ id: String, _ entry: QuickAccessActions.Entry, connection: ScooterConnection, recording: Bool,
                     plan: HomeChargeQuick.Plan? = nil, measuring: Bool = false, alerts: ChargeAlertHub? = nil,
                     learnedRange: Bool? = nil, units: String = UnitPreferences.unitsDefault) -> CleanQuickItem {
        // QuickAccessGrid's featureLive needs ble.ready(), which needs a status within 7 s: past it a control's value is a
        // last seen one, dimmed and said so (#929 r1 F01).
        let fresh = statusLive(connection.controls)
        if id == QuickAccessActions.chargeAlertsId, let alerts {
            let (state, spoken) = alertsState(offered: alerts.offered, alerts.settings)
            return CleanQuickItem(id: id, entry: entry, state: state, pending: false, spokenState: spoken)
        }
        if let kind = HomeChargeQuick.kind(id) {
            // QuickAccessGrid: the schedule's blocked reason dims the circle (Charge done by's plan look); the reason is
            // what VoiceOver says of it.
            let ready = connection.phase == .ready
            let blocked = HomeChargeQuick.blocked(kind, plan: plan, live: ready, measuring: measuring)
            let look = HomeChargeQuick.look(kind, plan: plan, live: ready, measuring: measuring)
            // QuickAccessGrid's state words (On/Off from the switch, the time), then why it can't act now.
            let words = HomeChargeQuick.stateWords(kind, plan: plan, measuring: measuring, clock: clockText, minuteClock: minuteText)
            let spoken = [words, blocked].compactMap { $0 }.joined(separator: ", ")
            return CleanQuickItem(id: id, entry: entry, state: look, pending: plan?.busy == true, spokenState: spoken.isEmpty ? nil : spoken,
                                  dimmed: HomeChargeQuick.dimmed(kind, plan: plan, live: ready, measuring: measuring))
        }
        if id == HomeQuickActions.record {
            let on = recording
            return CleanQuickItem(id: id, entry: entry, state: QuickActionLayout.State(look: on ? .on : .off, dimmed: false, open: false),
                                  pending: false, spokenState: TextCatalog.string(on ? "common_on" : "common_off"))
        }
        if entry.featureKey == "range_algorithm" {
            // QuickAccessGrid: the Range estimate is Volt's source choice, said as Learned or Scooter, and live while a
            // scooter is chosen (#750 r1 F07). It opens a sheet, so its circle is the plain one (never the scooter's own
            // range_algorithm setting), at 65% with no scooter chosen (#786 P3).
            let words = TextCatalog.string(learnedRange == true ? "dashboard_model_tile_range_learned" : "dashboard_model_tile_range_scooter")
            return CleanQuickItem(id: id, entry: entry, state: nil, pending: false, spokenState: words, dimmed: learnedRange == nil)
        }
        if entry.featureKey == "lock" {
            // The confirmed state, with the spinner while a change waits, a tap Home's queue holds included (LockWaitLook:
            // never the asked side's state before the scooter confirms), and VoiceOver the confirmed state then Updating,
            // as the lock switch (#1066 F02). Display only: the tap reads the scooter's bar as before (perform).
            let bar = connection.homeLockBar
            let value: Int? = bar.state == .locked ? 1 : bar.state == .unlocked ? 0 : nil
            return CleanQuickItem(id: id, entry: entry, state: QuickActionLayout.lock(value, live: bar.live), pending: bar.pending,
                                  spokenState: SettingTileWords.lockWaitingSpoken(bar) ?? bar.word)
        }
        if entry.featureKey == "proximity_key" {
            return proximityItem(id, entry, connection.security, fresh: fresh)
        }
        if let r = row(connection, entry.featureKey)?.shown(units: units), r.kind == .toggle || r.kind == .choice {
            // QuickAccessGrid.offValue: the decision's Off (its English choice), never a translated label; offline, the
            // feature's own, so a choice last reported Off still draws as off.
            let off: Int? = r.kind == .toggle ? r.options.first?.value : CleanHomeQuickLogic.offValue(r.key, decision: connection.session?.decision(r.key))
            let current = valueLive(r, connection.controls)
            let variant = connection.controlVariant(r.key)
            // An unreadable readback is no value (QuickAccessGrid: value = null), and VoiceOver says why.
            let unknown = unreadable(r, variant)
            let state = QuickActionLayout.setting(unknown ? nil : r.current, off: off, live: current)
            // A dimmed circle is a last-known value, and VoiceOver says so, as the Controls row does.
            var spoken: String? = valueWords(r, variant).map { current ? $0 : ControlsText.lastKnownValue($0) }
            // A labelled sentinel the resolver won't change from (#979 F06): at 65%, said with the Controls row's words.
            let refused = refusedNote(r, connection.session?.decision(r.key), unknown: unknown)
            if let refused, let words = spoken { spoken = words + TextCatalog.string("dashboard_model_tile_desc_part", refused) }
            return CleanQuickItem(id: id, entry: entry, state: state, pending: r.pending, spokenState: spoken, dimmed: refused != nil,
                                  unreadable: unknown)
        }
        if let r = row(connection, entry.featureKey)?.shown(units: units), r.kind == .experimental, let value = r.current {
            // An Experimental try with its model's own value (a UT5 MAX Lab control): QuickAccessGrid draws it as any
            // setting, a toggle or choice with an Off as on or off, a last known one dimmed, and says its value; a
            // number with no Off keeps the plain circle (#924 r1 F03: no state read as Off).
            let f = ScooterCommands.feature(r.key)
            let current = valueLive(r, connection.controls)
            let off: Int? = f.map { $0.type == .toggle || $0.type == .choice } == true
                ? CleanHomeQuickLogic.offValue(r.key, decision: connection.session?.decision(r.key)) : nil
            let state = off.map { QuickActionLayout.setting(value, off: $0, live: current) }
            let spoken: String? = r.currentText.map { current ? $0 : ControlsText.lastKnownValue($0) }
            return CleanQuickItem(id: id, entry: entry, state: state, pending: r.pending, spokenState: spoken,
                                  dimmed: state == nil && !current)
        }
        // QuickAccessGrid: a control's circle with no live value (not connected, never read, a last known one) is drawn at
        // 65%, as Cruise is while disconnected; a page or Home's own action (Ride) keeps full strength.
        // VoiceOver hears why: ", last seen" after its name (QuickAccessGrid: feature != null && !featureLive).
        let stale = entry.featureKey != nil && !controlLive(connection, entry.featureKey)
        // The UT5 MAX's Maximum speed card (its own row kind) is marked unreadable too, as its Widgets tile is (#949 F02).
        let topSpeed = row(connection, entry.featureKey).flatMap { $0.kind == .topSpeed ? $0 : nil }
        let unknown = topSpeed.map { unreadable($0, connection.controlVariant($0.key)) } ?? false
        return CleanQuickItem(id: id, entry: entry, state: nil, pending: false, spokenState: nil, dimmed: stale || unknown,
                              lastSeen: stale && !unknown, unreadable: unknown)
    }

    /// Proximity unlock's live value (QuickAccessGrid's featureLive for it): mapped by the model's rules, the link live,
    /// the status within its window and a reported value; Clean's circle and the Widgets Shortcuts square both use it.
    static func proximityLive(_ security: SecurityState, fresh: Bool) -> Bool {
        security.proximityMapped && security.live && fresh && security.proximity != nil
    }

    /// Proximity unlock's circle (QuickAccessGrid: a TOGGLE that isn't a direct toggle, so QuickActionLayout.setting with
    /// its Off, 0): it has no Controls row, so its value is the Security page's (#846 r1), said as its On or Off in the
    /// shown language (Feature.valueText, as Android's feature.valueText; #867 r2), a last known one so (#867 r1). Only
    /// where the model's rules map proximity (ShortcutPicker.unmapped: no value, never live); between full status reads
    /// the last value read stays, as the last known one (QuickAccessGrid's saved values). With no value it is drawn at
    /// 65% and VoiceOver hears ", last seen", as any control without a live value. `fresh`: statusLive, so a status past
    /// its 7 s window makes the value a last known one, as every other circle's (#933 F03).
    static func proximityItem(_ id: String, _ entry: QuickAccessActions.Entry, _ security: SecurityState, fresh: Bool) -> CleanQuickItem {
        let value = security.proximityMapped ? security.proximity ?? security.proximityKept : nil
        let current = proximityLive(security, fresh: fresh)
        let state = QuickActionLayout.setting(value, off: 0, live: current)
        let label: String? = value.flatMap { v in ScooterCommands.feature("proximity_key").map { $0.valueText(v) } }
        let spoken: String? = label.map { current ? $0 : ControlsText.lastKnownValue($0) }
        return CleanQuickItem(id: id, entry: entry, state: state, pending: security.proximityPending, spokenState: spoken,
                              dimmed: value == nil, lastSeen: value == nil)
    }

    /// Battery alerts' circle and what VoiceOver says of it (QuickAccessGrid: the charge alert's level while it is on,
    /// else the low alert's "Low 20%", else Off; nothing where the model has its own charge limit).
    static func alertsState(offered: Bool, _ settings: ChargeAlertPolicy.Settings) -> (QuickActionLayout.State, String?) {
        let level = ChargeAlertPolicy.shortcutLevel(offered, settings), low = ChargeAlertPolicy.shortcutLow(offered, settings)
        let words: String? = level == nil ? nil
            : low.map { TextCatalog.string("dashboard_model_tile_low_at", L.percentText(String($0))) }
            ?? (level == 0 ? L.off : ChargeAlertPolicy.levelText(level!))
        return (QuickActionLayout.alerts(level: level, low: low), words)
    }

    /// A wall time (ms) in Settings' time format (DisplayTime.clock).
    static func clockText(_ wallMs: Int64) -> String {
        DisplayTime.clock(wallMs: wallMs, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)
    }

    /// A minute of the day, today, in Settings' time format (Charge done time's deadline, as QuickAccessGrid's Calendar).
    static func minuteText(_ minute: Int) -> String {
        let day = Calendar.current.startOfDay(for: Date())
        let at = Calendar.current.date(bySettingHour: max(0, min(23, minute / 60)), minute: max(0, minute % 60), second: 0, of: day) ?? day
        return clockText(DisplayTime.wallMs(at) ?? 0)
    }

    /// QuickAccessGrid.offValue: the mapped variant's Off, offered or only shown (group S's energy recovery Off after a kept
    /// Experimental try), where there's a live decision with choices, else the catalog feature's own.
    static func offValue(_ key: String, decision: CapabilityResolver.Decision?) -> Int? {
        if let decision, decision.variant != nil, !decision.values.isEmpty { return decision.offValue }
        return ScooterCommands.feature(key)?.offValue
    }

    /// The page that holds a control (ControlsPages), for a control that isn't a direct toggle.
    static func pageOf(_ key: String) -> String? {
        ControlsPages.specs.first { $0.includes(key) }?.page
    }

    /// A change waiting for its confirmation (the official app's caution), titled with the control's name as Controls' is.
    typealias Ask = ControlAsk

    /// - Parameter caution: the official app's confirmation for a change (ScooterConnection.caution; tests pass their own).
    /// The page a shortcut opens: its own while the iPhone has it, else the nearest page above it that it has (Long
    /// Range Mode's Battery modes opens Battery & charging); nil when none.
    static func target(_ page: String) -> String? {
        if AreaRegistry.shared.hasPage(page) { return page }
        return HubPages.path(page).dropFirst().reversed().first { AreaRegistry.shared.hasPage($0) }
    }

    /// Sends a change; a refusal says why (Android's toast for a refused change), through the ride messages' line.
    @discardableResult
    static func send(_ key: String, _ value: Int, connection: ScooterConnection, say: (String) -> Void) -> ChangeRequest {
        let request = connection.change(key, to: value)
        tell(request, say: say)
        return request
    }

    /// A refused change says why (Android's toast), through the ride messages' line; a sent one says nothing.
    static func tell(_ request: ChangeRequest, say: (String) -> Void) {
        switch request {
        case .refused(_, let words), .invalid(let words): say(words)
        case .sent, .alreadySet: break
        }
    }

    /// - Parameter alerts: the battery alerts, whose sheet the Alerts action opens (MainActivity.chargeAlertsShortcut).
    static func perform(_ id: String, connection: ScooterConnection, rides: RideController, open: (String) -> Void,
                        ask: (Ask) -> Void = { _ in }, caution: ((String, Int) -> String?)? = nil,
                        askNotifications: @escaping () -> Void = {}, alerts: ChargeAlertHub? = nil, rangeSource: (() -> Void)? = nil,
                        descriptor: DeviceDescriptor? = nil) {
        // Battery alerts: the sheet over Home, or why not in Android's words (no scooter, a model with its own limit).
        if id == QuickAccessActions.chargeAlertsId, let alerts {
            if let why = alerts.showSheet() { rides.notify(why) }
            return
        }
        if id == HomeQuickActions.record {
            // A start from this tap asks for location first, as the Ride page's Start does (RideController.startFromTap).
            if rides.recording {
                if let words = RideController.words(rides.stop()) { rides.notify(words) }
            } else {
                rides.startFromTap { outcome in
                    if let words = RideController.words(outcome) { rides.notify(words) }
                    // Starting a recording: the one notifications prompt, from the rider's tap (RidePageView.tapRecord).
                    if rides.recording { askNotifications() }
                }
            }
            return
        }
        if id == HomeQuickActions.riding { open(HubPages.ride); return }
        guard let entry = HomeQuickActions.entry(id) else { return }
        // The Range estimate opens the Range source sheet (MainActivity.quickAction: showRangeSource; #750 r1 F07).
        if entry.featureKey == "range_algorithm", let rangeSource { rangeSource(); return }
        if let feature = entry.feature {
            let r = row(connection, feature.key)
            // Before a connection has published its rows, the saved scooter's model decides whether this is an
            // Experimental try (Android's quickAction judges ble.decision on the profile's descriptor offline too).
            let lab = r.map { $0.kind == .experimental }
                ?? descriptor.map { ControlPanel.experimentalKeys($0).contains(feature.key) } ?? false
            // A labelled sentinel the resolver won't change from (the charge limit's "Default (80%)"; #979 F06): the tap says
            // why, in its Controls row's words, instead of opening the page whose choices it would refuse.
            if !lab, let decision = connection.session?.decision(feature.key), refusedNote(r, decision) != nil {
                rides.notify(decision.reasonText); return
            }
            if let page = HubRoutes.forFeature(feature, lab: lab) {
                // A Lab try opens with its sheet (HubNav.Args.inspect).
                if page == HubPages.serviceExperimental { MainActor.assumeIsolated { SearchLanding.shared.askInspect(feature.key) } }
                open(page); return
            }
            if feature.key == "lock" {
                let bar = connection.controls.lock
                // A refusal says why (another change in flight, moving), as a control tile's does (ControlsView.pick:
                // tapWords); the lock bar may not be on Home to show it (#813 r2 F06).
                if !bar.pending, bar.state != .unknown, let words = ControlPanel.tapWords(connection.lock(bar.state != .locked)) {
                    rides.notify(words)
                }
                return
            }
            if entry.directToggle, let r, r.kind == .toggle {
                // A tap while its change is in flight is the same operation; an unread switch has nothing to flip.
                guard !r.pending, let current = r.current, let off = r.options.first?.value, let on = r.options.last?.value else { return }
                let target = current == off ? on : off
                // The official app's confirmation before some changes, as the Controls page asks it (ControlsView.pick;
                // Android's confirmChange): the change goes only after Continue.
                let words: String? = caution.map { $0(r.key, target) } ?? connection.caution(r.key, target)
                if let words { ask(CleanHomeQuickLogic.Ask(key: r.key, label: r.label, value: target, caution: words)); return }
                send(r.key, target, connection: connection, say: rides.notify)
                return
            }
            if let page = pageOf(feature.key) { open(page) }
            return
        }
        if let page = HubRoutes.pageFor(id) { open(page); return }
        switch id {
        case "lights", "section:Dashboard & sound": open(HubPages.lights)
        case "section:Ride": open(HubPages.controls)
        case "section:Line lights": open(HubPages.lightsLine)
        case "section:Star lights": open(HubPages.lightsStar)
        case "section:Battery", "charge_done_by", "charge_done_time", QuickAccessActions.chargeAlertsId: open(HubPages.battery)
        case "section:Profile": open(HubPages.settingsScooters)
        default: break
        }
    }
}
