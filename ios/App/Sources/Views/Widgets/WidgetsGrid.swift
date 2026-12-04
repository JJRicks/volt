// Widgets Home's grid (DashboardScreen's Grid): the scooter's dashboard (DashboardConfig) laid out at the column count
// Android picks for this width, each card measured as Android measures it. Columns: the stored choice (0 is Adaptive:
// a column per 150 pt, one to four), at most what the width allows (DashboardLayout.maximumColumns); a column is the
// width plus the 10 pt gap over the columns, a row 64 pt grown with text; a card spans its cells less the gap. The
// layout adapts to the measured width and text (DashboardConfig.layout with widths) without changing what's stored.

import SwiftUI
import UIKit
import VoltKit

struct WidgetsGrid: View {
    @ObservedObject var editor: WidgetsEditor
    let state: DashboardState
    @ObservedObject var connection: ScooterConnection
    let actions: WidgetActions
    @State private var width: CGFloat = 0
    /// The finger while moving a card (grid coordinates) and where on the card it took hold.
    @State private var finger: CGPoint?
    @State private var anchor: CGSize = .zero
    @State private var sizing: DashboardConfig.Widget?
    @State private var placing: DashboardConfig.Widget?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let gap: CGFloat = 10
    static let space = "widgets-grid"

    /// Volt's text size on top of the iPhone's (Android's ui.textScale × fontScale).
    static func textScale(_ typeSize: DynamicTypeSize) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits) * VoltTextScale.factor(for: .body)
    }

    /// The column count for a width (pt): Adaptive (0) or the stored choice within the width's maximum.
    static func columns(requested: Int, width: CGFloat) -> Int {
        if requested <= 0 { return max(1, min(4, Int(width / 150))) }
        return max(1, min(requested, DashboardLayout.maximumColumns(Float(width))))
    }

    /// The cells to draw: while a card moves, the stored layout around its preview (Grid.onMeasure's gesture branch);
    /// otherwise the layout adapted to the measured width and text. Records the grid for the edits.
    private func cells(scale: CGFloat) -> [DashboardLayout.Cell] {
        let config = editor.config
        if let g = editor.gesture { return config.layout(g.columns, g.id) }
        guard width > 0 else { return [] }
        let columns = WidgetsGrid.columns(requested: max(0, config.columnPreference()), width: width)
        let shown = config.layout(columns, nil, availableWidthDp: Float(width), gapDp: Float(WidgetsGrid.gap), textScale: Float(scale))
        editor.grid = DashboardEdits.GridContext(columns: columns, widthDp: Float(width), textScale: Float(scale))
        editor.displayed = shown
        return shown
    }

    var body: some View {
        let _ = editor.revision
        let scale = WidgetsGrid.textScale(typeSize)
        let shown = cells(scale: scale)
        let columns = editor.gesture?.columns ?? editor.grid.columns
        let columnWidth: CGFloat = max(1, (width + WidgetsGrid.gap) / CGFloat(columns))
        let rowHeight: CGFloat = 64 * max(1, scale)
        let rows: Int = shown.map { $0.y + $0.h }.max() ?? 0
        let byId: [String: DashboardConfig.Widget] = Dictionary(editor.config.widgets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let measure = Measure(columnWidth: columnWidth, rowHeight: rowHeight)
        ZStack(alignment: .topLeading) {
            Color.clear
            if let target = editor.gesture?.requested {
                previewOutline(WidgetsGrid.frame(target, columnWidth: columnWidth, rowHeight: rowHeight))
            }
            ForEach(shown, id: \.id) { cell in
                if let widget = byId[cell.id] {
                    card(widget, cell: cell, measure: measure)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: max(100, (CGFloat(rows) * rowHeight).rounded()), alignment: .topLeading)
        .coordinateSpace(name: WidgetsGrid.space)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: editor.revision)
        // Haptics as Android's: a lift as a card is taken, a tick at each new cell (Haptics.lift, Haptics.tick).
        .voltSensoryFeedback(.impact(weight: .medium), trigger: editor.gesture?.id) { _, new in new != nil }
        .voltSensoryFeedback(.selection, trigger: editor.gesture?.requested) { old, new in old != nil && new != nil }
        .accessibilityIdentifier("widgets-grid")
        .sheet(item: Binding(get: { sizing.map(WidgetRef.init) }, set: { sizing = $0?.widget })) { ref in
            WidgetSizeSheet(editor: editor, widget: ref.widget)
        }
        .sheet(item: Binding(get: { placing.map(WidgetRef.init) }, set: { placing = $0?.widget })) { ref in
            WidgetPositionSheet(editor: editor, widget: ref.widget)
        }
    }

    struct Measure { let columnWidth: CGFloat, rowHeight: CGFloat }

    @ViewBuilder
    private func card(_ widget: DashboardConfig.Widget, cell: DashboardLayout.Cell, measure: Measure) -> some View {
        let frame = WidgetsGrid.frame(cell, columnWidth: measure.columnWidth, rowHeight: measure.rowHeight)
        let moving = editor.gesture?.id == widget.id && editor.gesture?.resize == false
        let placed = moving ? fingerFrame(frame) : frame
        WidgetCard(widget: widget, state: state, connection: connection, actions: actions, size: frame.size)
            .opacity(editor.editing ? 0.4 : 1)
            .allowsHitTesting(!editor.editing)
            .frame(width: frame.width, height: frame.height)
            .background { if editor.editing { editChrome(widget, lifted: editor.gesture?.id == widget.id) } }
            .overlay { if editor.editing { editControls(widget, frame: frame, measure: measure) } }
            .scaleEffect(moving ? 1.03 : 1)
            .shadow(color: .black.opacity(moving ? 0.25 : 0), radius: 12, y: 4)
            .zIndex(moving ? 1 : 0)
            // Placed by alignment, so the card's own frame is where it shows (scrollTo finds it there).
            .alignmentGuide(.leading) { _ in -placed.minX }
            .alignmentGuide(.top) { _ in -placed.minY }
            .id("widget-type-" + widget.type)
    }

    /// The card under the finger while it moves (Grid.followFinger).
    private func fingerFrame(_ frame: CGRect) -> CGRect {
        guard let finger else { return frame }
        return CGRect(x: finger.x - anchor.width, y: finger.y - anchor.height, width: frame.width, height: frame.height)
    }

    /// Volt card while editing (Tile.chrome): surface, 20 pt corners, a faint edge; red while lifted.
    private func editChrome(_ widget: DashboardConfig.Widget, lifted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(VoltPalette.surface)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(lifted ? VoltPalette.accent : VoltPalette.text.opacity(0.12), lineWidth: lifted ? 1.5 : 1))
    }

    /// Where the moving card will land (Grid's preview bounds).
    private func previewOutline(_ frame: CGRect) -> some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(VoltPalette.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(VoltPalette.accent.opacity(0.08)))
            .frame(width: frame.width, height: frame.height)
            .alignmentGuide(.leading) { _ in -frame.minX }
            .alignmentGuide(.top) { _ in -frame.minY }
            .accessibilityHidden(true)
    }

    private func editControls(_ widget: DashboardConfig.Widget, frame: CGRect, measure: Measure) -> some View {
        let name = DashboardConfig.displayTitle(widget)
        return ZStack(alignment: .topLeading) {
            WidgetEditBar(editor: editor, widget: widget, width: frame.width, position: { placing = widget })
                .highPriorityGesture(moveGesture(widget, frame: frame, measure: measure))
                .frame(maxWidth: .infinity, alignment: .topLeading)
            WidgetCornerHandle(name: name) { sizing = widget }
                .highPriorityGesture(resizeGesture(widget, measure: measure))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .padding(4)
        // VoiceOver: the card's edits as actions (the pickers stand in for dragging).
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_move_widget_named", name))) { placing = widget }
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_resize_widget_named", name))) { sizing = widget }
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_duplicate_named", name))) { editor.duplicate(widget) }
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_remove_named", name))) { editor.remove(widget) }
    }

    /// The grip: past the touch slop the card lifts and follows the finger; its top-left snaps to the nearest cell.
    private func moveGesture(_ widget: DashboardConfig.Widget, frame: CGRect, measure: Measure) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(WidgetsGrid.space))
            .onChanged { value in
                if editor.gesture?.id != widget.id {
                    anchor = CGSize(width: value.startLocation.x - frame.minX, height: value.startLocation.y - frame.minY)
                    editor.begin(widget, resize: false)
                }
                finger = value.location
                let column = Int(((value.location.x - anchor.width) / measure.columnWidth).rounded())
                let row = Int(((value.location.y - anchor.height) / measure.rowHeight).rounded())
                editor.drag(column: column, row: row)
            }
            .onEnded { _ in
                finger = nil
                editor.finishGesture(commit: true)
            }
    }

    /// The corner: the card's size follows in whole cells, never under its minimum.
    private func resizeGesture(_ widget: DashboardConfig.Widget, measure: Measure) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(WidgetsGrid.space))
            .onChanged { value in
                if editor.gesture?.id != widget.id { editor.begin(widget, resize: true) }
                let dw = Int((value.translation.width / measure.columnWidth).rounded())
                let dh = Int((value.translation.height / measure.rowHeight).rounded())
                editor.stretch(dw: dw, dh: dh, minimumWidth: editor.minimumWidth(widget)) { editor.minimumHeight(widget, columnsWide: $0) }
            }
            .onEnded { _ in editor.finishGesture(commit: true) }
    }

    /// A card's frame: its cells, rounded at both edges as Android rounds them, less the gap.
    static func frame(_ cell: DashboardLayout.Cell, columnWidth: CGFloat, rowHeight: CGFloat) -> CGRect {
        let left = (CGFloat(cell.x) * columnWidth).rounded()
        let right = (CGFloat(cell.x + cell.w) * columnWidth).rounded()
        let top = (CGFloat(cell.y) * rowHeight).rounded()
        let height = (CGFloat(cell.h) * rowHeight).rounded() - gap
        return CGRect(x: left, y: top, width: max(1, right - left - gap), height: max(1, height))
    }
}

/// A widget as a sheet's item.
struct WidgetRef: Identifiable {
    let widget: DashboardConfig.Widget
    var id: String { widget.id }
}

/// What a card can do on Home (the dashboard's DashboardActions).
struct WidgetActions {
    /// MainActivity.toggleManualCharge: no scooter says connect; a blocked schedule says why; else the schedule flips.
    static func toggleManualCharge(_ hub: ChargeScheduleHub, say: (String) -> Void) {
        guard let v = hub.view else { say(L.scheduleConnectYourScooter); return }
        if let blocked = v.manualBlockedReason { if let text = ChargeScheduleText.shown(blocked) { say(text) }; return }
        hub.setManual(!v.manualEnabled)
    }

    var lock: (Bool) -> Void = { _ in }
    var connect: (() -> Void)? = nil
    var connectTitle: String = L.connect
    var cancel: (() -> Void)? = nil
    var quick: (String) -> Void = { _ in }
    var record: () -> Void = {}
    var open: (Route) -> Void = { _ in }
    /// A ride records (the recorder's card and its tint) and its clock ("4:05"), if one is known.
    var recording = false
    var recordingClock: String? = nil
    /// The scooter Home shows (its photo).
    var descriptor: DeviceDescriptor? = nil
}
