// The Controls page, reached from the dashboard as Android's dock "Controls" is: the controls CapabilityResolver offers
// this model, in Android's page order (ControlsPages: Controls with the UT5 MAX top speed card, Assists, Speed limits,
// Battery & charging, Battery modes, Lights & sound, Line and Star lights, Security), one card per page here instead
// of Android's sub-pages. Each row shows its readback value, a spinner and "Confirming…" while a change waits, and the
// result or the refusal in Android's words. A row offers only the values its decision allows (ControlPanel), and every
// change goes through ScooterConnection.change, so the gate decides again and the readback confirms it.
// An unknown model shows no rows: readings and the lock only.

import SwiftUI
import VoltKit

struct ControlsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.controlsTitle) {
            if let c = model.connection {
                ControlsList(connection: c, exitSimulation: { model.exitSimulation(); router.path = [] })
            } else {
                Text(ControlsText.controlsNotConnected)
                    .font(Saira.font(.regular, 17, relativeTo: .body))
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .navigationTitle("")
    }
}

private struct ControlsList: View {
    @ObservedObject var connection: ScooterConnection
    let exitSimulation: () -> Void
    @State private var asking: Ask?
    /// Android's "units" setting: speed labels only (every option keeps its catalogue km/h value, which is what's sent).
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    struct Ask: Identifiable { let key: String; let value: Int; let caution: String; var id: String { "\(key)=\(value)" } }

    var body: some View {
        let snapshot = connection.controls.shown(units: units)
        ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 16) {
        if connection.isSimulated { SimulationBanner(exit: exitSimulation) }
        if !snapshot.live {
            Text(ControlsText.controlsNotConnected)
                .font(Saira.font(.regular, 17, relativeTo: .body))
                .foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 4)
        }
        if !snapshot.hasControls && snapshot.live {
            VoltCard {
                Text(ControlsText.noControlsForModel)
                    .font(Saira.font(.regular, 17, relativeTo: .body))
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        ForEach(snapshot.sections) { section in
            if section.page != ControlsPages.controls { VoltSectionLabel(text: section.title).id(section.page) }
            ForEach(section.rows.filter { $0.kind == .topSpeed }) { row in TopSpeedCard(row: row, live: snapshot.live, units: units, pick: pick) }
            let rows = section.rows.filter { $0.kind != .topSpeed }
            if !rows.isEmpty {
                VoltCard(padding: 8) {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Divider().overlay(VoltPalette.outline).padding(.leading, 70) }
                            ControlRowView(row: row, pick: pick)
                        }
                    }
                }
            }
        }
        // The official app's confirmation before some changes (official-mapped models only).
        Color.clear.frame(height: 0)
            .confirmationDialog(asking?.caution ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                                titleVisibility: .visible, presenting: asking) { ask in
                Button(L.continueWord) { connection.change(ask.key, to: ask.value) }
                Button(L.cancel, role: .cancel) {}
            }
        }
        #if DEBUG
        .onAppear {
            // Renders of the page's lower sections: -voltRender controls@<page id>.
            if let screen = RenderSetup.current?.screen, let at = screen.firstIndex(of: "@"), screen.hasPrefix("controls") {
                let page = String(screen[screen.index(after: at)...])
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { proxy.scrollTo(page, anchor: .top) }
            }
        }
        #endif
        }
    }

    private func pick(_ key: String, _ value: Int) {
        if let caution = connection.caution(key, value) { asking = Ask(key: key, value: value, caution: caution); return }
        connection.change(key, to: value)
    }
}

/// Android's red Maximum speed card (UT5 MAX): the current speed large, and its four official speeds as buttons.
private struct TopSpeedCard: View {
    let row: ControlPanel.Row
    let live: Bool
    /// The units setting: Android's card shows whole mph (or km/h) and its unit line; the buttons send km/h.
    let units: String
    let pick: (String, Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(row.label)
                .font(Saira.font(.medium, 17, relativeTo: .headline))
                .foregroundStyle(vivid ? .white.opacity(0.9) : VoltPalette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.current.map { DisplayUnits.topSpeedNumber($0, units: units) } ?? L.noReading)
                    .font(Saira.font(.bold, 56, relativeTo: .largeTitle))
                    .monospacedDigit()
                if row.current != nil { Text(DisplayUnits.topSpeedUnit(row.current, units: units)).font(Saira.font(.medium, 20, relativeTo: .title3)) }
            }
            .foregroundStyle(vivid ? .white : VoltPalette.text)
            .accessibilityElement(children: .combine)
            .accessibilityValue(row.lastKnown ? ControlsText.lastKnownValue(row.current.map {
                DisplayUnits.topSpeedNumber($0, units: units) + " " + DisplayUnits.topSpeedUnit($0, units: units)
            } ?? L.noReading) : "")
            let columns = typeSize.isAccessibilitySize ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(row.options) { option in speedButton(option) }
            }
            if let note = row.note {
                Text(note)
                    .font(Saira.font(.semibold, 15, relativeTo: .subheadline))
                    .foregroundStyle(vivid ? .white : VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(cardFill))
        .sensoryFeedback(.selection, trigger: row.current)
    }

    /// The red card (white ink) while live; the raised grey with the page's ink when only last known values show.
    private var vivid: Bool { live && !row.lastKnown }

    /// Android's red gradient while live; grey when only last-seen values are known.
    private var cardFill: AnyShapeStyle {
        guard vivid else { return AnyShapeStyle(VoltPalette.raised) }
        let deep = Color(red: 0.72, green: 0.1, blue: 0.13)
        return AnyShapeStyle(LinearGradient(colors: [VoltPalette.accent, deep], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func speedButton(_ option: ControlPanel.Option) -> some View {
        let on = row.current == option.value
        let waiting = row.pendingValue == option.value
        // Android's selected speed: the page's dark in dark mode, its text colour in light, with the other as ink.
        let fill: Color = scheme == .dark ? VoltPalette.background : VoltPalette.text
        let ink: Color = scheme == .dark ? VoltPalette.text : VoltPalette.background
        // Unselected speeds: white on the red card, the page's text on the grey one.
        let plain: Color = vivid ? .white : VoltPalette.text
        return Button { if !on { pick(row.key, option.value) } } label: {
            VStack(spacing: 4) {
                if waiting { ProgressView().tint(plain).frame(height: 18) }
                else { Image(systemName: "cellularbars").font(.body).foregroundStyle(on ? VoltPalette.accent : plain) }
                Text(DisplayUnits.topSpeedNumber(option.value, units: units))
                    .font(Saira.font(.bold, 22, relativeTo: .title3))
                    .monospacedDigit()
                    .foregroundStyle(on ? ink : plain)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? fill : Color.black.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(on ? plain.opacity(0.6) : plain.opacity(0.25), lineWidth: on ? 2 : 1))
        }
        .buttonStyle(.plain)
        .disabled(!row.enabled && !on)
        .opacity(row.enabled || on ? 1 : 0.6)
        .accessibilityLabel(UnitWords.speedSet(DisplayUnits.topSpeedSpoken(option.value, units: units)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// One control: icon square, its name, its note, and its switch or value menu.
private struct ControlRowView: View {
    let row: ControlPanel.Row
    let pick: (String, Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        layout
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            // The confirmation counter, as the lock bar's: success says nothing in the note (Android's resultChip).
            .sensoryFeedback(.success, trigger: row.confirmations)
            .sensoryFeedback(.warning, trigger: row.note, condition: ControlRowView.warns)
    }

    /// Kept apart so the compiler type-checks each piece quickly.
    @ViewBuilder private var layout: some View {
        if typeSize.isAccessibilitySize {
            // The largest sizes: the name gets the whole width (no icon square), the control under it.
            VStack(alignment: .leading, spacing: 10) {
                title
                control
            }
        } else {
            HStack(spacing: 12) {
                VoltIconSquare(symbol: ControlIcons.symbol(row.key))
                title
                Spacer(minLength: 8)
                control
            }
        }
    }

    private static func warns(_ old: String?, _ new: String?) -> Bool {
        guard let new, new != old else { return false }
        let quiet: [String] = [ControlsText.confirming, ControlsText.resultConfirmed, ControlsText.rowUnconfirmed]
        return !quiet.contains(new)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.label)
                .font(Saira.font(.medium, 19, relativeTo: .body))
                // Android greys the name of a row it can't change from a live value (its last known value).
                .foregroundStyle(row.lastKnown ? VoltPalette.muted : VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if row.kind == .experimental {
                Text(ControlsText.experimentalBadge.uppercased())
                    .font(Saira.font(.bold, 13, relativeTo: .caption))
                    .tracking(1.2)
                    .foregroundStyle(VoltPalette.lab)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(VoltPalette.lab.opacity(0.16)))
            }
            // The description always shows (Lock duration's PIN warning among them); a note goes beside it, never instead.
            if !row.about.isEmpty {
                Text(row.about)
                    .font(Saira.font(.regular, 14, relativeTo: .footnote))
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = row.note {
                Text(note)
                    .font(Saira.font(.semibold, 14, relativeTo: .footnote))
                    .foregroundStyle(noteColor(note))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func noteColor(_ note: String) -> Color {
        row.kind == .experimental || note == ControlsText.confirming ? VoltPalette.muted : VoltPalette.accentText
    }

    /// VoiceOver's value: the last confirmed value ("Last known: …" when the latest status lacks it), and "Updating"
    /// while a change waits.
    private var spokenValue: String {
        let value = row.lastKnown ? ControlsText.lastKnownValue(row.currentText ?? L.noReading) : row.currentText ?? L.noReading
        return row.pending ? value + ", " + ControlsText.updatingAccessibility : value
    }

    @ViewBuilder private var control: some View {
        switch row.kind {
        case .experimental:
            EmptyView()
        case .toggle where row.current == nil && !row.pending:
            // Not reported: unknown, never drawn as Off, and nothing to tap.
            Text(L.noReading)
                .font(Saira.font(.regular, 17, relativeTo: .body))
                .foregroundStyle(VoltPalette.muted)
                .accessibilityLabel(row.label)
                .accessibilityValue(ControlsText.reasonFieldAbsent)
        case .toggle:
            if row.pending { ProgressView().accessibilityLabel(row.label).accessibilityValue(spokenValue) } else {
                Toggle(row.label, isOn: Binding(get: { row.current == row.onValue },
                                                set: { on in
                                                    guard let value = on ? row.onValue : row.options.first?.value else { return }
                                                    pick(row.key, value)
                                                }))
                .labelsHidden()
                .tint(VoltPalette.accent)
                .disabled(!row.enabled)
                .modifier(LastKnownValue(text: row.lastKnown ? spokenValue : nil))
            }
        case .choice, .slider, .topSpeed:
            Menu {
                // The picker keeps the row's description (Lock duration's PIN warning among them).
                Section(row.about) {
                ForEach(row.options) { option in
                    Button { pick(row.key, option.value) } label: {
                        if option.value == row.current { Label(option.label, systemImage: "checkmark") } else { Text(option.label) }
                    }
                    .disabled(option.value == row.current)
                }
                }
            } label: {
                HStack(spacing: 6) {
                    if row.pending { ProgressView() }
                    Text(row.currentText ?? L.noReading)
                        .font(Saira.font(.regular, 17, relativeTo: .body))
                        .foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
            }
            .disabled(!row.enabled)
            .accessibilityLabel(row.label)
            .accessibilityValue(spokenValue)
        }
    }
}

/// A remembered toggle says it's last known in VoiceOver, never read as current; a live one keeps the switch's own value.
private struct LastKnownValue: ViewModifier {
    let text: String?
    func body(content: Content) -> some View {
        if let text { content.accessibilityValue(text) } else { content }
    }
}

/// SF Symbols standing in for Android's row icons.
enum ControlIcons {
    static func symbol(_ key: String) -> String {
        switch key {
        case "cruise_control": return "gauge.with.dots.needle.50percent"
        case "energy_recovery": return "arrow.triangle.2.circlepath"
        case "traction_control": return "shield"
        case "acceleration", "dual_drive": return "slider.horizontal.3"
        case "parking_assist", "hill_start_assist": return "mountain.2"
        case "hill_descent_control": return "arrow.down.right"
        case "start_speed": return "hare"
        case "speed_limit", "drive_speed_limit", "maximum_speed": return "gauge.with.dots.needle.33percent"
        case "overspeed_control": return "exclamationmark.triangle"
        case "charge_limit": return "battery.75percent"
        case "timed_charging": return "clock"
        case "low_power": return "battery.25percent"
        case "long_range_mode": return "road.lanes"
        case "range_algorithm": return "map"
        case "headlight": return "lightbulb"
        case "auto_sensor": return "sun.max"
        case "turn_sound": return "speaker.wave.2"
        case "prompt_tone": return "bell"
        case "display_units": return "ruler"
        case "lock_expiry": return "timer"
        default: return key.contains("light") || key.contains("color") || key.contains("pattern") ? "lightbulb.led" : "slider.horizontal.3"
        }
    }
}
