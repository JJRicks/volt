// Restore defaults' pending Undo across a relaunch (DashboardScreen.restoreDefaults, resumeRestoreUndo,
// clearRestoreUndo): dashboard_restore_undo_v1_<profile> in the dashboard's store holds the replaced widgets, the
// column choice and the defaults as restored, as Android's org.json object {"widgets", "columns", "restored"}. While
// editing goes on and the stored dashboard is still those defaults, it puts the step back into a new history; anything
// that replaced them since (an import, a backup restore) or any newer step ends it.

import Foundation

extension DashboardConfig {
    /// dashboard_restore_undo_v1_ + this dashboard's profile.
    public var restoreUndoKey: String { DashboardRestoreUndo.prefix + String(storageKey.dropFirst("dashboard_v1_".count)) }
}

public enum DashboardRestoreUndo {
    public static let prefix = "dashboard_restore_undo_v1_"

    /// restoreDefaults' write, after the step was recorded: the widgets and columns it replaced, and the defaults.
    public static func remember(_ config: DashboardConfig, previousWidgets: String, columns: Int) {
        var o = AndroidJSONObject()
        do {
            try o.put("widgets", .string(previousWidgets))
            try o.put("columns", .int(Int32(clamping: columns)))
            try o.put("restored", .string(config.widgetsJson()))
        } catch { return } // Undo still works from this session's history.
        config.store.commit([(config.restoreUndoKey, .string(o.text))])
    }

    public static func pending(_ config: DashboardConfig) -> Bool { config.store.value(config.restoreUndoKey) != nil }

    /// clearRestoreUndo.
    public static func clear(_ config: DashboardConfig) {
        if pending(config) { config.store.commit([(config.restoreUndoKey, nil)]) }
    }

    /// A widget's option changed after the restore (its colour, a title): the pending Undo moves along with the stored
    /// dashboard, as reconcileModelTiles moves it with adapted tiles, so the offer survives a relaunch (#813 r1 F13).
    /// `before`: the stored dashboard before this change was saved.
    public static func moveAlong(_ config: DashboardConfig, before: String?) {
        guard let before, case .string(let raw)? = config.store.value(config.restoreUndoKey),
              var saved = try? AndroidJSON.object(raw), (try? saved.getString("restored")) == before,
              let now = config.storedWidgetsJson() else { return }
        do { try saved.put("restored", .string(now)) } catch { return }
        config.store.commit([(config.restoreUndoKey, .string(saved.text))])
    }

    /// Saves the dashboard and moves a pending Undo along with it (reconcileModelTiles: adapted Setting tiles after a
    /// restore keep its offer; #813 r3). Defaults standing in for an unreadable stored dashboard follow the model on
    /// screen only: the stored form stays (DashboardScreen.reconcileModelTiles).
    public static func saveMovingAlong(_ config: DashboardConfig) {
        if config.keepingUnreadable { return }
        let before = config.storedWidgetsJson()
        config.save()
        moveAlong(config, before: before)
    }

    /// resumeRestoreUndo: while editing, with the stored dashboard still the restored defaults, the step before them
    /// goes back into `history` (true); otherwise the offer ends (false).
    @discardableResult
    public static func resume(_ config: DashboardConfig, editing: Bool, history: DashboardEditHistory) -> Bool {
        guard case .string(let raw)? = config.store.value(config.restoreUndoKey) else { return false }
        var previous: [DashboardConfig.Widget]?
        var columns: Int32 = -1
        if let saved = try? AndroidJSON.object(raw), let restored = try? saved.getString("restored"),
           editing, let stored = config.storedWidgetsJson(), stored == restored, let widgets = try? saved.getString("widgets") {
            previous = DashboardConfig.parseWidgets(widgets)
            columns = saved.optInt("columns", -1)
        }
        guard let previous else { clear(config); return false }
        let current = config.widgets
        config.widgets = previous
        let before = DashboardEditHistory.captureWithColumns(config, Int(columns))
        config.widgets = current
        guard (try? history.record(before, config)) == true else { clear(config); return false }
        return true
    }
}
