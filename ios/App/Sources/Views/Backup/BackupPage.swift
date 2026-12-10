// Back up & restore's page (BackupActivity): one scrolling column with the heading, the step's content, the status line
// (announced when it changes), the progress (a bar with the step and its count while a restore's file is opened,
// compared or restored: RestoreBarView), the step's button and Close Volt, as Android lays it out. The page covers
// the app while it is open; closing it builds the app's model again (BackupFlow, AppSession).
import SwiftUI
import UniformTypeIdentifiers
import VoltKit

extension VoltType {
    /// BackupActivity.heading: 28 sp bold.
    static let backupHeading = VoltTypeSpec(.bold, 28, .largeTitle)
    /// BackupActivity.paragraph: 15 sp.
    static let backupParagraph = VoltTypeSpec(.regular, 15, .body)
    /// The category rows' detail (13 sp).
    static let backupDetail = VoltTypeSpec(.regular, 13, .subheadline)
    /// A password field (16 sp).
    static let backupField = VoltTypeSpec(.regular, 16, .body)
}

struct BackupPage: View {
    /// The bottom button and its confirmation's title. Android's say "Close Volt" because its process ends so the next
    /// start reads the new data; on the iPhone Volt stays open: the page closes and the app's model is built again
    /// (BackupFlow.close, AppSession.restart), so the button says what it does, Close, and the title names the page.
    static var closeButton: String { L.close }
    static var closeConfirmTitle: String { L.backupCloseTitle }
    @ObservedObject var flow: BackupFlow
    @State private var password = ""
    @State private var repeated = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(flow.title)
                    .font(VoltType.backupHeading.font)
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("backup-title")
                content
                footer
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        // Renders only (-voltScroll bottom): the step's buttons in sight at the largest text.
        .defaultScrollAnchor(UserDefaults.standard.string(forKey: "voltScroll") == "bottom" ? .bottom : nil)
        // Scrolled text stops below the status bar instead of running under the clock.
        .clipped()
        .background(VoltPalette.background.ignoresSafeArea())
        .fileImporter(isPresented: $flow.picking, allowedContentTypes: [.item], allowsMultipleSelection: false) { result in
            flow.picked(try? result.get().first)
        }
        // The sheet moves a copy of the prepared backup (BackupFlow.moving), so the prepared one stays for another try.
        .fileMover(isPresented: $flow.saving, file: flow.moving) { result in
            flow.saveFinished(to: try? result.get())
        }
        .alert(Self.closeConfirmTitle, isPresented: $flow.confirmingClose) {
            Button(L.backupStayHere, role: .cancel) {}
            Button(L.close) { flow.close() }
        } message: { Text(L.backupCloseNothingChanged) }
        .onChange(of: flow.status) { _, text in
            if !text.isEmpty { UIAccessibility.post(notification: .announcement, argument: text) }
        }
        // Each new step's words, queued behind what VoiceOver is saying (at most every 1.5 s: RestoreBar); never the counts.
        .onChange(of: flow.bar?.wordsSerial) { _, _ in
            guard let words = flow.bar?.words.flatMap(RestoreBar.words) else { return }
            UIAccessibility.post(notification: .announcement,
                                 argument: NSAttributedString(string: words, attributes: [.accessibilitySpeechQueueAnnouncement: true]))
        }
        .interactiveDismissDisabled(true)
    }

    // MARK: the step's content

    @ViewBuilder private var content: some View {
        switch flow.page {
        case .counting, .ended: EmptyView()
        case .backUp: backUpForm
        case .restore: restoreForm
        case .categories: restoreCategories
        case .scooters: scooters
        case .review: review
        }
    }

    private func paragraph(_ text: String, color: Color = VoltPalette.muted, id: String? = nil) -> some View {
        Text(text)
            .font(VoltType.backupParagraph.font)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id ?? "")
    }

    private var backUpForm: some View {
        VStack(alignment: .leading, spacing: 0) {
            paragraph(flow.scope, id: "backup-scope")
            categoryList
            Text(flow.estimate)
                .font(VoltType.backupDetail.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.top, 10)
            // BackupActivity's note, under the estimate, when the backup keeps saved scooter data Volt can't read: only
            // while Scooters is ticked, since that text travels with Scooters (#1004 r2 F03; Android shows it either way).
            if flow.showsUnreadableNote { paragraph(TextCatalog.string("backup_scooters_unreadable_note"), id: "backup-unreadable-note") }
            paragraph(L.backupNotIncludedPreferences)
            // Locked while a prepared backup waits for Save backup: it keeps the password it was made with.
            passwordField(L.backupNewPassword, text: $password, error: flow.passwordError, id: "backup-password", locked: flow.passwordsLocked)
            passwordField(L.backupRepeatPassword, text: $repeated, error: flow.repeatError, id: "backup-repeat", locked: flow.passwordsLocked)
            paragraph(L.backupPasswordUnrecoverable)
        }
    }

    private var restoreForm: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !flow.askingPassword {
                paragraph(L.backupRestoreIntro)
                paragraph(L.backupNotIncluded)
            } else {
                paragraph(L.backupRestoreIntro)
                paragraph(L.backupNotIncluded)
                passwordField(L.backupPasswordHint, text: $password, error: flow.passwordError, id: "restore-password")
            }
        }
    }

    private var restoreCategories: some View {
        VStack(alignment: .leading, spacing: 0) {
            paragraph(flow.fileLine, id: "restore-file")
            if let note = flow.fileNote { paragraph(note, id: flow.ownerOnly ? "restore-owner-only" : "restore-partial") }
            categoryList
            if let on = flow.replaceAll {
                Toggle(isOn: Binding(get: { on }, set: { flow.setReplaceAll($0) })) {
                    Text(L.backupReplaceAll)
                        .font(VoltType.backupParagraph.font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .tint(VoltPalette.accent)
                .frame(minHeight: 48)
                .padding(.top, 12)
                .disabled(flow.busy)
                .accessibilityIdentifier("restore-replace-all")
            }
        }
    }

    private var scooters: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(flow.destinations) { d in
                paragraph(d.prompt, color: VoltPalette.text)
                if d.ownerChoice { paragraph(L.backupOwnerChoice, id: "restore-owner-choice") }
                Menu {
                    Picker("", selection: Binding(get: { d.selection }, set: { flow.choose(d.source, $0) })) {
                        ForEach(d.names.indices, id: \.self) { i in Text(d.names[i]).tag(i) }
                    }
                } label: {
                    HStack {
                        Text(d.names[d.selection])
                            .font(VoltType.backupParagraph.font)
                            .foregroundStyle(VoltPalette.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down").foregroundStyle(VoltPalette.muted).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
                }
                .disabled(flow.busy)
                .accessibilityLabel(L.backupDestinationForChoice(d.spokenName, d.names[d.selection]))
                .accessibilityIdentifier("restore-destination")
            }
            if flow.onlySkip { paragraph(L.backupScooterFirst) }
        }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(flow.reviewLines.enumerated()), id: \.offset) { _, line in
                    Text(line.shown)
                        .font(VoltType.backupParagraph.font)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
            .padding(.top, 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("restore-preview")
            ForEach(flow.reviewNotes, id: \.self) { note in paragraph(note, color: VoltPalette.text, id: "restore-cant-connect") }
            if flow.ownerOnly { paragraph(L.backupOwnerOnlyReview, id: "restore-owner-only") }
            paragraph(L.backupReloadsWhenDone)
        }
    }

    // MARK: building blocks

    private var categoryList: some View {
        VStack(alignment: .leading, spacing: 0) {
            if flow.selectAllShown {
                checkRow(id: "backup-select-all", label: L.backupSelectAll, detail: "", enabled: !flow.selectAllFrozen && !flow.busy,
                         checked: flow.selectAll, warn: false) { flow.setSelectAll($0) }
                if !flow.categories.isEmpty { divider }
            }
            ForEach(Array(flow.categories.enumerated()), id: \.element.id) { i, c in
                if i > 0 { divider }
                checkRow(id: "backup-category-" + c.id, label: c.label, detail: c.detail, enabled: c.enabled && !flow.busy && !flow.selectAllFrozen,
                         checked: c.checked, warn: c.warn) { flow.setChecked(c.id, $0) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
        .padding(.top, 14)
    }
    private var divider: some View { Rectangle().fill(VoltPalette.raised).frame(height: 1).accessibilityHidden(true) }

    /// One 48 pt checkbox row; its detail is spoken with its name (BackupActivity.checkRow).
    private func checkRow(id: String, label: String, detail: String, enabled: Bool, checked: Bool, warn: Bool,
                          toggle: @escaping (Bool) -> Void) -> some View {
        let box = Image(systemName: checked ? "checkmark.square.fill" : "square")
            .font(.title3)
            .foregroundStyle(enabled ? (checked ? VoltPalette.accent : VoltPalette.muted) : VoltPalette.muted.opacity(0.5))
            .accessibilityHidden(true)
        let name = Text(label)
            .font(VoltType.backupParagraph.font)
            .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        let value = Text(detail)
            .font(VoltType.backupDetail.font)
            .foregroundStyle(warn ? VoltPalette.accentText : VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
        return Button { toggle(!checked) } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    // The largest sizes: the name across the whole row, then the box with the detail beside it, so
                    // no word ("Dashboards", "preferences") breaks inside itself.
                    VStack(alignment: .leading, spacing: 4) {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            box
                            if !detail.isEmpty { value.multilineTextAlignment(.leading) }
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.vertical, 8)
                } else {
                    HStack(alignment: .center, spacing: 10) {
                        box
                        name
                        Spacer(minLength: 8)
                        if !detail.isEmpty { value.multilineTextAlignment(.trailing) }
                    }
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!enabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail.isEmpty ? label : L.backupCategorySpoken(label, detail.replacingOccurrences(of: " · ", with: ", ")))
        .accessibilityValue(checked ? L.selected : "")
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(id)
    }

    private func passwordField(_ hint: String, text: Binding<String>, error: String?, id: String, locked: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SecureField(hint, text: text)
                .font(VoltType.backupField.font)
                .foregroundStyle(VoltPalette.text)
                .textContentType(.password)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: text.wrappedValue) { _, v in if v.utf16.count > 128 { text.wrappedValue = BackupFlow.cutPassword(v) } }
                .padding(.horizontal, 4)
                .frame(minHeight: 56)
                .overlay(alignment: .bottom) { Rectangle().fill(error == nil ? VoltPalette.outline : VoltPalette.accent).frame(height: 1) }
                .disabled(locked)
                .accessibilityIdentifier(id)
            if let error {
                Text(error)
                    .font(VoltType.backupDetail.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(id + "-error")
            }
        }
        .padding(.top, 8)
    }

    // MARK: the footer: status, progress, the step's button, Close Volt

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !flow.status.isEmpty {
                Text(flow.status)
                    .font(VoltType.backupParagraph.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityIdentifier("backup-status")
            }
            if flow.busy {
                // Opening the file, the review and the restore show how far they have got (2.0.9); other waits spin.
                if let bar = flow.bar { RestoreBarView(bar: bar, status: flow.status, size: flow.sizeText) }
                else { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 4) }
            }
            if !flow.terminal, let action { action }
            if !flow.terminal, flow.page == .restore, flow.askingPassword {
                Button(L.backupChooseAnother) { password = ""; flow.choose() }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .disabled(flow.busy)
                    .accessibilityIdentifier("restore-choose-again")
            }
            if flow.page != .counting || flow.terminal {
                // Android's Close Volt is a full button like the step's (BackupActivity.footer); here it says Close.
                Button(Self.closeButton) { flow.requestClose() }
                    .buttonStyle(VoltPrimaryButtonStyle())
                    .disabled(flow.running)
                    .accessibilityIdentifier("backup-close")
            }
        }
        .padding(.top, 12)
    }

    private var action: AnyView? {
        switch flow.page {
        case .backUp:
            if flow.exported != nil {
                return AnyView(primary(L.backupSave, id: "backup-save") { flow.launchSave() })
            }
            return AnyView(primary(L.backupCreate, id: "backup-create") {
                let p = password, r = repeated
                flow.createBackup(password: p, repeated: r)
                if flow.passwordError == nil && flow.repeatError == nil && flow.busy { password = ""; repeated = "" }
            })
        case .restore:
            if flow.askingPassword {
                return AnyView(primary(L.backupOpen, id: "restore-open") {
                    let p = password
                    password = ""
                    flow.open(password: p)
                })
            }
            return AnyView(primary(L.backupChooseFile, id: "restore-choose") { flow.choose() })
        case .categories: return AnyView(primary(L.backupNext, id: "restore-next") { flow.next() })
        case .scooters: return AnyView(primary(L.backupReviewButton, id: "restore-review", enabled: flow.reviewReady) { flow.reviewChoices() })
        case .review: return AnyView(primary(flow.reviewReplace ? L.backupReplaceEverything : L.backupRestoreButton, id: "restore-apply") { flow.apply() })
        case .counting, .ended: return nil
        }
    }
    private func primary(_ label: String, id: String, enabled: Bool = true, _ act: @escaping () -> Void) -> some View {
        Button(label, action: act)
            .buttonStyle(VoltPrimaryButtonStyle())
            .disabled(flow.busy || !enabled)
            .accessibilityIdentifier(id)
    }
}

/// Launch recovery couldn't finish (AppBackupHost.recoveryError): nothing else runs, no store opens, and the page says
/// what Android's says (BackupActivity's recovery page: "Recovery failed. Free space, reopen. Don't clear storage.").
struct RecoveryFailedPage: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(L.backupRecoveringTitle)
                    .font(VoltType.backupHeading.font)
                    .foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                Text(L.backupRecoveryFailed)
                    .font(VoltType.backupParagraph.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("backup-recovery-failed")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(VoltPalette.background.ignoresSafeArea())
    }
}
