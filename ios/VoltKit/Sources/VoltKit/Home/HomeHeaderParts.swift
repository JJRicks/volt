// Clean Home's pieces that follow the Java line for line: the header's status line (DashboardWords.statusLine,
// statusRungs and statusSpoken, ScooterOffWords, DashboardScreen.updateStatus), the charge quick actions' blocked
// reasons and look (QuickAccessGrid.refresh, about lines 152 to 205), the round actions' glyph (QuickAccessGrid.roundGlyph),
// the lock switch's thumb and padlock colours (LockThumbInk) and the Home lock bar's height (CleanHomeScreen.lockHeight),
// and the parked battery card's photo (TopArea.parkedPhotoDp and ScooterPhotos' files).

import Foundation

/// The status line under Clean Home's name: "Connected · Sport" in the muted style, no dot. The owner check's wording
/// is in the connection details, not here.
public enum HomeStatusLine {
    /// The drive mode word as the line shows it (DashboardScreen.updateStatus): a reading of capitals only ("SPORT")
    /// becomes "Sport"; any other reading (a raw code, a mixed-case name) shows no mode.
    public static func modeWord(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else { return nil }
        return String(value.prefix(1)) + value.dropFirst().lowercased()
    }

    /// DashboardWords.statusLine: the mode only when ready, the last-seen time (a shown time, or nil) only when not.
    public static func line(ready: Bool, mode: String?, lastSeen: String?) -> String {
        if ready { return mode.map { TextCatalog.string("dashboard_status_connected_mode", $0) } ?? TextCatalog.string("dashboard_status_connected") }
        return lastSeen.map { TextCatalog.string("dashboard_status_disconnected_seen", $0) } ?? TextCatalog.string("dashboard_status_disconnected")
    }

    /// DashboardWords.statusRungs: the narrow-label ladder, full line first. The mode drops before the word Connected
    /// does, and the words "last seen" before the time does.
    public static func rungs(ready: Bool, mode: String?, lastSeen: String?) -> [String] {
        let full = line(ready: ready, mode: mode, lastSeen: lastSeen)
        if ready { return mode != nil ? [full, TextCatalog.string("dashboard_status_connected")] : [full] }
        guard let lastSeen else { return [full, TextCatalog.string("dashboard_status_disconnected_short")] }
        return [full, TextCatalog.string("dashboard_status_disconnected_seen_short", lastSeen),
                TextCatalog.string("dashboard_status_disconnected"), TextCatalog.string("dashboard_status_disconnected_short")]
    }

    /// DashboardWords.statusSpoken: lastSeen (a full date and time, or nil) only when neither ready nor connecting.
    public static func spoken(ready: Bool, connecting: Bool, mode: String?, lastSeen: String?) -> String {
        if ready {
            return mode.map { TextCatalog.string("dashboard_status_spoken_connected_mode", $0) } ?? TextCatalog.string("dashboard_status_spoken_connected")
        }
        if connecting { return TextCatalog.string("dashboard_status_spoken_connecting") }
        return lastSeen.map { TextCatalog.string("dashboard_status_spoken_disconnected_seen", $0) }
            ?? TextCatalog.string("dashboard_status_spoken_disconnected")
    }

    /// While connecting: the connection state's word (DashboardWords.connectingText, whose spinner the view draws).
    public static var connecting: String { TextCatalog.string("ble_status_connecting") }

    /// Connected but switched off and only answering (ScooterOffWords): the line, its short rung, and as spoken.
    public static var scooterOffRungs: [String] {
        [TextCatalog.string("dashboard_status_scooter_off"), TextCatalog.string("dashboard_status_scooter_off_short")]
    }
    public static var scooterOffSpoken: String { TextCatalog.string("dashboard_status_spoken_scooter_off") }

    /// The first rung that fits `room`, as Ui.statusRungs shows it; the last rung when none does (the line clips).
    public static func first(_ rungs: [String], room: Float, width: (String) -> Float) -> String {
        for rung in rungs where width(rung) <= room { return rung }
        return rungs.last ?? ""
    }
}

/// Clean's charge quick actions: Charge done by, Charge done time, Charge on/off (timed_charging) and Charge start.
public enum HomeChargeQuick {
    public enum Kind: Sendable { case doneBy, doneTime, manual, startTime }

    /// QuickAccessGrid's ids for the four.
    public static func kind(_ id: String) -> Kind? {
        switch id {
        case "charge_done_by": return .doneBy
        case "charge_done_time": return .doneTime
        case "feature:timed_charging": return .manual
        case "feature:charge_start": return .startTime
        default: return nil
        }
    }

    /// What the actions read of the schedule (ChargeScheduleController.View): the blocked reasons are its English ids.
    public struct Plan: Equatable, Sendable {
        public var doneByEnabled = false, busy = false
        public var doneByBlockedReason: String?, timeBlockedReason: String?
        public var manualBlockedReason: String?, manualTimeBlockedReason: String?
        /// Charge on/off's switch, Charge done time's minute of the day, the armed plan's deadline and the two start times
        /// (wall ms, 0 for none): what the actions' spoken states read.
        public var manualEnabled = false
        public var doneByMinuteOfDay = 0
        public var doneByWallMs: Int64 = 0, manualStartWallMs: Int64 = 0, startWallMs: Int64 = 0
        public init(doneByEnabled: Bool = false, busy: Bool = false, doneByBlockedReason: String? = nil, timeBlockedReason: String? = nil,
                    manualBlockedReason: String? = nil, manualTimeBlockedReason: String? = nil, manualEnabled: Bool = false,
                    doneByMinuteOfDay: Int = 0, doneByWallMs: Int64 = 0, manualStartWallMs: Int64 = 0, startWallMs: Int64 = 0) {
            self.doneByEnabled = doneByEnabled; self.busy = busy
            self.doneByBlockedReason = doneByBlockedReason; self.timeBlockedReason = timeBlockedReason
            self.manualBlockedReason = manualBlockedReason; self.manualTimeBlockedReason = manualTimeBlockedReason
            self.manualEnabled = manualEnabled; self.doneByMinuteOfDay = doneByMinuteOfDay
            self.doneByWallMs = doneByWallMs; self.manualStartWallMs = manualStartWallMs; self.startWallMs = startWallMs
        }
        public init(_ v: ChargeScheduleController.View) {
            self.init(doneByEnabled: v.doneByEnabled, busy: v.busy, doneByBlockedReason: v.doneByBlockedReason,
                      timeBlockedReason: v.timeBlockedReason, manualBlockedReason: v.manualBlockedReason,
                      manualTimeBlockedReason: v.manualTimeBlockedReason, manualEnabled: v.manualEnabled,
                      doneByMinuteOfDay: v.doneByMinuteOfDay, doneByWallMs: v.doneByWallMs, manualStartWallMs: v.manualStartWallMs,
                      startWallMs: v.startWallMs)
        }
    }

    /// QuickAccessGrid's chargeBlocked: why the action can't act now (shown words), or nil. No schedule (no scooter
    /// chosen): Charge done time says Select a scooter first, the others Connect a charger first. An armed Charge done
    /// by keeps its own off action (only offline or a change in flight block it); a measuring window opens its own
    /// choice, so nothing blocks it.
    public static func blocked(_ kind: Kind, plan: Plan?, live: Bool, measuring: Bool) -> String? {
        guard let plan else {
            return TextCatalog.string(kind == .doneTime ? "dashboard_model_tile_select_scooter" : "common_connect_charger_first")
        }
        let reason: String?
        switch kind {
        case .doneTime: reason = plan.timeBlockedReason
        case .doneBy: reason = plan.doneByBlockedReason
        case .startTime: reason = plan.manualTimeBlockedReason
        case .manual: reason = plan.manualBlockedReason
        }
        var shown: String? = ChargeScheduleController.reasonText(reason)
        if kind == .doneBy && plan.doneByEnabled {
            shown = !live ? TextCatalog.string("dashboard_model_tile_connect_scooter")
                : plan.busy ? TextCatalog.string("common_wait_current_change") : nil
        }
        if kind == .doneBy && measuring { shown = nil }
        return shown
    }

    /// The action's featureLive: Charge done time works offline (Volt's own setting); the others need the link. Both
    /// only while nothing blocks them. Nil without a schedule (the grid leaves the tile as it was).
    public static func available(_ kind: Kind, plan: Plan?, live: Bool, measuring: Bool) -> Bool? {
        guard plan != nil else { return nil }
        return (kind == .doneTime || live) && blocked(kind, plan: plan, live: live, measuring: measuring) == nil
    }

    /// QuickAccessGrid's alpha for a charge action: 65% whenever it isn't featureLive (no schedule, blocked, or offline
    /// for the three that need the link). Charge done by's own look (QuickActionLayout.schedule) says the same.
    public static func dimmed(_ kind: Kind, plan: Plan?, live: Bool, measuring: Bool) -> Bool {
        available(kind, plan: plan, live: live, measuring: measuring) != true
    }

    /// QuickAccessGrid's state words for a charge action (spoken after its name): Charge done by "Updating…",
    /// "Measuring", "On • 7:30 AM" or Off; Charge done time its time; Charge on/off On or Off, with " • 11:00 PM" while
    /// on with a start; Charge start its time or Not scheduled. No schedule: "—" for the two Charge done ones, nil else.
    /// `clock` shows a wall time (ms), `minuteClock` a minute of the day, both in Settings' time format.
    public static func stateWords(_ kind: Kind, plan: Plan?, measuring: Bool, clock: (Int64) -> String, minuteClock: (Int) -> String) -> String? {
        let off = TextCatalog.string("common_off")
        guard let plan else { return kind == .doneBy || kind == .doneTime ? "—" : nil }
        let updating = TextCatalog.string("dashboard_model_tile_updating")
        switch kind {
        case .doneBy, .doneTime:
            let time = minuteClock(plan.doneByMinuteOfDay)
            let active = plan.doneByWallMs > 0 ? clock(plan.doneByWallMs) : time
            if plan.busy { return updating }
            if kind == .doneTime { return time }
            if measuring { return TextCatalog.string("dashboard_model_tile_measuring") }
            return plan.doneByEnabled ? TextCatalog.string("dashboard_model_tile_on_at", active) : off
        case .manual:
            if plan.busy { return updating }
            var words = plan.manualEnabled ? TextCatalog.string("common_on") : off
            if plan.manualEnabled && plan.startWallMs > 0 { words += TextCatalog.string("dashboard_model_tile_at_time", clock(plan.startWallMs)) }
            return words
        case .startTime:
            if plan.busy { return updating }
            return plan.manualStartWallMs > 0 ? clock(plan.manualStartWallMs) : TextCatalog.string("dashboard_model_tile_not_scheduled")
        }
    }

    /// Clean's round circle: Charge done by shows its armed plan (filled while armed), dimmed while blocked or offline
    /// (QuickActionLayout.schedule). The others keep the plain circle (nil), and so does Charge done by with no schedule.
    public static func look(_ kind: Kind, plan: Plan?, live: Bool, measuring: Bool) -> QuickActionLayout.State? {
        guard kind == .doneBy, let plan, let ok = available(kind, plan: plan, live: live, measuring: measuring) else { return nil }
        return QuickActionLayout.schedule(armed: plan.doneByEnabled, live: ok)
    }
}

extension HomeQuickActions {
    /// QuickAccessGrid.roundGlyph: a round action drawn with the speedometer that is not Ride gets the speedometer with
    /// the max marker (Cruise control's circle), so Ride and Cruise never share one symbol.
    public static func roundGlyph(_ id: String, _ icon: String) -> String {
        icon == "speed" && id != riding ? "speed_max" : icon
    }
}

/// LockThumbInk: the lock switch's thumb and the padlock on it, as roles of the theme's colours.
public enum LockThumbInk {
    public enum Thumb: Equatable, Sendable { case dim, accent, text, white }
    public enum Glyph: Equatable, Sendable { case surface, onAccent, background }

    /// The thumb's fill: unavailable, the dim colour; unlocked, the accent; locked, white on the dark theme and the text
    /// colour on the light one.
    public static func thumb(available: Bool, locked: Bool, dark: Bool) -> Thumb {
        if !available { return .dim }
        if !locked { return .accent }
        return dark ? .white : .text
    }

    /// The padlock (and the spinner in its place while a change waits).
    public static func glyph(available: Bool, locked: Bool, dark: Bool) -> Glyph {
        if !available { return .surface }
        if !locked { return .onAccent }
        return dark ? .background : .surface
    }

    /// LockThumbInk.UNLOCKED_WORD_LIGHT: the light theme's Unlocked word (and its arrow), a deeper red than the danger
    /// colour, which on the pink unlocked track read about 3.4:1. This one keeps 4.5:1 or more anywhere on it (#965).
    public static let unlockedWordLight: UInt32 = 0x941216

    /// LockThumbInk.unlockedWord: the words on an unlocked switch (the Unlock action, the compact bar's Unlocked, its
    /// arrow): red, at 4.5:1 or more against the unlocked track's tint. Dark: the accent's small-text colour.
    public static func unlockedWord(dark: Bool, accentText: UInt32) -> UInt32 { dark ? accentText : unlockedWordLight }
}

/// The Home lock bar's measures (CleanHomeScreen.lockHeight, MainActivity.LockControl).
public enum HomeLockBarFit {
    /// The bar's height (dp): one row of the widget dashboard's grid, 64 dp grown with large text (never shrunk), less
    /// its 10 dp gap. `scale`: Volt's text size times the system's text scale.
    public static func heightDp(scale: Float) -> Float {
        let grown: Float = (64 * max(1, scale)).rounded()
        return grown - 10
    }
    /// The thumb's largest diameter and its inset (dp): LockSliderGeometry(width, height, 58 dp, 5 dp).
    public static let maxDiameterDp: Float = 58, insetDp: Float = 5
    /// The arrow: 12 dp, its centre 10 dp past the thumb's edge, on the side the thumb slides to.
    public static let arrowDp: Float = 12, arrowGapDp: Float = 10
    /// The word lane's far padding, and the arrow's lane (or the gap without it), beside the thumb.
    public static let farPaddingDp: Float = 18, arrowLaneDp: Float = 18, plainLaneDp: Float = 4
    /// The state word: 15 sp semibold, 13 sp where 15 doesn't fit the lane.
    public static let wordSp: Float = 15, smallWordSp: Float = 13
}

/// The parked battery card's photo (TopArea's parked measures): the mock-up's 144 dp picture right of the words on the
/// 344 dp phone, growing with the card, while the words keep their room.
public enum ParkedCardFit {
    public static let photoDp = 144, wordsDp = 120, photoMinDp = 64, photoGapDp = 10
    public static let baseContentDp: Float = 280, baseHeightDp: Float = 280, maxGrowth: Float = 1.3

    /// TopArea.parkedGrowth: how far the card grew in both directions from the 344 dp phone, 1 to 1.3.
    public static func growth(contentDp: Float, cardDp: Float) -> Float {
        if contentDp.isNaN || cardDp.isNaN { return 1 }
        let grown: Float = min(contentDp / baseContentDp, cardDp / baseHeightDp)
        return max(1, min(maxGrowth, grown))
    }

    /// TopArea.parkedTextGrowth: large text is large already, so it grows only as far as 1x text grows at most.
    public static func textGrowth(contentDp: Float, cardDp: Float, textScale: Float) -> Float {
        let scale: Float = textScale.isNaN ? 1 : max(1, textScale)
        return max(1, min(growth(contentDp: contentDp, cardDp: cardDp), maxGrowth / scale))
    }

    /// TopArea.parkedSmallGrowth: the label, range line and readings grow half as much.
    public static func smallGrowth(_ g: Float) -> Float { 1 + (max(1, g) - 1) / 2 }

    /// TopArea.parkedPhotoDp: the photo's side (dp), 0 when under 64 dp (no photo). `wordsDp`: the range line's width.
    public static func photoSideDp(contentDp: Float, cardDp: Float, textScale: Float, textGrowth: Float, wordsDp: Float) -> Int {
        let scale: Float = textScale.isNaN ? 1 : max(1, textScale)
        let g: Float = textGrowth.isNaN ? 1 : max(1, min(maxGrowth, textGrowth))
        let measured: Float = wordsDp.isNaN ? 0 : wordsDp
        let words: Float = max(Float(ParkedCardFit.wordsDp) * scale * g, measured)
        let grownSide: Float = Float(photoDp) * growth(contentDp: contentDp, cardDp: cardDp) + 1e-3
        let roomSide: Float = contentDp - Float(photoGapDp) - words
        let side = Int(min(grownSide, roomSide).rounded(.down))
        return side >= photoMinDp ? side : 0
    }

    /// TopArea.parkedPhotoHeight: the words' row height at least, growing into the spare height up to the side.
    public static func photoHeight(row: Int, spare: Int, side: Int) -> Int {
        max(max(0, row), min(side, max(0, row) + max(0, spare)))
    }
}

/// ScooterPhotos: each bundled photo's file (Android's res/drawable-nodpi, shared with the iPhone app) by photo key
/// (ModelRegistry.photo). Models whose catalog pictures are the same image share its file.
public enum ScooterPhotoFiles {
    public static func file(_ key: String) -> String? {
        switch key {
        case "ut5max": return "ut5max"
        // The catalog pictures the UT5 Ultra with the NT3 Max's image; it shows its own family's UT5 Ultra X photo instead.
        case "ut5ultrax", "ut5ultra": return "ut5ultrax"
        case "e20lite": return "e20lite"
        case "e25go": return "e25go"
        case "e60pro", "e45pro": return "e60pro"
        case "easyride20": return "easyride20"
        case "easyride25pro": return "easyride25pro"
        case "g5", "g5max", "g5pro": return "g5"
        case "gt3max", "gt3", "gt3pro": return "gt3max"
        case "gt5max": return "gt5max"
        case "gt5pro": return "gt5pro"
        case "k100": return "k100"
        case "k100max": return "k100max"
        case "k100pro": return "k100pro"
        case "n65i", "v60ipro": return "n65i"
        case "n65iii": return "n65iii"
        case "nt3max", "s2_26142", "s60": return "nt3max"
        case "nt5max": return "nt5max"
        case "nt5maxplus": return "nt5maxplus"
        case "nt5ultra": return "nt5ultra"
        case "nt5ultrax": return "nt5ultrax"
        case "s2": return "s2"
        case "s40": return "s40"
        case "st3pro", "st3": return "st3pro"
        case "st5max": return "st5max"
        case "st5pro": return "st5pro"
        case "ut3max": return "ut3max"
        case "ut3pro": return "ut3pro"
        case "v25iproii": return "v25iproii"
        case "v25proseries": return "v25proseries"
        case "v25series": return "v25series"
        case "v3pro": return "v3pro"
        case "v40iproii": return "v40iproii"
        case "v40series": return "v40series"
        case "v45i": return "v45i"
        case "v50ipro": return "v50ipro"
        case "v50iproii": return "v50iproii"
        case "xt5max": return "xt5max"
        case "xt5pro": return "xt5pro"
        case "xt5ultra": return "xt5ultra"
        default: return nil
        }
    }

    /// The photo's file for a scooter (nil: none; the card lays out without it).
    public static func file(for d: DeviceDescriptor?) -> String? { file(ModelRegistry.photo(d)) }
}

/// HomeMoment.choose: what Clean Home's top area shows. Charging wins while its switch is on (home_moment_charging),
/// then the ride being recorded while its switch is on (home_moment_recording), then Just back for the ride just saved
/// (within an hour, unless dismissed; while home_moment_ride is on), else the battery card.
public enum HomeMoment {
    public enum Moment: Equatable, Sendable { case parked, charging, justBack, recording }
    public static let justBackMs: Int64 = 60 * 60 * 1000

    public static func choose(chargingOn: Bool, charging: Bool, recordingOn: Bool, rideOn: Bool, recording: Bool,
                              lastRideId: String?, lastRideEndWall: Int64, dismissedId: String?, now: Int64) -> Moment {
        if chargingOn && charging { return .charging }
        if recordingOn && recording { return .recording }
        if rideOn && !recording, let lastRideId, !lastRideId.isEmpty, lastRideId != dismissedId,
           lastRideEndWall > 0, max(0, now - lastRideEndWall) < justBackMs { return .justBack }
        return .parked
    }

    /// HomeMoment.HANDOFF_MS: how long the recording moment may stay after its ride stopped while Home reads the ride
    /// just saved.
    public static let handoffMs: Int64 = 5_000

    /// HomeMoment.holdRecording: the recording moment stays a moment longer after its ride stopped, so Home goes straight
    /// to Just back for the ride just saved, never the battery card (or an older ride's Just back) in between. True while
    /// the moment shows the ride that ended (endedRide), the ride Home found is not yet that one, the next moment is not
    /// charging, and under handoffMs has passed since the stop itself (sinceStopMs, -1 for none).
    public static func holdRecording(shown: Moment, next: Moment, endedRide: String?, foundRide: String?, sinceStopMs: Int64) -> Bool {
        guard shown == .recording, next != .charging, next != .recording, let endedRide else { return false }
        return endedRide != foundRide && sinceStopMs >= 0 && sinceStopMs < handoffMs
    }

    /// HomeMoment.RIDES_RECHECK_MS: how often Home looks for a newer finished ride while nothing says one may have ended.
    public static let ridesRecheckMs: Int64 = 30_000

    /// HomeMoment.lookAgain: on the first look (lastLook < 0), when recording started or stopped since, or once
    /// ridesRecheckMs passed (a clock gone back counts too). Monotonic ms.
    public static func lookAgain(lastLook: Int64, now: Int64, recordingChanged: Bool) -> Bool {
        lastLook < 0 || recordingChanged || now - lastLook >= ridesRecheckMs || now < lastLook
    }

    /// HomeMoment.minutesAgo: whole minutes since the ride ended (0 for a future end).
    public static func minutesAgo(lastRideEndWall: Int64, now: Int64) -> Int64 { max(0, now - lastRideEndWall) / 60_000 }
}

/// The connection details the status line opens (MainActivity.showConnectionDetails): the state word and its tone, and
/// the sheet's main action.
public enum ConnectionDetails {
    /// The link as the sheet sees it.
    public enum Link: Equatable, Sendable {
        case noPermission, starting, ready, retrying, searching, checkingOwner, connecting, bluetoothOff, notConnected
    }
    public enum Tone: Equatable, Sendable { case dim, muted, ok, orange }
    public enum Action: Equatable, Sendable { case disconnect, allowBluetooth, turnOnBluetooth, addScooter, connect }

    /// The state row's word and colour.
    public static func state(_ link: Link, simulated: Bool, scooterOff: Bool) -> (word: String, tone: Tone) {
        switch link {
        case .noPermission: return (TextCatalog.string("main_connection_no_permission"), .dim)
        case .starting: return (TextCatalog.string("main_connection_starting"), .muted)
        case .ready where scooterOff: return (TextCatalog.string("ble_status_scooter_off"), .orange)
        case .ready: return (TextCatalog.string(simulated ? "main_connection_simulated" : "ble_status_connected"), .ok)
        case .retrying: return (TextCatalog.string("main_connection_retrying"), .orange)
        case .searching: return (TextCatalog.string("ble_status_searching"), .orange)
        case .checkingOwner: return (TextCatalog.string("ble_status_checking_owner"), .orange)
        case .connecting: return (TextCatalog.string("ble_status_connecting"), .orange)
        case .bluetoothOff: return (TextCatalog.string("ble_bluetooth_off"), .dim)
        case .notConnected: return (TextCatalog.string("ble_status_not_connected"), .dim)
        }
    }

    /// Whether the link is up or on its way (the sheet's Disconnect).
    public static func active(_ link: Link) -> Bool {
        switch link {
        case .ready, .retrying, .searching, .checkingOwner, .connecting: return true
        default: return false
        }
    }

    /// The main action: Disconnect while active; else Allow (permission), Turn on Bluetooth, Add scooter (no scooter
    /// saved, not simulating) or Connect.
    public static func action(_ link: Link, savedScooter: Bool, simulated: Bool) -> Action {
        if active(link) { return .disconnect }
        if link == .noPermission { return .allowBluetooth }
        if link == .bluetoothOff { return .turnOnBluetooth }
        if !savedScooter && !simulated { return .addScooter }
        return .connect
    }

    public static func title(_ action: Action) -> String {
        switch action {
        case .disconnect: return TextCatalog.string("main_action_disconnect")
        case .allowBluetooth: return TextCatalog.string("main_action_allow_nearby")
        case .turnOnBluetooth: return TextCatalog.string("main_connection_turn_on_bluetooth")
        case .addScooter: return TextCatalog.string("main_connection_add_scooter")
        case .connect: return TextCatalog.string("main_action_connect")
        }
    }
}
