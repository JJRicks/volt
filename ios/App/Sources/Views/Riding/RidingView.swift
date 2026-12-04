// Riding mode's screen (RidingScreen.java's views): the top bar (back, status pill, warning chip, tune disc, moon), the
// tall power bar, and one of three frames: Focus, Halo or Trace. Every number comes from the model's snapshot; the views
// only lay out and draw. Labels climb Android's narrow-label ladder (full name, short name, icon) and never shrink or
// break a word; numbers fill their box up to the frame's size, as Android's NumberView does. Tap targets are 56 pt.

import SwiftUI
import VoltKit

enum RidingColors {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
    // Ui.java: dim, orange, danger (the rest are VoltPalette's).
    static let dim = dynamic(0x7A7C76, 0x878982)
    static let orange = dynamic(0xA8650F, 0xE8A23A)
    static let danger = dynamic(0xC21F2E, 0xFF6B6E)
    /// Halo's ring colour: the accent for a reading with no band or direction to show, else the tone's colour.
    static func ringColor(_ t: RidingShown.Tone) -> Color { t == .text ? VoltPalette.accent : tone(t) }
    static func tone(_ t: RidingShown.Tone) -> Color {
        switch t {
        case .text: return VoltPalette.text
        case .muted: return VoltPalette.muted
        case .dim: return dim
        case .orange: return orange
        case .danger: return danger
        case .ok: return VoltPalette.ok
        }
    }
}

enum RidingMetrics {
    /// Android's TOUCH_DP: every control in riding mode.
    static let touch: CGFloat = 56
    static let labelSize: CGFloat = 15
}

struct RidingView: View {
    @ObservedObject var model: RidingModel
    let leave: () -> Void
    @State private var editorOpen = false
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var barWidth: CGFloat = 0

    /// RidingAlert.inline: over the top bar only with the scooter connected, no warning chip, and room for the short title
    /// and the button between back and the bar's end.
    private var alertInline: Bool {
        guard let look = s.alert, s.warning == nil else { return false }
        let font = RidingType.uiFont(.semibold, RidingMetrics.labelSize, typeSize)
        let room = barWidth - RidingMetrics.touch - RidingAlertMetrics.backGap
        return RidingAlert.inline(connected: s.ready, room: Int(room), needed: Int(ceil(RidingAlertMetrics.needed(look, font: font))))
    }

    private var s: RidingSnapshot { model.snapshot }
    private var side: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            VoltPalette.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if s.simulating { RidingSimulationBanner() }
                RidingTopBar(model: model, leave: leave, openEditor: { if model.openPicker() { editorOpen = true } }, alertOver: alertInline)
                    .overlay(alignment: .leading) {
                        // Over the top bar between back and the end: the status pill, tune and moon under it.
                        if alertInline, let look = s.alert {
                            RidingAlertBannerView(look: look, close: { model.closeAlert() })
                                .padding(.leading, RidingMetrics.touch + RidingAlertMetrics.backGap)
                                .transition(.opacity)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { barWidth = $0 }
                    .padding(.bottom, side ? 10 : 14)
                if !alertInline, let look = s.alert {
                    // Its own row under the top bar, covering nothing.
                    RidingAlertBannerView(look: look, close: { model.closeAlert() })
                        .padding(.top, -(side ? 10 : 14) + RidingAlertMetrics.rowGap)
                        .padding(.bottom, side ? 10 : 14)
                        .transition(.opacity)
                }
                HStack(spacing: 16) {
                    if s.powerBarOn {
                        RidingPowerBar(watts: s.barWatts, direction: s.barDirection, drawW: s.scaleDrawW, regenW: s.scaleRegenW)
                            .frame(width: side ? 40 : 44)
                    }
                    RidingFrameView(model: model, side: side)
                }
                if s.sliderShown { RidingBrightnessSlider(model: model) }
            }
            .padding(.horizontal, side ? 20 : 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .offset(x: CGFloat(s.driftX), y: CGFloat(s.driftY))
        }
        .nightVision(amount: s.nightAmount)
        // Riding mode is built dark whenever night vision shows, even in a Light app (RidingNight.palette).
        .environment(\.colorScheme, s.night ? .dark : colorScheme)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(TextCatalog.string("riding_screen_description"))
        .sheet(isPresented: $editorOpen, onDismiss: { model.pickerDismissed() }) {
            RidingEditorSheet(model: model)
        }
        .onChange(of: model.picker.isOpen) { _, open in if !open { editorOpen = false } }
        #if DEBUG
        .onChange(of: model.editorRequested) { _, asked in if asked { editorOpen = true; model.editorRequested = false } }
        #endif
    }
}

/// Riding mode's simulation note, as Home's banner says it.
struct RidingSimulationBanner: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        Text(TextCatalog.string("main_simulation_banner"))
            .font(RidingType.font(.bold, 12, typeSize))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 10).fill(VoltPalette.accent))
            .padding(.bottom, 6)
    }
}

// MARK: the top bar

struct RidingTopBar: View {
    @ObservedObject var model: RidingModel
    let leave: () -> Void
    let openEditor: () -> Void
    /// An inline alert banner lies over the bar between Back and its end.
    var alertOver = false
    private var s: RidingSnapshot { model.snapshot }

    enum Part: CaseIterable { case back, status, warning, tune, moon }

    /// What VoiceOver skips: under an inline banner, only what it covers (the pill, the warning chip, tune and moon);
    /// Back stays reachable beside it.
    static func hidden(alertOver: Bool) -> Set<Part> { alertOver ? [.status, .warning, .tune, .moon] : [] }

    var body: some View {
        let hidden = RidingTopBar.hidden(alertOver: alertOver)
        HStack(spacing: 10) {
            RidingDisc(glyph: .back, spoken: TextCatalog.string("riding_back"), action: leave)
                .accessibilityHidden(hidden.contains(.back))
            RidingStatusPill(snapshot: s).padding(.leading, 2)
                .accessibilityHidden(hidden.contains(.status))
            if let code = s.warning { RidingWarningChip(code: code).accessibilityHidden(hidden.contains(.warning)) }
            if s.stoppedShown {
                RidingDisc(glyph: .tune, spoken: TextCatalog.string("riding_layout_choose"), action: openEditor)
                    .accessibilityHidden(hidden.contains(.tune))
                    .transition(.scale.combined(with: .opacity))
            }
            RidingDisc(glyph: .moon(filled: s.night), spoken: s.nightSpoken, action: { model.toggleNight() })
                .accessibilityHidden(hidden.contains(.moon))
        }
        .animation(RidingModel.reduceMotion() ? nil : .easeInOut(duration: 0.25), value: s.stoppedShown)
    }
}

/// A 56 pt round control (Android's disc()): the surface colour in dark, raised in light, with its line glyph in the
/// text colour.
struct RidingDisc: View {
    let glyph: RidingDiscGlyph
    let spoken: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let fill = scheme == .dark ? VoltPalette.surface : VoltPalette.raised
        Button(action: action) {
            glyph.view(knockout: fill)
                .foregroundStyle(VoltPalette.text)
                .frame(width: RidingMetrics.touch, height: RidingMetrics.touch)
                .background(Circle().fill(fill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
    }
}

/// The discs' glyphs as Android draws them: back (Ui's chevron, 26 dp), tune (Ui's three sliders, 24 dp), the moon
/// (RidingNight.Moon, 26 dp: a 9-unit disc less a 7.5-unit bite, outlined at 1.8, filled while night vision is on) and
/// the brightness slider's bold − and + (RidingDisplay.Sign, 24 dp, 3.5 dp round strokes 3 dp in).
enum RidingDiscGlyph: Equatable {
    case back, tune, moon(filled: Bool), sign(plus: Bool)

    var size: CGFloat {
        switch self {
        case .back, .moon: return 26
        case .tune, .sign: return 24
        }
    }

    @ViewBuilder func view(knockout: Color) -> some View {
        switch self {
        case .back:
            VoltLineIcon(key: "back", size: size)
        default:
            Canvas { context, canvas in draw(&context, side: min(canvas.width, canvas.height), knockout: knockout) }
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private func draw(_ context: inout GraphicsContext, side: CGFloat, knockout: Color) {
        switch self {
        case .back:
            break
        case .sign(let plus):
            var p = Path()
            p.move(to: CGPoint(x: 3, y: side / 2)); p.addLine(to: CGPoint(x: side - 3, y: side / 2))
            if plus { p.move(to: CGPoint(x: side / 2, y: 3)); p.addLine(to: CGPoint(x: side / 2, y: side - 3)) }
            context.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
        case .tune:
            context.scaleBy(x: side / 24, y: side / 24)
            let line = StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            for i in 0..<3 {
                let y = 5 + CGFloat(i) * 7, x: CGFloat = i == 1 ? 15 : 8
                var rail = Path(); rail.move(to: CGPoint(x: 3, y: y)); rail.addLine(to: CGPoint(x: 21, y: y))
                context.stroke(rail, with: .foreground, style: line)
                context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(knockout))
                context.stroke(Path(ellipseIn: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5)), with: .foreground, style: line)
            }
        case .moon(let filled):
            context.scaleBy(x: side / 24, y: side / 24)
            let disc = Path(ellipseIn: CGRect(x: 3, y: 3, width: 18, height: 18))
            let bite = Path(ellipseIn: CGRect(x: 9, y: 1, width: 15, height: 15))
            let moon = disc.subtracting(bite)
            if filled { context.fill(moon, with: .foreground) }
            else { context.stroke(moon, with: .foreground, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)) }
        }
    }
}

struct RidingStatusPill: View {
    let snapshot: RidingSnapshot
    @State private var pulse = false

    private var recordingLook: Bool { snapshot.pillLook == .RECORDING || snapshot.pillLook == .RECORDING_PROBLEM }
    private var dotColor: Color {
        if recordingLook { return .white }
        return snapshot.connectedTone ? VoltPalette.ok : RidingColors.orange
    }
    private var textColor: Color {
        if recordingLook { return .white }
        if snapshot.pillLook == .SAVED { return VoltPalette.text }
        return snapshot.connectedTone ? VoltPalette.text : RidingColors.orange
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(dotColor).frame(width: 10, height: 10)
                .opacity(snapshot.pulses && pulse ? 0.35 : 1)
            RidingLadder(rungs: snapshot.statusRungs, size: 17, weight: .semibold, color: textColor, autoSize: true)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: RidingMetrics.touch, maxHeight: RidingMetrics.touch)
        .background(Capsule().fill(recordingLook ? VoltPalette.accent : VoltPalette.surface))
        .overlay(Capsule().stroke(snapshot.pillLook == .RECORDING_PROBLEM ? RidingColors.orange : .clear, lineWidth: 2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.statusSpoken)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true } }
    }
}

struct RidingWarningChip: View {
    let code: String
    var body: some View {
        RidingLadder(rungs: [TextCatalog.string("riding_warning_code", code), TextCatalog.string("riding_warning_code_short", code), code],
                     size: 15, weight: .semibold, color: .white)
            .padding(.horizontal, 16)
            .frame(height: RidingMetrics.touch)
            .background(Capsule().fill(VoltPalette.accent))
            .accessibilityLabel(TextCatalog.string("riding_warning_spoken", code))
    }
}

/// The narrow-label ladder: the first rung that fits on one line, never a cut or shrunk word (an empty last rung shows
/// nothing, Android's "the dot alone").
struct RidingLadder: View {
    let rungs: [String]
    let size: CGFloat
    var weight: Saira.Weight = .regular
    let color: Color
    /// Android's fitStatusLine: each rung may settle a point at a time down to Ui.READABLE_FLOOR_SP (12) before the next
    /// rung is tried. Off for labels, which keep their size.
    var autoSize = false
    /// The ladder's icon rung (RidingLayout.icon's key): shown where no name fits, before nothing (the narrow-label
    /// ladder's full → short → icon).
    var icon: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    private var sizes: [CGFloat] {
        let top = RidingType.size(size, typeSize)
        guard autoSize, top > 12 else { return [top] }
        return Array(stride(from: top, through: 12, by: -1))
    }

    enum Rung: Equatable { case text(String, CGFloat), icon(String), nothing }
    /// The rungs in the order they're tried: each name at each size, then the icon, then nothing.
    static func rungs(_ names: [String], sizes: [CGFloat], icon: String?) -> [Rung] {
        var all: [Rung] = names.flatMap { name in sizes.map { Rung.text(name, $0) } }
        if let icon { all.append(.icon(RidingIcons.symbol(icon))) }
        all.append(.nothing)
        return all
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // One flat list: ViewThatFits takes its children in order.
            ForEach(Array(RidingLadder.rungs(rungs, sizes: sizes, icon: icon).enumerated()), id: \.offset) { _, rung in
                switch rung {
                case .text(let name, let size): Text(name).font(.custom(weight.rawValue, fixedSize: size)).lineLimit(1).fixedSize()
                case .icon(let symbol): Image(systemName: symbol).font(.system(size: sizes.first ?? size)).fixedSize()
                case .nothing: Text("")
                }
            }
        }
        .foregroundStyle(color)
    }
}

// MARK: the power bar

/// The tall power bar: draw rises from the zero line to the top at the draw scale; regen falls below it (RidingFrames.powerY).
struct RidingPowerBar: View {
    let watts: Double?
    let direction: RidingValues.Direction
    let drawW: Double
    let regenW: Double

    enum Fill: Equatable { case draw, regen, unknown }
    /// The bar's colour (PowerBar.onDraw): draw in the accent, muted when the direction is unknown; below zero, green
    /// only for regen the scooter confirmed, muted for inferred regen (it keeps its side, not the colour).
    static func fill(watts: Double, direction: RidingValues.Direction) -> Fill {
        if watts >= 0 || !direction.regen { return direction == .UNKNOWN ? .unknown : .draw }
        return direction == .REGEN ? .regen : .unknown
    }
    private var color: Color {
        switch RidingPowerBar.fill(watts: watts ?? 0, direction: direction) {
        case .draw: return VoltPalette.accent
        case .regen: return VoltPalette.ok
        case .unknown: return VoltPalette.muted
        }
    }
    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let zero = CGFloat(RidingFrames.TRACE_ZERO) * h
            let y = watts.map { CGFloat(RidingFrames.powerY($0, RidingValues.PowerScale(drawW: drawW, regenW: regenW))) * h } ?? zero
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 10).fill(VoltPalette.track)
                Rectangle().fill(color)
                    .frame(height: abs(zero - y))
                    .offset(y: min(zero, y))
                Rectangle().fill(VoltPalette.text.opacity(0.6)).frame(height: 2).offset(y: zero - 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .accessibilityHidden(true)
    }
}

// MARK: the brightness slider

struct RidingBrightnessSlider: View {
    @ObservedObject var model: RidingModel
    var body: some View {
        HStack(spacing: 10) {
            RidingDisc(glyph: .sign(plus: false), spoken: TextCatalog.string("riding_brightness_dimmer"), action: { model.brightnessStep(-1) })
            GeometryReader { g in
                let share = CGFloat(max(0, model.snapshot.notch)) / CGFloat(BrightnessCurve.NOTCHES)
                ZStack(alignment: .leading) {
                    Capsule().fill(VoltPalette.track)
                    Capsule().fill(VoltPalette.muted).frame(width: max(8, g.size.width * share))
                }
                .frame(height: 8)
                .frame(maxHeight: .infinity)
            }
            .accessibilityHidden(true)
            RidingDisc(glyph: .sign(plus: true), spoken: TextCatalog.string("riding_brightness_brighter"), action: { model.brightnessStep(1) })
        }
        .frame(height: RidingMetrics.touch)
        .padding(.top, 8)
    }
}
