// Forget, as Android asks it (MoreScreen.forgetScooter and forgetOwner). A scooter with no owner key: the body, Save
// backup first, Cancel and Forget. An owner scooter (KeyBackups, owner 2026-11-13: no tap may lock a rider out of their
// own scooter): the owner-key warning, then either "Backup with this key saved <date>." with Forget, or "Save a backup
// with this key first" with Save backup first (Back up with Scooters chosen) and Cancel, and no Forget. The tap checks
// again, so a key changed since the sheet opened asks again. A pending new key (iPhone only: typed again, waiting for its
// owner check) is never in a backup: it is shown to copy, and Forget waits for the owner's word that it's saved.
import SwiftUI
import UniformTypeIdentifiers
import VoltKit

struct ForgetSheet: View {
    let row: ScooterRow
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var revealed = false
    @State private var copied: String?
    @State private var pendingSaved = false

    var body: some View {
        let owner = model.keys.hasKey(for: row.id)
        let saved = model.backupHeldAt(row.id)
        let pending = model.keysToSaveBeforeForgetting(row.id).filter(\.pending)
        NavigationStack {
            VoltPage(title: L.forgetTitle(row.title)) {
                // dialogBox's detail and every note (MoreScreen.note): Ui.caption, 12 sp muted, 7 dp above and below.
                Text(L.forgetBody)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 7 - VoltMetrics.cardGap / 2)
                if owner {
                    note(L.forgetOwnerWarning, id: "forget-owner-warning")
                    if saved > 0 {
                        note(L.forgetBackedUp(DisplayTime.dateTime(wallMs: saved, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)),
                             id: "forget-backed-up")
                    } else {
                        note(L.forgetBackupNeeded, id: "forget-backup-needed")
                    }
                }
                ForEach(pending, id: \.key) { item in pendingKey(item.key) }
                if !pending.isEmpty {
                    // No backup holds a pending key: the owner confirms they've saved it (as Add's replace sheet asks).
                    Toggle(isOn: $pendingSaved) {
                        Text(L.savedKeyConfirm)
                            .font(VoltType.body.weight(.semibold).font)
                            .foregroundStyle(VoltPalette.text)
                    }
                    .tint(VoltPalette.accent)
                    .accessibilityIdentifier("forget-pending-saved")
                }
            } bottom: {
                VStack(spacing: 10) {
                    if owner && saved == 0 {
                        Button(L.saveBackupFirst) { saveBackup(preselect: "scooters") }
                            .buttonStyle(VoltPrimaryButtonStyle())
                            .accessibilityIdentifier("forget-save-backup")
                        Button(L.cancel) { dismiss() }
                            .buttonStyle(VoltSecondaryButtonStyle())
                    } else {
                        if !owner {
                            Button(L.saveBackupFirst) { saveBackup(preselect: nil) }
                                .buttonStyle(VoltSecondaryButtonStyle())
                        }
                        Button(L.forget) {
                            // Checked again at the tap: a key changed since the sheet opened needs its own backup.
                            if model.forget(row.id, pendingKeySaved: pendingSaved) { dismiss() }
                        }
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .disabled(!pending.isEmpty && !pendingSaved)
                        .accessibilityIdentifier("forget-confirm")
                        Button(L.cancel) { dismiss() }
                            .font(VoltType.body.weight(.semibold).font)
                            .foregroundStyle(VoltPalette.accentText)
                            .frame(minHeight: 44)
                    }
                }
            }
        }
    }

    /// Save backup first: the sheet closes and Back up opens (with Scooters chosen for an owner scooter, as Android).
    private func saveBackup(preselect: String?) {
        dismiss()
        DispatchQueue.main.async { AppSession.current?.askBackup(restore: false, preselect: preselect) }
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text)
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7 - VoltMetrics.cardGap / 2)
            .accessibilityIdentifier(id)
    }

    private func pendingKey(_ key: String) -> some View {
        VoltCard(outlined: true) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L.pendingKeyLabel)
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.muted)
                Text(revealed ? KeySaveSheet.grouped(key) : "•••• •••• ••••")
                    .font(VoltTypeSpec(.semibold, 26, .title2).font)
                    .monospaced()
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityLabel(L.pendingKeyLabel)
                    .accessibilityValue(revealed ? KeySaveSheet.grouped(key) : L.keyBoxAccessibility(12))
                HStack(spacing: 16) {
                    Button { revealed.toggle() } label: { Label(revealed ? L.hideKey : L.showKey, systemImage: revealed ? "eye.slash" : "eye") }
                    Button {
                        UIPasteboard.general.setItems([[UTType.plainText.identifier: key]],
                                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                        copied = key
                    } label: { Label(copied == key ? L.copied : L.copyKey, systemImage: copied == key ? "checkmark" : "doc.on.doc") }
                }
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.accentText)
            }
        }
    }
}
