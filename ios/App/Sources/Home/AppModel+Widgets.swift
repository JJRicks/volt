// Widgets Home's model side: Settings › Home style's Clean / Widgets choice under Android's keys (HomeStyleChoice), and
// each scooter's dashboard (VoltKit's DashboardConfig) over Volt's settings, in Android's keys and text, so a restored
// Android backup's layouts open unchanged. A simulation keeps its dashboard in memory only, as its quick actions.

import Foundation
import ObjectiveC
import VoltKit

/// Android's app_settings dashboard keys in the app's UserDefaults (app_settings keys are stored under their own names).
final class UserDefaultsDashboardStore: DashboardStore {
    let defaults: UserDefaults
    init(_ defaults: UserDefaults) { self.defaults = defaults }

    func value(_ key: String) -> DashboardPref? {
        guard let object = defaults.object(forKey: key) else { return nil }
        if let s = object as? String { return .string(s) }
        if let n = object as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return .bool(n.boolValue) }
            return .int(Int32(truncatingIfNeeded: n.int64Value))
        }
        return nil
    }

    func keys() -> [String] { defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("dashboard_") } }

    func commit(_ changes: [(String, DashboardPref?)]) -> Bool {
        for (key, value) in changes {
            switch value {
            case .string(let s)?: defaults.set(s, forKey: key)
            case .int(let i)?: defaults.set(Int(i), forKey: key)
            case .bool(let b)?: defaults.set(b, forKey: key)
            case nil: defaults.removeObject(forKey: key)
            }
        }
        return true
    }
}

extension AppModel {
    private static var widgetsKey: UInt8 = 0

    private final class WidgetsState {
        var editors: [String: WidgetsEditor] = [:]
        let simulationStore = MemoryDashboardStore()
    }

    private var widgetsState: WidgetsState {
        if let s = objc_getAssociatedObject(self, &AppModel.widgetsKey) as? WidgetsState { return s }
        let s = WidgetsState()
        objc_setAssociatedObject(self, &AppModel.widgetsKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return s
    }

    /// Whether Home is Widgets Home (HomeStyleChoice: a stored style as Android reads it; none, this installation's seed).
    var widgetsHome: Bool {
        HomeStyleChoice.isWidgets(stored: settings.string(forKey: HomeStyleChoice.key), origin: settings.string(forKey: HomeStyleChoice.originKey))
    }

    /// Settings › Home style's pick: the style, chosen, and the origin once (HomeStyle.pickedOrigin).
    func setWidgetsHome(_ on: Bool) {
        objectWillChange.send()
        for (key, value) in HomeStyleChoice.pick(widgets: on, storedStyle: settings.string(forKey: HomeStyleChoice.key),
                                                 storedOrigin: settings.string(forKey: HomeStyleChoice.originKey)) {
            settings.set(value, forKey: key)
        }
        settings.set(true, forKey: HomeStyleChoice.chosenKey)
    }

    /// The dashboard Home shows for a connection: the saved scooter's (by its profile id) or the simulation's, in memory.
    /// Defaults made now get the model's Setting tiles (ModelTiles).
    func dashboard(for c: ScooterConnection) -> DashboardConfig { widgetsEditor(for: c).config }

    /// The dashboard with its editing session (WidgetsEditor), one per scooter.
        func widgetsEditor(for c: ScooterConnection) -> WidgetsEditor {
        let profile = c.isSimulated ? "simulation" : (c.scooterID?.uuidString ?? "unconfigured")
        if let editor = widgetsState.editors[profile] { return editor }
        let store: DashboardStore = c.isSimulated ? widgetsState.simulationStore : UserDefaultsDashboardStore(settings)
        let tiles = ModelTiles.settingTiles(homeDescriptor)
        let config = DashboardConfig(store: store, profileId: profile, expanded: false, modelTiles: tiles)
        // A model learned since the defaults were made: Setting tiles still on the release pair become the model's own.
        if config.adaptSettingTiles(tiles, ModelTiles.previousSettingTiles(homeDescriptor)) { config.save() }
        let editor = WidgetsEditor(config: config)
        widgetsState.editors[profile] = editor
        return editor
    }

    /// A restore or Forget changed the stored dashboards: read them again on next use.
    func forgetDashboards() { widgetsState.editors.removeAll() }
}
