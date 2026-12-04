// Clean Home's recording moment, the Ride clock (RecordingFit.java, line for line): its sizes from Ollie's mock-up (a
// 390x844 dp phone whose top area is 358 by 342 dp), how the top area's fixed height is shared between the head row, the
// time, the speed ribbon, the readings and the Open riding mode button, the ribbon's trace from the recording's own
// points, the readings row's columns, and the narrow-label ladders. Points on the iPhone stand for Android's dp; the
// text scale is Volt's own size times the system's, as TopArea takes it. Times subtract as Java's longs do (wrapping), so
// a damaged journal's time never traps.

import Foundation

public enum RecordingFit {
    /// A reading the moment has no value for, as Just back's tiles show one.
    public static let DASH = "—"

    /// The mock-up's top area: 358 dp of content in a 390 dp phone, 342 dp high.
    public static let REF_WIDTH_DP: Float = 358, REF_HEIGHT_DP: Float = 342
    /// The head row's least height, the gaps between the parts, and the room the mock-up leaves under the button.
    public static let HEAD_DP = 28, GAP_DP = 10, BOTTOM_DP = 12
    /// The least gap, where the area is too short for the time at its floor with the usual gaps.
    public static let MIN_GAP_DP = 4
    /// The ribbon: its height at the reference, the least it shows at, its most, its corner.
    public static let RIBBON_DP = 92, MIN_RIBBON_DP = 56, MAX_RIBBON_DP = 132, RIBBON_RADIUS_DP = 16
    /// The readings row's least height at 1x and the button's height (the mock-up's 50 dp).
    public static let STATS_DP = 44, BUTTON_DP = 50
    /// The time: 78 at the reference, its line box 76 (the mock-up's line-height), growth cap and floor.
    public static let CLOCK_SP: Float = 78, CLOCK_LINE: Float = 76 / 78, CLOCK_MAX_GROWTH: Float = 1.15, CLOCK_FLOOR_SP: Float = 36
    /// Text sizes at 1x: "Recording", "Started", the ribbon's labels, a reading's label and value, the button's words.
    public static let HEAD_SP: Float = 15, STARTED_SP: Float = 14, RIBBON_LABEL_SP: Float = 12.5, LABEL_SP: Float = 13,
                      VALUE_SP: Float = 20, BUTTON_SP: Float = 16
    /// A value's unit, as the mock-up's 13 px unit beside a 20 px value.
    public static let UNIT_RATIO: Float = 13 / 20
    /// The ribbon's line width, its fill's alpha (of 255), the now dot and its ring, the head row's dot.
    public static let LINE_DP: Float = 1.8
    public static let FILL_ALPHA = 18, NOW_DOT_DP = 10, NOW_RING_DP = 3, DOT_DP = 9
    /// The ribbon's inset at the right, its baseline above the bottom, its labels' top and side insets.
    public static let RIBBON_END_DP = 12, BASELINE_DP = 2, LABEL_TOP_DP = 8, LABEL_SIDE_DP = 12
    /// The plotted line keeps this much under the labels.
    public static let PLOT_TOP_GAP_DP = 12
    /// One trace point per this many dp of the ribbon's width.
    public static let TRACE_STEP_DP: Float = 2
    /// The least top of the speed scale (km/h).
    public static let MIN_SCALE_KMH = 20.0
    /// How often the ribbon is read again while the moment shows (ms).
    public static let RIBBON_EVERY_MS: Int64 = 5000
    /// Saira's line (ascent and descent, 1135 + 439 per 1000 units of size).
    public static let LINE_EM: Float = 1.574
    /// The mock-up's line heights for a reading's label (13 over 1.25) and value (20 over 1.15).
    public static let LABEL_LINE: Float = 1.25, VALUE_LINE: Float = 1.15
    /// The button's least padding above and below its words.
    public static let BUTTON_PAD_DP = 8
    /// See untilNextSecond.
    public static let TICK_SLACK_MS: Int64 = 15

    /// RecordingFit.growth: as much as the area grew in both directions from the reference, from 1 up to the cap.
    public static func growth(_ contentDp: Float, _ areaDp: Float) -> Float {
        if contentDp.isNaN || areaDp.isNaN { return 1 }
        let grown = min(contentDp / REF_WIDTH_DP, areaDp / REF_HEIGHT_DP)
        return max(1, min(CLOCK_MAX_GROWTH, grown))
    }

    /// RecordingFit.clockDp: the time's size (not grown again by the text scale).
    public static func clockDp(_ contentDp: Float, _ areaDp: Float, _ textScale: Float) -> Float {
        let scale: Float = textScale.isNaN || textScale <= 0 ? 1 : textScale
        return CLOCK_SP * min(CLOCK_MAX_GROWTH, max(growth(contentDp, areaDp), scale))
    }

    /// The time's floor: CLOCK_FLOOR_SP, never over its full size.
    public static func clockFloorDp(_ fullDp: Float) -> Float { min(fullDp, CLOCK_FLOOR_SP) }

    /// The time's line box for a size (76 for 78).
    public static func lineBox(_ size: Float) -> Int { TopArea.round(size * CLOCK_LINE) }

    /// RecordingFit.clockFit: `top` where the time fits its room, else the size its width shrinks to, not under `floor`.
    public static func clockFit(_ top: Float, _ floor: Float, _ widthAtTop: Float, _ room: Float) -> Float {
        if widthAtTop <= room || widthAtTop <= 0 { return top }
        if room <= 0 { return floor }
        let shrunk: Float = (top * room / widthAtTop * 100).rounded(.down) / 100
        return max(floor, shrunk)
    }

    /// RecordingFit.split: how the height left once the head row, the readings, the button and their gaps have theirs is
    /// shared between the time's box, the ribbon and the room under the button. Returns [time box, ribbon, ribbon gap,
    /// under the button].
    public static func split(_ room: Int, clockFull: Int, clockFloor: Int, ribbonFull: Int, ribbonMin: Int, ribbonMax: Int,
                             gap: Int, bottom: Int) -> [Int] {
        let left = max(0, room)
        let besideRibbon = clockFull + gap
        if left - besideRibbon - bottom >= ribbonFull {
            let ribbon = min(max(ribbonFull, ribbonMax), left - besideRibbon - bottom)
            return [clockFull, ribbon, gap, left - besideRibbon - ribbon]
        }
        if left - besideRibbon >= ribbonFull { return [clockFull, ribbonFull, gap, left - besideRibbon - ribbonFull] }
        if left - besideRibbon >= ribbonMin { return [clockFull, left - besideRibbon, gap, 0] }
        let box = min(clockFull, max(min(clockFull, clockFloor), left))
        return [box, 0, 0, max(0, left - box)]
    }

    /// The end of RecordingFit.layout: the room under the last part (`bottom`) is shared between that room and the
    /// `gaps` gaps between the parts, so no stretch of it reads as a band. With a ribbon only what passes the mock-up's
    /// 12 dp is shared. Returns what each gap takes over its own size, and what stays under the last part.
    public static func spread(bottom: Int, ribbon: Int, gaps: Int) -> (spread: Int, bottom: Int) {
        let extra = ribbon > 0 ? max(0, bottom - BOTTOM_DP) : max(0, bottom)
        let each = extra / (max(0, gaps) + 1)
        return (each, bottom - max(0, gaps) * each)
    }

    private static func scale(_ textScale: Float) -> Float { textScale.isNaN || textScale <= 0 ? 1 : max(1, textScale) }

    /// The head row's height: the mock-up's 28, or its text's line where that is taller.
    public static func headDp(_ textScale: Float) -> Int {
        let line: Float = HEAD_SP * scale(textScale) * LINE_EM
        return Int(max(Float(HEAD_DP), line).rounded(.up))
    }

    /// The readings row's height: the mock-up's 44, or a label's line over a value's line where that is taller.
    public static func statsDp(_ textScale: Float) -> Int {
        let lines: Float = LABEL_SP * LABEL_LINE + VALUE_SP * VALUE_LINE
        return Int(max(Float(STATS_DP), lines * scale(textScale)).rounded(.up))
    }

    /// The button's height: the mock-up's 50 (a 48 dp target at least), or its words' line with its padding.
    public static func buttonDp(_ textScale: Float) -> Int {
        let line: Float = BUTTON_SP * scale(textScale) * LINE_EM + Float(2 * BUTTON_PAD_DP)
        return Int(max(Float(BUTTON_DP), line).rounded(.up))
    }

    /// The moment's parts in dp for an area (RecordingFit.Layout).
    public struct Layout: Equatable, Sendable {
        /// stats is 0 where the readings row gave way, with its gap.
        public let head, clock, ribbon, ribbonGap, stats, button, bottom: Int
        /// The gap between the parts: GAP_DP, less only where the area is too short for it.
        public let gap: Int
        /// What each gap between the parts takes over `gap`, so the room left never makes one band.
        public let spread: Int
        /// The time's text size: full, or what its box holds when the area is short, never under its floor.
        public let clockSize: Float

        /// The gaps between the parts: three, or four with the ribbon, one fewer without the readings.
        public var gaps: Int { (ribbon > 0 ? 4 : 3) - (stats > 0 ? 0 : 1) }
        /// The readings row's gap above it: `gap`, none where the row gave way.
        public var statsGap: Int { stats > 0 ? gap : 0 }
        /// Everything the parts and their gaps take, the room under the button included.
        public var total: Int {
            let parts = head + clock + ribbon + stats + button
            return parts + gap + ribbonGap + statsGap + gap + bottom + gaps * spread
        }
        /// The largest stretch the time's box leaves empty above or below its text.
        public var clockSpare: Float { max(0, (Float(clock) - clockSize * CLOCK_LINE) / 2) }
    }

    /// RecordingFit.layout: the head row, the readings and the button take their heights, and the time and the ribbon
    /// share the rest by `split`. Where even closed-up gaps leave the time short of its floor, the readings give way.
    public static func layout(_ areaDp: Int, _ contentDp: Float, _ textScale: Float) -> Layout {
        let head = headDp(textScale), button = buttonDp(textScale)
        var stats = statsDp(textScale)
        let full = clockDp(contentDp, Float(areaDp), textScale)
        let clockFull = lineBox(full), clockFloor = lineBox(clockFloorDp(full))
        var parts = 3, fixed = head + stats + button, gap = GAP_DP
        var room = areaDp - fixed - parts * gap
        func closeUp() {
            if room < clockFloor {
                let short = Double(clockFloor - room) / Double(parts)
                gap = max(MIN_GAP_DP, GAP_DP - Int(short.rounded(.up)))
                room = areaDp - fixed - parts * gap
            }
        }
        closeUp()
        if room < clockFloor {
            stats = 0
            parts = 2
            fixed = head + button
            gap = GAP_DP
            room = areaDp - fixed - parts * gap
            closeUp()
        }
        var split = split(room, clockFull: clockFull, clockFloor: clockFloor, ribbonFull: RIBBON_DP, ribbonMin: MIN_RIBBON_DP,
                          ribbonMax: MAX_RIBBON_DP, gap: gap, bottom: BOTTOM_DP)
        if gap < GAP_DP && split[0] > clockFloor { split[3] += split[0] - clockFloor; split[0] = clockFloor }
        let size: Float = split[0] >= clockFull ? full : max(clockFloorDp(full), min(full, Float(split[0]) / CLOCK_LINE))
        let gaps = parts + (split[1] > 0 ? 1 : 0)
        let shared = spread(bottom: split[3], ribbon: split[1], gaps: gaps)
        return Layout(head: head, clock: split[0], ribbon: split[1], ribbonGap: split[2], stats: stats, button: button,
                      bottom: shared.bottom, gap: gap, spread: shared.spread, clockSize: size)
    }

    /// Whether "Started 9:24 AM" stays in the head row: it fits on the one line beside the dot and "Recording".
    public static func startedFits(_ recordingWidth: Float, _ startedWidth: Float, _ gap: Float, _ room: Float) -> Bool {
        startedWidth > 0 && recordingWidth + gap + startedWidth <= room
    }

    /// The narrow-label ladder: the first rung (widths, longest first) that fits room, else the last. Before the first
    /// layout (room <= 0) the first.
    public static func rung(_ widths: [Float], _ room: Float) -> Int {
        if widths.isEmpty { return -1 }
        if room <= 0 { return 0 }
        for (i, w) in widths.enumerated() where w <= room { return i }
        return widths.count - 1
    }

    /// The ribbon's line, normalised: x from 0 (the start) to 1 (now), y from 0 (stopped) to 1 (the scale's top).
    /// breaks[i] says the line does not join point i to the one before it.
    public struct Trace: Equatable, Sendable {
        public let x, y: [Float]
        public let breaks: [Bool]
        public let scaleKmh: Double
        public var count: Int { x.count }
        public var isEmpty: Bool { x.isEmpty }
    }

    /// The scale's top for the ride's fastest speed: that speed, never under MIN_SCALE_KMH.
    public static func scaleKmh(_ fastestKmh: Double) -> Double { fastestKmh.isFinite ? max(MIN_SCALE_KMH, fastestKmh) : MIN_SCALE_KMH }

    /// RecordingFit.trace: the ribbon's trace from the active ride's points across its wall-clock time from its start to
    /// now, in about `columns` buckets; a gap or a point with no speed breaks the line, never bridged.
    public static func trace(_ points: [RideStore.Point]?, startWallMs: Int64, nowWallMs: Int64, columns: Int) -> Trace {
        guard let points, !points.isEmpty, columns > 0 else { return Trace(x: [], y: [], breaks: [], scaleKmh: MIN_SCALE_KMH) }
        let span = max(1, max(nowWallMs, points[points.count - 1].wallMs) &- startWallMs)
        var sumX = [Double](repeating: 0, count: columns), sumY = [Double](repeating: 0, count: columns)
        var count = [Int](repeating: 0, count: columns)
        var gapIn = [Bool](repeating: false, count: columns)
        var fastest = 0.0
        var lastSegment: Int? = nil
        var missing = true
        for p in points {
            let at: Double = Double(max(0, p.wallMs &- startWallMs)) / Double(span)
            // Clamped before the conversion, as Java's (long) cast saturates: a damaged time never traps.
            let bucket = Int(min(Double(columns - 1), max(0, (at * Double(columns)).rounded(.down))))
            if let last = lastSegment, p.segment != last { gapIn[bucket] = true }
            lastSegment = p.segment
            guard let kmh = p.speedKmh, kmh.isFinite, kmh >= 0 else { missing = true; continue }
            if missing && count[bucket] == 0 { gapIn[bucket] = true }
            missing = false
            sumX[bucket] += at
            sumY[bucket] += kmh
            count[bucket] += 1
            fastest = max(fastest, kmh)
        }
        let scale = scaleKmh(fastest)
        var x: [Float] = [], y: [Float] = [], breaks: [Bool] = []
        var pending = false
        for b in 0..<columns {
            if count[b] == 0 { pending = pending || gapIn[b]; continue }
            x.append(Float(min(1, sumX[b] / Double(count[b]))))
            y.append(Float(min(1, sumY[b] / Double(count[b]) / scale)))
            breaks.append(x.count == 1 || pending || gapIn[b])
            pending = false
        }
        return Trace(x: x, y: y, breaks: breaks, scaleKmh: scale)
    }

    /// The recording's time so far (RecordingPill.elapsedMs), 0 with none.
    public static func elapsedMs(_ active: RideStore.Summary?, _ wallNowMs: Int64) -> Int64 {
        guard let active else { return 0 }
        return RecordingPill.elapsedMs(recordedElapsedMs: active.elapsedMs, startWallMs: active.startWallMs, wallNowMs: wallNowMs)
    }

    /// The time the moment shows: now, or once the ride has stopped and the moment holds it for the hand-off to Just
    /// back, its time at the stop (stopWallMs; -1 while it records), never later than now.
    public static func shownElapsedMs(_ active: RideStore.Summary?, stopWallMs: Int64, wallNowMs: Int64) -> Int64 {
        elapsedMs(active, stopWallMs >= 0 ? min(stopWallMs, wallNowMs) : wallNowMs)
    }

    /// How long until the time's next whole second, with TICK_SLACK_MS over it.
    public static func untilNextSecond(_ elapsedMs: Int64) -> Int64 {
        let into = ((max(0, elapsedMs) % 1000) + 1000) % 1000
        return 1000 - into + TICK_SLACK_MS
    }

    /// RecordingFit.row: the readings row's column widths and one value size. Equal thirds where every value fits its
    /// third; else the columns take the width their values need and the values get smaller together down to `floor`.
    /// Returns [size, width of each column...], or nil when even the floor needs more than `room`.
    public static func row(labels: [Float], values: [Float], pads: [Float], room: Float, top: Float, floor: Float) -> [Float]? {
        let n = values.count
        let equal: Float = room / Float(n)
        var fits = true
        for i in 0..<n where max(labels[i], values[i]) > equal - pads[i] { fits = false }
        if fits { return [top] + [Float](repeating: equal, count: n) }
        let step: Float = max(0.01, top / 200)
        var size = top
        while size >= floor - 1e-3 {
            var sum: Float = 0
            for i in 0..<n { sum += max(labels[i], values[i] * size / top) + pads[i] }
            if sum <= room {
                let extra: Float = (room - sum) / Float(n)
                var out: [Float] = [size]
                for i in 0..<n { out.append(max(labels[i], values[i] * size / top) + pads[i] + extra) }
                return out
            }
            size -= step
        }
        return nil
    }

    /// Why the service has paused saving the recording.
    public enum Pause: Sendable { case NONE, STORAGE_FULL, SAVE_FAILED }

    /// RecordingFit.headLadder: 0 "Recording" and the full words; 1 "Recording" and the short words; 2 the dot and the
    /// full words; 3 the dot and the short words; 4 even those don't fit (the short words, ellipsized).
    public static func headLadder(dot: Float, label: Float, gap: Float, full: Float, shorter: Float, width: Float) -> Int {
        if dot + label + gap + full <= width { return 0 }
        if dot + label + gap + shorter <= width { return 1 }
        if dot + gap + full <= width { return 2 }
        return dot + gap + shorter <= width ? 3 : 4
    }

    /// RecordingFit.look: the REC pill's look, and the problem look too while saving is paused.
    public static func look(_ elapsedMs: Int64, _ link: RidingFocus.Link, off: Bool, paused: Bool) -> RecordingPill.Look {
        let look = RecordingPill.look(elapsedMs, link, savedAgoMs: nil, automatic: false, off: off)
        return paused && look == .RECORDING ? .RECORDING_PROBLEM : look
    }

    /// RecordingFit.speedNowShown: a live reading taken no more than riding mode's SPEED_GONE_MS ago, the link good and
    /// the scooter on, and the ride being saved.
    public static func speedNowShown(live: Bool, capturedWallMs: Int64, wallNowMs: Int64, linkGood: Bool, paused: Bool) -> Bool {
        let age = wallNowMs &- capturedWallMs
        return live && linkGood && !paused && capturedWallMs > 0 && age <= RidingValues.SPEED_GONE_MS && age >= -RidingValues.SPEED_GONE_MS
    }

    /// RecordingFit.buttonParts: 2 the gauge and the chevron, 1 the gauge alone, 0 the words alone.
    public static func buttonParts(words: Float, room: Float, icon: Float, gap: Float, chevron: Float) -> Int {
        if words + icon + gap + gap + chevron <= room { return 2 }
        return words + icon + gap <= room ? 1 : 0
    }

    /// The number of trace buckets for a ribbon width in dp: about one per TRACE_STEP_DP.
    public static func columns(widthDp: Float) -> Int { max(1, TopArea.round(widthDp / TRACE_STEP_DP)) }
}
