// "Import an owner setup file" (OnboardingScreen.importFile, Android's BACKUP path): pick navee-owner-setup.json (or a
// private backup's text) in Files; once it holds an owner key, the success card names it, the name can be changed, and
// Save and continue goes on to Find your scooter with that key, as a typed key does. The file's text stays in memory
// only (SetupSession.identityText), never logged or written; nothing is saved until a scooter is picked. Android's
// "Delete Downloads copy" has no iPhone counterpart: Files keeps the picked file where it was.

import SwiftUI
import UniformTypeIdentifiers
import VoltKit

/// The picked file's text, and what setup reads from it (pendingSummary: the name and role, never the key).
struct SetupOwnerFile: Equatable {
    let text: String
    let name: String
    let role: Int

    /// Why a picked file wasn't taken, in Android's words (MainActivity's IMPORT_OWNER result): over 1 MiB
    /// (readLimited: main_import_too_big), unreadable (main_import_setup_unreadable), or no owner key in it.
    enum Refusal: Error, Equatable {
        case tooBig, unreadable, notOwnerFile
        var words: String {
            switch self {
            case .tooBig: return SetupText.importTooBig
            case .unreadable: return SetupText.importUnreadable
            case .notOwnerFile: return SetupText.importNotOwnerFile
            }
        }
    }

    /// A picked file's bytes (nil: it couldn't be read) as Android's readLimited and stageOwnerImport take them.
    static func load(_ data: Data?) -> Result<SetupOwnerFile, Refusal> {
        guard let data else { return .failure(.unreadable) }
        // readLimited: more than 1 MiB is refused before anything is parsed.
        guard data.count <= OwnerIdentityParser.maxInput else { return .failure(.tooBig) }
        guard let file = read(data) else { return .failure(.notOwnerFile) }
        return .success(file)
    }

    /// The file read as Android reads a picked owner file: at most OwnerIdentityParser.maxInput, an owner key in it.
    static func read(_ data: Data) -> SetupOwnerFile? {
        guard data.count <= OwnerIdentityParser.maxInput else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let parsed = try? OwnerIdentityParser.parse(text) else { return nil }
        var name = ""
        if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], let n = object["name"] as? String {
            name = n.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return SetupOwnerFile(text: text, name: name, role: parsed.role)
    }
}

struct SetupOwnerFileView: View {
    @EnvironmentObject private var router: Router
    @ObservedObject private var session = SetupSession.shared
    @State private var picking = false

    var body: some View {
        let file = session.ownerFile
        SetupPage(page: .ownerFile, title: SetupText.importTitle) {
            if let file { found(file) } else { choose }
        } bottom: {
            if let file {
                Button(SetupText.saveContinue) {
                    session.useTyped()
                    session.identityText = file.text
                    session.scooterID = nil
                    router.path.append(.setup(.connect))
                }
                .buttonStyle(SetupPrimaryButtonStyle())
                .disabled(SetupFlow.identity(file.text).key == nil)
                SetupLink(title: SetupText.importChooseDifferent) { picking = true }
            } else {
                Button(SetupText.importChoose) { picking = true }
                    .buttonStyle(SetupPrimaryButtonStyle())
                    .accessibilityIdentifier("setup-owner-file-choose")
                SetupLink(title: SetupText.enterIdentityInstead) {
                    session.path = .identity
                    if !router.path.isEmpty { router.path.removeLast() }
                    router.path.append(.setup(.identity))
                }
                SetupLink(title: SetupText.importRestoreInstead) { AppSession.current?.askBackup(restore: true) }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json, .plainText, .data]) { result in
            picked(result)
        }
    }

    @ViewBuilder private var choose: some View {
        SetupParagraph(text: SetupText.importPick)
        SetupFileCard(heading: SetupText.importNoFile).padding(.top, 18)
        if let refusal = session.ownerFileRefusal { SetupFine(text: refusal.words, color: VoltPalette.accentText) }
        SetupFine(text: SetupText.importKeepPrivate)
    }

    @ViewBuilder private func found(_ file: SetupOwnerFile) -> some View {
        SetupFoundCard(summary: Self.summary(file)).padding(.top, 18)
        // A re-picked file that failed keeps this one; say so here too.
        if let refusal = session.ownerFileRefusal { SetupFine(text: refusal.words, color: VoltPalette.accentText) }
        SetupNameField(name: $session.name)
        SetupFine(text: SetupText.importKeepPrivate)
    }

    /// onboarding_import_summary: "<name> · owner" (or "shared rider"); the role alone for a file without a name.
    static func summary(_ file: SetupOwnerFile) -> String {
        let role = file.role == 1 ? SetupText.roleShared : SetupText.roleOwner
        return file.name.isEmpty ? role : SetupText.importSummary(file.name, role)
    }

    private func picked(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        switch SetupOwnerFile.load(data) {
        case .success(let file): SetupOwnerFileView.take(file, session: session)
        case .failure(let refusal): session.ownerFileRefusal = refusal
        }
    }

    /// A file that holds a key: it replaces any earlier one, and its name fills the name field (nameInput's 60 limit).
    static func take(_ file: SetupOwnerFile, session: SetupSession) {
        session.ownerFileRefusal = nil
        session.ownerFile = file
        session.name = String(file.name.prefix(60))
    }
}

/// fileCard(): a document glyph on a raised tile, the heading 15.5 sp bold.
struct SetupFileCard: View {
    let heading: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "doc.text")
                .font(.system(size: 18))
                .foregroundStyle(VoltPalette.text)
                .frame(width: 44, height: 50)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VoltPalette.raised))
                .accessibilityHidden(true)
            Text(heading)
                .font(VoltTypeSpec(.bold, 15.5, .body).font)
                .foregroundStyle(VoltPalette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 14).padding(.trailing, 16).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .combine)
    }
}

/// importFile's success card: a green lock disc, "Owner key found" and the file's name and role.
struct SetupFoundCard: View {
    let summary: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        HStack(spacing: 12) {
            VoltLineIcon(key: "lock", size: 18)
                .foregroundStyle(dark ? VoltPalette.background : Color.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(VoltPalette.ok))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(SetupText.importFound)
                    .font(VoltTypeSpec(.bold, 15.5, .body).font)
                    .foregroundStyle(VoltPalette.text)
                Text(summary)
                    .font(VoltTypeSpec(.regular, 12.5, .subheadline).font)
                    .foregroundStyle(VoltPalette.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(SetupColors.found))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(VoltPalette.ok.opacity((dark ? 90 : 110) / 255), lineWidth: 1))
        // The visible words, not Android's "…stored privately on this phone": the iPhone keeps the file's text in
        // memory until a scooter is picked (SetupOwnerFile), so nothing is stored yet.
        .accessibilityElement(children: .combine)
    }
}
