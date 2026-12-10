// One Controls row as Android's ControlRow draws and answers it (MainActivity.java:4591-4720):
// - the name only, with a sub-line just where Android has one (rowDetail: Parking assist, Low Battery Mode) joined with
//   the row's note (the resolver's refusal, or "Unconfirmed here");
// - a waiting change shows nothing new for its first second (PendingControl), a switch staying on the asked side; then a
//   spinner takes the control's slot until the readback, a timeout or a drop ends it;
// - a failed change is a small red pill ("Rejected" / "Not confirmed") on the row's line before the control;
// - while any change waits every row's decision is BUSY: not usable (name muted, control disabled), as Android's;
// - a parked-only control while riding greys to 45% and its tap says "Stop to change"; a switched-off scooter's says why;
// - a switch the scooter doesn't report is drawn off and disabled ("Not reported");
// - a choice opens a sheet titled with its name, a number its slider sheet (ControlSheetViews.swift).
// Every change still goes through ScooterConnection.change, so the gate decides again and the readback confirms.

import SwiftUI
import UIKit
import VoltKit

extension VoltType {
    /// The failed change's pill (MainActivity.failureChip: 11.5 sp bold).
    static let failureChip = VoltTypeSpec(.bold, 11.5, .caption)
}

/// Android's danger red (Ui.danger: #C21F2E light, #FF6B6E dark): failures and the choice sheet's error.
enum ControlColors {
    static let danger = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(red: 1, green: 0x6B / 255.0, blue: 0x6E / 255.0, alpha: 1)
                                                                       : UIColor(red: 0xC2 / 255.0, green: 0x1F / 255.0, blue: 0x2E / 255.0, alpha: 1) })
}

/// The official app's caution before a change (MainActivity.confirmChange): titled with the control's name, Cancel and
/// Continue; the change goes only after Continue.
struct ControlAsk: Identifiable {
    let key: String
    let label: String
    let value: Int
    let caution: String
    var id: String { "\(key)=\(value)" }
}

enum ControlTaps {
    /// A tap toward `value`: the caution first where the official app asks, else the change at once. `sent` hears the
    /// request once it was tried (never after Cancel).
    static func pick(_ connection: ScooterConnection, _ row: ControlPanel.Row, _ value: Int, ask: (ControlAsk) -> Void,
                     sent: (ChangeRequest) -> Void) {
        if let caution = connection.caution(row.key, value) {
            ask(ControlAsk(key: row.key, label: row.label, value: value, caution: caution))
            return
        }
        sent(connection.change(row.key, to: value))
    }
}

extension View {
    /// The caution's alert over this view (`after` hears the request once Continue sent it).
    func controlCaution(_ ask: Binding<ControlAsk?>, connection: ScooterConnection,
                        after: @escaping (ControlAsk, ChangeRequest) -> Void) -> some View {
        alert(ask.wrappedValue?.label ?? "", isPresented: Binding(get: { ask.wrappedValue != nil }, set: { if !$0 { ask.wrappedValue = nil } }),
              presenting: ask.wrappedValue, actions: { a in
                  Button(L.cancel, role: .cancel) {}
                  Button(ControlsText.confirmContinue) { after(a, connection.change(a.key, to: a.value)) }
              }, message: { a in Text(a.caution) })
    }
}

/// One control: icon square, its name and sub-line, then its pill, spinner and switch or value.
struct ControlRowView: View {
    let row: ControlPanel.Row
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.voltBareRows) private var bare
    @State private var asking: ControlAsk?
    @State private var choosing = false

    var body: some View {
        // Ui.settingRow (Ui.java:666-667): 2 dp sides, 10 dp above and below, 56 dp at least.
        layout
            .padding(.horizontal, 2)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            // A parked-only row while riding, or a switched-off scooter's: 45% (row.line.setAlpha(.45f)).
            .opacity(row.parkedBlocked || row.offWords != nil ? 0.45 : 1)
            .contentShape(Rectangle())
            .onTapGesture { lineTapped() }
            // The confirmation counter, as the lock bar's: success says nothing on the row (Android's resultChip).
            .voltSensoryFeedback(.success, trigger: row.confirmations)
            .voltSensoryFeedback(.warning, trigger: row.chip) { old, new in new != nil && new != old }
            // A search result for this control lands here (its feature key, Android's row tag).
            .searchAnchor(row.key)
            .controlCaution($asking, connection: connection) { _, request in say(request) }
            #if DEBUG
            .onAppear {
                if ControlRenders.cautionKey == row.key, ControlRenders.caution(row.key) != nil, ControlRenders.cautionOverSheet(row.kind) {
                    // Its sheet opens, and the caution over it, where a tap asks it (#923 r2 F02).
                    ControlRenders.cautionKey = nil
                    ControlRenders.sheetCautionKey = row.key
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { choosing = true }
                }
                if ControlRenders.cautionKey == row.key, let ask = ControlRenders.caution(row.key) {
                    ControlRenders.cautionKey = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        asking = ControlAsk(key: row.key, label: row.label, value: ask.value, caution: ask.words)
                    }
                }
                guard ControlRenders.sheetKey == row.key else { return }
                ControlRenders.sheetKey = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { choosing = true }
            }
            #endif
            .sheet(isPresented: $choosing) {
                if row.sliderSheet { SliderSheet(key: row.key, connection: connection) } else { ChoiceSheet(key: row.key, connection: connection) }
            }
    }

    /// Kept apart so the compiler type-checks each piece quickly.
    @ViewBuilder private var layout: some View {
        if typeSize.isAccessibilitySize {
            // The largest sizes: the name gets the whole width (no icon square), the control under it.
            VStack(alignment: .leading, spacing: 10) {
                words
                HStack(spacing: 8) { status; control }
            }
        } else {
            HStack(spacing: VoltMetrics.rowIconGap) {
                // Battery & charging's rows have no icon tile (SettingLine.bare).
                if !bare { VoltIconSquare(symbol: ControlIcons.symbol(row.key)) }
                if row.kind == .experimental {
                    // The name takes the line up to the chevron, 6 points short of it as Android's heading ends, so
                    // its tag sits beside it wherever Android's does (SettingLine.tag).
                    HStack(spacing: 6) {
                        words.frame(maxWidth: .infinity, alignment: .leading)
                        status
                        control
                    }
                } else {
                    words
                    Spacer(minLength: 8)
                    status
                    control
                }
            }
        }
    }

    /// The name, and the sub-line where Android has one (the row's detail and note joined). VoiceOver reads the name on
    /// the control (its label), so only an Experimental row, which has none, reads it here; the sub-line is read as its
    /// own text, as TalkBack reads the row's sub TextView.
    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            if row.kind == .experimental {
                // The tag after the name where both fit, else under it (SettingLine.tag).
                ExperimentalTagged(name: row.rowName)
            } else {
                Text(row.rowName)
                    .font(VoltType.rowTitle.font)
                    // Android greys the name of a row it can't change now (usable is false).
                    .foregroundStyle(nameMuted ? VoltPalette.muted : VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
            if let sub = subLine {
                Text(sub)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: row.kind == .experimental ? .ignore : .contain)
        // MainActivity.labEntry: "Cruise control, experimental. Opens its test in Experimental controls."
        .accessibilityLabel(row.kind == .experimental ? TextCatalog.string("hub_experimental_row_description", row.rowName) : "")
        .accessibilityAddTraits(row.kind == .experimental ? .isButton : [])
    }

    /// ControlsScreen.emphasizeLimit: on Battery & charging (no icon tiles) the charge limit's value is semibold, in the
    /// text colour unless its name is muted.
    private var emphasized: Bool { bare && row.key == "charge_limit" }

    private var nameMuted: Bool { row.kind != .experimental && !row.enabled }

    /// MainActivity: joinNote(rowDetail, note); an unreported switch says nothing more here.
    private var subLine: String? {
        if row.kind == .experimental { return row.note }
        return ControlsText.joinNote(row.detail, note: row.note)
    }

    /// The failure pill and, once a change has waited a second, the spinner (in a switch's place).
    @ViewBuilder private var status: some View {
        if let chip = row.chip {
            Text(chip)
                .font(VoltType.failureChip.font)
                .lineLimit(1)
                .foregroundStyle(ControlColors.danger)
                .padding(.leading, 8).padding(.trailing, 8).padding(.top, 2).padding(.bottom, 3)
                .background(Capsule().fill(ControlColors.danger.opacity(scheme == .dark ? 40.0 / 255 : 28.0 / 255)))
                .accessibilityHidden(true)
        }
        if row.waiting && row.kind != .toggle {
            ProgressView().controlSize(.small).tint(VoltPalette.accent).frame(width: 20, height: 20).accessibilityHidden(true)
        }
    }
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder private var control: some View {
        switch row.kind {
        case .experimental:
            VoltLineIcon(key: "chevron", size: 15).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
        case .toggle:
            if row.waiting {
                ProgressView().controlSize(.small).tint(VoltPalette.accent).frame(width: 20, height: 20)
                    .accessibilityLabel(row.rowName).accessibilityValue(spokenState)
            } else {
                // The asked side while the change waits; the readback decides after. A switch with no reported value is
                // drawn off and can't be flipped; a parked-only one while riding is disabled (toggle.setEnabled(usable)),
                // and the row's line still says to stop.
                Toggle(row.rowName, isOn: Binding(get: { shownOn }, set: { flip($0) }))
                    .labelsHidden()
                    .tint(VoltPalette.accent)
                    .disabled(!row.tappable || row.parkedBlocked || row.current == nil && !row.pending)
                    .accessibilityValue(spokenState)
            }
        case .choice, .slider, .topSpeed:
            Button(action: lineTapped) {
                HStack(spacing: 6) {
                    Text(row.currentText ?? ControlsText.notReported)
                        .font(emphasized ? VoltType.limitValue.font : VoltType.rowValue.font)
                        .foregroundStyle(emphasized && !nameMuted ? VoltPalette.text : VoltPalette.muted)
                        .multilineTextAlignment(.trailing)
                    VoltLineIcon(key: "chevron", size: 15).foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
                }
            }
            .buttonStyle(.voltRow)
            .disabled(!row.tappable)
            .accessibilityLabel(row.rowName)
            .accessibilityValue(spokenState)
        }
    }

    private var shownOn: Bool {
        if let asked = row.pendingValue { return asked == row.onValue }
        return row.current != nil && row.current == row.onValue
    }

    /// TalkBack's row: its value, then a short state (confirming, the failure, stop to change, the note); the chip and
    /// the note lower-cased in English, as Android's (ControlsText.rowStateNote).
    private var spokenState: String {
        let value: String
        // A switch speaks the side it shows: the asked one while its change waits.
        if row.kind == .toggle { value = row.current == nil && !row.pending ? ControlsText.notReported : shownOn ? L.on : L.off }
        else { value = row.currentText ?? ControlsText.notReported }
        let shown = row.lastKnown ? ControlsText.lastKnownValue(value) : value
        let state: String
        if row.pending { state = ControlsText.confirmingPart }
        else if let chip = row.chip { state = ControlsText.rowStateNote(chip) }
        else if row.parkedBlocked { state = ControlsText.stopPart }
        else if let note = row.note { state = ControlsText.rowStateNote(note) }
        else { state = "" }
        return shown + state
    }

    // MARK: taps

    /// The row's line (Android's row.line click): a parked or switched-off row says why; a switch flips; a choice or a
    /// number opens its sheet.
    private func lineTapped() {
        // An Experimental entry opens its control's try (MainActivity.labEntry's chevron).
        if row.kind == .experimental { ExperimentalRoute.open(row.key, router); return }
        if let why = refusal() { model.rides.notify(why); return }
        guard row.enabled else { return }
        switch row.kind {
        case .toggle: flip(!shownOn)
        case .choice, .slider, .topSpeed: choosing = true
        case .experimental: break
        }
    }

    private func refusal() -> String? {
        if row.parkedBlocked { return ControlsText.stopToChange }
        return row.offWords
    }

    /// The rider flipped the switch (its haptic plays in VoltSwitchStyle): the change toward that side, or why not.
    private func flip(_ on: Bool) {
        if let why = refusal() { model.rides.notify(why); return }
        guard row.enabled, let value = on ? row.onValue : row.options.first?.value else { return }
        ControlTaps.pick(connection, row, value, ask: { asking = $0 }, sent: say)
    }

    /// A refused change says why for a moment (BleController.refused's notice).
    private func say(_ request: ChangeRequest) {
        if let words = ControlPanel.tapWords(request) { model.rides.notify(words) }
    }
}
