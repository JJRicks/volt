// My scooters (Settings › My scooters, HubPages.SETTINGS_SCOOTERS), as Android's (MoreScreen's scooter list): "Add a
// scooter" first, then a card per saved scooter with its name, the "Current" pill (the active scooter) and connection
// state, the model, and a Connect or Disconnect button; then Connection & recording's "Telemetry refresh", "Connect
// automatically" and "Stay connected in background".
// Tapping a card or its Connect makes that scooter the active one, connects, and goes back to Home, as Android does.

import SwiftUI
import UniformTypeIdentifiers
import VoltKit

struct ScootersView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var forgetting: ScooterRow?
    /// Release this scooter (Views/Security/ReleaseViews.swift), and the words for how a release ended or why it can't start.
    @State private var releasing: ScooterRow?
    @State private var releaseNote: String?
    /// Find at a new address (Views/Setup/FindNearbySheet.swift).
    @State private var finding: FindTarget?

    /// Android's Connect on a scooter row: that scooter becomes the active one (a simulation ends), connects, and Home
    /// shows it.
    private func useAndGoHome(_ id: UUID) {
        if model.connection?.isSimulated == true { model.disconnect() }
        model.connect(id)
        router.path = []
    }

    /// MoreScreen.addScooter: refused while the scooter can't change (a recording); a simulation ends and the connection
    /// closes, then setup's guide opens on its path page over this one (Cancel comes back here).
    private func addScooter() {
        if model.refuseScooterChange() { return }
        if model.connection?.isSimulated == true { model.exitSimulation() }
        model.disconnect()
        SetupSession.open(router: router, rerun: true)
    }

    /// FindNearby.offerRow: a saved scooter with an address and a serial; never while simulating.
    private func findAction(_ id: UUID) -> (() -> Void)? {
        guard let s = model.saved.first(where: { $0.id == id }), model.connection?.isSimulated != true,
              FindNearby.offerRow(savedMac: s.hardwareAddress, savedSerial: s.serial) else { return nil }
        return { finding = FindTarget(id: id) }
    }

    /// MoreScreen's Release tap: releaseReady first (connected to this scooter, parked, nothing waiting), else its words.
    private func startRelease(_ row: ScooterRow) {
        if let why = model.releaseRefusal(row.id) { releaseNote = why; return }
        releasing = row
    }

    var body: some View {
        VoltPage(title: L.scooters) {
            // My scooters needs the scooter's service on Android: with Bluetooth refused, the card that asks for it.
            BluetoothAllowCard(hub: model.bluetooth)
            // Android's addScooter: setup's guide again from its path page (OnboardingScreen.restart), Cancel back here.
            Button { addScooter() } label: {
                // Ui.secondaryButton (MoreScreen.java:914): the 14 sp semibold label centred, an icon square at the start.
                VoltCard(padding: VoltMetrics.cardPadding - 2, outlined: true) {
                    HStack(spacing: VoltMetrics.rowIconGap) {
                        VoltIconSquare(symbol: "plus")
                        Text(L.addScooter)
                            .font(VoltType.button.font)
                            .foregroundStyle(VoltPalette.text)
                            .frame(maxWidth: .infinity)
                        // Balances the icon so the words sit in the middle, as on Android.
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
            }
            .buttonStyle(.plain)

            let rows = model.rows()
            if rows.isEmpty {
                Text(L.emptyScooters)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.vertical, 8)
            }
            ForEach(rows) { row in
                ScooterCard(row: row,
                            isCurrent: model.activeScooter?.id == row.id,
                            linked: model.connection.map { $0.scooterID == row.id && !AppModel.disconnected($0.phase) } ?? false,
                            open: { useAndGoHome(row.id) },
                            toggle: {
                                if model.connection?.scooterID == row.id,
                                   let phase = model.connection?.phase, !AppModel.disconnected(phase) {
                                    model.disconnect()
                                } else {
                                    useAndGoHome(row.id)
                                }
                            },
                            forget: { forgetting = row },
                            find: findAction(row.id),
                            release: { startRelease(row) },
                            held: model.releaseHeld(row.id))
            }

            // Connection & recording (moved here from App preferences on Android): Telemetry refresh with its value,
            // Connect automatically, then Stay connected in background with Android's sub-line; MoreScreen.row's size
            // and icon tiles (clock, bluetooth, bluetooth).
            SettingsLabel(text: L.connectionSection)
            SettingsGroup {
                SettingsActionRow(title: L.telemetryRefresh, value: ConnectionSettings.refreshValue(model.refreshMs), style: .more,
                                  icon: "clock", identifier: "telemetry-refresh") { router.settingsSheet = .telemetryRefresh }
                Divider().overlay(VoltPalette.outline).padding(.leading, 18)
                SettingsToggleRow(title: L.autoConnect, style: .more, icon: "bluetooth",
                                  isOn: Binding(get: { model.autoConnect }, set: { model.autoConnect = $0 }))
                Divider().overlay(VoltPalette.outline).padding(.leading, 18)
                SettingsToggleRow(title: L.backgroundConnection, subtitle: L.backgroundConnectionSub, style: .more, icon: "bluetooth",
                                  isOn: Binding(get: { model.backgroundConnection }, set: { model.backgroundConnection = $0 }))
                RideSwitchRows()
            }
        }
        .navigationTitle("")
        #if DEBUG
        // Renders only (-voltScroll bottom): the Connection & recording rows in sight.
        .defaultScrollAnchor(UserDefaults.standard.string(forKey: "voltScroll") == "bottom" ? .bottom : nil)
        .onAppear {
            // Renders only (-voltSecuritySheet release): Release's sheet for the first scooter.
            if SecurityRenderScenes.sheet() == "release", let row = model.rows().first {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { releasing = row }
            }
        }
        .onReceive(router.$renderForget) { id in
            guard let id, let row = model.rows().first(where: { $0.id == id }) else { return }
            forgetting = row
        }
        #endif
        .sheet(item: $finding, onDismiss: { if model.connection?.findPick != nil { router.path = [] } }) { target in
            FindNearbySheet(scooterID: target.id).environmentObject(model).environmentObject(model.bluetooth)
        }
        .sheet(item: $releasing) { row in
            ReleaseSheet(row: row) { outcome in releaseNote = AppModel.releaseWords(outcome) }
            .environmentObject(model)
        }
        .alert(releaseNote ?? "", isPresented: Binding(get: { releaseNote != nil }, set: { if !$0 { releaseNote = nil } }),
               actions: { Button(L.ok, role: .cancel) {} })
        .sheet(item: $forgetting) { row in
            ForgetSheet(row: row)
            // The sheet covers the window's overlay: "Stop the recording first" shows on the sheet itself.
            .overlay(alignment: .bottom) { RideOverlay() }
            .environmentObject(model)
        }
    }
}

/// MoreScreen.telemetryRate: "Rides always 2 s", then 2, 5 or 10 seconds; a choice is saved at once (the dialog stays
/// open), Done closes it.
struct TelemetryRefreshSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let selection = Binding(get: { ConnectionSettings.refreshChoice(model.refreshMs) },
                                set: { model.refreshMs = ConnectionSettings.refreshChoicesMs[$0] })
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L.telemetryRefreshRides).font(VoltType.body.font).foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                    TelemetryRefreshChoices(selection: selection)
                }
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.top, 8)
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.telemetryRefresh)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The three choices side by side in Volt's type (Android's SegmentedSelector), or, when they don't fit at the text size
/// drawn (Volt's own Text size and the iPhone's together), one under another: never a word cut or squeezed.
struct TelemetryRefreshChoices: View {
    @Binding var selection: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            RefreshSegments(selection: $selection)
            RefreshChoiceList(selection: $selection)
        }
        .accessibilityIdentifier("telemetry-refresh-choice")
    }
}

private struct RefreshSegments: View {
    @Binding var selection: Int

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(L.telemetryRefreshChoices.enumerated()), id: \.offset) { index, words in
                Button { selection = index } label: {
                    Text(words)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .background(Capsule().fill(index == selection ? VoltPalette.raised : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == selection ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(VoltPalette.surface))
        .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
    }
}

/// Telemetry refresh's choices one under another, the chosen one ticked.
private struct RefreshChoiceList: View {
    @Binding var selection: Int

    var body: some View {
        VoltCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(L.telemetryRefreshChoices.enumerated()), id: \.offset) { index, words in
                    if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.leading, VoltMetrics.cardPadding) }
                    Button { selection = index } label: {
                        HStack {
                            Text(words)
                                .font(VoltType.rowTitle.font)
                                .foregroundStyle(VoltPalette.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if index == selection {
                                Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText).accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, VoltMetrics.cardPadding)
                        .padding(.vertical, VoltMetrics.rowPaddingVertical)
                        .frame(minHeight: VoltMetrics.rowMinHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(index == selection ? .isSelected : [])
                }
            }
        }
    }
}

struct ScooterCard: View {
    let row: ScooterRow
    let isCurrent: Bool
    /// Connecting or connected: the button is Disconnect.
    var linked = false
    let open: () -> Void
    let toggle: () -> Void
    let forget: () -> Void
    /// Find at a new address, when FindNearby offers it.
    var find: (() -> Void)? = nil
    /// Release this scooter (OwnerRelease.offered: every iPhone profile is its owner's), above Forget as on Android.
    var release: (() -> Void)? = nil
    /// A release of this scooter is held: its status says so while it isn't linked (MoreScreen: bleReleaseHeld).
    var held = false
    @ScaledMetric(relativeTo: .title3) private var pictureWidth: CGFloat = VoltMetrics.scooterPictureWidth
    @ScaledMetric(relativeTo: .title3) private var pictureHeight: CGFloat = VoltMetrics.scooterPictureHeight
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // MoreScreen.ScooterCard (:986-1022): 16 dp inside (14 at the foot), the picture and name, the Current pill and
        // status 8 dp under them, the model 8 dp under that, the button 12 dp under it.
        VoltCard(padding: VoltMetrics.scooterCardPadding, outlined: true) {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: VoltMetrics.scooterPictureGap) {
                            // Android shows the model's photo (28 dp fallback glyph); the iPhone app has no photos yet. At the
                            // accessibility sizes the name takes the picture's room, so it never breaks inside a word.
                            if !typeSize.isAccessibilitySize {
                                Image(systemName: "scooter")
                                    .voltSymbol(28, relativeTo: .title3)
                                    .foregroundStyle(VoltPalette.muted)
                                    .frame(width: pictureWidth, height: pictureHeight)
                                    .accessibilityHidden(true)
                            }
                            Text(row.title)
                                .font(VoltType.scooterName.font)
                                .foregroundStyle(VoltPalette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, VoltMetrics.scooterMenu)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { pill; status }
                            VStack(alignment: .leading, spacing: 6) { pill; status }
                        }
                        Text(row.model)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)

                Button(linked ? L.disconnect : L.connect, action: toggle)
                    .buttonStyle(VoltPrimaryButtonStyle())
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    if let find { Button(FindText.entry, systemImage: "dot.radiowaves.left.and.right", action: find) }
                    if let release { Button(SecurityText.release, systemImage: "arrow.counterclockwise", role: .destructive, action: release) }
                    Button(L.forgetThis, systemImage: "trash", role: .destructive, action: forget)
                } label: {
                    // Android's pencil button (MoreScreen.java:1000-1004): an 18 dp glyph on a raised 48 dp square, 14 dp corners.
                    Image(systemName: "ellipsis")
                        .voltSymbol(18, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .frame(width: VoltMetrics.scooterMenu, height: VoltMetrics.scooterMenu)
                        .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
                }
                // With Find at a new address in it, the menu is Android's Edit button; Forget alone keeps its name.
                .accessibilityLabel(find == nil && release == nil ? L.forgetThis : TextCatalog.string("more_scooters_edit_named", row.title))
            }
        }
        .contextMenu {
            if let find { Button(FindText.entry, systemImage: "dot.radiowaves.left.and.right", action: find) }
            if let release { Button(SecurityText.release, systemImage: "arrow.counterclockwise", role: .destructive, action: release) }
            Button(L.forgetThis, systemImage: "trash", role: .destructive, action: forget)
        }
    }

    @ViewBuilder private var pill: some View {
        if isCurrent { VoltPill(text: L.currentScooter) }
    }

    private var status: some View {
        HStack(spacing: 6) {
            Circle().fill(row.live ? VoltPalette.ok : VoltPalette.muted.opacity(0.6)).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(held && !linked ? SecurityText.heldLine : row.status)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
        }
    }
}

/// Shows an owner key about to be replaced (masked, with reveal and Copy) and holds the action until the owner confirms
/// they've saved it (ForgetGate): an Add that would replace a key still waiting for its owner check. (Forget asks
/// Android's question instead: ForgetSheet.)
struct KeySaveSheet: View {
    let title: String
    let subtitle: String
    let saveTitle: String
    let saveBody: String
    let actionTitle: String
    /// Every key the action would delete or replace (saved, and a pending new one), each shown before the owner
    /// confirms. Empty: no key (then the action needs no confirmation).
    let keys: [(key: String, pending: Bool)]
    /// Runs the action; returns false if refused.
    let act: (_ confirmedSaved: Bool) -> Bool
    /// Shown inside the sheet when the action fails once the owner confirmed (Add's Keychain save); nil shows nothing.
    var failure: String? = nil

    /// Add with another key while one is waiting for the owner check: the scooter may already be tied to that one.
    static func replacePending(_ pending: String, add: @escaping (Bool) -> Bool) -> KeySaveSheet {
        KeySaveSheet(title: L.replacePendingTitle, subtitle: L.replacePendingMessage, saveTitle: L.forgetSaveKeyTitle,
                     saveBody: L.replacePendingSaveBody, actionTitle: L.saveAndContinue, keys: [(pending, true)], act: add,
                     failure: L.saveFailed)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var confirmed = false
    @State private var copied: String?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VoltPage(title: title, subtitle: subtitle) {
                if !keys.isEmpty {
                    VoltCard(outlined: true) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(saveTitle)
                                .font(VoltType.body.weight(.bold).font)
                                .foregroundStyle(VoltPalette.text)
                            Text(saveBody)
                                .font(VoltType.rowValue.font)
                                .foregroundStyle(VoltPalette.muted)
                            ForEach(keys, id: \.key) { item in keyBlock(item.key, pending: item.pending) }
                            Button { revealed.toggle() } label: {
                                Label(revealed ? L.hideKey : L.showKey, systemImage: revealed ? "eye.slash" : "eye")
                            }
                            .font(VoltType.body.weight(.semibold).font)
                            .foregroundStyle(VoltPalette.accentText)
                            Toggle(isOn: $confirmed) {
                                Text(keys.count > 1 ? L.savedKeysConfirm : L.savedKeyConfirm)
                                    .font(VoltType.body.weight(.semibold).font)
                                    .foregroundStyle(VoltPalette.text)
                            }
                            .tint(VoltPalette.accent)
                        }
                    }
                }
            } bottom: {
                VStack(spacing: 10) {
                    if failed, let failure {
                        Text(failure)
                            .font(VoltType.body.weight(.semibold).font)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button(actionTitle) {
                        if act(confirmed) { dismiss() } else { failed = confirmed || keys.isEmpty }
                    }
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .disabled(!ForgetGate.mayForget(hasKey: !keys.isEmpty, ownerConfirmedSaved: confirmed))
                    Button(L.cancel) { dismiss() }
                        .font(VoltType.body.weight(.semibold).font)
                        .foregroundStyle(VoltPalette.accentText)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func keyBlock(_ key: String, pending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pending ? L.pendingKeyLabel : L.savedKeyLabel)
                .font(VoltType.rowValue.font)
                .foregroundStyle(VoltPalette.muted)
            Text(revealed ? KeySaveSheet.grouped(key) : "•••• •••• ••••")
                .font(VoltTypeSpec(.semibold, 26, .title2).font)
                .monospaced()
                .foregroundStyle(VoltPalette.text)
                .textSelection(.enabled)
                .accessibilityLabel(pending ? L.pendingKeyLabel : L.savedKeyLabel)
                .accessibilityValue(revealed ? KeySaveSheet.grouped(key) : L.keyBoxAccessibility(12))
            Button {
                // This device only, and gone after two minutes: the key shouldn't linger on the pasteboard or sync.
                UIPasteboard.general.setItems([[UTType.plainText.identifier: key]],
                                              options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                copied = key
            } label: {
                Label(copied == key ? L.copied : L.copyKey, systemImage: copied == key ? "checkmark" : "doc.on.doc")
            }
            .font(VoltType.body.weight(.semibold).font)
            .foregroundStyle(VoltPalette.accentText)
        }
        .padding(.vertical, 4)
    }

    /// "860012345678" → "8600 1234 5678".
    static func grouped(_ key: String) -> String {
        stride(from: 0, to: key.count, by: 4).map { i -> String in
            let start = key.index(key.startIndex, offsetBy: i)
            return String(key[start..<key.index(start, offsetBy: min(4, key.count - i))])
        }.joined(separator: " ")
    }
}

/// The scooter Find at a new address is open for.
struct FindTarget: Identifiable { let id: UUID }
