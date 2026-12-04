// Release this scooter's screens: the confirmation (MoreScreen.releaseScooter: "Release <name>?", its body, Cancel and
// the red Release), opened from My scooters' menu above Forget; and the held-release sheet (MainActivity.showReleaseHold)
// over whatever is in front while a release that went out unconfirmed owes its question: Remove from Volt (Forget's own
// sheet, owner-key backup first) or Reconnect.
//
// The iPhone's one addition (the owner's no-lockout rule): a release that works removes the scooter and its owner key,
// so the confirmation offers Release only once a saved backup holds the key, as Forget does; before that its main action
// is Save backup first.

import SwiftUI
import VoltKit

struct ReleaseSheet: View {
    let row: ScooterRow
    let done: (OwnerRelease.Outcome) -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var refusal: String?

    var body: some View {
        let safe = model.releaseKeySafe(row.id)
        let saved = model.backupHeldAt(row.id)
        NavigationStack {
            VoltPage(title: SecurityText.releaseTitle(row.title)) {
                Text(SecurityText.releaseBody)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if safe && saved > 0 {
                    note(L.forgetBackedUp(DisplayTime.dateTime(wallMs: saved, use24Hour: AppSettingsState.use24Hour, locale: AppSettingsState.displayLocale)),
                         id: "release-backed-up")
                } else if !safe {
                    note(TextCatalog.string("ios_security_release_backup_needed"), id: "release-backup-needed")
                }
                if let refusal {
                    Text(refusal)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.accentText)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("release-refusal")
                }
            } bottom: {
                VStack(spacing: 10) {
                    if safe {
                        Button(SecurityText.releaseAction, action: release)
                            .buttonStyle(VoltPrimaryButtonStyle())
                            .accessibilityLabel(SecurityText.releaseNamed(row.title))
                            .accessibilityIdentifier("release-confirm")
                    } else {
                        Button(L.saveBackupFirst) {
                            dismiss()
                            DispatchQueue.main.async { AppSession.current?.askBackup(restore: false, preselect: "scooters") }
                        }
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .accessibilityIdentifier("release-save-backup")
                    }
                    Button(L.cancel) { dismiss() }
                        .buttonStyle(VoltSecondaryButtonStyle())
                }
            }
        }
    }

    /// The tap checks again (MoreScreen: releaseReady at the tap): a scooter that moved, disconnected or started
    /// recording since the sheet opened says why and sends nothing; a key changed since then asks for its backup.
    private func release() {
        if let why = model.releaseRefusal(row.id) { refusal = why; return }
        guard model.releaseKeySafe(row.id) else { return }
        dismiss()
        model.release(row.id, done: done)
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text)
            .font(VoltType.body.font)
            .foregroundStyle(VoltPalette.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(id)
    }
}

/// The held-release sheet over the app (SecurityArea's root): shown while a held release owes its question, until the
/// owner closes it or picks an action. Remove from Volt opens Forget's own sheet for that scooter.
struct ReleaseHeldRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    @State private var forgetting: ScooterRow?

    var body: some View {
        content
            .sheet(item: Binding(get: { forgetting == nil ? model.releaseOwed.map(HeldID.init) : nil },
                                 set: { if $0 == nil, let id = model.releaseOwed { model.releaseAsked(id) } })) { held in
                ReleaseHeldSheet(id: held.id, remove: {
                    model.releaseAsked(held.id)
                    forgetting = model.rows().first { $0.id == held.id }
                }, reconnect: { model.reconnectHeldRelease(held.id) })
                .environmentObject(model)
            }
            .sheet(item: $forgetting) { row in ForgetSheet(row: row).environmentObject(model) }
    }

    struct HeldID: Identifiable { let id: UUID }
}

struct ReleaseHeldSheet: View {
    let id: UUID
    let remove: () -> Void
    let reconnect: () -> Void
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let name = model.rows().first { $0.id == id }?.title ?? ""
        NavigationStack {
            VoltPage(title: SecurityText.heldTitle(name)) {
                Text(SecurityText.heldBody)
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("release-held-body")
            } bottom: {
                VStack(spacing: 10) {
                    Button { dismiss(); remove() } label: { label(SecurityText.heldRemove, "trash") }
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .accessibilityIdentifier("release-held-remove")
                    Button { dismiss(); reconnect() } label: { label(SecurityText.heldReconnect, "antenna.radiowaves.left.and.right") }
                        .buttonStyle(VoltSecondaryButtonStyle())
                        .accessibilityIdentifier("release-held-reconnect")
                    Text(SecurityText.heldReconnectNote)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }

    /// The narrow-label ladder: at the largest text sizes the words keep the room and the icon goes.
    @ViewBuilder private func label(_ title: String, _ icon: String) -> some View {
        if typeSize.isAccessibilitySize { Text(title) } else { Label(title, systemImage: icon) }
    }
}
