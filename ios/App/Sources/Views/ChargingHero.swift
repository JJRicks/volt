// Look A's charging view, as Android's Home shows it while the scooter charges (DashboardScreen's ChargingHero, Widgets
// look): the charging pill (Charging, the limit, or slowed with its cause), the battery percent, the bar with the
// limit's marker, then Charging power and the charging time. With a limit the time tile holds two readings (to the
// limit and to 100%): a tap switches them, and the choice is kept for the scooter. What it says comes from VoltKit's
// ChargingDisplay; this only draws it. Shown only while the estimate says charging.

import SwiftUI
import VoltKit

struct ChargingHero: View {
    let display: ChargingDisplay
    let preferred: Int
    let switchTime: () -> Void
    /// Under the tiles: Keep the scooter on's line and suggestion (KeepOnHomeLines), as Android's rows hold them.
    var below: AnyView?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    /// The time tile's long-press note is showing (Android's tooltip on ChargeTimeTile: what TalkBack says for the time).
    @State private var showingTimeNote = false
    /// Clean's stage (the height between the pill and the tiles), the percentage, and the track's zone under it: with
    /// no charging picture the two are centred together in the stage (ChargingFit.noPhotoTop).
    @State private var stageHeight: CGFloat = 0
    @State private var percentHeight: CGFloat = 0
    @State private var underHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: VoltMetrics.cardGap) {
            pill
            // Clean's stage (DashboardScreen.ChargingHero, `clean`): it takes the top area's height the pill and the
            // tiles leave. With no charging picture (the iPhone has none yet), the percentage and the track are centred
            // together in it (ChargingHero.onMeasure, ChargingFit.noPhotoTop), never a band between them.
            VStack(spacing: 0) {
                Color.clear.frame(height: CGFloat(ChargingFit.noPhotoTop(Int(stageHeight.rounded(.down)),
                                                                          Int(percentHeight.rounded(.up)), Int(underHeight.rounded(.up)))))
                percent
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { percentHeight = $0 }
                VStack(spacing: 0) {
                    Color.clear.frame(height: VoltMetrics.cardGap)
                    ChargeTrack(level: display.level, limit: display.limit)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 4)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { underHeight = $0 }
                Spacer(minLength: 0)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { stageHeight = $0 }
            tiles.id("charging-tiles")
            if let below { below }
        }
        .id("charging")
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: pill

    private var pill: some View {
        // The narrow ladder: the longest words that fit on one line (ChargingPillStatus.pick); VoiceOver reads the full.
        ViewThatFits(in: .horizontal) {
            ForEach(Array(display.pillRungs.enumerated()), id: \.offset) { _, words in pillLine(words).fixedSize() }
            pillLine(display.pillRungs.last ?? "").fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.pillRungs.first ?? "")
    }

    private func pillLine(_ words: String) -> some View {
        Label {
            Text(words).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
        } icon: {
            Image(systemName: PillStyle.symbol(display.pill))
        }
        .font(VoltType.chargePill.font)
        .foregroundStyle(PillStyle.ink(display.pill, dark: scheme == .dark))
        .padding(.leading, VoltMetrics.chargePillPaddingStart).padding(.trailing, VoltMetrics.chargePillPaddingEnd)
        .padding(.vertical, VoltMetrics.chargePillPaddingVertical)
        .background(Capsule().fill(PillStyle.tint(display.pill, dark: scheme == .dark)))
    }

    // MARK: percent

    private var percent: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(display.level.map { String(Int64(($0 + 0.5).rounded(.down))) } ?? L.noReading)
                .font(VoltType.chargePercent.font)
                .monospacedDigit()
                .padding(.vertical, -6)
            if display.level != nil { Text("%").font(VoltType.chargePercentSign.font) }
        }
        .foregroundStyle(VoltPalette.text)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChargingText.heroCharge(display.level.map { String(Int64(($0 + 0.5).rounded(.down))) },
                                                    limit: display.limit.map { String(Int64(($0 + 0.5).rounded(.down))) }))
    }

    // MARK: tiles

    @ViewBuilder private var tiles: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: VoltMetrics.cardGap) { powerTile; timeTile }
                .fixedSize(horizontal: false, vertical: true)
        } else {
            // Tiles in a row share one height (a short "Estimating" never leaves its tile shorter than the power tile's).
            HStack(alignment: .top, spacing: VoltMetrics.cardGap) { powerTile; timeTile }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var powerTile: some View {
        HeroTile {
            Caption(full: ChargingText.chargingPower, compact: ChargingText.chargingPowerCompact)
            Text(display.watts ?? L.noReading)
                .font(VoltType.chargeTileValue.font)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(display.watts == nil ? VoltPalette.muted : VoltPalette.ok)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChargingText.chargingPower)
        .accessibilityValue(display.watts ?? L.noReading)
    }

    private var shown: Int { display.shownIndex(preferred: preferred) }

    private var timeTile: some View {
        let reading = display.readings[min(shown, display.readings.count - 1)]
        return HeroTile {
            HStack(alignment: .top, spacing: 6) {
                Caption(full: reading.labels[0], short: reading.labels[1], compact: reading.labels[2])
                Spacer(minLength: 0)
                if display.two { Dots(count: 2, current: shown).padding(.top, 8) }
            }
            HStack(alignment: .center, spacing: 8) {
                // A time takes its narrow rung only where the full one doesn't fit; a state steps down the same way.
                ViewThatFits(in: .horizontal) {
                    ForEach(Array(reading.valueRungs.enumerated()), id: \.offset) { _, text in value(text, muted: reading.muted).fixedSize() }
                    value(reading.valueRungs.last ?? reading.value, muted: reading.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let tag = reading.tag {
                    Text(tag)
                        .font(VoltType.tag.font)
                        .padding(.horizontal, VoltMetrics.tagPaddingHorizontal).padding(.vertical, VoltMetrics.tagPaddingVertical)
                        .background(Capsule().fill(PillStyle.tint(.slowed, dark: scheme == .dark)))
                        .foregroundStyle(PillStyle.ink(.slowed, dark: scheme == .dark))
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if display.two { withAnimation(.easeInOut(duration: 0.2)) { switchTime() } } }
        // Android's tooltip: a long press shows the time in full words, its state pill and the estimate's status.
        .onLongPressGesture { showingTimeNote = true }
        .popover(isPresented: $showingTimeNote, attachmentAnchor: .rect(.bounds), arrowEdge: .top) {
            // A fixed width so the popover sizes to the wrapped text's height; long words at the largest sizes scroll.
            ScrollView {
                Text(ChargingText.heroTime(reading.labels[0], reading.value, tag: reading.tag, status: reading.status))
                    .font(.subheadline)
                    .foregroundStyle(VoltPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 290, alignment: .leading)
                    .padding(16)
            }
            .clipped()
            .frame(idealWidth: 322, idealHeight: noteHeight(ChargingText.heroTime(reading.labels[0], reading.value, tag: reading.tag,
                                                                                    status: reading.status)))
            .presentationCompactAdaptation(.popover)
                .accessibilityIdentifier("charging-time-note")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChargingText.heroTime(reading.labels[0], reading.value, tag: reading.tag, status: reading.status))
        .accessibilityHint(display.two ? ChargingText.timeOther(display.readings[1 - min(shown, 1)].labels[0]) : "")
        .accessibilityAddTraits(display.two ? .isButton : [])
        // The Switch time action only where there are two readings to switch (Android adds it only when switchable()).
        .accessibilityActions {
            if display.two { Button(ChargingText.timeSwitch) { switchTime() } }
        }
        .accessibilityIdentifier("charging-time-tile")
        #if DEBUG
        .onAppear {
            // The render of the long-press note: -voltRender charging-mid-note.
            if RenderSetup.current?.screen == "charging-mid-note" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { showingTimeNote = true }
            }
        }
        #endif
    }

    /// The note's height: its wrapped text at 290 points, capped so it never covers the whole screen (it scrolls past that).
    private func noteHeight(_ text: String) -> CGFloat {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let box = (text as NSString).boundingRect(with: CGSize(width: 290, height: CGFloat.greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font], context: nil)
        return min(ceil(box.height) + 34, 260)
    }

    private func value(_ text: String, muted: Bool) -> some View {
        Text(text)
            .font((muted ? VoltType.chargeTileValueMuted : VoltType.chargeTileValue).font)
            .monospacedDigit()
            .foregroundStyle(muted ? VoltPalette.muted : VoltPalette.text)
    }
}

/// The two charging tiles' card (Android's InfoCell on the raised colour).
private struct HeroTile<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 4) { content }
            .padding(.horizontal, VoltMetrics.chargeTilePaddingHorizontal).padding(.vertical, VoltMetrics.chargeTilePaddingVertical)
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.chargeTileRadius, style: .continuous).fill(VoltPalette.surface))
    }
}

/// A tile's name, stepping down its ladder (full, short, compact) where the longer one doesn't fit on one line.
private struct Caption: View {
    let full: String
    var short: String? = nil
    let compact: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(full)
            if let short, short != full { line(short) }
            line(compact)
            Text(compact).fixedSize(horizontal: false, vertical: true)
        }
        .font(VoltType.chargeTileLabel.font)
        .foregroundStyle(VoltPalette.muted)
    }
    private func line(_ s: String) -> some View { Text(s).lineLimit(1).fixedSize() }
}

/// The time tile's two dots: which reading is shown.
private struct Dots: View {
    let count: Int
    let current: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                Circle().fill(i == current ? VoltPalette.text : VoltPalette.muted.opacity(0.5)).frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The charging bar: the level in the accent, a marker at the scooter's limit (Android's ChargeTrack).
struct ChargeTrack: View {
    let level: Double?
    let limit: Double?
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(VoltPalette.track).frame(height: VoltMetrics.chargeTrack)
                Capsule().fill(VoltPalette.accent).frame(width: max(0, min(1, (level ?? 0) / 100)) * w, height: VoltMetrics.chargeTrack)
                if let limit {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(VoltPalette.text)
                        .frame(width: VoltMetrics.chargeMarkWidth, height: VoltMetrics.chargeMarkHeight)
                        .offset(x: max(0, min(1, limit / 100)) * w - VoltMetrics.chargeMarkWidth / 2)
                }
            }
            .frame(height: VoltMetrics.chargeMarkHeight)
        }
        .frame(height: VoltMetrics.chargeMarkHeight)
        .accessibilityHidden(true)
    }
}

/// ChargingPillStatus's colours: the accent tint while charging (and to the limit), red-orange hot, blue cold, amber
/// slowed for no named reason, each ink 4.5:1 or more on its tint.
enum PillStyle {
    static func symbol(_ kind: ChargingPillKind) -> String {
        switch kind {
        case .charging, .limit: return "bolt"
        case .hot: return "thermometer.high"
        case .cold: return "snowflake"
        case .slowed: return "gauge.with.dots.needle.0percent"
        }
    }

    static func ink(_ kind: ChargingPillKind, dark: Bool) -> Color {
        switch kind {
        case .charging, .limit: return VoltPalette.accentText
        case .hot: return Color(UIColor(hex: dark ? 0xFF9473 : 0xAE3A12))
        case .cold: return Color(UIColor(hex: dark ? 0x8FC2FF : 0x245C9C))
        case .slowed: return Color(UIColor(hex: dark ? 0xE8A23A : 0x8A5208))
        }
    }

    /// The tint: the base at Android's alpha (dark 34, light 24 of 255).
    static func tint(_ kind: ChargingPillKind, dark: Bool) -> Color {
        let alpha = (dark ? 34.0 : 24.0) / 255
        switch kind {
        case .charging, .limit: return VoltPalette.accent.opacity(alpha)
        case .hot: return Color(UIColor(hex: dark ? 0xF0603A : 0xD2461C)).opacity(alpha)
        case .cold: return Color(UIColor(hex: dark ? 0x8FC2FF : 0x2F6DB5)).opacity(alpha)
        case .slowed: return Color(UIColor(hex: dark ? 0xE8A23A : 0xA8650F)).opacity(alpha)
        }
    }
}
