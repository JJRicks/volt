// My scooters › Edit scooter, as Android's dialog (MoreScreen.editScooter, from the card's pencil): the name field, the
// model note, the owner's answer to "Which model is it?" with its button (only while Volt can't name the scooter
// itself), Release (an owner's profile only, the filled red action above Forget), Forget and Find at a new address,
// then Cancel and Save name. A button that opens another sheet closes this one first (Android dismisses the dialog).
// "Which model is it?" opens OwnerModelSheet: the report flows' model list, listed models and Not sure only.
import SwiftUI
import UIKit
import VoltKit

/// What Edit scooter hands back to My scooters once it has closed.
enum EditScooterNext { case model, release, forget, find }

struct EditScooterSheet: View {
    let id: UUID
    /// Release is offered (OwnerRelease.offered: role 0).
    let release: Bool
    /// Find at a new address is offered (FindNearby.offerRow).
    let find: Bool
    /// Runs after the sheet has closed.
    let next: (EditScooterNext) -> Void
    /// What the name field opened with (openingName); Save name with it unchanged writes nothing.
    let opened: String
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Seeded with `opened` here, never on appear, so the length filter never cuts a longer saved name (#977 r1 F02,
    /// as WidgetTextPage).
    @State private var name: String
    @State private var error: String?
    @State private var started = false
    /// The name is selected once, as the sheet opens (D21); a later tap in the field places the caret as usual.
    @State private var selectsName = true
    @FocusState private var focused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(id: UUID, opened: String, release: Bool, find: Bool, next: @escaping (EditScooterNext) -> Void) {
        self.id = id
        self.opened = opened
        self.release = release
        self.find = find
        self.next = next
        _name = State(initialValue: opened)
    }

    /// The name field's words when the sheet opens: the profile's name as Android holds it, and for a name Volt chose
    /// itself, its words.
    static func openingName(_ saved: SavedScooter?) -> String {
        guard let saved else { return "" }
        return saved.name.isEmpty ? AppModel.displayName(saved) : saved.name
    }

    var body: some View {
        let saved = model.store.scooter(id)
        let title = saved.map(model.displayName) ?? ""
        VoltSheet(title: TextCatalog.string("more_scooters_edit"), roundClose: false) {
            VStack(alignment: .leading, spacing: 0) {
                field
                if let error {
                    Text(error).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText)
                        .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4).padding(.top, 6)
                        .accessibilityIdentifier("scooter-name-error")
                }
                if let saved {
                    let detail = ModelRegistry.modelLineText(saved.descriptor)
                    if !detail.isEmpty { note(detail, id: "scooter-model-detail") }
                    // Until Volt can name this scooter itself, the owner can say which model it is (its name and photo,
                    // nothing else).
                    if !EditScooter.voltNames(saved.descriptor) {
                        if !saved.ownerModel.isEmpty {
                            note(TextCatalog.string("more_scooters_owner_answer", saved.ownerModel), id: "scooter-owner-answer")
                        }
                        action(TextCatalog.string(EditScooter.modelButtonKey(ownerModel: saved.ownerModel)), symbol: nil,
                               id: "scooter-model", then: .model)
                    }
                }
                // Owner, 2026-11-13: Release is the way to part with a scooter, so it sits above Forget as the filled red
                // main action, and Forget is the grey secondary one.
                if release {
                    action(SecurityText.release, symbol: "arrow.counterclockwise", filled: true, id: "scooter-release",
                           spoken: TextCatalog.string("more_scooters_release_named", title), then: .release)
                }
                action(L.forgetThis, symbol: "trash", id: "scooter-forget",
                       spoken: TextCatalog.string("more_scooters_forget_named", title), then: .forget)
                // Last, under Forget (the owner wants Release as the top option).
                if find {
                    action(FindText.entry, symbol: "magnifyingglass", id: "scooter-find",
                           spoken: TextCatalog.string("more_scooters_find_new_address_named", title), then: .find)
                }
                // At the accessibility sizes the dialog's buttons follow the words: pinned over the keyboard, stacked, they
                // left the name a sliver of room.
                if typeSize.isAccessibilitySize { dialogButtons.padding(.top, 12) }
            }
        } bottom: {
            if !typeSize.isAccessibilitySize { dialogButtons }
        }
        // The sheet covers the window's overlay: a refusal shows on the sheet itself (Android's toast over the dialog).
        .overlay(alignment: .bottom) { RideOverlay() }
        .onAppear {
            guard !started else { return }
            started = true
            focused = true
        }
    }

    private var field: some View {
        WidgetOptionsField(placeholder: TextCatalog.string("more_scooters_name"), text: $name, limit: EditScooter.nameLimit)
            .textInputAutocapitalization(.sentences)
            .submitLabel(.done)
            .focused($focused)
            .onSubmit(save)
            // MoreScreen.editScooter (:1276, :1321): the field opens focused with the whole name selected, so typing
            // replaces it (D21). SwiftUI's own selection binding needs iOS 18: the field's editing start selects it.
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
                guard let field = note.object as? UITextField,
                      EditScooter.selectsAll(first: selectsName, fieldText: field.text ?? "", name: name) else { return }
                selectsName = false
                DispatchQueue.main.async { field.selectAll(nil) }
            }
            .accessibilityLabel(TextCatalog.string("more_scooters_name"))
            .accessibilityIdentifier("scooter-name")
            .padding(.top, 6)
    }

    /// The dialog's Cancel (muted) and Save name (red text), side by side at the end where both fit, else stacked.
    private var dialogButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { Spacer(minLength: 0); cancelButton(full: false); saveButton(full: false) }
            VStack(spacing: 6) { saveButton(full: true); cancelButton(full: true) }
        }
        .font(VoltType.button.font)
    }

    /// MoreScreen.note: Ui.caption, 12 sp muted, 7 dp above and below.
    private func note(_ text: String, id: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 7)
            .accessibilityIdentifier(id)
    }

    /// Ui.secondaryButton (or Ui.button for Release) with Ui.decorate's icon; the sheet closes, then `then` runs.
    private func action(_ label: String, symbol: String?, filled: Bool = false, id: String, spoken: String? = nil,
                        then: EditScooterNext) -> some View {
        Button {
            // A tap that can't go says why and the sheet stays (canChangeScooter, releaseReady).
            if let why = refusal(then) { model.rides.notify(why); return }
            dismiss()
            next(then)
        } label: {
            // Ui.decorate: the glyph in a dark rounded square at the start, the words centred (the square balanced on the
            // other side, as My scooters' Add a scooter).
            HStack(spacing: VoltMetrics.rowIconGap) {
                if let symbol { VoltIconSquare(symbol: symbol, tint: filled ? Color.white : VoltPalette.accentText) }
                Text(label).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity)
                if symbol != nil { Color.clear.frame(width: 1, height: 1) }
            }
        }
        .buttonStyle(EditScooterButtonStyle(filled: filled))
        .accessibilityLabel(spoken ?? label)
        .accessibilityIdentifier(id)
        .padding(.top, 10)
    }

    /// MoreScreen's checks before the dialog closes: Release's releaseReady, Forget's and Find's canChangeScooter.
    private func refusal(_ next: EditScooterNext) -> String? {
        switch next {
        case .model: return nil
        case .release: return model.releaseRefusal(id)
        case .forget: return model.scooterChangeUnavailable() ?? model.heldRefusal()
        case .find: return model.scooterChangeUnavailable()
        }
    }

    private func cancelButton(full: Bool) -> some View {
        Button { dismiss() } label: {
            Text(L.cancel).lineLimit(1).fixedSize(horizontal: !full, vertical: false)
                .padding(.horizontal, 10)
                .frame(maxWidth: full ? .infinity : nil, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .foregroundStyle(VoltPalette.muted)
        .accessibilityIdentifier("scooter-edit-cancel")
    }

    private func saveButton(full: Bool) -> some View {
        Button(action: save) {
            Text(TextCatalog.string("more_scooters_save_name")).lineLimit(1).fixedSize(horizontal: !full, vertical: false)
                .padding(.horizontal, 10)
                .frame(maxWidth: full ? .infinity : nil, minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .foregroundStyle(VoltPalette.accentText)
        .accessibilityIdentifier("scooter-name-save")
    }

    /// Save name: a blank name says "Enter a scooter name" and stays open; an unchanged one just closes.
    private func save() {
        if let why = model.renameScooter(id, name, opened: opened) { error = why; return }
        dismiss()
    }
}

/// Ui.secondaryButton (raised, outlined) or Ui.button (filled red), full width, the icon before the words.
private struct EditScooterButtonStyle: ButtonStyle {
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .multilineTextAlignment(.center)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(filled ? Color.white : VoltPalette.text)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .fill(filled ? VoltPalette.accent : VoltPalette.raised))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous)
                .strokeBorder(filled ? Color.clear : VoltPalette.outline, lineWidth: 1))
            .voltPress(configuration.isPressed, tint: filled ? VoltPress.primaryTint : VoltPress.secondaryTint)
    }
}

/// Edit scooter › Which model is it? (MainActivity.chooseScooterModel): the report flows' sheet, listed models and Not
/// sure only (a typed name has no model to name or picture), the earlier answer chosen, and Save keeping exactly the row
/// shown as chosen. Not sure clears the answer.
struct OwnerModelSheet: View {
    let id: UUID
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var choice: ScooterModels.Choice?
    @State private var query = ""
    @State private var started = false

    var body: some View {
        let enabled = EditScooter.maySave(choice, shown: EditScooter.choiceShown(choice, query: query))
        let title = VoltSheetHeader(title: L.reportWhich, close: { dismiss() }).padding(.bottom, 6)
        VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        title
                        ModelPickerList(choice: $choice, scrolls: false, listedOnly: true, onQuery: { query = $0 })
                            .padding(.horizontal, VoltMetrics.pageSide)
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            } else {
                title
                ModelPickerList(choice: $choice, scrolls: true, listedOnly: true, onQuery: { query = $0 })
                    .padding(.horizontal, VoltMetrics.pageSide)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(TextCatalog.string("main_report_model_note")).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4).padding(.top, 12)
                    .accessibilityIdentifier("model-status")
                Button(TextCatalog.string("main_report_save")) {
                    guard enabled else { return }
                    model.rememberModel(id, choice, cleared: true)
                    dismiss()
                }
                .buttonStyle(VoltPrimaryButtonStyle()).disabled(!enabled)
                .padding(.top, 10).accessibilityIdentifier("model-next")
            }
            .padding(.horizontal, VoltMetrics.pageSide)
        }
        .padding(.bottom, 20)
        .background(VoltPalette.background.ignoresSafeArea())
        .onAppear {
            guard !started else { return }
            started = true
            choice = EditScooter.initialChoice(model.store.scooter(id)?.ownerModel ?? "")
        }
    }
}

extension EditScooter {
    /// Whether the name field's editing start selects the whole name (D21): only the first start after the sheet opened
    /// (Android's selectAll as the dialog is built), only for this sheet's field (holding its words), and only a name
    /// with something in it.
    static func selectsAll(first: Bool, fieldText: String, name: String) -> Bool {
        first && !name.isEmpty && fieldText == name
    }
}
