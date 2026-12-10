// Usable ride energy (DashboardScreen's capacity tile): the selected scooter's recorded rides, read off the main thread
// by UsableEnergyHub (BatteryCapacityEstimate over the widget's window, 90 days by default), as energy drawn per full
// gauge with its comparison to the reference, the rides it rests on and an Estimate details sheet. The simulation shows
// a sample. The same card is Battery & charging › Estimates & charger's panel (UsableEnergyPanel, panel mode: no Set
// reference pill, since a reference is stored on a dashboard widget). Android shows its unavailable reasons and the
// estimate's label in English (its B5/F1 deferrals); the iPhone words them from the catalog (UsableEnergyHub's reasons,
// Result.labelText).

import SwiftUI
import VoltKit

/// What the card shows (refreshCapacity, capacityMessage and showComparison), from what it knows.
struct CapacityShown: Equatable {
    enum Tone: Equatable { case muted, text, proxy }
    var value: String
    var tone: Tone = .muted
    /// The chip under the title: the sample's, or the proxy's label (warning).
    var chip: String?
    var chipWarning = false
    /// "95% of 716 Wh", drawn in the proxy's colour for a proxy.
    var compare: String?
    var compareProxy = false
    /// The bar: the share of the reference, or progress toward the evidence one group needs; nil hides it.
    var bar: Double?
    var barLabel: String?
    var summary: String
    /// The Set reference pill (no reference, not the sample, not the panel).
    var reference = false

    static var wh: String { TextCatalog.string("units_watt_hour") }

    /// Processing, unavailable or no scooter: a muted line and its summary, nothing else.
    static func message(_ value: String, _ summary: String) -> CapacityShown { CapacityShown(value: value, summary: summary) }

    static var processing: CapacityShown { message(TextCatalog.string("dashboard_processing"), TextCatalog.string("dashboard_checking_rides")) }

    /// The simulation's sample: 95% of the reference (610 Wh without one), 8 rides of ±4%.
    static func sample(advertised: Double?) -> CapacityShown {
        let sample = advertised.map { $0 * 0.95 } ?? 610
        var out = CapacityShown(value: TextCatalog.string("dashboard_approx_energy", Fmt.decimal(.us, sample, 0), wh), tone: .text,
                                chip: TextCatalog.string("dashboard_sample"),
                                summary: TextCatalog.string("dashboard_sample_rides", Fmt.decimal(.us, sample * 0.96, 0),
                                                            Fmt.decimal(.us, sample * 1.04, 0), wh))
        out.compare(advertised == nil ? nil : 95, advertised, proxy: false, sample: true, panel: false)
        return out
    }

    /// A completed estimate (enough evidence or not).
    static func result(_ r: BatteryCapacityEstimate.Result, panel: Bool) -> CapacityShown {
        let estimated = r.estimatedUsableWh != nil
        let proxy = !estimated && r.throughputEquivalentWh != nil
        let value = estimated ? r.estimatedUsableWh : r.throughputEquivalentWh
        let percent = estimated ? r.percentOfAdvertised : r.throughputPercentOfAdvertised
        var out = CapacityShown(value: value.map { TextCatalog.string("dashboard_approx_energy", Fmt.decimal(.us, $0, 0), wh) }
                                    ?? TextCatalog.string("dashboard_not_enough_data"),
                                tone: value == nil ? .muted : proxy ? .proxy : .text,
                                chip: proxy ? r.labelText : nil, chipWarning: true, summary: r.labelText)
        guard value != nil else {
            // The bar becomes progress toward the points and rides one evidence group needs.
            let some = r.qualifiedRides + r.proxyRides > 0
            let groupRides = r.batteryDropPoints >= r.proxyBatteryDropPoints ? r.qualifiedRides : r.proxyRides
            out.bar = some ? min(100, 100 * min(r.progressPoints / BatteryCapacityEstimate.MIN_TOTAL_DROP,
                                               Double(groupRides) / Double(BatteryCapacityEstimate.MIN_RIDES))) : nil
            out.barLabel = some ? r.labelText : nil
            return out
        }
        let rides = estimated ? r.qualifiedRides : r.proxyRides
        let low = estimated ? r.estimatedLowWh : r.throughputLowWh, high = estimated ? r.estimatedHighWh : r.throughputHighWh
        if let low, let high {
            out.summary = TextCatalog.string("dashboard_capacity_summary", ridesWords(rides),
                                             TextCatalog.string("fmt_range", Fmt.decimal(.us, low, 0), Fmt.decimal(.us, high, 0), wh))
        } else {
            out.summary = points(rides, estimated ? r.batteryDropPoints : r.proxyBatteryDropPoints)
        }
        out.compare(percent, r.advertisedWh, proxy: proxy, sample: false, panel: panel)
        return out
    }

    /// showComparison: "95% of 716 Wh" with its bar; without a reference, the Set reference pill instead.
    private mutating func compare(_ percent: Double?, _ reference: Double?, proxy: Bool, sample: Bool, panel: Bool) {
        let compared = percent != nil && reference != nil
        compare = compared ? TextCatalog.string("dashboard_percent_of", Fmt.decimal(.us, percent!, 0), Fmt.decimal(.us, reference!, 0), Self.wh) : nil
        compareProxy = proxy
        self.reference = reference == nil && !sample && !panel
        bar = compared ? percent : nil
        barLabel = compare
    }

    static func ridesWords(_ rides: Int) -> String { TextCatalog.plural("dashboard_capacity_rides", rides, String(rides)) }

    /// capacityPoints: how many rides and how many battery points they used, without a range.
    static func points(_ rides: Int, _ points: Double) -> String {
        let rounded = Int(points.rounded())
        return TextCatalog.string("dashboard_capacity_summary", ridesWords(rides),
                                  TextCatalog.plural("dashboard_capacity_points_used", rounded, Fmt.decimal(.us, points, 0)))
    }

    /// showCapacityDetails' rows (label, value) and caveat lines: the sample's, the reason or checking line before any
    /// answer, else the estimate's evidence.
    static func details(_ r: BatteryCapacityEstimate.Result?, unavailable: String?, sample: Bool, windowMs: Int64,
                        temperature: String) -> (rows: [(String, String)], caveats: [String]) {
        if sample {
            return ([(TextCatalog.string("dashboard_rides"), "8"), (TextCatalog.string("dashboard_points"), "72"),
                     (TextCatalog.string("dashboard_window"), shortWindow(windowMs))], [TextCatalog.string("dashboard_sample")])
        }
        guard let r else { return ([], [unavailable ?? TextCatalog.string("dashboard_checking_rides")]) }
        var rows: [(String, String)] = [], caveats: [String] = []
        let estimated = r.estimatedUsableWh != nil
        let proxy = !estimated && r.throughputEquivalentWh != nil
        let confirmed = estimated || (!proxy && r.batteryDropPoints >= r.proxyBatteryDropPoints)
        let rides = confirmed ? r.qualifiedRides : r.proxyRides
        let points = confirmed ? r.batteryDropPoints : r.proxyBatteryDropPoints
        rows.append((TextCatalog.string("dashboard_rides"), String(rides)))
        rows.append((TextCatalog.string("dashboard_points"), estimated || proxy ? Fmt.decimal(.us, points, 0)
                        : TextCatalog.string("fmt_dual", Fmt.decimal(.us, r.progressPoints.rounded(.down), 0),
                                             Fmt.decimal(.us, BatteryCapacityEstimate.MIN_TOTAL_DROP, 0))))
        if !estimated && !proxy && rides > 0 && rides < BatteryCapacityEstimate.MIN_RIDES {
            rows.append((TextCatalog.string("dashboard_rides_needed"), String(BatteryCapacityEstimate.MIN_RIDES)))
        }
        let low = estimated ? r.estimatedLowWh : proxy ? r.throughputLowWh : nil
        let high = estimated ? r.estimatedHighWh : proxy ? r.throughputHighWh : nil
        if let low, let high {
            rows.append((TextCatalog.string("dashboard_range_90"), TextCatalog.string("fmt_range", Fmt.decimal(.us, low, 0), Fmt.decimal(.us, high, 0), wh)))
        }
        let ah = TextCatalog.string("units_amp_hour")
        if let per = r.ahPerGauge {
            if let lo = r.ahPerGaugeLow, let hi = r.ahPerGaugeHigh {
                rows.append((TextCatalog.string("dashboard_charge_per_gauge"),
                             TextCatalog.string("dashboard_ah_range", Fmt.decimal(.us, per, 1), ah, Fmt.decimal(.us, lo, 1), Fmt.decimal(.us, hi, 1))))
            } else {
                rows.append((TextCatalog.string("dashboard_charge_per_gauge"), TextCatalog.string("fmt_quantity", Fmt.decimal(.us, per, 1), ah)))
            }
        }
        if let charging = r.chargingAhPerGauge {
            // Android's "%.1f Ah · %d charge(s)", from the catalog (an iPhone plural).
            rows.append((TextCatalog.string("dashboard_charging_check"),
                         TextCatalog.plural("ios_dashboard_charging_check_value", r.chargingSessions,
                                            TextCatalog.string("fmt_quantity", JavaFormat.fixed(charging, 1), ah), String(r.chargingSessions))))
        }
        if rides > 0 {
            rows.append((TextCatalog.string("dashboard_coverage"), TextCatalog.string("fmt_percent", Fmt.decimal(.us, r.electricalCoverage * 100, 0))))
        }
        if let lo = r.minimumTemperatureC, let hi = r.maximumTemperatureC {
            rows.append((TextCatalog.string("dashboard_pack_temp"), DisplayTemperature.range(lo, hi, temperature, decimals: 0)))
        }
        let days = TextCatalog.plural("dashboard_estimate_window_days", r.windowDays, r.windowDays)
        rows.append((TextCatalog.string("dashboard_window"), r.includesActive ? TextCatalog.string("dashboard_estimate_window_live", days) : days))
        if r.rejectedRides > 0 {
            let why = r.reasonText ?? r.reason
            rows.append((TextCatalog.string("dashboard_rejected"),
                         why.map { TextCatalog.string("dashboard_rejected_reason", String(r.rejectedRides), $0) } ?? String(r.rejectedRides)))
        }
        if !estimated && !proxy && r.qualifiedRides + r.proxyRides == 0 && r.rejectedRides == 0 { caveats.append(r.labelText) }
        caveats.append(TextCatalog.string(proxy ? "dashboard_proxy_caveat" : "dashboard_energy_caveat"))
        if let unavailable { caveats.append(unavailable) }
        return (rows, caveats)
    }

    /// shortWindow: the window in days.
    static func shortWindow(_ windowMs: Int64) -> String {
        let days = Int(max(1, windowMs / 86_400_000))
        return TextCatalog.plural("dashboard_estimate_window_days", days, days)
    }
}

/// One card's estimate over time (the Tile's capacity fields and refreshCapacity): asked at most every 10 s, one request
/// at a time, a newer request superseding an older answer; the last genuine estimate kept while it refreshes.
final class CapacityCard: ObservableObject {
    @Published private(set) var shown = CapacityShown.processing
    private(set) var result: BatteryCapacityEstimate.Result?
    private(set) var unavailable: String?
    private(set) var sample = false
    private var pending = false
    private var checked: Int64 = 0
    private var request = 0
    private var profile: String?
    /// What the last ask was for: the reference and the window (#826 round 1 follow-up). Another one asks at once, and
    /// an answer still coming for the old one is dropped.
    private var askedFor: Asked?
    private struct Asked: Equatable { let advertised: Double?; let days: Int }
    let panel: Bool

    init(panel: Bool) { self.panel = panel }

    /// The model rating, or the widget's own reference (rating()).
    static func rating(_ widget: DashboardConfig.Widget, _ descriptor: DeviceDescriptor?) -> Double? {
        widget.advertisedWh > 0 ? widget.advertisedWh : ModelRegistry.ratedWh(descriptor)
    }

    private var hasValue: Bool { result.map { $0.estimatedUsableWh != nil || $0.throughputEquivalentWh != nil } ?? false }

    func refresh(_ model: AppModel, _ widget: DashboardConfig.Widget) {
        let advertised = Self.rating(widget, model.homeDescriptor)
        if model.connection?.isSimulated == true {
            // Supersede real-history answers even when their read is still running.
            if !sample { request += 1 }
            pending = false; checked = 0; sample = true
            result = nil; unavailable = nil
            set(.sample(advertised: advertised))
            return
        }
        if sample { sample = false; set(.processing) }
        let current = model.activeScooter?.id.uuidString
        if current == nil || current != profile {
            // Another scooter (or none): its own answer from the start.
            request += 1; pending = false; checked = 0; result = nil
            profile = current
            unavailable = current == nil ? TextCatalog.string("dashboard_no_scooter") : nil
            if current == nil { set(.message(unavailable!, unavailable!)); return }
            set(.processing)
        }
        let days = Int(widget.windowMs / 86_400_000)
        let question = Asked(advertised: advertised, days: days)
        if askedFor != nil && askedFor != question { request += 1; pending = false; checked = 0 }
        if pending { return }
        let hub = model.usableEnergy
        let now = hub.nowMs()
        if checked > 0 && now >= checked && now - checked < 10_000 { return }
        checked = now
        askedFor = question
        pending = true
        request += 1
        let asked = request, asking = current
        unavailable = nil
        if !hasValue { result = nil; set(.processing) } else { var s = shown; s.summary = TextCatalog.string("dashboard_updating_rides"); set(s) }
        hub.request(advertisedWh: advertised, windowDays: days) { [weak self, weak model] r in
            guard let self, asked == self.request else { return }
            self.pending = false
            guard let model else { return }
            if model.connection?.isSimulated == true || model.activeScooter?.id.uuidString != asking { self.refresh(model, widget); return }
            guard r.profileId == asking else { return }
            self.answered(r)
        }
    }

    /// An answer for this card's scooter.
    func answered(_ r: BatteryCapacityEstimate.Result) {
        if let reason = r.unavailableReason {
            unavailable = reason
            if hasValue { var s = shown; s.summary = TextCatalog.string("dashboard_refresh_unavailable"); set(s) }
            else { result = nil; set(.message(TextCatalog.string("dashboard_estimate_unavailable"), reason)) }
            return
        }
        result = r
        unavailable = nil
        set(.result(r, panel: panel))
    }

    private func set(_ s: CapacityShown) { if s != shown { shown = s } }
}

/// The card's content: title, chip, value, comparison, Set reference, bar, summary and Estimate details.
struct CapacityWidget: View {
    let widget: DashboardConfig.Widget
    var panel = false
    /// Saves the dashboard after Set reference changed the widget's reference (Widgets Home's editor).
    var saved: () -> Void = {}
    @EnvironmentObject private var model: AppModel
    @StateObject private var card: CapacityCard
    @State private var details = false
    @State private var referencing = false

    init(widget: DashboardConfig.Widget, panel: Bool = false, saved: @escaping () -> Void = {}) {
        self.widget = widget
        self.panel = panel
        self.saved = saved
        _card = StateObject(wrappedValue: CapacityCard(panel: panel))
    }

    var body: some View {
        let s = card.shown
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                WidgetGlyph(key: "lab", size: 18).foregroundStyle(VoltPalette.accentText)
                ViewThatFits(in: .horizontal) {
                    WordWrapText(text: DashboardConfig.displayTitle(widget))
                    Text(DashboardConfig.displayTitle(widget)).lineLimit(1)
                }
                .font(VoltTypeSpec(.regular, 14, .subheadline).font).foregroundStyle(VoltPalette.muted)
            }
            if let chip = s.chip {
                let ink = s.chipWarning ? VoltPalette.lab : VoltPalette.muted
                Text(chip).font(VoltType.tag.font).foregroundStyle(ink)
                    .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(ink.opacity(0.16)))
                    .padding(.top, 6)
                    .accessibilityIdentifier("capacity-chip")
            }
            Text(s.value)
                .font(VoltTypeSpec(.bold, 34, .title).font)
                .foregroundStyle(s.tone == .text ? VoltPalette.text : s.tone == .proxy ? VoltPalette.lab : VoltPalette.muted)
                .lineLimit(2).minimumScaleFactor(16 / 34)
                .padding(.top, 8).padding(.bottom, 4)
                .accessibilityIdentifier("capacity-value")
            if let compare = s.compare {
                Text(compare).font(VoltTypeSpec(.semibold, 14, .subheadline).font)
                    .foregroundStyle(s.compareProxy ? VoltPalette.lab : VoltPalette.muted)
            }
            if s.reference {
                Button { referencing = true } label: {
                    Label(TextCatalog.string("dashboard_set_reference"), systemImage: "plus")
                        .font(VoltType.button.font).foregroundStyle(VoltPalette.accentText)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .background(Capsule().fill(VoltPalette.raised))
                }
                .buttonStyle(.voltPill)
                .accessibilityLabel(TextCatalog.string("dashboard_set_reference_capacity"))
                .accessibilityIdentifier("capacity-set-reference")
                .padding(.top, 4)
            }
            if let bar = s.bar {
                CapacityBarView(percent: bar).frame(height: 10).padding(.vertical, 10)
                    .accessibilityHidden(true)
            }
            Text(s.summary).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("capacity-summary")
            Button(TextCatalog.string("dashboard_estimate_details")) { details = true }
                .buttonStyle(VoltSecondaryButtonStyle())
                .accessibilityIdentifier("capacity-details")
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // Android's tile refreshes with the dashboard; the card asks at most every 10 s.
            TimelineView(.periodic(from: .now, by: 2)) { context in
                Color.clear.onChange(of: context.date, initial: true) { card.refresh(model, widget) }
            }
        }
        .onChange(of: model.connection?.isSimulated == true) { card.refresh(model, widget) }
        .onChange(of: model.activeScooter?.id) { card.refresh(model, widget) }
        #if DEBUG
        .renderAsk("widgets-capacity-details", after: 4) { details = true }
        #endif
        .sheet(isPresented: $details) {
            CapacityDetailsSheet(widget: widget, card: card, temperature: UnitPreferences.temperature(model.settings))
        }
        .sheet(isPresented: $referencing) {
            NavigationStack {
                WidgetCapacityPage(widget: widget, modelKnown: ModelRegistry.ratedWh(model.homeDescriptor) != nil) {
                    referencing = false
                    saved()
                    card.refresh(model, widget)
                }
            }
        }
    }
}

/// CapacityBar: a raised track, filled to the share (orange past 100%).
struct CapacityBarView: View {
    let percent: Double
    var body: some View {
        GeometryReader { g in
            let r = g.size.height / 2
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: r).fill(VoltPalette.raised)
                if percent.isFinite {
                    RoundedRectangle(cornerRadius: r).fill(percent > 100 ? VoltPalette.lab : VoltPalette.accent)
                        .frame(width: g.size.width * max(0, min(100, percent)) / 100)
                }
            }
        }
    }
}

/// showCapacityDetails: label and value rows, then the caveat lines.
struct CapacityDetailsSheet: View {
    let widget: DashboardConfig.Widget
    @ObservedObject var card: CapacityCard
    let temperature: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let d = CapacityShown.details(card.result, unavailable: card.unavailable, sample: card.sample, windowMs: widget.windowMs,
                                      temperature: temperature)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(d.rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(row.0).font(VoltTypeSpec(.regular, 14, .subheadline).font).foregroundStyle(VoltPalette.muted)
                            Spacer(minLength: 0)
                            Text(row.1).font(VoltTypeSpec(.semibold, 14, .subheadline).font).foregroundStyle(VoltPalette.text)
                                .multilineTextAlignment(.trailing)
                        }
                        .frame(minHeight: 40)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(TextCatalog.string("dashboard_reading", row.0, row.1))
                    }
                    ForEach(Array(d.caveats.enumerated()), id: \.offset) { _, line in
                        Text(line).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 10)
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide).padding(.vertical, 12)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(DashboardScreenText.usableEnergyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("capacity-details-sheet")
    }
}

enum DashboardScreenText {
    /// DashboardScreen.usableEnergyTitle: "Usable ride energy" (Battery & charging's row uses it too).
    static var usableEnergyTitle: String { TextCatalog.string("dashboard_usable_energy") }
}
