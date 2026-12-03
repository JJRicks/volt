// What Volt has learned (LearnedCurveCard.Section): one card per charger the saved charges taught, or the empty card.
// Each card: the charger's title, how many recordings, the minutes-per-1% plot over each learned stretch, the coverage
// strip, the percent axis, the legend and the notes, all from LearnedCurveChart and LearnedCurveWords; spoken as one
// description, as Android's card is.

import SwiftUI
import VoltKit

struct LearnedBatterySection: View {
    /// Nil while the saved charges are being read.
    let summaries: [ChargeSessionStore.Summary]?

    var body: some View {
        let charts = LearnedCurveChart.of(summaries)
        VStack(spacing: VoltMetrics.cardGap) {
            if charts.isEmpty { LearnedCurveCardView(chart: nil) }
            else { ForEach(Array(charts.enumerated()), id: \.offset) { _, chart in LearnedCurveCardView(chart: chart) } }
        }
    }
}

enum LearnedColors {
    static let robust = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(chargeRGB: 0x3987E5) : UIColor(chargeRGB: 0x2A78D6) })
    static let provisional = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(chargeRGB: 0x184F95) : UIColor(chargeRGB: 0x86B6EF) })
    static let disagreeing = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(chargeRGB: 0xD95926) : UIColor(chargeRGB: 0xEB6834) })
    static func of(_ kind: ChargeSessionStore.Summary.Coverage) -> Color {
        switch kind {
        case .none, .jump: return VoltPalette.raised
        case .provisional: return provisional
        case .robust: return robust
        case .disagreeing: return disagreeing.opacity(90.0 / 255)
        }
    }
}

struct LearnedCurveCardView: View {
    let chart: LearnedCurveChart?

    var body: some View {
        let speed = chart?.any() ?? false
        VStack(alignment: .leading, spacing: 0) {
            Text(chart.map { LearnedCurveWords.title($0.charger) } ?? LearnedCurveWords.emptyTitle())
                .font(VoltType.rowTitle.font.weight(.bold)).foregroundStyle(VoltPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(chart.map { LearnedCurveWords.recordings($0.recordings) } ?? LearnedCurveWords.empty())
                .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.top, 3)
                .fixedSize(horizontal: false, vertical: true)
            if speed {
                Text(LearnedCurveWords.axis()).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).padding(.top, 12).padding(.bottom, 2)
            }
            LearnedPlot(chart: chart).padding(.top, speed ? 0 : 12)
            if !legend.isEmpty {
                ChargeChipFlow(spacing: 10) {
                    ForEach(Array(legend.enumerated()), id: \.offset) { _, entry in
                        HStack(spacing: 5) {
                            if let kind = entry.kind { LearnedSwatch(kind: kind).frame(width: 18, height: 10) }
                            else { Rectangle().fill(VoltPalette.text).frame(width: 2, height: 10).frame(width: 10) }
                            Text(entry.name).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                        }
                    }
                }
                .padding(.top, 10)
            }
            ForEach(Array(notes.enumerated()), id: \.offset) { index, line in
                Text(line).font(VoltType.cardCaption.font).foregroundStyle(VoltPalette.muted)
                    .padding(.top, index == 0 ? 10 : 3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VoltMetrics.cardRadius, style: .continuous).fill(VoltPalette.surface))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("learned-curve:" + (chart?.charger.rawValue.lowercased() ?? "empty"))
    }

    private struct Entry { let kind: ChargeSessionStore.Summary.Coverage?; let name: String }

    /// LearnedCurveCard.show's legend: shown with a plot, a finish recording, or disagreeing recordings.
    private var legend: [Entry] {
        guard let chart else { return [] }
        var out: [Entry] = []
        if chart.any() || chart.finishFrom >= 0 || chart.why() == .disagree {
            for kind in chart.legend() { let name = LearnedCurveWords.kind(kind); if !name.isEmpty { out.append(Entry(kind: kind, name: name)) } }
        }
        if chart.finishFrom >= 0 { out.append(Entry(kind: nil, name: LearnedCurveWords.finish())) }
        return out
    }

    /// LearnedCurveCard.show's notes, in its order.
    private var notes: [String] {
        guard let chart else { return [] }
        var lines: [String] = []
        let speed = chart.any()
        if !speed {
            switch chart.why() {
            case .disagree: lines.append(LearnedCurveWords.unusable())
            case .temperature: lines.append(LearnedCurveWords.temperature())
            default: lines.append(LearnedCurveWords.tooLittle())
            }
        }
        if speed { lines.append(LearnedCurveWords.learned(chart.learnedFrom(), chart.learnedTo())) }
        if chart.finishFrom >= 0 { lines.append(LearnedCurveWords.finishFrom(chart.finishFrom)) }
        if chart.jumps() { lines.append(LearnedCurveWords.jump(chart.jumpFrom, chart.jumpTo)) }
        for gap in chart.gaps { lines.append(LearnedCurveWords.gap(gap)) }
        if chart.unlisted > 0 { lines.append(LearnedCurveWords.more(chart.unlisted)) }
        if chart.toFullFrom >= 0 { lines.append(LearnedCurveWords.toFull(chart.toFullFrom, chart.toFullMinutes)) }
        return lines
    }

    /// The card's one description: title, recordings, the notes, then each run of the strip.
    private var spoken: String {
        guard let chart else { return [LearnedCurveWords.emptyTitle(), LearnedCurveWords.empty()].joined(separator: ". ") }
        var parts = [LearnedCurveWords.title(chart.charger), LearnedCurveWords.recordings(chart.recordings)] + notes
        for run in chart.runs where run.coverage != .none { parts.append(LearnedCurveWords.spokenRun(run.coverage, run.from, run.to)) }
        return parts.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// LearnedCurveCard.Plot: the minutes-per-1% line over each learned stretch (a wash under it), the coverage strip, the
/// finish tick and the percent axis (0, 25, 50, 75, 100%, fewer where they would touch).
private struct LearnedPlot: View {
    let chart: LearnedCurveChart?
    @ScaledMetric(relativeTo: .caption) private var labelSize: CGFloat = 11

    var body: some View {
        let speed = chart?.any() ?? false
        let label = labelSize * 1.25
        let plotHeight: CGFloat = speed ? 112 : 0
        let headroom: CGFloat = speed ? max(9, label / 2) : 0
        let total = headroom + plotHeight + (speed ? 6 : 0) + 10 + 4 + label
        Canvas { context, size in
            draw(&context, size, speed: speed, label: label, headroom: headroom, plotHeight: plotHeight)
        }
        .frame(height: total)
        .accessibilityHidden(true)
    }

    private func text(_ s: String) -> Text { Text(s).font(.system(size: labelSize)).foregroundColor(VoltPalette.muted) }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, speed: Bool, label: CGFloat, headroom: CGFloat, plotHeight: CGFloat) {
        var gutter: CGFloat = 0
        if speed, let chart {
            let top = context.resolve(text(LearnedCurveWords.minutes(chart.scaleMax))), zero = context.resolve(text(LearnedCurveWords.minutes(0)))
            gutter = max(top.measure(in: size).width, zero.measure(in: size).width) + 6
        }
        let left = gutter, right = size.width - 1, width = max(1, right - left)
        let plotTop = headroom, plotBottom = plotTop + plotHeight
        let stripTop = speed ? plotBottom + 6 : 0, stripBottom = stripTop + 10
        if speed, let chart {
            var frame = Path()
            frame.move(to: CGPoint(x: left, y: plotTop)); frame.addLine(to: CGPoint(x: right, y: plotTop))
            frame.move(to: CGPoint(x: left, y: plotBottom)); frame.addLine(to: CGPoint(x: right, y: plotBottom))
            context.stroke(frame, with: .color(VoltPalette.outline), lineWidth: 0.75)
            context.draw(text(LearnedCurveWords.minutes(chart.scaleMax)), at: CGPoint(x: 0, y: plotTop), anchor: .leading)
            context.draw(text(LearnedCurveWords.minutes(0)), at: CGPoint(x: 0, y: plotBottom), anchor: .leading)
            for run in chart.learned {
                var line = Path()
                let firstX = left + width * CGFloat(run.from) / 100
                for bin in run.from..<run.to {
                    let y = plotBottom - CGFloat(chart.minutes[bin] / chart.scaleMax) * (plotBottom - plotTop)
                    let x = left + width * (CGFloat(bin) + 0.5) / 100
                    if bin == run.from { line.move(to: CGPoint(x: firstX, y: y)) }
                    line.addLine(to: CGPoint(x: x, y: y))
                    if bin == run.to - 1 { line.addLine(to: CGPoint(x: left + width * CGFloat(run.to) / 100, y: y)) }
                }
                var area = line
                area.addLine(to: CGPoint(x: left + width * CGFloat(run.to) / 100, y: plotBottom))
                area.addLine(to: CGPoint(x: firstX, y: plotBottom)); area.closeSubpath()
                context.fill(area, with: .color(LearnedColors.robust.opacity(0.14)))
                context.stroke(line, with: .color(LearnedColors.robust), lineWidth: 2)
            }
        }
        let runs = chart?.runs ?? [LearnedCurveChart.Run(from: 0, to: 100, coverage: .none)]
        for run in runs {
            var a = left + width * CGFloat(run.from) / 100, b = left + width * CGFloat(run.to) / 100
            if run.from > 0 { a += 1 }
            if run.to < 100 { b -= 1 }
            if b - a < 1 { b = a + 1 }
            segment(&context, run.coverage, CGRect(x: a, y: stripTop, width: b - a, height: 10))
        }
        if let chart, chart.finishFrom >= 0 {
            let x = left + width * CGFloat(chart.finishFrom) / 100
            var tick = Path()
            tick.move(to: CGPoint(x: x, y: speed ? 0 : stripTop - 8)); tick.addLine(to: CGPoint(x: x, y: speed ? plotBottom : stripTop - 2))
            context.stroke(tick, with: .color(VoltPalette.text), lineWidth: 2)
        }
        let baseline = stripBottom + 4 + label / 2
        for set in [[0, 25, 50, 75, 100], [0, 50, 100], [0, 100]] {
            if !fits(set, &context, size, left, width) && set.count > 2 { continue }
            for p in set {
                let x = p == 0 ? left : p == 100 ? right : left + width * CGFloat(p) / 100
                context.draw(text(LearnedCurveWords.percent(p)), at: CGPoint(x: x, y: baseline),
                             anchor: p == 0 ? .leading : p == 100 ? .trailing : .center)
            }
            break
        }
    }

    /// LearnedCurveCard.drawSegment: the base colour, then 45° lines for one recording, both ways for recordings that
    /// disagree, chevrons (pointing the way the battery fills) for the scooter's own jump.
    private func segment(_ context: inout GraphicsContext, _ kind: ChargeSessionStore.Summary.Coverage, _ r: CGRect) {
        let shape = Path(roundedRect: r, cornerRadius: min(r.height / 2, 4))
        context.fill(shape, with: .color(LearnedColors.of(kind)))
        var lines = Path()
        let h = r.height
        switch kind {
        case .provisional, .disagreeing:
            var x = r.minX - h
            while x < r.maxX + h {
                lines.move(to: CGPoint(x: x, y: r.maxY)); lines.addLine(to: CGPoint(x: x + h, y: r.minY))
                if kind == .disagreeing { lines.move(to: CGPoint(x: x, y: r.minY)); lines.addLine(to: CGPoint(x: x + h, y: r.maxY)) }
                x += 4
            }
            var clipped = context
            clipped.clip(to: shape)
            clipped.stroke(lines, with: .color(kind == .provisional ? LearnedColors.robust : LearnedColors.disagreeing), lineWidth: 1)
        case .jump:
            let half = h * 0.28, wide = h * 0.3, mid = r.midY
            let count = Int(((r.width - 2 - wide) / 6).rounded(.down)) + 1
            guard count >= 1 else { return }
            let span = CGFloat(count - 1) * 6 + wide
            var x = r.minX + (r.width - span) / 2
            for _ in 0..<count {
                lines.move(to: CGPoint(x: x, y: mid - half)); lines.addLine(to: CGPoint(x: x + wide, y: mid)); lines.addLine(to: CGPoint(x: x, y: mid + half))
                x += 6
            }
            context.stroke(lines, with: .color(VoltPalette.muted), lineWidth: 1)
        default: break
        }
    }

    private func fits(_ set: [Int], _ context: inout GraphicsContext, _ size: CGSize, _ left: CGFloat, _ width: CGFloat) -> Bool {
        var end = -CGFloat.greatestFiniteMagnitude
        for p in set {
            let w = context.resolve(text(LearnedCurveWords.percent(p))).measure(in: size).width
            let x = left + width * CGFloat(p) / 100
            let a = p == 0 ? x : p == 100 ? x - w : x - w / 2
            if a < end + 8 { return false }
            end = a + w
        }
        return true
    }
}

/// A legend entry's swatch: the strip's own pattern.
private struct LearnedSwatch: View {
    let kind: ChargeSessionStore.Summary.Coverage
    var body: some View {
        Canvas { context, size in
            let r = CGRect(origin: .zero, size: size), shape = Path(roundedRect: r, cornerRadius: 4)
            context.fill(shape, with: .color(LearnedColors.of(kind)))
            guard kind == .provisional || kind == .disagreeing else { return }
            var lines = Path(), x = -size.height
            while x < size.width + size.height {
                lines.move(to: CGPoint(x: x, y: size.height)); lines.addLine(to: CGPoint(x: x + size.height, y: 0))
                if kind == .disagreeing { lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x + size.height, y: size.height)) }
                x += 4
            }
            context.clip(to: shape)
            context.stroke(lines, with: .color(kind == .provisional ? LearnedColors.robust : LearnedColors.disagreeing), lineWidth: 1)
        }
    }
}
