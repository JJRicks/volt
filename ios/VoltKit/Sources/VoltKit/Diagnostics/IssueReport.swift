// IssueReport.java: Service › Report an issue: an email draft to Volt's report address for the owner to fill in. It
// carries only what helps reproduce a problem: Volt's version, the phone's system version and model, and the selected
// scooter's model name when Volt knows it. Never a serial, address, owner key, PIN or name. Fixed English, whatever
// language Volt shows (the developer's inbox). Where Android writes "Android 15 (API 35) · Pixel 8", the iPhone writes
// "iOS 26.0 · iPhone16,1".
import Foundation

public enum IssueReport {
    public static func subject(_ appVersion: String) -> String { "Volt issue report · Volt " + appVersion }

    /// Charge history & recordings › Email to Volt: a fixed English subject naming Volt's version and the model.
    public static func chargeRecordingsSubject(_ appVersion: String, _ scooterModel: String?) -> String {
        "Volt charge recordings · Volt " + appVersion + (scooterModel.map { $0.isEmpty ? "" : " · " + $0 } ?? "")
    }
    /// Its body (MainActivity.openChargeEmail): Volt's version, then the model's line when there is one.
    public static func chargeRecordingsBody(_ appVersion: String, _ scooterModel: String) -> String {
        version(appVersion) + (scooterModel.isEmpty ? "" : "\n" + scooterModel) + "\n"
    }

    /// "Volt <version>", as each email's body names it.
    static func version(_ appVersion: String) -> String { "Volt " + appVersion }

    /// The system line in Android's place: "iOS <version> · <model identifier>".
    public static func system(iosVersion: String, phone: String) -> String {
        "iOS " + iosVersion + " · " + phone.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// scooterModel is the selected scooter's model line with its ID ("NT5 Max · 25431"; "" when none is known).
    public static func body(appVersion: String, iosVersion: String, phone: String, scooterModel: String?, simulated: Bool) -> String {
        var out = "What happened, and what did you expect instead?\n\n\n\n"
        out += version(appVersion) + " · " + system(iosVersion: iosVersion, phone: phone)
        if let scooterModel, !scooterModel.isEmpty { out += "\nScooter: " + scooterModel + (simulated ? " (simulated)" : "") }
        return out + "\n"
    }

    /// Report a translation error: language is the tag Volt shows ("es", "en"), or "" when unknown.
    public static func translationSubject(_ language: String?) -> String { "Volt translation error (" + tagOrUnknown(language) + ")" }

    public static func translationBody(appVersion: String, iosVersion: String, language: String?, beta: Bool, systemDefault: Bool) -> String {
        var out = version(appVersion) + " · iOS " + iosVersion + "\n"
        out += "App language: " + tagOrUnknown(language)
        if beta { out += ", beta" }
        if systemDefault { out += " (System default)" }
        out += "\n\nWhich screen?\n\n\nWhat does it say now?\n\n\nWhat should it say?\n\n"
        return out
    }

    public static func languageRequestSubject() -> String { "Volt language request" }

    public static func languageRequestBody(appVersion: String, phoneLanguage: String?) -> String {
        version(appVersion) + "\nPhone language: " + tagOrUnknown(phoneLanguage)
            + "\n\nWhich language would you like Volt in?\n\n\nCould you help check a translation into it?\n\n"
    }

    static func tagOrUnknown(_ tag: String?) -> String {
        let t = tag?.trimmingCharacters(in: .whitespaces) ?? ""
        return t.isEmpty ? "unknown" : t
    }
}

/// ReportInvite.java's address and answer rules (the offer itself and its report body come with the compatibility
/// check). One constant for every report Volt drafts.
public enum ReportInvite {
    public static let ADDRESS = "volt-reports@jjricks.com"
    /// Settings key prefix, one answer per Model ID: "never", "sent" or "later:<wall ms>".
    public static let PREFIX = "report_invite_"
    /// Not now asks again after three days.
    public static let LATER_MS: Int64 = 3 * 24 * 60 * 60 * 1000
    /// Scooters report only a numeric Model ID, so the email asks the owner for the name they know it by.
    public static let NAME_PROMPT = "Scooter model, as the NAVEE app or the scooter's label shows it (optional): "

    /// Whether a stored answer still lets Volt ask; an unreadable answer never nags.
    public static func due(_ stored: String?, nowMs: Int64) -> Bool {
        guard let stored, !stored.isEmpty else { return true }
        guard stored.hasPrefix("later:"), let at = Int64(stored.dropFirst(6)) else { return false }
        // A value no clock could have written (a damaged or hand-made backup) never traps: it is due.
        let (since, overflow) = nowMs.subtractingReportingOverflow(at)
        return overflow || since >= LATER_MS
    }
    public static func later(_ nowMs: Int64) -> String { "later:" + String(nowMs) }
    public static func subject(_ model: String?) -> String { "Volt compatibility report · Model " + ((model ?? "").isEmpty ? "unknown" : model!) }
}
