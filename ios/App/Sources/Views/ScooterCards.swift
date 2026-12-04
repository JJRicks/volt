// My scooters' cards, as MoreScreen.refreshProfiles fills them, and the two buttons' actions (connectScooter,
// useScooter). Only the current card has the state line (the Current pill and Connected / Connecting… / Offline, or a
// held release on any card it holds) and Connect, Disconnect or Cancel, which act in place; every other card has "Use
// this scooter", which selects it without connecting and stays on the page. Under the model, "Last connected 5 minutes
// ago" while the card isn't connected.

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

    /// MoreScreen.refreshProfiles for one card. `phase` is this scooter's connection's phase when it has one.
    static func make(selected: Bool, phase: ScooterConnection.Phase?, held: Bool, modelName: String,
                     lastConnectedMs: Int64?, nowMs: Int64, zone: TimeZone = .current,
                     locale: Locale = AppSettingsState.displayLocale) -> ScooterCardState {
        let connected = selected && phase == .ready
        let connecting = selected && !connected && phase.map { !AppModel.disconnected($0) } == true
        let held = !connected && !connecting && held
        let status = connected ? TextCatalog.string("more_scooters_connected")
            : connecting ? TextCatalog.string("more_connecting")
            : held ? TextCatalog.string("ble_release_held") : TextCatalog.string("more_scooters_offline")
        let model = modelName.isEmpty ? TextCatalog.string("more_scooters_model_unknown") : modelName
        var last: String?
        if let ms = lastConnectedMs, ms > 0, DisplayTime.shows(ms), !connected {
            last = TextCatalog.string("more_scooters_last_connected", relative(wallMs: ms, nowMs: nowMs, zone: zone, locale: locale))
        }
        let action = connected ? TextCatalog.string("more_scooters_disconnect")
            : connecting ? TextCatalog.string("common_cancel") : TextCatalog.string("more_connect")
        return ScooterCardState(current: selected, stateLine: ReleaseHolds.cardLine(current: selected, held: held),
                                status: status, model: model, lastConnected: last, action: action)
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

    /// "5 minutes ago". Foundation says "in 0 minutes" for zero, so zero takes the plural form of two with its number
    /// replaced (Android's ICU says "0 minutes ago").
    private static func minutesAgo(_ count: Int, _ words: RelativeDateTimeFormatter, _ locale: Locale) -> String {
        guard count == 0 else { return words.localizedString(from: DateComponents(minute: -count)) }
        let numbers = NumberFormatter()
        numbers.locale = locale
        let two = numbers.string(from: 2) ?? "2", zero = numbers.string(from: 0) ?? "0"
        return words.localizedString(from: DateComponents(minute: -2)).replacingOccurrences(of: two, with: zero)
    }
}

extension AppModel {
    /// The card's state for a saved scooter: its connection's phase when the connection is this scooter's (a simulation
    /// is no saved scooter's), its held release (ReleaseHolds), and its last connection from the last-known readings'
    /// capture time.
    func cardState(_ id: UUID, now: Date = Date()) -> ScooterCardState? {
        guard let saved = store.scooter(id) else { return nil }
        let phase = connection.flatMap { !$0.isSimulated && $0.scooterID == id ? $0.phase : nil }
        let last = LastKnownStore(defaults: settings).load(id)?.capturedWallMs
        return ScooterCardState.make(selected: activeScooter?.id == id, phase: phase, held: releaseHeld(id), modelName: saved.modelName,
                                     lastConnectedMs: last, nowMs: DisplayTime.wallMs(now) ?? 0)
    }

    /// MoreScreen.connectScooter: only the current card's button, in place. Connected or connecting, it disconnects
    /// (Cancel); otherwise it connects. A recording (or the ride library starting) refuses it with its words.
    func connectScooterInPlace(_ id: UUID) {
        if refuseScooterChange() { return }
        guard store.scooter(id) != nil, activeScooter?.id == id else { objectWillChange.send(); return }
        if let c = connection, !c.isSimulated, c.scooterID == id, !AppModel.disconnected(c.phase) { disconnect(); return }
        if connection?.isSimulated == true { disconnect() }
        _ = connect(id)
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
