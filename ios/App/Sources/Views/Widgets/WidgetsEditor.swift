// Widgets Home's editing session (DashboardScreen's editing state): the dashboard, whether it is being edited, this
// session's undo history (DashboardEditHistory, ended when editing ends or a saved layout is restored), the grid as last
// measured (its columns, width and text scale, and the cards as shown), and the move or resize under way. Every change
// bumps `revision`, which redraws Home. The edits themselves are VoltKit's DashboardEdits, proven against the Java.

import SwiftUI
import VoltKit

final class WidgetsEditor: ObservableObject {
    let config: DashboardConfig
    @Published private(set) var editing = false
    @Published private(set) var revision = 0
    // swiftlint:disable:next force_try
    let history = try! DashboardEditHistory()
    /// The grid as last laid out (WidgetsGrid writes these; they don't redraw anything themselves).
    var grid = DashboardEdits.GridContext(columns: 2, widthDp: 0, textScale: 1)
    var displayed: [DashboardLayout.Cell] = []
    /// The move or resize under way.
    @Published private(set) var gesture: DashboardEdits.Gesture?

    /// Where editing is kept across launches (Android's dashboard_editing, this device only); nil keeps it in memory.
    private let remember: ((Bool) -> Void)?

    init(config: DashboardConfig, editing: Bool = false, remember: ((Bool) -> Void)? = nil) {
        self.config = config
        self.editing = editing
        self.remember = remember
        // A Restore defaults still pending from before a relaunch comes back into Undo (resumeRestoreUndo).
        DashboardRestoreUndo.resume(config, editing: editing, history: history)
        seenSteps = history.recordedSteps
    }

    /// The history's recorded steps as last seen: a newer one ends a pending Restore defaults Undo (recordEdit).
    private var seenSteps = 0

    private func changed() {
        if history.recordedSteps != seenSteps {
            seenSteps = history.recordedSteps
            DashboardRestoreUndo.clear(config)
        }
        revision += 1
    }

    /// The pencil and Done (toggleEditing): a gesture under way is cancelled and the history ends either way.
    func toggleEditing() {
        cancelGesture()
        history.clear()
        DashboardRestoreUndo.clear(config)
        editing.toggle()
        remember?(editing)
        changed()
    }

    func endEditing() { if editing { toggleEditing() } }

    /// Another scooter's editor was opened or closed: Android keeps one dashboard_editing for every scooter (each
    /// DashboardScreen reads it as it's built), so this one follows, its gesture cancelled and its history ended.
    func follow(editing on: Bool) {
        guard editing != on else { return }
        cancelGesture()
        history.clear()
        DashboardRestoreUndo.clear(config)
        editing = on
        changed()
    }

    // MARK: move and resize

    func begin(_ widget: DashboardConfig.Widget, resize: Bool) {
        guard editing else { return }
        cancelGesture()
        gesture = DashboardEdits.begin(config, widget, columns: grid.columns, displayed: displayed, resize: resize)
        changed()
    }

    func drag(column: Int, row: Int) {
        guard var g = gesture else { return }
        if DashboardEdits.update(config, &g, DashboardEdits.moveTarget(g, column: column, row: row)) {
            gesture = g
            changed()
        }
    }

    func stretch(dw: Int, dh: Int, minimumWidth: Int, minimumHeight: (Int) -> Int) {
        guard var g = gesture else { return }
        let target = DashboardEdits.resizeTarget(g, dw: dw, dh: dh, minimumWidth: minimumWidth, minimumHeight: minimumHeight)
        if DashboardEdits.update(config, &g, target) {
            gesture = g
            changed()
        }
    }

    func finishGesture(commit: Bool) {
        guard let g = gesture else { return }
        DashboardEdits.finish(config, g, commit: commit, history: history)
        gesture = nil
        changed()
    }

    func cancelGesture() { finishGesture(commit: false) }

    // MARK: the edit actions

    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }

    /// restoreEdit: undo or redo one step, then save.
    func step(forward: Bool) {
        guard editing else { return }
        cancelGesture()
        DashboardRestoreUndo.clear(config)
        let done = (try? (forward ? history.redo(config) : history.undo(config))) ?? false
        if done { config.save() }
        changed()
    }

    var full: Bool { config.widgets.count >= DashboardEdits.widgetLimit }

    /// One lock control per dashboard: the palette leaves the other lock type out while one is there.
    var hasLock: Bool { config.widgets.contains { DashboardEdits.lockType($0.type) } }

    /// The palette's pick (DashboardScreen.palette): a new card of the type, kept off Home (and out of Undo and saved
    /// layouts) until its options' Save; nil at the limit, or for a second lock card.
    func draft(_ type: String) -> DashboardConfig.Widget? {
        guard editing, !full, !(DashboardEdits.lockType(type) && hasLock) else { return nil }
        return config.newWidget(type)
    }

    /// The options' Save for a new card: it joins Home below everything, settles, and joins Undo.
    @discardableResult
    func add(_ widget: DashboardConfig.Widget) -> Bool {
        guard editing, !full, !config.widgets.contains(where: { $0 === widget }),
              !(DashboardEdits.lockType(widget.type) && hasLock) else { return false }
        cancelGesture()
        DashboardEdits.add(config, widget, grid: grid, history: history)
        changed()
        return true
    }

    /// A pick and its Save at once (the tests' shorthand for the palette, then Save).
    @discardableResult
    func add(_ type: String) -> DashboardConfig.Widget? {
        guard let widget = draft(type), add(widget) else { return nil }
        return widget
    }

    /// The options sheet's Save, once its title is applied (DashboardScreen.options, #973 F04): a new card joins Home
    /// (true when it did). A card already on Home saved each change as it was made, a changed title included, so Save
    /// writes nothing more: an unchanged Save never replaces a kept unreadable dashboard (DashboardConfig.keepingUnreadable).
    @discardableResult
    func optionsSave(_ widget: DashboardConfig.Widget, adding: Bool) -> Bool {
        adding ? add(widget) : false
    }

    /// A change in a card's options (changedWidget): saved, and Home redrawn. Options never join Undo, as on Android.
    func optionsChanged() {
        let before = config.storedWidgetsJson()
        config.save()
        DashboardRestoreUndo.moveAlong(config, before: before)
        changed()
    }

    func duplicate(_ widget: DashboardConfig.Widget) {
        guard editing else { return }
        cancelGesture()
        DashboardEdits.duplicate(config, widget, grid: grid, history: history)
        changed()
    }

    func remove(_ widget: DashboardConfig.Widget) {
        guard editing else { return }
        cancelGesture()
        DashboardEdits.remove(config, widget, history: history)
        changed()
    }

    func resize(_ widget: DashboardConfig.Widget, w: Int, h: Int) {
        guard editing else { return }
        cancelGesture()
        DashboardEdits.resize(config, widget, w: w, h: h, grid: grid, displayed: displayed, history: history)
        changed()
    }

    func move(_ widget: DashboardConfig.Widget, column: Int, row: Int) {
        guard editing else { return }
        cancelGesture()
        DashboardEdits.move(config, widget, column: column, row: row, grid: grid, displayed: displayed, history: history)
        changed()
    }

    @discardableResult
    func restoreDefaults() -> Bool {
        cancelGesture()
        let previous = config.widgetsJson(), columns = config.columnPreference()
        let recorded = DashboardEdits.restoreDefaults(config, history: history)
        if recorded {
            // recordEdit ends any older offer; this one waits under dashboard_restore_undo_v1_ for a relaunch.
            seenSteps = history.recordedSteps
            DashboardRestoreUndo.clear(config)
            DashboardRestoreUndo.remember(config, previousWidgets: previous, columns: columns)
        }
        changed()
        return recorded
    }

    func chooseColumns(_ choice: Int) {
        cancelGesture()
        DashboardEdits.chooseColumns(config, choice)
        changed()
    }

    func saveSlot(_ index: Int, typed: String, shown: String) -> Bool {
        cancelGesture()
        let saved = config.slot(index)
        let stored = config.saveSlot(index, config.slotNameToSave(typed, shown, saved, index), max(0, config.columnPreference()))
        changed()
        return stored
    }

    func restoreSlot(_ index: Int) -> Bool {
        cancelGesture()
        let restored = DashboardEdits.restoreSlot(config, index, history: history)
        if restored { DashboardRestoreUndo.clear(config) }
        changed()
        return restored
    }

    /// The layout file for this scooter (MainActivity.exportDashboardLayouts over DashboardConfig.exportLayouts). A move
    /// or resize under way is dropped first, as Android closes the screen to flush it; edits are saved as they're made.
    func exportLayouts() throws -> String {
        cancelGesture()
        return try config.exportLayouts()
    }

    /// Replaces the dashboard and all three slots with a checked layout file (DashboardConfig.importLayouts): all or
    /// nothing. This session's undo history ends, as Android's screen is rebuilt; editing stays as it was.
    func importLayouts(_ text: String) -> Bool {
        cancelGesture()
        let imported = config.importLayouts(text)
        if imported {
            history.clear()
            seenSteps = history.recordedSteps
            DashboardRestoreUndo.clear(config)
        }
        changed()
        return imported
    }

    /// The card's cell as shown (Grid.currentCell).
    func cell(_ widget: DashboardConfig.Widget) -> DashboardLayout.Cell? {
        displayed.first { $0.id == widget.id } ?? config.widgetLayouts(widget)[grid.columns]
    }

    /// The Size picker's range: the card's minimum width to the grid's width; its minimum height at a width to 16 rows.
    func minimumWidth(_ widget: DashboardConfig.Widget) -> Int {
        widget.minimumWidth(grid.columns, grid.widthDp, 10, grid.textScale)
    }

    func minimumHeight(_ widget: DashboardConfig.Widget, columnsWide: Int) -> Int {
        let column: Float = (grid.widthDp + 10) / Float(max(1, grid.columns))
        return widget.minimumHeight(Float(columnsWide) * column - 10)
    }
}
