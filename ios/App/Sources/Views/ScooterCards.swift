// My scooters' cards, as MoreScreen.refreshProfiles fills them, and the two buttons' actions (connectScooter,
// useScooter). Only the current card has the state line (the Current pill and Connected / Connecting… / Offline, or a
// held release on any card it holds) and Connect, Disconnect or Cancel, which act in place; every other card has "Use
// this scooter", which selects it without connecting and stays on the page. The model line ends " · Shared rider" for a
// shared rider's key. Under it, "Last connected 5 minutes ago" (the profile's lastConnected) while the card isn't
// connected, aging while the page is open (Android refreshes the page every second).
// A connection that can't go on isn't Connecting…: with Bluetooth off, refused or missing, or a stop that needs the
// owner (a refused key), the card keeps Connect and says why in its status, the words the iPhone's earlier card used
// (Android's card says Offline and posts the same words as a notice; a Connect tap here posts them too).

import Foundation
import VoltKit

struct ScooterCardState: Equatable {
    /// The Current pill (the selected scooter).
    let current: Bool
    /// The pill-and-status line: the current card, or a card a held release holds (ReleaseHolds.cardLine).
    let stateLine: Bool
    let status: String
    let model: String
    /// "Last connected …", nil when hidden (never connected, or connected now).
    let lastConnected: String?
    /// The current card's button: Connect, Disconnect or Cancel. Other cards show "Use this scooter" instead.
    let action: String
    /// The NAVEE account number row (AccountNumber): nil hides the row. Its text forms say "hidden"; only the row's Show
    /// and Copy read the digits.
    var account: AccountNumber.Shown? = nil

    /// MoreScreen.refreshProfiles for one card. `phase` is this scooter's connection's phase when it has one.
    /// `shared`: a shared rider's key (the profile's role 1).
    static func make(selected: Bool, phase: ScooterConnection.Phase?, held: Bool, modelName: String, shared: Bool = false,
                     lastConnectedMs: Int64?, nowMs: Int64, zone: TimeZone = .current,
                     locale: Locale = AppSettingsState.displayLocale) -> ScooterCardState {
        let connected = selected && phase == .ready
        let connecting = selected && !connected && phase.map(ScooterCardState.connecting) == true
        let held = !connected && !connecting && held
        let stopped = selected && !connected && !connecting ? phase.flatMap(ScooterCardState.cantGoOn) : nil
        let status = connected ? TextCatalog.string("more_scooters_connected")
            : connecting ? TextCatalog.string("more_connecting")
            : held ? TextCatalog.string("ble_release_held") : stopped ?? TextCatalog.string("more_scooters_offline")
        // MoreScreen.refreshProfiles: `if (item.role == 1) model += T.moreScootersSharedSuffix()`.
        let model = (modelName.isEmpty ? TextCatalog.string("more_scooters_model_unknown") : modelName)
            + (shared ? TextCatalog.string("more_scooters_shared_suffix") : "")
        var last: String?
        if let ms = lastConnectedMs, ms > 0, DisplayTime.shows(ms), !connected {
            last = TextCatalog.string("more_scooters_last_connected", relative(wallMs: ms, nowMs: nowMs, zone: zone, locale: locale))
        }
        let action = connected ? TextCatalog.string("more_scooters_disconnect")
            : connecting ? TextCatalog.string("common_cancel") : TextCatalog.string("more_connect")
        return ScooterCardState(current: selected, stateLine: ReleaseHolds.cardLine(current: selected, held: held),
                                status: status, model: model, lastConnected: last, action: action)
    }

    /// Android's BleController state isn't DISCONNECTED: on its way to a link. Waiting for Bluetooth counts only while
    /// Bluetooth may still come (its state not known yet); off, refused or missing, Android's connect never starts.
    static func connecting(_ phase: ScooterConnection.Phase) -> Bool {
        switch phase {
        case .idle, .closed, .stopped, .ready: return false
        case .waitingForBluetooth(let why): return why == .unknown || why == .ready
        default: return true
        }
    }

    /// The words for a connect waiting for Bluetooth that is off, refused or missing (cantGoOn's Bluetooth half), or nil.
    static func bluetoothWait(_ phase: ScooterConnection.Phase) -> String? {
        guard case .waitingForBluetooth = phase else { return nil }
        return cantGoOn(phase)
    }

    /// Why a connection can't go on, in the earlier card's words (ScooterRow.status): Bluetooth off, refused or missing,
    /// or a stop's reason; nil while it's merely offline or on its way.
    static func cantGoOn(_ phase: ScooterConnection.Phase) -> String? {
        switch phase {
        case .waitingForBluetooth where !connecting(phase): return ScooterRow.status(phase)
        case .stopped(let why): return why.isEmpty ? nil : why
        default: return nil
        }
    }

    /// DateUtils.getRelativeTimeSpanString(time, now, MINUTE_IN_MILLIS): minutes under an hour ("0 minutes ago" for
    /// under one), hours under a day, then "yesterday" or "3 days ago" by calendar days under a week, else the date
    /// with an abbreviated month and the year ("Nov 20, 2026"). A time ahead of now (a clock change) reads as now.
    static func relative(wallMs: Int64, nowMs: Int64, zone: TimeZone = .current, locale: Locale) -> String {
        let minute: Int64 = 60_000, hour = 60 * minute, day = 24 * hour
        let duration = max(0, nowMs - wallMs)
        let words = RelativeDateTimeFormatter()
        words.locale = locale
        words.unitsStyle = .full
        words.formattingContext = .middleOfSentence
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.locale = locale
        if duration < hour { return minutesAgo(Int(duration / minute), words, locale) }
        if duration < day { return words.localizedString(from: DateComponents(hour: -Int(duration / hour))) }
        let then = Date(timeIntervalSince1970: Double(wallMs) / 1000), now = Date(timeIntervalSince1970: Double(nowMs) / 1000)
        if duration < 7 * day {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: then), to: calendar.startOfDay(for: now)).day ?? 0
            words.dateTimeStyle = .named
            return words.localizedString(from: DateComponents(day: -max(1, days)))
        }
        let date = DateFormatter()
        date.locale = locale
        date.timeZone = zone
        date.setLocalizedDateFormatFromTemplate("yMMMd")
        return date.string(from: then)
    }

    /// "5 minutes ago". Foundation says "in 0 minutes" for zero, so zero is written with a count that takes zero's own
    /// plural form in that language, its number then replaced, as Android's ICU writes "0 minutes ago" (#761 r1 F06).
    static func minutesAgo(_ count: Int, _ words: RelativeDateTimeFormatter, _ locale: Locale) -> String {
        guard count == 0 else { return words.localizedString(from: DateComponents(minute: -count)) }
        let numbers = NumberFormatter()
        numbers.locale = locale
        let like = zeroLike(locale)
        let sample = numbers.string(from: NSNumber(value: like)) ?? String(like), zero = numbers.string(from: 0) ?? "0"
        return words.localizedString(from: DateComponents(minute: -like)).replacingOccurrences(of: sample, with: zero)
    }

    /// A count with zero's CLDR plural category: "one" in French and Brazilian Portuguese (0 minute, 0 minuto), "many" in
    /// Polish, Russian, Ukrainian and the other languages whose 5 takes zero's form (0 minut), "other" elsewhere (2).
    static func zeroLike(_ locale: Locale) -> Int {
        let language = locale.language.languageCode?.identifier ?? "en"
        let region = locale.region?.identifier
        if language == "fr" || (language == "pt" && region != "PT") { return 1 }
        if ["pl", "ru", "uk", "be", "cs", "sk", "hr", "sr", "bs"].contains(language) { return 5 }
        return 2
    }
}

extension AppModel {
    /// The card's state for a saved scooter: its connection's phase when the connection is this scooter's (a simulation
    /// is no saved scooter's), its held release (ReleaseHolds), its role, and its profile's last connection.
    func cardState(_ id: UUID, now: Date = Date()) -> ScooterCardState? {
        guard let saved = store.scooter(id) else { return nil }
        let phase = connection.flatMap { !$0.isSimulated && $0.scooterID == id ? $0.phase : nil }
        // The profile's lastConnected (MoreScreen :3352), which Clear history leaves and a restore brings. A scooter last
        // connected before the profile kept it takes its last-known readings' time once (#761 r2 F05).
        var last = AppBackupStorage.profileLastConnected(defaults: settings, id)
        if last == 0, let seen = LastKnownStore(defaults: settings).load(id)?.capturedWallMs, seen > 0 {
            AppBackupStorage.markConnected(defaults: settings, id, nowMs: seen)
            last = seen
        }
        var state = ScooterCardState.make(selected: activeScooter?.id == id, phase: phase, held: releaseHeld(id), modelName: saved.modelName,
                                          shared: AppBackupStorage.profileRole(defaults: settings, id) == 1,
                                          lastConnectedMs: last > 0 ? last : nil, nowMs: DisplayTime.wallMs(now) ?? 0)
        state.account = accountNumber(id)
        return state
    }

    /// MoreScreen.accountNumber: a saved scooter's NAVEE account number, or nil: none for a shared scooter (its key is
    /// the sharing owner's), a made key (its route word or its record) or a key no account sent. Never logged or kept.
    func accountNumber(_ id: UUID) -> AccountNumber.Shown? {
        let role = AppBackupStorage.profileRole(defaults: settings, id)
        guard role == 0 else { return nil }
        let record = NewOwnerKey.PrefRecords(Prefs(UserDefaultsPrefStorage(settings))).get(NewOwnerKey.key(id.uuidString))
        return AccountNumber.of(keys.keyText(for: id), role: role, keyRoute: AppBackupStorage.keyRoute(defaults: settings, id),
                                madeRecord: record)
    }

    /// MoreScreen.connectScooter: only the current card's button, in place. Connected or connecting, it disconnects
    /// (Cancel); otherwise it connects, a stopped connection starting again. With Bluetooth off, refused or missing it
    /// says so and the scooter stays wanted, so it connects when Bluetooth comes back: Android's connectLast keeps
    /// `wanted` and posts its Bluetooth notice, and STATE_ON connects again (#761 r3; #761 r2's F06 dropped the wait,
    /// the opposite). A recording (or the ride library starting) refuses it with its words.
    func connectScooterInPlace(_ id: UUID) {
        if refuseScooterChange() { return }
        guard store.scooter(id) != nil, activeScooter?.id == id else { objectWillChange.send(); return }
        if let c = connection, !c.isSimulated, c.scooterID == id {
            if c.phase == .ready || ScooterCardState.connecting(c.phase) { disconnect(); return }
            if let why = ScooterCardState.bluetoothWait(c.phase) { rides.notify(why); return }
        }
        if connection?.isSimulated == true { disconnect() }
        // A connect that meets Bluetooth off waits for it, with Android's notice.
        if let c = connect(id), let why = ScooterCardState.bluetoothWait(c.phase) { rides.notify(why) }
    }

    /// MoreScreen.useScooter: another scooter becomes the current one without connecting (selection works offline);
    /// the old link (or a simulation) ends first, and the page stays. Home then shows the new one offline.
    func useScooter(_ id: UUID) {
        if refuseScooterChange() { return }
        guard store.scooter(id) != nil, activeScooter?.id != id else { return }
        disconnect()
        dropConnection()
        select(id)
        showIdle(id)
    }
}
