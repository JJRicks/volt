// Data › Diagnostics (StatsScreen's diagnostics section): Refresh (the read bundle again; the button spins and waits
// until every diagnostic read has answered, up to 8 s) and Export (navee-diagnostics.json, shared), "Excludes owner keys
// & PIN" under them, the Device readings, the recent connection events (newest 12) and the raw read payloads in a dark
// inset. Never a key, the owner check or a PIN frame: the payloads skip ScooterCommands.sensitiveCommand, and Telemetry
// keeps no credential response at all.
import SwiftUI
import UIKit
import VoltKit

struct DiagnosticsSection: View {
    @ObservedObject var connection: ScooterConnection
    @ObservedObject var choices: DataChoices
    /// A device row's details (StatsScreen.valueRow opens showMetricDetails).
    @State private var details: String?
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @State private var requestedMs: Int64?
    @State private var exportFile: URL?
    private let tick = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()
    @State private var now: Int64 = 0

    var body: some View {
        VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
            actions
            device
            VoltSectionLabel(text: L.statsDiagnosticsEvents)
            events
            VoltSectionLabel(text: L.statsDiagnosticsPayloads)
            payloads
        }
        .onReceive(tick) { _ in now = connection.sessionNowMs }
        .dataReadingDetails($details, connection: connection, choices: choices)
    }

    private var refreshing: Bool {
        guard connection.phase == .ready else { return false }
        return StatsDiagnostics.refreshing(requestedMs: requestedMs, nowMs: max(now, connection.sessionNowMs), answeredMs: connection.diagnosticAnswers)
    }

    private var actions: some View {
        let busy = refreshing
        return VoltCard(padding: VoltMetrics.cardPadding) {
            VStack(alignment: .leading, spacing: 6) {
                Text(L.statsDiagnosticsTitle).font(VoltTypeSpec(.bold, 17, .headline).font).foregroundStyle(VoltPalette.text)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { refreshButton(busy); exportButton }
                    VStack(spacing: 8) { refreshButton(busy); exportButton }
                }
                Text(L.statsDiagnosticsPrivacy)
                    .font(VoltTypeSpec(.regular, 11.5, .caption).font).foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    private func refreshButton(_ busy: Bool) -> some View {
        Button {
            // The simulation answers at once and never spins (StatsScreen.refreshDiagnostics).
            let asked = connection.refreshDiagnostics()
            requestedMs = connection.isSimulated ? nil : asked
            now = connection.sessionNowMs
        } label: {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise").voltSymbol(16).accessibilityHidden(true) }
                Text(L.statsDiagnosticsRefresh).font(VoltType.button.font).lineLimit(1).fixedSize()
            }
            .foregroundStyle(connection.phase == .ready && !busy ? VoltPalette.text : VoltPalette.muted)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
        }
        .buttonStyle(.plain)
        .disabled(connection.phase != .ready || busy)
        .accessibilityLabel(busy ? L.statsDiagnosticsRefreshing : L.statsDiagnosticsRefreshDescription)
    }

    @ViewBuilder private var exportButton: some View {
        let label = HStack(spacing: 8) {
            Image(systemName: "square.and.arrow.up").voltSymbol(16).accessibilityHidden(true)
            Text(L.statsDiagnosticsExport).font(VoltType.button.font).lineLimit(1).fixedSize()
        }
        .foregroundStyle(VoltPalette.text)
        .frame(maxWidth: .infinity, minHeight: 48)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
        ShareLink(item: DiagnosticsFile(text: exportText()), preview: SharePreview("navee-diagnostics.json")) { label }
            .buttonStyle(.plain)
            .accessibilityLabel(L.statsDiagnosticsExportDescription)
    }

    /// ScooterService.snapshot on the iPhone.
    private func exportText() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let fields = StatsDiagnosticsExport.fields(connection.diagnosticMetrics, nowMs: connection.sessionNowMs,
                                                  restored: connection.diagnosticRestored)
        let export = StatsDiagnosticsExport(appVersion: version, capturedAtMs: Int64(Date().timeIntervalSince1970 * 1000),
                                            simulated: connection.isSimulated, connected: connection.phase == .ready,
                                            connection: DiagnosticsSection.stateName(connection.phase), fields: fields,
                                            frames: connection.diagnosticFrames)
        return export.json()
    }

    /// BleController.State's name for a phase.
    static func stateName(_ phase: ScooterConnection.Phase) -> String {
        switch phase {
        case .ready: return "READY"
        case .searching: return "SCANNING"
        case .connecting, .reconnecting: return "CONNECTING"
        case .checkingOwner, .opening: return "AUTHENTICATING"
        case .waitingForBluetooth: return "WAITING"
        case .idle, .stopped, .closed: return "DISCONNECTED"
        }
    }

    /// The Device group's readings (StatsScreen.refreshDevices), hidden with its label when there are none.
    @ViewBuilder private var device: some View {
        let metrics = connection.readings.groups.first { $0.name == Telemetry.groupDevice }?.metrics ?? []
        if !metrics.isEmpty {
            VoltSectionLabel(text: L.statsDiagnosticsDevice)
            VoltCard(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(metrics.enumerated()), id: \.element.key) { index, m in
                        if index > 0 { Rectangle().fill(VoltPalette.raised).frame(height: 1) }
                        deviceRow(m)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
    }

    private func deviceRow(_ m: Metric) -> some View {
        let fresh = connection.readings.liveKeys.contains(m.key) && m.value != nil
        let signed = connection.readings.currentSigned, product = connection.driveModeProduct
        let name = ReadingsSection.label(m, signed: signed, driveModeProduct: product)
        let spokenName = ReadingsSection.label(m, signed: signed, full: true, driveModeProduct: product)
        let value = ReadingsSection.value(m, signed: signed, units: units, temperature: temperature, driveModeProduct: product)
        let age = m.value == nil ? L.statsAgeNotSupplied : fresh ? L.statsAgeLive
            : StatsOverview.savedTime(connection.readingWallMs(m)) { DataTime.recent($0) }
        return Button { details = m.key } label: {
            DataReadingPair(value: value, font: VoltTypeSpec(.bold, 14.5, .body).font, color: fresh ? VoltPalette.text : VoltPalette.muted,
                            cue: DataDriveMode.cue(m.key, number: m.numericValue, value: m.value, product: product), live: fresh) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(VoltTypeSpec(.regular, 14.5, .body).font).foregroundStyle(fresh ? VoltPalette.text : VoltPalette.muted)
                    if m.value != nil && !fresh { Text(age).font(VoltType.caption.font).foregroundStyle(VoltPalette.staleSmall) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8).frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.statsRowDescription(spokenName, value, age))
        .accessibilityAddTraits(.isButton)
    }

    private var events: some View { DiagnosticsEventsCard(lines: connection.events.lines) }

    private var payloads: some View {
        VoltCard(padding: VoltMetrics.cardPadding) {
            Text(StatsDiagnostics.payloads(connection.diagnosticFrames) ?? L.statsNoneYet)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(VoltPalette.muted)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DiagnosticsSection.inset))
                .accessibilityIdentifier("stats-raw-payloads")
        }
    }

    /// The inset: the page colour in dark, the raised grey in light (ui.dark ? ui.bg : ui.raised).
    static let inset = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(VoltPalette.background) : UIColor(VoltPalette.raised) })
}

/// The exported file for the share sheet.
struct DiagnosticsFile: Transferable {
    let text: String
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("navee-diagnostics.json")
            try Data(file.text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// Data › Diagnostics' recent connection events (StatsScreen.refreshEvents): the newest 12 of the app's one event list,
/// newest first, each with its own time; "None yet" when there are none. Shown with no connection too, as Android's
/// list outlives any connection.
struct DiagnosticsEventsCard: View {
    let lines: [String]

    var body: some View {
        let shown = StatsDiagnostics.shown(lines)
        return VoltCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if shown.isEmpty {
                    Text(L.statsNoneYet).font(VoltTypeSpec(.regular, 13, .body).font).foregroundStyle(VoltPalette.muted)
                        .padding(.vertical, 14)
                }
                ForEach(Array(shown.enumerated()), id: \.offset) { index, event in
                    if index > 0 { Rectangle().fill(VoltPalette.raised).frame(height: 1) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.text).font(VoltTypeSpec(.regular, 13, .body).font).foregroundStyle(VoltPalette.text)
                        if !event.time.isEmpty { Text(event.time).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(event.time.isEmpty ? event.text : L.statsEventDescription(event.text, event.time))
                }
            }
            .padding(.horizontal, 14)
        }
    }
}
