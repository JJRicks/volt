// Scooter › Security's own part, under the lock bar and Lock duration (MainActivity.scooterPage's SECURITY: securityLock,
// ControlsScreen, then MoreScreen's "Security" section embedded): Handlebar PIN (PIN unlock with Read PIN state, Set or
// change PIN), Proximity unlock (Pair this phone, the Proximity unlock switch with its PIN and pairing chips), the
// test-while-parked footnote, and Unlock without phone. Steps 1-3 are numbered on the rows, green once done, red for the
// next. Every tap goes through ScooterConnection's security functions (the session's gate); a refusal or a change under
// way shows Android's words in the app's message line over the page (RideOverlay, Android's toast).

import SwiftUI
import VoltKit

struct SecuritySection: View {
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var settingPin = false
    @State private var guide = false
    @State private var pairInfo = false

    var body: some View {
        let st = connection.security
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            VoltSectionLabel(text: SecurityText.pinHandlebar)
            SettingsGroup {
                PinRow(state: st, toggle: { connection.enablePin($0) }, read: { connection.readPin() })
                    .searchAnchor("pin")
                SecurityDivider()
                SecurityActionRow(symbol: "pencil", title: SecurityText.pinSetRow, enabled: st.owner && !st.busy, identifier: "security-set-pin") {
                    // MoreScreen.setPin: the owner, connected, or Android's words.
                    if st.owner { settingPin = true } else { say(SecurityText.pinOwnerFirst) }
                }
            }
            VoltSectionLabel(text: SecurityText.proximityLabel)
            SettingsGroup {
                SecurityActionRow(step: "2", stepState: st.pairStep, title: SecurityText.proximityPair,
                                  value: st.paired ? SecurityText.paired : nil,
                                  enabled: ProximityFollowUp.pairEnabled(owner: st.owner, busy: st.busy, paired: st.paired, pinOn: st.pinOn, proximity: st.proximity),
                                  identifier: "security-pair") {
                    if connection.pair() { pairInfo = true }
                }
                SecurityDivider()
                ProximityRow(state: st, toggle: { connection.setProximity($0) }, explain: { say($0) })
                    .searchAnchor("proximity_key")
            }
            if let note = st.footnote {
                Text(note)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("security-notice")
                    .voltRevealed()
            }
            SettingsGroup {
                SecurityActionRow(symbol: "info.circle", title: SecurityText.guideRow, enabled: true, identifier: "security-guide") { guide = true }
            }
        }
        // MoreScreen.refreshSecurity (:3676): the notice fades in and out while the section glides (D5).
        .voltReveals(st.footnote != nil)
        // Leaving Security drops a switch change still waiting for its PIN read: never sent (MoreScreen.close).
        .onDisappear { connection.securityLeft() }
        // Security on screen reads the PIN state itself, once per visit and link (Android #991, readOnOpen). Leaving
        // Volt ends the visit (AppModel.appVisible → securityLeft), so coming back to Security is a new visit that reads
        // again; nothing is asked while Volt isn't in front (#1029 r1 F01).
        .onAppear { if scenePhase == .active { connection.securityShown() } }
        .onChange(of: connection.controls) { _, _ in if scenePhase == .active { connection.securityShown() } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { connection.securityShown() } }
        #if DEBUG
        .onAppear {
            switch SecurityRenderScenes.sheet() {
            case "setpin"?: DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { settingPin = true }
            case "guide"?: guide = true
            case "pair"?: DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { pairInfo = true }
            default: break
            }
        }
        #endif
        .sheet(isPresented: $settingPin) { SetPinSheet(connection: connection) }
        .sheet(isPresented: $guide) { PinGuideSheet() }
        .alert(SecurityText.pairTitle, isPresented: $pairInfo, actions: { Button(L.ok, role: .cancel) {} },
               message: { Text(SecurityText.pairBody) })
    }

    /// Android's toast: the app's message line over the page (seen wherever the page is scrolled); a newer one replaces it.
    private func say(_ text: String) { SecuritySection.announce(text, model.rides) }

    /// Android's toast: the app's message line over whatever page is shown (a PIN or proximity outcome that lands after
    /// the rider left the Security page too: AppModel.wireSecurityNotices).
    static func announce(_ text: String, _ rides: RideController) {
        rides.notifyLong(text)
        #if DEBUG
        // Renders: the words stay up until the screenshot.
        if SecurityRenders.keepsMessage {
            for i in 1...6 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 * Double(i)) { rides.notifyLong(text) } }
        }
        #endif
    }
}

struct SecurityDivider: View {
    var body: some View { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
}

/// MoreScreen.RowIcon: a 34 dp rounded box with the row's glyph (red, grey when the row is off), or a step's number in a
/// circle: green once done (2), red for the next step (1), grey outline after that (0).
struct SecurityRowIcon: View {
    var symbol: String? = nil
    var step: String? = nil
    var stepState = 0
    var enabled = true
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 34
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous)
                .fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised)
            if let step {
                let fill: Color = stepState == 2 ? VoltPalette.ok : stepState == 1 ? VoltPalette.accent : .clear
                Circle().fill(fill).frame(width: side * 0.68, height: side * 0.68)
                if stepState == 0 { Circle().strokeBorder(VoltPalette.muted.opacity(0.6), lineWidth: 1.2).frame(width: side * 0.68, height: side * 0.68) }
                Text(step)
                    .font(.system(size: side * 0.34 * 1.05, weight: .bold))
                    .foregroundStyle(stepState == 0 ? VoltPalette.muted : Color.white)
            } else if let symbol {
                Image(systemName: symbol)
                    .voltSymbol(17)
                    .foregroundStyle(enabled ? VoltPalette.accentText : VoltPalette.muted)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// A tappable row: icon, title, an optional value, chevron. Off rows stay tappable only where Android's do.
struct SecurityActionRow: View {
    var symbol: String? = nil
    var step: String? = nil
    var stepState = 0
    let title: String
    var value: String? = nil
    var enabled = true
    var identifier = ""
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                if !typeSize.isAccessibilitySize || step != nil { SecurityRowIcon(symbol: symbol, step: step, stepState: stepState, enabled: enabled) }
                Text(title)
                    .font(VoltType.body.font)
                    .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let value {
                    Text(value)
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.ok)
                }
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted.opacity(enabled ? 1 : 0.4))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, 9)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
}

/// Step 1: PIN unlock. Its sub-line is the PIN's state (Enabled in green), Read PIN state sits before the switch (a
/// spinner while the scooter confirms a PIN change), and the switch works once a PIN is set.
private struct PinRow: View {
    let state: SecurityState
    let toggle: (Bool) -> Void
    let read: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let readEnabled = state.owner && !state.busy
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: VoltMetrics.rowIconGap))
        layout {
            HStack(spacing: VoltMetrics.rowIconGap) {
                SecurityRowIcon(step: "1", stepState: state.pinStep)
                VStack(alignment: .leading, spacing: 2) {
                    // Row.enabled: the title greys with its switch (MoreScreen.refreshSwitch).
                    Text(SecurityText.pinFallback)
                        .font(VoltType.body.font)
                        .foregroundStyle(state.pinSwitchEnabled ? VoltPalette.text : VoltPalette.muted)
                    Text(state.pinStatus)
                        .font(VoltType.caption.font)
                        .foregroundStyle(state.pinOn ? VoltPalette.ok : VoltPalette.muted)
                        .accessibilityIdentifier("security-pin-status")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                if state.pinPending {
                    ProgressView().controlSize(.small).tint(VoltPalette.accent)
                        .frame(width: 20, height: 20).padding(.leading, 10)
                        .accessibilityLabel(SecurityText.waitingConfirmation)
                } else {
                    Button(action: read) {
                        Image(systemName: "clock.arrow.circlepath")
                            .voltSymbol(18)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.voltRow)
                    .disabled(!readEnabled)
                    .opacity(readEnabled ? 1 : 0.35)
                    .accessibilityLabel(SecurityText.pinRead)
                    .accessibilityIdentifier("security-read-pin")
                }
                Toggle(SecurityText.pinFallback, isOn: Binding(get: { state.pinSwitch ?? false }, set: { toggle($0) }))
                    .labelsHidden()
                    .tint(VoltPalette.accent)
                    .disabled(!state.pinSwitchEnabled)
                    .modifier(SwitchStateNotReported(unknown: state.pinSwitch == nil))
                    .accessibilityIdentifier("security-pin-switch")
            }
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 9)
        .frame(minHeight: 58)
        // MoreScreen.toggleRow: a tap anywhere on the row flips the switch once it can be used (D3); Read PIN state
        // keeps its own taps.
        .switchRowTap(on: state.pinSwitch ?? false, enabled: state.pinSwitchEnabled, set: toggle)
    }
}

/// Step 3: Proximity unlock, with the PIN and pairing chips under its title and the follow-up note. A switch that can't
/// be used says why when its row is tapped (MoreScreen: "A disabled switch explains itself").
private struct ProximityRow: View {
    let state: SecurityState
    let toggle: (Bool) -> Void
    let explain: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let on = state.proximity == 1
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: VoltMetrics.rowIconGap))
        layout {
            HStack(alignment: .top, spacing: VoltMetrics.rowIconGap) {
                SecurityRowIcon(step: "3", stepState: state.proximityStep)
                VStack(alignment: .leading, spacing: 5) {
                    Text(SecurityText.proximityLabel)
                        .font(VoltType.body.font)
                        .foregroundStyle(state.proximitySwitchEnabled ? VoltPalette.text : VoltPalette.muted)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { chips }
                        VStack(alignment: .leading, spacing: 4) { chips }
                    }
                    if let note = state.proximityNote {
                        Text(note)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .accessibilityIdentifier("security-proximity-note")
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 4) {
                if state.proximityPending {
                    ProgressView().controlSize(.small).tint(VoltPalette.accent).frame(width: 20, height: 20).padding(.trailing, 6)
                        .accessibilityLabel(SecurityText.waitingConfirmation)
                }
                Toggle(SecurityText.proximityLabel, isOn: Binding(get: { on }, set: { toggle($0) }))
                    .labelsHidden()
                    .tint(VoltPalette.accent)
                    .disabled(!state.proximitySwitchEnabled)
                    .accessibilityLabel(state.proximityReason.map { SecurityText.proximityDescription(SecurityText.proximityLabel, $0) } ?? SecurityText.proximityLabel)
                    .modifier(SwitchStateNotReported(unknown: state.proximity == nil))
                    .accessibilityIdentifier("security-proximity-switch")
            }
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 9)
        .frame(minHeight: 58)
        .contentShape(Rectangle())
        // MoreScreen :2034-2037: a tap on the row flips a usable switch (D3); a disabled one says what is still missing.
        .onTapGesture {
            if SwitchRow.tap(on: on, enabled: state.proximitySwitchEnabled, set: toggle) { return }
            if let why = state.proximityReason { explain(why) }
        }
    }

    @ViewBuilder private var chips: some View {
        SecurityChip(text: state.pinOn ? SecurityText.chipPinOnValue : SecurityText.chipPinOffValue, filled: state.pinOn,
                     spoken: state.pinOn ? SecurityText.chipPinOn : state.pin?.status == 0 ? SecurityText.chipPinOff : SecurityText.chipPinUnread)
        // iOS never says whether this iPhone is paired: the chip says so rather than "not paired".
        SecurityChip(text: state.paired ? SecurityText.chipPairedValue : SecurityText.unknownPairingChip, filled: state.paired,
                     spoken: state.paired ? SecurityText.chipPaired : SecurityText.unknownPairingChip)
    }
}

/// MoreScreen.pill: 11.5 sp semibold, green-tinted when done, raised grey otherwise.
private struct SecurityChip: View {
    let text: String
    let filled: Bool
    let spoken: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text)
            .font(VoltTypeSpec(.semibold, 11.5, .caption).font)
            .lineLimit(1)
            .foregroundStyle(filled ? VoltPalette.ok : VoltPalette.muted)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Capsule().fill(filled ? VoltPalette.ok.opacity(scheme == .dark ? 0.18 : 0.13) : VoltPalette.raised))
            .accessibilityLabel(spoken)
    }
}

#if DEBUG
/// Renders only: the page's message stays on screen (no four-second clear) so a render can show it.
enum SecurityRenders {
    static var keepsMessage: Bool { ProcessInfo.processInfo.arguments.contains("-voltRender") }
}
#endif

/// A switch whose state the scooter hasn't reported: drawn off, but said as "Not reported" (MoreScreen.describeSwitch),
/// never as Off. A reported state keeps the switch's own On or Off.
struct SwitchStateNotReported: ViewModifier {
    let unknown: Bool
    static var words: String { TextCatalog.string("common_not_reported") }
    func body(content: Content) -> some View {
        if unknown { content.accessibilityValue(Self.words) } else { content }
    }
}
