// The Line and Star lights pages' choices on their rows (MainActivity.ControlRow's inline choices): a pattern is a
// segmented selector under its name (Android's SegmentedSelector with wrapping choices), a colour is a set of 48 dp
// swatches beside its name, the chosen one ringed; another model's extra colours put the swatches on their own
// full-width line. A tap goes through the same caution and gated change as every row (ControlTaps.pick); a switched-off
// scooter's row says why instead (offWords). The readback owns what's shown chosen.

import SwiftUI
import VoltKit

/// An inline row's name, failure pill and spinner, and its sub-line.
private struct InlineHeading: View {
    let row: ControlPanel.Row
    let look: InlineLook
    var trailing: AnyView? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(row.rowName)
                    .font(VoltType.rowTitle.font)
                    .foregroundStyle(look.usable ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                InlineStatus(row: row)
                if let trailing { trailing }
            }
            if let sub = look.sub {
                Text(sub)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("scooter-inline-sub-" + row.key)
            }
        }
    }
}

/// The row's change feedback, as ControlRowView's: success on a confirmed change, a warning when a failure pill appears.
private struct InlineFeedback: ViewModifier {
    let row: ControlPanel.Row
    func body(content: Content) -> some View {
        content
            .voltSensoryFeedback(.success, trigger: row.confirmations)
            .voltSensoryFeedback(.warning, trigger: row.chip) { old, new in new != nil && new != old }
    }
}

/// A Line or Star lights pattern: its name (no icon square), then the choices.
struct InlinePatternRow: View {
    let row: ControlPanel.Row
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @State private var asking: ControlAsk?

    var body: some View {
        let look = InlineLook(row)
        VStack(alignment: .leading, spacing: 0) {
            InlineHeading(row: row, look: look)
                .padding(.horizontal, 2)
                .frame(minHeight: 40 - 10, alignment: .leading)
                .padding(.top, 10)
            // Firmware readback owns the selected value, including while a write is pending.
            VoltSegmentedChoices(title: row.label, labels: row.options.map(\.label),
                                 selected: row.options.firstIndex { $0.value == row.current },
                                 values: row.options.map { InlineLook.spokenValue(row, $0) }, voiceOver: .choices) { index in
                InlineChoice.choose(row, row.options[index].value, connection: connection, model: model) { asking = $0 }
            }
            .disabled(!look.tappable)
            .opacity(look.choicesOpacity)
            .padding(.top, 6).padding(.bottom, 8)
            .accessibilityIdentifier("scooter-selector-" + row.key)
        }
        .opacity(look.lineDimmed ? 0.45 : 1)
        .modifier(InlineFeedback(row: row))
        .controlCaution($asking, connection: connection) { _, request in InlineChoice.say(request, model) }
    }
}

/// A Line or Star lights colour: its name, then its swatches beside it (or on their own line when another model offers
/// more colours than the UT5 MAX's two).
struct InlineColorRow: View {
    let row: ControlPanel.Row
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @State private var asking: ControlAsk?

    var body: some View {
        let look = InlineLook(row)
        let wide = row.options.count > (ScooterCommands.feature(row.key)?.options.count ?? 2)
        VStack(alignment: .leading, spacing: 0) {
            InlineHeading(row: row, look: look, trailing: wide ? nil : AnyView(swatches(wide: false, look)))
                .padding(.horizontal, 2)
                .padding(.vertical, VoltMetrics.rowPaddingVertical)
                .frame(minHeight: VoltMetrics.rowMinHeight)
            if wide { swatches(wide: true, look).padding(.bottom, 6) }
        }
        .opacity(look.lineDimmed ? 0.45 : 1)
        .modifier(InlineFeedback(row: row))
        .controlCaution($asking, connection: connection) { _, request in InlineChoice.say(request, model) }
    }

    private func swatches(wide: Bool, _ look: InlineLook) -> some View {
        HStack(spacing: 0) {
            ForEach(row.options) { option in
                Button { InlineChoice.choose(row, option.value, connection: connection, model: model) { asking = $0 } } label: {
                    ColorSwatch(swatch: ControlRowWords.swatch(option.english), on: option.value == row.current)
                        .frame(width: wide ? nil : 48, height: 48)
                        .frame(maxWidth: wide ? .infinity : nil)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.voltRow)
                // MainActivity: main_swatch_description ("Color Red"), a radio button that is checked when chosen.
                .accessibilityLabel(TextCatalog.string("main_swatch_description", row.rowName, option.label))
                .accessibilityValue(InlineLook.spokenValue(row, option))
                .accessibilityAddTraits(option.value == row.current ? [.isSelected, .isButton] : .isButton)
                .accessibilityIdentifier("scooter-swatch-\(row.key)-\(option.value)")
            }
        }
        .disabled(!look.tappable)
        .opacity(look.choicesOpacity)
    }
}

/// MainActivity.Swatch: a 10 dp disc in the lamp's colour (a colour wheel for Rainbow), ringed at 14 dp (2 dp, the text
/// colour) when chosen.
struct ColorSwatch: View {
    let swatch: ControlRowWords.Swatch
    let on: Bool

    var body: some View {
        ZStack {
            disc.frame(width: 20, height: 20)
            if on { Circle().strokeBorder(VoltPalette.text, lineWidth: 2).frame(width: 30, height: 30) }
        }
    }

    @ViewBuilder private var disc: some View {
        switch swatch {
        case .rainbow:
            Circle().fill(AngularGradient(colors: [0xE5484D, 0xF5B83D, 0x3DBE6B, 0x3D6BE0, 0x8E5BD0, 0xE5484D].map { Color(uiColor: UIColor(hex: $0)) },
                                          center: .center))
        default:
            Circle().fill(ColorSwatch.color(swatch))
        }
    }

    /// MainActivity.swatchColor.
    static func color(_ swatch: ControlRowWords.Swatch) -> Color {
        switch swatch {
        case .accent: return VoltPalette.accent
        case .blue: return RideColors.blue
        case .deepBlue: return Color(uiColor: UIColor(hex: 0x3D6BE0))
        case .ok: return VoltPalette.ok
        case .purple: return Color(uiColor: UIColor(hex: 0x8E5BD0))
        case .rainbow, .muted: return VoltPalette.muted
        }
    }
}

/// An inline row's failure pill and spinner (the same slots as ControlRowView's).
private struct InlineStatus: View {
    let row: ControlPanel.Row
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let chip = row.chip {
            Text(chip)
                .font(VoltType.failureChip.font)
                .lineLimit(1)
                .foregroundStyle(ControlColors.danger)
                .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 3)
                .background(Capsule().fill(ControlColors.danger.opacity(scheme == .dark ? 40.0 / 255 : 28.0 / 255)))
        }
        if row.waiting {
            ProgressView().controlSize(.small).tint(VoltPalette.accent).frame(width: 20, height: 20).accessibilityHidden(true)
        }
    }
}

@MainActor
enum InlineChoice {
    /// MainActivity.chooseInline: a switched-off scooter's row says why; the value already shown sends nothing; else the
    /// caution first where the official app asks, then the gated change.
    static func choose(_ row: ControlPanel.Row, _ value: Int, connection: ScooterConnection, model: AppModel, ask: (ControlAsk) -> Void) {
        if let words = row.offWords { model.rides.notify(words); return }
        guard row.enabled, row.current != value else { return }
        // SegmentedSelector and the swatches tick on a new choice (Haptics.tick), as the choice sheet did.
        VoltHaptics.tick()
        ControlTaps.pick(connection, row, value, ask: ask) { say($0, model) }
    }

    static func say(_ request: ChangeRequest, _ model: AppModel) {
        if let words = ControlPanel.tapWords(request) { model.rides.notify(words) }
    }
}

/// Android's SegmentedSelector with wrapping choices (setWrapChoices): one rounded track (the page colour in dark, raised
/// in light, an outline, 14 dp corners, 4 dp inside) holding the choices (13 sp bold, 48 dp at least, 12 / 10 dp inside),
/// the chosen one on an accent pill in white that slides to a new choice (190 ms, STANDARD; at once with Reduce Motion,
/// as Ui.motionEnabled). Every choice on one row while they fit (sharing the width), else rows of equal columns
/// (SelectorWrap: as many as fit), never a word cut; one choice a row lets its words wrap between words.
///
/// VoiceOver: `.picker` reads it as the iOS picker it stands for (the segmented Picker as its accessibility
/// representation: the title, each choice, which is selected and where it sits); `.choices` keeps one button per choice
/// spoken as "Pattern: Breathing" with its own value, for the scooter's rows whose every tap must reach `choose` (a
/// refused row says why on the chosen choice too) and whose choices carry a remembered value.
struct VoltSegmentedChoices: View {
    enum VoiceOver { case picker, choices }

    let title: String
    let labels: [String]
    /// The chosen index, or nil for an unreported value (no choice shown chosen).
    let selected: Int?
    /// Each choice's VoiceOver value ("" for none): a remembered value is said as last known (`.choices` only).
    var values: [String] = []
    var voiceOver: VoiceOver = .picker
    let choose: (Int) -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pill

    /// SegmentedSelector.updateSelection's slide: 190 ms on PathInterpolator(.2, 0, 0, 1).
    static let slideSeconds: Double = 0.19
    static let slide: Animation = .timingCurve(0.2, 0, 0, 1, duration: slideSeconds)
    /// The track's corners and inside padding, and each choice's least size (SegmentedSelector.Track).
    static let corner: CGFloat = 14
    static let inset: CGFloat = 4
    static let choiceMin: CGFloat = 48

    var body: some View {
        let track = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        let fitted = ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: labels.count, through: 1, by: -1)), id: \.self) { columns in grid(columns) }
        }
        .padding(Self.inset)
        .background(track.fill(scheme == .dark ? VoltPalette.background : VoltPalette.raised))
        .overlay(track.strokeBorder(VoltPalette.outline, lineWidth: 1))
        // The pill slides with any change of the chosen value: a tap, or a readback that moves it.
        .animation(VoltMotion.animation(Self.slide, reduce: reduceMotion), value: selected)
        switch voiceOver {
        case .choices: fitted
        case .picker: fitted.accessibilityRepresentation { picker }
        }
    }

    /// What VoiceOver reads: the segmented Picker the selector stands for. A pick goes through `choose`, as a tap does.
    private var picker: some View {
        let binding = Binding<Int>(get: { selected ?? -1 }, set: { if $0 >= 0 { choose($0) } })
        return Picker(title, selection: binding) {
            ForEach(labels.indices, id: \.self) { Text(labels[$0]).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    /// The choices in rows of `columns`, each row sharing the track's width.
    private func grid(_ columns: Int) -> some View {
        let rows = stride(from: 0, to: labels.count, by: columns).map { Array($0..<min($0 + columns, labels.count)) }
        return VStack(spacing: 0) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 0) { ForEach(row, id: \.self) { chip($0, alone: columns == 1) } }
            }
        }
    }

    private func chip(_ i: Int, alone: Bool) -> some View {
        let on = i == selected
        return Button { choose(i) } label: {
            words(labels[i], alone: alone)
                .font(VoltType.segmentChoice.font)
                .foregroundStyle(on ? Color.white : VoltPalette.text)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: Self.choiceMin)
                .frame(minWidth: Self.choiceMin)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: Self.corner, style: .continuous).fill(VoltPalette.accent)
                            .matchedGeometryEffect(id: "pill", in: pill)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(TextCatalog.string("ui_selector_choice", title, labels[i]))
        .accessibilityValue(i < values.count ? values[i] : "")
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
    }

    /// One line at its own width; alone on its row (the last step of the ladder) the words may wrap between words.
    @ViewBuilder private func words(_ label: String, alone: Bool) -> some View {
        if alone {
            WholeWordText(text: label, alignment: .center)
        } else {
            Text(label).lineLimit(1).fixedSize()
        }
    }
}

extension VoltType {
    /// SegmentedSelector's choices: 13 sp bold.
    static let segmentChoice = VoltTypeSpec(.bold, 13, .subheadline)
}

/// Lights & sound's read-only first row (MainActivity: the headlight SettingLine): "Headlight · Power button", spoken as
/// "Headlight, switched with the scooter's power button".
struct HeadlightInfoRow: View {
    var body: some View {
        let title = Text(TextCatalog.string("main_row_headlight")).font(VoltType.rowTitle.font).foregroundStyle(VoltPalette.text)
        let value = Text(TextCatalog.string("main_row_headlight_value")).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
        HStack(spacing: VoltMetrics.rowIconGap) {
            VoltIconSquare(symbol: ControlIcons.symbol("headlight"))
            // MainActivity.SettingLine: the value beside the name while both fit on the line (10 dp apart), else under
            // it, so neither breaks a word.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    title.lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    value.lineLimit(1).fixedSize()
                }
                VStack(alignment: .leading, spacing: 3) {
                    WholeWordText(text: TextCatalog.string("main_row_headlight")).font(VoltType.rowTitle.font).foregroundStyle(VoltPalette.text)
                    WholeWordText(text: TextCatalog.string("main_row_headlight_value")).font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(minHeight: VoltMetrics.rowMinHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TextCatalog.string("main_row_headlight_description"))
        .accessibilityIdentifier("scooter-headlight-info")
    }
}

/// The Scooter clock row (MainActivity's clockLine): its name, a spinner while a sync waits, the Sync pill (live while
/// the clock decision is available or held back only by riding, the gate then saying why), and the value: "Sent 3:05 PM"
/// after the scooter acknowledged a sync (no clock readback exists), else a failure's short words in the danger colour.
/// At the largest text the pill goes under the name.
struct ClockSyncRow: View {
    let clock: ControlPanel.ClockRow
    @ObservedObject var connection: ScooterConnection
    @EnvironmentObject private var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                  : AnyLayout(HStackLayout(spacing: VoltMetrics.rowIconGap))
        layout {
            HStack(spacing: VoltMetrics.rowIconGap) {
                if !typeSize.isAccessibilitySize { VoltIconSquare(symbol: "clock.arrow.circlepath") }
                Text(TextCatalog.string("main_row_clock")).font(VoltType.rowTitle.font)
                    .foregroundStyle(clock.ready ? VoltPalette.text : VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                // The spinner's room is kept whether it shows or not, so a sync starting or ending moves nothing.
                ProgressView().controlSize(.small).tint(VoltPalette.accent).frame(width: 20, height: 20)
                    .opacity(clock.pending ? 1 : 0).accessibilityHidden(true)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            HStack(spacing: 10) {
                SyncPill(enabled: clock.ready) { sync() }
                if let value { Text(value).font(VoltType.rowValue.font).foregroundStyle(valueColor).multilineTextAlignment(.trailing) }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, VoltMetrics.rowPaddingVertical)
        .frame(maxWidth: .infinity, minHeight: VoltMetrics.rowMinHeight, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("scooter-clock-row")
    }

    private var sentTime: String? { clock.sentWallMs.map { L.clock($0) } }
    private var value: String? { sentTime.map { TextCatalog.string("main_row_clock_value", $0) } ?? clock.chip }
    private var valueColor: Color { clock.chip != nil && sentTime == nil ? ControlColors.danger : VoltPalette.muted }
    private var spoken: String {
        if clock.pending { return TextCatalog.string("main_row_clock_sending") }
        if let sentTime { return TextCatalog.string("main_row_clock_sent", sentTime) }
        if let chip = clock.chip { return TextCatalog.string("main_row_clock_chip", chip) }
        return TextCatalog.string("main_row_clock")
    }

    private func sync() {
        let request = connection.syncClock()
        if let words = ControlPanel.tapWords(request) { model.rides.notify(words) }
    }
}

/// MainActivity.pill: 12.5 sp bold, white on the accent (dim on raised while it can't be used), 64 dp wide at least, 16 dp
/// to its ends, 34 dp to see inside a 48 dp touch target.
private struct SyncPill: View {
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(TextCatalog.string("main_row_sync"))
                .font(VoltType.actionPill.font)
                .foregroundStyle(enabled ? Color.white : RidingColors.dim)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, ActionBannerFit.pillPad)
                .frame(minWidth: ActionBannerFit.pillMin, minHeight: 34)
                .background(Capsule().fill(enabled ? VoltPalette.accent : VoltPalette.raised))
                .padding(.vertical, 7)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltPill(onAccent: enabled))
        .disabled(!enabled)
        .accessibilityLabel(TextCatalog.string("main_row_sync_description"))
        .accessibilityIdentifier("scooter-clock-sync")
    }
}
