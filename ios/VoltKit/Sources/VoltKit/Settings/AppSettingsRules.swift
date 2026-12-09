// Settings' app-wide choices as Android has them (MoreScreen.preferences, textSize, units; MainActivity.darkTheme; Ui's
// text-size clamp; DisplayTime; Fmt.displayLocale; LanguagePicker, LanguageSheet and the generated AppLanguages table).
// Each is stored under Android's preference name with Android's values (PrefsRegistry.App), so a backup maps one to one.
// ios/Parity/settings-v1.json (tests/ParityExportSettings.java) holds the Java's answers, and SettingsParityTests replays them.
import Foundation

/// Settings › Appearance: Dark, Follow system, Light (MoreScreen.THEMES), stored as "theme" ("dark" by default).
public enum Appearance {
    public static let pref = PrefsRegistry.App.theme
    /// The stored values in the selector's order (MoreScreen.THEMES).
    public static let themes = ["dark", "system", "light"]
    public static let fallback = "dark"

    /// The choices' names, in the same order.
    public static var names: [String] {
        [TextCatalog.string("more_prefs_dark"), TextCatalog.string("more_prefs_follow_system"), TextCatalog.string("more_prefs_light")]
    }

    /// MoreScreen.themeIndex: the stored theme's place; a missing or unknown value is Dark's.
    public static func index(_ stored: String?) -> Int { themes.firstIndex(of: stored ?? fallback) ?? 0 }

    /// The Settings row's value ("Dark ›").
    public static func value(_ stored: String?) -> String { names[index(stored)] }

    /// MainActivity.darkTheme: "dark" (and a missing value, read as "dark") is dark, "system" follows the phone, and any
    /// other value is light. (Android's row names an unknown value Dark while the app draws it light; both are kept.)
    public static func isDark(_ stored: String?, systemDark: Bool) -> Bool {
        let theme = stored ?? fallback
        return theme == "dark" || (theme == "system" && systemDark)
    }

    /// The style Volt forces on its window: nil follows the phone, else dark (true) or light (false).
    public static func forced(_ stored: String?) -> Bool? {
        let theme = stored ?? fallback
        if theme == "system" { return nil }
        return theme == "dark"
    }
}

/// Settings › Text size (MoreScreen.textSize): 80% to 140% in 5% steps, stored as "text_scale" (a float, 1 by default).
public enum TextSize {
    public static let pref = PrefsRegistry.App.textScale
    /// The slider's last step (SeekBar.setMax(12)): 0.8 + 12 × 0.05 = 1.4.
    public static let maxProgress = 12
    public static let fallback: Float = 1

    /// A step's scale, in Java's float arithmetic (0.8f + progress * 0.05f).
    public static func scale(progress: Int) -> Float { Float(0.8) + Float(progress) * Float(0.05) }

    /// The step the sheet opens on for a stored scale: Math.round((stored - 0.8f) / 0.05f), clamped to the slider.
    public static func progress(stored: Float) -> Int {
        let raw = (stored - Float(0.8)) / Float(0.05)
        return max(0, min(maxProgress, javaRound(raw)))
    }

    /// The percent shown for a scale, the row's value and the sheet's label: T.fmtPercent(Math.round(scale * 100)).
    public static func percent(_ scale: Float) -> String {
        TextCatalog.string("fmt_percent", String(javaRound(scale * 100)))
    }

    /// The scale the app draws with (Ui's constructor: clamped to 0.75…1.8). A value that is not a number draws at 1.
    public static func applied(_ stored: Float) -> Float {
        guard stored.isFinite else { return stored.isNaN ? fallback : (stored > 0 ? 1.8 : 0.75) }
        return max(0.75, min(1.8, stored))
    }

    /// Java's Math.round(float): floor(x + 0.5) as an int, 0 for NaN, the int range's ends beyond it.
    static func javaRound(_ x: Float) -> Int {
        if x.isNaN { return 0 }
        let r = (x + 0.5).rounded(.down)
        if r >= Float(Int32.max) { return Int(Int32.max) }
        if r <= Float(Int32.min) { return Int(Int32.min) }
        return Int(r)
    }
}

/// Settings › Units › Time format (MoreScreen.units): Follow system, 12 hour, 24 hour, stored as "time_format".
public enum TimeFormat {
    public static let pref = PrefsRegistry.App.timeFormat
    public static let values = ["system", "12h", "24h"]
    public static let fallback = "system"

    public static var names: [String] {
        [TextCatalog.string("more_prefs_follow_system"), TextCatalog.string("more_units_12_hour"), TextCatalog.string("more_units_24_hour")]
    }
}

/// Android's DisplayTime: every clock Volt shows follows the phone unless the rider picks 12 or 24 hours.
public enum DisplayTime {
    /// The last wall time the clocks show (the end of year 9999): a damaged or out-of-range time reads as unknown ("").
    public static let maxWallMs: Int64 = 253_402_300_799_999

    /// Whether a wall time can be shown: after 1970 and no later than maxWallMs.
    public static func shows(_ wallMs: Int64) -> Bool { wallMs > 0 && wallMs <= maxWallMs }

    /// A Date's wall time, or nil when it is out of range (not a number, or beyond what Int64 milliseconds can hold).
    public static func wallMs(_ date: Date) -> Int64? {
        let ms = date.timeIntervalSince1970 * 1000
        guard ms.isFinite, ms > 0, ms <= Double(maxWallMs) else { return nil }
        return Int64(ms.rounded())
    }

    /// DisplayTime.is24Hour: "24h", or anything but "12h" when the phone shows 24 hours.
    public static func is24Hour(_ choice: String?, phone24Hour: Bool) -> Bool {
        RideNames.is24Hour(timeFormat: choice ?? TimeFormat.fallback, phone24Hour: phone24Hour)
    }

    /// Whether the phone itself shows 24 hours (Android's DateFormat.is24HourFormat): its locale's hour pattern, which
    /// iOS's own 24-Hour Time switch rewrites.
    public static func phone24Hour(_ locale: Locale = .autoupdatingCurrent) -> Bool {
        let pattern = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? ""
        return pattern.contains("H") || pattern.contains("k")
    }

    /// DisplayTime.clock: the locale's "hm" or "Hm" pattern; "" for no time.
    public static func clock(wallMs: Int64, use24Hour: Bool, zone: TimeZone = .current, locale: Locale) -> String {
        guard shows(wallMs) else { return "" }
        return RideNames.format(use24Hour ? "Hm" : "hm", date(wallMs), zone, locale, hourCycle: use24Hour ? "h23" : "h12")
    }

    /// DisplayTime.dateTime: "Dec 2, 2026 · 3:05 PM".
    public static func dateTime(wallMs: Int64, use24Hour: Bool, zone: TimeZone = .current, locale: Locale) -> String {
        guard shows(wallMs) else { return "" }
        return RideNames.format("yMMMd", date(wallMs), zone, locale) + " · "
            + clock(wallMs: wallMs, use24Hour: use24Hour, zone: zone, locale: locale)
    }

    /// DisplayTime.recent: today needs only a clock; another day gets a compact English "05 MAR · " first.
    public static func recent(wallMs: Int64, nowMs: Int64, use24Hour: Bool, zone: TimeZone = .current, locale: Locale) -> String {
        guard shows(wallMs) else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let then = date(wallMs), now = date(nowMs)
        let time = clock(wallMs: wallMs, use24Hour: use24Hour, zone: zone, locale: locale)
        if calendar.component(.year, from: then) == calendar.component(.year, from: now),
           calendar.ordinality(of: .day, in: .year, for: then) == calendar.ordinality(of: .day, in: .year, for: now) {
            return time
        }
        let english = DateFormatter()
        english.locale = Locale(identifier: "en")
        english.timeZone = zone
        english.dateFormat = "dd MMM"
        return english.string(from: then).uppercased(with: Locale(identifier: "en")) + " · " + time
    }

    private static func date(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
}

/// Fmt.displayLocale: the shown language's format locale, with the phone's region when the languages match (de-AT,
/// pt-BR), and Latin digits forced. Returned as a BCP 47 tag, as Java's toLanguageTag gives it.
public enum DisplayLocale {
    public static func tag(language: String, current: Locale) -> String {
        let parts = language.split(separator: "-").map(String.init)
        let lang = parts.first?.lowercased() ?? "en"
        var region = parts.count > 1 ? parts[1].uppercased() : ""
        let currentLang = current.language.languageCode?.identifier ?? ""
        let currentRegion = current.region?.identifier ?? ""
        if region.isEmpty && lang == currentLang && !currentRegion.isEmpty { region = currentRegion }
        return lang + (region.isEmpty ? "" : "-" + region) + "-u-nu-latn"
    }

    /// The same locale as a Locale, built from its parts (an identifier with "-u-nu-latn" isn't read whole everywhere).
    public static func locale(language: String, current: Locale) -> Locale {
        let parts = tag(language: language, current: current).split(separator: "-").map(String.init)
        var components = Locale.Components(languageCode: Locale.LanguageCode(parts[0]),
                                           languageRegion: parts.count > 1 && parts[1] != "u" ? Locale.Region(parts[1]) : nil)
        components.numberingSystem = Locale.NumberingSystem("latn")
        return Locale(components: components)
    }
}

/// Volt's languages (l10n/lang/*.tsv, as gen_catalog.py writes AppLanguages): English, then by wave and tag.
public enum AppLanguages {
    public static let english = "en"
    public static let tags = ["en", "de", "fr", "it", "nl", "pl", "pt-BR", "pt-PT", "sv", "tr", "es"]
    public static let endonyms = ["English", "Deutsch", "Français", "Italiano", "Nederlands", "Polski", "Português (Brasil)",
                                  "Português (Portugal)", "Svenska", "Türkçe", "Español"]
    /// Android's statuses (stable, beta, draft, held).
    public static let androidStatuses = ["stable", "beta", "beta", "beta", "beta", "beta", "beta", "beta", "beta", "beta", "beta"]

    /// The languages the iPhone has finished: its own strings translated too. The language lane extends this one list
    /// (TextCatalog.enabledLanguages); every other language shows as In progress and can't be chosen.
    public static var finished: [String] { TextCatalog.enabledLanguages }

    /// The iPhone's status of each language: Android's for a finished one, "draft" (In progress) for the rest.
    public static func iosStatuses(finished: [String] = AppLanguages.finished) -> [String] {
        tags.indices.map { finished.contains(tags[$0]) ? androidStatuses[$0] : "draft" }
    }

    public static func indexOf(_ tag: String) -> Int { tags.firstIndex(of: tag) ?? -1 }

    /// LanguagePicker.shipped / inProgress.
    public static func shipped(_ status: String) -> Bool { status == "beta" || status == "stable" }
    public static func choices(_ statuses: [String]) -> [Int] { statuses.indices.filter { shipped(statuses[$0]) } }
    public static func inProgress(_ statuses: [String]) -> [Int] { statuses.indices.filter { statuses[$0] == "draft" } }

    /// LanguageSheet.offered: Settings shows its Language row only once a language other than English ships (beta or
    /// stable); until then there is no row at all. On the iPhone that's a finished language (iosStatuses).
    public static func offered(_ statuses: [String] = iosStatuses()) -> Bool {
        statuses.indices.contains { shipped(statuses[$0]) && tags[$0] != english }
    }

    /// AppLanguages.resolve: a finished language's tag, else English.
    public static func resolve(_ tag: String, statuses: [String] = iosStatuses()) -> String {
        let i = indexOf(tag)
        return i >= 0 && shipped(statuses[i]) ? tags[i] : english
    }

    /// LanguageSheet.value: "System default (English)", "English", "Deutsch · Beta", or an unknown tag itself.
    /// `statuses` decide the Beta mark; a stored language the iPhone hasn't finished names the language shown (English).
    public static func value(choice: String, systemName: String, statuses: [String] = iosStatuses()) -> String {
        if choice.isEmpty { return TextCatalog.string("more_language_system", systemName) }
        let i = indexOf(choice)
        if i < 0 { return choice }
        let shown = shipped(statuses[i]) ? i : indexOf(english)
        return statuses[shown] == "beta" ? TextCatalog.string("more_language_value_beta", endonyms[shown]) : endonyms[shown]
    }

    /// LanguageSheet.systemName: the phone's first language in its own words, first letter capitalised.
    public static func systemName(_ locale: Locale) -> String {
        let code = locale.language.languageCode?.identifier ?? ""
        let name = locale.localizedString(forLanguageCode: code) ?? ""
        guard let first = name.first else { return locale.identifier }
        return String(first).uppercased(with: locale) + name.dropFirst()
    }

    /// The language the app shows for a stored choice: a finished choice, else (System default, or a choice not finished)
    /// the phone's first finished language, else English.
    public static func shown(choice: String, preferred: [String] = Locale.preferredLanguages) -> String {
        if !choice.isEmpty { return resolve(choice) }
        for language in preferred {
            let locale = Locale(identifier: language)
            let code = locale.language.languageCode?.identifier ?? ""
            let region = locale.region?.identifier ?? ""
            for candidate in [code + "-" + region, code] where finished.contains(candidate) { return candidate }
            // Android's values-pt is pt-PT, so every Portuguese but Brazil's (pt-AO, pt-MZ, a bare pt) shows pt-PT.
            if code == "pt", let pt = ["pt-PT", "pt-BR"].first(where: finished.contains) { return pt }
        }
        return english
    }
}

/// Android's ConnectionFeedbackState: the connection's edges the activity turns into haptics. A change while Volt is not
/// in front, or a new source (another scooter's link), never replays later; after a loss, both cues stay quiet for five
/// seconds, so a flapping link buzzes once.
public final class ConnectionFeedbackState<Source: Equatable> {
    public static var reconnectQuietMs: Int64 { 5_000 }
    public enum Event: String { case none, connected, disconnected }

    private let elapsed: () -> Int64
    private var source: Source?
    private var connected = false
    private var lastLossAt: Int64 = -1

    public init(elapsed: @escaping () -> Int64) { self.elapsed = elapsed }

    /// Volt came to the front (or a dialog closed): the current state is the baseline, not news.
    public func baseline(_ source: Source?, connected: Bool) {
        // Focus changes must not reset a recent loss and bypass the quiet period.
        if source == nil || self.source != source { lastLossAt = -1 } else if self.connected && !connected { lastLossAt = elapsed() }
        self.source = source
        self.connected = source != nil && connected
    }

    public func observe(_ source: Source?, connected: Bool, focused: Bool) -> Event {
        if source == nil || self.source != source {
            baseline(source, connected: connected)
            return .none
        }
        let changed = self.connected != connected
        self.connected = connected
        if !changed { return .none }
        let now = elapsed()
        let quiet = lastLossAt >= 0 && (now < lastLossAt || now - lastLossAt < Self.reconnectQuietMs)
        if !connected { lastLossAt = now }
        if !focused || quiet { return .none }
        return connected ? .connected : .disconnected
    }
}

extension UnitPreferences {
    /// The Settings row's Units value (MoreScreen.unitsSummary): "mi · °C · 12h", the clock as the time format gives it.
    public static func summary(units: String, temperature: String, hours24: Bool) -> String {
        summary(units: units, temperature: temperature) + " · " + (hours24 ? "24h" : "12h")
    }
}
