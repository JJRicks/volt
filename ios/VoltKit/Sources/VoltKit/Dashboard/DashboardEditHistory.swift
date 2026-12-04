// Ported from Volt's src/com/jjricks/volt/DashboardEditHistory.java: one editing session's undo and redo. A step keeps
// the widgets' membership, order and both placement banks (deep copies), and the column choice for the steps that change
// it (Restore defaults); widget objects are kept by identity, so undo and redo never roll a title, a reading or any
// other setting back. A no-op or settings-only edit records nothing and keeps the redo; a new step drops it; at most
// `limit` steps (40). Parity: ios/Parity/dashboard-edit-v1.json and android-tests/DashboardSlotsValidation's
// editHistory* cases (DashboardEditHistoryTests).

import Foundation

public final class DashboardEditHistory {
    public static let maxSteps = 40
    public enum HistoryError: Error, Equatable { case invalidLimit, missingDashboard, foreignSnapshot, foreignDashboard }

    let limit: Int
    private var undoSteps: [Change] = [], redoSteps: [Change] = []
    private var owner: DashboardConfig?

    public init(limit: Int = DashboardEditHistory.maxSteps) throws {
        guard limit >= 1 && limit <= DashboardEditHistory.maxSteps else { throw HistoryError.invalidLimit }
        self.limit = limit
    }

    /// The column choice is tracked only when this is set (Java's UNTRACKED otherwise).
    public struct Snapshot {
        let owner: ObjectIdentifier
        let entries: [Entry]
        let columns: Int?

        init(_ config: DashboardConfig, _ columns: Int?) {
            owner = ObjectIdentifier(config)
            entries = config.widgets.map { Entry(widget: $0, layouts: $0.layouts(false), expanded: $0.layouts(true)) }
            self.columns = columns
        }

        func sameLayout(_ other: Snapshot) -> Bool {
            if columns != other.columns || entries.count != other.entries.count { return false }
            for (a, b) in zip(entries, other.entries) where !a.sameLayout(b) { return false }
            return true
        }

        func restore(_ config: DashboardConfig) {
            config.widgets = entries.map { entry in
                entry.widget.restoreLayouts(compact: entry.layouts, expanded: entry.expanded)
                return entry.widget
            }
            if let columns { config.restoreColumnPreference(columns) }
        }
    }

    struct Entry {
        let widget: DashboardConfig.Widget
        let layouts: [Int: DashboardLayout.Cell], expanded: [Int: DashboardLayout.Cell]
        func sameLayout(_ other: Entry) -> Bool { widget === other.widget && layouts == other.layouts && expanded == other.expanded }
    }

    struct Change { let before: Snapshot, after: Snapshot }

    public static func capture(_ config: DashboardConfig) -> Snapshot { Snapshot(config, nil) }

    /// Also captures the column choice, which undo and redo of this step then put back.
    public static func captureWithColumns(_ config: DashboardConfig) -> Snapshot { captureWithColumns(config, config.columnPreference()) }

    /// As above with a given column choice (DashboardConfig.columnPreference: -1 for none stored).
    public static func captureWithColumns(_ config: DashboardConfig, _ columns: Int) -> Snapshot { Snapshot(config, max(-1, columns)) }

    /// After a completed structural edit (never a cancelled gesture). The caller saves and redraws after a real change.
    @discardableResult
    public func record(_ before: Snapshot, _ config: DashboardConfig) throws -> Bool {
        try checkOwner(config)
        guard before.owner == ObjectIdentifier(config) else { throw HistoryError.foreignSnapshot }
        let after = before.columns == nil ? DashboardEditHistory.capture(config) : DashboardEditHistory.captureWithColumns(config)
        if before.sameLayout(after) { return false }
        owner = config
        undoSteps.append(Change(before: before, after: after))
        while undoSteps.count > limit { undoSteps.removeFirst() }
        redoSteps.removeAll()
        recordedSteps += 1
        return true
    }

    /// How many steps were ever recorded (a newer step ends Restore defaults' pending Undo, as recordEdit does).
    public private(set) var recordedSteps = 0

    public var canUndo: Bool { !undoSteps.isEmpty }
    public var canRedo: Bool { !redoSteps.isEmpty }

    /// Puts back membership, order and placement (and a tracked column choice) only.
    @discardableResult
    public func undo(_ config: DashboardConfig) throws -> Bool {
        try checkOwner(config)
        guard let change = undoSteps.popLast() else { return false }
        change.before.restore(config)
        redoSteps.append(change)
        return true
    }

    /// Reapplies membership, order and placement, keeping the widgets' latest settings.
    @discardableResult
    public func redo(_ config: DashboardConfig) throws -> Bool {
        try checkOwner(config)
        guard let change = redoSteps.popLast() else { return false }
        change.after.restore(config)
        undoSteps.append(change)
        return true
    }

    public func clear() {
        undoSteps.removeAll(); redoSteps.removeAll()
        owner = nil
    }

    private func checkOwner(_ config: DashboardConfig) throws {
        if let owner, owner !== config { throw HistoryError.foreignDashboard }
    }
}

extension DashboardConfig.Widget {
    /// Both banks replaced by copies (Cells are values).
    func restoreLayouts(compact: [Int: DashboardLayout.Cell], expanded: [Int: DashboardLayout.Cell]) {
        initializeExpanded()
        layouts = compact
        expandedLayouts = expanded
    }
}
