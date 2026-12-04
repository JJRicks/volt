// Widgets Home's edits as DashboardScreen makes them (its Grid and the edit actions): a drag or a corner drag previews
// through DashboardLayout.preview from the cards as shown and commits the settled layout without leading empty rows;
// a cancelled gesture puts the stored cells back. Add, Duplicate, Remove, the Size and Position pickers (the VoiceOver
// way to move and resize), Restore defaults and restoring a saved layout, each recorded in DashboardEditHistory as
// Android records it. The view supplies the grid's measures (GridContext) and the cards as laid out (`displayed`).
// Parity: ios/Parity/dashboard-edit-v1.json (tests/ParityExportDashboardEdit.java runs the same steps on the Java).

import Foundation

public enum DashboardEdits {
    /// DashboardScreen.WIDGET_LIMIT: Duplicate stops here.
    public static let widgetLimit = 32
    static let maxRow = 300, maxHeight = 16

    /// The grid as measured: columns in use, its width (pt, Android's dp) and Volt's text scale.
    public struct GridContext: Equatable, Sendable {
        public var columns: Int, widthDp: Float, textScale: Float
        public init(columns: Int, widthDp: Float, textScale: Float) { self.columns = columns; self.widthDp = widthDp; self.textScale = textScale }
    }

    /// Grid.apply: the cells into the current screen's bank at this column count.
    static func apply(_ config: DashboardConfig, _ cells: [DashboardLayout.Cell], _ columns: Int) {
        for cell in cells { for w in config.widgets where w.id == cell.id { w.setLayout(config.expanded, columns, cell) } }
    }

    /// Grid.currentCell: the card as shown, else its stored cell.
    static func currentCell(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, _ displayed: [DashboardLayout.Cell],
                            _ columns: Int) -> DashboardLayout.Cell? {
        displayed.first { $0.id == widget.id } ?? config.widgetLayouts(widget)[columns]
    }

    static func snapshot(_ config: DashboardConfig, _ displayed: [DashboardLayout.Cell], _ columns: Int) -> [DashboardLayout.Cell] {
        config.widgets.compactMap { currentCell(config, $0, displayed, columns) }
    }

    /// Grid.settle: the measured layout with this card kept in place, written to the bank.
    public static func settle(_ config: DashboardConfig, _ grid: GridContext, _ priority: String?) {
        apply(config, config.layout(grid.columns, priority, availableWidthDp: grid.widthDp, gapDp: 10, textScale: grid.textScale), grid.columns)
    }

    // MARK: move and resize by touch

    public struct Gesture {
        public let id: String, columns: Int, resize: Bool
        public let origin: DashboardLayout.Cell
        let snapshot: [DashboardLayout.Cell], stored: [DashboardLayout.Cell]
        let history: DashboardEditHistory.Snapshot
        public internal(set) var requested: DashboardLayout.Cell?
    }

    /// Grid.beginGesture (nil for a card not on this dashboard).
    public static func begin(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, columns: Int, displayed: [DashboardLayout.Cell],
                             resize: Bool) -> Gesture? {
        _ = config.layout(columns, nil)
        let history = DashboardEditHistory.capture(config)
        let stored = config.widgets.compactMap { config.widgetLayouts($0)[columns] }
        guard let origin = currentCell(config, widget, displayed, columns) else { return nil }
        return Gesture(id: widget.id, columns: columns, resize: resize, origin: origin,
                       snapshot: snapshot(config, displayed, columns), stored: stored, history: history, requested: nil)
    }

    /// updateGesture's move: the card's top-left at this column and row, kept on the grid.
    public static func moveTarget(_ g: Gesture, column: Int, row: Int) -> DashboardLayout.Cell {
        var t = g.origin
        t.x = max(0, min(g.columns - t.w, column))
        t.y = max(0, min(maxRow, row))
        return t
    }

    /// updateGesture's resize: the corner moved by whole cells, at least the card's minimum width and the height its
    /// width needs (`minimumHeight` for a width in cells), at most the grid's width and 16 rows.
    public static func resizeTarget(_ g: Gesture, dw: Int, dh: Int, minimumWidth: Int, minimumHeight: (Int) -> Int) -> DashboardLayout.Cell {
        var t = g.origin
        t.w = max(minimumWidth, min(g.columns - t.x, g.origin.w + dw))
        t.h = max(minimumHeight(t.w), min(maxHeight, g.origin.h + dh))
        return t
    }

    /// Shows a new target as the live preview; false when it is the one already shown.
    @discardableResult
    public static func update(_ config: DashboardConfig, _ g: inout Gesture, _ target: DashboardLayout.Cell) -> Bool {
        if g.requested == target { return false }
        g.requested = target
        let next = g.snapshot.map { $0.id == target.id ? target : $0 }
        if let preview = try? DashboardLayout.preview(next, g.columns, target.id) { apply(config, preview, g.columns) }
        return true
    }

    /// Grid.finishGesture: commit saves the settled layout and records one step; a cancel puts the stored cells back.
    @discardableResult
    public static func finish(_ config: DashboardConfig, _ g: Gesture, commit: Bool, history: DashboardEditHistory) -> Bool {
        if !commit { apply(config, g.stored, g.columns); return false }
        apply(config, DashboardLayout.withoutLeadingRows(config.layout(g.columns, g.id)), g.columns)
        config.save()
        return (try? history.record(g.history, config)) ?? false
    }

    // MARK: the edit actions

    /// The palette's pick and its Save: the new card starts below everything at the grid's columns, at its default size,
    /// then joins the dashboard and settles there.
    @discardableResult
    public static func add(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, grid: GridContext, history: DashboardEditHistory) -> Bool {
        guard !config.widgets.contains(where: { $0 === widget }) else { return false }
        let columns = grid.columns
        let end = config.widgets.compactMap { config.widgetLayouts($0)[columns] }.map { $0.y + $0.h }.max() ?? 0
        widget.setLayout(config.expanded, columns, DashboardLayout.Cell(widget.id, 0, end, widget.defaultWidth(columns), widget.defaultHeight()))
        let before = DashboardEditHistory.capture(config)
        config.widgets.append(widget)
        settle(config, grid, widget.id)
        let recorded = (try? history.record(before, config)) ?? false
        config.save()
        return recorded
    }

    /// One lock control per dashboard (DashboardScreen.lockType).
    public static func lockType(_ type: String) -> Bool { type == "lock" || type == "lockbar" }

    public static func canDuplicate(_ config: DashboardConfig, _ widget: DashboardConfig.Widget) -> Bool {
        !lockType(widget.type) && config.widgets.count < widgetLimit
    }

    /// duplicateWidget: a copy of every setting, each placement one card-height lower, settled; returns the copy.
    @discardableResult
    public static func duplicate(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, grid: GridContext,
                                 history: DashboardEditHistory) -> DashboardConfig.Widget? {
        guard canDuplicate(config, widget) else { return nil }
        let before = DashboardEditHistory.capture(config)
        let copy = AllWidgetsDashboard.emptyCopy(widget, config.newId, config.newExampleId)
        copy.title = widget.title; copy.metric = widget.metric; copy.note = widget.note
        copy.keys = widget.keys; copy.quickActions = widget.quickActions
        copy.color = widget.color; copy.windowMs = widget.windowMs
        copy.minimum = widget.minimum; copy.maximum = widget.maximum
        copy.advertisedWh = widget.advertisedWh; copy.showDisconnect = widget.showDisconnect; copy.absoluteAxis = widget.absoluteAxis
        for expanded in [false, true] {
            for (columns, cell) in widget.layouts(expanded) {
                copy.setLayout(expanded, columns, DashboardLayout.Cell(copy.id, cell.x, cell.y + cell.h, cell.w, cell.h))
            }
        }
        config.widgets.append(copy)
        settle(config, grid, copy.id)
        _ = try? history.record(before, config)
        config.save()
        return copy
    }

    /// removeWidget.
    @discardableResult
    public static func remove(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, history: DashboardEditHistory) -> Bool {
        guard let index = config.widgets.firstIndex(where: { $0 === widget }) else { return false }
        let before = DashboardEditHistory.capture(config)
        config.widgets.remove(at: index)
        config.save()
        _ = try? history.record(before, config)
        return true
    }

    /// The Size picker's Apply: columns and rows (the pickers keep them in range), settled in place.
    public static func resize(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, w: Int, h: Int, grid: GridContext,
                              displayed: [DashboardLayout.Cell], history: DashboardEditHistory) {
        let before = DashboardEditHistory.capture(config)
        apply(config, snapshot(config, displayed, grid.columns), grid.columns) // prepareEdit
        guard var latest = config.widgetLayouts(widget)[grid.columns] else { return }
        latest.w = w; latest.h = h
        widget.setLayout(config.expanded, grid.columns, latest)
        settle(config, grid, widget.id)
        _ = try? history.record(before, config)
        config.save()
    }

    /// The Position picker's Move: column and row counted from 1, kept on the grid, settled in place.
    public static func move(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, column: Int, row: Int, grid: GridContext,
                            displayed: [DashboardLayout.Cell], history: DashboardEditHistory) {
        let before = DashboardEditHistory.capture(config)
        apply(config, snapshot(config, displayed, grid.columns), grid.columns)
        guard var latest = config.widgetLayouts(widget)[grid.columns] else { return }
        latest.x = max(0, min(grid.columns - 1, column - 1))
        latest.y = max(0, min(maxRow, row - 1))
        widget.setLayout(config.expanded, grid.columns, latest)
        settle(config, grid, widget.id)
        _ = try? history.record(before, config)
        config.save()
    }

    /// restoreDefaults: the release's dashboard and column choice; one step Undo puts back (with the columns). Whether
    /// anything changed (false: "Defaults restored" with no Undo).
    @discardableResult
    public static func restoreDefaults(_ config: DashboardConfig, history: DashboardEditHistory) -> Bool {
        let before = DashboardEditHistory.captureWithColumns(config)
        config.reset()
        return (try? history.record(before, config)) ?? false
    }

    /// restoreLayoutSlot: a saved layout replaces the dashboard; this session's history ends.
    @discardableResult
    public static func restoreSlot(_ config: DashboardConfig, _ index: Int, history: DashboardEditHistory) -> Bool {
        guard config.restoreSlot(index) else { return false }
        history.clear()
        return true
    }

    /// The column selector: Adaptive (0) or a count; not an undoable step (Android's preference write).
    public static func chooseColumns(_ config: DashboardConfig, _ choice: Int) {
        config.restoreColumnPreference(max(0, min(DashboardConfig.maxColumns, choice)))
    }
}

extension AllWidgetsDashboard {
    /// A new widget of the same type; a copy of one of the example's own (its title or note still Volt's) gets an
    /// example id, so its words stay Volt's in every language.
    public static func emptyCopy(_ widget: DashboardConfig.Widget, _ newId: () -> String, _ newExampleId: () -> String) -> DashboardConfig.Widget {
        exampleTitle(widget) != nil || exampleNote(widget) != nil
            ? DashboardConfig.Widget(id: newExampleId(), type: widget.type)
            : DashboardConfig.Widget(id: newId(), type: widget.type)
    }
}

extension DashboardConfig {
    /// A new widget of this type with this dashboard's id source (the palette's).
    public func newWidget(_ type: String) -> Widget { Widget(id: newId(), type: type) }

    /// The name a Save stores (DashboardConfig.slotNameToSave): the field's text when it was edited; unedited, Volt's
    /// name stays Volt's (nil for an empty slot's "Slot N", the example's own name while the save keeps slot 3 the
    /// example's), and an owner's name saves as saved.
    public func slotNameToSave(_ typed: String?, _ shown: String?, _ saved: SavedSlot?, _ index: Int) -> String? {
        if DashboardConfig.slotName(typed, index) != DashboardConfig.slotName(shown, index) { return typed }
        guard let saved else { return nil }
        return saved.example && !savesExample(index) ? typed : saved.name
    }

    private func savesExample(_ index: Int) -> Bool {
        (try? DashboardConfig.exampleSlot(index, DashboardConfig.exampleSlotName, DashboardConfig.writeWidgets(widgets))) ?? false
    }
}
