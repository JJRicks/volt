// A widget's options (DashboardScreen.options), opened from its editor bar's gear, its actions menu's Edit, VoiceOver's
// Edit widget, and the Add widget list (a new card joins Home only at this sheet's Save, as pendingAddedWidgetId keeps
// it out on Android). In Android's order: the title field (saved at Save or as the sheet closes), then the type's own
// rows (Quick settings, Show Disconnect, Scooter name, Parameter, Readings, Note, Advertised capacity, the gauge's
// scale), the time window and Y axis for charts, the colour swatches, and Save. A row's own picker or field opens in
// this sheet's stack and comes back to the options when it's saved, as Android reopens them. A change to a card already
// on Home is saved at once (changedWidget); none of them joins Undo, as on Android.

import SwiftUI
import VoltKit

struct WidgetOptionsSheet: View {
    @ObservedObject var editor: WidgetsEditor
    let widget: DashboardConfig.Widget
    let adding: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// The field and the title it opened with, seeded here rather than on appear: an assignment after the field is
    /// drawn reads as typing, and the length filter would cut an earlier build's longer title (#855 r1 F01).
    @State private var title: String
    @State private var shownTitle: String
    @State private var page: WidgetOptionsPage?
    /// Bumped by every change, so the rows show the widget's new values (it is a class).
    @State private var tick = 0
    /// A new card's readings put Home style's two back to the stock pair: done at its Save, never if it's closed
    /// (#813 r1 F09).
    @State private var forgetHomeAtSave = false

    init(editor: WidgetsEditor, widget: DashboardConfig.Widget, adding: Bool) {
        self.editor = editor
        self.widget = widget
        self.adding = adding
        let shown = DashboardConfig.displayTitle(widget)
        _title = State(initialValue: shown)
        _shownTitle = State(initialValue: shown)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    WidgetOptionsLabel(text: TextCatalog.string("dashboard_title"))
                    WidgetOptionsField(placeholder: "", text: $title, limit: WidgetOptions.titleLimit)
                        .accessibilityLabel(TextCatalog.string("dashboard_widget_title"))
                        .accessibilityIdentifier("widget-options-title")
                    settings
                    windows
                    colors
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 16)
                .id(tick)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { saveButton }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(DashboardConfig.typeName(widget.type))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(TextCatalog.string("common_close")) { dismiss() }
                        .accessibilityLabel(TextCatalog.string("dashboard_close_widget_options"))
                }
            }
            .navigationDestination(item: $page) { destination($0) }
        }
        // Closing keeps a typed title, as Android's sheet applies it on dismiss.
        .onDisappear { applyTitle() }
        .accessibilityIdentifier("widget-options")
    }

    // MARK: rows

    @ViewBuilder private var settings: some View {
        // The simulation's scooter isn't a saved one: no Scooter name to change there (#813 r1 F02).
        let simulating = model.connection?.isSimulated == true
        let rows = WidgetOptionsSheet.rows(widget.type).filter { !(simulating && $0 == "name") }
        if !rows.isEmpty {
            SettingsGroup {
                ForEach(Array(rows.enumerated()), id: \.element) { index, row in
                    if index > 0 { SettingsDivider() }
                    self.row(row)
                }
            }
            .padding(.top, 12 - VoltMetrics.cardGap)
        }
    }

    /// The type's rows, in options' order.
    static func rows(_ type: String) -> [String] {
        var out: [String] = []
        if type == "quick" || type == "shortcuts" { out.append("quick") }
        if DashboardEdits.lockType(type) { out.append("disconnect") }
        if type == "scooter" { out.append("name") }
        if ["metric", "gauge", "live", "history"].contains(type) { out.append("metric") }
        if ["readings", "battery", "scooter", "overview", "tiles"].contains(type) { out.append("readings") }
        if type == "note" { out.append("note") }
        if type == "capacity" { out.append("capacity") }
        if type == "gauge" { out += ["minimum", "maximum"] }
        return out
    }

    @ViewBuilder private func row(_ row: String) -> some View {
        switch row {
        case "quick":
            optionRow(TextCatalog.string("dashboard_quick_settings"),
                      TextCatalog.plural("dashboard_selected_count", widget.quickActions.count, widget.quickActions.count), "grid", .quick)
        case "disconnect":
            SettingsToggleRow(title: TextCatalog.string("dashboard_show_disconnect"), isOn: Binding(
                get: { widget.showDisconnect },
                set: { widget.showDisconnect = $0; changed() }))
                .accessibilityLabel(TextCatalog.string("dashboard_show_disconnect_connected"))
                .accessibilityIdentifier("widget-options-disconnect")
        case "name":
            optionRow(TextCatalog.string("dashboard_scooter_name"), model.activeScooter.map(model.displayName) ?? "", "scooter", .rename)
        case "metric":
            optionRow(TextCatalog.string("dashboard_parameter"), WidgetOptionsSheet.metricName(widget.metric),
                      WidgetReadings.glyph(widget.metric), .metric)
        case "readings":
            optionRow(TextCatalog.string("dashboard_readings"),
                      TextCatalog.plural("dashboard_selected_count", widget.keys.count, widget.keys.count), "stats", .readings)
        case "note":
            optionRow(TextCatalog.string("dashboard_note"), DashboardConfig.displayNote(widget), "text", .note)
        case "capacity":
            optionRow(TextCatalog.string("dashboard_advertised_capacity"), WidgetOptions.ratingLabel(widget, model.homeDescriptor), "battery", .capacity)
        case "minimum":
            optionRow(TextCatalog.string("dashboard_scale_minimum"), scaleSummary(widget.minimum), "speed", .scale(maximum: false))
        default:
            optionRow(TextCatalog.string("dashboard_scale_maximum"), scaleSummary(widget.maximum), "speed", .scale(maximum: true))
        }
    }

    private func optionRow(_ title: String, _ value: String, _ icon: String, _ to: WidgetOptionsPage) -> some View {
        Button { page = to } label: {
            HStack(spacing: VoltMetrics.rowIconGap) {
                WidgetGlyph(key: icon, size: 20).foregroundStyle(VoltPalette.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    if !value.isEmpty {
                        Text(value).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").voltSymbol(13, weight: .semibold).foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("widget-options-row:" + to.id)
    }

    @ViewBuilder private var windows: some View {
        if ["live", "history", "health", "capacity"].contains(widget.type) {
            let options = WidgetOptions.windowOptions(widget.type)
            WidgetOptionsLabel(text: TextCatalog.string(widget.type == "capacity" ? "dashboard_ride_data_window" : "dashboard_time_window"))
            WidgetOptionSegments(title: TextCatalog.string("dashboard_time_window"), labels: options.map(WidgetOptions.shortWindow),
                                 choice: options.firstIndex(of: widget.windowMs) ?? 0, tag: "window") { i in
                widget.windowMs = options[i]; changed()
            }
        }
        if ["live", "history", "health"].contains(widget.type) {
            WidgetOptionsLabel(text: TextCatalog.string("dashboard_y_axis"))
            WidgetOptionSegments(title: TextCatalog.string("dashboard_y_axis"),
                                 labels: [TextCatalog.string("dashboard_relative"), TextCatalog.string("dashboard_absolute")],
                                 choice: widget.absoluteAxis ? 1 : 0, tag: "axis") { i in
                widget.absoluteAxis = i == 1; changed()
            }
        }
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            WidgetOptionsLabel(text: TextCatalog.string("dashboard_color"))
            HStack(spacing: 0) {
                ForEach(0..<WidgetOptionsSheet.swatches.count, id: \.self) { i in
                    let chosen = Int(widget.color) == i
                    Button { widget.color = Int32(i); changed() } label: {
                        ZStack {
                            Circle().fill(WidgetOptionsSheet.swatches[i].color).frame(width: chosen ? 28 : 34, height: chosen ? 28 : 34)
                            if chosen { Circle().strokeBorder(VoltPalette.text, lineWidth: 2.5).frame(width: 41.5, height: 41.5) }
                        }
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(TextCatalog.string(WidgetOptionsSheet.swatches[i].name))
                    .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier("widget-options-color:" + String(i))
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// Ui.accent, blue, orange and danger, by their names.
    static let swatches: [(name: String, color: Color)] = [
        ("dashboard_color_red", VoltPalette.accent),
        ("dashboard_color_blue", Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0x8FC2FF) : UIColor(hex: 0x2F6DB5) })),
        ("dashboard_color_amber", Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xE8A23A) : UIColor(hex: 0xA8650F) })),
        ("dashboard_color_rose", Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: 0xFF6B6E) : UIColor(hex: 0xC21F2E) }))
    ]

    /// A new card's Save resets Home style's two only if a stock-pair pick armed it and the card still ends on the stock
    /// pair: a later pick of another pair disarms it (#813 r2 F03).
    static func forgetsHome(armed: Bool, _ widget: DashboardConfig.Widget) -> Bool {
        armed && widget.type == "overview" && HomeReadings.followsHome(widget.keys)
    }

    private var saveButton: some View {
        Button {
            applyTitle()
            if adding {
                if editor.add(widget), WidgetOptionsSheet.forgetsHome(armed: forgetHomeAtSave, widget) { model.forgetHomeReadings() }
            } else { editor.optionsChanged() }
            dismiss()
        } label: {
            Text(TextCatalog.string("dashboard_save_checked"))
                .font(VoltType.button.font).foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.accent))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TextCatalog.string("dashboard_save_widget_options"))
        .accessibilityIdentifier("widget-options-save")
        .padding(.horizontal, VoltMetrics.pageSide)
        .padding(.top, 12).padding(.bottom, 8)
        .background(VoltPalette.background)
    }

    // MARK: pages

    @ViewBuilder private func destination(_ to: WidgetOptionsPage) -> some View {
        switch to {
        case .quick:
            WidgetShortcutsPage(widget: widget) { changed() }
        case .rename:
            WidgetTextPage(title: TextCatalog.string("main_rename_title"), initial: model.activeScooter?.name ?? "", limit: 48,
                           multiline: false, save: TextCatalog.string("main_rename_save")) { typed in
                if let error = WidgetTextSheet.renamed(typed, model) { return error }
                done()
                return nil
            }
        case .metric:
            WidgetMetricPicker(current: widget.metric) { key in widget.metric = key; changed(); done() }
        case .readings:
            WidgetReadingsPicker(widget: widget, forgetHome: { if adding { forgetHomeAtSave = true } else { model.forgetHomeReadings() } },
                                 keepHome: { forgetHomeAtSave = false }) {
                changed(); done()
            }
        case .note:
            let shown = DashboardConfig.displayNote(widget)
            WidgetTextPage(title: TextCatalog.string("dashboard_note"), initial: shown, limit: WidgetOptions.noteLimit,
                           multiline: true, save: TextCatalog.string("dashboard_save")) { typed in
                widget.note = WidgetOptions.noteToSave(typed, saved: widget.note, shown: shown)
                changed(); done()
                return nil
            }
        case .capacity:
            WidgetCapacityPage(widget: widget, modelKnown: ModelRegistry.ratedWh(model.homeDescriptor) != nil) { changed(); done() }
        case .scale(let maximum):
            WidgetScalePage(widget: widget, maximum: maximum, units: UnitPreferences.units(model.settings),
                            temperature: UnitPreferences.temperature(model.settings)) { changed(); done() }
        }
    }

    private func done() { page = nil }

    private func changed() {
        // A card on Home saves at once; a new one waits for Save.
        if !adding { editor.optionsChanged() }
        tick += 1
    }

    private func applyTitle() {
        guard let value = WidgetOptions.titleToSave(title, saved: widget.title, shown: shownTitle) else { return }
        widget.title = value
        shownTitle = value
        if !adding { editor.optionsChanged() }
    }

    private func scaleSummary(_ value: Double) -> String {
        WidgetOptions.scaleSummary(widget, value, units: UnitPreferences.units(model.settings),
                                   temperature: UnitPreferences.temperature(model.settings))
    }

    /// The Parameter row's value (options: label(widget.metric), DashboardScreen.cardLabel).
    static func metricName(_ key: String) -> String { WidgetReadings.cardLabel(key) }
}

enum WidgetOptionsPage: Hashable, Identifiable {
    case quick, rename, metric, readings, note, capacity
    case scale(maximum: Bool)
    var id: String {
        switch self {
        case .quick: return "quick"
        case .rename: return "name"
        case .metric: return "metric"
        case .readings: return "readings"
        case .note: return "note"
        case .capacity: return "capacity"
        case .scale(let maximum): return maximum ? "maximum" : "minimum"
        }
    }
}

/// options' sheetLabel: 13 pt muted, 14 above and 8 below.
struct WidgetOptionsLabel: View {
    let text: String
    var body: some View {
        Text(text).font(VoltTypeSpec(.regular, 13, .footnote).font).foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 2).padding(.top, 14 - VoltMetrics.cardGap).padding(.bottom, 8 - VoltMetrics.cardGap)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The options' text field: 15 pt on the surface, an outline, 14 pt corners, 52 pt at least; typing past `limit` stops.
struct WidgetOptionsField: View {
    let placeholder: String
    @Binding var text: String
    let limit: Int
    var multiline = false
    var keyboard: UIKeyboardType = .default
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if multiline {
                TextField(placeholder, text: $text, axis: .vertical).lineLimit(3...8)
            } else {
                TextField(placeholder, text: $text).keyboardType(keyboard)
            }
        }
        .font(VoltTypeSpec(.regular, 15, .body).font)
        .foregroundStyle(VoltPalette.text)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(minHeight: 52)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(scheme == .dark ? VoltPalette.background : VoltPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
        // Android's LengthFilter: only what an edit inserts is limited, in UTF-16 units (as the layout file's checks
        // count a title or note); text already there, an earlier build's longer title included, is never shortened.
        .onChange(of: text) { old, new in
            let kept = WidgetOptions.lengthFiltered(old: old, new: new, limit: limit)
            if kept != new { text = kept }
        }
    }
}

/// SegmentedSelector in the options: one rounded track, its choices at their natural widths sharing the width when
/// they fit, else scrolling sideways; the chosen one on the accent. Each is read as "Time window, 1 h".
struct WidgetOptionSegments: View {
    let title: String
    let labels: [String]
    let choice: Int
    let tag: String
    let select: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var width: CGFloat = 0

    var body: some View {
        let track = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(labels.indices, id: \.self) { i in chip(i).id(i) }
                }
                .padding(4)
                .frame(minWidth: width)
                .fixedSize(horizontal: false, vertical: true)
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onAppear { reader.scrollTo(choice, anchor: .center) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background(track.fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
        .overlay(track.strokeBorder(VoltPalette.outline, lineWidth: 1))
        .clipShape(track)
        .accessibilityElement(children: .contain)
    }

    private func chip(_ i: Int) -> some View {
        let chosen = i == choice
        return Button { if !chosen { select(i) } } label: {
            Text(labels[i])
                .font(VoltTypeSpec(.bold, 13, .subheadline).font)
                .lineLimit(1).fixedSize()
                .foregroundStyle(chosen ? Color.white : VoltPalette.text)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 48)
                .frame(minWidth: 48)
                .background { if chosen { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.accent) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(TextCatalog.string("ui_selector_choice", title, labels[i]))
        .accessibilityAddTraits(chosen ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("widget-options-" + tag + ":" + String(i))
    }
}

// MARK: a row's own pages

/// editText and Scooter name: a field and Save; `save` returns an error to show under the field, or nil when done.
struct WidgetTextPage: View {
    let title: String
    let initial: String
    let limit: Int
    let multiline: Bool
    let save: String
    let apply: (String) -> String?
    /// Seeded with `initial` here, never on appear, so the length filter never cuts a longer saved note or name (#855 r1 F01).
    @State private var text: String
    @State private var error: String?
    @FocusState private var focused: Bool

    init(title: String, initial: String, limit: Int, multiline: Bool, save: String, apply: @escaping (String) -> String?) {
        self.title = title
        self.initial = initial
        self.limit = limit
        self.multiline = multiline
        self.save = save
        self.apply = apply
        _text = State(initialValue: initial)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WidgetOptionsField(placeholder: "", text: $text, limit: limit, multiline: multiline)
                    .focused($focused)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("widget-options-text")
                if let error {
                    Text(error).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.top, 12)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(save) { error = apply(text) }.accessibilityIdentifier("widget-options-text-save")
            }
        }
        .onAppear { focused = true }
    }
}

/// A text page on its own sheet, with Cancel (Android's editText and renameScooter dialogs: a title, the field, Cancel and
/// Save): the note a tap opens while editing, and the scooter's name from the header's pencil. `apply` returns an error
/// to show under the field, or nil, and then the sheet closes.
struct WidgetTextSheet: View {
    let title: String
    let initial: String
    let limit: Int
    let multiline: Bool
    let save: String
    let apply: (String) -> String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WidgetTextPage(title: title, initial: initial, limit: limit, multiline: multiline, save: save) { typed in
                let error = apply(typed)
                if error == nil { dismiss() }
                return error
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(TextCatalog.string("common_cancel")) { dismiss() }.accessibilityIdentifier("widget-text-cancel")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The note's editor (DashboardScreen.editText on a note): it edits as shown (the shipped example's note in the
    /// current language), and a note left as shown keeps its saved text; Save saves the dashboard (changedWidget).
    static func note(_ widget: DashboardConfig.Widget, editor: WidgetsEditor) -> WidgetTextSheet {
        let shown = DashboardConfig.displayNote(widget)
        return WidgetTextSheet(title: TextCatalog.string("dashboard_note"), initial: shown, limit: WidgetOptions.noteLimit,
                               multiline: true, save: TextCatalog.string("dashboard_save")) { typed in
            widget.note = WidgetOptions.noteToSave(typed, saved: widget.note, shown: shown)
            editor.optionsChanged()
            return nil
        }
    }

    /// MainActivity.renameScooter: the saved name to edit, Save refuses an empty name (and a scooter that isn't saved).
    static func rename(_ model: AppModel) -> WidgetTextSheet {
        WidgetTextSheet(title: TextCatalog.string("main_rename_title"), initial: model.activeScooter?.name ?? "", limit: 48,
                        multiline: false, save: TextCatalog.string("main_rename_save")) { typed in
            WidgetTextSheet.renamed(typed, model)
        }
    }

    /// The rename's Save (MainActivity.renameScooter's positive button): the trimmed name, or why it can't be saved.
    static func renamed(_ typed: String, _ model: AppModel) -> String? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return TextCatalog.string("main_rename_empty") }
        return model.renameActiveScooter(name) ? nil : TextCatalog.string("main_rename_first")
    }
}

/// advertisedCapacity: the energy in Wh (empty for the model's rating where Volt knows it), Use model rating, and Save.
struct WidgetCapacityPage: View {
    let widget: DashboardConfig.Widget
    let modelKnown: Bool
    let done: () -> Void
    @State private var text = ""
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    WidgetOptionsField(placeholder: modelKnown ? TextCatalog.string("dashboard_capacity_hint") : TextCatalog.string("units_watt_hour"),
                                       text: $text, limit: 12, keyboard: .decimalPad)
                        .accessibilityLabel(TextCatalog.string("dashboard_capacity_input"))
                        .accessibilityIdentifier("widget-options-capacity")
                    Text(TextCatalog.string("units_watt_hour")).font(VoltTypeSpec(.regular, 15, .body).font).foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
                if let error { Text(error).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText).padding(.horizontal, 4) }
                if modelKnown {
                    Button(TextCatalog.string("dashboard_use_model_rating")) { widget.advertisedWh = 0; done() }
                        .font(VoltType.button.font).foregroundStyle(VoltPalette.accentText)
                        .frame(minHeight: 48)
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.top, 12)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(TextCatalog.string("dashboard_advertised_capacity"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(TextCatalog.string("dashboard_save")) {
                    guard let n = WidgetOptions.capacity(text) else { error = TextCatalog.string("dashboard_capacity_limit"); return }
                    widget.advertisedWh = n
                    done()
                }
            }
        }
        .onAppear { text = WidgetOptions.capacityText(widget.advertisedWh) }
    }
}

/// scale: one end of the gauge in the rider's units, kept above the minimum or below the maximum.
struct WidgetScalePage: View {
    let widget: DashboardConfig.Widget
    let maximum: Bool
    let units: String
    let temperature: String
    let done: () -> Void
    @State private var text = ""
    @State private var input: GaugeScaleInput?
    @State private var error: String?

    var body: some View {
        let unit = StatsChartRules.unitSymbol(StatsChartRules.unit(widget.metric, units: units, temperature: temperature))
        let name = TextCatalog.string(maximum ? "dashboard_scale_maximum" : "dashboard_scale_minimum")
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    WidgetOptionsField(placeholder: "", text: $text, limit: 24, keyboard: .numbersAndPunctuation)
                        .accessibilityLabel(unit.isEmpty ? name
                                            : TextCatalog.string(maximum ? "dashboard_scale_maximum_in" : "dashboard_scale_minimum_in", unit))
                        .accessibilityIdentifier("widget-options-scale")
                    if !unit.isEmpty {
                        Text(unit).font(VoltTypeSpec(.regular, 15, .body).font).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
                    }
                }
                if let error { Text(error).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText).padding(.horizontal, 4) }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.top, 12)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(TextCatalog.string("dashboard_save")) {
                    guard let input, let n = WidgetOptions.scale(text, input, widget, maximum: maximum, units: units, temperature: temperature) else {
                        error = maximum
                            ? TextCatalog.string("dashboard_must_be_above", WidgetOptions.scaleSummary(widget, widget.minimum, units: units, temperature: temperature))
                            : TextCatalog.string("dashboard_must_be_below", WidgetOptions.scaleSummary(widget, widget.maximum, units: units, temperature: temperature))
                        return
                    }
                    if maximum { widget.maximum = n } else { widget.minimum = n }
                    done()
                }
            }
        }
        .onAppear {
            let opened = WidgetOptions.scaleInput(widget, maximum: maximum, units: units, temperature: temperature)
            input = opened
            text = opened.text
        }
    }
}

/// chooseMetric: every reading in Telemetry's catalogue under a search field, each its icon, full name and group;
/// tapping one picks it.
struct WidgetMetricPicker: View {
    let current: String
    let pick: (String) -> Void
    @State private var query = ""

    var body: some View {
        let metrics = Telemetry().metrics.filter { WidgetMetricPicker.matches($0, query) }
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                WidgetSearchField(hint: TextCatalog.string("dashboard_search_parameters"), query: $query)
                SettingsGroup {
                    ForEach(Array(metrics.enumerated()), id: \.element.key) { (index: Int, metric: Metric) in
                        if index > 0 { SettingsDivider() }
                        row(metric)
                    }
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.bottom, 24)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(TextCatalog.string("dashboard_choose_parameter"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ metric: Metric) -> some View {
        let chosen: Bool = metric.key == current
        return Button { pick(metric.key) } label: {
            HStack(spacing: 12) {
                HomeReadingGlyph.view(HomeReadingGlyph.featureIcon(metric.key), size: 20).foregroundStyle(VoltPalette.accentText)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ScooterReadingLabels.full(metric.key, fallback: metric.label)).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                    Text(ScooterReadingLabels.group(metric.group)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if chosen { Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText).accessibilityHidden(true) }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("metric-choice:" + metric.key)
    }

    /// chooseMetric's filter: the English name, group and key, or the shown name and group, hold the folded query.
    static func matches(_ metric: Metric, _ raw: String) -> Bool {
        let q = HomeReadingsText.fold(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        if q.isEmpty { return true }
        return HomeReadingsText.fold(metric.label + metric.group + metric.key).contains(q)
            || HomeReadingsText.fold(ScooterReadingLabels.full(metric.key, fallback: metric.label) + ScooterReadingLabels.group(metric.group) + metric.key).contains(q)
    }
}

/// The pickers' search field (ui.styleSearch).
struct WidgetSearchField: View {
    let hint: String
    @Binding var query: String
    /// What VoiceOver says for the field, where it isn't the hint (the shortcut picker's "Search quick settings").
    var spoken: String? = nil
    var body: some View {
        TextField(hint, text: $query)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(VoltType.body.font)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
            .accessibilityLabel(spoken ?? hint)
    }
}

/// chooseReadings: a draft of the card's readings (an overview card following Home style starts from Home style's two),
/// the count ("2 of 4 selected"), the picked ones on top in their order, then every reading to tick, greyed at the
/// limit; Save keeps the order picked. Reading tiles need one; the Home cards show up to four, the lists twelve.
struct WidgetReadingsPicker: View {
    let widget: DashboardConfig.Widget
    /// forgetHomeReadings, or for a card not yet on Home, at its options' Save.
    let forgetHome: () -> Void
    /// A later pick that leaves Home style's two as they are (Home's own pair re-picked on a card following them): an
    /// earlier stock-pair pick's reset is called off (#813 r3).
    var keepHome: () -> Void = {}
    let done: () -> Void
    @EnvironmentObject private var model: AppModel
    @State private var chosen: [String] = []
    @State private var query = ""
    @State private var notice: String?

    private var follows: Bool { widget.type == "overview" && HomeReadings.followsHome(widget.keys) }
    private var most: Int { widget.type == "overview" || widget.type == "tiles" ? 4 : 12 }
    private var least: Int { widget.type == "tiles" ? 1 : 0 }

    var body: some View {
        let metrics = Telemetry().metrics
        let shown = metrics.filter { WidgetMetricPicker.matches($0, query) }
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                WidgetSearchField(hint: TextCatalog.string("dashboard_search_readings"), query: $query)
                Text(TextCatalog.plural("dashboard_selected_of_most", chosen.count, String(chosen.count), String(most)))
                    .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.horizontal, 2)
                    .accessibilityAddTraits(.updatesFrequently)
                if let notice { Text(notice).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText).padding(.horizontal, 2) }
                if !chosen.isEmpty {
                    WidgetOptionsLabel(text: TextCatalog.string("common_selected"))
                    ForEach(chosen, id: \.self) { key in
                        choice(key, metrics.first { $0.key == key }, pinned: true)
                    }
                }
                WidgetOptionsLabel(text: TextCatalog.string("dashboard_all_readings"))
                ForEach(shown, id: \.key) { metric in choice(metric.key, metric, pinned: false) }
                if shown.isEmpty {
                    Text(TextCatalog.string("dashboard_no_matching_readings")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        .frame(maxWidth: .infinity).padding(.vertical, 24)
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text(TextCatalog.string("dashboard_save_checked")).font(VoltType.button.font).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.accent))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TextCatalog.string("dashboard_save_readings"))
            .accessibilityIdentifier("readings-save")
            .padding(.horizontal, VoltMetrics.pageSide).padding(.top, 12).padding(.bottom, 8)
            .background(VoltPalette.background)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(TextCatalog.string("dashboard_choose_readings"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { chosen = follows ? model.homeReadingKeys() : widget.keys }
    }

    private func choice(_ key: String, _ metric: Metric?, pinned: Bool) -> some View {
        let selected = chosen.contains(key)
        let available = selected || chosen.count < most
        let name = ScooterReadingLabels.full(key, fallback: metric?.label ?? key)
        let group = metric.map { ScooterReadingLabels.group($0.group) } ?? ""
        return Button {
            if let i = chosen.firstIndex(of: key) { chosen.remove(at: i) } else if chosen.count < most { chosen.append(key) }
            notice = nil
        } label: {
            HStack(spacing: 12) {
                HomeReadingGlyph.view(HomeReadingGlyph.featureIcon(key), size: 22).foregroundStyle(VoltPalette.accentText)
                VStack(alignment: .leading, spacing: 3) {
                    Text(pinned ? ScooterReadingLabels.label(key, fallback: name) : name).font(VoltTypeSpec(.regular, 14, .body).font)
                        .foregroundStyle(VoltPalette.text)
                    if !pinned { Text(group).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.square.fill" : "square").font(.system(size: 20))
                    .foregroundStyle(selected ? VoltPalette.accent : VoltPalette.muted).accessibilityHidden(true)
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, pinned ? 8 : 12)
            .frame(minHeight: pinned ? 56 : 64)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? VoltPalette.accent.opacity(0.1) : VoltPalette.raised))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(selected ? VoltPalette.accent.opacity(0.43) : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .opacity(available ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pinned ? TextCatalog.string("dashboard_reading_uncheck", ScooterReadingLabels.label(key, fallback: name))
                            : TextCatalog.string("dashboard_reading_group", name, group))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier((pinned ? "selected-reading:" : "reading-choice:") + key)
    }

    private func save() {
        guard chosen.count <= most else { return }
        if chosen.count < least { notice = TextCatalog.string("dashboard_choose_one_reading"); return }
        let home = model.homeReadingKeys()
        let picked = chosen
        if !follows && HomeReadings.resetsHome(widget.type == "overview", picked, home) { forgetHome() }
        if !follows {
            widget.keys = picked
        } else if picked == home {
            keepHome()
        } else if HomeReadings.followsHome(picked) {
            // The stock pair picked here would only follow Home style again: Home style's two go back to the stock pair.
            forgetHome()
        } else {
            widget.keys = picked
        }
        done()
    }
}

/// quickOptions: the card's shortcuts in order, each with its icon and name (tap to change it), Move earlier and
/// Remove (not below the type's least), and Add shortcut while there's room; the picker is Edit Home's.
struct WidgetShortcutsPage: View {
    let widget: DashboardConfig.Widget
    let changed: () -> Void
    @State private var picking: Int?
    @State private var tick = 0

    private var least: Int { DashboardConfig.minimumShortcuts(widget.type) }
    private var most: Int { DashboardConfig.maximumShortcuts(widget.type) }

    var body: some View {
        let ids = widget.quickActions
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(TextCatalog.string("dashboard_count_of", String(ids.count), String(most)))
                    .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.top, 8).padding(.bottom, 2)
                    .accessibilityLabel(TextCatalog.plural("dashboard_count_of_shortcuts", most, ids.count, most))
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in line(index, id, count: ids.count) }
                if ids.count < most {
                    Button { picking = -1 } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 16, weight: .semibold)).foregroundStyle(VoltPalette.accentText)
                            Text(TextCatalog.string("dashboard_add_shortcut")).font(VoltTypeSpec(.medium, 15, .body).font).foregroundStyle(VoltPalette.text)
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(TextCatalog.string("dashboard_add_quick_shortcut"))
                    .accessibilityIdentifier("add-quick-shortcut")
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide).padding(.bottom, 24)
            .id(tick)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(TextCatalog.string("dashboard_quick_settings"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $picking) { index in
            let current = index >= 0 && index < widget.quickActions.count ? widget.quickActions[index] : ""
            QuickActionPicker(current: current, used: Set(widget.quickActions).subtracting([current]), own: false) { id in
                if index < 0 {
                    if widget.quickActions.count < most { widget.quickActions.append(id) }
                } else if index < widget.quickActions.count {
                    widget.quickActions[index] = id
                }
                update()
                picking = nil
            }
            .navigationTitle(TextCatalog.string("dashboard_choose_shortcut"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func line(_ index: Int, _ id: String, count: Int) -> some View {
        let entry = QuickAccessActions.find(id)
        let name = entry.map(EditHomeSheet.fullName) ?? id
        return HStack(spacing: 0) {
            Button { picking = index } label: {
                HStack(spacing: 10) {
                    if let entry {
                        Image(systemName: CleanQuickActions.symbol(entry.icon, open: false)).voltSymbol(18)
                            .foregroundStyle(VoltPalette.accentText).frame(width: 20).accessibilityHidden(true)
                    }
                    Text(name).font(VoltTypeSpec(.regular, 14, .body).font).foregroundStyle(VoltPalette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 8)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TextCatalog.string("dashboard_change_shortcut", String(index + 1), name))
            .accessibilityIdentifier("quick-select:" + String(index))
            roundAction("arrow.up", TextCatalog.string("dashboard_move_earlier", name), enabled: index > 0) {
                guard index > 0, index < widget.quickActions.count else { return }
                widget.quickActions.swapAt(index, index - 1)
                update()
            }
            roundAction("trash", TextCatalog.string("dashboard_remove_shortcut", name), enabled: count > least) {
                guard widget.quickActions.count > least, let at = widget.quickActions.firstIndex(of: id) else { return }
                widget.quickActions.remove(at: at)
                update()
            }
        }
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
    }

    private func roundAction(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(VoltPalette.text)
                .frame(width: 30, height: 30).background(Circle().fill(VoltPalette.surface))
                .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled).opacity(enabled ? 1 : 0.3)
        .accessibilityLabel(label)
    }

    private func update() { changed(); tick += 1 }
}
