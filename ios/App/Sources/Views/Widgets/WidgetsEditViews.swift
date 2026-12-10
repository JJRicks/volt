// Widgets Home's editor (DashboardScreen in edit mode): the header's pencil, then Undo / Redo and the red Done pill; the
// tools row (Add widget, Layout); each card's editor bar (the grip to move, Duplicate, Remove) and corner handle (to
// resize); the Size and Position pickers (a tap on the grip or corner, and VoiceOver's way to move and resize); the
// Add widget list; and the Layout sheet (Home style, columns, the three saved layouts, Restore default widgets).

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VoltKit

// MARK: header

/// The editor's header and tools row measures (DashboardScreen.historyAction, toolButton).
enum WidgetsEditLook {
    static let historyGlyph: CGFloat = 21
    static let toolGlyph: CGFloat = 17
    static let toolWords = VoltTypeSpec(.semibold, 13.5, .subheadline)
}

/// Widgets Home's header while editing (DashboardScreen's toolbar.onMeasure): under 520 pt times the text size it stacks,
/// the name (and its pencil) over Undo, Redo and Done, so neither squeezes the name. Android scales the 520 dp by Volt's
/// text size; the iPhone by Volt's times Dynamic Type (WidgetsGrid.textScale), as Android's sp sizes grow with both.
enum WidgetsHeaderLayout {
    static func stacked(editing: Bool, width: CGFloat, textScale: CGFloat) -> Bool {
        editing && width > 0 && width < 520 * textScale
    }
}

/// The rename pencil after the scooter's name while editing (DashboardScreen's renameControl: roundAction("pencil", 24 dp
/// disc, 12 dp glyph) in a 48 dp target; the disc is the surface in dark, the raised grey in light).
struct WidgetsRenamePencil: View {
    let action: () -> Void

    /// renameControl's visibility: editing, with a saved scooter, outside the simulation.
    static func shown(editing: Bool, saved: Bool, simulating: Bool) -> Bool { editing && saved && !simulating }

    static let disc = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: VoltPalette.surfaceHex.dark) : UIColor(hex: 0xECECE8) })

    var body: some View {
        Button(action: action) {
            VoltLineIcon(key: "pencil", size: 12).foregroundStyle(VoltPalette.text)
                .frame(width: 24, height: 24).background(Circle().fill(WidgetsRenamePencil.disc))
                .frame(width: 48, height: 48).contentShape(Circle())
        }
        .buttonStyle(.voltDisc)
        .accessibilityLabel(TextCatalog.string("dashboard_rename_scooter"))
        .accessibilityIdentifier("widgets-rename")
    }
}

/// The header's edit controls: the round pencil while viewing; Undo, Redo and Done while editing (RIDE steps aside).
struct WidgetsHeaderActions: View {
    @ObservedObject var editor: WidgetsEditor
    let openRide: (() -> Void)?
    let rideInline: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pencil and Done: the page glides to its new layout over 210 ms while the controls pop and fade
    /// (EditTransition); at once with Reduce Motion.
    private func toggle() {
        VoltMotion.animate(reduce: reduceMotion, WidgetsEditMotion.standard(WidgetsEditMotion.glideMs)) { editor.toggleEditing() }
    }

    /// How a header control comes and goes with editing (EditTransition: the controls pop in; the old ones fade).
    private var comes: AnyTransition { WidgetsEditMotion.handleTransition(delayMs: 0, reduce: reduceMotion) }

    var body: some View {
        HStack(spacing: 8) {
            if editor.editing {
                HStack(spacing: 0) {
                    historyButton("undo", TextCatalog.string("dashboard_undo_edit"), tooltip: TextCatalog.string("dashboard_undo"), enabled: editor.canUndo) { editor.step(forward: false) }
                        .accessibilityIdentifier("widgets-undo")
                    Rectangle().fill(VoltPalette.outline).frame(width: 1, height: 20)
                    historyButton("redo", TextCatalog.string("dashboard_redo_edit"), tooltip: TextCatalog.string("dashboard_redo"), enabled: editor.canRedo) { editor.step(forward: true) }
                        .accessibilityIdentifier("widgets-redo")
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
                .transition(comes)
                // Ui.editToggle's done pill: 14 bold on the accent, 20 at each side, at least 38 tall, in the 48 target.
                Button { toggle() } label: {
                    Text(TextCatalog.string("common_done")).font(VoltTypeSpec(.bold, 14, .headline).font).lineLimit(1).fixedSize()
                        .foregroundStyle(.white).padding(.horizontal, 20).padding(.vertical, 6).frame(minHeight: 38)
                        .background(Capsule().fill(VoltPalette.accent))
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.voltPill(onAccent: true))
                .accessibilityLabel(TextCatalog.string("dashboard_finish_editing"))
                .accessibilityIdentifier("widgets-done")
                .transition(comes)
            } else {
                if rideInline, let openRide { WidgetsRideButton(action: openRide) }
                // Ui.editToggle's round pencil: the 17 pt line pencil on a 38 pt disc (the surface in dark, raised in light)
                // in the 48 target.
                Button { toggle() } label: {
                    VoltLineIcon(key: "pencil", size: 17).foregroundStyle(VoltPalette.text)
                        .frame(width: 38, height: 38).background(Circle().fill(WidgetsRenamePencil.disc))
                        .frame(width: 48, height: 48).contentShape(Circle())
                }
                .buttonStyle(.voltDisc)
                .accessibilityLabel(TextCatalog.string("dashboard_edit_dashboard"))
                .accessibilityIdentifier("widgets-edit")
                .transition(comes)
            }
        }
    }

    /// historyAction: the 21 pt line glyph ("undo" / "redo", DashboardScreen.drawGlyph) in the 48 target; a long press
    /// says "Undo" or "Redo" (its tooltip); off, neither a tap nor a long press does anything.
    private func historyButton(_ glyph: String, _ label: String, tooltip: String, enabled: Bool,
                               _ action: @escaping () -> Void) -> some View {
        VoltLineIcon(key: glyph, size: WidgetsEditLook.historyGlyph).foregroundStyle(VoltPalette.text)
            .frame(width: 48, height: 48)
            .opacity(enabled ? 1 : 0.3)
            .widgetTooltipControl(label, tooltip: enabled ? tooltip : nil, enabled: enabled, action: action)
    }
}

// MARK: tools row

/// Add widget and Layout, under the header while editing.
struct WidgetsEditTools: View {
    @ObservedObject var editor: WidgetsEditor
    let openHomeStyle: () -> Void
    @State private var adding = false
    @State private var arranging = false
    /// The palette's pick, whose options open once the palette has closed (DashboardScreen: dismiss, then options).
    @State private var picked: DashboardConfig.Widget?
    @State private var newOptions: DashboardConfig.Widget?

    var body: some View {
        HStack(spacing: 8) {
            // At the limit Add widget looks off and a tap (or a long press) shows the limit as its tooltip (DashboardScreen
            // palette: performLongClick); VoiceOver hears the limit in its name.
            toolLook("plus", TextCatalog.string("dashboard_add_widget"))
                .opacity(editor.full ? 0.42 : 1)
                .widgetTooltipControl(editor.full ? TextCatalog.string("dashboard_add_widget_limit", TextCatalog.string("dashboard_widget_limit"))
                                      : TextCatalog.string("dashboard_add_widget"),
                                      tooltip: editor.full ? TextCatalog.string("dashboard_widget_limit") : nil,
                                      tapShowsTooltip: editor.full) { adding = true }
                .accessibilityIdentifier("widgets-add")
            tool("grid", TextCatalog.string("dashboard_layout")) { arranging = true }
                .accessibilityLabel(TextCatalog.string("dashboard_layout"))
        }
        .padding(.top, 2).padding(.bottom, 12)
        .sheet(isPresented: $adding, onDismiss: { newOptions = picked; picked = nil }) {
            WidgetsPaletteSheet(editor: editor) { picked = $0 }
        }
        // Once a new card's options have closed, the card it added is brought into view (revealAddedWidget).
        .sheet(item: Binding(get: { newOptions.map(WidgetRef.init) }, set: { newOptions = $0?.widget }), onDismiss: { editor.optionsClosed() }) { ref in
            WidgetOptionsSheet(editor: editor, widget: ref.widget, adding: true)
        }
        .sheet(isPresented: $arranging) { WidgetsLayoutSheet(editor: editor, openHomeStyle: openHomeStyle) }
        // No jiggle behind these sheets (WidgetsEditor.covers).
        .onChange(of: adding || arranging || newOptions != nil, initial: true) { (_: Bool, up: Bool) in editor.cover("tools", up) }
        .onDisappear { editor.cover("tools", false) }
        #if DEBUG
        .onAppear {
            let screen = RenderSetup.current?.screen
            if screen == "widgets-edit-add" { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { adding = true } }
            if screen?.hasPrefix("widgets-edit-layout") == true { DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { arranging = true } }
        }
        #endif
    }

    private func tool(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { toolLook(symbol, title) }.buttonStyle(.voltRow)
    }

    /// DashboardScreen.toolButton: the 17 pt line glyph and the 13.5 pt semibold words in the text colour, 8 apart and
    /// centred, 12 in from the sides, on the surface with its 1 pt outline (14 pt corners), at least 48 tall. Words that
    /// don't fit leave the glyph alone (the narrow-label ladder).
    private func toolLook(_ glyph: String, _ title: String) -> some View {
        HStack(spacing: 8) {
            VoltLineIcon(key: glyph, size: WidgetsEditLook.toolGlyph).foregroundStyle(VoltPalette.text)
            ViewThatFits(in: .horizontal) {
                Text(title).lineLimit(1).fixedSize()
                Color.clear.frame(width: 0, height: 0)
            }
            .font(WidgetsEditLook.toolWords.font).foregroundStyle(VoltPalette.text)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

// MARK: a card's controls

/// The editor bar (Tile's EditorBar): the grip, the options gear, Duplicate and Remove as solid squares at the card's
/// top, placed by EditorBar.onMeasure's rules. A short card (under 96 pt) keeps a 48 pt lane clear for the resize
/// corner; four columns of controls fit from 144 pt, two from 96, one below; a narrow or short card turns the gear into
/// the named actions menu (Edit, Duplicate, Remove: the compact rail), and only the grip shows where even that has no
/// room (single action, whose grip opens the menu with Move). Wide cards that leave the title 96 pt group their
/// controls at the end (DashboardLayout.editorAtEnd); lock cards never do.
struct WidgetEditBar<Grip: View>: View {
    @ObservedObject var editor: WidgetsEditor
    let widget: DashboardConfig.Widget
    let width: CGFloat
    var height: CGFloat = 200
    /// The gear and the menu's Edit: the card's options.
    var options: () -> Void = {}
    @ViewBuilder let grip: Grip

    struct Rule: Equatable {
        let inset: CGFloat, target: CGFloat, columns: Int
        let single: Bool, compact: Bool, atEnd: Bool
    }

    /// EditorBar.onMeasure.
    static func rule(width: CGFloat, height: CGFloat, type: String) -> Rule {
        let inset: CGFloat = height < 96 ? 48 : 0
        let available = max(1, width - inset)
        let single = inset > 0 && available < 96
        let columns = available < 144 ? (available >= 96 ? 2 : 1) : 4
        let target = min(columns < 4 ? 48 : 52, (available / CGFloat(columns)).rounded(.down))
        let compact = single || (inset > 0 && columns < 4) || (type == "quick" && available < 96)
            || (inset == 0 && target * CGFloat(4 / columns) > height - 48)
        let atEnd = !compact && !DashboardEdits.lockType(type)
            && DashboardLayout.editorAtEnd(Int(available), Int(target), columns, 96)
        return Rule(inset: inset, target: target, columns: columns, single: single, compact: compact, atEnd: atEnd)
    }

    /// Duplicate's tooltip (EditorBar): why it's off (one lock card, the widget limit), else "Duplicate widget".
    static func duplicateTooltip(type: String, count: Int) -> String {
        if DashboardEdits.lockType(type) { return TextCatalog.string("dashboard_one_lock_widget") }
        return count >= DashboardEdits.widgetLimit ? TextCatalog.string("dashboard_widget_limit")
            : TextCatalog.string("dashboard_duplicate_widget")
    }

    var body: some View {
        let name = DashboardConfig.displayTitle(widget)
        let canCopy = DashboardEdits.canDuplicate(editor.config, widget)
        let r = WidgetEditBar.rule(width: width, height: height, type: widget.type)
        let gear = WidgetEditSquare(key: "gear", ink: VoltPalette.surface,
                                    label: TextCatalog.string("dashboard_options_for", name), action: options)
        // Off, Duplicate's tooltip says why: one lock card, or the widget limit (EditorBar).
        let copy = WidgetEditSquare(key: "copy", ink: VoltPalette.surface,
                                    label: TextCatalog.string("dashboard_duplicate_named", name),
                                    tooltip: WidgetEditBar.duplicateTooltip(type: widget.type, count: editor.config.widgets.count), enabled: canCopy) { editor.duplicate(widget) }
            .opacity(canCopy ? 1 : 0.42)
        let remove = WidgetEditSquare(key: "trash", ink: WidgetEditSquareLook.removeInk,
                                      label: TextCatalog.string("dashboard_remove_named", name)) { editor.remove(widget) }
        // The compact rail's gear: Edit, Duplicate and Remove by name (showActions).
        let menu = Menu {
            Button(action: options) { Label(TextCatalog.string("dashboard_edit_widget"), systemImage: "gearshape") }
            Button { editor.duplicate(widget) } label: { Label(TextCatalog.string("dashboard_duplicate_widget"), systemImage: "plus.square.on.square") }
                .disabled(!canCopy)
            Button(role: .destructive) { editor.remove(widget) } label: { Label(TextCatalog.string("dashboard_remove_widget"), systemImage: "trash") }
        } label: {
            WidgetEditSquareLook(key: "gear", ink: VoltPalette.surface)
        }
        .accessibilityLabel(TextCatalog.string("dashboard_options_for", name))
        Group {
            if r.single {
                HStack(spacing: 0) { grip; Spacer(minLength: 0) }
            } else if r.compact {
                // EditorBar.onLayout: the grip and the gear in the first two places.
                if r.columns == 1 {
                    VStack(alignment: .leading, spacing: 0) { grip; menu }.frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 0) { grip; menu; Spacer(minLength: 0) }
                }
            } else if r.columns == 1 {
                VStack(alignment: .leading, spacing: 0) {
                    grip; gear; copy
                    HStack(spacing: 0) { Spacer(minLength: 0); remove }
                }
            } else if r.columns < 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { grip; gear; Spacer(minLength: 0) }
                    HStack(spacing: 0) { copy; Spacer(minLength: 0); remove }
                }
            } else if r.atEnd {
                HStack(spacing: 0) { Spacer(minLength: 0); grip; gear; copy; remove }
            } else {
                HStack(spacing: 0) { grip; gear; copy; Spacer(minLength: 0); remove }
            }
        }
        .environment(\.widgetEditTarget, r.target)
        .padding(.trailing, r.inset)
    }
}

private struct WidgetEditTargetKey: EnvironmentKey { static let defaultValue: CGFloat = 52 }
extension EnvironmentValues {
    /// The editor bar's square size (EditorBar's target: 52 pt in a four-column bar, 48 otherwise, less when narrow).
    var widgetEditTarget: CGFloat {
        get { self[WidgetEditTargetKey.self] }
        set { self[WidgetEditTargetKey.self] = newValue }
    }
}

struct WidgetEditSquareLook: View {
    @Environment(\.widgetEditTarget) private var target
    /// Remove's glyph (EditorBar.overlay): Android's accentDeep in dark (#B81B22), the danger red 40% toward white in
    /// light (blend(#C21F2E, white, .4) = #DA7982).
    static let removeInk = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 0xB8 / 255, green: 0x1B / 255, blue: 0x22 / 255, alpha: 1)
        : UIColor(red: 0xDA / 255, green: 0x79 / 255, blue: 0x82 / 255, alpha: 1) })
    /// The glyph's side (EditorBar.overlay: a 17 dp GlyphView on the 30 dp square).
    static let glyph: CGFloat = 17
    /// Android's line glyph (Ui.drawSymbol): "grip" (2 x 3 dots), "gear", "copy" or "trash".
    let key: String
    let ink: Color
    var body: some View {
        VoltLineIcon(key: key, size: WidgetEditSquareLook.glyph).foregroundStyle(ink)
            .frame(width: 30, height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(VoltPalette.text))
            // The drawn square: over a note's text only it keeps the tap (WidgetNoteTarget, #927 r1 F01).
            .anchorPreference(key: WidgetNoteTarget.self, value: .bounds) { WidgetNoteTarget.Value(drawn: [$0]) }
            .frame(width: target, height: target).contentShape(Rectangle())
    }
}

/// One of the editor bar's squares (EditorBar.overlay): a tap acts; a long press shows its label (Android's tooltip), or
/// `tooltip` when given (Duplicate's reason it's off).
struct WidgetEditSquare: View {
    let key: String
    let ink: Color
    let label: String
    var tooltip: String? = nil
    var enabled = true
    let action: () -> Void
    var body: some View {
        WidgetEditSquareLook(key: key, ink: ink)
            .widgetTooltipControl(label, tooltip: tooltip ?? label, enabled: enabled, action: action)
    }
}

/// The corner handle (Tile's cornerHandle): a 48 pt target flush with the card's lower-right corner (addFloating,
/// Gravity.BOTTOM | RIGHT) holding Android's CornerMark, a thin L drawn in the corner, not a symbol. Drag to resize; a
/// tap opens the Size picker (the grid adds both).
struct WidgetCornerHandle: View {
    /// The touch target's side (addFloating: 48 dp).
    static let target: CGFloat = 48
    /// CornerMark.onDraw: the L's corner this far in from the target's right and bottom edges, its arms' length, its
    /// bend's radius and its line's width (round caps).
    static let inset: CGFloat = 9
    static let arm: CGFloat = 13
    static let bend: CGFloat = 4
    static let line: CGFloat = 2.5
    /// CornerMark's paint: white at 220/255 dark, the text colour light.
    static let ink = Color(UIColor { (traits: UITraitCollection) -> UIColor in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 220 / 255)
            : UIColor(VoltPalette.text).resolvedColor(with: traits)
    })

    /// CornerMark.onDraw's L in `rect`: along the bottom from the arm's end, round the bend, up the right side.
    static func mark(in rect: CGRect) -> Path {
        let right: CGFloat = rect.maxX - inset
        let bottom: CGFloat = rect.maxY - inset
        var path = Path()
        path.move(to: CGPoint(x: right - arm, y: bottom))
        path.addLine(to: CGPoint(x: right - bend, y: bottom))
        path.addQuadCurve(to: CGPoint(x: right, y: bottom - bend), control: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: right, y: bottom - arm))
        return path
    }

    /// Where the L is drawn in `rect`, its line's width included.
    static func drawn(in rect: CGRect) -> CGRect {
        mark(in: rect).boundingRect.insetBy(dx: -line / 2, dy: -line / 2)
    }

    var body: some View {
        let drawn: CGRect = WidgetCornerHandle.drawn(in: CGRect(x: 0, y: 0, width: WidgetCornerHandle.target, height: WidgetCornerHandle.target))
        WidgetCornerMark()
            .stroke(WidgetCornerHandle.ink, style: StrokeStyle(lineWidth: WidgetCornerHandle.line, lineCap: .round))
            .frame(width: WidgetCornerHandle.target, height: WidgetCornerHandle.target)
            .overlay(alignment: .topLeading) {
                // The drawn L: over a note's text only it keeps the tap (WidgetNoteTarget, #927 r1 F01).
                Color.clear
                    .frame(width: drawn.width, height: drawn.height)
                    .anchorPreference(key: WidgetNoteTarget.self, value: .bounds) { WidgetNoteTarget.Value(drawn: [$0]) }
                    .padding(.leading, drawn.minX)
                    .padding(.top, drawn.minY)
            }
            .contentShape(Rectangle())
    }
}

/// CornerMark's L as a shape (WidgetCornerHandle.mark).
struct WidgetCornerMark: Shape {
    func path(in rect: CGRect) -> Path { WidgetCornerHandle.mark(in: rect) }
}

// MARK: Size and Position pickers

/// The Size picker (DashboardScreen.size): columns from the card's minimum to the grid's, rows from what that width
/// needs to 16.
struct WidgetSizeSheet: View {
    @ObservedObject var editor: WidgetsEditor
    let widget: DashboardConfig.Widget
    /// The grid it was opened on; a new one (the iPhone Duo folded or unfolded) reads the card's size again from it, so
    /// Apply never saves values picked against a grid that's gone.
    var grid: DashboardEdits.GridContext? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var w = 1
    @State private var h = 1

    var body: some View {
        let minimumW = min(editor.minimumWidth(widget), editor.grid.columns)
        let minimumH = editor.minimumHeight(widget, columnsWide: w)
        NavigationStack {
            Form {
                Stepper(value: $w, in: max(1, minimumW)...max(1, editor.grid.columns)) {
                    pickerRow(TextCatalog.string("dashboard_columns"), w)
                }
                Stepper(value: $h, in: minimumH...max(minimumH, 16)) {
                    pickerRow(TextCatalog.string("dashboard_rows"), h)
                }
            }
            .navigationTitle(TextCatalog.string("dashboard_widget_size"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(TextCatalog.string("common_cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(TextCatalog.string("dashboard_apply")) { editor.resize(widget, w: w, h: max(h, minimumH)); dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { read() }
        .onChange(of: grid) { _, _ in read() }
    }

    private func read() {
        let v = WidgetSizeSheet.values(editor, widget)
        w = v.w
        h = v.h
    }

    /// What the picker starts at: the card's size now, within the grid's columns and the card's minimum height.
    static func values(_ editor: WidgetsEditor, _ widget: DashboardConfig.Widget) -> (w: Int, h: Int) {
        let cell = editor.cell(widget)
        let w = max(1, min(editor.grid.columns, cell?.w ?? 1))
        return (w, max(editor.minimumHeight(widget, columnsWide: w), min(16, cell?.h ?? 1)))
    }
}

/// The Position picker (DashboardScreen.position): column 1 to the grid's, row 1 to 301.
struct WidgetPositionSheet: View {
    @ObservedObject var editor: WidgetsEditor
    let widget: DashboardConfig.Widget
    /// The grid it was opened on; a new one reads the card's place again from it (as WidgetSizeSheet).
    var grid: DashboardEdits.GridContext? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var column = 1
    @State private var row = 1

    var body: some View {
        NavigationStack {
            Form {
                Stepper(value: $column, in: 1...max(1, editor.grid.columns)) { pickerRow(TextCatalog.string("dashboard_column"), column) }
                Stepper(value: $row, in: 1...301) { pickerRow(TextCatalog.string("dashboard_row"), row) }
            }
            .navigationTitle(TextCatalog.string("dashboard_move_widget"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(TextCatalog.string("common_cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(TextCatalog.string("dashboard_move")) { editor.move(widget, column: column, row: row); dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear { read() }
        .onChange(of: grid) { _, _ in read() }
    }

    private func read() {
        let v = WidgetPositionSheet.values(editor, widget)
        column = v.column
        row = v.row
    }

    /// What the picker starts at: the card's place now, within the grid's columns.
    static func values(_ editor: WidgetsEditor, _ widget: DashboardConfig.Widget) -> (column: Int, row: Int) {
        let cell = editor.cell(widget)
        return (max(1, min(editor.grid.columns, (cell?.x ?? 0) + 1)), max(1, min(301, (cell?.y ?? 0) + 1)))
    }
}

private func pickerRow(_ title: String, _ value: Int) -> some View {
    HStack {
        Text(title)
        Spacer()
        Text(JavaFormat.fixed(Double(value), 0)).monospacedDigit().foregroundStyle(VoltPalette.muted)
    }
}

// MARK: Add widget

/// The palette (DashboardScreen.palette): every type by name; the other lock type shows "On Home" while one is there.
/// A pick opens the new card's options; it joins Home at their Save.
struct WidgetsPaletteSheet: View {
    @ObservedObject var editor: WidgetsEditor
    /// The new card, for its options (it joins Home at their Save).
    let pick: (DashboardConfig.Widget) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                ForEach(DashboardConfig.types, id: \.self) { type in
                    let present = DashboardEdits.lockType(type) && editor.hasLock
                    Button {
                        if let widget = editor.draft(type) { pick(widget) }
                        dismiss()
                    } label: {
                        row(type, present: present)
                    }
                    .buttonStyle(.voltRow)
                    .disabled(present || editor.full)
                    .accessibilityLabel(type == "capacity" ? TextCatalog.string("dashboard_add_type_experimental", DashboardConfig.typeName(type))
                                        : TextCatalog.string("dashboard_add_type", DashboardConfig.typeName(type)))
                    .accessibilityValue(Self.state(present: present))
                    .accessibilityIdentifier("add-widget:" + type)
                }
            }
            .navigationTitle(TextCatalog.string("dashboard_add_widget"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(TextCatalog.string("common_close")) { dismiss() }.accessibilityLabel(TextCatalog.string("dashboard_close_add_widget"))
                }
            }
        }
    }

    private func row(_ type: String, present: Bool) -> some View {
        HStack(spacing: 12) {
            WidgetGlyph(key: WidgetsPaletteSheet.icon(type), size: 20).foregroundStyle(present ? VoltPalette.muted : VoltPalette.accentText)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VoltPalette.raised))
            // The name wraps only between words ("Lock & connection" never as "connecti-on", #sheets G01); at the largest
            // sizes the chip and "On Home" go under it, as Settings rows put their value (SettingsRow).
            VStack(alignment: .leading, spacing: 4) {
                if typeSize.isAccessibilitySize {
                    WholeWordText(text: DashboardConfig.typeName(type)).font(VoltTypeSpec(.medium, 15, .body).font)
                        .foregroundStyle(present ? VoltPalette.muted : VoltPalette.text)
                    if type == "capacity" { experimentalChip(stacked: true) }
                    if present { onHome }
                } else {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            WholeWordText(text: DashboardConfig.typeName(type)).font(VoltTypeSpec(.medium, 15, .body).font)
                                .foregroundStyle(present ? VoltPalette.muted : VoltPalette.text)
                        }
                        if type == "capacity" { experimentalChip(stacked: false) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if present {
                if !typeSize.isAccessibilitySize { onHome }
            } else {
                Image(systemName: "plus").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 34, height: 34).background(Circle().fill(VoltPalette.accent))
            }
        }
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    /// Usable ride energy's Experimental chip (palette: tagChip, muted, 11 pt); its row's label says it too. Beside the
    /// name (below the accessibility sizes) it keeps its whole word at its own width, as before; under the name at the
    /// accessibility sizes (`stacked`) its one word never breaks and never runs past the row (the + stays whole, G08): on a
    /// narrow phone it steps down a text size instead.
    @ViewBuilder private func experimentalChip(stacked: Bool) -> some View {
        if stacked {
            chip(WholeWordText(text: TextCatalog.string("dashboard_experimental")))
        } else {
            chip(Text(TextCatalog.string("dashboard_experimental")).lineLimit(1).fixedSize())
        }
    }

    private func chip(_ word: some View) -> some View {
        word.font(VoltTypeSpec(.medium, 11, .caption2).font)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(VoltPalette.muted.opacity(0.17)))
            .accessibilityHidden(true)
    }

    private var onHome: some View {
        Text(TextCatalog.string("dashboard_on_home")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
    }

    /// The row's state (DashboardScreen's setStateDescription): the lock already on Home says so, as Android's row does.
    static func state(present: Bool) -> String { present ? TextCatalog.string("dashboard_already_on_home") : "" }

    /// DashboardScreen.widgetIcon.
    static func icon(_ type: String) -> String {
        let icons: [String: String] = ["lock": "lock", "scooter": "scooter", "battery": "battery", "metric": "text", "gauge": "speed",
                                       "live": "trend", "history": "stats", "readings": "list", "trip": "rides", "health": "heart",
                                       "capacity": "lab", "charging": "bolt", "quick": "grid", "ride": "record", "note": "note",
                                       "lockbar": "lock", "overview": "battery", "tiles": "grid", "shortcuts": "bolt"]
        return icons[type] ?? "stats"
    }
}

// MARK: Layout

/// The Layout sheet (DashboardScreen.layoutOptions): Home style, the column choice, the three saved layouts with Export
/// and Import (a layout file), and Restore default widgets.
struct WidgetsLayoutSheet: View {
    @ObservedObject var editor: WidgetsEditor
    let openHomeStyle: () -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var saving: Int?
    @State private var restoring: Int?
    @State private var typed = ""
    @State private var notice: String?
    /// An export's or import's result, shown under Export and Import (Android's toasts).
    @State private var fileNotice: String?
    @State private var filesWidth: CGFloat = 0
    @State private var exportIdeal: CGFloat = 0
    @State private var importIdeal: CGFloat = 0
    /// The file Export is saving (MainActivity.saveText's "volt-dashboards.json").
    @State private var exportFile: LayoutFileDocument?
    @State private var importing = false
    /// A checked file waiting for the owner's yes (confirmDashboardImport): its text and the scooter it was picked for.
    @State private var pendingImport: (text: String, profile: String)?

    var body: some View {
        let _ = editor.revision
        NavigationStack {
            ScrollViewReader { scroller in
            List {
                Section {
                    Button { dismiss(); editor.endEditing(); openHomeStyle() } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(TextCatalog.string("home_style_title")).foregroundStyle(VoltPalette.text)
                                Text(TextCatalog.string("home_style_widgets")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(VoltPalette.muted)
                        }
                    }
                }
                Section(TextCatalog.string("dashboard_columns")) { columnChoices }
                Section(TextCatalog.string("dashboard_saved_layouts")) {
                    ForEach(0..<DashboardConfig.slotCount, id: \.self) { slotRow($0) }
                    transfers
                }
                Section(TextCatalog.string("dashboard_default_layout")) {
                    // restoreDefaults: the sheet closes either way, and Home's notice says so (with Undo when it joined
                    // Undo): WidgetsNoticePill.
                    Button {
                        editor.restoreDefaults()
                        dismiss()
                    } label: {
                        Label(TextCatalog.string("dashboard_restore_defaults"), systemImage: "arrow.counterclockwise")
                    }
                }
                if let notice { Text(notice).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
            }
            #if DEBUG
            .onAppear {
                let screen = RenderSetup.current?.screen
                if screen == "widgets-edit-layout-files" || screen == "widgets-edit-layout-refused" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { scroller.scrollTo(Self.filesRow, anchor: .center) }
                }
                // A refused file's words by the buttons (main_import_not_layout).
                if screen == "widgets-edit-layout-refused" { fileNotice = TextCatalog.string("main_import_not_layout") }
            }
            #endif
            }
            .navigationTitle(TextCatalog.string("dashboard_layout_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(TextCatalog.string("common_close")) { dismiss() }.accessibilityLabel(TextCatalog.string("dashboard_close_layout"))
                }
            }
            .alert(saveTitle, isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } })) {
                TextField(TextCatalog.string("dashboard_layout_name"), text: $typed)
                    .accessibilityLabel(TextCatalog.string("dashboard_saved_layout_name"))
                Button(TextCatalog.string("common_cancel"), role: .cancel) { saving = nil }
                Button(saveButton) { save() }
            }
            .alert(TextCatalog.string("main_import_replace_title"),
                   isPresented: Binding(get: { pendingImport != nil }, set: { if !$0 { pendingImport = nil } })) {
                Button(TextCatalog.string("common_cancel"), role: .cancel) { pendingImport = nil }
                Button(TextCatalog.string("main_import_import_layouts")) { importConfirmed() }
            } message: {
                Text(TextCatalog.string("main_import_replace_body", scooterName))
            }
            #if DEBUG
            .onAppear {
                if RenderSetup.current?.screen == "widgets-edit-layout-import", let text = try? editor.exportLayouts() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { pendingImport = (text: text, profile: editor.config.profileId) }
                }
                if RenderSetup.current?.screen == "widgets-edit-layout-restore" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        restoring = (0..<DashboardConfig.slotCount).first { editor.config.slot($0) != nil }
                    }
                }
            }
            #endif
            .alert(restoreTitle, isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } })) {
                Button(TextCatalog.string("common_cancel"), role: .cancel) { restoring = nil }
                Button(TextCatalog.string("dashboard_restore")) { restore() }
            } message: {
                Text(TextCatalog.string("dashboard_restore_message"))
            }
        }
    }

    private var columnChoices: some View {
        DashboardColumnChoices(usable: DashboardLayout.maximumColumns(editor.grid.widthDp),
                               selected: max(0, editor.config.columnPreference())) { choice, available in
            if available { editor.chooseColumns(choice) } else { notice = TextCatalog.string("dashboard_needs_wider_screen") }
        }
    }

    /// Restore's spoken name (DashboardScreen.slotRow): "Restore slot 2", with the slot's shown name once one is saved.
    static func restoreSpoken(_ index: Int, _ saved: DashboardConfig.SavedSlot?) -> String {
        let n = String(index + 1)
        guard let saved else { return TextCatalog.string("dashboard_restore_slot", n) }
        return TextCatalog.string("dashboard_restore_slot_named", n, DashboardConfig.displaySlotName(saved, index))
    }

    /// What a restore says once done (DashboardScreen.restoreLayoutSlot's toast): Restored “name”.
    static func restoredWords(_ saved: DashboardConfig.SavedSlot, _ index: Int) -> String {
        TextCatalog.string("dashboard_restored", DashboardConfig.displaySlotName(saved, index))
    }

    static func columnsLabel(_ choice: Int, _ available: Bool) -> String {
        if choice == 0 { return TextCatalog.string("dashboard_adaptive_columns") }
        let count = TextCatalog.plural("dashboard_column_count", choice, choice)
        return available ? count : TextCatalog.string("dashboard_column_count_needs_wider", count)
    }

    private func slotRow(_ index: Int) -> some View {
        let saved = editor.config.slot(index)
        let occupied = editor.config.slotExists(index)
        let base = DashboardConfig.defaultSlotName(index)
        let title = saved.map { DashboardConfig.voltSlotName($0, index) == DashboardConfig.defaultSlotName(index) ? base
            : TextCatalog.string("dashboard_slot_title", base, DashboardConfig.displaySlotName($0, index)) } ?? base
        let detail = saved.map { TextCatalog.plural("dashboard_slot_summary", $0.widgetCount, $0.widgetCount, savedWhen($0.savedAtMs)) }
            ?? TextCatalog.string(occupied ? "dashboard_slot_unreadable" : "dashboard_slot_empty")
        return VStack(alignment: .leading, spacing: 8) {
            Text(title).font(VoltTypeSpec(.bold, 15, .headline).font).accessibilityAddTraits(.isHeader)
            Text(detail).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            // Save and Restore side by side while both names fit whole, else one above the other (the narrow-label
            // ladder: never a name cut to "Sa…", as at the largest text on a 375 pt phone).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { slotButtons(index, saved: saved, base: base) }
                VStack(alignment: .leading, spacing: 8) { slotButtons(index, saved: saved, base: base) }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func slotButtons(_ index: Int, saved: DashboardConfig.SavedSlot?, base: String) -> some View {
        Button {
            typed = saved.map { DashboardConfig.displaySlotName($0, index) } ?? base
            saving = index
        } label: { Text(TextCatalog.string("dashboard_save")).fixedSize() }
        .buttonStyle(.bordered).tint(VoltPalette.accentText)
        .accessibilityLabel(TextCatalog.string("dashboard_save_to_slot_description", String(index + 1)))
        Button { restoring = index } label: { Text(TextCatalog.string("dashboard_restore")).fixedSize() }
            .buttonStyle(.borderedProminent).tint(VoltPalette.accent)
            .disabled(saved == nil)
            .accessibilityLabel(Self.restoreSpoken(index, saved))
    }

    // MARK: layout files (MainActivity.exportDashboardLayouts / importDashboardLayouts)

    /// Export and Import, side by side under the slots (DashboardScreen.layoutOptions' transfers row). Each carries its
    /// own file panel: SwiftUI shows only one of two file panels attached to the same view.
    private var transfers: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Side by side as Android's row; one above the other wherever either name wouldn't fit its half whole
            // (German at large text on a narrow phone, every language at accessibility sizes): never a cut name.
            Group {
                if transfersStacked {
                    VStack(spacing: 10) { exportButton; importButton }
                } else {
                    HStack(spacing: 10) { exportButton; importButton }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { filesWidth = $0 }
            // Each button as wide as it wants to be, unseen: what the row is measured against.
            .background(alignment: .topLeading) {
                HStack(spacing: 0) {
                    Self.transferButtonFace("dashboard_export", "square.and.arrow.down")
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { exportIdeal = $0 }
                    Self.transferButtonFace("dashboard_import", "arrow.counterclockwise")
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { importIdeal = $0 }
                }
                .fixedSize()
                .hidden()
                .accessibilityHidden(true)
            }
            // What became of an export or an import, by its buttons, where the eye already is.
            if let fileNotice {
                Text(fileNotice).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("layout-files-notice")
            }
        }
        .padding(.vertical, 4)
        .id(Self.filesRow)
    }

    /// The transfer buttons' words: Android's toolButton text (13.5 sp), in Volt's scaled font.
    static let transferType = VoltTypeSpec(.regular, 13.5, .subheadline)

    /// Whether Export and Import stack: either button, measured whole (transferButtonFace unconstrained), wider than
    /// its half of the row.
    private var transfersStacked: Bool {
        guard filesWidth > 0, exportIdeal > 0, importIdeal > 0 else { return typeSize.isAccessibilitySize }
        return Self.transfersStack(ideal: [exportIdeal, importIdeal], width: filesWidth)
    }

    /// Two buttons wanting these widths stack in a row this wide when either is wider than half of it less the gap.
    static func transfersStack(ideal: [CGFloat], width: CGFloat) -> Bool {
        (ideal.max() ?? 0) > (width - 10) / 2
    }

    /// A transfer button's face as drawn (its label in the bordered style), for the row and for measuring.
    static func transferButtonFace(_ key: String, _ symbol: String) -> some View {
        Button {} label: { transferLabel(key, symbol) }.buttonStyle(.bordered).tint(VoltPalette.accentText)
    }

    static let filesRow = "layout-files"

    private var exportButton: some View {
        Button { export() } label: { Self.transferLabel("dashboard_export", "square.and.arrow.down") }
            .buttonStyle(.bordered).tint(VoltPalette.accentText)
            .fileExporter(isPresented: Binding(get: { exportFile != nil }, set: { if !$0 { exportFile = nil } }), document: exportFile,
                          contentType: .json, defaultFilename: LayoutFileDocument.name) { result in
                if case .failure(let error) = result, (error as? CocoaError)?.code == .userCancelled { return }
                fileNotice = TextCatalog.string(result.isSuccess ? "main_import_saved" : "main_import_save_failed")
            }
    }

    private var importButton: some View {
        Button { importing = true } label: { Self.transferLabel("dashboard_import", "arrow.counterclockwise") }
            .buttonStyle(.bordered).tint(VoltPalette.accentText)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .plainText, .data]) { picked($0) }
    }

    static func transferLabel(_ key: String, _ symbol: String) -> some View {
        // An icon and its name, 8 apart (toolButton's glyph and text), not a Label: inside a List a Label takes the row's
        // icon column, which pushed the name past its half and cut it.
        HStack(spacing: 8) {
            Image(systemName: symbol).font(Self.transferType.font)
            Text(TextCatalog.string(key)).font(Self.transferType.font).lineLimit(1)
        }
        .foregroundStyle(VoltPalette.accentText)
        .frame(maxWidth: .infinity, minHeight: 36)
    }

    /// The scooter this dashboard belongs to, as Home's header names it (Profile.shownName).
    private var scooterName: String {
        if let saved = model.saved.first(where: { $0.id.uuidString == editor.config.profileId }) { return model.displayName(saved) }
        return L.genericScooter
    }

    /// The dashboard profile now in front: the connection's scooter, as AppModel.widgetsEditor names it.
    private var currentProfile: String? {
        guard let c = model.connection else { return nil }
        return c.isSimulated ? "simulation" : (c.scooterID?.uuidString ?? "unconfigured")
    }

    private func export() {
        do { exportFile = LayoutFileDocument(text: try editor.exportLayouts()) } catch { fileNotice = TextCatalog.string("main_import_export_failed") }
    }

    private func picked(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Anything unreadable, too large or refused by the checks: Android's one toast, nothing changed.
        guard let text = LayoutFileDocument.read(url), (try? DashboardConfig.inspectLayouts(text)) != nil else {
            fileNotice = TextCatalog.string("main_import_not_layout")
            return
        }
        pendingImport = (text: text, profile: editor.config.profileId)
    }

    private func importConfirmed() {
        guard let pending = pendingImport else { return }
        pendingImport = nil
        guard currentProfile == pending.profile else { fileNotice = TextCatalog.string("main_import_scooter_changed"); return }
        fileNotice = TextCatalog.string(editor.importLayouts(pending.text) ? "main_import_imported" : "main_import_not_imported")
    }

    private func savedWhen(_ ms: Int64) -> String {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let use24 = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == false
        return DisplayTime.recent(wallMs: ms, nowMs: now, use24Hour: use24, locale: .current)
    }

    private var saveTitle: String {
        guard let index = saving else { return "" }
        return TextCatalog.string(editor.config.slotExists(index) ? "dashboard_replace_slot_title" : "dashboard_save_slot_title", String(index + 1))
    }

    private var saveButton: String {
        guard let index = saving else { return "" }
        return TextCatalog.string(editor.config.slotExists(index) ? "dashboard_replace" : "dashboard_save")
    }

    private var restoreTitle: String {
        guard let index = restoring, let saved = editor.config.slot(index) else { return "" }
        return TextCatalog.string("dashboard_restore_title", DashboardConfig.displaySlotName(saved, index))
    }

    private func save() {
        guard let index = saving else { return }
        let saved = editor.config.slot(index)
        let shown = saved.map { DashboardConfig.displaySlotName($0, index) } ?? DashboardConfig.defaultSlotName(index)
        notice = editor.saveSlot(index, typed: typed, shown: shown)
            ? TextCatalog.string("dashboard_saved_to_slot", String(index + 1)) : TextCatalog.string("dashboard_save_layout_failed")
        saving = nil
    }

    private func restore() {
        guard let index = restoring, let saved = editor.config.slot(index) else { return }
        let words = WidgetsLayoutSheet.restoredWords(saved, index)
        restoring = nil
        // DashboardScreen.restoreLayoutSlot: Restored “name” on Android's toast, here the app's message line over Home.
        if editor.restoreSlot(index) {
            model.rides.notify(words)
            dismiss()
        } else {
            notice = TextCatalog.string("dashboard_restore_failed")
        }
    }
}

/// A dashboard layout file as Files saves and opens it: UTF-8 JSON, at most 1 MiB read (MainActivity.readLimited).
struct LayoutFileDocument: FileDocument {
    static let name = "volt-dashboards.json"
    static var readableContentTypes: [UTType] { [.json] }
    let text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents, let text = DashboardConfig.transferText(data) else { throw CocoaError(.fileReadCorruptFile) }
        self.text = text
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }

    /// A picked file's text, read up to 1 MiB (more is no layout file) and strictly UTF-8, as the restore path reads a
    /// layout file (DashboardConfig.transferText): malformed bytes refuse the file.
    static func read(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: DashboardConfig.maxTransferBytes + 1) else { return nil }
        return DashboardConfig.transferText(data)
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { return true }; return false }
}

/// DashboardScreen.ColumnSelector: Adaptive and 1-6, every one in sight (#sheets G16). Android's 90/48 dp chips scroll
/// sideways below ~420 dp, which cut the 5 and hid the 6 on a 393 pt iPhone; here the row steps down instead of
/// scrolling: one row of narrower chips, then Adaptive over 1-6, then Adaptive over two rows of three (the narrow-label
/// ladder: whole words, no smaller text, nothing cut). Too many columns for this screen: greyed; a tap explains.
struct DashboardColumnChoices: View {
    let usable: Int
    let selected: Int
    /// A tap: the choice and whether this screen has room for it.
    let choose: (Int, Bool) -> Void

    var body: some View {
        let digits = Array(1...DashboardConfig.maxColumns)
        let half = (digits.count + 1) / 2
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                chip(0)
                ForEach(digits, id: \.self) { chip($0) }
            }
            VStack(spacing: 4) {
                chip(0)
                HStack(spacing: 4) { ForEach(digits, id: \.self) { chip($0) } }
            }
            VStack(spacing: 4) {
                chip(0)
                HStack(spacing: 4) { ForEach(digits.prefix(half), id: \.self) { chip($0) } }
                HStack(spacing: 4) { ForEach(digits.dropFirst(half), id: \.self) { chip($0) } }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.background))
    }

    /// One choice: at least its word (Adaptive) or 48 pt (a digit; 48 tall) wide, sharing the row's width with the others.
    /// 48 keeps a digit a whole target (docs/development-notes.md: selector targets at least 48 dp): where one row would
    /// need narrower digits, the ladder takes its next rung.
    private func chip(_ choice: Int) -> some View {
        let available = choice == 0 || choice <= usable
        return Button { choose(choice, available) } label: {
            Text(choice == 0 ? TextCatalog.string("dashboard_adaptive") : String(choice))
                .font(VoltTypeSpec(.bold, 13, .subheadline).font).lineLimit(1).fixedSize()
                .foregroundStyle(choice == selected ? Color.white : VoltPalette.text)
                .padding(.horizontal, choice == 0 ? 12 : 6)
                .frame(minWidth: choice == 0 ? nil : 48, maxWidth: .infinity, minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(choice == selected ? VoltPalette.accent : VoltPalette.raised))
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .opacity(available ? 1 : 0.4)
        .accessibilityLabel(WidgetsLayoutSheet.columnsLabel(choice, available))
        .accessibilityAddTraits(choice == selected ? .isSelected : [])
        .accessibilityIdentifier("dashboard-columns-\(choice)")
    }
}

// MARK: the notice

/// Restore default widgets' notice (DashboardScreen.showNotice): a pill at the foot of the page, 12 above the home
/// indicator and 16 in from the sides, sliding 24 pt up over 220 ms as it comes and back down over 160 ms as it goes.
/// It reads "Defaults restored", with Undo when the restore joined Undo, for 5 s (2.5 s without Undo), and VoiceOver
/// hears it. The words are looked up as it's drawn.
struct WidgetsNoticeLayer: View {
    @ObservedObject var editor: WidgetsEditor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let travel: CGFloat = 24
    static let inMs = 220, outMs = 160

    /// "Defaults restored" for VoiceOver, queued behind what it's saying.
    static func announcement() -> NSAttributedString {
        NSAttributedString(string: TextCatalog.string("dashboard_defaults_restored"), attributes: [.accessibilitySpeechQueueAnnouncement: true])
    }

    var body: some View {
        ZStack {
            if let notice = editor.notice {
                WidgetsNoticePill(undo: notice.undo) { editor.noticeUndo() }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .identity
                                : .asymmetric(insertion: AnyTransition.offset(y: WidgetsNoticeLayer.travel).combined(with: .opacity)
                                                .animation(WidgetsEditMotion.standard(WidgetsNoticeLayer.inMs)),
                                              removal: AnyTransition.offset(y: WidgetsNoticeLayer.travel).combined(with: .opacity)
                                                .animation(WidgetsEditMotion.standard(WidgetsNoticeLayer.outMs))))
                    .id(notice.serial)
                    .task(id: notice.serial) {
                        // Queued, so the Layout sheet's closing and VoiceOver's focus move don't cut it off.
                        UIAccessibility.post(notification: .announcement, argument: WidgetsNoticeLayer.announcement())
                        try? await Task.sleep(nanoseconds: UInt64(WidgetsEditor.noticeSeconds(notice) * 1_000_000_000))
                        if !Task.isCancelled { editor.noticeEnded(notice.serial) }
                    }
            }
        }
    }
}

/// The notice's pill: 14 pt words on the text colour (light) or raised (dark), 14 pt corners, at least 48 tall, 16 in at
/// the start; Undo in bold, the accent 35% toward white, in its own 48 x 64 target. Android's dark Undo is the accent
/// itself (#E32B2F), only 3.16:1 on the dark pill; the iPhone takes the same 35% blend of it (#ED7578, about 5:1) for a
/// time-limited action (#1058 r1; IOS-ANDROID-DIFFERENCES).
struct WidgetsNoticePill: View {
    let undo: Bool
    let action: () -> Void

    static let fill = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x2A2B28) : UIColor(hex: 0x161716) })
    static let words = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xF4F5F0) : UIColor(hex: 0xF3F3F0) })
    /// blend(accent, white, .35): #E27175 from light's #D3252A, #ED7578 from dark's #E32B2F.
    static let undoInk = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: WidgetsNoticePill.darkUndoHex) : UIColor(hex: 0xE27175) })
    static let darkUndoHex: UInt32 = 0xED7578

    var body: some View {
        HStack(spacing: 8) {
            Text(TextCatalog.string("dashboard_defaults_restored"))
                .font(VoltTypeSpec(.regular, 14, .subheadline).font)
                .foregroundStyle(WidgetsNoticePill.words)
                .fixedSize(horizontal: false, vertical: true)
            if undo {
                Button(action: action) {
                    Text(TextCatalog.string("dashboard_undo"))
                        .font(VoltTypeSpec(.bold, 14, .subheadline).font)
                        .foregroundStyle(WidgetsNoticePill.undoInk)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 64, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(VoltPressStyle(tint: VoltPalette.accent.opacity(50.0 / 255), shape: .rounded(12)))
                .accessibilityIdentifier("dashboard-notice-action")
            }
        }
        .padding(.leading, 16).padding(.trailing, undo ? 4 : 16)
        .frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(WidgetsNoticePill.fill)
            .shadow(color: .black.opacity(0.19), radius: 6, y: 3))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard-notice")
    }
}
