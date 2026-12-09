// Find it nearby (My scooters › Find at a new address; Android's find-mode scan sheet, MainActivity.findNearby): for a
// SAVED scooter, with a saved address and serial, whose Bluetooth address changed. The sheet lists the scooters heard
// that can be its model (FindNearby.sheet: closest first, other models hidden and counted, another saved scooter's
// greyed), the saved address preselected. Connect on the saved address connects as usual; any other address first asks
// "Connect to this scooter as …?", and only that Connect sends the owner key, in find mode (ScooterConnection.findPick):
// the key goes only to that peripheral, its serial must be the saved one before the new address is saved, and a link
// that ends first is never retried. Nothing is written to the scooter beyond the ordinary owner check and reads.

import SwiftUI
import VoltKit

/// The sheet's decisions over the scan (pure, for tests).
enum FindNearbyModel {
    /// Each heard scooter as FindNearby reads it: its address text, signal, advertised model, and whether another saved
    /// scooter has it.
    static func heard(_ sightings: [ScanSighting], scooter: SavedScooter, saved: [SavedScooter]) -> [FindNearby.Heard] {
        let others = saved.filter { $0.id != scooter.id }
        return sightings.map { s in
            FindNearby.Heard(mac: s.address?.text, rssi: s.rssi, pid: FindNearby.modelId(s.advertisedPid, marker: 0),
                             savedElsewhere: claimed(s.candidate, by: others))
        }
    }

    /// Whether any of `others` claims this scooter on its own (ScooterMatcher's identifier or address match). Two that
    /// both claim it make ScooterMatcher.match ambiguous (nil): that still counts as saved elsewhere.
    static func claimed(_ candidate: ScooterCandidate, by others: [SavedScooter]) -> Bool {
        others.contains { ScooterMatcher.match(candidate, among: [$0]) != nil }
    }

    /// Another saved scooter that has this address or serial (ScooterProfiles.hardwareMatch: serials compared
    /// case-blind), if any.
    static func otherSaved(_ id: UUID, serial: String, candidate: ScooterCandidate?, store: SavedScooterStore) -> SavedScooter? {
        let others = store.scooters.filter { $0.id != id }
        if let candidate, let p = others.first(where: { ScooterMatcher.match(candidate, among: [$0]) != nil }) { return p }
        guard !serial.isEmpty else { return nil }
        return others.first { ($0.serial ?? "").caseInsensitiveCompare(serial) == .orderedSame }
    }

    /// The find's last step (BleController.remember on a find): the serial matched at the ready link, so the new
    /// address replaces the saved one, unless another saved scooter has this serial or address (FindNearby's
    /// OTHER_SAVED: one scooter never split across two profiles).
    @discardableResult
    static func saveFound(_ id: UUID, serial: String, candidate: ScooterCandidate?, store: SavedScooterStore) -> FindNearby.Outcome? {
        guard let candidate, let address = candidate.hardwareAddress, let s = store.scooter(id) else { return nil }
        let otherSaved = otherSaved(id, serial: serial, candidate: candidate, store: store) != nil
        let f = FindNearby.findOutcome(savedMac: s.hardwareAddress, savedSerial: s.serial, picked: address.text, savedElsewhere: false,
                                       confirmed: true, ownerCheck: .passed, serialReply: [0] + Array(serial.utf8),
                                       statusRead: true, otherSaved: otherSaved)
        if f.savesAddress { store.found(id, at: address) }
        return f.outcome
    }

    static func sheet(_ sightings: [ScanSighting], scooter: SavedScooter, saved: [SavedScooter]) -> FindNearby.Sheet {
        let pid: String? = scooter.advertisedPid
        let descriptor = DeviceDescriptor.of(serial: scooter.serial, advertisedPid: pid, advertisedWallMs: (pid ?? "").isEmpty ? 0 : 1)
        return FindNearby.sheet(heard(sightings, scooter: scooter, saved: saved), savedMac: scooter.hardwareAddress,
                                family: FindNearby.family(descriptor))
    }

    /// What a Connect on `picked` (an address text) does, before (`confirmed` false) and after the confirmation.
    static func step(_ picked: String?, scooter: SavedScooter, sightings: [ScanSighting], saved: [SavedScooter], confirmed: Bool) -> FindNearby.Step {
        let elsewhere = heard(sightings, scooter: scooter, saved: saved).first { $0.mac == picked }?.savedElsewhere ?? false
        return FindNearby.pick(savedMac: scooter.hardwareAddress, savedSerial: scooter.serial, picked: picked,
                               savedElsewhere: elsewhere, confirmed: confirmed)
    }
}

struct FindNearbySheet: View {
    let scooterID: UUID
    /// Shown as a page in the app's own navigation (renders) rather than as a sheet with its own.
    var asPage = false
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var hub: BluetoothHub
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var confirming = false
    @State private var refusal: String?

    private var scooter: SavedScooter? { model.saved.first { $0.id == scooterID } }

    var body: some View {
        Group {
            if asPage {
                if let scooter { content(scooter) }
            } else {
                NavigationStack { if let scooter { content(scooter) } }
            }
        }
        .onAppear {
            if RenderMode.isOff { hub.startScan() }
            #if DEBUG
            // Renders: the first heard scooter picked, and its confirmation open (-voltFindConfirm YES).
            if UserDefaults.standard.bool(forKey: "voltFindConfirm") {
                selected = hub.sightings.first?.address?.text
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { confirming = true }
            }
            #endif
        }
        .onDisappear { if RenderMode.isOff { hub.stopScan() } }
    }

    private func content(_ scooter: SavedScooter) -> some View {
        let name = model.displayName(scooter)
        let sheet = FindNearbyModel.sheet(hub.sightings, scooter: scooter, saved: model.saved)
        let chosen = selected ?? sheet.preselected
        return VoltPage(title: FindText.title(name)) {
            Text(FindText.found(sheet.shown.count, scanning: hub.scanning))
                .font(VoltType.rowValue.font)
                .foregroundStyle(VoltPalette.muted)
            ForEach(sheet.shown, id: \.mac) { h in
                FindNearbyRow(heard: h, sighting: hub.sightings.first { $0.address?.text == h.mac },
                              savedAddress: h.mac == sheet.preselected, chosen: h.mac == chosen) { selected = h.mac }
            }
            if sheet.hidden > 0 {
                Text(FindText.hidden(sheet.hidden)).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            }
            if let refusal {
                Text(refusal).font(VoltType.body.weight(.semibold).font).foregroundStyle(VoltPalette.accentText)
            }
        } bottom: {
            Button(FindText.connect) { connect(chosen, scooter: scooter, confirmed: false) }
                .buttonStyle(VoltPrimaryButtonStyle())
                .disabled(chosen == nil)
        }
        .toolbar {
            // As a sheet: Cancel closes it (as a page, Back does).
            if !asPage { ToolbarItem(placement: .cancellationAction) { Button(SetupText.cancel) { dismiss() } } }
        }
        .alert(FindText.confirmTitle(name), isPresented: $confirming) {
            Button(SetupText.cancel, role: .cancel) {}
            Button(FindText.connect) { connect(chosen, scooter: scooter, confirmed: true) }
        } message: {
            Text(FindText.confirmBody(name))
        }
    }

    /// BleController.findAt: the saved address connects as usual; another asks first; only the confirmed one is found.
    private func connect(_ picked: String?, scooter: SavedScooter, confirmed: Bool) {
        refusal = nil
        if let why = model.scooterChangeUnavailable() { refusal = why; return }
        // A lock or setting change still waiting for its readback (BleController.findAt: mutation != null).
        if model.connection?.session?.runtime.busy == true { refusal = TextCatalog.string("main_scan_busy"); return }
        let step = FindNearbyModel.step(picked, scooter: scooter, sightings: hub.sightings, saved: model.saved, confirmed: confirmed)
        switch step {
        case .REFUSE: return
        case .ASK: confirming = true
        case .CONNECT:
            model.connect(scooter.id, fresh: true)
            dismiss()
        case .FIND:
            guard let peripheral = hub.sightings.first(where: { $0.address?.text == picked })?.id else { return }
            model.connect(scooter.id, fresh: true, findAt: peripheral)
            dismiss()
        }
    }
}

struct FindNearbyRow: View {
    let heard: FindNearby.Heard
    let sighting: ScanSighting?
    let savedAddress: Bool
    let chosen: Bool
    let pick: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: pick) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                // The largest text sizes give the icon's room to the words.
                if !typeSize.isAccessibilitySize { VoltIconSquare(symbol: "scooter") }
                VStack(alignment: .leading, spacing: 3) {
                    Text(sighting.map { $0.name.isEmpty ? FindText.navee : $0.name } ?? FindText.navee)
                        .font(VoltType.body.weight(.bold).font)
                        .foregroundStyle(VoltPalette.text)
                    Text(FindText.signal(heard.rssi) + (savedAddress ? " · " + FindText.savedAddress : ""))
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.muted)
                    if heard.savedElsewhere { VoltPill(text: FindText.saved) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SetupRadio(on: chosen)
            }
            .padding(VoltMetrics.cardPadding)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
                .fill(chosen ? VoltPalette.accent.opacity(0.12) : VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous)
                .strokeBorder(chosen ? VoltPalette.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow(radius: VoltMetrics.cardRadius))
        .disabled(heard.savedElsewhere)
        .opacity(heard.savedElsewhere ? 0.5 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// Find it nearby's words: Android's main_find_* and main_scan_* keys.
enum FindText {
    static func title(_ name: String) -> String { TextCatalog.string("main_find_title", name) }
    static func confirmTitle(_ name: String) -> String { TextCatalog.string("main_find_confirm_title", name) }
    static func confirmBody(_ name: String) -> String { TextCatalog.string("main_find_confirm_body", name) }
    static func hidden(_ n: Int) -> String { TextCatalog.plural("main_find_hidden", n, n) }
    static var savedAddress: String { TextCatalog.string("main_find_saved_address") }
    static var saved: String { TextCatalog.string("main_scan_saved") }
    static var navee: String { TextCatalog.string("main_scan_navee") }
    static var connect: String { TextCatalog.string("main_action_connect") }
    static var entry: String { TextCatalog.string("more_scooters_find_new_address") }

    static func found(_ count: Int, scanning: Bool) -> String {
        if scanning && count == 0 { return TextCatalog.string("ble_status_searching") }
        if count == 0 { return TextCatalog.string("main_scan_none") }
        if count == 1 { return TextCatalog.string("main_scan_found_one") }
        return TextCatalog.plural("main_scan_found_many", count, count)
    }

    static func signal(_ rssi: Int) -> String {
        switch FindNearby.signalRank(rssi) {
        case 4: return TextCatalog.string("main_scan_strong")
        case 3: return TextCatalog.string("main_scan_good")
        case 2: return TextCatalog.string("main_scan_fair")
        default: return TextCatalog.string("main_scan_weak")
        }
    }
}
