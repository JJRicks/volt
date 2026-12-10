// "Write down your owner key" (Android's KeyPrompt, MadeKeyPrompt): once, only after the scooter accepted a key Volt
// made here. The key in big hex with spaces between bytes, "Please write this down!", Save backup file (Back up with
// Scooters, the backup screens' flow), and Done after about ten seconds (at once once a saved backup holds the key).
// The popup stays until Done: it can't be swiped away, and Save backup file only steps it aside while the backup's
// dialogs and page are up (a cancelled backup brings it back; a saved one brings it back with Done at once). The
// "shown" record (onboarding made_key_shown) is written on Done only, so a crash before it shows the popup again on
// the next launch. Screenshots and screen recording stay allowed (the owner's call): nothing here hides the key from
// them. The key is never logged.

import Combine
import SwiftUI
import VoltKit

struct MadeKeyItem: Identifiable, Equatable {
    let id: UUID
    let key: String
}

/// Watches the active scooter: when its made key is due (SetupFlow.madeKeyDue), shows the popup over any page.
struct MadeKeyPromptHost: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @State private var item: MadeKeyItem?
    /// Stepped aside for Save backup file: shown again once no backup dialog or page is up.
    @State private var aside: MadeKeyItem?

    func body(content: Content) -> some View {
        content
            .onChange(of: model.saved, initial: true) { _, _ in check() }
            .onReceive(Self.backupClosed) { _ in comeBack() }
            // A made key accepted by a scooter whose saved fields didn't change (no model.saved change): check now.
            .onReceive(NotificationCenter.default.publisher(for: Self.acceptedNotice).receive(on: DispatchQueue.main)) { _ in check() }
            .sheet(item: $item) { shown in
                MadeKeyPopup(key: shown.key, saved: model.backupHoldsKeys(shown.id), save: {
                    // Back up & restore's page covers the app: the popup steps aside unrecorded, and shows again when
                    // the app comes back, with "Backup saved" and Done at once if the backup was saved.
                    aside = shown
                    item = nil
                    DispatchQueue.main.async { AppSession.current?.askBackup(restore: false, preselect: "scooters") }
                }, done: {
                    Self.recordShown(shown.id, settings: model.settings)
                    item = nil
                })
            }
    }

    /// Every change to the backup's dialog or page (nothing, outside the app's session).
    static var backupClosed: AnyPublisher<Void, Never> {
        guard let session = AppSession.current else { return Empty().eraseToAnyPublisher() }
        return session.$prompt.combineLatest(session.$flow).map { _ in () }
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main).eraseToAnyPublisher()
    }

    /// A backup dialog cancelled or refused (no page opened): the popup comes back. A page that opened rebuilds the
    /// app when it closes, and check() shows the popup again there (Done at once if the backup saved).
    private func comeBack() {
        guard aside != nil, AppSession.current?.prompt == nil, AppSession.current?.flow == nil else { return }
        aside = nil
        check()
    }

    private func check() {
        guard item == nil, aside == nil, let s = model.activeScooter, let key = model.keys.keyText(for: s.id) else { return }
        if Self.due(s, key: key, settings: model.settings) { item = MadeKeyItem(id: s.id, key: key) }
    }

    static func due(_ s: SavedScooter, key: String, settings: UserDefaults) -> Bool {
        // A made key given to a restored profile: not before the scooter accepted it (its kept serial says nothing).
        if (settings.stringArray(forKey: awaitingKey) ?? []).contains(s.id.uuidString) { return false }
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        let record = NewOwnerKey.PrefRecords(prefs).get(NewOwnerKey.key(s.id.uuidString))
        return SetupFlow.madeKeyDue(record: record, profileId: s.id.uuidString, key: key, savedAddress: s.hardwareAddress,
                                    serial: s.serial, shownFor: prefs.get(PrefsRegistry.Onboarding.madeKeyShown))
    }

    /// The made keys given to restored profiles that no owner check accepted yet (madeForKeyless).
    static let awaitingKey = "setup_made_key_awaiting"

    /// A new made key under an existing profile: its shown marker from an earlier key goes, and its popup waits for the
    /// scooter to accept it (accepted).
    static func newKey(_ id: UUID, settings: UserDefaults) {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        if prefs.get(PrefsRegistry.Onboarding.madeKeyShown) == id.uuidString { prefs.set(PrefsRegistry.Onboarding.madeKeyShown, nil) }
        var ids = settings.stringArray(forKey: awaitingKey) ?? []
        if !ids.contains(id.uuidString) { ids.append(id.uuidString); settings.set(ids, forKey: awaitingKey) }
    }

    /// The owner check passed: a made key waiting for it may have its popup.
    static func accepted(_ id: UUID, settings: UserDefaults) {
        guard var ids = settings.stringArray(forKey: awaitingKey), let i = ids.firstIndex(of: id.uuidString) else { return }
        ids.remove(at: i)
        settings.set(ids, forKey: awaitingKey)
        NotificationCenter.default.post(name: acceptedNotice, object: nil)
    }

    static let acceptedNotice = Notification.Name("VoltMadeKeyAccepted")

    /// A key that isn't Volt's made key replaced the profile's (a pending key passed): its made-key record and shown
    /// marker go, so no write-down popup ever shows for an imported or typed key.
    static func retired(_ id: UUID, settings: UserDefaults) {
        let prefs = Prefs(UserDefaultsPrefStorage(settings))
        _ = try? NewOwnerKey.PrefRecords(prefs).write(NewOwnerKey.key(id.uuidString), nil)
        if prefs.get(PrefsRegistry.Onboarding.madeKeyShown) == id.uuidString { prefs.set(PrefsRegistry.Onboarding.madeKeyShown, nil) }
        accepted(id, settings: settings)
    }

    static func recordShown(_ id: UUID, settings: UserDefaults) {
        Prefs(UserDefaultsPrefStorage(settings)).set(PrefsRegistry.Onboarding.madeKeyShown, id.uuidString)
        _ = settings.synchronize()
    }
}

struct MadeKeyPopup: View {
    let key: String
    /// A saved backup holds this key (KeyBackups: Android's onboardingKeySaved once savedAt > 0).
    let saved: Bool
    /// Save backup file: Back up with Scooters (MainActivity.dataBackup(SCOOTERS), the backup screens' flow).
    let save: () -> Void
    let done: () -> Void
    @State private var shownAt = Date()
    @State private var renderSaved = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        TimelineView(.periodic(from: shownAt, by: 1)) { context in
            let elapsed = Int64(context.date.timeIntervalSince(shownAt) * 1000)
            let left = MadeKeyPrompt.secondsLeft(elapsedMs: elapsed)
            let isSaved = saved || renderSaved
            let enabled = MadeKeyPrompt.doneEnabled(elapsedMs: elapsed, backupSaved: isSaved)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(SetupText.keyTitle)
                        // KeyPrompt's heading: 21 sp bold.
                        .font(VoltTypeSpec(.bold, CGFloat(SetupLayout.keyTitleSize), .title2).font)
                        .foregroundStyle(VoltPalette.text)
                        .accessibilityAddTraits(.isHeader)
                    Text(SetupText.keyBody)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.muted)
                    MadeKeyCard(key: key, twoRows: typeSize >= .xxLarge)
                    Button(isSaved ? SetupText.keySaved : SetupText.keySave, action: save)
                        .buttonStyle(MadeKeySecondaryButtonStyle())
                        .disabled(isSaved)
                    Button(enabled ? SetupText.done : SetupText.doneWait(left), action: done)
                        .buttonStyle(VoltPrimaryButtonStyle())
                        .disabled(!enabled)
                        .accessibilityLabel(enabled ? SetupText.done : SetupText.doneWaitSpoken(left))
                }
                .padding(VoltMetrics.pageSide)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .interactiveDismissDisabled(true)
        }
        .onAppear {
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "voltMadeKeySaved") { renderSaved = true }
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
            .voltPress(configuration.isPressed, tint: VoltPress.secondaryTint)
    }
}
