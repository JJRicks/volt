// What Hub search finds on the iPhone (HubSearchScreen.index and MainActivity.searchGates): HubSearch's pages,
// controls, hand-built rows and settings rows, then the connected scooter's readings with their values (Live Stats'
// rows: StatsScreen.readingEntries) and the saved rides by name (HubSearchScreen.rideEntries).
//
// One index, no drift: the controls come from the iPhone's own ControlPanel snapshot (the rows its pages draw), the pages
// from AreaRegistry, the rows and settings from HubSearchTables as on Android. A result opens only a place the iPhone
// has (SearchDestination.place); what the iPhone doesn't draw yet is named in SearchDestination.notOnPhone, and
// SearchTests hosts every page to check both ways: each listed row is drawn where its result lands, and each row named
// as missing is indeed not drawn.

import Foundation
import VoltKit

/// MainActivity.searchGates on the iPhone: a row shows where its page draws it now.
struct PhoneSearchGates: HubSearch.Gates {
    /// The keys the iPhone's control pages draw now (ControlPanel's snapshot), by how they're drawn.
    let ordinary: Set<String>
    let experimental: Set<String>
    let topSpeed: Bool
    let descriptor: DeviceDescriptor?
    /// The hand-built rows the iPhone draws now (rowOffered).
    let handBuilt: (String) -> Bool

    init(model: AppModel) {
        let c = model.connection
        let sections = c?.controls.shown(units: UnitPreferences.unitsDefault).sections ?? []
        let rows = sections.flatMap(\.rows)
        ordinary = Set(rows.filter { $0.kind != .experimental && $0.kind != .topSpeed }.map(\.key))
        experimental = Set(rows.filter { $0.kind == .experimental }.map(\.key))
        topSpeed = rows.contains { $0.kind == .topSpeed }
        let d = c?.session?.descriptor
        descriptor = d
        handBuilt = { PhoneSearchGates.rowOffered($0, model: model, descriptor: d) }
    }

    func row(_ id: String) -> Bool {
        if id == HubSearchTables.rowTopSpeed { return topSpeed }
        if HubSearchTables.rowWords(id) != nil { return handBuilt(id) }
        // The lock bar always shows; the handlebar PIN and proximity unlock where the model has them (Security), as
        // Android's gate says (SearchDestination.notOnPhone leaves them out while the iPhone's Security hides them).
        if ControlsPages.never.contains(id) { return id == "lock" || ControlsPages.offered(id, descriptor) }
        // The schedule's rows: Battery & charging draws them from ChargeScheduleHub, not the panel (scheduleOwned).
        if ControlPanel.scheduleOwned.contains(id) || id == "charge_start" { return ControlsPages.rowOffered(id, descriptor) }
        // Range estimate: Battery & charging always shows its row (RangeEstimateRow, as MainActivity.offered).
        if id == "range_algorithm" { return true }
        return ordinary.contains(id)
    }

    func lab(_ key: String) -> Bool { experimental.contains(key) }

    /// A sub-page shows when its link would (ControlsPages.linkShown, an Experimental entry counting) and the iPhone has it.
    func page(_ page: String) -> Bool {
        guard AreaRegistry.shared.hasPage(page) || SearchDestination.foldedInto[page] != nil else { return false }
        // Estimates & charger: Battery & charging draws that section only with its schedule test or charger row (its
        // Range estimate row stands under History on the iPhone).
        if page == HubPages.batteryEstimates { return handBuilt(HubSearchTables.rowScheduleTest) || handBuilt(HubSearchTables.rowCharger) }
        return ControlsPages.linkShown(page) { id in
            !ScooterCommands.known(id) || ordinary.contains(id) || experimental.contains(id) || id == "maximum_speed" && topSpeed
        }
    }

    /// A hand-built row's main_search_* words in the current language (MainActivity.rowSearchWords).
    func words(_ id: String) -> [String?]? {
        PhoneSearchGates.rowSearchWordsKey(id).map { [TextCatalog.string($0)] }
    }

    func settingTitle(_ tag: String) -> String? { HubSearch.screenSettingTitleKey(tag).map { TextCatalog.string($0) } }

    func pageRowTitles(_ page: String) -> [String]? {
        let titles = HubSearch.pageRowTitleKeys(page).map { TextCatalog.string($0) }
        return titles.isEmpty ? nil : titles
    }

    static func rowSearchWordsKey(_ row: String) -> String? {
        switch row {
        case HubSearchTables.rowChargeDoneBy: return "main_search_done_by"
        case HubSearchTables.rowClockSync: return "main_search_clock"
        case HubSearchTables.rowCharger: return "main_search_charger"
        case HubSearchTables.rowChargeAlert: return "main_search_charge_alert"
        case HubSearchTables.rowScooterName: return "main_search_name"
        case HubSearchTables.rowHeadlightInfo: return "main_search_headlight"
        case HubSearchTables.rowScheduleTest: return "main_search_test"
        case HubSearchTables.rowLowAlert: return "main_search_low_alert"
        case HubSearchTables.rowSecurityLink: return "main_search_security"
        case HubSearchTables.rowMaintenance: return "maintenance_search"
        case HubSearchTables.rowTopSpeed: return "main_search_top_speed"
        default: return nil
        }
    }

    /// MainActivity.searchRowOffered for the hand-built rows, as the iPhone's pages decide them.
    static func rowOffered(_ id: String, model: AppModel, descriptor: DeviceDescriptor?) -> Bool {
        switch id {
        // chargeDoneOffered: no scooter to judge, or the model has both schedule controls.
        case HubSearchTables.rowChargeDoneBy:
            return descriptor == nil || ControlsPages.rowOffered("timed_charging", descriptor) && ControlsPages.rowOffered("charge_start", descriptor)
        case HubSearchTables.rowScheduleTest: return model.chargeSchedule.testOffered
        case HubSearchTables.rowCharger: return model.connection.map { ChargerRow.offered($0) } ?? false
        case HubSearchTables.rowChargeAlert, HubSearchTables.rowLowAlert: return model.chargeAlerts.offered
        // keepOnOffered: Battery & charging draws the row only where it's offered (KeepOnRowContent).
        case HubSearchTables.rowKeepOn: return model.keepOn.offered
        default: return !SearchDestination.notOnPhone.contains(id)
        }
    }
}

/// Where a result opens on the iPhone: the page (or the iPhone page that holds it) and the row to bring on screen.
enum SearchDestination {
    struct Place: Equatable {
        let route: Route
        let anchor: String?
    }

    /// Android sub-pages the iPhone draws as sections of their subject's page (Battery & charging's Battery modes and
    /// Estimates & charger): their results open that page, at the section.
    static let foldedInto: [String: String] = [HubPages.batteryModes: HubPages.battery, HubPages.batteryEstimates: HubPages.battery]

    /// Rows the iPhone draws on another page than Android: Record rides automatically and End rides automatically sit in
    /// My scooters' Connection & recording card (RideSwitchRows), not on Ride › Recording settings.
    static let movedOnPhone: [String: String] = [HubSearchTables.settingRidingAutoRecord: HubPages.settingsScooters,
                                                 HubSearchTables.settingRideAutoStop: HubPages.settingsScooters]

    /// Rows and pages Android lists that the iPhone doesn't draw yet, by anchor or page id (why, beside each). Search leaves
    /// them out until their row lands (SearchTests checks each is still missing, so this list can't go stale).
    static let notOnPhone: Set<String> = [
        HubSearchTables.rowHeadlightInfo,          // the headlight's power-button row isn't on the iPhone's Lights & sound
        HubSearchTables.rowClockSync,              // no Sync scooter clock row on the iPhone
        HubSearchTables.settingUpdateAuto,         // updates come from the App Store
        HubSearchTables.settingCheckUpdates,
        HubSearchTables.settingRecordBackground,   // the iPhone records in the background without a switch
        HubSearchTables.settingAutoSave,           // ride auto-save isn't on the iPhone yet
        HubSearchTables.settingAutoSaveFolder,
        HubSearchTables.settingMapStyle,           // Map settings aren't on the iPhone yet
        HubSearchTables.settingJustBackMap,
        HubSearchTables.settingMapStorage,
        "pin", "proximity_key",                    // Security hides the handlebar PIN and proximity unlock for now
        HubSearchTables.rowSecurityLink,           // and so its PIN & proximity unlock link
        HubSearchTables.rowScooterName,            // My scooters has no rename yet
    ]

    /// Results with no anchor of Android's that land on a row the iPhone marks: the lock opens Security at its lock bar.
    static let phoneAnchor: [String: String] = ["lock": "lock"]

    /// Results that stand for a whole page, with no row to land on: Maintenance reminders opens its own page.
    static let wholePage: Set<String> = [HubSearchTables.rowMaintenance]

    static func place(_ entry: HubSearch.Entry, has: (String) -> Bool = AreaRegistry.shared.hasPage) -> Place? {
        if let anchor = entry.anchor, notOnPhone.contains(anchor) { return nil }
        if let key = entry.key, notOnPhone.contains(key) { return nil }
        if notOnPhone.contains(entry.page) { return nil }
        switch entry.target {
        case .ride: return entry.anchor.map { Place(route: .rideDetail($0), anchor: nil) }
        case .reading: return has(HubPages.data) ? Place(route: Route(HubPages.data), anchor: entry.anchor) : nil
        // A Lab try in Service › Experimental controls: the iPhone has no such page.
        case .inspect: return has(entry.page) ? Place(route: Route(entry.page), anchor: entry.anchor) : nil
        case .page:
            if let anchor = entry.anchor, let moved = movedOnPhone[anchor], has(moved) { return Place(route: Route(moved), anchor: anchor) }
            if has(entry.page) { return Place(route: Route(entry.page), anchor: entry.anchor ?? entry.key.flatMap { phoneAnchor[$0] }) }
            guard let parent = foldedInto[entry.page], has(parent) else { return nil }
            // A folded page's own result lands on its section's label.
            return Place(route: Route(parent), anchor: entry.anchor ?? (entry.kind == .page ? entry.page : nil))
        }
    }
}

extension AppModel {
    /// Everything search can find now, in the index's order (the order inside a rank), each with a place to open.
    func searchIndex(units: String, temperature: String) -> [HubSearch.Entry] {
        let gates = PhoneSearchGates(model: self)
        let badge = HubSearch.experimentalBadge
        var index = HubSearch.pages(gates)
        index += HubSearch.controls(gates, experimental: { badge })
        index += HubSearch.rows(gates)
        index += HubSearch.settings(gates)
        index += readingEntries(units: units, temperature: temperature)
        index += rideEntries(units: units)
        // Settings draws its Language row only once languages are offered (placeLanguageRow).
        if !AppLanguages.offered() { index.removeAll { $0.key == HubSearchTables.settingLanguage } }
        return index.filter { SearchDestination.place($0) != nil }
    }

    /// StatsScreen.readingEntries: each reading Live Stats lists, by the name it shows, its value as Live Stats writes it,
    /// and whether it's live now (a saved one is muted).
    private func readingEntries(units: String, temperature: String) -> [HubSearch.Entry] {
        guard let c = connection else { return [] }
        var entries: [HubSearch.Entry] = []
        for group in c.readings.groups {
            for metric in group.metrics {
                let key = metric.key
                let signed = c.readings.currentSigned
                let product = c.driveModeProduct
                let name = ReadingsSection.label(metric, signed: signed, driveModeProduct: product)
                let full = ReadingsSection.label(metric, signed: signed, full: true, driveModeProduct: product), groupName = L.group(group.name)
                let english = name + " " + metric.label + " " + group.name + " " + full + " " + groupName
                entries.append(HubSearch.reading(key, english: english, shown: name, words: [full, groupName], value: { [weak c] in
                    guard let c, let now = c.readings.groups.lazy.flatMap(\.metrics).first(where: { $0.key == key }) else { return nil }
                    return ReadingsSection.value(now, signed: c.readings.currentSigned, units: units, temperature: temperature,
                                                 driveModeProduct: c.driveModeProduct)
                }, live: { [weak c] in
                    guard let c else { return false }
                    return c.readings.liveKeys.contains(key)
                        && c.readings.groups.lazy.flatMap(\.metrics).first(where: { $0.key == key })?.value != nil
                }))
            }
        }
        return entries
    }

    /// HubSearchScreen.rideEntries: the saved rides, newest first (a ride being recorded left out), by name, with when
    /// each was ridden and its distance.
    private func rideEntries(units: String) -> [HubSearch.Entry] {
        let format = DateFormatter()
        format.locale = DisplayLocale.locale(language: TextCatalog.language, current: .current)
        format.setLocalizedDateFormatFromTemplate("yMMMd")
        return rides.rides.filter { !$0.active }.map { ride in
            let date = format.string(from: Date(timeIntervalSince1970: Double(ride.startWallMs) / 1000))
            let distance: String? = ride.distanceKm.flatMap { $0.isFinite ? RideText.distance($0, units: units).text : nil }
            let value = distance.map { date + " · " + $0 } ?? date
            return HubSearch.ride(ride.id, english: ride.label + " " + date, shown: RideHistoryText.name(ride), value: { value })
        }
    }
}
