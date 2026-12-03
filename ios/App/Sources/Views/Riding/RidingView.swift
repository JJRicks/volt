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

    private var s: RidingSnapshot { model.snapshot }
    private var side: Bool { verticalSizeClass == .compact }

    var body: some View {
        ZStack {
            VoltPalette.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if s.simulating { RidingSimulationBanner() }
                RidingTopBar(model: model, leave: leave, openEditor: { if model.openPicker() { editorOpen = true } })
                    .padding(.bottom, side ? 10 : 14)
                HStack(spacing: 16) {
                    if s.powerBarOn {
                        RidingPowerBar(watts: s.barWatts, regen: s.barRegen, drawW: s.scaleDrawW, regenW: s.scaleRegenW)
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
        .nightVision(s.night)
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
    private var s: RidingSnapshot { model.snapshot }

    var body: some View {
        HStack(spacing: 10) {
            RidingDisc(symbol: "chevron.left", spoken: TextCatalog.string("riding_back"), action: leave)
            RidingStatusPill(snapshot: s).padding(.leading, 2)
            if let code = s.warning { RidingWarningChip(code: code) }
            if s.stoppedShown {
                RidingDisc(symbol: "slider.horizontal.3", spoken: TextCatalog.string("riding_layout_choose"), action: openEditor)
                    .transition(.scale.combined(with: .opacity))
            }
            RidingDisc(symbol: s.night ? "moon.fill" : "moon", spoken: s.nightSpoken, action: { model.toggleNight() })
        }
        .animation(RidingModel.reduceMotion() ? nil : .easeInOut(duration: 0.25), value: s.stoppedShown)
    }
}

/// A 56 pt round control on the raised colour (Android's disc()).
struct RidingDisc: View {
    let symbol: String
    let spoken: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(VoltPalette.text)
                .frame(width: RidingMetrics.touch, height: RidingMetrics.touch)
                .background(Circle().fill(VoltPalette.raised))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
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
    @Environment(\.dynamicTypeSize) private var typeSize
    private var sizes: [CGFloat] {
        let top = RidingType.size(size, typeSize)
        guard autoSize, top > 12 else { return [top] }
        return Array(stride(from: top, through: 12, by: -1))
    }
    var body: some View {
        ViewThatFits(in: .horizontal) {
            // One flat list (rung by size): ViewThatFits takes its children in order.
            ForEach(Array(rungs.flatMap { rung in sizes.map { (rung, $0) } }.enumerated()), id: \.offset) { _, choice in
                Text(choice.0).font(.custom(weight.rawValue, fixedSize: choice.1)).lineLimit(1).fixedSize()
            }
            Text("")
        }
        .foregroundStyle(color)
    }
}

// MARK: the power bar

/// The tall power bar: draw rises from the zero line to the top at the draw scale; regen falls below it (RidingFrames.powerY).
struct RidingPowerBar: View {
    let watts: Double?
    let regen: Bool
    let drawW: Double
    let regenW: Double
    var body: some View {
        GeometryReader { g in
            let h = g.size.height
            let zero = CGFloat(RidingFrames.TRACE_ZERO) * h
            let y = watts.map { CGFloat(RidingFrames.powerY($0, RidingValues.PowerScale(drawW: drawW, regenW: regenW))) * h } ?? zero
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 10).fill(VoltPalette.track)
                Rectangle().fill(regen ? VoltPalette.ok : VoltPalette.accent)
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
            RidingDisc(symbol: "minus", spoken: TextCatalog.string("riding_brightness_dimmer"), action: { model.brightnessStep(-1) })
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
            RidingDisc(symbol: "plus", spoken: TextCatalog.string("riding_brightness_brighter"), action: { model.brightnessStep(1) })
        }
        .frame(height: RidingMetrics.touch)
        .padding(.top, 8)
    }
}
