// The one-time What's new sheet (Android's WhatsNewSheet with WhatsNewNotes; census home-whats-new). The iPhone's
// sheet carries the installed version's notes, from its own release notes file (ios/RELEASE-NOTES.md, bundled), and a
// restore's background-recording notice. Android's Clean offer doesn't apply (the iPhone has Clean only), nor its update
// notice, which is for an update from a Volt without the background switch (no iPhone install is).
// - The notes show once after an update to a version whose notes are in that file, never on a first install and never
//   twice for one version (VoltKit's PhoneWhatsNew). The file holds no version's notes yet, so they never show.
// - The notice: a restore of a backup made before the background switch, with Record rides automatically on, marks it
//   due (BackupPlanner, HomeStyle.RESTORED_NOTICE_KEY). The sheet then shows it first, with Start recording in the
//   background and a link to Ride › Recording settings, above the update's notes when those are due too, or alone. With
//   Record rides automatically off by then, it is cleared unseen (HomeStyle.whatsNewSettled).
// It waits for a clear Home (no setup, no riding mode, no page or sheet over it, Volt in front). Every way the person
// closes it answers it (its Close, a swipe down, the link), and so does the switch; a launch that ends with it open
// records nothing, so it shows again, as Android's.

import SwiftUI
import VoltKit

@MainActor
final class WhatsNewHost: ObservableObject {
    static let shared = WhatsNewHost()

    /// What the sheet holds: the restore's notice first, then this version's notes, either or both.
    struct Sheet: Equatable {
        let notice: Bool
        let notes: WhatsNewNotes.Notes?
        /// The version the sheet's title names: the notes', or the installed one for the notice alone.
        let version: String
    }

    /// The sheet on screen, while it is shown.
    @Published var shown: Sheet?
    var settings: UserDefaults = .standard
    var installed: String = AppVersionName.name
    /// The bundled release notes file's text.
    var releaseNotes: () -> String? = { WhatsNewHost.bundledNotes() }

    /// A clear Home, or not: the first install's record is written either way; the sheet waits for a clear Home.
    func check(clearHome: Bool) {
        guard shown == nil else { return }
        let autoRecord = settings.object(forKey: PrefsRegistry.App.autoRecordRides.name) as? Bool
            ?? PrefsRegistry.App.autoRecordRides.defaultValue ?? false
        let notice = PhoneWhatsNew.notice(restored: settings.bool(forKey: PhoneWhatsNew.restoredNoticeKey), autoRecordOn: autoRecord)
        if notice == .settle { settings.removeObject(forKey: PhoneWhatsNew.restoredNoticeKey) }
        var due: WhatsNewNotes.Notes?
        let notes = PhoneWhatsNew.notes(releaseNotes: releaseNotes(), installed: installed)
        switch PhoneWhatsNew.step(seen: settings.string(forKey: PhoneWhatsNew.seenKey), installed: installed, notes: notes) {
        case .none: break
        case .record(let version): settings.set(version, forKey: PhoneWhatsNew.seenKey)
        case .show(let notes): due = notes
        }
        guard clearHome, due != nil || notice == .show else { return }
        shown = Sheet(notice: notice == .show, notes: due, version: due?.version ?? installed)
    }

    /// The person closed it (WhatsNewSheet.answered): this version's notes never show again, and the restore's notice is
    /// told. A sheet shows only once its version is recorded or due, so the installed version is the one to record.
    func answered() {
        record()
        shown = nil
    }

    /// The person acted in it (the background switch): answered, though it stays open (HomeStyle.whatsNewAnswered).
    func record() {
        settings.set(installed, forKey: PhoneWhatsNew.seenKey)
        settings.removeObject(forKey: PhoneWhatsNew.restoredNoticeKey)
    }

    /// The file bundled from ios/RELEASE-NOTES.md (at most 64 KB, as Android reads its asset).
    nonisolated static func bundledNotes(_ bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: "RELEASE-NOTES", withExtension: "md"),
              let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data.prefix(64 * 1024), as: UTF8.self)
    }
}

final class WhatsNewArea: VoltArea {
    override class func register(_ r: AreaRegistry) {
        r.root { content in WhatsNewRoot(content: content) }
        #if DEBUG
        r.scene(["whats-new", "whats-new-restored", "whats-new-restored-only"], savedScooters: true) { screen, _, _ in
            // Renders only: the sheet with made-up notes (the bundled file has none), a restore's notice above them, or
            // the notice alone.
            let notes = screen == "whats-new-restored-only" ? nil : WhatsNewRenderNotes.notes
            let sheet = WhatsNewHost.Sheet(notice: screen != "whats-new", notes: notes, version: notes?.version ?? AppVersionName.name)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { WhatsNewHost.shared.shown = sheet }
        }
        #endif
    }
}

/// The sheet over Home, decided again whenever what's over Home changes.
private struct WhatsNewRoot: View {
    let content: AnyView
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @ObservedObject private var host = WhatsNewHost.shared
    @ObservedObject private var riding = RidingHost.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .sheet(item: Binding(get: { host.shown.map(ShownSheet.init) }, set: { if $0 == nil { host.shown = nil } }),
                   onDismiss: { host.answered() }) { shown in
                WhatsNewSheet(sheet: shown.sheet, openRecording: {
                    host.answered()
                    router.path = HubPages.path(HubPages.rideRecording).dropFirst().filter { AreaRegistry.shared.hasPage($0) }.map { Route($0) }
                })
            }
            .onAppear { check() }
            .onChange(of: router.path) { _, _ in check() }
            .onChange(of: router.sheets) { _, _ in check() }
            .onChange(of: scenePhase) { _, _ in check() }
            .onChange(of: riding.model == nil) { _, _ in check() }
    }

    private func check() {
        #if DEBUG
        if RenderSetup.current != nil { return }
        #endif
        // Android's whatsNewShows: on Home, resumed, neither setup (no saved scooter: Welcome) nor riding mode open.
        let clear = router.path.isEmpty && router.sheets.isEmpty && scenePhase == .active && riding.model == nil
            && model.activeScooter != nil
        host.check(clearHome: clear)
    }

    private struct ShownSheet: Identifiable {
        let sheet: WhatsNewHost.Sheet
        var id: String { sheet.version }
    }
}

/// The sheet as Android draws it without the offer: "What's new in Volt <version>" as the title, then the restore's
/// notice (WhatsNewSheet.addBackgroundNotice: its words, Start recording in the background, and Recording settings),
/// then the notes (addNotes; under a rule after the notice): the line saying they are in English when Volt isn't, then
/// each note (bullets in the accent, nested ones muted and indented, bold leads bold, code monospaced), with Close. No
/// release page button: the iPhone app has no release page yet, so a cut list says nothing about one either.
struct WhatsNewSheet: View {
    let sheet: WhatsNewHost.Sheet
    /// Recording settings: closes the sheet (an answer) and opens Ride › Recording settings.
    let openRecording: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(TextCatalog.string("home_whats_new_changes", sheet.version))
                        // sheetContent's heading: 20 sp bold.
                        .font(VoltTypeSpec(.bold, 20, .title3).font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if sheet.notice { WhatsNewBackgroundNotice(openRecording: openRecording).padding(.top, 12) }
                    if let notes = sheet.notes {
                        if sheet.notice {
                            // ruleSpace: 18 above, 14 below.
                            Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.top, 18).padding(.bottom, 14)
                        }
                        if TextCatalog.language != "en" {
                            Text(TextCatalog.string("compat_update_notes_in_english"))
                                .font(VoltType.caption.font)
                                .foregroundStyle(VoltPalette.muted)
                                .padding(.top, 4)
                        }
                        ForEach(Array(notes.items.enumerated()), id: \.offset) { _, item in
                            WhatsNewItemRow(item: item).padding(.top, item.bullet ? 8 : 12)
                        }
                    }
                }
                // sheetContent's 18 dp sides.
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 16)
                .accessibilityIdentifier("home-whats-new")
            }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text(TextCatalog.string("common_close")).lineLimit(1).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(VoltPalette.accent)
                .font(VoltType.button.font)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
            }
            .background(VoltPalette.background.ignoresSafeArea())
        }
        .presentationDetents([.medium, .large])
    }
}

/// The restore's notice (WhatsNewSheet.addBackgroundNotice): its 14 pt words (the iPhone's: a background ride gets its
/// route once Volt is opened), Start recording in the background (its
/// switch acts at once and answers the sheet, which stays open), and Recording settings, which closes it and opens the page.
private struct WhatsNewBackgroundNotice: View {
    let openRecording: () -> Void
    @AppStorage(PrefsRegistry.App.autoRecordBackground.name) private var background = PrefsRegistry.App.autoRecordBackground.defaultValue ?? false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(TextCatalog.string("ios_whats_new_background"))
                .font(WhatsNewItemRow.spec.font)
                .foregroundStyle(VoltPalette.text)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            SettingsGroup {
                SettingsToggleRow(title: L.recordInBackground, icon: "walk",
                                  isOn: Binding(get: { background }, set: { background = $0; WhatsNewHost.shared.record() }))
                    .accessibilityIdentifier("home-whats-new-background-switch")
            }
            .padding(.top, 10)
            Button(action: openRecording) { Text(HubPages.title(HubPages.rideRecording) ?? "") }
                .buttonStyle(VoltSecondaryButtonStyle())
                .accessibilityIdentifier("home-whats-new-recording-settings")
                .padding(.top, 8)
        }
        .accessibilityIdentifier("home-whats-new-background")
    }
}

/// One note: a bullet hanging under its first line (WhatsNewSheet.styled's BulletSpan), or a paragraph.
private struct WhatsNewItemRow: View {
    let item: WhatsNewNotes.Item
    @ScaledMetric(relativeTo: .body) private var gap: CGFloat = 10
    /// addNotes' 14 sp lines.
    static let spec = VoltTypeSpec(.regular, 14, .body)
    /// Code in a monospaced face at the line's own size: Volt's text scale, and Dynamic Type relative to the same style.
    static func codeFont(bold: Bool) -> Font {
        .custom(bold ? "Menlo-Bold" : "Menlo-Regular", size: spec.size * VoltTextScale.factor(for: spec.style), relativeTo: spec.style)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            if item.bullet {
                Text("•").foregroundStyle(item.nested ? VoltPalette.muted : VoltPalette.accent).accessibilityHidden(true)
            }
            styled.fixedSize(horizontal: false, vertical: true)
        }
        // addNotes: 14 sp lines.
        .font(WhatsNewItemRow.spec.font)
        .foregroundStyle(VoltPalette.text)
        .padding(.leading, item.nested ? 16 : 0)
        // The notes are English whatever the app's language.
        .environment(\.locale, Locale(identifier: "en"))
    }

    private var styled: Text {
        item.spans.reduce(Text("")) { line, span in
            var piece = Text(span.text)
            if span.bold { piece = piece.bold() }
            if span.code { piece = piece.font(WhatsNewItemRow.codeFont(bold: span.bold)) }
            return line + piece
        }
    }
}

#if DEBUG
/// Renders only: notes in the bundled file's format, about nothing real.
enum WhatsNewRenderNotes {
    static let text = """
    ## \(AppVersionName.number) — 2026-12-04

    - **Search.** Find any setting, control, reading or ride from Home's magnifier.
    - **Limited controls.** Models Volt only partly maps show a short banner, with `Identify` where it helps.
      - Unmapped controls stay hidden.
    - Sub-pages close back to their subject after a minute away.
    """
    static var notes: WhatsNewNotes.Notes? { PhoneWhatsNew.notes(releaseNotes: text, installed: AppVersionName.name) }
}
#endif
