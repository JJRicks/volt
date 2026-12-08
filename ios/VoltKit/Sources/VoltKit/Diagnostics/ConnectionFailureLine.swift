// A connection failure's line in the connection activity (BleController.failed → notice(shown, logged) → event): the
// failure's words in English, in the drop form Android shows (ProximityFollowUp.dropNotice: "· retrying", "· change
// cancelled", "· change not confirmed", "· reconnecting to confirm"), with the platform's code in brackets when there is
// one. Data › Diagnostics lists the line, and the Couldn't connect report shares it when ConnectionReport.SAFE lets it
// through, as on Android. English in every language, as BleController's event log is.
import Foundation

public enum ConnectionFailureLine {
    /// The catalog key of a link's ending as the transport reports it (BleController.failed's Msg for that reason).
    public static func key(_ reason: ConnectionEventLog.Reason) -> String {
        switch reason {
        // connectGatt threw, discoverServices or the notification setup failed: "Connection failed".
        case .CONNECT_FAILED, .SERVICE_DISCOVERY_FAILED, .NOTIFICATION_FAILED: return "ble_failed_connection"
        case .WRITE_FAILED, .WRITE_TIMEOUT: return "ble_failed_send"
        case .CONNECT_TIMEOUT: return "ble_failed_timed_out"
        case .READ_TIMEOUT: return "ble_failed_signal_lost"
        case .COMMAND_CONFIRMATION_TIMEOUT: return "ble_failed_not_confirmed"
        default: return "ble_failed_connection_lost"
        }
    }

    /// The line for a failure whose English words are `english`.
    /// - Parameters:
    ///   - change: the change in flight when the link ended (Session.failedChange), nil for none.
    ///   - reconnect: Volt reconnects by itself (BleController.failed's `reconnect`).
    ///   - nativeDrop: the link ended on the platform's own disconnect (NATIVE_DISCONNECT).
    ///   - code: the platform's code, -1 without one (BleController: `code==-1?shown:shown+" ("+code+")"`).
    public static func line(_ english: String, change: Session.FailedChange? = nil, reconnect: Bool, nativeDrop: Bool = false,
                            code: Int = -1) -> String {
        var shown: String
        if let change, change.kind == .release, change.sent {
            // A sent release is never "cancelled": it reads like an unchecked proximity change.
            shown = english + suffix("ble_drop_not_confirmed", english)
        } else {
            // A sent proximity change is rechecked after the reconnect (ProximityFollowUp.afterDrop gives a recheck).
            let rechecking = reconnect && change.map { ProximityFollowUp.unconfirmedOnDrop(key: $0.feature, sent: $0.sent, guided: $0.guided) } == true
            let notice = ProximityFollowUp.dropNotice(text: english, pending: change != nil, key: change?.feature, sent: change?.sent ?? false,
                                                      guided: change?.guided ?? false, reconnecting: rechecking, nativeDrop: nativeDrop,
                                                      retrying: reconnect)
            shown = render(notice)
        }
        if code != -1 { shown += " (" + String(code) + ")" }
        return shown
    }

    /// A drop notice in English (ConnectionText.drop's forms).
    static func render(_ notice: ProximityFollowUp.DropNotice) -> String {
        switch notice.form {
        case .plain: return notice.text
        case .native: return TextCatalog.render("ble_drop_native", language: "en")
        default: return TextCatalog.render(notice.form.textKey!, language: "en", args: [.text(notice.text)])
        }
    }

    private static func suffix(_ key: String, _ english: String) -> String {
        String(TextCatalog.render(key, language: "en", args: [.text(english)]).dropFirst(english.count))
    }
}
