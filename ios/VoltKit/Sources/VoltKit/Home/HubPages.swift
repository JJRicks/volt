// Ported from Volt's src/com/jjricks/volt/HubPages.java (the page tree: ids, parents, order, subjects, titles, icons)
// and HubRoutes.java (where a saved Quick access id leads). Parity: ios/Parity/home-v1.json ("pages", "routes").

import Foundation

public enum HubPages {
    public static let home = "home", scooter = "scooter"
    public static let ride = "ride", rideRides = "ride.rides", rideRecording = "ride.recording", rideRiding = "ride.riding"
    public static let battery = "battery", batteryModes = "battery.modes", batteryEstimates = "battery.estimates", batteryHistory = "battery.history"
    public static let controls = "controls", controlsAssists = "controls.assists", controlsLimits = "controls.limits"
    public static let lights = "lights", lightsLine = "lights.line", lightsStar = "lights.star"
    public static let security = "security"
    public static let service = "service", serviceMaintenance = "service.maintenance", serviceExperimental = "service.experimental"
    public static let serviceCompatibility = "service.compatibility", serviceReports = "service.reports"
    public static let data = "data", dataStorage = "data.storage"
    public static let settings = "settings", settingsHome = "settings.home", settingsUnits = "settings.units"
    public static let settingsScooters = "settings.scooters", settingsDeveloper = "settings.developer", settingsAbout = "settings.about"
    public static let search = "search"

    /// Each page and its parent, in Android's stable order (Home first, then each subject followed by its sub-pages).
    public static let parents: [(String, String?)] = [
        (home, nil),
        (ride, home), (rideRides, ride), (rideRecording, ride), (rideRiding, ride),
        (battery, home), (batteryModes, battery), (batteryEstimates, battery), (batteryHistory, battery),
        (controls, home), (controlsAssists, controls), (controlsLimits, controls),
        (lights, home), (lightsLine, lights), (lightsStar, lights),
        (security, home),
        (service, home), (serviceMaintenance, service), (serviceExperimental, service), (serviceCompatibility, service), (serviceReports, service),
        (data, home), (dataStorage, data),
        (settings, home), (settingsHome, settings), (settingsUnits, settings), (settingsScooters, settings), (settingsAbout, settings),
        (settingsDeveloper, settings),
        (search, home),
    ]
    private static let parentOf: [String: String?] = Dictionary(uniqueKeysWithValues: parents.map { ($0.0, $0.1) })
    private static let legacy: [String: String] = ["stats": data, "rides": ride, "more": settings, scooter: home]

    /// Every page id, in a stable order.
    public static let all: [String] = parents.map { $0.0 }
    /// The seven subjects, in Home's order.
    public static let subjects = [ride, battery, controls, lights, security, service, data]

    public static func known(_ id: String?) -> Bool { id.map { parentOf[$0] != nil } ?? false }

    /// The page an id opens: legacy ids map to their new home, a known id is itself, anything else is Home.
    public static func canonical(_ id: String?) -> String {
        guard let id else { return home }
        if let mapped = legacy[id] { return mapped }
        return known(id) ? id : home
    }

    /// The page Back from a page's own content shows; nil for Home and for an unknown id.
    public static func parent(_ id: String?) -> String? {
        guard let id, known(id) else { return nil }
        return parentOf[id] ?? nil
    }

    /// Home first, then each page down to id; just Home for Home or an unknown id.
    public static func path(_ id: String?) -> [String] {
        var path: [String] = []
        var at: String? = known(id) ? id : home
        while let page = at { path.insert(page, at: 0); at = parentOf[page] ?? nil }
        return path
    }

    public static func depth(_ id: String?) -> Int { path(id).count - 1 }

    /// The page directly under Home that id belongs to; Home for Home.
    public static func subjectOf(_ id: String?) -> String {
        let p = path(id)
        return p.count > 1 ? p[1] : home
    }

    public static func appPage(_ id: String?) -> Bool { subjectOf(canonical(id)) == settings }

    /// The icon key for a page's subject (Android's Ui icon names).
    public static func icon(_ id: String?) -> String {
        switch subjectOf(id) {
        case ride: return "route"
        case battery: return "bolt"
        case controls: return "bars"
        case lights: return "bulb"
        case security: return "shield"
        case service: return "wrench"
        case data: return "chart"
        case settings: return "gear"
        case search: return "search"
        default: return "home"
        }
    }

    /// HubText.title's catalog key for a page; nil for an unknown id.
    public static func titleKey(_ page: String?) -> String? {
        guard let page else { return nil }
        let keys: [String: String] = [
            home: "main_nav_home", scooter: "main_nav_scooter", ride: "hub_subject_ride", rideRides: "hub_page_ride_rides",
            rideRecording: "hub_page_ride_recording", rideRiding: "hub_page_ride_riding", battery: "hub_subject_battery",
            batteryModes: "hub_page_battery_modes", batteryEstimates: "hub_page_battery_estimates", batteryHistory: "hub_page_battery_history",
            controls: "hub_subject_controls", controlsAssists: "hub_page_controls_assists", controlsLimits: "hub_page_controls_limits",
            lights: "hub_subject_lights", lightsLine: "hub_page_lights_line", lightsStar: "hub_page_lights_star",
            security: "hub_subject_security", service: "hub_subject_service", serviceMaintenance: "maintenance_title",
            serviceExperimental: "hub_page_service_experimental", serviceCompatibility: "hub_page_service_compatibility",
            serviceReports: "hub_page_service_reports", data: "hub_subject_data", dataStorage: "hub_page_data_storage",
            settings: "hub_page_settings", settingsHome: "home_style_title", settingsUnits: "more_units_title",
            settingsScooters: "more_section_scooters", settingsAbout: "more_section_about", settingsDeveloper: "more_section_developer",
            search: "hub_page_search",
        ]
        return keys[page]
    }

    /// HubText.shortTitle's key for a subject; nil for any other page.
    public static func shortTitleKey(_ subject: String?) -> String? {
        guard let subject, subjects.contains(subject) else { return nil }
        return "hub_subject_" + subject + "_short"
    }

    public static func title(_ page: String?) -> String? { titleKey(page).map { TextCatalog.string($0) } }
    public static func shortTitle(_ subject: String?) -> String? { shortTitleKey(subject).map { TextCatalog.string($0) } }
}

/// Where each saved Quick access id leads (HubRoutes.java).
public enum HubRoutes {
    /// Quick access ids that open a page, and the page, in the catalog's order.
    public static let pages: [(String, String)] = [
        ("controls", HubPages.search), ("stats", HubPages.data), ("rides", HubPages.ride), ("section:Security", HubPages.security),
        ("more:App", HubPages.settings), ("more:Scooters", HubPages.settingsScooters), ("more:Lab", HubPages.serviceExperimental),
        ("more:Data", HubPages.dataStorage), ("more:About", HubPages.settingsAbout),
    ]
    /// Ids that keep their quick-control sheet over Home.
    public static let sheets = ["lights", "section:Ride", "section:Battery", "section:Line lights", "section:Star lights", "section:Dashboard & sound"]
    /// Ids that keep an action of their own.
    public static let actions = ["section:Profile", "charge_done_by", "charge_done_time", QuickAccessActions.chargeAlertsId]

    public static func pageFor(_ id: String?) -> String? {
        guard let id else { return nil }
        return pages.first { $0.0 == id }?.1
    }

    public static func sheetFor(_ id: String?) -> String? {
        guard let id, sheets.contains(id) else { return nil }
        return id.hasPrefix("section:") ? String(id.dropFirst("section:".count)) : "Lights"
    }

    /// A control's shortcut that opens a page: a Lab try opens Experimental controls; a sensitive control or proximity
    /// unlock opens Security; nil for the rest.
    public static func forFeature(_ feature: ScooterCommands.Feature?, lab: Bool) -> String? {
        if lab { return HubPages.serviceExperimental }
        guard let feature, securityControl(feature) else { return nil }
        return HubPages.security
    }

    public static func securityControl(_ feature: ScooterCommands.Feature) -> Bool { feature.sensitive || feature.key == "proximity_key" }
}
