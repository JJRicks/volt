// The one-time What's new sheet (Android's WhatsNewSheet with WhatsNewNotes; census home-whats-new). The iPhone's
// sheet carries only the installed version's notes, from its own release notes file (ios/RELEASE-NOTES.md, bundled):
// Android's other two sections don't apply here: the Clean offer (the iPhone has Clean only), and the background-recording
// notice, which is for an update from a Volt without that switch (a restore's notice is a follow-up). It shows once after an update to a version whose notes are in that file, on a clear Home
// (no setup, no riding mode, no page or sheet over it, Volt in front), never on a first install and never twice for one
// version (VoltKit's PhoneWhatsNew). Every way the person closes it answers it (its Close, a swipe down); a launch that
// ends with it open records nothing, so it shows again, as Android's. The file holds no version's notes yet, so the sheet
// never shows: this ships the mechanism.

import SwiftUI
import VoltKit

@MainActor
final class WhatsNewHost: ObservableObject {
    static let shared = WhatsNewHost()

    /// The notes on screen, while the sheet is shown.
    @Published var shown: WhatsNewNotes.Notes?
    var settings: UserDefaults = .standard
    var installed: String = AppVersionName.name
    /// The bundled release notes file's text.
    var releaseNotes: () -> String? = { WhatsNewHost.bundledNotes() }

    /// A clear Home, or not: the first install's record is written either way; the sheet waits for a clear Home.
    func check(clearHome: Bool) {
        guard shown == nil else { return }
        let notes = PhoneWhatsNew.notes(releaseNotes: releaseNotes(), installed: installed)
        switch PhoneWhatsNew.step(seen: settings.string(forKey: PhoneWhatsNew.seenKey), installed: installed, notes: notes) {
        case .none: break
        case .record(let version): settings.set(version, forKey: PhoneWhatsNew.seenKey)
        case .show(let notes): if clearHome { shown = notes }
        }
    }

    /// The person closed it (WhatsNewSheet.answered): this version's sheet never shows again.
    func answered() {
        settings.set(installed, forKey: PhoneWhatsNew.seenKey)
        shown = nil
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
        r.scene(["whats-new"], savedScooters: true) { _, _, _ in
            // Renders only: the sheet with made-up notes (the bundled file has none).
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { WhatsNewHost.shared.shown = WhatsNewRenderNotes.notes }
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
            .sheet(item: Binding(get: { host.shown.map(ShownNotes.init) }, set: { if $0 == nil { host.shown = nil } }),
                   onDismiss: { host.answered() }) { WhatsNewSheet(notes: $0.notes) }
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

    private struct ShownNotes: Identifiable {
        let notes: WhatsNewNotes.Notes
        var id: String { notes.version }
    }
}

/// The notes as Android draws them (WhatsNewSheet.addNotes without the offer): "What's new in Volt <version>" as the
/// title, the line saying the notes are in English when Volt isn't, then each note (bullets in the accent, nested ones
/// muted and indented, bold leads bold, code monospaced), with Close. No release page button: the iPhone app has no
/// release page yet, so a cut list says nothing about one either.
struct WhatsNewSheet: View {
    let notes: WhatsNewNotes.Notes
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(TextCatalog.string("home_whats_new_changes", notes.version))
                        // sheetContent's heading: 20 sp bold.
                        .font(VoltTypeSpec(.bold, 20, .title3).font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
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
    ## \(AppVersionName.name) — 2026-12-04

    - **Search.** Find any setting, control, reading or ride from Home's magnifier.
    - **Limited controls.** Models Volt only partly maps show a short banner, with `Identify` where it helps.
      - Unmapped controls stay hidden.
    - Sub-pages close back to their subject after a minute away.
    """
    static var notes: WhatsNewNotes.Notes? { PhoneWhatsNew.notes(releaseNotes: text, installed: AppVersionName.name) }
}
#endif
