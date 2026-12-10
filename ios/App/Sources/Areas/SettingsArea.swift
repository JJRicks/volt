// Settings (HubPages.SETTINGS) and the pages under it the iPhone has: My scooters with Add a scooter and its owner-key
// form, Units, Developer options, About & permissions. Its sheets open from the root (SettingsSheetView), so a rebuilt
// page stack never closes them.

import SwiftUI
import VoltKit

extension Route {
    /// Settings › My scooters (HubPages.SETTINGS_SCOOTERS): the switcher, Add a scooter, Connect automatically.
    static let scooters = Route(HubPages.settingsScooters)
    static let add = Route("settings.scooters.add")
    /// The iPhone's own pages under Add a scooter: the owner key and the account number (SetupArea registers it).
    static let addKeyPage = "settings.scooters.add.key", addAccountPage = "settings.scooters.add.account"
    static func addKey(_ sighting: UUID) -> Route { Route(addKeyPage, item: sighting.uuidString) }
    static let settings = Route(HubPages.settings)
    /// Settings › Units (HubPages.SETTINGS_UNITS).
    static let units = Route(HubPages.settingsUnits)
    /// Settings › Developer options (HubPages.SETTINGS_DEVELOPER): where Android enters Simulation.
    static let developer = Route(HubPages.settingsDeveloper)
    /// Settings › About & permissions (HubPages.SETTINGS_ABOUT).
    static let about = Route(HubPages.settingsAbout)
}

extension Router {
    /// Settings' open sheet, presented from the root.
    var settingsSheet: SettingsSheet? {
        get { sheets["settings"]?.base as? SettingsSheet }
        set { sheets["settings"] = newValue.map(AnyHashable.init) }
    }
}

final class SettingsArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.page(Route.scooters.page) { _ in ScootersView() }
        r.page(Route.add.page) { _ in AddScooterView() }
        r.page(Route.addKeyPage) { route in if let id = route.item.flatMap(UUID.init(uuidString:)) { OwnerKeyView(sightingID: id) } }
        r.page(Route.settings.page) { _ in SettingsView() }
        r.page(Route.units.page) { _ in UnitsSettingsView() }
        r.page(Route.developer.page) { _ in DeveloperOptionsView() }
        r.page(Route.about.page) { _ in AboutView() }
        r.root { content in SettingsRootSheet(content: content) }
        #if DEBUG
        r.scene(["add"]) { _, model, router in
            model.bluetooth.showDemoSightings()
            router.path = [.add]
        }
        r.scene(["key"]) { _, model, router in
            model.bluetooth.showDemoSightings()
            router.path = [.add, .addKey(model.bluetooth.sightings[0].id)]
        }
        r.scene(["replace"]) { _, model, router in
            // A saved scooter with a new key still waiting for its owner check; the key screen then saves another key.
            model.bluetooth.showDemoSightings()
            let s = model.bluetooth.sightings[0]
            let saved = SavedScooter(name: "Commuter", peripheralID: s.id, hardwareAddress: s.address?.text, advertisedPid: s.advertisedPid ?? "")
            model.store.put(saved)
            try? model.keys.save(RenderSetup.demoKey, for: saved.id)
            try? model.keys.savePending(RenderSetup.waitingKey, for: saved.id)
            router.path = [.add, .addKey(s.id)]
        }
        r.scene(["units"]) { _, _, router in router.path = [.settings, .units] }
        r.scene(["scooters"], savedScooters: true) { _, model, router in
            ScooterCardsRenders.seed(model)
            router.path = [.settings, .scooters]
        }
        ScooterCardsRenders.register(r)
        // Saved scooter data Volt can't read (design A): "scooters-held" shows the notice over two readable scooters and
        // one entry it can't read; "scooters-set-aside" opens Set it aside's confirm.
        r.scene(["scooters-held", "scooters-set-aside"], options: { _ in AreaRegistry.ModelOptions(scooterList: ScootersHeldRender.list) }) { _, model, router in
            if let first = model.store.scooters.first { try? model.keys.save(RenderSetup.demoKey, for: first.id) }
            router.path = [.settings, .scooters]
        }
        r.scene(["telemetry-refresh"], savedScooters: true) { _, _, router in
            router.path = [.settings, .scooters]
            router.settingsSheet = .telemetryRefresh
        }
        r.scene(["settings", "data-backup-ask"], savedScooters: true) { _, _, router in router.path = [.settings] }
        r.scene(["settings-about"]) { _, _, router in router.path = [.settings, .about] }
        // Bluetooth refused (MoreScreen.lead, needsService): the Allow card leads, the rows that need it drawn as off.
        r.scene(["settings-bt-denied", "settings-bt-denied-setup", "about-bt-denied"], savedScooters: true) { screen, model, router in
            if screen == "settings-bt-denied-setup", let id = model.activeScooter?.id { try? model.keys.remove(for: id) }
            model.bluetooth.standIn(.unauthorized)
            router.path = screen == "about-bt-denied" ? [.settings, .about] : [.settings]
        }
        r.scene(["settings-sim"], savedScooters: true) { _, model, router in
            model.startSimulation()
            router.path = [.settings]
        }
        r.scene(["developer"]) { _, model, router in
            model.startSimulation()
            router.path = [.settings, .developer]
        }
        // Edit scooter (MoreScreen.editScooter): "scooters-edit" on the UT5 MAX (Release, Forget, Find); "-answer" adds a
        // shared rider's scooter of a model Volt can't name, which the owner said is a GT5 Max (its name and photo follow
        // the answer), as the list ("scooters-answer"), its Edit scooter (no Release: role 1) and its model sheet.
        r.scene(["scooters-edit", "scooters-answer", "scooters-edit-answer", "scooters-edit-model"], savedScooters: true) { screen, model, router in
            ScooterCardsRenders.seed(model)
            var target = model.store.scooters.first?.id
            if screen != "scooters-edit" {
                // In the ST3 Pro's place, so the list shows it without scrolling.
                if let spare = model.store.scooters.dropFirst().first { model.store.remove(spare.id) }
                let answered = SavedScooter(peripheralID: UUID(), hardwareAddress: "02:00:00:00:00:03", advertisedPid: "39991",
                                            ownerModel: "GT5 Max")
                model.store.put(answered)
                AppBackupStorage.setNewProfileRole(defaults: model.settings, answered.id, role: 1)
                target = answered.id
            }
            router.path = [.settings, .scooters]
            guard screen != "scooters-answer", let target else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { router.renderEdit = (target, screen == "scooters-edit-model") }
        }
        r.scene(["forget", "forget-saved"], savedScooters: true) { screen, model, router in
            router.path = [.settings, .scooters]
            // forget-saved: a saved backup holds the key (Forget offered, "Backup with this key saved …").
            if screen == "forget-saved", let first = model.store.scooters.first { AppBackup.recordSaved(settings: model.settings, keys: model.keys, first.id) }
            router.renderForget = model.store.scooters.first?.id
        }
        #endif
    }
}

private struct SettingsRootSheet: View {
    let content: AnyView
    @EnvironmentObject private var router: Router
    var body: some View { content.sheet(item: $router.settingsSheet) { SettingsSheetView(which: $0) } }
}

#if DEBUG
/// The held list the "scooters-held" renders start with: the render's two scooters, then an entry with no name.
enum ScootersHeldRender {
    static let list: Data = {
        let first = SavedScooter(id: UUID(uuidString: "C0000000-0000-4000-8000-000000000001")!, name: "Commuter",
                                 hardwareAddress: "02:00:00:00:00:01", advertisedPid: "25382", serial: "N2538000US0000001")
        let second = SavedScooter(id: UUID(uuidString: "C0000000-0000-4000-8000-000000000002")!, hardwareAddress: "02:00:00:00:00:02",
                                  advertisedPid: "23452")
        let readable = (try? JSONEncoder().encode([first, second])) ?? Data("[]".utf8)
        let text = String(decoding: readable, as: UTF8.self).dropLast()
        return Data((text + ",{\"id\":\"C0000000-0000-4000-8000-000000000003\",\"advertisedPid\":\"\"}]").utf8)
    }()
}
#endif
