// Add a scooter: a foreground scan for scooters named like NAVEE, each with its model (from the advertised Model ID)
// and signal; pick one, then type its owner key (OwnerKeyView). The QR route comes later: its place is marked below.

import Combine
import SwiftUI
import VoltKit

struct AddScooterView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @EnvironmentObject private var router: Router

    var body: some View {
        List {
            Section {
                switch hub.availability {
                case .off: Label(L.bluetoothOff, systemImage: "exclamationmark.triangle")
                case .unauthorized: Label(L.bluetoothDenied, systemImage: "exclamationmark.triangle")
                case .unsupported:
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L.bluetoothUnsupported, systemImage: "exclamationmark.triangle")
                        Button(L.trySimulation) {
                            model.startSimulation()
                            router.path = [.simulation]
                        }
                    }
                case .unknown, .ready:
                    if hub.sightings.isEmpty {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(hub.scanning ? L.scanning : L.nothingNearby).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(hub.sightings) { s in
                        NavigationLink(value: Route.addKey(s.id)) {
                            SightingRow(sighting: s, saved: ScooterMatcher.match(s.candidate, among: model.saved) != nil)
                        }
                    }
                }
            } header: {
                HStack {
                    Text(L.nearby)
                    if hub.scanning && !hub.sightings.isEmpty { ProgressView().controlSize(.mini) }
                }
            } footer: {
                Text(L.nameChanges)
            }

            // QR CODE ROUTE (later): the pairing page will show the owner key as a QR code for the camera to scan, with
            // the grouped text below it as the typed fallback (the plan's store-build key routes). Until then this row
            // is a disabled placeholder.
            Section {
                Label(L.qrTitle, systemImage: "qrcode.viewfinder")
                    .foregroundStyle(.secondary)
            } footer: {
                Text(L.qrComingLater)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L.addScooter)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if RenderMode.isOff { hub.startScan() } }
        .onDisappear { if RenderMode.isOff { hub.stopScan() } }
    }
}

struct SightingRow: View {
    let sighting: ScanSighting
    let saved: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(sighting.name.isEmpty ? L.genericScooter : sighting.name).font(.headline)
                Text(sighting.modelName.isEmpty ? L.unknownModel : sighting.modelName)
                    .font(.subheadline).foregroundStyle(.secondary)
                if saved {
                    Text(L.alreadySaved).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Image(systemName: "cellularbars", variableValue: SightingRow.strength(sighting.rssi))
                    .foregroundStyle(.tint)
                Text(L.signal(sighting.rssi)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L.signalAccessibility(sighting.rssi))
        }
        .padding(.vertical, 2)
    }

    /// -100 dBm and below: no bars; -50 and above: full.
    static func strength(_ rssi: Int) -> Double { min(1, max(0, Double(rssi + 100) / 50)) }
}

/// Pick → key: the owner key for the picked scooter, typed, masked with a reveal toggle.
final class OwnerKeyEntry: ObservableObject {
    @Published var keyText = ""
    @Published var revealed = false
    @Published var name = ""
    @Published var error: String?

    var normalized: String? { OwnerKeyText.normalize(keyText) }
    var canSave: Bool { normalized != nil }
    var countText: String { L.ownerKeyCount(min(OwnerKeyText.digitCount(keyText), 99)) }
    /// Shown once the text is long enough to judge, so typing isn't scolded halfway.
    var showsInvalid: Bool { !keyText.isEmpty && normalized == nil && OwnerKeyText.digitCount(keyText) >= 12 }
}

struct OwnerKeyView: View {
    let sightingID: UUID
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @EnvironmentObject private var router: Router
    @StateObject private var entry = OwnerKeyEntry()
    @FocusState private var keyFocused: Bool

    private var sighting: ScanSighting? { hub.sightings.first { $0.id == sightingID } ?? hub.lastSighting(sightingID) }

    var body: some View {
        Form {
            if let s = sighting {
                Section(L.pickedScooter) {
                    SightingRow(sighting: s, saved: false)
                }
            }
            Section {
                HStack(spacing: 8) {
                    Group {
                        if entry.revealed {
                            TextField(L.ownerKeyPlaceholder, text: $entry.keyText)
                        } else {
                            SecureField(L.ownerKeyPlaceholder, text: $entry.keyText)
                        }
                    }
                    .focused($keyFocused)
                    .font(.body.monospaced())
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.done)
                    .accessibilityLabel(L.ownerKey)
                    Button {
                        entry.revealed.toggle()
                    } label: {
                        Image(systemName: entry.revealed ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(entry.revealed ? L.hideKey : L.showKey)
                }
                HStack {
                    Text(entry.countText).monospacedDigit()
                    Spacer()
                    if entry.canSave { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            } header: {
                Text(L.ownerKey)
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if entry.showsInvalid { Text(L.ownerKeyInvalid).foregroundStyle(.red) }
                    Text(L.ownerKeyHint)
                    Text(L.ownerKeyStored)
                }
            }
            Section(L.nameOptional) {
                TextField(sighting.map { $0.modelName.isEmpty ? L.genericScooter : $0.modelName } ?? L.genericScooter, text: $entry.name)
                    .textInputAutocapitalization(.words)
            }
            if let error = entry.error {
                Section { Text(error).foregroundStyle(.red) }
            }
            Section {
                Button(action: save) {
                    Text(L.save).frame(maxWidth: .infinity).fontWeight(.semibold)
                }
                .disabled(!entry.canSave || sighting == nil)
            }
        }
        .navigationTitle(L.ownerKey)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(L.save, action: save).disabled(!entry.canSave || sighting == nil)
            }
        }
        .onAppear {
            #if DEBUG
            if RenderSetup.current?.screen == "key", entry.keyText.isEmpty { entry.keyText = RenderSetup.demoKey }
            #endif
        }
    }

    private func save() {
        guard let s = sighting, entry.canSave else { return }
        do {
            let scooter = try model.add(s, keyText: entry.keyText, name: entry.name)
            entry.keyText = ""
            model.connect(scooter.id, addPick: s.id)
            router.path = [.dashboard(scooter.id)]
        } catch {
            entry.error = L.saveFailed
        }
    }
}

enum RenderMode {
    static var isOff: Bool {
        #if DEBUG
        return RenderSetup.current == nil
        #else
        return true
        #endif
    }
}
