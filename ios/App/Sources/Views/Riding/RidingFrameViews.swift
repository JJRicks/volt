// The three frames (RidingScreen.focus, halo, trace) and their cells, chips, ring and chart, drawn from the snapshot.

import SwiftUI
import UIKit
import VoltKit

struct RidingFrameView: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    /// The window is under RidingFocus.SHORT_HEIGHT_DP tall (RidingWindow.short).
    let short: Bool
    private var s: RidingSnapshot { model.snapshot }

    var body: some View {
        switch s.frame {
        case RidingLayout.HALO: RidingHalo(model: model, side: side, short: short)
        case RidingLayout.TRACE: RidingTrace(model: model, side: side, short: short)
        default: RidingFocusFrame(model: model, side: side, short: short)
        }
    }
}

/// A reading's cell: its name on the ladder above, the number filling the box below (Android's Cell).
struct RidingCell: View {
    let shown: RidingShown?
    /// The largest number size, points (Android's maxSp).
    let maxSize: CGFloat
    var showLabel = true
    var centered = false
    var unitBelow = false
    var below: String? = nil
    /// The line under the number keeps its room while `below` is nil (Android's INVISIBLE).
    var belowRoom = false
    /// Its place in a name group (`ridingNameGroup()`) and its reading's content key; nil: its name decides alone.
    var member: Int? = nil
    var content: String? = nil
    /// Cell.fitGauge: the battery's gauge under the number in a spot it was moved to (a strip or a bar), while it fits;
    /// nil for none. Given only while the spot holds the battery.
    var gauge: RidingFocus.Gauge? = nil
    /// The highlight's growth into spare room (Cell.grows).
    var grow: RidingGrow? = nil
    @Environment(\.ridingLearning) private var learningHook

    var body: some View {
        let s = shown ?? RidingShown()
        VStack(alignment: centered ? .center : .leading, spacing: 2) {
            if showLabel {
                RidingLadder(rungs: s.rungs, size: RidingMetrics.labelSize, color: VoltPalette.muted, icon: s.icon,
                             member: member, content: content, cue: s.inferredWatts != nil, learning: s.learning)
            }
            Group {
                if let gauge, gauge != .BESIDE {
                    RidingGaugedNumber(shown: s, maxSize: maxSize, gauge: gauge, unitBelow: unitBelow, centered: centered, grow: grow)
                } else {
                    RidingNumber(shown: s, maxSize: maxSize, unitBelow: unitBelow, centered: centered, grow: grow)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if below != nil || belowRoom {
                RidingLadder(rungs: [below ?? " "], size: RidingMetrics.labelSize, color: RidingColors.dim)
                    .opacity(below == nil ? 0 : 1)
                    .accessibilityHidden(below == nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s.spokenReading)
        .ridingLearningTap(s, hook: learningHook)
    }
}

/// The number at its largest or less until it fits its box (Android's NumberView: RidingNumberView).
struct RidingNumber: View {
    let shown: RidingShown
    let maxSize: CGFloat
    var unitBelow = false
    var centered = false
    var middle = false
    /// The "?" beside the value where the name is hidden (Halo's and Trace's big reading).
    var learning: RangeLearning.Why = .NONE
    /// The highlight's growth into spare room (Cell.grows).
    var grow: RidingGrow? = nil
    var body: some View {
        RidingNumberView(shown: shown, maxSize: maxSize, unitBelow: unitBelow, centered: centered, middle: middle, learning: learning,
                         grow: grow)
    }
}

/// Lock and Record over the power readout while stopped (StoppedControls), each 56 pt.
struct RidingStoppedOver<Content: View>: View {
    @ObservedObject var model: RidingModel
    /// stoppedOver(part, stacked): a column too narrow for a row (Halo's left one sideways) stacks Lock over Record at
    /// its foot, Lock the column's width up to STOPPED_CONTROLS_STACKED_MAX_DP, so its word keeps its room.
    var stacked = false
    /// Tests: the lock bar's laid-out width.
    var lockWidth: ((CGFloat) -> Void)? = nil
    @ViewBuilder let content: () -> Content
    private var s: RidingSnapshot { model.snapshot }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The show and hide (RidingStoppedMotion): 220 ms STANDARD, the readout gone by halfway.
    @State private var motion = RidingDiscMotionState()

    var body: some View {
        ZStack {
            content().modifier(RidingDiscFrame(progress: motion.progress, part: .readout))
            if motion.present {
                // A refused tap's words float above these controls (RidingModel.refuse: Android's toast), so the row never
                // moves and the message never covers the switch (#1056 r1 F04: RidingMessageFloor).
                VStack(alignment: stacked ? .leading : .center, spacing: 6) {
                    if stacked { column } else { row }
                }
                .anchorPreference(key: RidingMessageFloor.Key.self, value: .bounds) { [$0] }
                .frame(maxWidth: stacked ? CGFloat(RidingFrames.STOPPED_CONTROLS_STACKED_MAX_DP) : nil)
                .frame(maxWidth: stacked ? .infinity : nil, maxHeight: stacked ? .infinity : nil, alignment: .bottomLeading)
                .opacity(Double(s.chromeAlpha))
                // Taps stop the moment they start to hide; a press already down ends there.
                .allowsHitTesting(s.stoppedShown)
                .accessibilityHidden(!s.stoppedShown)
            }
        }
        .onAppear { if s.stoppedShown { follow(true) } }
        .onChange(of: s.stoppedShown) { _, shown in follow(shown) }
    }

    private func follow(_ shown: Bool) {
        RidingDiscMotionState.follow($motion, shown: shown, reduceMotion: RidingModel.reduceMotionOverride ?? reduceMotion) { [model] in
            model.snapshot.stoppedShown
        }
    }

    /// Lock and Record side by side, 12 pt apart (stoppedOver's row: Record's 12 dp start margin).
    private var row: some View {
        HStack(spacing: 12) {
            lock
            RidingRecordDisc(model: model).modifier(RidingDiscFrame(progress: motion.progress, part: .button))
        }
    }

    @Environment(\.ridingLockFrame) private var lockFrame

    @ViewBuilder private var lock: some View {
        if let connection = model.app?.connection {
            RidingLock(model: model, connection: connection)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { lockWidth?($0) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { lockFrame?($0) }
                .modifier(RidingDiscFrame(progress: motion.progress, part: .button))
        }
    }

    /// Lock the column's width, Record under it at its start, 8 pt between (stoppedOver's vertical StoppedControls).
    private var column: some View {
        VStack(alignment: .leading, spacing: 8) {
            lock
            RidingRecordDisc(model: model).modifier(RidingDiscFrame(progress: motion.progress, part: .button))
        }
    }
}

/// Home's lock control on the stopped controls (StoppedControls' Lock): Android's compact switch (MainActivity.ridingLock:
/// 20 pt corners, the state word on the track, the surface fill) in the 56 pt slot, its waiting state, and its taps through
/// riding mode's stopped-only queue (RidingModel.lockTap).
struct RidingLock: View {
    @ObservedObject var model: RidingModel
    @ObservedObject var connection: ScooterConnection
    var body: some View {
        // A tap the queue holds for a full stop shows on the bar (its side, waiting), and a second tap takes it back; so
        // does a tap Home's queue holds (RidingModel.lockTap). While it waits, and until the scooter reads the change back,
        // the bar says Updating…, never Locked or Unlocked (LockWaitLook, as every lock bar).
        LockBarView(bar: RidingLock.bar(model, connection), connect: nil,
                    toggle: { model.lockTap($0) }, cancel: nil, compact: true, height: RidingMetrics.touch,
                    refusalWarning: RidingLock.barWarns, noteBelow: false)
            .frame(maxWidth: .infinity)
            // Android's riding lock is the switch alone: a note the bar gets floats at the foot instead (pumpLockQueue's toast).
            // Home's queue's notes float from RidingModel, which lives as long as riding mode (#1066 F04).
            .onChange(of: connection.controls.lock.note) { _, note in model.lockBarNote(note) }
    }

    /// The bar riding mode draws: the scooter's, with a tap riding mode's queue still holds shown as waiting
    /// (LockBar.holding), else one Home's queue still holds (a Home tap from just before riding mode opened, #1063 F1),
    /// drawn as Home draws it: one queue as on Android, so a tap here takes Home's held tap back (#1066 F05).
    /// A held tap that has gone out offers no tap, and VoiceOver hears "Waiting for the scooter to …" (#1068: a riding tap
    /// after Home's hold was sent did nothing and said nothing).
    static func bar(_ model: RidingModel, _ connection: ScooterConnection) -> ControlPanel.LockBar {
        let own = model.lockQueue.waiting
        let queue = own ? model.lockQueue : connection.homeLockQueue
        return connection.controls.lock.holding(queue.requestedTarget, sent: queue.isSent)
    }

    /// The bar's own warning buzz for a note: off here. Every refused riding-mode tap buzzes once, through the model's
    /// reject (MainActivity.pumpLockQueue's Haptics.reject); the bar's note for the same refusal would buzz a second time
    /// (#1046 r1 F06).
    static let barWarns = false
}

/// Home's record disc: the ring and dot to start, the rounded square to stop, drawn at Android's sizes (RecordGlyph on a
/// 24-unit grid: a 16 ring of 1.8, a 7.2 dot, a 12 square with 2.5 corners).
struct RidingRecordDisc: View {
    @ObservedObject var model: RidingModel
    private var s: RidingSnapshot { model.snapshot }
    var body: some View {
        Button { model.recordTap() } label: {
            ZStack {
                Circle().fill(s.recordEnabled ? VoltPalette.accent : VoltPalette.raised)
                if s.recording {
                    RoundedRectangle(cornerRadius: RidingRecordGlyph.squareCorner).fill(s.recordEnabled ? Color.white : RidingColors.dim)
                        .frame(width: RidingRecordGlyph.square, height: RidingRecordGlyph.square)
                } else {
                    Circle().stroke(s.recordEnabled ? Color.white : RidingColors.dim, lineWidth: RidingRecordGlyph.ringStroke)
                        .frame(width: RidingRecordGlyph.ring, height: RidingRecordGlyph.ring)
                    Circle().fill(s.recordEnabled ? Color.white : RidingColors.dim).frame(width: RidingRecordGlyph.dot, height: RidingRecordGlyph.dot)
                }
            }
            .frame(width: RidingMetrics.touch, height: RidingMetrics.touch)
        }
        .buttonStyle(.voltDisc(onAccent: s.recordEnabled))
        .disabled(!s.recordEnabled)
        .accessibilityLabel(s.recordSpoken)
    }
}

/// RidingScreen.RecordGlyph's sizes (points on a 24 pt glyph).
enum RidingRecordGlyph {
    static let ring: CGFloat = 16, ringStroke: CGFloat = 1.8, dot: CGFloat = 7.2, square: CGFloat = 12, squareCorner: CGFloat = 2.5
}

/// The power readout: watts with its caption.
struct RidingPowerReadout: View {
    let snapshot: RidingSnapshot
    var maxSize: CGFloat = 64
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap
    /// The caption's room: the readout's width (captionRung's wattsCaption width).
    @State private var room: CGFloat = 0

    var body: some View {
        let rung: Int = snapshot.powerInferred ? RidingPowerReadout.rung(snapshot.powerCaptions, room: room, typeSize: typeSize, cap: labelCap) : RidingPowerCue.FULL
        let drawn: RidingShown = RidingPowerReadout.drawn(snapshot, rung: rung)
        VStack(alignment: .leading, spacing: 2) {
            RidingNumber(shown: drawn, maxSize: maxSize)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ridingWattsZero(drawn, maxSize: maxSize)
            caption(rung)
                .opacity(Double(snapshot.chromeAlpha))
        }
        // Measured at the width it's offered (min 0), never its parts' (the width loop).
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
        .accessibilityElement(children: .ignore)
        // Heard as drawn (#951 F01): at the NONE rung the unsigned size, never the sign the number doesn't show.
        .accessibilityLabel(drawn.spokenReading)
    }

    /// The readout drawn at a rung: the size alone at NONE (powerPlain), else the reading as it is.
    static func drawn(_ snapshot: RidingSnapshot, rung: Int) -> RidingShown {
        snapshot.powerInferred && rung == RidingPowerCue.NONE ? snapshot.powerPlain : snapshot.power
    }

    @ViewBuilder private func caption(_ rung: Int) -> some View {
        let captions = snapshot.powerCaptions
        if snapshot.powerInferred, captions.count == 3 {
            // The rung decided from the room (the number goes with it), so the ladder shows that one caption.
            Text(captions[Swift.min(rung, 2)]).font(RidingType.font(.regular, RidingMetrics.labelSize, typeSize, cap: labelCap))
                .foregroundStyle(VoltPalette.muted).lineLimit(1)
        } else {
            RidingLadder(rungs: captions, size: RidingMetrics.labelSize, color: VoltPalette.muted)
        }
    }

    /// RidingScreen.captionRung: the full "direction unknown" while it fits the room, else the short cue, else none (the
    /// plain caption, and the size alone with no direction claimed).
    static func rung(_ captions: [String], room: CGFloat, typeSize: DynamicTypeSize, cap: CGFloat = RidingType.LABEL_CAP) -> Int {
        guard captions.count == 3 else { return RidingPowerCue.FULL }
        let font = RidingType.uiFont(.regular, RidingMetrics.labelSize, typeSize, cap: cap)
        let full: Float = Float(ceil((captions[0] as NSString).size(withAttributes: [.font: font]).width))
        let cue: Float = Float(ceil((captions[1] as NSString).size(withAttributes: [.font: font]).width))
        return RidingPowerCue.rung(fullPx: full, cuePx: cue, room: Float(room))
    }
}

/// Focus's divider line (RidingScreen.divider): 1 pt of outline, 6 above and 8 below.
struct RidingDivider: View {
    static let ABOVE: CGFloat = 6, BELOW: CGFloat = 8
    var body: some View {
        Rectangle().fill(VoltPalette.outline).frame(height: 1).padding(.top, RidingDivider.ABOVE).padding(.bottom, RidingDivider.BELOW)
    }
}

// MARK: Focus

struct RidingFocusFrame: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    /// RidingFocus.SHORT_HEIGHT_DP: a window this short sideways puts the speed's unit beside it.
    let short: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    private var s: RidingSnapshot { model.snapshot }
    private var large: Bool { RidingWindow.largeText(typeSize) }

    private func shown(_ spot: String) -> RidingShown? { s.spots[spot].flatMap { s.readings[$0] } }

    /// The battery's gauge in a Focus spot (Cell.fitGauge with RidingFocus.gaugeFor): segments beside the number in the
    /// highlight and the battery row, a strip under the big number, a bar under a bottom tile's; only while the spot holds
    /// the battery, so another reading keeps the cell's full size.
    private func gauge(_ spot: String) -> RidingFocus.Gauge? {
        s.spots[spot] == RidingLayout.BATTERY ? RidingFocus.gaugeFor(spot) : nil
    }

    /// The highlight: it may grow into spare room up to the big number's 200 (Cell.grows(big)); a battery there keeps its
    /// segments beside the number.
    @ViewBuilder private var highlight: some View {
        let grow = model.highlightGrow(s.spots["highlight"], cap: 200)
        if gauge("highlight") == .BESIDE {
            RidingBesideCell(shown: shown("highlight") ?? RidingShown(), maxSize: 84, grow: grow)
        } else {
            RidingCell(shown: shown("highlight"), maxSize: 84, grow: grow)
        }
    }

    var body: some View {
        if side {
            // Speed and the power readout share the left column, so each reading on the right keeps a large number.
            RidingWeights(axis: .horizontal, spacing: 24) {
                RidingWeights {
                    head.ridingWeight(2.3)
                    RidingDivider()
                    RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.ridingWeight(1)
                }
                .ridingWeight(1.1)
                RidingWeights {
                    highlight.ridingWeight(1.1)
                    RidingDivider()
                    batteryRow.ridingWeight(1)
                    RidingDivider()
                    bottomRow.ridingWeight(1)
                }
                .ridingWeight(1)
            }
        } else {
            RidingWeights {
                head.ridingWeight(3.4)
                RidingDivider()
                highlight.ridingWeight(1.5)
                RidingDivider()
                batteryRow.ridingWeight(1.35)
                RidingDivider()
                bottomRow.ridingWeight(1.25)
                RidingDivider()
                RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.ridingWeight(1.3)
            }
        }
    }

    /// The big number and its chips' rows. "Last 18.4 mph" under the number keeps its line while hidden, so the number never
    /// jumps as the link drops, and goes only where the big reading isn't the speed (showSpeedLast: INVISIBLE or GONE).
    private var head: some View {
        let speed = s.spots["big"] == RidingLayout.SPEED
        return RidingFocusHead(model: model, big: s.spots["big"], unitBelow: !(side && short), belowRoom: speed, gauge: gauge("big")) {
            RidingCell(shown: shown("big"), maxSize: 200, unitBelow: !(side && short), below: speed ? s.speedLast : nil, belowRoom: speed,
                       gauge: gauge("big"))
        }
    }

    /// The battery row: the battery with its segments beside the number while they fit (fitGauge(BESIDE)); any other
    /// reading as a plain cell.
    @ViewBuilder private var batteryRow: some View {
        if gauge(RidingFocus.BATTERY_ROW) == .BESIDE {
            RidingBesideCell(shown: shown(RidingFocus.BATTERY_ROW) ?? RidingShown(), maxSize: 84)
        } else {
            RidingCell(shown: shown(RidingFocus.BATTERY_ROW), maxSize: 84)
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 14) {
            ForEach(RidingFocus.bottomRow(largeText: large), id: \.self) { spot in
                RidingCell(shown: shown(spot), maxSize: 60, gauge: gauge(spot))
            }
        }
    }
}

extension RidingShown {
    /// Which content this is (from its first rung), for the battery's segments.
    var content: String? { percent.isNaN ? nil : RidingLayout.BATTERY }
}

// MARK: Halo

/// A reading as a card (Cell.card): a rounded surface, the number under its name, a bar under a battery.
struct RidingCard: View {
    let shown: RidingShown?
    let maxSize: CGFloat
    /// Cell.inline: the name beside the number and no bar, so the number keeps its size in a short card.
    var inline = false
    /// Its place in a name group and its reading's content key (RidingCell's).
    var member: Int? = nil
    var content: String? = nil
    /// The range card's battery gauge (fitGauge(BAR_BELOW)) and growth (grows); nil for the tiles, whose battery always
    /// has its bar (addBelow(Meter)).
    var gauge: RidingFocus.Gauge? = nil
    var grow: RidingGrow? = nil
    @Environment(\.ridingLearning) private var learningHook
    var body: some View {
        Group {
            if inline {
                let s = shown ?? RidingShown()
                HStack(spacing: 8) {
                    RidingLadder(rungs: s.rungs, size: RidingMetrics.labelSize, color: VoltPalette.muted, icon: s.icon,
                                 member: member, content: content, cue: s.inferredWatts != nil, learning: s.learning)
                    RidingNumber(shown: s, maxSize: maxSize, middle: true).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(s.spokenReading)
                .ridingLearningTap(s, hook: learningHook)
            } else {
                VStack(alignment: .leading, spacing: CGFloat(RidingFocus.BELOW_GAP_DP)) {
                    RidingCell(shown: shown, maxSize: maxSize, member: member, content: content, gauge: gauge, grow: grow)
                    if gauge == nil, let b = shown, !b.percent.isNaN { RidingMeter(shown: b) }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Cell.card: 20 pt corners in the card colour.
        .background(RoundedRectangle(cornerRadius: 20).fill(RidingColors.card))
    }
}

/// A battery's bar under a number (Meter): an 8 pt rounded track in raised (Dark) or outline (Light), filled to its share
/// in the band's colour (dim while stale), never narrower than its own height once it has any.
struct RidingMeter: View {
    let shown: RidingShown
    var body: some View {
        let share = RidingMeter.share(shown.percent)
        Canvas { ctx, size in
            let h = size.height
            guard size.width > 0, h > 0 else { return }
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: h / 2), with: .color(RidingGaugeColors.segmentOff))
            guard share > 0 else { return }
            let fill = CGRect(x: 0, y: 0, width: Swift.max(h, size.width * share), height: h)
            ctx.fill(Path(roundedRect: fill, cornerRadius: h / 2), with: .color(RidingSegments.color(shown)))
        }
        .frame(height: CGFloat(RidingFocus.BAR_HEIGHT_DP))
        .accessibilityHidden(true)
    }

    /// Meter.set: RidingFrames.share of the percent out of 100 (none for no reading).
    static func share(_ percent: Double) -> CGFloat {
        CGFloat(RidingFrames.share(percent.isFinite ? percent : nil, 100))
    }
}

/// Two small readings side by side on one card, each name beside its number (strip, Cell.inline).
struct RidingStrip: View {
    let readings: [RidingShown?]
    /// Each reading's content key: small readings side by side show their names one way, both names or both icons
    /// (RidingScreen.strip's NameGroup).
    var contents: [String?] = []
    @Environment(\.ridingLearning) private var learningHook
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(readings.enumerated()), id: \.offset) { i, r in
                if i > 0 { Rectangle().fill(VoltPalette.outline).frame(width: 1).padding(.vertical, 8) }
                let s = r ?? RidingShown()
                HStack(spacing: 8) {
                    RidingLadder(rungs: s.rungs, size: RidingMetrics.labelSize, color: VoltPalette.muted, icon: s.icon,
                                 member: i, content: i < contents.count ? contents[i] : nil, cue: s.inferredWatts != nil, learning: s.learning)
                    RidingNumber(shown: s, maxSize: 30, middle: true).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(s.spokenReading)
                .ridingLearningTap(s, hook: learningHook)
            }
        }
        .ridingNameGroup()
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 18).fill(RidingColors.card))
    }
}

struct RidingHalo: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    /// The window is under RidingFocus.SHORT_HEIGHT_DP tall: sideways, the strip, range and tiles take less height.
    var short = false

    /// RidingScreen.halo's margins. Upright: the range right under the ring, 8 to the tiles, 10 to the strip and the power
    /// readout, 8 to the chips. Sideways: the middle column 12 after the left one, the readings 16 after the middle.
    enum Gap {
        static let range: CGFloat = 0, tiles: CGFloat = 8, strip: CGFloat = 10, power: CGFloat = 10, chips: CGFloat = 8
        static let middle: CGFloat = 12, readings: CGFloat = 16
    }
    /// Sideways sizes, the short window's second (RidingScreen.halo): the strip's height and the range's and tiles' largest
    /// number.
    static func sideSizes(short: Bool) -> (strip: CGFloat, range: CGFloat, tiles: CGFloat) { short ? (40, 64, 52) : (48, 96, 84) }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLearning) private var learningHook
    private var s: RidingSnapshot { model.snapshot }
    private func shown(_ spot: String) -> RidingShown? { s.spots[spot].flatMap { s.readings[$0] } }
    /// The range's battery bar (range.fitGauge(BAR_BELOW)) and its growth up to the ring's 150 (range.grows(big)).
    private var rangeGauge: RidingFocus.Gauge? { s.spots["highlight"] == RidingLayout.BATTERY ? .BAR_BELOW : nil }
    private var rangeGrow: RidingGrow? { model.highlightGrow(s.spots["highlight"], cap: 150) }
    private var strip: [String] { RidingFrames.haloStrip(largeText: RidingWindow.largeText(typeSize) && !side).filter { s.spots[$0].map(RidingLayout.shows) ?? false } }

    var body: some View {
        if side {
            let sizes = RidingHalo.sideSizes(short: short)
            RidingWeights(axis: .horizontal) {
                // The whole column is the stopped controls' slot: too narrow for a row, they stack at its foot, up over
                // its empty top (RidingScreen.halo: stoppedOver(left, true)).
                RidingStoppedOver(model: model, stacked: true) {
                    RidingWeights {
                        Color.clear.ridingWeight(1.4)
                        RidingPowerReadout(snapshot: s).ridingWeight(1)
                    }
                }
                .ridingWeight(0.62)
                RidingWeights {
                    ring.ridingWeight(1)
                    if !strip.isEmpty { RidingStrip(readings: strip.map(shown), contents: strip.map { s.spots[$0] }).frame(height: sizes.strip) }
                }
                .ridingWeight(1.25).ridingGap(Gap.middle)
                RidingWeights(spacing: 10) {
                    RidingCard(shown: shown("highlight"), maxSize: sizes.range, gauge: rangeGauge, grow: rangeGrow).ridingWeight(1)
                    tiles(sizes.tiles).ridingWeight(1)
                    if s.chipsOn { RidingChipRow(model: model, spots: RidingFrames.HALO_CHIPS) }
                }
                .ridingWeight(1.15).ridingGap(Gap.readings)
            }
        } else {
            RidingWeights {
                ring.ridingWeight(3.3)
                RidingCell(shown: shown("highlight"), maxSize: 76, gauge: rangeGauge, grow: rangeGrow).ridingWeight(1.25).ridingGap(Gap.range)
                tiles(56).ridingWeight(1.25).ridingGap(Gap.tiles)
                if !strip.isEmpty {
                    RidingStrip(readings: strip.map(shown), contents: strip.map { s.spots[$0] }).ridingWeight(0.62).ridingGap(Gap.strip)
                }
                RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.ridingWeight(1.05).ridingGap(Gap.power)
                if s.chipsOn { RidingChipRow(model: model, spots: RidingFrames.HALO_CHIPS).ridingGap(Gap.chips) }
            }
        }
    }

    /// The ring with the speed in its middle (.64 by .46 of it, centred at .49) and its caption at .86 (Ring.onLayout).
    private var ring: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height)
            let top = (g.size.height - side) / 2
            ZStack(alignment: .topLeading) {
                RidingRing(share: s.ringShare, maxShare: s.ringMaxShare, averageShare: s.ringAverageShare, color: RidingColors.ringColor(s.ringTone),
                           gradient: s.ringTone == .text, input: RidingHalo.glide(s))
                    .frame(width: side, height: side)
                    .position(x: g.size.width / 2, y: top + side / 2)
                RidingNumber(shown: shown("big") ?? RidingShown(), maxSize: 150, unitBelow: true, centered: true,
                             learning: shown("big")?.learning ?? .NONE)
                    .frame(width: side * 0.64, height: side * 0.46)
                    .position(x: g.size.width / 2, y: top + side * 0.49)
                if let caption = s.ringCaption {
                    RidingLadder(rungs: [caption], size: RidingMetrics.labelSize, weight: .medium,
                                 color: s.ringCaptionDim ? RidingColors.dim : VoltPalette.muted)
                        .frame(width: side * 0.62)
                        .position(x: g.size.width / 2, y: top + side * 0.86)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(RidingHalo.spoken(shown("big"), s))
        // The big reading's name is hidden (Cell.hideLabel): its "?" sits at the value's upper right (council 2.0.8 P3),
        // and as Android's big Cell, its tap opens the still-learning sheet.
        .ridingLearningTap(shown("big"), hook: learningHook)
    }

    /// What the ring glides to (Ring.show): power followed with its sign (regen as a negative share), speed and battery
    /// retargeted on each new sample.
    static func glide(_ s: RidingSnapshot) -> GaugeInput {
        GaugeInput(present: s.ringPresent, value: s.ringRegen ? -Double(s.ringShare) : Double(s.ringShare), sampleMs: s.ringSampleMs,
                   intervalMs: s.ringIntervalMs, follows: s.ringFollows)
    }

    /// What VoiceOver reads for the ring: the big reading, then its caption (this ride's max, the last speed, or the
    /// battery said with its name), as Android's caption is its own TalkBack item.
    static func spoken(_ big: RidingShown?, _ s: RidingSnapshot) -> String {
        let reading = big?.spokenReading ?? ""
        guard let caption = s.ringCaptionSpoken ?? s.ringCaption, !caption.isEmpty else { return reading }
        return reading.isEmpty ? caption : reading + ", " + caption
    }

    /// The two tiles under the ring show their names one way: both names, or both icons. The range above them is full
    /// width and decides alone (RidingScreen.halo's NameGroup).
    private func tiles(_ maxSize: CGFloat) -> some View {
        HStack(spacing: 12) {
            ForEach(Array(RidingFrames.TILES.enumerated()), id: \.offset) { i, spot in
                RidingCard(shown: shown(spot), maxSize: maxSize, member: i, content: s.spots[spot])
            }
        }
        .ridingNameGroup()
    }
}

// MARK: Trace

struct RidingTrace: View {
    @ObservedObject var model: RidingModel
    let side: Bool
    /// The window is under RidingFocus.SHORT_HEIGHT_DP tall: sideways, the cards go inline.
    let short: Bool
    @Environment(\.ridingLearning) private var learningHook
    private var s: RidingSnapshot { model.snapshot }
    private func shown(_ spot: String) -> RidingShown? { s.spots[spot].flatMap { s.readings[$0] } }
    /// The range's battery bar (range.fitGauge(BAR_BELOW)) and its growth up to the big number's 120 or 150 (grows(big)).
    private var rangeGauge: RidingFocus.Gauge? { s.spots["highlight"] == RidingLayout.BATTERY ? .BAR_BELOW : nil }
    private var rangeGrow: RidingGrow? { model.highlightGrow(s.spots["highlight"], cap: side ? 120 : 150) }

    /// The big number with "Last 18.4 mph" under it (showSpeedLast, B N2): while the big reading is the speed the line keeps
    /// its room when hidden (INVISIBLE), so the number never grows and shrinks as the link drops; under any other reading
    /// it's gone (GONE).
    private var head: some View {
        let speed = s.spots["big"] == RidingLayout.SPEED
        let last = speed ? s.speedLast : nil
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                RidingNumber(shown: shown("big") ?? RidingShown(), maxSize: side ? 120 : 150, unitBelow: !(side && short),
                             learning: shown("big")?.learning ?? .NONE)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if speed {
                    RidingLadder(rungs: [last ?? " "], size: RidingMetrics.labelSize, color: RidingColors.dim)
                        .opacity(last == nil ? 0 : 1)
                        .accessibilityHidden(last == nil)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(shown("big")?.spokenReading ?? "")
            // Its name is hidden, so its "?" sits at the value (council 2.0.8 P3); the tap opens the sheet as the cell's.
            .ridingLearningTap(shown("big"), hook: learningHook)
            if s.chipsOn { RidingChipColumn(model: model, spots: RidingFrames.TRACE_COLUMN) }
        }
    }

    private var chart: some View { RidingChart(snapshot: s, content: s.spots["trace"] ?? RidingLayout.TRACE_SPEED_POWER) }

    private func tiles(_ maxSize: CGFloat, inline: Bool = false) -> some View {
        HStack(spacing: 12) {
            ForEach(RidingFrames.TILES, id: \.self) { spot in RidingCard(shown: shown(spot), maxSize: maxSize, inline: inline) }
        }
    }

    var body: some View {
        if side {
            RidingWeights(axis: .horizontal, spacing: 18) {
                RidingWeights(spacing: 8) {
                    head.ridingWeight(1)
                    chart.ridingWeight(1.35)
                }
                .ridingWeight(1.35)
                RidingWeights(spacing: 10) {
                    RidingCard(shown: shown("highlight"), maxSize: short ? 60 : 96, gauge: rangeGauge, grow: rangeGrow).ridingWeight(1)
                    tiles(short ? 48 : 84, inline: short).ridingWeight(1)
                    RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.ridingWeight(0.9)
                }
                .ridingWeight(1)
            }
        } else {
            RidingWeights(spacing: 10) {
                head.ridingWeight(2)
                // RidingScreen.trace upright: the chart 6 under the head, the rest 10 apart.
                chart.ridingWeight(2.5).ridingGap(RidingChart.HEAD_GAP)
                RidingCard(shown: shown("highlight"), maxSize: 72, gauge: rangeGauge, grow: rangeGrow).ridingWeight(1.25)
                tiles(56).ridingWeight(1.25)
                RidingStoppedOver(model: model) { RidingPowerReadout(snapshot: s) }.ridingWeight(1.05)
            }
        }
    }
}

/// Trace's chart (TraceView.onDraw): the key across the top (each entry only while it fits whole), the last minute of
/// speed and power between, each unbroken run a line and a gap left as a gap, and the time axis along the bottom.
/// VoiceOver hears what it shows (TraceView's riding_trace_description), whichever lines it draws.
struct RidingChart: View {
    static var spoken: String { TextCatalog.string("riding_trace_description") }
    /// A lone point's dot and the newest speed's dot (TraceView.onDraw: 2.5 and 5 dp radii).
    static let LONE_RADIUS: CGFloat = 2.5, NOW_RADIUS: CGFloat = 5
    /// The key's and the time axis's text size (labelSp(14)), and the chart's gap under Trace's head upright.
    static let TEXT_SIZE: CGFloat = 14, HEAD_GAP: CGFloat = 6
    static func dot(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }
    let snapshot: RidingSnapshot
    let content: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.ridingLabelCap) private var labelCap
    var body: some View {
        let font = RidingType.uiFont(.medium, RidingChart.TEXT_SIZE, typeSize, cap: labelCap)
        let showsSpeed = content != RidingLayout.TRACE_POWER, showsPower = content != RidingLayout.TRACE_SPEED
        Canvas { context, size in
            let pad: CGFloat = 14
            let lineH = font.lineHeight
            func label(_ text: String, _ color: Color, x: CGFloat, baseline: CGFloat) {
                let r = context.resolve(Text(text).font(.custom(font.fontName, fixedSize: font.pointSize)).foregroundColor(color))
                let m = r.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
                context.draw(r, in: CGRect(x: x, y: baseline - r.firstBaseline(in: m), width: m.width, height: m.height))
            }
            func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
            // The key: Speed, Power, Regen.
            var key: [(String, Color)] = []
            if showsSpeed { key.append((TextCatalog.string("riding_label_speed"), VoltPalette.text)) }
            if showsPower { key.append((TextCatalog.string("riding_label_power"), VoltPalette.accent)); key.append((TextCatalog.string("riding_trace_regen"), VoltPalette.ok)) }
            var x = pad
            let keyBaseline = pad + font.ascender
            for (name, color) in key {
                let need = 22 + width(name)
                if x + need > size.width - pad { break }
                let sy = keyBaseline - lineH * 0.3
                context.fill(Path(roundedRect: CGRect(x: x, y: sy - 2, width: 16, height: 4), cornerRadius: 2), with: .color(color))
                label(name, VoltPalette.muted, x: x + 22, baseline: keyBaseline)
                x += need + 16
            }
            // The time axis.
            let axisBaseline = size.height - pad + font.descender
            let start = TextCatalog.string("riding_trace_start"), end = TextCatalog.string("riding_trace_now")
            label(start, RidingColors.dim, x: pad, baseline: axisBaseline)
            label(end, RidingColors.dim, x: size.width - pad - width(end), baseline: axisBaseline)
            let plotTop = pad + lineH + 10, plotBottom = axisBaseline - font.ascender - 8
            let plotH = plotBottom - plotTop, plotW = size.width - pad * 2
            guard plotH > 12, plotW > 0 else { return }
            let now = snapshot.nowMs
            func point(_ p: RidingValues.TracePoint, _ y: Float) -> CGPoint {
                CGPoint(x: pad + CGFloat(RidingFrames.x(p.t, now)) * plotW, y: plotTop + CGFloat(y) * plotH)
            }
            func runs(_ points: [RidingValues.TracePoint], y: (RidingValues.TracePoint) -> Float, color: Color) {
                for run in RidingFrames.runs(points) {
                    if run.count == 1, let p = run.first {
                        let c = point(p, y(p))
                        context.fill(Path(ellipseIn: RidingChart.dot(c, RidingChart.LONE_RADIUS)), with: .color(color))
                        continue
                    }
                    var path = Path()
                    for (i, p) in run.enumerated() { if i == 0 { path.move(to: point(p, y(p))) } else { path.addLine(to: point(p, y(p))) } }
                    context.stroke(path, with: .color(color), lineWidth: 3)
                }
            }
            let zero = plotTop + CGFloat(RidingFrames.TRACE_ZERO) * plotH
            if showsPower {
                // Power as areas from the zero line (TraceView.area): draw in the accent above it, regen in the key's
                // green below it, and a part whose direction isn't confirmed in muted grey; each run split where that changes.
                let scale = RidingValues.PowerScale(drawW: snapshot.scaleDrawW, regenW: snapshot.scaleRegenW)
                for run in RidingFrames.runs(snapshot.powerTrace) where !run.isEmpty {
                    var from = 0
                    for i in 1...run.count {
                        if i < run.count && run[i].directionUnconfirmed == run[from].directionUnconfirmed { continue }
                        let part = Array(run[(from > 0 ? from - 1 : 0)..<i])
                        var area = Path()
                        let firstX = point(part[0], 0).x
                        area.move(to: CGPoint(x: firstX, y: zero))
                        var lastX = firstX
                        for p in part { let q = point(p, RidingFrames.powerY(p.value, scale)); area.addLine(to: q); lastX = q.x }
                        area.addLine(to: CGPoint(x: lastX, y: zero))
                        area.closeSubpath()
                        if run[from].directionUnconfirmed {
                            context.fill(area, with: .color(VoltPalette.muted.opacity(150.0 / 255)))
                        } else {
                            var above = context
                            above.clip(to: Path(CGRect(x: pad, y: plotTop, width: plotW, height: zero - plotTop)))
                            above.fill(area, with: .linearGradient(Gradient(colors: [VoltPalette.accent.opacity(220.0 / 255), RidingGaugeColors.accentDeep.opacity(70.0 / 255)]),
                                                                    startPoint: CGPoint(x: 0, y: plotTop), endPoint: CGPoint(x: 0, y: zero)))
                            var below = context
                            below.clip(to: Path(CGRect(x: pad, y: zero, width: plotW, height: plotTop + plotH - zero)))
                            below.fill(area, with: .color(VoltPalette.ok.opacity(200.0 / 255)))
                        }
                        from = i
                    }
                }
                // The zero line over the areas, on a chart that shows power.
                context.fill(Path(CGRect(x: pad, y: zero - 0.5, width: plotW, height: 1)), with: .color(VoltPalette.outline))
            }
            if showsSpeed {
                let units = UnitPreferences.units()
                let y: (RidingValues.TracePoint) -> Float = { RidingFrames.speedY($0.value, snapshot.ringTop, units) }
                runs(snapshot.speedTrace, y: y, color: VoltPalette.text)
                // The newest speed as a dot, where the line ends now.
                if let last = snapshot.speedTrace.last {
                    context.fill(Path(ellipseIn: RidingChart.dot(point(last, y(last)), RidingChart.NOW_RADIUS)), with: .color(VoltPalette.text))
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 20).fill(RidingColors.card))
        .accessibilityElement()
        .accessibilityLabel(Self.spoken)
    }
}
