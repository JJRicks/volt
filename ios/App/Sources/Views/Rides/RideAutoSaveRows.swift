// Ride › Recording settings' last group (MoreScreen.autoSaveGroup): Ride auto-save, off by default. One switch, Auto-save
// rides (each ride's Everything in one JSON file), and its Folder row, then the folder note. Turning the switch on with
// no usable folder opens the folder picker; the switch shows on only once a folder is kept. The Folder row shows where
// files go, or the one stored failure, and opens the picker to change the folder without touching the switch; while
// auto-save is off it stays in place, greyed. RideAutoExportRunner does the copying.
//
// iPhone: the picker is iOS's document picker for folders (Files: On My iPhone, iCloud Drive, or another app's
// storage), opened at the current folder (Android's EXTRA_INITIAL_URI); the folder is kept as a security-scoped
// bookmark. The Folder row names the folder by its own name ("Saving to VoltRides"): iOS has no path like Android's
// "Download/VoltRides" to show. A folder Volt can't keep is said on the ride messages' line (Android's long toast).
// Android's "This phone can't open a folder picker" has no case here: every iPhone has the picker.

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VoltKit

struct RideAutoSaveSection: View {
    @ObservedObject var runner: RideAutoExportRunner
    let rides: RideController
    @State private var picking: FolderPick?
    /// Read again when Volt comes back (Files may have moved or removed the folder meanwhile).
    @State private var seen = 0
    @Environment(\.scenePhase) private var phase

    /// The picker's request: whether the switch asked (auto-save turns on once a folder is kept).
    struct FolderPick: Identifiable {
        let turnOn: Bool
        let id = UUID()
    }

    var body: some View {
        let _ = seen // read again when Volt comes back
        let state = runner.rowState
        SettingsLabel(text: L.autoSaveHeading)
            .searchAnchor(RideAutoSaveSection.renderAnchor)
        SettingsGroup {
            SettingsToggleRow(title: L.autoSaveRides, subtitle: L.autoSaveRidesSub, style: .more, icon: "download", isOn: switchBinding)
                .accessibilityIdentifier("preference-auto-save-rides")
                .searchAnchor(HubSearchTables.settingAutoSave)
            SettingsDivider()
            AutoSaveFolderRow(line: RideAutoSaveSection.folderLine(state, name: state == .SAVING ? runner.folderName : nil),
                              lineColor: RideAutoSaveSection.lineColor(state), enabled: state != .OFF) {
                if runner.isOn { picking = FolderPick(turnOn: false) }
            }
            .searchAnchor(HubSearchTables.settingAutoSaveFolder)
        }
        Text(L.autoSaveFolderNote)
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .accessibilityIdentifier("auto-save-folder-note")
            .onChange(of: phase) { _, now in if now == .active { seen &+= 1 } }
            #if DEBUG
            // Renders of this group (RidesArea's auto-save-* scenes): brought on screen as a search result is.
            .onAppear {
                guard RenderSetup.current?.screen.hasPrefix("auto-save-") == true else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    SearchLanding.shared.ask(page: HubPages.rideRecording, anchor: RideAutoSaveSection.renderAnchor)
                }
            }
            #endif
            .sheet(item: $picking) { pick in
                AutoSaveFolderPicker(start: runner.chosen()?.url) { url in
                    picking = nil
                    guard let url else { return }
                    if !runner.picked(url, turnOn: pick.turnOn) { rides.notifyLong(L.autoSaveNotKept) }
                }
                .ignoresSafeArea()
            }
    }

    /// The heading's landing mark, for renders only (DEBUG): nil, no mark, in every other build and run.
    static var renderAnchor: String? {
        #if DEBUG
        return RenderSetup.current?.screen.hasPrefix("auto-save-") == true ? "render-auto-save" : nil
        #else
        return nil
        #endif
    }

    /// MoreScreen.autoSaveSwitch: on with no usable folder opens the picker and the switch stays off until one is kept.
    private var switchBinding: Binding<Bool> {
        Binding(get: { runner.isOn }, set: { on in
            if runner.switchTapped(on: on) { picking = FolderPick(turnOn: true) }
        })
    }

    /// MoreScreen.autoSaveFolderLine: the folder row's sub-line for a state; the folder's name is a value, as iOS names it.
    static func folderLine(_ state: RideAutoExport.RowState, name: String?) -> String {
        switch state {
        case .CHOOSE_FOLDER: return L.autoSaveChooseFolder
        case .FOLDER_PROBLEM: return L.autoSaveFolderProblem
        case .SAVE_PROBLEM: return L.autoSaveSaveProblem
        case .SAVING: return name.map(L.autoSaveSavingTo) ?? L.autoSaveSavingChosen
        case .OFF: return L.autoSaveNoFolder
        }
    }

    /// Orange for the three that need the rider (or say Volt will retry), dim while off, else muted.
    static func lineColor(_ state: RideAutoExport.RowState) -> Color {
        switch state {
        case .CHOOSE_FOLDER, .FOLDER_PROBLEM, .SAVE_PROBLEM: return RidingColors.orange
        case .OFF: return RidingColors.dim
        case .SAVING: return VoltPalette.muted
        }
    }
}

/// MoreScreen.row("export", Folder, line): a 58 pt row with its 34 pt icon tile, its line in the state's colour, and ›.
/// Off (Row.enabled false): the name muted, the glyph dim, the chevron faint and a tap does nothing.
private struct AutoSaveFolderRow: View {
    let line: String
    let lineColor: Color
    let enabled: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                VoltLineIcon(key: "export", size: VoltMetrics.moreRowIcon * 0.54)
                    .foregroundStyle(enabled ? VoltPalette.accent : RidingColors.dim)
                    .frame(width: VoltMetrics.moreRowIcon, height: VoltMetrics.moreRowIcon)
                    .background(RoundedRectangle(cornerRadius: VoltMetrics.rowIconRadius, style: .continuous)
                        .fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L.autoSaveFolder)
                        .font(VoltType.body.font)
                        .foregroundStyle(enabled ? VoltPalette.text : VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(line)
                        .font(VoltType.caption.font)
                        .foregroundStyle(lineColor)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("auto-save-folder-line")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .opacity(enabled ? 1 : 0.4)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.moreRowPaddingVertical)
            .frame(minHeight: VoltMetrics.moreRowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!enabled)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("preference-auto-save-folder")
    }
}

/// iOS's document picker for one folder (RideAutoExportPickerActivity's ACTION_OPEN_DOCUMENT_TREE), opened at `start`.
/// `done` hears the picked folder, or nil when the rider cancelled (nothing changes then).
struct AutoSaveFolderPicker: UIViewControllerRepresentable {
    let start: URL?
    let done: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.directoryURL = start
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let done: (URL?) -> Void
        init(done: @escaping (URL?) -> Void) { self.done = done }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { done(urls.first) }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { done(nil) }
    }
}
