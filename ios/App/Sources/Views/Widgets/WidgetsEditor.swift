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

    // MARK: what Home shows for a moment (parity A7, A9, A10, A11)

    /// Why the cards' content opacity last changed, so each card fades on Android's clock for that cause (EditTransition,
    /// Grid.beginGesture, Grid.finishGesture).
    enum ContentCause: Equatable { case entering, leaving, lifted(String), dropped(String) }
    private(set) var contentCause: ContentCause = .entering

    /// A card added from the palette (its options' Save) to bring into view once the options sheet has closed
    /// (DashboardScreen.pendingAddedWidgetId, then revealWidgetId).
    struct Reveal: Equatable { let id: String; let serial: Int }
    private var pendingReveal: String?
    @Published private(set) var reveal: Reveal?

    /// The card just removed and where it was, for its 200 ms ghost (WidgetRemovalEffect).
    struct Removal: Equatable {
        let widget: DashboardConfig.Widget
        let cell: DashboardLayout.Cell
        let serial: Int
        static func == (a: Removal, b: Removal) -> Bool { a.serial == b.serial }
    }
    @Published private(set) var removal: Removal?

    /// Home's bottom notice after Restore default widgets (DashboardScreen.showNotice): "Defaults restored", with Undo
    /// when the restore joined Undo. Its words are looked up when drawn, never kept here.
    struct Notice: Equatable { let undo: Bool; let serial: Int }
    @Published private(set) var notice: Notice?
    /// How long the notice stays (showNotice: 5 s with an action, 2.5 s without).
    static func noticeSeconds(_ notice: Notice) -> Double { notice.undo ? 5 : 2.5 }

    /// The editor's own sheets over Home just now (Add widget, Layout, a new card's options, Rename): the cards don't
    /// jiggle behind them, as Android's Grid.canJiggle stops while a dialog has the window's focus.
    @Published private(set) var covers: Set<String> = []
    func cover(_ name: String, _ shown: Bool) {
        if shown { if !covers.contains(name) { covers.insert(name) } } else if covers.contains(name) { covers.remove(name) }
    }

    private var serial = 0
    private func nextSerial() -> Int { serial += 1; return serial }

    init(config: DashboardConfig, editing: Bool = false, remember: ((Bool) -> Void)? = nil) {
        self.config = config
        self.editing = editing
        self.remember = remember
        // A Restore defaults still pending from before a relaunch comes back into Undo (resumeRestoreUndo).
        DashboardRestoreUndo.resume(config, editing: editing, history: history)
        seenSteps = history.recordedSteps
        // resumeRestoreUndo: the restore's Undo, back after a relaunch, is offered again while editing.
        if editing && history.canUndo { notice = Notice(undo: true, serial: nextSerial()) }
    }

    /// The history's recorded steps as last seen: a newer one ends a pending Restore defaults Undo (recordEdit).
    private var seenSteps = 0

    /// moments: whether this change ends the notice, the reveal and the last ghost. Every render does (render: hideNotice,
    /// cancelWidgetReveal); a move or resize under way doesn't render, so it ends them only once it records a step
    /// (recordEdit: hideNotice).
    private func changed(moments: Bool = true) {
        let recorded = history.recordedSteps != seenSteps
        if recorded {
            seenSteps = history.recordedSteps
            DashboardRestoreUndo.clear(config)
        }
        if moments || recorded {
            notice = nil
            reveal = nil
            pendingReveal = nil
            removal = nil
        }
        revision += 1
    }

    /// The pencil and Done (toggleEditing): a gesture under way is cancelled and the history ends either way.
    func toggleEditing() {
        cancelGesture()
        history.clear()
        DashboardRestoreUndo.clear(config)
        editing.toggle()
        contentCause = editing ? .entering : .leaving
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
        contentCause = on ? .entering : .leaving
        changed()
    }

    // MARK: move and resize

    func begin(_ widget: DashboardConfig.Widget, resize: Bool) {
        guard editing else { return }
        cancelGesture()
        gesture = DashboardEdits.begin(config, widget, columns: grid.columns, displayed: displayed, resize: resize)
        contentCause = .lifted(widget.id)
        changed(moments: false)
    }

    func drag(column: Int, row: Int) {
        guard var g = gesture else { return }
        if DashboardEdits.update(config, &g, DashboardEdits.moveTarget(g, column: column, row: row)) {
            gesture = g
            changed(moments: false)
        }
    }

    func stretch(dw: Int, dh: Int, minimumWidth: Int, minimumHeight: (Int) -> Int) {
        guard var g = gesture else { return }
        let target = DashboardEdits.resizeTarget(g, dw: dw, dh: dh, minimumWidth: minimumWidth, minimumHeight: minimumHeight)
        if DashboardEdits.update(config, &g, target) {
            gesture = g
            changed(moments: false)
        }
    }

    func finishGesture(commit: Bool) {
        guard let g = gesture else { return }
        DashboardEdits.finish(config, g, commit: commit, history: history)
        gesture = nil
        contentCause = .dropped(g.id)
        changed(moments: false)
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
        guard adding, add(widget) else { return false }
        // Revealed once the options sheet has closed (revealIfAdded, then the dialog's dismissal returns focus).
        pendingReveal = widget.id
        return true
    }

    /// The new card's options sheet has closed: a card it added is brought into view now (revealAddedWidget).
    func optionsClosed() {
        guard let id = pendingReveal else { return }
        pendingReveal = nil
        guard editing, config.widgets.contains(where: { $0.id == id }) else { return }
        reveal = Reveal(id: id, serial: nextSerial())
    }

    /// The reveal ended or was cancelled (a touch, the page left): nothing more to bring into view.
    func revealEnded(_ serial: Int) { if reveal?.serial == serial { reveal = nil } }

    /// The ghost has played: it's dropped.
    func removalEnded(_ serial: Int) { if removal?.serial == serial { removal = nil } }

    /// The notice's time is up, or it was dismissed.
    func noticeEnded(_ serial: Int) { if notice?.serial == serial { notice = nil } }

    /// The notice's Undo (offerRestoreUndo's action): the notice goes; the restore is undone while editing still can.
    func noticeUndo() {
        notice = nil
        guard editing, canUndo else { return }
        step(forward: false)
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
        let at = displayed.first { $0.id == widget.id }
        DashboardEdits.remove(config, widget, history: history)
        changed()
        // removeWidget: the card's ghost where it was (only a card that was shown).
        if let at, !config.widgets.contains(where: { $0 === widget }) { removal = Removal(widget: widget, cell: at, serial: nextSerial()) }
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
        // The Layout sheet closes and the notice slides up: with Undo when the restore joined Undo (offerRestoreUndo).
        notice = Notice(undo: recorded, serial: nextSerial())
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
