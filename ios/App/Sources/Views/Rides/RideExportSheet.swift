// Export ride data (RidesScreen.showExportSheet): Everything in a card of its own at the top, then the scooter's files
// and the phone's under their headings, each a 48-point checkbox row with the file's own name under it (or why it
// can't be made now, greyed); the hint; Export. One file goes to the share sheet, several to a folder the rider picks.
// The files are written off the main thread; leaving the sheet mid-export drops them.

import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VoltKit

struct RideExportSheet: View {
    let ride: RideController.ExportRide
    @ObservedObject var rides: RideController
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var checked: Set<RideExportFiles.Format> = []
    @State private var working = false
    @State private var job = ExportJob()
    @State private var shared: RideController.ExportFiles?
    @State private var picking: RideController.ExportFiles?
    @State private var message: String?
    @State private var staged: URL?
    @State private var saving = false

    var body: some View {
        let listed = RideExportFiles.listed(ride.phone)
        let sections = Dictionary(grouping: listed, by: \.section)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    Text(L.rideExportData).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
                    ForEach([0, 1, 2], id: \.self) { section in
                        if let formats = sections[section] {
                            if section == 1 { SettingsLabel(text: L.rideExportSectionScooter) }
                            if section == 2 { SettingsLabel(text: L.rideExportSectionPhone) }
                            SettingsGroup {
                                ForEach(Array(formats.enumerated()), id: \.element) { i, format in
                                    if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
                                    row(format)
                                }
                            }
                        }
                    }
                    Text(hint).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.horizontal, 4)
                    if let message {
                        Text(message).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText)
                            .accessibilityIdentifier("ride-export-message")
                    }
                    Button(action: export) {
                        HStack(spacing: 8) {
                            if working { ProgressView() }
                            Text(L.rideExportAction)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .disabled(checked.isEmpty || working || saving)
                    .accessibilityIdentifier("ride-export-action")
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.bottom, 20)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L.cancel) { dismiss() } } }
        }
        .accessibilityIdentifier("ride-export")
        .onAppear { checked = RideExportFiles.initial(rides.exportChoice, ride.phone) }
        // Leaving the sheet mid-export: the files being written are dropped, never handed on.
        .onDisappear { job.cancel() }
        // Swiped away or finished, the staged files go (the item is already nil by then, so the folder is kept apart).
        .sheet(item: $shared, onDismiss: dropStaged) { made in
            ShareSheet(items: made.files.map(\.1)) { dropStaged(); dismiss() }
        }
        .sheet(item: $picking, onDismiss: { if !saving { dropStaged() } }) { made in
            FolderPicker { folder in
                saving = true
                rides.saveExport(made, to: folder) { saved in
                    saving = false; staged = nil
                    let total = made.files.count
                    if saved == total && total > 0 { rides.notify(L.rideExportSaved(saved)); dismiss() }
                    else if saved == 0 { message = L.rideExportFolderFailed }
                    else { rides.notify(L.rideExportPartial(total: total, saved: saved)); dismiss() }
                }
            } cancelled: { dropStaged() }
        }
    }

    private func dropStaged() {
        RideExportFiles.remove(staged); staged = nil
    }

    private var hint: String {
        checked.isEmpty ? L.rideExportHintNone : checked.count == 1 ? L.rideExportHintOne : L.rideExportHintSeveral
    }

    private func row(_ format: RideExportFiles.Format) -> some View {
        let why = RideExportFiles.why(format, ride.phone)
        let offered = why == .NONE
        let label = L.rideExportLabel(format)
        let detail = offered ? RideExportSheet.shown(RideExportFiles.shownName(format, ride.stem), wide: typeSize.isAccessibilitySize)
            : L.rideExportReason(why)
        let on = offered && checked.contains(format)
        let traits: AccessibilityTraits = on ? [.isButton, .isSelected] : [.isButton]
        let spoken: String = offered ? label + ", " + RideExportFiles.fileName(format, ride.stem) : L.rideExportUnavailable(label, detail)
        return Button {
            if on { checked.remove(format) } else { checked.insert(format) }
            message = nil
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .voltSymbol(20).foregroundStyle(offered ? VoltPalette.accent : VoltPalette.muted)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(VoltType.body.font).foregroundStyle(offered ? VoltPalette.text : VoltPalette.muted)
                    // The file's own name, never translated; it wraps only at its break points, never inside
                    // "everything.json": where one part is wider than the line, a text size down (WholeWordText).
                    WholeWordText(text: detail).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal).padding(.vertical, 10)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!offered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(traits)
        .accessibilityIdentifier("ride-export-" + format.id)
    }

    /// The file name as shown; at the accessibility sizes it may also break after each hyphen (the line breaker keeps
    /// "12-02" together and would otherwise cut it mid-number). Display only: the saved name is unchanged.
    static func shown(_ name: String, wide: Bool) -> String {
        wide ? name.replacingOccurrences(of: "-\u{200B}", with: "-").replacingOccurrences(of: "-", with: "-\u{200B}") : name
    }

    private func export() {
        let chosen = RideExportFiles.Format.allCases.filter { checked.contains($0) && RideExportFiles.why($0, ride.phone) == .NONE }
        guard !chosen.isEmpty, !working else { return }
        rides.rememberExport(Set(chosen), for: ride)
        working = true; message = nil
        rides.writeExport(ride, chosen, job: job) { result in
            working = false
            switch result {
            case let .success(made):
                staged = made.staging
                if made.files.count == 1 { shared = made } else { picking = made }
            case .failure(.cancelled): break
            case .failure(.missing): message = L.rideExportNoPhoneData
            case .failure: message = chosen == [.SENSOR_CSV] ? L.rideExportCsvFailed : L.rideExportFailed
            }
        }
    }
}

extension RideController.ExportFiles: Identifiable { var id: String { staging.path } }

/// iOS's share sheet for the exported file; `finished` once it closes, saved or not.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [URL]
    let finished: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // Never the pasteboard: a route is where the rider has been, and goes only where they send it.
        controller.excludedActivityTypes = [.copyToPasteboard]
        controller.completionWithItemsHandler = { _, _, _, _ in finished() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The document picker in folder mode (Android's folder picker).
struct FolderPicker: UIViewControllerRepresentable {
    let picked: (URL) -> Void
    let cancelled: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(picked: picked, cancelled: cancelled) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = false
        return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void, cancelled: () -> Void
        init(picked: @escaping (URL) -> Void, cancelled: @escaping () -> Void) { self.picked = picked; self.cancelled = cancelled }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { picked(url) } else { cancelled() }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { cancelled() }
    }
}
