// Look A, "Volt": close to the Android app's Home (its tiles, colours, Saira type and spacing; references in the
// 2.0.7 dashboard validation renders). Readings dim while the scooter isn't live, as Android's do.

import SwiftUI
import VoltKit

struct VoltDashboard: View {
    let state: DashboardState
    let retry: () -> Void
    let exitSimulation: () -> Void
    var switchChargeTime: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: Int { typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : 3 }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if state.isSimulated { SimulationBanner(exit: exitSimulation) }
                header
                if state.busy || state.stoppedReason != nil { statusTile }
                if let charging = state.charging {
                    ChargingHero(display: charging, preferred: state.chargeTimePreferred, switchTime: switchChargeTime)
                }
                batteryTile
                lockTile
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: columns),
                          alignment: .leading, spacing: 12) {
                    SmallTile(symbol: "bolt", label: L.voltageShort, value: ValueText(state.r.voltage))
                    SmallTile(symbol: "arrow.up.arrow.down", label: L.currentShort, value: ValueText(state.r.current),
                              note: state.directionNote)
                    SmallTile(symbol: "gauge.with.dots.needle.33percent", label: L.powerShort, value: ValueText(state.r.power),
                              note: state.directionNote)
                    SmallTile(symbol: "speedometer", label: L.speed, value: ValueText(state.r.speed))
                    SmallTile(symbol: "thermometer.medium", label: L.temperature, value: ValueText(state.r.temperature))
                    SmallTile(symbol: state.r.charging == true ? "bolt.batteryblock.fill" : "bolt.batteryblock",
                              label: L.charging, value: ValueText(text: state.chargingText, live: state.r.charging != nil), isText: true)
                }
                moreReadings
                Text(L.readOnlyNote)
                    .font(Saira.font(.regular, 14, relativeTo: .footnote))
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        #if DEBUG
        // Renders only (-voltScroll charging | charging-tiles): scroll the charging view into sight at large text.
        .onChange(of: state.charging != nil, initial: true) { _, charging in
            guard charging, let anchor = UserDefaults.standard.string(forKey: "voltScroll"), !anchor.isEmpty else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(anchor, anchor: .top) }
        }
        #endif
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(VoltPalette.background, for: .navigationBar)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(state.live ? VoltPalette.ok : VoltPalette.muted).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(state.live ? state.status + " · " + state.ownerCheck : state.statusLine)
            }
            .font(Saira.font(.regular, 15, relativeTo: .subheadline))
            .foregroundStyle(VoltPalette.muted)
            Text(state.title)
                .font(Saira.font(.bold, 30, relativeTo: .largeTitle))
                .foregroundStyle(VoltPalette.text)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }

    private var statusTile: some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if state.busy { ProgressView() }
                    Text(state.stoppedReason ?? state.status)
                        .font(Saira.font(.semibold, 18, relativeTo: .headline))
                        .foregroundStyle(state.stoppedReason == nil ? VoltPalette.text : VoltPalette.accentText)
                }
                if state.stoppedReason != nil {
                    Button(action: retry) {
                        Text(L.tryAgain)
                            .font(Saira.font(.semibold, 17, relativeTo: .body))
                            .padding(.horizontal, 18).padding(.vertical, 8)
                            .background(Capsule().fill(VoltPalette.accent))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private var batteryTile: some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        batteryLabel
                        Spacer()
                        chargingPill
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        batteryLabel
                        chargingPill
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(state.batteryText)
                        .font(Saira.font(.bold, 84, relativeTo: .largeTitle))
                        .monospacedDigit()
                        // Saira's line box is tall: pull the hero's empty space in a little.
                        .padding(.vertical, -8)
                    if state.r.batteryPercent != nil {
                        Text("%").font(Saira.font(.semibold, 34, relativeTo: .title))
                    }
                }
                .foregroundStyle(state.r.batteryLive ? VoltPalette.text : VoltPalette.muted)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .accessibilityElement(children: .combine)
                .accessibilityValue(L.staleAccessibility(live: state.r.batteryLive, hasValue: state.r.batteryPercent != nil))
                if let line = state.rangeLine {
                    // The range estimate ages by its own rule too: a stale one is fainter and read as last known.
                    Text(line)
                        .font(Saira.font(.regular, 20, relativeTo: .title3))
                        .foregroundStyle(state.r.range.live ? VoltPalette.muted : VoltPalette.stale)
                        .accessibilityValue(state.r.range.live ? "" : L.lastKnown)
                }
                ChargeBar(fraction: Double(state.r.batteryPercent ?? 0) / 100, charging: state.r.charging == true)
                    .padding(.vertical, 6)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        Pair(label: L.odometer, value: ValueText(state.r.odometer)).frame(maxWidth: .infinity, alignment: .leading)
                        Pair(label: L.driveMode, value: modeValue, accent: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Pair(label: L.odometer, value: ValueText(state.r.odometer))
                        Pair(label: L.driveMode, value: modeValue, accent: true)
                    }
                }
            }
        }
    }

    private var modeValue: ValueText { ValueText(text: state.r.driveMode ?? L.noReading, live: state.r.driveModeLive) }

    private var batteryLabel: some View {
        Text(L.battery)
            .font(Saira.font(.medium, 17, relativeTo: .headline))
            .foregroundStyle(VoltPalette.muted)
            .fixedSize()
    }

    @ViewBuilder private var chargingPill: some View {
        if state.r.charging == true {
            Label(L.charging, systemImage: "bolt.fill")
                .font(Saira.font(.semibold, 15, relativeTo: .subheadline))
                .fixedSize()
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                .foregroundStyle(VoltPalette.accentText)
        }
    }

    private var lockTile: some View {
        VoltTile(padding: 12) {
            HStack(spacing: 14) {
                Image(systemName: state.lockSymbol)
                    .font(.title3)
                    .foregroundStyle(VoltPalette.text)
                    .frame(width: 48, height: 48)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.raised))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(L.lock)
                        .font(Saira.font(.regular, 14, relativeTo: .footnote))
                        .foregroundStyle(VoltPalette.muted)
                    // The last lock state stays visible but muted once it isn't live: never shown as current.
                    Text(state.lockText)
                        .font(Saira.font(.semibold, 22, relativeTo: .title3))
                        .foregroundStyle(state.r.lockLive ? VoltPalette.text : VoltPalette.muted)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(L.staleAccessibility(live: state.r.lockLive, hasValue: state.r.lock != .unknown))
        }
    }

    private var moreReadings: some View {
        NavigationLink(value: Route.moreReadings) {
            VoltTile(padding: 12) {
                HStack(spacing: 14) {
                    Image(systemName: "list.bullet")
                        .font(.title3)
                        .foregroundStyle(VoltPalette.accentText)
                        .frame(width: 48, height: 48)
                        .background(Circle().fill(VoltPalette.raised))
                        .accessibilityHidden(true)
                    Text(L.moreReadings)
                        .font(Saira.font(.semibold, 20, relativeTo: .title3))
                        .foregroundStyle(VoltPalette.text)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct VoltTile<Content: View>: View {
    var padding: CGFloat = 20
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(VoltPalette.surface))
    }
}

private struct Pair: View {
    let label: String
    let value: ValueText
    var accent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                .foregroundStyle(VoltPalette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value.number).font(Saira.font(.bold, 28, relativeTo: .title)).monospacedDigit()
                if !value.unit.isEmpty { Text(value.unit).font(Saira.font(.semibold, 15, relativeTo: .subheadline)) }
            }
            .foregroundStyle(!value.live ? VoltPalette.muted
                             : accent && value.number != L.noReading ? VoltPalette.accentText : VoltPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(value.accessibilityValue ?? "")
    }
}

private struct SmallTile: View {
    @ScaledMetric(relativeTo: .title3) private var iconHeight: CGFloat = 28
    let symbol: String
    let label: String
    let value: ValueText
    /// A small line under the value (current and power: "direction unknown").
    var note: String? = nil
    /// A word (Charging), not a number with a unit.
    var isText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(VoltPalette.accentText)
                .frame(height: iconHeight, alignment: .leading)
                .accessibilityHidden(true)
            Text(label)
                .font(Saira.font(.regular, 15, relativeTo: .subheadline))
                .foregroundStyle(VoltPalette.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if isText {
                Text(value.number)
                    .font(Saira.font(.semibold, 17, relativeTo: .body))
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value.number).font(Saira.font(.bold, 24, relativeTo: .title2)).monospacedDigit()
                    Text(value.unit).font(Saira.font(.semibold, 13, relativeTo: .footnote))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
            }
            if let note {
                Text(note)
                    .font(Saira.font(.regular, 13, relativeTo: .caption))
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 0, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .combine)
        .accessibilityValue(value.accessibilityValue ?? "")
    }
}

private struct ChargeBar: View {
    let fraction: Double
    let charging: Bool

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.track)
                Capsule().fill(VoltPalette.accent)
                    .frame(width: max(0, min(1, fraction)) * g.size.width)
            }
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}
