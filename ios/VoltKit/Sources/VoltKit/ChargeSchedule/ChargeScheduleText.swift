// Port of ChargeScheduleText.java: display text for ChargeScheduleController's English ids, and the only place they
// become text. The controller keeps English where it is data: the View's blocked reasons and State.status, which it
// saves and compares. A screen passes a reason or a saved status through shown() just before showing it. A reason is
// matched only by its exact English: anything this does not know, including text already in the shown language, shows
// as it is.
import Foundation

public enum ChargeScheduleText {
    /// The keys whose English the controller uses as ids (Java's known()).
    static let known = ["common_wait_current_change", "charging_schedule_wait_test", "common_connect_charger_first",
                        "charging_schedule_disable_done_by", "charging_schedule_choose_scooter", "charging_schedule_connect_scooter",
                        "charging_schedule_not_on_model", "charging_schedule_turn_off_done_by", "charging_schedule_turn_off_scheduled",
                        "charging_schedule_wait_readings", "charging_schedule_at_limit"]

    private static func english(_ key: String, _ args: [TextArg] = []) -> String { TextCatalog.render(key, language: "en", args: args) }

    /// What the screen shows for a reason in the controller's English; nil stays nil.
    public static func shown(_ english: String?) -> String? {
        guard let english else { return nil }
        for key in known where Self.english(key) == english { return TextCatalog.string(key) }
        for reason in CapabilityResolver.Reason.allCases {
            let text = TextCatalog.withLanguage("en") { CapabilityResolver.text(reason) }
            if reason != .none && text == english { return CapabilityResolver.text(reason) }
        }
        let doneBy = Self.english("main_schedule_off_restore_done_by", [.text("")])
        let scheduled = Self.english("main_schedule_off_restore_scheduled", [.text("")])
        if english.hasPrefix(doneBy) {
            return TextCatalog.string("main_schedule_off_restore_done_by", shown(String(english.dropFirst(doneBy.count)))!)
        }
        if english.hasPrefix(scheduled) {
            return TextCatalog.string("main_schedule_off_restore_scheduled", shown(String(english.dropFirst(scheduled.count)))!)
        }
        for key in ["main_schedule_off_clock_done_by", "main_schedule_off_clock_scheduled", "main_schedule_off_start_done_by",
                    "main_schedule_off_start_scheduled"] where Self.english(key) == english { return TextCatalog.string(key) }
        return english
    }
}
