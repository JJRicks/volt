// The Controls rows' sheets, Android's instead of a pull-down menu:
// - ChoiceSheet (MainActivity.showChoice, ChoiceSheet): titled with the control's name; 2 to 5 short choices as a
//   segmented selector, else a radio list; Lock duration's lock-out warning as its only explanation; it stays open with
//   its waiting line (after a second) until the scooter confirms the pick, then closes; a failure says Rejected or Not
//   confirmed in red.
// - SliderSheet (MainActivity.editFeature): the value at 28 pt, a slider over the row's offered values, the range ends
//   under it, an error line, Cancel and Apply.
// The sheets offer exactly the row's values (ControlPanel: the gate's own domain) and send through
// ScooterConnection.change, after the official app's caution where it asks. Nothing here raises a limit.

import SwiftUI
import VoltKit

extension VoltType {
    /// The slider sheet's value (editFeature: 28 sp bold).
    static let sheetValue = VoltTypeSpec(.bold, 28, .title)
    /// A sheet's explanation and waiting line (13 sp).
    static let sheetNote = VoltTypeSpec(.regular, 13, .subheadline)
    /// A radio list's choice (15 sp).
    static let sheetChoice = VoltTypeSpec(.regular, 15, .body)
}

/// The sheets' frame: Android's bottom sheet (VoltSheet): the control's name bold on the left, the round close, and a
/// height that fits what it holds (showSheet: WRAP_CONTENT), up to the full height.
struct ControlSheetFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VoltSheet(title: title) {
            VStack(alignment: .leading, spacing: 0) { content }.padding(.bottom, 4)
        }
    }
}

private func controlRow(_ key: String, _ connection: ScooterConnection, units: String) -> (row: ControlPanel.Row, snapshot: ControlPanel.Snapshot)? {
    let snapshot = connection.controls.shown(units: units)
    guard let row = snapshot.sections.flatMap(\.rows).first(where: { $0.key == key }) else { return nil }
    return (row, snapshot)
}

struct ChoiceSheet: View {
    let key: String
    @ObservedObject var connection: ScooterConnection
    @Environment(\.dismiss) private var dismiss
    @State private var state = ChoiceSheetState()
    @State private var asking: ControlAsk?
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let found = controlRow(key, connection, units: units) {
            let row = found.row, snapshot = found.snapshot
            ControlSheetFrame(title: row.label) {
                if let explanation = row.explanation {
                    Text(explanation)
                        .font(VoltType.sheetNote.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6).padding(.bottom, 14)
                } else {
                    Color.clear.frame(height: 10)
                }
                choices(row, snapshot)
                if state.waitLine(row) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.mini).tint(VoltPalette.accent).frame(width: 14, height: 14)
                        Text(ControlsText.confirming).font(VoltType.sheetNote.font).foregroundStyle(VoltPalette.muted)
                    }
                    .padding(.leading, 4).padding(.vertical, 4)
                }
                if let status = state.status(row, live: snapshot.live) {
                    Text(status.text)
                        .font(VoltType.caption.font)
                        .foregroundStyle(status.failure ? ControlColors.danger : VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 4).padding(.top, 4)
                }
            }
            .controlCaution($asking, connection: connection) { ask, request in state.tried(ask.value, request) }
            #if DEBUG
            .onAppear { ControlSheetRender.ask(key, row, into: $asking) }
            #endif
            .onChange(of: row) { _, next in
                state.refresh(next)
                if state.done { dismiss() }
            }
        }
    }

    @ViewBuilder private func choices(_ row: ControlPanel.Row, _ snapshot: ControlPanel.Snapshot) -> some View {
        let compact = ChoiceSheetRule.compact(key: row.key, labels: row.options.map(\.label))
        // A compact control's choices take a tap only on a fresh readback, drawn either way (#934 r1 F03).
        let enabled = ChoiceSheetRule.choosable(compact: compact, enabled: state.enabled(row, live: snapshot.live, busy: snapshot.busy),
                                                current: row.current, lastKnown: row.lastKnown)
        // The segmented control keeps its small text at every size: from the accessibility sizes on, the rows instead (their
        // words grow, as Android's chips do).
        if compact && !typeSize.isAccessibilitySize {
            // The selector follows the readback (restoreSelection); a tap ticks and asks for the change.
            let fresh = enabled
            Picker(row.label, selection: Binding(get: { row.current ?? Int.min }, set: { value in
                // SegmentedSelector: a new choice ticks (Haptics.tick); the selection then follows the readback.
                if value != row.current { VoltHaptics.tick() }
                choose(value, row)
            })) {
                ForEach(row.options) { option in Text(option.label).tag(option.value) }
            }
            .pickerStyle(.segmented)
            .disabled(!fresh)
            .opacity(fresh ? 1 : 0.5)
        } else {
            // Greyed once (#943 F01): a compact control's rows fade together as its segmented control does while there's
            // no fresh readback, in their own ink; a radio list's rows mute one by one.
            let greying = ChoiceSheetRule.greying(compact: compact, choosable: enabled)
            VoltCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(row.options.enumerated()), id: \.element.id) { index, option in
                        if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                        radioRow(option, on: state.shown(row) == option.value, enabled: enabled, muted: greying.mutedRows, row: row)
                    }
                }
                .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
            }
            .opacity(greying.faded ? 0.5 : 1)
        }
    }

    /// `enabled`: the row takes a tap; `muted`: its words and dot are drawn greyed.
    private func radioRow(_ option: ControlPanel.Option, on: Bool, enabled: Bool, muted: Bool, row: ControlPanel.Row) -> some View {
        Button { choose(option.value, row) } label: {
            HStack(spacing: 10) {
                // Whole words only (the narrow-label ladder): a long one-word choice steps down a size, never splits.
                WholeWordText(text: option.label)
                    .font(on ? VoltTypeSpec(.bold, 15, .body).font : VoltType.sheetChoice.font)
                    .foregroundStyle(!muted || on ? VoltPalette.text : VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RadioDot(checked: on, enabled: !muted)
            }
            // ChoiceSheet's option: 54 dp at least, 4 / 6 / 2 / 6 dp padding, a 22 dp dot 10 dp after the label.
            .padding(.leading, 4).padding(.trailing, 2).padding(.vertical, 6)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!enabled)
        .accessibilityValue(on ? ControlsText.selected : ControlsText.notSelected)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func choose(_ value: Int, _ row: ControlPanel.Row) {
        switch state.choose(value, row: row) {
        case .ignore: return
        case .close: dismiss()
        case .send(let v):
            ControlTaps.pick(connection, row, v, ask: { asking = $0 }, sent: { state.tried(v, $0) })
            if state.done { dismiss() }
        }
    }
}

/// Ui.RadioDot: a grey 2 dp ring, or a 5 dp red ring when chosen.
private struct RadioDot: View {
    let checked: Bool
    let enabled: Bool
    var body: some View {
        let width: CGFloat = checked ? 5 : 2
        Circle()
            .inset(by: width / 2)
            .stroke(checked ? VoltPalette.accent : enabled ? VoltPalette.muted : VoltPalette.muted.opacity(0.5), lineWidth: width)
            .frame(width: 22, height: 22)
            .accessibilityHidden(true)
    }
}

#if DEBUG
/// Renders only (controls-caution@<key> for a choice or slider row): the sheet asks its caution as it opens.
enum ControlSheetRender {
    static func ask(_ key: String, _ row: ControlPanel.Row, into asking: Binding<ControlAsk?>) {
        guard let ask = ControlRenders.takeSheetCaution(key) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            asking.wrappedValue = ControlAsk(key: key, label: row.label, value: ask.value, caution: ask.words)
        }
    }
}
#endif

struct SliderSheet: View {
    let key: String
    @ObservedObject var connection: ScooterConnection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: SliderSheetState?
    @State private var asking: ControlAsk?
    @State private var check = false
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault

    var body: some View {
        if let found = controlRow(key, connection, units: units) {
            let row = found.row, snapshot = found.snapshot
            ControlSheetFrame(title: row.label) {
                if let explanation = row.explanation {
                    Text(explanation).font(VoltType.sheetNote.font).foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 6).padding(.bottom, 14)
                } else {
                    Color.clear.frame(height: 10)
                }
                if let current = state {
                    content(row, snapshot, current)
                }
            }
            .controlCaution($asking, connection: connection) { _, request in tried(request) }
            .onAppear { if state == nil, let current = row.current { state = SliderSheetState(current: current) } }
            #if DEBUG
            .onAppear { ControlSheetRender.ask(key, row, into: $asking) }
            #endif
        }
    }

    @ViewBuilder private func content(_ row: ControlPanel.Row, _ snapshot: ControlPanel.Snapshot, _ current: SliderSheetState) -> some View {
        let values = row.options.map(\.value)
        let label = row.options.first { $0.value == current.selected }?.label ?? row.currentText ?? ControlsText.notReported
        Text(label)
            .font(VoltType.sheetValue.font).foregroundStyle(VoltPalette.text)
            .padding(.leading, 2).padding(.top, 4).padding(.bottom, 10)
        if values.count > 1 {
            Slider(value: Binding(get: { Double(SliderSheetState.index(of: current.selected, in: values)) },
                                  set: { state?.selected = values[min(values.count - 1, max(0, Int($0.rounded())))] }),
                   in: 0...Double(values.count - 1), step: 1)
                .tint(VoltPalette.accent)
                .frame(minHeight: 48)
                .accessibilityLabel(row.label)
                .accessibilityValue(label)
        }
        // The range ends under the slider instead of a sentence about them (DisplayUnits.sliderEnds).
        if let feature = ScooterCommands.feature(row.key) {
            let ends = DisplayUnits.sliderEnds(feature, units: units)
            HStack {
                Text(ends.first ?? "")
                Spacer()
                Text(ends.last ?? "")
            }
            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4).padding(.bottom, 6)
            .accessibilityHidden(true)
        }
        Text(current.error ?? "")
            .font(VoltType.caption.font).foregroundStyle(ControlColors.danger)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 2).padding(.vertical, 4)
        HStack(spacing: 10) {
            Button(L.cancel) { dismiss() }
                .buttonStyle(ControlSecondaryButtonStyle())
            Button { apply(row, snapshot) } label: {
                ZStack {
                    Text(ControlsText.editApply).opacity(check ? 0 : 1)
                    if check { VoltLineIcon(key: "check", size: 24).foregroundStyle(.white).transition(.scale.combined(with: .opacity)) }
                }
            }
            .buttonStyle(VoltPrimaryButtonStyle())
            .accessibilityLabel(check ? ControlsText.editUpdated : ControlsText.editApply)
        }
    }

    private func apply(_ row: ControlPanel.Row, _ snapshot: ControlPanel.Snapshot) {
        guard var s = state else { return }
        let outcome = s.apply(live: snapshot.live && !row.lastKnown, latest: row.lastKnown ? nil : row.current)
        state = s
        switch outcome {
        case .notConnected: return
        case .reloaded:
            // The scooter changed underneath: reloaded to its readback, with a brief check (ApplyCheck, 2.6 s).
            VoltMotion.animate(reduce: reduceMotion, .spring(duration: 0.26)) { check = true }
            UIAccessibility.post(notification: .announcement, argument: ControlsText.editUpdated)
            let reloads = s.reloads
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                if state?.reloads == reloads { VoltMotion.animate(reduce: reduceMotion, .easeOut(duration: 0.2)) { check = false } }
            }
        case .send(let value):
            ControlTaps.pick(connection, row, value, ask: { asking = $0 }, sent: tried)
        }
    }

    private func tried(_ request: ChangeRequest) {
        guard var s = state else { return }
        let close = s.tried(request)
        state = s
        if close { dismiss() }
    }
}

/// Android's secondary button beside Apply (Ui.secondaryButton): the raised grey, the page's text.
struct ControlSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(VoltPalette.text)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
            .voltPress(configuration.isPressed, tint: VoltPress.secondaryTint)
    }
}
