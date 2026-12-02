// Look B, "iOS": native. Inset-grouped lists, SF Symbols, the system type ramp, and a large-title hero for battery %.

import SwiftUI
import VoltKit

struct IOSDashboard: View {
    let state: DashboardState
    let retry: () -> Void
    var dismissNote: () -> Void = {}
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 76

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(state.batteryText)
                            .font(.system(size: heroSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        if state.r.batteryPercent != nil {
                            Text("%").font(.system(.title, design: .rounded).weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(L.battery + " " + state.batteryText + (state.r.batteryPercent != nil ? "%" : ""))
                    if let line = state.rangeLine {
                        Text(line).font(.title3).foregroundStyle(state.r.range.live ? .secondary : .tertiary)
                            .accessibilityValue(state.r.range.live ? "" : L.lastKnown)
                    }
                    Gauge(value: Double(state.r.batteryPercent ?? 0), in: 0...100) { EmptyView() }
                        .gaugeStyle(.linearCapacity)
                        .tint(state.r.charging == true ? Color.green : Color.accentColor)
                        .accessibilityHidden(true)
                    if state.r.charging == true {
                        Label(state.charging?.pillRungs.first ?? L.charging, systemImage: "bolt.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                    }
                    // The charging estimate (the same ChargingDisplay as look A), each time as a plain line.
                    if let charging = state.charging {
                        if let watts = charging.watts {
                            LabeledContent(ChargingText.chargingPower, value: watts)
                        }
                        ForEach(Array(charging.readings.enumerated()), id: \.offset) { _, reading in
                            LabeledContent(reading.labels[0], value: reading.tag.map { reading.value + " · " + $0 } ?? reading.value)
                        }
                    }
                }
                .padding(.vertical, 6)
                .opacity(state.r.batteryLive ? 1 : 0.5)
            }

            Section(L.status) {
                ReadingRow(symbol: state.live ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash",
                           label: L.connection, value: state.stoppedReason ?? state.statusLine, busy: state.busy)
                if state.stoppedReason != nil {
                    Button(L.tryAgain, action: retry)
                }
                if let note = state.heldNote {
                    Text(note)
                    Button(L.dismiss, action: dismissNote)
                }
                ReadingRow(symbol: "key", label: L.ownerKey, value: state.ownerCheck)
                ReadingRow(symbol: state.lockSymbol, label: L.lock, value: state.lockText, live: state.r.lockLive)
                ReadingRow(symbol: state.r.charging == true ? "bolt.batteryblock.fill" : "bolt.batteryblock", label: L.charging,
                           value: state.chargingText, live: state.r.charging != nil)
            }

            Section(L.battery) {
                ReadingRow(symbol: "bolt", label: L.voltage, value: ValueText(state.r.voltage).joined, live: state.r.voltage.live)
                ReadingRow(symbol: "arrow.up.arrow.down", label: state.directionNote.map { L.current + " (" + $0 + ")" } ?? L.current, value: ValueText(state.r.current).joined, live: state.r.current.live)
                ReadingRow(symbol: "gauge.with.dots.needle.33percent", label: state.directionNote.map { L.power + " (" + $0 + ")" } ?? L.power, value: ValueText(state.r.power).joined, live: state.r.power.live)
                ReadingRow(symbol: "thermometer.medium", label: L.temperature, value: ValueText(state.r.temperature).joined, live: state.r.temperature.live)
            }

            Section(L.ride) {
                ReadingRow(symbol: "speedometer", label: L.speed, value: ValueText(state.r.speed).joined, live: state.r.speed.live)
                ReadingRow(symbol: "gauge.with.needle", label: L.driveMode, value: state.r.driveMode ?? L.noReading, live: state.r.driveModeLive)
                ReadingRow(symbol: "map", label: L.range, value: ValueText(state.r.range).joined, live: state.r.range.live)
                ReadingRow(symbol: "road.lanes", label: L.odometer, value: ValueText(state.r.odometer).joined, live: state.r.odometer.live)
            }

            Section {
                NavigationLink(value: Route.battery) {
                    Label(L.batteryTitle, systemImage: "battery.75percent")
                }
                NavigationLink(value: Route.controls) {
                    Label(L.controlsTitle, systemImage: "cellularbars")
                }
                NavigationLink(value: Route.moreReadings) {
                    Label(L.moreReadings, systemImage: "list.bullet.rectangle")
                }
            } footer: {
                Text(state.ownerCheck)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(state.title)
        .navigationBarTitleDisplayMode(.large)
    }
}

/// A label and its value on one line when they fit, the value under the label when they don't (large text).
struct ReadingRow: View {
    let symbol: String
    let label: String
    let value: String
    var busy = false
    /// A last-known value (not live) is drawn fainter.
    var live = true

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                // Fixed sizes: a row that would truncate falls back to the stacked form below.
                Label(label, systemImage: symbol).fixedSize()
                Spacer(minLength: 8)
                valueView.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(label, systemImage: symbol)
                valueView.padding(.leading, 4)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(L.staleAccessibility(live: live, hasValue: value != L.noReading && value != L.lockUnknown))
    }

    private var valueView: some View {
        HStack(spacing: 6) {
            if busy { ProgressView().controlSize(.small) }
            Text(value).foregroundStyle(live ? .secondary : .tertiary).monospacedDigit()
        }
    }
}
