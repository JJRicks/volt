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
    /// The Hub page shown (HubPages: Controls, Assists, Speed limits, Battery modes, Lights & sound, Line lights, Star
    /// lights, Security): its own section's rows, then links to its sub-pages that have rows on this model.
    var page: String = HubPages.controls
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: page == HubPages.controls ? L.controlsTitle : HubPages.title(page) ?? L.controlsTitle, page: page) {
            if page == HubPages.security, let c = model.connection { SecurityLockBar(connection: c).searchAnchor("lock") }
            if let c = model.connection {
                ControlsList(connection: c, page: page, exitSimulation: { model.exitSimulation(); router.path = [] })
            } else {
                Text(ControlsText.controlsNotConnected)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
            }
        }
        .navigationTitle("")
    }
}

private struct ControlsList: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    let page: String
    let exitSimulation: () -> Void
    @State private var asking: Ask?
    /// Android's "units" setting: speed labels only (every option keeps its catalogue km/h value, which is what's sent).
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    struct Ask: Identifiable { let key: String; let value: Int; let caution: String; var id: String { "\(key)=\(value)" } }

    var body: some View {
        let snapshot = connection.controls.shown(units: units)
        ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
        if connection.isSimulated { SimulationBanner(exit: exitSimulation) }
        // Connected to a model outside the UT5 MAX layer: one banner, with Identify while the model can't be told
        // (MainActivity.ControlsScreen's readOnlyBanner and identifyAction).
        if model.limitedModel(connection) {
            LimitedModelBanner(identify: model.identifyOffered(connection) ? { model.identifyModel() } : nil)
        }
        if !snapshot.live {
            Text(ControlsText.controlsNotConnected)
                .font(VoltType.body.font)
                .foregroundStyle(VoltPalette.muted)
        }
        if !snapshot.hasControls && snapshot.live {
            VoltCard {
                Text(ControlsText.noControlsForModel)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        ForEach(snapshot.sections.filter { $0.page == page }) { section in
            ForEach(section.rows.filter { $0.kind == .topSpeed }) { row in
                TopSpeedCard(row: row, live: snapshot.live, units: units, pick: pick).searchAnchor(HubSearchTables.rowTopSpeed)
            }
            let rows = section.rows.filter { $0.kind != .topSpeed }
            if !rows.isEmpty {
                // Ui.groupCard (Ui.java:307-310): 12 dp sides, 2 dp above and below, a full-width rule between rows.
                VoltCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                            ControlRowView(row: row, pick: pick)
                        }
                    }
                    .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                    .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
                }
            }
        }
        let links: [String] = ControlsView.subPages(page, shown: Set(snapshot.sections.flatMap { s in s.rows.map(\.key) }))
        if !links.isEmpty {
            SettingsGroup {
                ForEach(Array(links.enumerated()), id: \.element) { index, sub in
                    if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                    SettingsLinkRow(title: HubPages.title(sub) ?? sub, route: Route(sub))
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
        }
    }

    private func pick(_ key: String, _ value: Int) {
        if let caution = connection.caution(key, value) { asking = Ask(key: key, value: value, caution: caution); return }
        connection.change(key, to: value)
    }
}

/// "Limited controls on this model" with the lock icon, and the Identify pill when offered (MainActivity's readOnlyBanner:
/// the accent tint and outline, 16 dp corners, 52 dp tall at least, the pill beside the words or under them when narrow).
struct LimitedModelBanner: View {
    let identify: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                  : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                Image(systemName: "lock").voltSymbol(16).foregroundStyle(VoltPalette.text).accessibilityHidden(true)
                Text(IdentifyModel.bannerWords)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            if let identify {
                Button(action: identify) {
                    Text(IdentifyModel.pillWords)
                        .font(VoltType.pill.font)
                        .foregroundStyle(VoltPalette.accentText)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(IdentifyModel.pillDescription)
                .accessibilityIdentifier("scooter-identify-model")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(VoltPalette.accent.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(VoltPalette.accent.opacity(0.35), lineWidth: 1))
    }
}

extension ControlsView {
    /// The sub-pages a page links to (ControlsPages' link rows) that have a row on this model (ControlsPages.linkShown).
    static func subPages(_ page: String, shown: Set<String>) -> [String] {
        (ControlsPages.spec(page)?.rows ?? []).compactMap { ControlsPages.linkTarget($0) }
            .filter { AreaRegistry.shared.hasPage($0) && ControlsPages.linkShown($0) { shown.contains($0) } }
    }
}

/// The Security page's Lock bar above its rows (ControlsPages.CONNECT_ABOVE), the same gated lock as Home's.
private struct SecurityLockBar: View {
    @ObservedObject var connection: ScooterConnection
    var body: some View {
        LockBarView(bar: connection.controls.lock, connect: nil, connectTitle: L.connect, toggle: { connection.lock($0) }, cancel: nil)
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
        VStack(alignment: .leading, spacing: 0) {
            Text(row.label)
                .font(VoltType.speedTitle.font)
                .foregroundStyle(vivid ? .white.opacity(0.9) : VoltPalette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(row.current.map { DisplayUnits.topSpeedNumber($0, units: units) } ?? L.noReading)
                    .font(VoltType.speedNumber.font)
                    .monospacedDigit()
                if row.current != nil { Text(DisplayUnits.topSpeedUnit(row.current, units: units)).font(VoltType.speedUnit.font) }
            }
            // MainActivity.java:4846: 8 dp above the number, 14 dp below it.
            .padding(.top, 8)
            .padding(.bottom, 14)
            .foregroundStyle(vivid ? .white : VoltPalette.text)
            .accessibilityElement(children: .combine)
            .accessibilityValue(row.lastKnown ? ControlsText.lastKnownValue(row.current.map {
                DisplayUnits.topSpeedNumber($0, units: units) + " " + DisplayUnits.topSpeedUnit($0, units: units)
            } ?? L.noReading) : "")
            let columns = typeSize.isAccessibilitySize ? 2 : 4
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: VoltMetrics.speedChoiceGap), count: columns),
                      spacing: VoltMetrics.speedChoiceGap) {
                ForEach(row.options) { option in speedButton(option) }
            }
            if let note = row.note {
                // MainActivity.java:4859: the status line, 12 sp, 10 dp under the choices.
                Text(note)
                    .font(VoltType.caption.weight(.semibold).font)
                    .foregroundStyle(vivid ? .white : VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, VoltMetrics.speedCardPaddingHorizontal)
        .padding(.top, VoltMetrics.speedCardPaddingTop)
        .padding(.bottom, VoltMetrics.speedCardPaddingBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(cardFill))
        .voltSensoryFeedback(.selection, trigger: row.current)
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
            // MainActivity.java:4852-4854: 18 x 12 dp bars, 6 dp to the 16 sp number, 8 / 10 dp padding, 60 dp tall.
            VStack(spacing: 6) {
                if waiting { ProgressView().controlSize(.small).tint(plain).frame(height: 12) }
                else { Image(systemName: "cellularbars").voltSymbol(13, relativeTo: .title3).foregroundStyle(on ? VoltPalette.accent : plain) }
                Text(DisplayUnits.topSpeedNumber(option.value, units: units))
                    .font(VoltType.speedChoice.font)
                    .monospacedDigit()
                    .foregroundStyle(on ? ink : plain)
            }
            .padding(.top, 8)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.speedChoiceMinHeight)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.speedChoiceRadius, style: .continuous).fill(on ? fill : Color.black.opacity(0.16)))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.speedChoiceRadius, style: .continuous)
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
struct ControlRowView: View {
    let row: ControlPanel.Row
    let pick: (String, Int) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Ui.settingRow (Ui.java:666-667): 2 dp sides, 10 dp above and below, 56 dp at least.
        layout
            .padding(.horizontal, 2)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            // The confirmation counter, as the lock bar's: success says nothing in the note (Android's resultChip).
            .voltSensoryFeedback(.success, trigger: row.confirmations)
            .voltSensoryFeedback(.warning, trigger: row.note, condition: ControlRowView.warns)
            // A search result for this control lands here (its feature key, Android's row tag).
            .searchAnchor(row.key)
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
            HStack(spacing: VoltMetrics.rowIconGap) {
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
                .font(VoltType.rowTitle.font)
                // Android greys the name of a row it can't change from a live value (its last known value).
                .foregroundStyle(row.lastKnown ? VoltPalette.muted : VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            if row.kind == .experimental {
                Text(ControlsText.experimentalBadge.uppercased())
                    .font(VoltType.tag.font)
                    .tracking(0.04 * VoltType.tag.size)
                    .foregroundStyle(VoltPalette.lab)
                    .padding(.horizontal, VoltMetrics.tagPaddingHorizontal).padding(.vertical, VoltMetrics.tagPaddingVertical)
                    .background(RoundedRectangle(cornerRadius: VoltMetrics.tagRadius, style: .continuous).fill(VoltPalette.lab.opacity(0.16)))
            }
            // The description always shows (Lock duration's PIN warning among them); a note goes beside it, never instead.
            if !row.about.isEmpty {
                Text(row.about)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = row.note {
                Text(note)
                    .font(VoltType.caption.weight(.semibold).font)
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
                .font(VoltType.rowValue.font)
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
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down")
                        .voltSymbol(12, relativeTo: .footnote, weight: .semibold)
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
