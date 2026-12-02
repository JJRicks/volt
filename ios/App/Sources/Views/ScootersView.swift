// My scooters (Settings › My scooters, HubPages.SETTINGS_SCOOTERS), as Android's (MoreScreen's scooter list): "Add a
// scooter" first, then a card per saved scooter with its name, the "Current" pill (the active scooter) and connection
// state, the model, and a Connect or Disconnect button; then Connection & recording's "Connect automatically" and
// "Stay connected in background".
// Tapping a card or its Connect makes that scooter the active one, connects, and goes back to Home, as Android does.

import SwiftUI
import UniformTypeIdentifiers
import VoltKit

struct ScootersView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var forgetting: ScooterRow?

    /// Android's Connect on a scooter row: that scooter becomes the active one (a simulation ends), connects, and Home
    /// shows it.
    private func useAndGoHome(_ id: UUID) {
        if model.connection?.isSimulated == true { model.disconnect() }
        model.connect(id)
        router.path = []
    }

    var body: some View {
        VoltPage(title: L.scooters) {
            Button { router.path.append(.add) } label: {
                VoltCard(padding: 14, outlined: true) {
                    HStack(spacing: 14) {
                        VoltIconSquare(symbol: "plus")
                        Text(L.addScooter)
                            .font(Saira.font(.bold, 20, relativeTo: .title3))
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
                    .font(Saira.font(.regular, 17, relativeTo: .body))
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.horizontal, 4)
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
                            forget: { forgetting = row })
            }

            // Connection & recording (moved here from App preferences on Android): Connect automatically, then Stay
            // connected in background with Android's sub-line. Telemetry refresh isn't ported yet (nav-STATE.md).
            SettingsLabel(text: L.connectionSection)
            SettingsGroup {
                SettingsToggleRow(title: L.autoConnect, isOn: Binding(get: { model.autoConnect }, set: { model.autoConnect = $0 }))
                Divider().overlay(VoltPalette.outline).padding(.leading, 18)
                SettingsToggleRow(title: L.backgroundConnection, subtitle: L.backgroundConnectionSub,
                                  isOn: Binding(get: { model.backgroundConnection }, set: { model.backgroundConnection = $0 }))
            }
        }
        .navigationTitle("")
        #if DEBUG
        // Renders only (-voltScroll bottom): the Connection & recording rows in sight.
        .defaultScrollAnchor(UserDefaults.standard.string(forKey: "voltScroll") == "bottom" ? .bottom : nil)
        .onReceive(router.$renderForget) { id in
            guard let id, let row = model.rows().first(where: { $0.id == id }) else { return }
            forgetting = row
        }
        #endif
        .sheet(item: $forgetting) { row in
            KeySaveSheet.forget(row: row, keys: model.keysToSaveBeforeForgetting(row.id)) { confirmed in
                model.forget(row.id, ownerConfirmedSaved: confirmed)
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
    @ScaledMetric(relativeTo: .largeTitle) private var picture: CGFloat = 72

    var body: some View {
        VoltCard(padding: 18, outlined: true) {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .center, spacing: 14) {
                            // Android shows the model's photo; the iPhone app has no photos yet.
                            Image(systemName: "scooter")
                                .font(.system(size: picture * 0.5))
                                .foregroundStyle(VoltPalette.muted)
                                .frame(width: picture, height: picture)
                                .accessibilityHidden(true)
                            Text(row.title)
                                .font(Saira.font(.bold, 24, relativeTo: .title2))
                                .foregroundStyle(VoltPalette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.trailing, 40)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 10) { pill; status }
                            VStack(alignment: .leading, spacing: 6) { pill; status }
                        }
                        Text(row.model)
                            .font(Saira.font(.regular, 17, relativeTo: .body))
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
                    Button(L.forgetThis, systemImage: "trash", role: .destructive, action: forget)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(VoltPalette.muted)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(VoltPalette.raised))
                }
                .accessibilityLabel(L.forgetThis)
            }
        }
        .contextMenu {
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
            Text(row.status)
                .font(Saira.font(.regular, 17, relativeTo: .body))
                .foregroundStyle(VoltPalette.muted)
        }
    }
}

/// Shows owner keys about to be deleted or replaced (masked, with reveal and Copy) and holds the action until the owner
/// confirms they've saved them (ForgetGate): Forget, and an Add that would replace a key still waiting for its owner check.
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

    /// Forget: removes the scooter and every key it has.
    static func forget(row: ScooterRow, keys: [(key: String, pending: Bool)], forget: @escaping (Bool) -> Bool) -> KeySaveSheet {
        KeySaveSheet(title: L.forgetTitle(row.title), subtitle: L.forgetMessage, saveTitle: L.forgetSaveKeyTitle,
                     saveBody: L.forgetSaveKeyBody, actionTitle: L.forget, keys: keys, act: forget)
    }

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
                                .font(Saira.font(.bold, 20, relativeTo: .title3))
                                .foregroundStyle(VoltPalette.text)
                            Text(saveBody)
                                .font(Saira.font(.regular, 16, relativeTo: .subheadline))
                                .foregroundStyle(VoltPalette.muted)
                            ForEach(keys, id: \.key) { item in keyBlock(item.key, pending: item.pending) }
                            Button { revealed.toggle() } label: {
                                Label(revealed ? L.hideKey : L.showKey, systemImage: revealed ? "eye.slash" : "eye")
                            }
                            .font(Saira.font(.semibold, 17, relativeTo: .body))
                            .foregroundStyle(VoltPalette.accentText)
                            Toggle(isOn: $confirmed) {
                                Text(keys.count > 1 ? L.savedKeysConfirm : L.savedKeyConfirm)
                                    .font(Saira.font(.semibold, 17, relativeTo: .body))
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
                            .font(Saira.font(.semibold, 16, relativeTo: .body))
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
                        .font(Saira.font(.semibold, 17, relativeTo: .body))
                        .foregroundStyle(VoltPalette.accentText)
                        .frame(minHeight: 44)
                }
            }
        }
    }

    private func keyBlock(_ key: String, pending: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(pending ? L.pendingKeyLabel : L.savedKeyLabel)
                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                .foregroundStyle(VoltPalette.muted)
            Text(revealed ? KeySaveSheet.grouped(key) : "•••• •••• ••••")
                .font(Saira.font(.semibold, 26, relativeTo: .title2))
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
            .font(Saira.font(.semibold, 17, relativeTo: .body))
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
