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
    /// The card a finger is on (its grip or corner), whether it has lifted, and the touch-and-hold that lifts it.
    @State private var pressed: String?
    @State private var lifted = false
    @State private var hold: DispatchWorkItem?
    /// A touch on a grip or corner that a width change ended: the rest of it is ignored until it ends.
    @State private var voided = false
    /// A touch on a grip or corner (reset by SwiftUI when the gesture ends or is cancelled): a cancel puts the card down.
    @GestureState private var touching = false
    /// The single-action grip's menu (EditorBar.showActions) and a card's options (DashboardScreen.options).
    @State private var actionsFor: DashboardConfig.Widget?
    /// Grid.scrollFrame: the page scrolls while a lifted card is held near its top or bottom edge.
    @State private var edge = WidgetEdgeScroll()
    @State private var optionsFor: DashboardConfig.Widget?
    /// The note card whose note a tap opened while editing (DashboardScreen: the note's subtitle opens editText).
    @State private var noteFor: DashboardConfig.Widget?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    /// Editing has just started or ended (EditTransition): the grid takes no touch until its motion is over, and the
    /// cards don't jiggle yet.
    @State private var transitioning = false
    @State private var transitionToken = 0
    /// When the cards' jiggle (re)started; nil while they're still.
    @State private var jiggleStart: Date?
    /// The new card's reveal (WidgetReveal): its scroll, then its glow.
    @State private var revealRun = WidgetRevealRun()
    @State private var glow: Glow?

    /// The reveal's glow on one card: since when, and steady with Reduce Motion.
    struct Glow: Equatable { let id: String; let start: Date; let reduced: Bool; let serial: Int }

    static let gap: CGFloat = 10
    static let space = "widgets-grid"

    /// Volt's text size on top of the iPhone's (Android's ui.textScale × fontScale).
    static func textScale(_ typeSize: DynamicTypeSize) -> CGFloat {
        VoltPageColumn.systemScale(typeSize) * VoltTextScale.factor(for: .body)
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
        let g: GridLayout = gridLayout()
        return pickers(placed(stack(g), g))
    }

    /// What one drawing of the grid needs: the cells, the cards by id, the cell size, the rows they take and each card's
    /// place in the edit transition's order (by top, then left).
    struct GridLayout {
        let shown: [DashboardLayout.Cell]
        let byId: [String: DashboardConfig.Widget]
        let measure: Measure
        let rows: Int
        let order: [String: Int]
    }

    private func gridLayout() -> GridLayout {
        let scale: CGFloat = WidgetsGrid.textScale(typeSize)
        let shown: [DashboardLayout.Cell] = cells(scale: scale)
        let columns: Int = editor.gesture?.columns ?? editor.grid.columns
        let columnWidth: CGFloat = max(1, (width + WidgetsGrid.gap) / CGFloat(columns))
        let rowHeight: CGFloat = 64 * max(1, scale)
        let bottoms: [Int] = shown.map { (c: DashboardLayout.Cell) -> Int in c.y + c.h }
        var byId: [String: DashboardConfig.Widget] = [:]
        for widget in editor.config.widgets where byId[widget.id] == nil { byId[widget.id] = widget }
        var order: [String: Int] = [:]
        for (i, id) in WidgetsEditMotion.order(shown).enumerated() { order[id] = i }
        return GridLayout(shown: shown, byId: byId, measure: Measure(columnWidth: columnWidth, rowHeight: rowHeight), rows: bottoms.max() ?? 0,
                          order: order)
    }

    /// The cards over the moving card's preview outline.
    private func stack(_ g: GridLayout) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            preview(g.measure)
            ForEach(g.shown, id: \.id) { (cell: DashboardLayout.Cell) in cellCard(cell, g) }
            removalGhost(g.measure)
        }
    }

    /// The card just removed, as a fading picture where it was (WidgetRemovalEffect); none with Reduce Motion.
    @ViewBuilder
    private func removalGhost(_ measure: Measure) -> some View {
        if let r = editor.removal, !reduceMotion {
            let frame = WidgetsGrid.frame(r.cell, columnWidth: measure.columnWidth, rowHeight: measure.rowHeight)
            WidgetRemovalGhost {
                WidgetCard(widget: r.widget, state: state, connection: connection, actions: actions, size: frame.size)
                    .opacity(WidgetsEditMotion.dim)
                    .disabled(true)
                    .frame(width: frame.width, height: frame.height)
                    .background { editChrome(r.widget, lifted: false) }
            }
            .id("ghost-\(r.serial)")
            .zIndex(2)
            .alignmentGuide(.leading) { _ in -frame.minX }
            .alignmentGuide(.top) { _ in -frame.minY }
            .transition(.identity)
        }
    }

    @ViewBuilder
    private func preview(_ measure: Measure) -> some View {
        if let target = editor.gesture?.requested {
            previewOutline(WidgetsGrid.frame(target, columnWidth: measure.columnWidth, rowHeight: measure.rowHeight))
        }
    }

    @ViewBuilder
    private func cellCard(_ cell: DashboardLayout.Cell, _ g: GridLayout) -> some View {
        if let widget = g.byId[cell.id] { card(widget, cell: cell, measure: g.measure, index: g.order[cell.id] ?? 0, count: g.shown.count) }
    }

    /// The cards jiggle: editing, motion on, the edit transition over, Home in front and none of the grid's own sheets
    /// or the editor's tool sheets up (Grid.canJiggle: editing, no transition, animations on, the window focused and shown).
    private var jiggles: Bool {
        editor.editing && !reduceMotion && !transitioning && scenePhase == .active && editor.covers.isEmpty
            && sizing == nil && placing == nil && optionsFor == nil && noteFor == nil && actionsFor == nil
    }

    /// Editing started or ended: the transition's touch block for its length (none with Reduce Motion).
    private func editingChanged(_ now: Bool) {
        transitionToken += 1
        let token = transitionToken
        guard !reduceMotion else { transitioning = false; return }
        transitioning = true
        let ms = WidgetsEditMotion.duration(count: editor.displayed.count, leaving: !now)
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(ms) / 1000) { if token == transitionToken { transitioning = false } }
    }

    /// A card added from the palette: scroll it into view if it's off screen, then glow (revealAddedWidget).
    private func revealChanged(_ reveal: WidgetsEditor.Reveal?) {
        revealRun.cancel()
        glow = nil
        guard let reveal else { return }
        // After the layout that placed it.
        DispatchQueue.main.async {
            guard editor.reveal == reveal, let cell = editor.displayed.first(where: { $0.id == reveal.id }) else { return }
            let columns = max(1, editor.grid.columns)
            let frame = WidgetsGrid.frame(cell, columnWidth: max(1, (width + WidgetsGrid.gap) / CGFloat(columns)),
                                          rowHeight: 64 * max(1, WidgetsGrid.textScale(typeSize)))
            let reduced = reduceMotion
            revealRun.start(frame: frame, edge: edge, reduce: reduced) {
                guard editor.reveal == reveal else { return }
                glow = Glow(id: reveal.id, start: Date(), reduced: reduced, serial: reveal.serial)
                let ms = reduced ? WidgetsEditMotion.reducedGlowMs : WidgetsEditMotion.glowMs
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(ms) / 1000) {
                    guard glow?.serial == reveal.serial else { return }
                    glow = nil
                    editor.revealEnded(reveal.serial)
                }
            } cancelled: {
                if glow?.serial == reveal.serial { glow = nil }
                editor.revealEnded(reveal.serial)
            }
        }
    }

    /// The grid's size, coordinate space, measured width, motion and haptics.
    private func placed<V: View>(_ grid: V, _ g: GridLayout) -> some View {
        let height: CGFloat = max(100, (CGFloat(g.rows) * g.measure.rowHeight).rounded())
        // Cards gliding to new cells: 210 ms STANDARD (Grid.onLayout).
        let motion: Animation? = reduceMotion ? nil : WidgetsEditMotion.standard(WidgetsEditMotion.reflowMs)
        return grid
            // minWidth 0: the cards are placed from `width`, so the grid takes the width it's offered, never theirs, or a
            // window that narrows while Volt runs keeps the old width (the iPhone Duo turned upright when open).
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: height, alignment: .topLeading)
            .coordinateSpace(name: WidgetsGrid.space)
            .onGeometryChange(for: CGFloat.self) { (p: GeometryProxy) -> CGFloat in p.size.width } action: { (w: CGFloat) in width = w }
            // A fold or a turn mid-gesture: the card goes back and nothing is saved, as Android ends gestures on a fold;
            // the grid the finger was placing it in is gone.
            .onChange(of: width) { (old: CGFloat, _: CGFloat) in
                guard old > 0 else { return }
                // A reveal's destination was worked out at the old width: it ends (WidgetReveal.valid(): the outer view's
                // size changed).
                revealRun.cancel()
                guard pressed != nil else { return }
                cancelTouch()
                voided = true
            }
            .animation(motion, value: editor.revision)
            // Haptics as Android's: a lift as a card is taken, a tick at each new cell (Haptics.lift, Haptics.tick).
            .voltSensoryFeedback(.impact(weight: .medium), trigger: editor.gesture?.id) { (_: String?, new: String?) -> Bool in new != nil }
            .voltSensoryFeedback(.selection, trigger: editor.gesture?.requested) { (old: DashboardLayout.Cell?, new: DashboardLayout.Cell?) -> Bool in
                old != nil && new != nil
            }
            .accessibilityIdentifier("widgets-grid")
            .background(WidgetEdgeScroll.Finder(edge: edge))
            // EditTransition: no touch reaches a card while editing comes or goes (an old control never sends a quick tap
            // into a live card).
            .allowsHitTesting(!transitioning)
            .onChange(of: editor.editing) { (_: Bool, now: Bool) in editingChanged(now) }
            .onChange(of: jiggles, initial: true) { (_: Bool, on: Bool) in jiggleStart = on ? Date() : nil }
            .onChange(of: editor.reveal) { (_: WidgetsEditor.Reveal?, now: WidgetsEditor.Reveal?) in revealChanged(now) }
            .onChange(of: editor.removal?.serial) { (_: Int?, now: Int?) in
                guard let now else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(WidgetsEditMotion.removalMs) / 1000 + 0.05) { editor.removalEnded(now) }
            }
            .onChange(of: scenePhase) { (_: ScenePhase, now: ScenePhase) in if now != .active { revealRun.cancel() } }
            .onDisappear {
                revealRun.cancel()
                transitionToken += 1
                transitioning = false
            }
    }

    /// The pickers and menus the cards open, and the lifted card put back when a touch ends unseen.
    private func pickers<V: View>(_ grid: V) -> some View {
        let sizingRef = Binding<WidgetRef?>(get: { sizing.map(WidgetRef.init) }, set: { sizing = $0?.widget })
        let placingRef = Binding<WidgetRef?>(get: { placing.map(WidgetRef.init) }, set: { placing = $0?.widget })
        let optionsRef = Binding<WidgetRef?>(get: { optionsFor.map(WidgetRef.init) }, set: { optionsFor = $0?.widget })
        let noteRef = Binding<WidgetRef?>(get: { noteFor.map(WidgetRef.init) }, set: { noteFor = $0?.widget })
        // The grid now: the Size and Position pickers read their values again when it changes under them.
        let now: DashboardEdits.GridContext = editor.grid
        return grid
            .sheet(item: noteRef) { (ref: WidgetRef) in WidgetTextSheet.note(ref.widget, editor: editor) }
            .sheet(item: sizingRef) { (ref: WidgetRef) in WidgetSizeSheet(editor: editor, widget: ref.widget, grid: now) }
            .sheet(item: placingRef) { (ref: WidgetRef) in WidgetPositionSheet(editor: editor, widget: ref.widget, grid: now) }
            .sheet(item: optionsRef) { (ref: WidgetRef) in WidgetOptionsSheet(editor: editor, widget: ref.widget, adding: false) }
            // EditorBar.showActions: where the bar holds only the grip, its tap offers Move, Edit, Duplicate and Remove.
            .confirmationDialog(actionsTitle, isPresented: actionsShown, titleVisibility: .visible) { actionButtons }
            // A drag that ends without its end (a call, Control Center, the view rebuilt) puts the lifted card back.
            .onChange(of: touching) { (_: Bool, now: Bool) in
                guard !now else { return }
                DispatchQueue.main.async { voided = false; if pressed != nil { cancelTouch() } }
            }
            #if DEBUG
            .onAppear { openRenderOptions() }
            #endif
    }

    #if DEBUG
    /// Renders (-voltRender widgets-edit-options@<type>): that type's options open; widgets-named-edit-note: the note's
    /// editor, as a tap on the note opens it; widgets-edit-actions@<type>: what that card's grip's tap opens, on a
    /// five-column grid where the width allows one, the card made as small as it may be: its actions (Move, Edit,
    /// Duplicate, Remove) where the grip is all its bar holds (the Ride recorder at 393 pt), else the position picker, as in
    /// the app. Shortcuts never gets the grip-only bar (#923 r2 F05).
    private func openRenderOptions() {
        guard let screen = RenderSetup.current?.screen else { return }
        if screen == "widgets-named-edit-note" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { noteFor = editor.config.widgets.first { $0.type == "note" } }
            return
        }
        if screen.hasPrefix("widgets-edit-options@") {
            let type = String(screen.dropFirst("widgets-edit-options@".count))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { optionsFor = editor.config.widgets.first { $0.type == type } }
        }
        if screen.hasPrefix("widgets-edit-actions@") {
            let type = String(screen.dropFirst("widgets-edit-actions@".count))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                guard let widget = editor.config.widgets.first(where: { $0.type == type }) else { return }
                if DashboardLayout.maximumColumns(Float(width)) >= 5 { editor.chooseColumns(5) }
                editor.resize(widget, w: 1, h: 1)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                guard let widget = editor.config.widgets.first(where: { $0.type == type }) else { return }
                let columns = WidgetsGrid.columns(requested: max(0, editor.config.columnPreference()), width: width)
                let single = WidgetsGrid.gripOnly(editor.config, widget, columns: columns, width: width, scale: WidgetsGrid.textScale(typeSize))
                if single { actionsFor = widget } else { placing = widget }
            }
        }
    }
    #endif

    /// Whether a card's bar is the grip alone at this grid (WidgetEditBar.rule's single, on the card's drawn frame), so
    /// its grip's tap opens the actions rather than the position picker (moveGesture's release).
    static func gripOnly(_ config: DashboardConfig, _ widget: DashboardConfig.Widget, columns: Int, width: CGFloat, scale: CGFloat) -> Bool {
        let shown: [DashboardLayout.Cell] = config.layout(columns, nil, availableWidthDp: Float(width), gapDp: Float(gap), textScale: Float(scale))
        guard let cell = shown.first(where: { $0.id == widget.id }) else { return false }
        let columnWidth: CGFloat = max(1, (width + gap) / CGFloat(columns))
        let frame: CGRect = WidgetsGrid.frame(cell, columnWidth: columnWidth, rowHeight: 64 * max(1, scale))
        return WidgetEditBar<EmptyView>.rule(width: frame.width, height: frame.height, type: widget.type).single
    }

    private var actionsTitle: String { actionsFor.map { DashboardConfig.displayTitle($0) } ?? "" }
    private var actionsShown: Binding<Bool> { Binding(get: { actionsFor != nil }, set: { if !$0 { actionsFor = nil } }) }

    @ViewBuilder private var actionButtons: some View {
        if let widget = actionsFor {
            Button(TextCatalog.string("dashboard_move_widget")) { placing = widget }
            Button(TextCatalog.string("dashboard_edit_widget")) { optionsFor = widget }
            // Duplicate only where it can be done (one lock card, the widget limit). Android's menu greys it instead, but
            // iOS's dialog drops a disabled action altogether (rendered on iOS 26, #943 F07), so it's left out on purpose,
            // as before. Remove in the danger colour (destructive).
            if DashboardEdits.canDuplicate(editor.config, widget) {
                Button(TextCatalog.string("dashboard_duplicate_widget")) { editor.duplicate(widget) }
            }
            Button(TextCatalog.string("dashboard_remove_widget"), role: .destructive) { editor.remove(widget) }
        }
    }

    struct Measure { let columnWidth: CGFloat, rowHeight: CGFloat }

    /// A card's content opacity (Tile.content): dimmed while editing, in full while it's the card being moved or resized.
    static func contentOpacity(editing: Bool, inGesture: Bool) -> Double { editing && !inGesture ? WidgetsEditMotion.dim : 1 }

    /// The fade a card's content takes to its new opacity, by why it changed (EditTransition, beginGesture,
    /// finishGesture).
    static func contentAnimation(_ cause: WidgetsEditor.ContentCause, id: String, index: Int, count: Int) -> Animation {
        switch cause {
        case .entering: return WidgetsEditMotion.contentAnimation(index: index, count: count, leaving: false)
        case .leaving: return WidgetsEditMotion.contentAnimation(index: index, count: count, leaving: true)
        case .lifted(let lifted) where lifted == id: return WidgetsEditMotion.standard(WidgetsEditMotion.liftContentMs)
        case .dropped(let dropped) where dropped == id: return WidgetsEditMotion.standard(WidgetsEditMotion.dropContentMs)
        default: return WidgetsEditMotion.standard(WidgetsEditMotion.reflowMs)
        }
    }

    @ViewBuilder
    private func card(_ widget: DashboardConfig.Widget, cell: DashboardLayout.Cell, measure: Measure, index: Int, count: Int) -> some View {
        let frame = WidgetsGrid.frame(cell, columnWidth: measure.columnWidth, rowHeight: measure.rowHeight)
        let inGesture = editor.gesture?.id == widget.id
        let moving = inGesture && editor.gesture?.resize == false
        let resizing = inGesture && editor.gesture?.resize == true
        let placed = moving ? fingerFrame(frame) : frame
        let content = WidgetsGrid.contentOpacity(editing: editor.editing, inGesture: inGesture)
        let delay = WidgetsEditMotion.stagger(count: count, leaving: false) * index
        WidgetCard(widget: widget, state: state, connection: connection, actions: actions, size: frame.size)
            .opacity(content)
            .animation(VoltMotion.animation(WidgetsGrid.contentAnimation(editor.contentCause, id: widget.id, index: index, count: count), reduce: reduceMotion), value: content)
            .allowsHitTesting(!editor.editing)
            // Editing disables the card's own controls, for VoiceOver too (Tile: content disabled while editing).
            .disabled(editor.editing)
            .frame(width: frame.width, height: frame.height)
            .background { if editor.editing { editChrome(widget, lifted: inGesture) } }
            // The handles pop in card by card on the way into editing and fade on the way out (EditTransition).
            .overlay {
                if editor.editing {
                    editControls(widget, frame: frame, measure: measure)
                        .transition(WidgetsEditMotion.handleTransition(delayMs: delay, reduce: reduceMotion))
                }
            }
            // The resize corner flush with the card's own lower-right corner, as Android's (addFloating: Gravity.BOTTOM |
            // RIGHT), apart from the editor bar, which can run taller than a one-row card.
            .overlay(alignment: .bottomTrailing) {
                if editor.editing {
                    cornerHandle(widget, measure: measure)
                        .transition(WidgetsEditMotion.handleTransition(delayMs: delay, reduce: reduceMotion))
                }
            }
            // The reveal's glow round a card just added (WidgetReveal).
            .overlay { revealGlow(widget) }
            // A note's own tap target over it and over the editor's controls' touch margins, but not over their drawn
            // squares, which keep their taps (#927 r1 F01).
            .overlayPreferenceValue(WidgetNoteTarget.self) { (value: WidgetNoteTarget.Value) in noteTarget(widget, value) }
            // The card being moved or resized (beginGesture): at 94% over its 12 pt elevation, not scaled.
            .opacity(inGesture ? WidgetsEditMotion.liftedOpacity : 1)
            .shadow(color: .black.opacity(inGesture ? 0.25 : 0), radius: 12, y: 4)
            .zIndex(inGesture ? 1 : 0)
            .modifier(WidgetJiggle(id: widget.id, start: inGesture ? nil : jiggleStart))
            // Placed by alignment, so the card's own frame is where it shows (scrollTo finds it there).
            .alignmentGuide(.leading) { _ in -placed.minX }
            .alignmentGuide(.top) { _ in -placed.minY }
            // The card being resized follows its new cells over 140 ms; a moved card put down glides from the finger to its
            // cell over 180 ms (Grid.onLayout, finishGesture).
            .animation(VoltMotion.animation(WidgetsEditMotion.standard(WidgetsEditMotion.resizeMs), reduce: reduceMotion), value: resizing ? frame : nil)
            .animation(VoltMotion.animation(WidgetsEditMotion.standard(WidgetsEditMotion.dropMs), reduce: reduceMotion), value: moving)
            // A card comes and goes with its render, at once (a removed card leaves its ghost: removalGhost).
            .transition(.identity)
            .id("widget-type-" + widget.type)
    }

    @ViewBuilder
    private func revealGlow(_ widget: DashboardConfig.Widget) -> some View {
        if let glow, glow.id == widget.id {
            TimelineView(.animation(paused: glow.reduced)) { context in
                WidgetRevealGlow(strength: glow.reduced ? WidgetsEditMotion.reducedGlow
                                 : WidgetsEditMotion.glowStrength(elapsedMs: context.date.timeIntervalSince(glow.start) * 1000))
            }
        }
    }

    /// The card under the finger while it moves (Grid.followFinger).
    private func fingerFrame(_ frame: CGRect) -> CGRect {
        guard let finger else { return frame }
        return CGRect(x: finger.x - anchor.width, y: finger.y - anchor.height, width: frame.width, height: frame.height)
    }

    /// While editing, a tap on a note card's note opens its editor (the note's subtitle, tagged EDIT_ACTION, stays on when
    /// Tile.disableInputs turns the rest off). The card takes no touches then, so this target lies over it, on the note's
    /// place (at least 48 pt wide) within the card's bounds, and over the editor's controls but for where they're drawn
    /// (WidgetNoteTarget.shape); VoiceOver hears "<note>. Edit note".
    @ViewBuilder
    private func noteTarget(_ widget: DashboardConfig.Widget, _ value: WidgetNoteTarget.Value) -> some View {
        if editor.editing, widget.type == "note", let anchor = value.note {
            GeometryReader { (proxy: GeometryProxy) in
                let viewport: CGRect? = value.viewport.map { proxy[$0] }
                let place: CGRect = WidgetNoteTarget.place(proxy[anchor], card: CGRect(origin: .zero, size: proxy.size), viewport: viewport)
                let drawn: [CGRect] = value.drawn.map { proxy[$0] }
                if !place.isNull, !place.isEmpty {
                    Color.clear
                        .contentShape(WidgetNoteTarget.shape(place: place, drawn: drawn), eoFill: true)
                        .frame(width: place.width, height: place.height)
                        .onTapGesture { noteFor = widget }
                        .accessibilityElement()
                        .accessibilityLabel(NoteWidget.editSpoken(widget))
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { noteFor = widget }
                        .position(x: place.midX, y: place.midY)
                        .accessibilityIdentifier("widget-note-edit")
                }
            }
        }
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
            // Grid.animatePreview: the outline glides to its new cell over 150 ms.
            .animation(VoltMotion.animation(WidgetsEditMotion.standard(WidgetsEditMotion.previewMs), reduce: reduceMotion), value: frame)
            .accessibilityHidden(true)
    }

    private func editControls(_ widget: DashboardConfig.Widget, frame: CGRect, measure: Measure) -> some View {
        let name = DashboardConfig.displayTitle(widget)
        return ZStack(alignment: .topLeading) {
            WidgetEditBar(editor: editor, widget: widget, width: frame.width, height: frame.height, options: { optionsFor = widget }) {
                WidgetEditSquareLook(key: "grip", ink: VoltPalette.surface)
                    .highPriorityGesture(moveGesture(widget, frame: frame, measure: measure))
                    .accessibilityElement()
                    .accessibilityLabel(TextCatalog.string("dashboard_move_widget_named", name))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { placing = widget }
                    .accessibilityIdentifier("widget-grip:" + widget.type)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(4)
        // VoiceOver: the card's edits as actions (the pickers stand in for dragging).
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_move_widget_named", name))) { placing = widget }
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_resize_widget_named", name))) { sizing = widget }
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_edit_widget"))) { optionsFor = widget }
        .accessibilityActions {
            // Duplicate only where it can (not a lock card, not at the limit), as Android disables the button.
            if DashboardEdits.canDuplicate(editor.config, widget) {
                Button(TextCatalog.string("dashboard_duplicate_named", name)) { editor.duplicate(widget) }
            }
        }
        .accessibilityAction(named: Text(TextCatalog.string("dashboard_remove_named", name))) { editor.remove(widget) }
    }

    /// The resize corner (Tile.cornerHandle): drag to resize; a tap opens Size.
    private func cornerHandle(_ widget: DashboardConfig.Widget, measure: Measure) -> some View {
        WidgetCornerHandle()
            .highPriorityGesture(resizeGesture(widget, measure: measure))
            .accessibilityElement()
            .accessibilityLabel(TextCatalog.string("dashboard_resize_widget_named", DashboardConfig.displayTitle(widget)))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { sizing = widget }
    }

    /// Android's touch slop (8 dp) and long-press time (ViewConfiguration: 400 ms).
    static let slop: CGFloat = 8
    static let holdSeconds = 0.4

    /// The grip (EditorTouch): a touch and hold, or a drag past the slop, lifts the card, which then follows the finger,
    /// its top-left snapping to the nearest cell; a plain tap opens the Position picker.
    private func moveGesture(_ widget: DashboardConfig.Widget, frame: CGRect, measure: Measure) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(WidgetsGrid.space))
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { value in
                guard !voided else { return }
                if pressed != widget.id {
                    press(widget)
                    anchor = CGSize(width: value.startLocation.x - frame.minX, height: value.startLocation.y - frame.minY)
                    let work = DispatchWorkItem { lift(widget, resize: false) }
                    hold = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + WidgetsGrid.holdSeconds, execute: work)
                }
                if !lifted, hypot(value.translation.width, value.translation.height) > WidgetsGrid.slop { lift(widget, resize: false) }
                follow(value.location, measure: measure)
                guard lifted else { return }
                edge.start { follow($0, measure: measure) }
            }
            .onEnded { _ in
                guard !voided else { voided = false; return }
                let single = WidgetEditBar<EmptyView>.rule(width: frame.width, height: frame.height, type: widget.type).single
                release(widget) { if single { actionsFor = widget } else { placing = widget } }
            }
    }

    /// The finger at a point (grid coordinates): the lifted card follows, its top-left at the nearest cell.
    private func follow(_ point: CGPoint, measure: Measure) {
        finger = point
        edge.finger = point
        guard lifted else { return }
        let column = Int(((point.x - anchor.width) / measure.columnWidth).rounded())
        let row = Int(((point.y - anchor.height) / measure.rowHeight).rounded())
        editor.drag(column: column, row: row)
    }

    /// The corner: past the slop the card's size follows in whole cells, never under its minimum; a tap opens Size.
    private func resizeGesture(_ widget: DashboardConfig.Widget, measure: Measure) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(WidgetsGrid.space))
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { value in
                guard !voided else { return }
                if pressed != widget.id { press(widget) }
                if !lifted, hypot(value.translation.width, value.translation.height) > WidgetsGrid.slop { lift(widget, resize: true) }
                guard lifted else { return }
                let dw = Int((value.translation.width / measure.columnWidth).rounded())
                let dh = Int((value.translation.height / measure.rowHeight).rounded())
                editor.stretch(dw: dw, dh: dh, minimumWidth: editor.minimumWidth(widget)) { editor.minimumHeight(widget, columnsWide: $0) }
            }
            .onEnded { _ in
                guard !voided else { voided = false; return }
                release(widget) { sizing = widget }
            }
    }

    /// The touch went without an end: a lifted card goes back where it was (finishGesture(false)); nothing is saved.
    private func cancelTouch() {
        edge.stop()
        hold?.cancel()
        hold = nil
        if lifted { editor.cancelGesture() }
        pressed = nil
        lifted = false
        finger = nil
    }

    private func press(_ widget: DashboardConfig.Widget) {
        // A touch on the grid ends a reveal under way (Grid.dispatchTouchEvent: cancelWidgetReveal).
        revealRun.cancel()
        hold?.cancel()
        hold = nil
        pressed = widget.id
        lifted = false
    }

    private func lift(_ widget: DashboardConfig.Widget, resize: Bool) {
        guard pressed == widget.id, !lifted, editor.editing else { return }
        hold?.cancel()
        hold = nil
        lifted = true
        editor.begin(widget, resize: resize)
    }

    /// The finger leaves: a lifted card lands (and is saved and recorded if it moved); otherwise it was a tap.
    private func release(_ widget: DashboardConfig.Widget, tap: () -> Void) {
        edge.stop()
        hold?.cancel()
        hold = nil
        if lifted { editor.finishGesture(commit: true) } else if pressed == widget.id { tap() }
        pressed = nil
        lifted = false
        finger = nil
    }

    /// A card's frame: its cells, rounded at both edges, less the gap. Android (Grid.onMeasure/onLayout) rounds the left
    /// and right edges, but the top and the height each on their own (round(y × row), round(h × row) − 10 dp): in its
    /// pixels that moves a card's foot at most 1 px. Rounded to the iPhone's whole points, it moved it a whole point (9 pt
    /// under the setting tiles at the largest text, where a row is 64 × 53/17 = 199.5 pt), so the foot is rounded as
    /// the top is and the gap below a card is the grid's 10 pt at every text size.
    static func frame(_ cell: DashboardLayout.Cell, columnWidth: CGFloat, rowHeight: CGFloat) -> CGRect {
        let left = (CGFloat(cell.x) * columnWidth).rounded()
        let right = (CGFloat(cell.x + cell.w) * columnWidth).rounded()
        let top = (CGFloat(cell.y) * rowHeight).rounded()
        let bottom = (CGFloat(cell.y + cell.h) * rowHeight).rounded()
        return CGRect(x: left, y: top, width: max(1, right - left - gap), height: max(1, bottom - top - gap))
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
    static func toggleManualCharge(_ hub: ChargeScheduleHub, say: @escaping (String) -> Void) {
        guard let v = hub.view else { say(L.scheduleConnectYourScooter); return }
        if let blocked = v.manualBlockedReason { if let text = ChargeScheduleText.shown(blocked) { say(text) }; return }
        hub.setManual(!v.manualEnabled, say: say)
    }

    var lock: (Bool) -> Void = { _ in }
    var connect: (() -> Void)? = nil
    var connectTitle: String = L.connect
    var cancel: (() -> Void)? = nil
    /// Disconnect while connected (the lock widget's option): the simulation's exit, else the rider's Disconnect.
    var disconnect: (() -> Void)? = nil
    var quick: (String) -> Void = { _ in }
    var record: () -> Void = {}
    var open: (Route) -> Void = { _ in }
    /// A ride records (the recorder's card and its tint) and its clock ("4:05"), if one is known.
    var recording = false
    var recordingClock: String? = nil
    /// The recording's distance and measured energy, as the recorder card's detail shows them (refreshRecorder).
    var recordingParts: [String] = []
    /// The recorder card's arrow: the Ride page ("View rides").
    var viewRides: () -> Void = {}
    /// The last ride's phone files are still being written: the recorder can't start a ride (phoneSaving).
    var saving = false
    /// The scooter Home shows (its photo).
    var descriptor: DeviceDescriptor? = nil
    /// Settings › Home style's two readings, which an overview card with the stock pair shows (overviewKeys).
    var homeReadings: [String] = HomeReadings.defaults
    /// A card changed its own widget's settings (Usable ride energy's Set reference): the dashboard is saved.
    var widgetsChanged: () -> Void = {}
}

/// Grid.scrollFrame: while a lifted card is held within 64 pt of the page's visible top or bottom, the page scrolls 9 pt
/// a frame that way and the card follows the finger into the new rows. SwiftUI on iOS 17 can't scroll by an amount, so
/// the page's UIScrollView is found from a marker behind the grid.
final class WidgetEdgeScroll {
    weak var scroll: UIScrollView?
    weak var marker: UIView?
    /// The finger in grid coordinates, and where the card goes as the page moves under it.
    var finger: CGPoint?
    private var follow: ((CGPoint) -> Void)?
    private var timer: Timer?

    static let band: CGFloat = 64, step: CGFloat = 9

    func start(_ follow: @escaping (CGPoint) -> Void) {
        self.follow = follow
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        follow = nil
        finger = nil
    }

    private func tick() {
        guard let scroll, let marker, var finger, let follow else { return }
        let inset = scroll.adjustedContentInset
        let shown = marker.convert(CGPoint(x: 0, y: finger.y), to: scroll).y - scroll.contentOffset.y
        let speed = WidgetEdgeScroll.speed(shown, top: inset.top, bottom: scroll.bounds.height - inset.bottom)
        guard speed != 0 else { return }
        let lowest = -inset.top, highest = max(lowest, scroll.contentSize.height + inset.bottom - scroll.bounds.height)
        let next = min(highest, max(lowest, scroll.contentOffset.y + speed))
        let moved = next - scroll.contentOffset.y
        guard moved != 0 else { return }
        scroll.contentOffset.y = next
        finger.y += moved
        follow(finger)
    }

    /// The scroll for a finger `y` pt down the page's frame, whose visible part runs from `top` to `bottom`.
    static func speed(_ y: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        y < top + band ? -step : y > bottom - band ? step : 0
    }

    /// The marker: a plain view behind the grid that finds the scroll view around it once it's in a window.
    struct Finder: UIViewRepresentable {
        let edge: WidgetEdgeScroll
        func makeUIView(context: Context) -> Marker { let v = Marker(); v.edge = edge; v.isUserInteractionEnabled = false; return v }
        func updateUIView(_ view: Marker, context: Context) { view.edge = edge; view.find() }

        final class Marker: UIView {
            weak var edge: WidgetEdgeScroll?
            override func didMoveToWindow() { super.didMoveToWindow(); find() }
            func find() {
                var view = superview
                while let v = view, !(v is UIScrollView) { view = v.superview }
                edge?.scroll = view as? UIScrollView
                edge?.marker = self
            }
        }
    }
}
