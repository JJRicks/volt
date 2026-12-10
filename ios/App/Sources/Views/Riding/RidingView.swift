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
    /// RidingScreen.cardColor(): the cards, chips, status pill, ring track and chart are surface in Dark and raised in
    /// Light (#ECECE8), so they stand off Light's pale background.
    static let card = dynamic(0xECECE8, 0x1F201E)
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
    /// The frame's margin at each side (upright, and sideways inside the safe area): no control lies nearer the edge,
    /// less the burn-in drift (RidingBurnIn.AMPLITUDE_DP).
    static let margin: CGFloat = 16, sideMargin: CGFloat = 20
}

private struct RidingLockFrameKey: EnvironmentKey {
    static let defaultValue: ((CGRect) -> Void)? = nil
}

extension EnvironmentValues {
    /// Tests: the stopped controls' Lock bar in the window, as laid out (the edge swipe's strip keeps clear of it).
    var ridingLockFrame: ((CGRect) -> Void)? {
        get { self[RidingLockFrameKey.self] }
        set { self[RidingLockFrameKey.self] = newValue }
    }
}

/// The window riding mode fills, and the shape rules RidingScreen takes from it (Configuration.screenWidthDp and
/// screenHeightDp): side by side when the window is wider than tall, unless large text has a tall window, and "short"
/// below RidingFocus.SHORT_HEIGHT_DP. The shape, never the size class: the iPhone Duo's open inner display is regular
/// both ways, landscape or upright, and only its shape says which.
enum RidingWindow {
    /// Riding mode's large text (RidingFocus.largeText): Volt's Text size times the iPhone's text size, 1.3 or more, as
    /// Android's ui.textScale × fontScale (#947 F03). The iPhone's alone was the rule before (.xxxLarge and up).
    static func largeText(_ typeSize: DynamicTypeSize) -> Bool { RidingFocus.largeText(VoltPageColumn.textScale(typeSize)) }

    static func side(_ window: CGSize, typeSize: DynamicTypeSize) -> Bool {
        RidingFocus.sideBySide(widthDp: Int(window.width), heightDp: Int(window.height), largeText: largeText(typeSize))
    }

    /// A window this short sideways puts the speed's unit beside it and makes Trace's cards inline (side && short).
    static func short(_ window: CGSize) -> Bool { Int(window.height) < RidingFocus.SHORT_HEIGHT_DP }

    /// A phone's window (RidingScreen.narrow: screenWidthDp under 600).
    static func narrow(_ window: CGSize) -> Bool { Int(window.width) < 600 }

    /// The whole window from a reader inside its safe area: the size plus the insets around it.
    static func size(_ g: GeometryProxy) -> CGSize {
        let i = g.safeAreaInsets
        let width: CGFloat = g.size.width + i.leading + i.trailing
        let height: CGFloat = g.size.height + i.top + i.bottom
        return CGSize(width: width, height: height)
    }
}

/// Reads the window riding mode fills and lays its content out for it. The reader takes what it's offered whatever its
/// content measures, so a window that narrows or turns (a fold, a live rotation) is read again at once, never held at
/// the old size by the content it sized (the width loop P6 fixed).
struct RidingWindowReader<Content: View>: View {
    @ViewBuilder let content: (CGSize) -> Content
    var body: some View {
        GeometryReader { g in content(RidingWindow.size(g)) }
    }
}

struct RidingView: View {
    @ObservedObject var model: RidingModel
    let leave: () -> Void
    @State private var editorOpen = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var barWidth: CGFloat = 0

    /// Range at this pace's "?" (RangeLearning): its rings' inputs, and its tap.
    private var learningHook: RidingLearningHook {
        RidingLearningHook(seen: s.learningSeen, stopped: s.stoppedShown, motion: !(RidingModel.reduceMotionOverride ?? reduceMotion),
                           // In sight, not only active (council 2.0.8 P3; Android follows start and stop, not resume): an
                           // inactive scene (Control Center, a notification or call banner over it) still shows Volt.
                           onScreen: scenePhase != .background) { [model] why, title in model.learningTap(why, title: title) }
    }

    /// Motion.alertIn / alertOut for the alert banner (RidingAlertFade).
    private var alertArrives: AnyTransition { RidingAlertFade.transition(reduce: RidingModel.reduceMotionOverride ?? reduceMotion) }

    /// RidingAlert.inline: over the top bar only with the scooter connected, no warning chip, and room for the short title
    /// and the button between back and the bar's end.
    private func alertInline(_ cap: CGFloat) -> Bool {
        guard let look = s.alert, s.warning == nil else { return false }
        let font = RidingType.uiFont(.semibold, RidingMetrics.labelSize, typeSize, cap: cap)
        let room = barWidth - RidingMetrics.touch - RidingAlertMetrics.backGap
        return RidingAlert.inline(connected: s.ready, room: Int(room), needed: Int(ceil(RidingAlertMetrics.needed(look, font: font))))
    }

    private var s: RidingSnapshot { model.snapshot }

    var body: some View {
        RidingWindowReader { window in
            screen(side: RidingWindow.side(window, typeSize: typeSize), short: RidingWindow.short(window), window: window)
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

    private func screen(side: Bool, short: Bool, window: CGSize) -> some View {
        let learningSheet = Binding(get: { model.learningSheet }, set: { model.learningSheet = $0 })
        // RidingScreen.labelCap: labels grow with the text size up to 1.4x, 1.15x in a short side-by-side window.
        let labelCap = RidingType.cap(side: side, window: window)
        return ZStack {
            VoltPalette.background.ignoresSafeArea()
            VStack(spacing: 0) {
                if s.simulating { RidingSimulationBanner() }
                RidingTopBar(model: model, leave: leave, openEditor: { if model.openPicker() { editorOpen = true } }, alertOver: alertInline(labelCap),
                             narrow: RidingWindow.narrow(window))
                    .overlay(alignment: .leading) {
                        // Over the top bar between back and the end: the status pill, tune and moon under it.
                        if alertInline(labelCap), let look = s.alert {
                            RidingAlertBannerView(look: look, close: { model.closeAlert() })
                                .padding(.leading, RidingMetrics.touch + RidingAlertMetrics.backGap)
                                .transition(alertArrives)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { barWidth = $0 }
                    .padding(.bottom, side ? 10 : 14)
                if !alertInline(labelCap), let look = s.alert {
                    // Its own row under the top bar, covering nothing.
                    RidingAlertBannerView(look: look, close: { model.closeAlert() })
                        .padding(.top, -(side ? 10 : 14) + RidingAlertMetrics.rowGap)
                        .padding(.bottom, side ? 10 : 14)
                        .transition(alertArrives)
                }
                RidingBody(model: model, side: side, short: short)
                if s.sliderShown { RidingBrightnessSlider(model: model) }
            }
            .padding(.horizontal, side ? RidingMetrics.sideMargin : RidingMetrics.margin)
            .padding(.top, 8)
            .padding(.bottom, 12)
            .offset(x: CGFloat(s.driftX), y: CGFloat(s.driftY))
        }
        .environment(\.ridingLearning, learningHook)
        .environment(\.ridingWindow, window)
        .environment(\.ridingLabelCap, labelCap)
        .sheet(item: learningSheet) { RidingRangeLearningSheet(sheet: $0) }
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

    /// The window is under 600 pt wide (RidingScreen.narrow): the warning chip's shorter rungs.
    var narrow = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The tune disc's show and hide (RidingDisc): its place beside the pill grows as it fades and grows in.
    @State private var tune = RidingDiscMotionState()

    var body: some View {
        let hidden = RidingTopBar.hidden(alertOver: alertOver)
        HStack(spacing: 10) {
            RidingDisc(glyph: .back, spoken: TextCatalog.string("riding_back"), action: leave)
                .accessibilityHidden(hidden.contains(.back))
            HStack(spacing: 0) {
                RidingStatusPill(snapshot: s).padding(.leading, 2)
                    .accessibilityHidden(hidden.contains(.status))
                if let code = s.warning {
                    RidingWarningChip(code: code, rungs: RidingWarningChip.rungs(code, narrow: narrow, connected: s.ready), stale: s.warningStale)
                        .padding(.leading, 10)
                        .accessibilityHidden(hidden.contains(.warning))
                }
                if tune.present {
                    RidingDisc(glyph: .tune, spoken: TextCatalog.string("riding_layout_choose"), action: openEditor)
                        .frame(width: RidingMetrics.touch, height: RidingMetrics.touch)
                        .modifier(RidingDiscFrame(progress: tune.progress, part: .tune(place: RidingMetrics.touch + 10)))
                        // Taps only while it's meant to show, never while it shrinks away.
                        .allowsHitTesting(s.stoppedShown)
                        .accessibilityHidden(hidden.contains(.tune) || !s.stoppedShown)
                }
            }
            RidingDisc(glyph: .moon(filled: s.night), spoken: s.nightSpoken, action: { model.toggleNight() })
                .accessibilityHidden(hidden.contains(.moon))
        }
        .onAppear { if s.stoppedShown { followTune(true) } }
        .onChange(of: s.stoppedShown) { _, shown in followTune(shown) }
    }

    private func followTune(_ shown: Bool) {
        RidingDiscMotionState.follow($tune, shown: shown, reduceMotion: RidingModel.reduceMotionOverride ?? reduceMotion) { [model] in
            model.snapshot.stoppedShown
        }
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
        .buttonStyle(.voltDisc)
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
        .background(Capsule().fill(recordingLook ? VoltPalette.accent : RidingColors.card))
        .overlay(Capsule().stroke(snapshot.pillLook == .RECORDING_PROBLEM ? RidingColors.orange : .clear, lineWidth: 2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(snapshot.statusSpoken)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true } }
    }
}

/// The scooter's warning code (RidingScreen.showStatus): "Scooter code 36", then "Code 36" where that doesn't fit; on a
/// phone (a window under 600 pt) "Code 36", or the number alone while the link is down so the chip yields room to the
/// Reconnecting or Not connected pill. A stale code dims to 60 %.
struct RidingWarningChip: View {
    let code: String
    let rungs: [String]
    var stale = false

    static func rungs(_ code: String, narrow: Bool, connected: Bool) -> [String] {
        if narrow && !connected { return [code] }
        if narrow { return [TextCatalog.string("riding_warning_code_short", code)] }
        return [TextCatalog.string("riding_warning_code", code), TextCatalog.string("riding_warning_code_short", code)]
    }

    var body: some View {
        RidingLadder(rungs: rungs, size: 15, weight: .semibold, color: .white, autoSize: true)
            .padding(.horizontal, 16)
            .frame(height: RidingMetrics.touch)
            .background(Capsule().fill(VoltPalette.accent))
            .opacity(stale ? 0.6 : 1)
            .accessibilityElement(children: .ignore)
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
    /// In a name group (`ridingNameGroup()`): this member's place, its reading's content key, and whether its first
    /// rungs carry inferred power's cue. Nil: the ladder decides alone.
    var member: Int? = nil
    var content: String? = nil
    var cue = false
    /// Range at this pace still learning (RangeLearning): the "?" at the name's upper right.
    var learning: RangeLearning.Why = .NONE
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap
    @Environment(\.ridingNameGroupIcons) private var groupIcons
    @Environment(\.ridingLearning) private var learningHook
    /// This member's own ladder choice (RidingNameGroup's fit: the first rung that fits, -1 for none) and the names it
    /// was measured for. A fit counts only for those names: once they change (inferred regen's three names back to
    /// one, a spot given another reading) it is UNMEASURED until the new ladder has appeared, as Android's Label.set()
    /// re-fits at once (#782 r1).
    @State private var measured = RidingLadderMeasure(rungs: [], fit: RidingNameGroup.UNMEASURED)
    private var fit: Int { measured.rungs == rungs ? measured.fit : RidingNameGroup.UNMEASURED }
    private var sizes: [CGFloat] {
        let top = RidingType.size(size, typeSize, cap: labelCap)
        guard autoSize, top > 12 else { return [top] }
        return Array(stride(from: top, through: 12, by: -1))
    }

    enum Rung: Equatable { case text(String, CGFloat), icon(String), nothing }

    /// A label's icon rung (Label.show's glyph): Volt's line icon at 1.2 times the text size, in the muted colour.
    static func glyph(_ key: String, size: CGFloat) -> some View {
        VoltLineIcon(key: key, size: (size * 1.2).rounded()).foregroundStyle(VoltPalette.muted)
    }
    /// The rungs in the order they're tried: each name at each size, then the icon, then nothing.
    static func rungs(_ names: [String], sizes: [CGFloat], icon: String?) -> [Rung] {
        var all: [Rung] = names.flatMap { name in sizes.map { Rung.text(name, $0) } }
        if let icon { all.append(.icon(icon)) }
        all.append(.nothing)
        return all
    }

    var body: some View {
        if learning != .NONE, let learningHook { withCue(learningHook) } else { ladder }
    }

    @ViewBuilder private var ladder: some View {
        if let member, let groupIcons { grouped(member, icons: groupIcons) } else { alone }
    }

    /// The name gives up room at its end for the "?" (LearningCue.room: the circle and 6 pt either side); the circle's
    /// centre sits a little below the top of the name's capitals, so it rides at the name's upper right.
    private func withCue(_ hook: RidingLearningHook) -> some View {
        let top = RidingType.size(size, typeSize, cap: labelCap)
        let font = UIFont(name: weight.rawValue, size: top) ?? .systemFont(ofSize: top)
        let radius = top / 2
        let ringing = RangeLearning.rings(learning, seen: hook.seen, stopped: hook.stopped, motion: hook.motion, onScreen: hook.onScreen)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            ladder
            RidingLearningCue(size: top, ringing: ringing)
                .alignmentGuide(.firstTextBaseline) { _ in radius + font.capHeight - radius * 0.15 }
        }
        .padding(.trailing, 6)
    }

    private var alone: some View {
        ViewThatFits(in: .horizontal) {
            // One flat list: ViewThatFits takes its children in order.
            ForEach(Array(RidingLadder.rungs(rungs, sizes: sizes, icon: icon).enumerated()), id: \.offset) { _, rung in
                switch rung {
                case .text(let name, let size): Text(name).font(.custom(weight.rawValue, fixedSize: size)).lineLimit(1).fixedSize()
                case .icon(let key): RidingLadder.glyph(key, size: sizes.first ?? size)
                case .nothing: Text("")
                }
            }
        }
        .foregroundStyle(color)
    }

    /// A group member (Android's Label in a NameGroup): its own ladder is measured hidden, at full size only, and gives
    /// the frame; what shows over it is the group's choice, so a word and an icon never sit side by side. Only the rung
    /// ViewThatFits picks appears (its preferences don't pass up, its onAppear runs), so that's how the fit is read.
    private func grouped(_ member: Int, icons: Bool) -> some View {
        let top = RidingType.size(size, typeSize, cap: labelCap)
        let offered = RidingNameGroup.offered(icon, cueRungs: cue ? RidingPowerCue.NONE : 0, fit: fit)
        let shown = RidingNameGroup.shown(fit, rungs: rungs.count, icon: offered != nil, icons: icons)
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(rungs.enumerated()), id: \.offset) { i, name in
                Text(name).font(.custom(weight.rawValue, fixedSize: top)).lineLimit(1).fixedSize()
                    .onAppear { measured = RidingLadderMeasure(rungs: rungs, fit: i) }
            }
            Group {
                if let icon { RidingLadder.glyph(icon, size: top) } else { Text("") }
            }
            .onAppear { measured = RidingLadderMeasure(rungs: rungs, fit: -1) }
        }
        // New names or icon: a new hidden ladder, whose chosen rung appears (and is read) afresh.
        .id(RidingLadderMeasure.Key(rungs: rungs, icon: icon))
        .opacity(0)
        .overlay(alignment: .leading) {
            if rungs.isEmpty {
                Text("")
            } else if shown == RidingNameGroup.ICON, let icon {
                RidingLadder.glyph(icon, size: top)
            } else {
                Text(rungs[Swift.min(Swift.max(0, shown), rungs.count - 1)]).font(.custom(weight.rawValue, fixedSize: top)).lineLimit(1)
            }
        }
        .preference(key: RidingNameFitKey.self, value: [member: RidingNameFit(fit: fit, icon: offered, content: content)])
        .foregroundStyle(color)
    }
}

/// A grouped ladder's measured fit and the names it was measured for.
struct RidingLadderMeasure: Equatable {
    struct Key: Hashable { let rungs: [String]; let icon: String? }
    var rungs: [String]
    var fit: Int
}

/// One member's choice, offered to its group (NameGroup.settle reads each Label's fit and groupIcon).
struct RidingNameFit: Equatable {
    var fit: Int
    var icon: String?
    var content: String?
}

struct RidingNameFitKey: PreferenceKey {
    static let defaultValue: [Int: RidingNameFit] = [:]
    static func reduce(value: inout [Int: RidingNameFit], nextValue: () -> [Int: RidingNameFit]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct RidingNameGroupIconsKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    /// The enclosing name group's choice (true: every member with an icon shows it); nil outside a group.
    var ridingNameGroupIcons: Bool? {
        get { self[RidingNameGroupIconsKey.self] }
        set { self[RidingNameGroupIconsKey.self] = newValue }
    }
}

/// Readings whose names share one presentation (RidingScreen.NameGroup, RidingNameGroup): Halo's two tiles and its
/// strip. When one must fall back to its icon, every one that has an icon shows it.
struct RidingNameGroupHolder: ViewModifier {
    @State private var icons = false
    func body(content: Content) -> some View {
        content
            .environment(\.ridingNameGroupIcons, icons)
            .onPreferenceChange(RidingNameFitKey.self) { icons = RidingNameGroupHolder.icons($0) }
            .transformPreference(RidingNameFitKey.self) { $0 = [:] }
    }

    /// The group's choice from its members' own, in member order.
    static func icons(_ members: [Int: RidingNameFit]) -> Bool {
        let order = members.keys.sorted()
        return RidingNameGroup.icons(order.map { members[$0]!.fit }, order.map { members[$0]!.icon }, order.map { members[$0]!.content })
    }
}

extension View {
    func ridingNameGroup() -> some View { modifier(RidingNameGroupHolder()) }
}

// MARK: the brightness slider

/// The row: the sun as its label at every width (RidingDisplay's labelSlot, owner Dec 9), 24 pt in the muted colour and
/// spoken "Brightness", 10 pt before −, then the track between − and +.
struct RidingBrightnessSlider: View {
    @ObservedObject var model: RidingModel
    /// RidingVolumeKeys.ICON_DP: the sun's slot.
    static let sunSide: CGFloat = 24
    var body: some View {
        HStack(spacing: 10) {
            VoltLineIcon(key: "sun", size: RidingBrightnessSlider.sunSide)
                .foregroundStyle(VoltPalette.muted)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(TextCatalog.string("riding_brightness_label"))
                .accessibilityIdentifier("riding_brightness_icon")
            RidingDisc(glyph: .sign(plus: false), spoken: TextCatalog.string("riding_brightness_dimmer"), action: { model.brightnessStep(-1) })
            RidingBrightnessTrack(model: model)
            RidingDisc(glyph: .sign(plus: true), spoken: TextCatalog.string("riding_brightness_brighter"), action: { model.brightnessStep(1) })
        }
        .frame(height: RidingMetrics.touch)
        .padding(.top, 8)
    }
}

/// The notched level between − and + (RidingDisplay.Track): a tick per notch (11 pt every fifth, else 7, 2 pt wide, in
/// the muted colour) over an 8 pt rail in the card colour, the rail filled in the accent up to the current notch, and an
/// 11 pt thumb in the text colour with a 6 pt accent dot. A tap or a drag picks the notch under the finger, ticking at
/// each new one. Hidden from VoiceOver, as Android's (IMPORTANT_FOR_ACCESSIBILITY_NO): − and + are its accessible way.
struct RidingBrightnessTrack: View {
    @ObservedObject var model: RidingModel
    /// The notch this touch last picked; -1 between touches (Track.dragged). Gesture state, so a touch the system cancels
    /// (a call) lets it go too, never only a touch that ends (#1056 r1 F05).
    @GestureState private var dragged = -1

    var body: some View {
        GeometryReader { g in
            let notch = model.snapshot.notch
            Canvas { ctx, size in RidingBrightnessTrack.draw(&ctx, size: size, notch: notch) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($dragged) { value, dragged, _ in
                        let picked = RidingBrightnessTrack.notch(at: value.location.x, width: g.size.width)
                        if RidingBrightnessTrack.picks(picked, dragged: dragged, shown: model.snapshot.notch) { model.brightnessTouch(picked) }
                        dragged = picked
                    })
        }
        .accessibilityHidden(true)
    }

    /// Whether a touch at `picked` chooses it: a notch new to this touch, or one − or + moved the level off since the touch
    /// last picked it (#1056 r1 F05). The model then ticks only for a notch other than the one shown.
    static func picks(_ picked: Int, dragged: Int, shown: Int) -> Bool { picked != dragged || picked != shown }

    /// The rail's ends, 14 pt in from each side.
    static let inset: CGFloat = 14
    static let half: CGFloat = 4

    /// Notch n's x in a track this wide (Track.x).
    static func x(_ notch: Int, width: CGFloat) -> CGFloat {
        let left = inset, right = width - inset
        return left + (right - left) * CGFloat(notch) / CGFloat(BrightnessCurve.NOTCHES)
    }

    /// The notch under a finger at `x` (Track.onTouchEvent): the nearest, held to the ends, Java's Math.round. The share is
    /// held first, so a finger far past either end never overflows the conversion.
    static func notch(at x: CGFloat, width: CGFloat) -> Int {
        let left = inset, right = width - inset
        let t = Float((x - left) / Swift.max(1, right - left))
        guard t.isFinite else { return 0 }
        let held = Swift.max(-1, Swift.min(2, t)) * Float(BrightnessCurve.NOTCHES)
        let n = Int((held + 0.5).rounded(.down))
        return Swift.max(0, Swift.min(BrightnessCurve.NOTCHES, n))
    }

    /// Track.onDraw: rail, ticks, then (with a notch shown) the fill and the thumb.
    static func draw(_ ctx: inout GraphicsContext, size: CGSize, notch: Int) {
        let cy = size.height / 2
        let left = inset, right = size.width - inset
        guard right > left else { return }
        let rail = CGRect(x: left - half, y: cy - half, width: right - left + 2 * half, height: 2 * half)
        ctx.fill(Path(roundedRect: rail, cornerRadius: half), with: .color(RidingColors.card))
        var ticks = Path()
        for n in 0...BrightnessCurve.NOTCHES {
            let tx = x(n, width: size.width), tall: CGFloat = n % 5 == 0 ? 11 : 7
            ticks.move(to: CGPoint(x: tx, y: cy - tall - half))
            ticks.addLine(to: CGPoint(x: tx, y: cy - half - 2))
        }
        ctx.stroke(ticks, with: .color(VoltPalette.muted), style: StrokeStyle(lineWidth: 2, lineCap: .butt))
        guard notch >= 0 else { return }
        let at = x(notch, width: size.width)
        let fill = CGRect(x: left - half, y: cy - half, width: at - left + 2 * half, height: 2 * half)
        ctx.fill(Path(roundedRect: fill, cornerRadius: half), with: .color(VoltPalette.accent))
        ctx.fill(Path(ellipseIn: CGRect(x: at - 11, y: cy - 11, width: 22, height: 22)), with: .color(VoltPalette.text))
        ctx.fill(Path(ellipseIn: CGRect(x: at - 6, y: cy - 6, width: 12, height: 12)), with: .color(VoltPalette.accent))
    }
}

/// Motion.alertIn and alertOut for riding mode's alert banner: an alert that appears is in its place and takes taps from
/// its first frame, and only its opacity rises, over ALERT_MS (150 ms) on STANDARD; it never waits. A newer alert swapped
/// in is simply there (the same banner, new words), and the alert leaves at once. With Reduce Motion it appears at once.
enum RidingAlertFade {
    /// Motion.ALERT_MS.
    static let ms: Int64 = 150
    /// Motion.STANDARD over ALERT_MS.
    static let curve = Animation.timingCurve(0.2, 0, 0, 1, duration: Double(ms) / 1000)

    /// The arrival's animation: none with Reduce Motion.
    static func animation(reduce: Bool) -> Animation? { VoltMotion.animation(curve, reduce: reduce) }

    /// The banner's transition: fading up as it arrives (its layout at once), gone at once as it leaves.
    static func transition(reduce: Bool) -> AnyTransition {
        if reduce { return .identity }
        return .asymmetric(insertion: AnyTransition.opacity.animation(VoltMotion.animation(curve, reduce: reduce)), removal: .identity)
    }
}
