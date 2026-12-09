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
    static var licensePhotos: String { TextCatalog.string("ios_about_license_photos") }
    static var aboutLocation: String { TextCatalog.string("more_about_location") }
    static var aboutLocationSub: String { TextCatalog.string("more_about_location_sub") }
    static var aboutNotifications: String { TextCatalog.string("more_about_notifications") }
    /// What Volt's notifications do on the iPhone (the recording's Stop is the Live Activity, apart from notifications).
    static var aboutNotificationsSubIos: String { TextCatalog.string("ios_about_notifications_sub") }
    static var aboutYourData: String { TextCatalog.string("more_about_your_data") }
    static var aboutDataNote: String { TextCatalog.string("more_about_data_note") }
    static var aboutPrivacyPolicy: String { TextCatalog.string("ios_about_privacy_policy") }
    static var aboutConnect: String { TextCatalog.string("more_about_connect") }
    static var permissionAllowed: String { TextCatalog.string("more_permission_allowed") }
    static var permissionNotAllowed: String { TextCatalog.string("more_permission_not_allowed") }
    static var permissionApproximate: String { TextCatalog.string("more_permission_approximate") }
    static var noticesView: String { TextCatalog.string("more_notices_view") }
    static var noticesFull: String { TextCatalog.string("more_notices_full") }
    static var noticesUnreadable: String { TextCatalog.string("more_notices_unreadable") }
    static func settingsFooter(_ version: String) -> String { TextCatalog.string("more_footer", version) }
}
