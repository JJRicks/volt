// Ported from Volt's HubSearchTables.java: what Hub search indexes besides feature rows and readings (the scooter
// menu's hand-built rows, the settings rows and the pages themselves): each id's page, anchor and English search words.
// Every id is the one the row has on Android (its ScooterMenuLayout id or view tag); the iPhone's pages carry the same
// ids as search anchors (the app's .searchAnchor), so a result lands on its row. The English words are search keys,
// never shown: every language also matches the names the rows show.

public enum HubSearchTables {
    // Scooter menu rows built by hand (MainActivity's controls menu). Feature rows are found by their feature key.
    public static let rowHeadlightInfo = "headlight_info", rowClockSync = "clock_sync", rowScheduleTest = "schedule_test"
    public static let rowCharger = "charger", rowChargeAlert = "charge_alert", rowLowAlert = "low_alert"
    public static let rowSecurityLink = "security_link", rowScooterName = "scooter_name", rowTopSpeed = "top_speed"
    /// Live charging: not a menu layout row, so its view tag (MainActivity's charge_live card).
    public static let rowChargeLive = "charge_live"
    /// Maintenance's row (MaintenanceScreen.ROW).
    public static let rowMaintenance = "maintenance_reminders"
    /// The "Done by" row below scheduled charging: its view tag.
    public static let rowChargeDoneBy = "charge-done-by"
    /// Keep the scooter on while charging (MainActivity.KEEP_ON_ROW); found by its name alone.
    public static let rowKeepOn = "keep_on_charging_row"
    public static let keepOnWords = ""
    /// Usable ride energy on Battery & charging (ControlsPages.usableEnergy): an iPhone addition, Android's table doesn't
    /// list it yet (#826 round 1 follow-up). Its result lands on the row, which opens Estimates & charger.
    public static let rowUsableEnergy = ControlsPages.usableEnergy

    /// Every hand-built row search lists, in the menu's order.
    public static let rows = [
        rowHeadlightInfo, rowClockSync, rowScheduleTest, rowChargeDoneBy, rowCharger, rowChargeAlert, rowLowAlert, rowKeepOn,
        rowUsableEnergy, rowChargeLive, rowSecurityLink, rowScooterName, rowMaintenance, rowTopSpeed,
    ]

    // Settings rows, by the view tag each carries on Android.
    public static let settingHomeStyle = "home-style-menu", settingUnits = "preference-units-menu"
    public static let settingDisplay = "preference-display-options", settingHaptics = "preference_haptics"
    public static let settingLanguage = "preference_language"
    public static let settingRidingAutoOpen = "preference_riding_auto_open", settingRidingAutoRecord = "preference_riding_auto_record"
    public static let settingRidingHideStatusBar = "preference_riding_hide_status_bar"
    public static let settingRidingClockSeconds = "preference_riding_clock_seconds"
    public static let settingRidingBrightness = "preference_riding_brightness", settingRidingNight = "preference_riding_night"
    public static let settingUpdateAuto = "update_auto", settingCheckUpdates = "check-updates", settingBackup = "data-backup"
    public static let settingReportIssue = "more-report-issue", settingDeveloper = "developer-options-menu"
    public static let settingRideBackups = "ride-backups-menu"
    public static let settingAutoSave = "preference-auto-save-rides", settingAutoSaveFolder = "preference-auto-save-folder"
    public static let settingRideAutoStop = "preference_ride_auto_stop", settingRecordBackground = "preference-auto-record-background"
    public static let settingMapStyle = "map_settings_style", settingJustBackMap = "map-settings-just-back"
    public static let settingMapStorage = "map_settings_storage"

    /// Every settings row search lists that HubText names.
    public static let settings = [
        settingHomeStyle, settingUnits, settingDisplay, settingHaptics, settingLanguage, settingRidingAutoOpen, settingRidingAutoRecord,
        settingRidingHideStatusBar, settingRidingClockSeconds, settingRidingBrightness, settingRidingNight, settingUpdateAuto,
        settingCheckUpdates, settingBackup, settingReportIssue, settingDeveloper, settingRideBackups, settingRecordBackground,
    ]

    /// Settings rows search names through its gates (HubSearch.Gates.settingTitle): their text only their own screen reads.
    public static let screenNamedSettings = [settingRideAutoStop, settingAutoSave, settingAutoSaveFolder, settingMapStyle, settingJustBackMap,
                                             settingMapStorage]

    /// The page that holds a hand-built row: ControlsPages' page, except the rows named here.
    public static func rowPage(_ row: String?) -> String? {
        guard let row else { return nil }
        switch row {
        case rowSecurityLink: return HubPages.security
        case rowScooterName: return HubPages.settingsScooters
        case rowMaintenance: return HubPages.serviceMaintenance
        case rowChargeDoneBy, rowKeepOn: return HubPages.battery
        case rowTopSpeed: return HubPages.controls
        default: return ControlsPages.pageOf(row)
        }
    }

    /// The id search asks the row's page to bring on screen: the row's own id, or nil where the page is the row's whole
    /// content (ControlsPages.retired: Security, My scooters, Maintenance reminders).
    public static func rowAnchor(_ row: String?) -> String? {
        guard let row, !ControlsPages.retired.contains(row) else { return nil }
        return row
    }

    /// A hand-built row's English search words; nil for an unknown id.
    public static func rowWords(_ row: String?) -> String? {
        guard let row else { return nil }
        switch row {
        case rowHeadlightInfo: return "headlight front lamp power button"
        case rowClockSync: return "sync scooter clock scheduled charging time timezone"
        case rowScheduleTest: return "test scheduled charging check scooter clock schedule resume"
        case rowChargeDoneBy: return "charge done by finish charging deadline time"
        case rowCharger: return "charger for estimates automatic auto stock high speed charging time remaining"
        case rowUsableEnergy: return "usable ride energy battery capacity health wear estimate experimental"
        case rowChargeAlert: return "charge alert battery alerts level reached full charged notify notification alarm sound"
        case rowLowAlert: return "low battery alert battery alerts notify notification alarm sound"
        case rowChargeLive: return "live charging lock screen notification card live update status bar chip finish time"
        case rowSecurityLink: return "pin password proximity unlock pairing bluetooth bond security"
        case rowScooterName: return "scooter name rename profile"
        case rowMaintenance: return "maintenance reminders service check tyre tire brakes"
        case rowTopSpeed: return "top speed maximum speed sport mode limit mph km/h"
        case rowKeepOn: return keepOnWords
        default: return nil
        }
    }

    /// The page that holds a settings row: Settings, except the riding-mode switches (Ride › Riding mode), the recording
    /// rows (Ride › Recording settings), the issue report (Service › Reports) and Ride backups (the Ride page).
    public static func settingPage(_ tag: String?) -> String? {
        guard let tag else { return nil }
        switch tag {
        case settingRidingAutoOpen, settingRidingHideStatusBar, settingRidingClockSeconds, settingRidingBrightness, settingRidingNight:
            return HubPages.rideRiding
        case settingRidingAutoRecord, settingAutoSave, settingAutoSaveFolder, settingRideAutoStop, settingRecordBackground,
             settingMapStyle, settingJustBackMap, settingMapStorage:
            return HubPages.rideRecording
        case settingReportIssue: return HubPages.serviceReports
        case settingRideBackups: return HubPages.ride
        default: return settings.contains(tag) ? HubPages.settings : nil
        }
    }

    /// The view search brings on screen for a settings row: its tag, except Brightness and Night vision, whose selectors
    /// carry "preference-selector-" and their preference key. Nil for an unknown tag.
    public static func settingAnchor(_ tag: String?) -> String? {
        guard let tag else { return nil }
        switch tag {
        case settingRidingBrightness: return "preference-selector-riding_brightness"
        case settingRidingNight: return "preference-selector-riding_night_vision"
        default: return settingPage(tag) == nil ? nil : tag
        }
    }

    /// A settings row's English search words; nil for an unknown tag.
    public static func settingWords(_ tag: String?) -> String? {
        guard let tag else { return nil }
        switch tag {
        case settingHomeStyle: return "home style clean widgets dashboard layout"
        case settingUnits: return "units miles kilometres kilometers km mi temperature celsius fahrenheit"
        case settingDisplay: return "text size font large display"
        case settingHaptics: return "haptic haptics feedback vibration vibrate vibrations"
        case settingLanguage: return "language translation locale"
        case settingRidingAutoOpen: return "riding mode open automatically auto start"
        case settingRidingAutoRecord: return "record rides automatically auto record start recording"
        case settingRidingHideStatusBar: return "riding mode hide status bar full screen"
        case settingRidingClockSeconds: return "riding mode clock seconds time"
        case settingRidingBrightness: return "riding mode brightness screen"
        case settingRidingNight: return "riding mode night vision dark red"
        case settingUpdateAuto: return "updates automatic update check"
        case settingCheckUpdates: return "check for updates version"
        case settingBackup: return "back up backup restore export import"
        case settingReportIssue: return "report issue bug problem email"
        case settingDeveloper: return "developer options simulate simulation debug"
        case settingRideBackups: return "ride backups backup restore import export rides"
        case settingAutoSave: return "auto-save rides autosave auto save rides save rides automatically export rides json csv"
        case settingAutoSaveFolder: return "folder auto-save rides folder autosave folder save rides to folder"
        case settingRideAutoStop: return "end rides automatically auto stop stop rides automatically ride end"
        case settingRecordBackground: return "start recording in the background background recording auto record"
        case settingMapStyle: return "dark map map style dark mode map night map dark tiles light map basemap style"
        case settingJustBackMap: return "map on home's last ride map on homes last ride just back map last ride map home map basemap"
        case settingMapStorage: return "map storage limit map storage storage limit clear map storage clear stored map tiles map tiles"
            + " offline maps offline map cache map space 100 mb 250 mb 1 gb"
        default: return nil
        }
    }

    /// A page's English search words besides its title: its own words, then the titles of the rows it always shows that
    /// have no search entry of their own (pageRows), lower-cased.
    public static func pageWords(_ page: String?) -> String {
        var words = pageOwnWords(page)
        for row in pageRows(page) { words += (words.isEmpty ? "" : " ") + row.lowercased() }
        return words
    }

    /// The English titles, as shown, of the rows a page always shows that have no search entry of their own.
    public static func pageRows(_ page: String?) -> [String] {
        guard let page else { return [] }
        switch page {
        case HubPages.rideRides: return ["Compare two rides"]
        case HubPages.rideRecording: return ["Keep screen awake", "Background recording", "Map settings", "GPS route", "Barometer elevation",
                                             "Motion sensors"]
        case HubPages.rideRiding: return ["Screen rotation"]
        case HubPages.batteryHistory: return ["Record charges automatically", "Export charge recordings"]
        case HubPages.security: return ["PIN unlock", "Set or change PIN", "Pair this phone with scooter", "Unlock without phone"]
        case HubPages.service: return ["Diagnostics & connection activity"]
        case HubPages.serviceExperimental: return ["Controls to try", "Command evidence", "Clear try results"]
        case HubPages.data: return ["Favorites"]
        case HubPages.dataStorage: return ["Save readings history", "Clear this scooter's history", "Clear all readings history"]
        case HubPages.settings: return ["Appearance"]
        case HubPages.settingsHome: return ["Show charging automatically", "Show the last ride after riding"]
        case HubPages.settingsScooters: return ["Connect automatically", "Stay connected in background", "Telemetry refresh"]
        // Privacy policy is the iPhone's own row (App Store guideline 5.1.1(i)); Android's About has none, so its English
        // comes from the catalog rather than this table.
        case HubPages.settingsAbout: return ["Nearby devices", "Location", "Notifications", "Online map",
                                             TextCatalog.render("ios_about_privacy_policy", language: "en"),
                                             "Connection activity", "Licenses & attribution"]
        case HubPages.settingsDeveloper: return ["Compatibility checker", "Simulate scooter as connected", "Simulated model"]
        default: return []
        }
    }

    /// A page's own English search words (pageWords without its rows' titles); "" for a page with none.
    public static func pageOwnWords(_ page: String?) -> String {
        guard let page else { return "" }
        switch page {
        case HubPages.ride: return "ride rides riding recent"
        case HubPages.rideRides: return "all rides compare history list"
        case HubPages.rideRecording: return "recording record rides automatically gps map sensors auto stop background recording gps route"
        case HubPages.rideRiding: return "riding mode display brightness night reset volt auto brightness sunset from starts ends"
        case HubPages.battery: return "battery charging charge limit"
        case HubPages.batteryModes: return "battery modes low battery mode long range"
        case HubPages.batteryEstimates: return "estimates range charger capacity"
        case HubPages.batteryHistory: return "charge history charge recordings record this charge stop charge recording"
            + " clear this scooter's charge recordings live update status improve tune charge time estimate"
        case HubPages.controls: return "controls drive mode speed cruise"
        case HubPages.controlsAssists: return "assists hill start parking walk"
        case HubPages.controlsLimits: return "speed limits overspeed"
        case HubPages.lights: return "lights sound headlight"
        case HubPages.lightsLine: return "line lights zones ambient pattern color colour boost"
        case HubPages.lightsStar: return "star lights zones ambient pattern color colour boost"
        case HubPages.security: return "security lock pin proximity pairing"
        case HubPages.service: return "service maintenance diagnostics"
        case HubPages.serviceMaintenance: return "maintenance reminders service check"
        // Faster live readings shows only where the 0x71 speed layout is known or this scooter can check it (FastVerify).
        case HubPages.serviceExperimental: return "experimental lab try test controls faster live readings"
        case HubPages.serviceCompatibility: return "compatibility test check model email to volt"
        case HubPages.serviceReports: return "reports report issue"
        case HubPages.data: return "data live stats readings charts diagnostics favourites"
        case HubPages.dataStorage: return "data history storage export backup live stats detail density compact dense comfortable"
        case HubPages.settings: return "settings preferences options theme dark light follow system"
        case HubPages.settingsHome: return "home style clean widgets quick actions show the ride while recording"
        case HubPages.settingsUnits: return "units miles kilometres"
        case HubPages.settingsScooters: return "my scooters scooter connection connect auto connect"
        case HubPages.settingsAbout: return "about permissions version licenses view full notices connect selected scooter"
        case HubPages.settingsDeveloper: return "developer options simulate simulation simulation scene drive mode load all widgets into slot 3"
            + " hide developer options"
        default: return ""
        }
    }
}
