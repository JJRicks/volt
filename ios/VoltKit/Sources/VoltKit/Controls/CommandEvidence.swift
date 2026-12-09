// BleController's commandResults and their words for About › Connection activity (MoreScreen.commandEvidence): each
// control's latest result as Android's English token (an id, never shown as it is), in the order each control first had
// one (LinkedHashMap.put), and displayResult's words for it. The tokens and the order are Android's; reports stay English.
// A try's token (its last outcome's English text) shows in the compatibility card's words, where Android shows it as it is.

import Foundation

public enum CommandEvidence {
    // BleController's RESULT_ constants (the English ids).
    public static let confirmed = "Confirmed"
    public static let settingConfirmed = "Setting confirmed by readback; light output not measured"
    public static let clockAccepted = "Accepted; no clock readback available"
    public static let acceptedUnreadable = "Accepted; state not exposed by firmware"
    public static let notConfirmed = "Change not confirmed"
    public static let rejectedStart = "Rejected ("
    public static let cancelled = "Cancelled before sending"
    public static let guidedTest = "Guided test"

    /// The token a finished change leaves on its control, or nil where Android leaves none.
    /// - `timedOut`: the session ended this change for want of a confirmation (Session.fail(.changeNotConfirmed):
    ///   BleController.mutationTimeout); otherwise a not-confirmed change ended with its link (BleController.close).
    /// - `simulated`: the simulator records only a change that never confirms (slowSimulated's NEVER); its other
    ///   changes leave no result.
    public static func token(_ outcome: ChangeOutcome, timedOut: Bool, simulated: Bool) -> (key: String, token: String)? {
        if simulated {
            if case .notConfirmed(let f, _, _) = outcome, timedOut { return (f, notConfirmed) }
            return nil
        }
        switch outcome {
        // confirmMutation: the lights' own words for headlight and auto_sensor, Confirmed for every other.
        case .confirmed(let f, _): return (f, f == "headlight" || f == "auto_sensor" ? settingConfirmed : confirmed)
        case .clockAccepted: return ("clock_sync", clockAccepted)
        case .rejected(let f, let status): return (f, rejectedStart + String(status) + ")")
        case .acceptedUnreadable(let f): return (f, acceptedUnreadable)
        case .notConfirmed(let f, _, _):
            // mutationTimeout: not confirmed; close: ProximityFollowUp.closedResult for a sent change (no reconnect known here).
            if timedOut { return (f, notConfirmed) }
            return (f, closedToken(ProximityFollowUp.closedResult(key: f, sent: true, guided: false, reconnecting: false, nativeDrop: false), read: nil))
        // admitQueuedMutation's RESULT_CANCELLED; a queued change the link took is closedResult's "Cancelled before sending".
        case .cancelled(let f, _): return (f, cancelled)
        // A release's end is the Release flow's (its row is no control).
        case .release: return nil
        }
    }

    /// ProximityFollowUp.closedResult's English text.
    public static func closedToken(_ closed: ProximityFollowUp.Closed, read: Int?) -> String {
        switch closed {
        case .cancelledBeforeSending: return cancelled
        case .cancelledAfterDisconnection: return "Cancelled after disconnection"
        case .reconnecting: return "Sent; the connection dropped. Reconnecting to confirm"
        case .reconnectingNative: return "Sent; the scooter may have restarted Bluetooth. Reconnecting to confirm"
        case .notChecked: return "Not confirmed: disconnected before the scooter could be checked"
        }
    }

    /// ProximityFollowUp.Recheck.result's English text.
    public static func recheckToken(_ result: ProximityFollowUp.Result) -> String {
        switch result {
        case .confirmedAfterReconnect: return "Confirmed after the scooter reconnected"
        case .readsOther(let value): return "Not confirmed: after reconnecting the scooter reads " + (value == 1 ? "on" : "off")
        case .reconnectedWithoutReport: return "Not confirmed: the scooter reconnected without reporting proximity unlock"
        case .didNotReconnectInTime: return "Not confirmed: the scooter did not reconnect in time"
        case .disconnectedBeforeCheck: return "Not confirmed: disconnected before the scooter could be checked"
        }
    }

    /// BleController.displayResult: the catalogue's words for a known token, a try's outcome in the compatibility card's
    /// words (GuidedTest's compat_outcome_* keys, #1035 r1; Android shows it as it is), any other token as it is.
    public static func display(_ token: String) -> String {
        switch token {
        case confirmed: return ControlsText.resultConfirmed
        case settingConfirmed: return TextCatalog.string("ble_result_setting_confirmed")
        case clockAccepted: return TextCatalog.string("ble_result_clock_accepted")
        case acceptedUnreadable: return ControlsText.resultAcceptedUnreadable
        case notConfirmed: return ControlsText.resultNotConfirmed
        case cancelled: return ControlsText.resultCancelled
        case guidedTest: return TextCatalog.string("ble_result_guided_test")
        default:
            if let outcome = GuidedTest.Outcome.label(english: token) { return outcome }
            // REJECTED: "Rejected (" + the scooter's code + ")"; its words only when they print the token back exactly.
            guard token.hasPrefix(rejectedStart) else { return token }
            let code = String(token.dropFirst(rejectedStart.count).dropLast(token.hasSuffix(")") ? 1 : 0))
            let english = TextCatalog.withLanguage("en") { TextCatalog.string("ble_result_rejected", code) }
            return english == token ? TextCatalog.string("ble_result_rejected", code) : token
        }
    }

    /// MoreScreen.commandEvidence's result lines: clock_sync as the local clock sync, each other control by its name
    /// (a key the catalogue doesn't know is left out), or nothing when there is no result.
    public static func lines(_ results: [(key: String, token: String)]) -> [String] {
        var out: [String] = []
        for (key, token) in results {
            if key == "clock_sync" { out.append(TextCatalog.string("more_lab_evidence_clock", display(token))); continue }
            guard let name = name(key) else { continue }
            out.append(TextCatalog.string("more_lab_evidence_line", name, display(token)))
        }
        return out
    }

    /// A control's name in the current language (Android's feature.label(), a Msg resolved when shown): the catalogue's
    /// label is made once, so a light zone's pattern and colours (ScooterCommands.lights) are named again here from the
    /// zone's own name. nil: a key the catalogue doesn't know.
    static func name(_ key: String) -> String? {
        guard let feature = ScooterCommands.feature(key) else { return nil }
        if let name = ControlsText.featureLabels[key] { return name }
        for zone in ["line", "star"] where key.hasPrefix(zone + "_") {
            guard let lights = ControlsText.featureLabels[zone + "_lights"] else { break }
            switch key.dropFirst(zone.count + 1) {
            case "light": return lights
            case "pattern": return ControlsText.lightPattern(lights)
            case "color": return ControlsText.lightColor(lights)
            case "boost_color": return ControlsText.lightBoostColor(lights)
            default: break
            }
        }
        return feature.label
    }

    /// The dialog's Activity: the last 35 event lines, oldest first, as one block.
    public static let activityLines = 35
    public static func activity(_ events: [String]) -> [String] { Array(events.suffix(activityLines)) }
}

/// BleController's events and commandResults, kept for the app's life rather than one connection's (AppModel holds the
/// one record and gives it to each connection): a fresh connect (Find it nearby, setup or key flows, a restore, a
/// reconnect) keeps both. The events are one process-wide list (the last 180); the results are cleared only when a
/// connection to another scooter starts (loadResults) or simulation starts or stops (setSimulation).
public final class ConnectionActivityRecord {
    public private(set) var events = DiagnosticsEventLog()
    /// BleController.resultsProfileId: the scooter the results are about.
    public private(set) var resultsProfile: String?
    private var keys: [String] = []
    private var tokens: [String: String] = [:]

    public init() {}

    /// BleController.event: one line, "HH:mm:ss  text".
    public func event(_ text: String, wallMs: Int64, zone: TimeZone = .current) { events.add(text, wallMs: wallMs, zone: zone) }

    /// BleController.notice's line: a notice's catalogue words in English (ConnectionText.english), whatever the
    /// app's language, as every event line is.
    public func notice(_ key: String, wallMs: Int64, zone: TimeZone = .current) {
        event(TextCatalog.withLanguage("en") { TextCatalog.string(key) }, wallMs: wallMs, zone: zone)
    }

    /// commandResults: each control's latest token, in the order each control first had one.
    public var results: [(key: String, token: String)] { keys.compactMap { k in tokens[k].map { (k, $0) } } }

    /// BleController.result: a control's latest token (a re-put keeps the control's place).
    public func result(_ key: String, _ token: String) {
        if tokens[key] == nil { keys.append(key) }
        tokens[key] = token
    }

    /// BleController.loadResults: a connection to the same scooter keeps its results; another scooter starts clean.
    public func loadResults(_ profileId: String?) {
        if let profileId, profileId == resultsProfile { return }
        clearResults()
        resultsProfile = profileId
    }

    /// setSimulation's commandResults.clear(): simulation starting or stopping (the scooter they're about is kept).
    public func clearResults() {
        keys = []
        tokens = [:]
    }
}
