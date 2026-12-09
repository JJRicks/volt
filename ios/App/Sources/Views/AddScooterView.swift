// Add a scooter, in the Android setup's look and words: "Find your scooter" lists the scooters named like NAVEE in a
// foreground scan, each with its model (from the advertised Model ID) and signal; pick one, then "Enter owner key"
// (six two-character boxes, masked with a reveal toggle, "Name your scooter", "Save and continue").
// The order differs from Android's (key first, then the scan) because an iPhone must pick the scooter before a key
// can be tied to it. The QR code card opens setup's QR route (Views/Setup).

import Combine
import SwiftUI
import VoltKit

struct AddScooterView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.findTitle, subtitle: hub.sightings.isEmpty ? nil : L.found) {
            switch hub.availability {
            case .off: notice(L.bluetoothOff)
            case .unauthorized: notice(L.bluetoothDenied)
            case .unsupported:
                notice(L.bluetoothUnsupported)
                Button(L.trySimulation) {
                    model.startSimulation(charge: .start)
                    router.path = []
                }
                .buttonStyle(VoltPrimaryButtonStyle())
            case .unknown, .ready:
                if hub.sightings.isEmpty {
                    VoltCard {
                        HStack(spacing: 14) {
                            ProgressView()
                            Text(L.scanning)
                                .font(VoltType.body.font)
                                .foregroundStyle(VoltPalette.muted)
                        }
                    }
                }
                ForEach(hub.sightings) { s in
                    NavigationLink(value: Route.addKey(s.id)) {
                        SightingCard(sighting: s, saved: SightingCard.Saved.of(ScooterMatcher.match(s.candidate, among: model.saved)?.scooter,
                                                                               active: model.activeScooter))
                    }
                    .buttonStyle(.voltRow)
                }
                if hub.scanning && !hub.sightings.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L.scanning).font(VoltType.rowValue.font)
                    }
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.horizontal, 4)
                }
            }
            Text(L.nameChanges)
                .font(VoltType.caption.font)
                .foregroundStyle(VoltPalette.muted)
                .padding(.horizontal, 4)

            // The QR code route: setup's scanner, then its key step and Find your scooter (Views/Setup).
            NavigationLink(value: Route.setup(.qr)) {
                VoltCard(padding: VoltMetrics.cardPadding, outlined: true) {
                    HStack(spacing: VoltMetrics.rowIconGap) {
                        VoltIconSquare(symbol: "qrcode.viewfinder")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L.qrTitle).font(VoltType.body.weight(.bold).font).foregroundStyle(VoltPalette.text)
                            Text(SetupText.qrDetail).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .voltSymbol(13, weight: .semibold)
                            .foregroundStyle(VoltPalette.muted)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.voltRow)
            .simultaneousGesture(TapGesture().onEnded { SetupSession.shared.reset() })
            .padding(.top, 8)
        }
        .onAppear { if RenderMode.isOff { hub.startScan() } }
        .onDisappear { if RenderMode.isOff { hub.stopScan() } }
    }

    private func notice(_ text: String) -> some View {
        VoltCard {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(VoltType.body.weight(.semibold).font)
                .foregroundStyle(VoltPalette.text)
        }
    }
}

struct SightingCard: View {
    /// MainActivity.scanOption's chip: the active scooter is "Yours", another saved one "Saved".
    enum Saved: Equatable {
        case no, yours, saved
        static func of(_ match: SavedScooter?, active: SavedScooter?) -> Saved {
            guard let match else { return .no }
            return match.id == active?.id ? .yours : .saved
        }
        var chip: String? { self == .yours ? L.scanYours : self == .saved ? L.scanSaved : nil }
        var spoken: String { self == .yours ? L.scanStateYours : self == .saved ? L.scanStateSaved : "" }
    }
    let sighting: ScanSighting
    let saved: Saved
    var chevron = true

    var body: some View {
        VoltCard(padding: VoltMetrics.cardPadding, outlined: true) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                VoltIconSquare(symbol: "scooter")
                VStack(alignment: .leading, spacing: 2) {
                    Text(sighting.name.isEmpty ? L.genericScooter : sighting.name)
                        .font(VoltType.body.weight(.bold).font)
                        .foregroundStyle(VoltPalette.text)
                    Text(sighting.modelName.isEmpty ? L.unknownModel : sighting.modelName)
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.muted)
                    HStack(spacing: 6) {
                        Image(systemName: "cellularbars", variableValue: SightingCard.strength(sighting.rssi))
                            .foregroundStyle(VoltPalette.accentText)
                        Text(L.signal(sighting.rssi))
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .monospacedDigit()
                        if let chip = saved.chip { VoltPill(text: chip) }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L.signalAccessibility(sighting.rssi) + saved.spoken)
                }
                Spacer(minLength: 0)
                if chevron {
                    Image(systemName: "chevron.right")
                        .voltSymbol(13, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// -100 dBm and below: no bars; -50 and above: full.
    static func strength(_ rssi: Int) -> Double { min(1, max(0, Double(rssi + 100) / 50)) }
}

/// The owner-key entry's state: the typed text, the reveal toggle and the name.
final class OwnerKeyEntry: ObservableObject {
    @Published var keyText = ""
    @Published var revealed = false
    @Published var name = ""
    @Published var error: String?

    var normalized: String? { OwnerKeyText.normalize(keyText) }
    var canSave: Bool { normalized != nil }
    var countText: String { L.ownerKeyCount(min(OwnerKeyText.digitCount(keyText), 99)) }
    /// Shown once the text holds something that can't be a key (a non-hex character, or too long), not while typing.
    var showsInvalid: Bool {
        !keyText.isEmpty && normalized == nil
            && (OwnerKeyText.digitCount(keyText) >= 12 || !keyText.unicodeScalars.allSatisfy {
                $0.properties.isASCIIHexDigit || OwnerKeyText.separators.contains($0) })
    }
    /// The characters typed so far for the six boxes: separators dropped, printable ASCII upper-cased by ASCII rules,
    /// anything else shown as "?" (the invalid-key hint explains), so no character (ß, say) can expand or trap.
    var digits: [Character] {
        var out: [Character] = []
        for scalar in keyText.unicodeScalars where !OwnerKeyText.separators.contains(scalar) {
            guard out.count < 12 else { break }
            let v = scalar.value
            if v > 0x20 && v < 0x7f {
                out.append(Character(Unicode.Scalar(v >= 0x61 && v <= 0x7a ? v - 0x20 : v)!))
            } else {
                out.append("?")
            }
        }
        return out
    }
}

/// The owner-key page: its form, with the entry the Router keeps (so a rebuilt page stack keeps what's typed).
struct OwnerKeyView: View {
    let sightingID: UUID
    @EnvironmentObject private var router: Router

    var body: some View { OwnerKeyForm(sightingID: sightingID, entry: router.ownerKeyEntry(sightingID)) }
}

struct OwnerKeyForm: View {
    let sightingID: UUID
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @EnvironmentObject private var router: Router
    @ObservedObject var entry: OwnerKeyEntry
    @FocusState private var keyFocused: Bool
    /// A key already waiting for this scooter's owner check that Save would replace: shown first (KeySaveSheet).
    @State private var pendingAtRisk: String?

    private var sighting: ScanSighting? { hub.sightings.first { $0.id == sightingID } ?? hub.lastSighting(sightingID) }

    var body: some View {
        VoltPage(title: L.enterOwnerKey, subtitle: L.notAPassword) {
            if let s = sighting { SightingCard(sighting: s, saved: .no, chevron: false) }

            KeyBoxes(entry: entry, focused: $keyFocused)

            HStack {
                Text(entry.countText).monospacedDigit()
                Spacer()
                Button {
                    entry.revealed.toggle()
                } label: {
                    Label(entry.revealed ? L.hideKey : L.showKey, systemImage: entry.revealed ? "eye.slash" : "eye")
                }
                .foregroundStyle(VoltPalette.accentText)
            }
            .font(VoltType.rowValue.font)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 6) {
                if entry.showsInvalid {
                    Text(L.hexOnly).foregroundStyle(VoltPalette.accentText)
                }
                Text(L.ownerKeyHint)
                Text(L.ownerKeyStored)
            }
            .font(VoltType.caption.font)
            .foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 8) {
                Text(L.nameYourScooter)
                    .font(VoltType.rowValue.font)
                    .foregroundStyle(VoltPalette.muted)
                TextField(L.scooterName, text: $entry.name,
                          prompt: Text(sighting.map { $0.modelName.isEmpty ? L.scooterName : $0.modelName } ?? L.scooterName)
                              .foregroundStyle(VoltPalette.muted))
                    // Ui.styleSearch's field (Ui.java:218-224): 16 / 14 dp padding, 52 dp tall, 14 dp corners.
                    .font(VoltType.body.font)
                    .foregroundStyle(VoltPalette.text)
                    .textInputAutocapitalization(.words)
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).strokeBorder(VoltPalette.outline, lineWidth: 1.5))
                    // Android's nameInput: LengthFilter(60), in UTF-16 units, on what's typed or pasted.
                    .onChange(of: entry.name) { old, new in
                        let kept = WidgetOptions.lengthFiltered(old: old, new: new, limit: SetupNameField.limit)
                        if kept != new { entry.name = kept }
                    }
            }
            .padding(.top, 8)

            // iPhone only: the key from the rider's own NAVEE account number (SetupAccountNumber.swift).
            SetupTextLink(text: SetupText.accountTitle) { router.path.append(.addAccount(sightingID)) }

            if let error = entry.error {
                Text(error).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText)
            }
        } bottom: {
            Button(L.saveAndContinue, action: save)
                .buttonStyle(VoltPrimaryButtonStyle())
                .disabled(!entry.canSave || sighting == nil)
        }
        .navigationTitle("")
        .sheet(isPresented: Binding(get: { pendingAtRisk != nil }, set: { if !$0 { pendingAtRisk = nil } })) {
            if let pending = pendingAtRisk {
                KeySaveSheet.replacePending(pending) { confirmed in
                    guard let s = sighting else { return false }
                    return finish(s, pendingKeySaved: confirmed)
                }
            }
        }
        .onAppear {
            #if DEBUG
            if RenderSetup.current?.screen == "key", entry.keyText.isEmpty { entry.keyText = RenderSetup.demoKey; return }
            if RenderSetup.current?.screen == "replace", entry.keyText.isEmpty {
                entry.keyText = "1111 2222 3333"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { save() }
                return
            }
            #endif
            keyFocused = true
        }
    }

    private func save() {
        guard let s = sighting, entry.canSave else { return }
        // Refused first while a ride records (or the ride library is still opening), with the words on the form.
        if let why = model.scooterChangeUnavailable() { entry.error = why; return }
        // Nothing is added to a held list (design A): set the data Volt can't read aside first, in My scooters.
        if let why = model.heldRefusal() { entry.error = why; return }
        // A key still waiting for its owner check is never replaced unseen: show it and wait for "I've saved it".
        if let pending = model.pendingKeyAtRisk(s, keyText: entry.keyText) { pendingAtRisk = pending; return }
        finish(s, pendingKeySaved: false)
    }

    @discardableResult
    private func finish(_ s: ScanSighting, pendingKeySaved: Bool) -> Bool {
        do {
            let scooter = try model.add(s, keyText: entry.keyText, name: entry.name, pendingKeySaved: pendingKeySaved)
            entry.keyText = ""
            // A fresh connection, so a new key for a saved scooter is tried now (it stays pending until it passes).
            model.connect(scooter.id, addPick: s.id, fresh: true)
            // Android: the new scooter is the active one and setup ends on Home.
            router.path = []
            return true
        } catch AppModel.AddError.pendingKeyNotSaved {
            return false
        } catch AppModel.AddError.sharedOverOwner(let why) {
            entry.error = why
            return false
        } catch AppModel.AddError.changeUnavailable(let why) {
            entry.error = why
            return false
        } catch {
            entry.error = L.saveFailed
            return false
        }
    }
}

/// Android's six owner-key boxes, two characters each. One hidden text field takes the typing (and pastes); the boxes
/// show it, masked unless revealed.
private struct KeyBoxes: View {
    @ObservedObject var entry: OwnerKeyEntry
    var focused: FocusState<Bool>.Binding
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let digits = entry.digits
        ZStack {
            TextField("", text: $entry.keyText)
                .focused(focused)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .foregroundStyle(.clear)
                .tint(.clear)
                .accessibilityLabel(L.ownerKey)
                .accessibilityValue(entry.revealed ? String(digits) : L.keyBoxAccessibility(digits.count))
            let rows = typeSize.isAccessibilitySize ? [0..<3, 3..<6] : [0..<6]
            VStack(spacing: 10) {
                ForEach(rows, id: \.lowerBound) { range in
                    HStack(spacing: 8) {
                        ForEach(range, id: \.self) { i in box(i, digits) }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { focused.wrappedValue = true }
            .accessibilityHidden(true)
        }
    }

    private func box(_ i: Int, _ digits: [Character]) -> some View {
        let pair = digits.dropFirst(i * 2).prefix(2)
        let text = entry.revealed ? String(pair) : String(repeating: "•", count: pair.count)
        let active = focused.wrappedValue && digits.count / 2 == i && digits.count < 12
        return Text(text.isEmpty ? " " : text)
            .font(VoltTypeSpec(.semibold, 24, .title2).font)
            .monospaced()
            .foregroundStyle(VoltPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(active ? VoltPalette.accent : VoltPalette.outline, lineWidth: active ? 2 : 1))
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
