// Settings' words (Android's More › App preferences, Language, Text size, About & permissions), from the catalog.
import Foundation
import VoltKit

extension L {
    static var appearance: String { TextCatalog.string("more_prefs_appearance") }
    static var textSize: String { TextCatalog.string("more_prefs_text_size") }
    static var textSizeSample: String { TextCatalog.string("more_text_size_sample") }
    static var hapticFeedback: String { TextCatalog.string("more_prefs_haptics") }
    static var unitsRow: String { TextCatalog.string("more_prefs_units") }
    static var unitsTime: String { TextCatalog.string("more_units_time") }
    static var apply: String { TextCatalog.string("more_apply") }
    static var done: String { TextCatalog.string("common_done") }
    static var close: String { TextCatalog.string("common_close") }
    static var selected: String { TextCatalog.string("common_selected") }
    static var language: String { TextCatalog.string("more_language_title") }
    static var languageBeta: String { TextCatalog.string("more_language_beta") }
    static var languageInProgress: String { TextCatalog.string("more_language_in_progress") }
    static func languageInProgress(_ name: String) -> String { TextCatalog.string("more_language_in_progress_description", name) }
    static func languageSystem(_ name: String) -> String { TextCatalog.string("more_language_system", name) }
    static var aboutSection: String { TextCatalog.string("more_section_about") }
    static func aboutVersion(_ version: String) -> String { TextCatalog.string("more_about_version", version) }
    static var aboutTagline: String { TextCatalog.string("more_about_tagline") }
    static var aboutPermissions: String { TextCatalog.string("more_about_permissions") }
    static var aboutBluetooth: String { TextCatalog.string("ios_about_bluetooth") }
    static var aboutBluetoothSub: String { TextCatalog.string("more_about_nearby_sub") }
    static var aboutLicenses: String { TextCatalog.string("more_about_licenses") }
    static var licenseSaira: String { TextCatalog.string("ios_about_license_saira") }
    static var licenseProtocol: String { TextCatalog.string("ios_about_license_protocol") }
    static func settingsFooter(_ version: String) -> String { TextCatalog.string("more_footer", version) }
}
