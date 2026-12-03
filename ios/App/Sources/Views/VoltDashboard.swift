// Look A, "Volt": close to the Android app's Home (its tiles, colours, Saira type and spacing; references in the
// 2.0.7 dashboard validation renders). Readings dim while the scooter isn't live, as Android's do.

import SwiftUI
import VoltKit

struct VoltDashboard: View {
    let state: DashboardState
    let retry: () -> Void
    let exitSimulation: () -> Void
    /// Lock (true) or unlock (false), through ScooterConnection.lock.
    var lock: (Bool) -> Void = { _ in }
    var switchChargeTime: () -> Void = {}
    /// The lock card's Cancel while connecting (Android's busy connection action).
    var cancel: (() -> Void)? = nil
    /// Closes the held note (a refused key's), which stays through the automatic reconnect until then.
    var dismissNote: () -> Void = {}
    /// Home's header (CleanHomeScreen): the name switches scooter (My scooters), the gear opens Settings.
    var openScooters: (() -> Void)? = nil
    var openSettings: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    static let lockBarID = "lock-bar"
    private var columns: Int { typeSize.isAccessibilitySize ? 1 : typeSize >= .xxLarge ? 2 : 3 }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                if state.isSimulated { SimulationBanner(exit: exitSimulation) }
                header
                if state.charging == nil { HomeRecordingMoment() }
                if state.busy || state.stoppedReason != nil || state.bluetooth != nil { statusTile }
                if let note = state.heldNote { noteTile(note) }
                if let charging = state.charging {
                    ChargingHero(display: charging, preferred: state.chargeTimePreferred, switchTime: switchChargeTime)
                }
                batteryTile
                LockBarView(bar: state.controls.lock, connect: state.canConnect ? retry : nil, connectTitle: state.connectTitle, toggle: lock,
                            cancel: state.busy && !state.isSimulated ? cancel : nil)
                    .id(VoltDashboard.lockBarID)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: VoltMetrics.cardGap, alignment: .top), count: columns),
                          alignment: .leading, spacing: VoltMetrics.cardGap) {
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
                .id("reading-tiles") // renders: -voltScroll reading-tiles
                linkTile(L.ridePage, symbol: "point.topleft.down.to.point.bottomright.curvepath", route: .ride)
                linkTile(L.batteryTitle, symbol: "battery.75percent", route: .battery)
                linkTile(L.controlsTitle, symbol: "cellularbars", route: .controls)
                ServiceHomeTile()
                moreReadings
            }
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.bottom, 24)
            #if DEBUG
            .onAppear {
                // Renders of the lock bar (and of the Bluetooth states' lock card with -voltScrollLock YES): bring it on screen
                // once the readings (and the charging view above it) are in.
                if let screen = RenderSetup.current?.screen,
                   screen.hasPrefix("lock-") || (screen.hasPrefix("bluetooth-") && UserDefaults.standard.bool(forKey: "voltScrollLock")) {
                    for delay in [1.5, 3.0, 5.0, 7.5, 8.6] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo(VoltDashboard.lockBarID, anchor: .center) }
                    }
                }
            }
            #endif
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
            .font(VoltType.homeStatus.font)
            .foregroundStyle(VoltPalette.muted)
            HStack(alignment: .center, spacing: 8) {
                if let openScooters {
                    Button(action: openScooters) { name.frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight, alignment: .leading).contentShape(Rectangle()) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L.switchScooterDescription(state.title))
                } else {
                    name.frame(maxWidth: .infinity, alignment: .leading)
                }
                // Android's search button sits before the gear; the iPhone has no Search page yet (nav-STATE.md).
                if let openSettings {
                    Button(action: openSettings) {
                        // A fixed-size icon in its 48 pt target, as Android's header buttons (they don't grow with text).
                        Image(systemName: "gearshape")
                            .font(.system(size: 20, weight: .regular))
                            .foregroundStyle(VoltPalette.text)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(VoltPalette.surface))
                            .frame(width: 48, height: 48)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.settings)
                }
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 4)
    }

    private var name: some View {
        Text(state.title)
            .font(VoltType.homeName.font)
            .foregroundStyle(VoltPalette.text)
            .accessibilityAddTraits(.isHeader)
    }

    private var statusTile: some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    if state.busy { ProgressView() }
                    Text(state.stoppedReason ?? state.bluetoothReason ?? state.status)
                        .font(VoltType.cardHeading.font)
                        .foregroundStyle(state.stoppedReason == nil && state.bluetooth == nil ? VoltPalette.text : VoltPalette.accentText)
                }
                if state.stoppedReason != nil {
                    Button(action: retry) {
                        Text(L.tryAgain)
                            .font(VoltType.button.font)
                            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal).padding(.vertical, VoltMetrics.buttonPaddingVertical)
                            .frame(minHeight: VoltMetrics.minTap)
                            .background(Capsule().fill(VoltPalette.accent))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    private func noteTile(_ note: String) -> some View {
        VoltTile {
            VStack(alignment: .leading, spacing: 10) {
                Text(note)
                    .font(VoltType.cardHeading.font)
                    .foregroundStyle(VoltPalette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: dismissNote) {
                    Text(L.dismiss)
                        .font(VoltType.button.font)
                        .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal).padding(.vertical, VoltMetrics.buttonPaddingVertical)
                        .background(Capsule().fill(VoltPalette.raised))
                        .overlay(Capsule().strokeBorder(VoltPalette.outline, lineWidth: 1))
                        .foregroundStyle(VoltPalette.text)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var batteryTile: some View {
        VoltTile {
            // DashboardScreen.OverviewCard (:5108-5150): caption, percentage and range line stacked, the 8 dp bar 12 dp
            // under them, the readings 12 dp under the bar.
            VStack(alignment: .leading, spacing: 0) {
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
                        .font(VoltType.heroPercent.font)
                        .monospacedDigit()
                        // Saira's line box is tall: pull the hero's empty space in a little.
                        .padding(.vertical, -6)
                    if state.r.batteryPercent != nil {
                        Text("%").font(VoltType.heroPercentSign.font)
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
                        .font(VoltType.rangeLine.font)
                        .foregroundStyle(state.r.range.live ? VoltPalette.muted : VoltPalette.stale(drawing: VoltType.rangeLine, at: typeSize))
                        .accessibilityValue(state.r.range.live ? "" : L.lastKnown)
                }
                ChargeBar(fraction: Double(state.r.batteryPercent ?? 0) / 100, charging: state.r.charging == true)
                    .padding(.top, VoltMetrics.batteryBarAbove)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        Pair(label: L.odometer, value: ValueText(state.r.odometer)).frame(maxWidth: .infinity, alignment: .leading)
                        Pair(label: L.driveMode, value: modeValue, accent: true).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Pair(label: L.odometer, value: ValueText(state.r.odometer))
                        Pair(label: L.driveMode, value: modeValue, accent: true)
                    }
                }
                .padding(.top, VoltMetrics.batteryBarAbove)
            }
        }
    }

    private var modeValue: ValueText { ValueText(text: state.r.driveMode ?? L.noReading, live: state.r.driveModeLive) }

    private var batteryLabel: some View {
        Text(L.battery)
            .font(VoltType.cardCaption.font)
            .foregroundStyle(VoltPalette.muted)
            .fixedSize()
    }

    @ViewBuilder private var chargingPill: some View {
        if state.r.charging == true {
            Label(L.charging, systemImage: "bolt.fill")
                .font(VoltType.chargePill.font)
                .fixedSize()
                .padding(.leading, VoltMetrics.chargePillPaddingStart).padding(.trailing, VoltMetrics.chargePillPaddingEnd)
                .padding(.vertical, VoltMetrics.chargePillPaddingVertical)
                .background(Capsule().fill(VoltPalette.accent.opacity(0.14)))
                .foregroundStyle(VoltPalette.accentText)
        }
    }

    private var moreReadings: some View { linkTile(L.moreReadings, symbol: "list.bullet", route: .moreReadings) }

    private func linkTile(_ title: String, symbol: String, route: Route) -> some View {
        NavigationLink(value: route) {
            // Ui.settingRow in a card (Ui.java:653-668): the icon square, the 15 sp name, a 15 dp chevron, 56 dp tall.
            VoltTile(padding: 0) {
                HStack(spacing: VoltMetrics.rowIconGap) {
                    VoltIconSquare(symbol: symbol)
                    Text(title)
                        .font(VoltType.rowTitle.font)
                        .foregroundStyle(VoltPalette.text)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .voltSymbol(13, weight: .semibold)
                        .foregroundStyle(VoltPalette.muted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, VoltMetrics.cardPadding)
                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                .frame(minHeight: VoltMetrics.rowMinHeight)
            }
        }
        .buttonStyle(.plain)
    }
}

struct VoltTile<Content: View>: View {
    var padding: CGFloat = VoltMetrics.cardPadding
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
    }
}

private struct Pair: View {
    let label: String
    let value: ValueText
    var accent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label)
                .font(VoltType.readingLabel.font)
                .foregroundStyle(VoltPalette.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value.number).font(VoltType.readingValue.font).monospacedDigit()
                if !value.unit.isEmpty { Text(value.unit).font(VoltType.unit(of: VoltType.readingValue).font) }
            }
            .foregroundStyle(!value.live ? VoltPalette.muted
                             : accent && value.number != L.noReading ? VoltPalette.accentText : VoltPalette.text)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            // Both units: the metric reading on its own line under the imperial one, its unit small too.
            if let second = value.secondary {
                SecondaryReading(value: second, size: VoltType.secondaryReading.size, unitSize: VoltType.unit(of: VoltType.secondaryReading).size)
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(value.accessibilityValue ?? "")
    }
}

/// With both units, the metric reading under the imperial one: its number, and its unit drawn small.
private struct SecondaryReading: View {
    let value: ShownValue
    let size: CGFloat
    let unitSize: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            // Through VoltTypeSpec, so Volt's own text size reaches the second line as it does the first.
            Text(value.number).font(VoltTypeSpec(.bold, size, .title3).font).monospacedDigit()
            if !value.unit.isEmpty { Text(value.unit).font(VoltTypeSpec(.semibold, unitSize, .caption).font) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

private struct SmallTile: View {
    @ScaledMetric(relativeTo: .subheadline) private var iconHeight: CGFloat = VoltMetrics.tileIcon
    let symbol: String
    let label: String
    let value: ValueText
    /// A small line under the value (current and power: "direction unknown").
    var note: String? = nil
    /// A word (Charging), not a number with a unit.
    var isText = false

    var body: some View {
        // DashboardScreen.ReadingTiles (:5486-5540): an 18 dp icon, the name 6 dp under it, the value 2 dp under that.
        VStack(alignment: .leading, spacing: 2) {
            Image(systemName: symbol)
                .voltSymbol(VoltMetrics.tileIcon, relativeTo: .subheadline)
                .foregroundStyle(VoltPalette.accentText)
                .frame(height: iconHeight, alignment: .leading)
                .padding(.bottom, VoltMetrics.tileIconGap - 2)
                .accessibilityHidden(true)
            Text(label)
                .font(VoltType.readingLabel.font)
                .foregroundStyle(VoltPalette.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if isText {
                Text(value.number)
                    .font(VoltType.tileWord.font)
                    .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value.number).font(VoltType.tileValue.font).monospacedDigit()
                    Text(value.unit).font(VoltType.unit(of: VoltType.tileValue).font)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                // Both units: imperial, then metric on a second line, each with its unit small (never cut to one line).
                if let second = value.secondary {
                    SecondaryReading(value: second, size: VoltType.secondaryTileReading.size,
                                     unitSize: VoltType.unit(of: VoltType.secondaryTileReading).size)
                        .foregroundStyle(value.live ? VoltPalette.text : VoltPalette.muted)
                }
            }
            if let note {
                Text(note)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, VoltMetrics.tilePaddingHorizontal)
        .padding(.vertical, VoltMetrics.tilePaddingVertical)
        .frame(maxWidth: .infinity, minHeight: 0, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.tileRadius, style: .continuous).fill(VoltPalette.surface))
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
        .frame(height: VoltMetrics.batteryBar)
        .accessibilityHidden(true)
    }
}
