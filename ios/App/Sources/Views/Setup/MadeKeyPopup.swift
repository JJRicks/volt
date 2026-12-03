// "Write down your owner key" (Android's KeyPrompt, MadeKeyPrompt): once, only after the scooter accepted a key Volt
// made here. The key in big hex with spaces between bytes, "Please write this down!", Save backup file, and Done after
// about ten seconds (at once after a successful save). The "shown" record (onboarding made_key_shown) is written on
// dismissal, so a crash before it shows the popup again on the next launch. Screenshots and screen recording stay
// allowed (the owner's call): nothing here hides the key from them. The key is never logged.

import SwiftUI
import UniformTypeIdentifiers
import VoltKit

struct MadeKeyItem: Identifiable, Equatable {
    let id: UUID
    let key: String
}

/// Watches the active scooter: when its made key is due (SetupFlow.madeKeyDue), shows the popup over any page.
struct MadeKeyPromptHost: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @State private var item: MadeKeyItem?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.saved, initial: true) { _, _ in check() }
            .sheet(item: $item) { shown in
                MadeKeyPopup(key: shown.key) {
                    Self.recordShown(shown.id, settings: model.settings)
                    item = nil
                }
            }
    }

    private func check() {
        guard item == nil, let s = model.activeScooter, let key = model.keys.keyText(for: s.id) else { return }
        if Self.due(s, key: key, settings: model.settings) { item = MadeKeyItem(id: s.id, key: key) }
    }

    static func due(_ s: SavedScooter, key: String, settings: UserDefaults) -> Bool {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        let record = NewOwnerKey.PrefRecords(prefs).get(NewOwnerKey.key(s.id.uuidString))
        return SetupFlow.madeKeyDue(record: record, profileId: s.id.uuidString, key: key, savedAddress: s.hardwareAddress,
                                    serial: s.serial, shownFor: prefs.get(PrefsRegistry.Onboarding.madeKeyShown))
    }

    static func recordShown(_ id: UUID, settings: UserDefaults) {
        Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.Onboarding.madeKeyShown, id.uuidString)
        _ = settings.synchronize()
    }
}

struct MadeKeyPopup: View {
    let key: String
    let done: () -> Void
    @State private var shownAt = Date()
    @State private var saved = false
    @State private var askingPassword = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.periodic(from: shownAt, by: 1)) { context in
            let elapsed = Int64(context.date.timeIntervalSince(shownAt) * 1000)
            let left = MadeKeyPrompt.secondsLeft(elapsedMs: elapsed)
            let enabled = MadeKeyPrompt.doneEnabled(elapsedMs: elapsed, backupSaved: saved)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(SetupText.keyTitle)
                        .font(VoltType.pageTitle.font)
                        .foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(SetupText.keyBody)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                    MadeKeyCard(key: key, twoRows: typeSize >= .xxLarge)
                    Button(saved ? SetupText.keySaved : SetupText.keySave) { askingPassword = true }
                        .buttonStyle(MadeKeySecondaryButtonStyle())
                        .disabled(saved)
                    Button(enabled ? SetupText.done : SetupText.doneWait(left), action: done)
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .disabled(!enabled)
                        .accessibilityLabel(enabled ? SetupText.done : SetupText.doneWaitSpoken(left))
                }
                .padding(VoltMetrics.pageSide)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .interactiveDismissDisabled(!enabled)
        }
        .sheet(isPresented: $askingPassword) {
            MadeKeyBackupForm { saved = true }
        }
        .onAppear {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "voltMadeKeySaved") { saved = true }
            #endif
        }
    }
}

/// The key's card: 34-point monospaced bold hex, one row (two at large text), and "Please write this down!".
struct MadeKeyCard: View {
    let key: String
    let twoRows: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(twoRows ? MadeKeyPrompt.twoRows(key) : MadeKeyPrompt.oneRow(key))
                .font(VoltTypeSpec(.bold, 34, .largeTitle).font)
                .monospaced()
                .foregroundStyle(VoltPalette.text)
                .lineLimit(twoRows ? 2 : 1)
                .minimumScaleFactor(0.4)
                .textSelection(.enabled)
                .accessibilityLabel(SetupText.keySpoken(MadeKeyPrompt.spoken(key)))
            Text(SetupText.keyWrite)
                .font(VoltType.body.weight(.bold).font)
                .foregroundStyle(VoltPalette.lab)
        }
        .padding(VoltMetrics.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
        .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1))
    }
}

struct MadeKeySecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.ok)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

/// Save backup file: a backup of the scooters (Android's dataBackup(SCOOTERS)), with Android's password rules, saved
/// through the Files sheet. Only a completed save counts (KeyBackups' record is put back if the rider cancels).
struct MadeKeyBackupForm: View {
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var repeated = ""
    @State private var error: String?
    @State private var file: VoltBackupFile?
    @State private var before: [String: Any] = [:]

    var body: some View {
        NavigationStack {
            Form {
                SecureField(SetupText.newPassword, text: $password)
                SecureField(SetupText.repeatPassword, text: $repeated)
                Text(SetupText.passwordUnrecoverable).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                if let error { Text(error).foregroundStyle(VoltPalette.accentText) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(SetupText.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(SetupText.keySave, action: write) }
            }
            .fileExporter(isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } }), document: file,
                          contentType: .data, defaultFilename: "volt-scooters.voltbackup") { result in
                if let url = file?.url { try? FileManager.default.removeItem(at: url) }
                if case .success = result { saved(); dismiss() } else { restoreRecords() }
            }
        }
    }

    private func write() {
        if password.count < 8 { error = SetupText.passwordShort; return }
        if password != repeated { error = SetupText.passwordsDiffer; return }
        guard let storage = AppBackupHost.storage else { error = L.saveFailed; return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("volt-scooters.voltbackup")
        before = storage.defaults.dictionaryRepresentation().filter { $0.key.contains("key_backup") }
        do {
            try AppBackup.write(storage, to: url, password: password, categories: ["scooters"])
            file = VoltBackupFile(url: url)
            error = nil
        } catch { self.error = L.saveFailed }
    }

    /// The rider didn't save the file: the keys aren't backed up after all.
    private func restoreRecords() {
        guard let storage = AppBackupHost.storage else { return }
        for (k, _) in storage.defaults.dictionaryRepresentation() where k.contains("key_backup") && before[k] == nil {
            storage.defaults.removeObject(forKey: k)
        }
        for (k, v) in before { storage.defaults.set(v, forKey: k) }
    }
}

struct VoltBackupFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let url: URL
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { try FileWrapper(url: url) }
}
