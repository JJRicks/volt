// Widgets Home's Ride recorder card (DashboardScreen.buildRecorder, RecordLead, refreshRecorder): the red disc and its
// words as one control (start, stop, or connect while disconnected), a separate "View rides" arrow to the Ride page,
// and the rest of the card a larger start target that never stops a ride (RecorderTap.card). The words are "Record
// ride" or "Recording 4:05" over a detail line (distance · Wh while recording, else Measuring…, Saving ride or
// Connecting); a long press says what VoiceOver says (RecordLead's tooltip).

import SwiftUI
import UIKit
import VoltKit

/// RecordLead.onMeasure and buildRecorder's line, as pure rules.
enum RecorderCardLook {
    struct Shape: Equatable {
        /// A short card (under 100 pt times the text size): a 28 pt disc, one line, no detail.
        let compact: Bool
        /// The arrow under the lead rather than beside it (a card under 96 pt that isn't compact).
        let stacked: Bool
        /// The disc alone.
        let iconOnly: Bool
        /// The words under the disc (the lead under 170 pt times the text size).
        let narrow: Bool
        var disc: CGFloat { compact ? 28 : 40 }
    }

    /// `width`: the card's content width; `height`: the card's height; `titleFits`: on a compact card, whether the
    /// title's ladder has a rung beside the 28 pt disc.
    static func shape(width: CGFloat, height: CGFloat, textScale: CGFloat, titleFits: Bool) -> Shape {
        let scale = max(1, textScale)
        let compact = height < 100 * scale
        // A one-row card never stacks: its arrow stays beside the lead (#910 r1 F02).
        let stacked = !compact && width < 96
        let lead = stacked ? width : width - 48
        let iconOnly = compact ? !titleFits : lead < 92 * scale
        let narrow = !compact && lead < 170 * scale
        return Shape(compact: compact, stacked: stacked, iconOnly: iconOnly, narrow: narrow)
    }

    /// RecordLead's compact measure: whether the title's shortest rung fits beside the 28 pt disc (12 pt gap, 4 pt end
    /// padding, 1 for rounding) in `room`, at the title's size for this text size.
    static func titleFits(_ brief: String, room: CGFloat, semibold: Bool, typeSize: DynamicTypeSize) -> Bool {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let size = UIFontMetrics(forTextStyle: .headline).scaledValue(for: 15 * VoltTextScale.factor(for: .headline), compatibleWith: traits)
        let weight: Saira.Weight = semibold ? .semibold : .medium
        let font = UIFont(name: weight.rawValue, size: size) ?? .systemFont(ofSize: size)
        return ceil((brief as NSString).size(withAttributes: [.font: font]).width) <= room
    }

    /// refreshRecorder's detail: while recording the distance and the energy measured so far (or Measuring…), else
    /// Saving ride or Connecting, else none.
    static func detail(recording: Bool, parts: [String], saving: Bool, connecting: Bool) -> String {
        if recording { return parts.isEmpty ? TextCatalog.string("dashboard_measuring") : parts.joined(separator: " · ") }
        if saving { return TextCatalog.string("dashboard_saving_ride") }
        return connecting ? TextCatalog.string("dashboard_connecting") : ""
    }

    /// The recording's parts: its distance (DashboardScreen.distance: one decimal, in the rider's units) and its
    /// measured energy in Wh.
    static func parts(distanceKm: Double?, measuredWh: Double?, units: String) -> [String] {
        var out: [String] = []
        if let km = distanceKm {
            let metric = TextCatalog.string("fmt_quantity", JavaFormat.fixed(km, 1), TextCatalog.string("units_km"))
            let miles = TextCatalog.string("fmt_quantity", JavaFormat.fixed(km / DisplayUnits.kmPerMile, 1), TextCatalog.string("units_mi"))
            out.append(units == "km" ? metric : units == "dual" ? TextCatalog.string("fmt_dual", miles, metric) : miles)
        }
        if let wh = measuredWh { out.append(TextCatalog.string("fmt_quantity", JavaFormat.fixed(wh, 0), TextCatalog.string("units_watt_hour"))) }
        return out
    }

    /// DashboardWords.recordingSpoken: the clock, the parts, and that a tap stops and saves.
    static func recordingSpoken(clock: String, parts: [String]) -> String {
        parts.isEmpty ? TextCatalog.string("dashboard_recording_spoken", clock)
            : TextCatalog.string("dashboard_recording_spoken_parts", clock,
                                 parts.joined(separator: TextCatalog.string("dashboard_recording_spoken_separator")))
    }

    /// refreshRecorder: the disc is live while recording or ready and not saving; disconnected (not connecting or
    /// saving) it stays tappable and starts a connection.
    static func leadEnabled(recording: Bool, ready: Bool, saving: Bool, connecting: Bool) -> Bool {
        RidingFrames.recordEnabled(recording: recording, ready: ready, saving: saving) || (!recording && !saving && !connecting)
    }

    /// RecorderTap.card: the rest of the card starts (or connects) as the disc would, and never stops a ride.
    static func cardStarts(leadEnabled: Bool, recording: Bool) -> Bool { leadEnabled && !recording }
}

struct RecorderWidget: View {
    let actions: WidgetActions
    let live: Bool
    let busy: Bool
    /// The card's size (its height decides the compact recorder).
    let size: CGSize
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    private var recording: Bool { actions.recording }
    private var enabled: Bool { RidingFrames.recordEnabled(recording: recording, ready: live, saving: actions.saving) }
    private var title: String {
        recording ? TextCatalog.string("dashboard_recording_clock", actions.recordingClock ?? "0:00") : TextCatalog.string("dashboard_record_ride")
    }
    private var brief: String { recording ? (actions.recordingClock ?? "0:00") : TextCatalog.string("dashboard_record_short") }
    private var spoken: String {
        recording ? RecorderCardLook.recordingSpoken(clock: actions.recordingClock ?? "0:00", parts: actions.recordingParts)
            : DashboardRecorderWords.idle(saving: actions.saving, ready: live, connecting: busy)
    }

    var body: some View {
        let scale = WidgetsGrid.textScale(typeSize)
        let shape = RecorderCardLook.shape(width: width, height: size.height, textScale: scale,
                                           titleFits: RecorderCardLook.titleFits(brief, room: width - 48 - 44 - 1, semibold: recording, typeSize: typeSize))
        let leadOn = RecorderCardLook.leadEnabled(recording: recording, ready: live, saving: actions.saving, connecting: busy)
        Group {
            if shape.stacked {
                VStack(spacing: 4) { lead(shape, leadOn); viewRides }
            } else {
                HStack(spacing: 0) { lead(shape, leadOn); viewRides }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The rest of the card's start target is on the whole card, padding included (WidgetCard, RecorderWidget.cardTap).
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// The card's own start target (RecorderTap.card, the whole card on Android: #910 r1 F03): never a stop, nothing
    /// while the disc is off.
    static func cardTap(actions: WidgetActions, live: Bool, busy: Bool) -> () -> Void {
        {
            let on = RecorderCardLook.leadEnabled(recording: actions.recording, ready: live, saving: actions.saving, connecting: busy)
            if RecorderCardLook.cardStarts(leadEnabled: on, recording: actions.recording) { actions.record() }
        }
    }

    /// The disc and its words as one control: a tap starts, stops or connects; a long press says what VoiceOver says
    /// (RecordLead's tooltip; none while it's off). A tap and a long press on one view (WidgetTooltipControl): a Button
    /// took the long press for itself, so the tooltip never showed.
    private func lead(_ shape: RecorderCardLook.Shape, _ on: Bool) -> some View {
        Group {
            if shape.iconOnly {
                disc(shape).frame(maxWidth: .infinity)
            } else if shape.narrow {
                VStack(alignment: .leading, spacing: 8) { disc(shape); words(shape) }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 12) { disc(shape); words(shape) }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, shape.compact ? 0 : 4).padding(.trailing, 4)
        .frame(minHeight: shape.compact ? 48 : 56)
        .widgetTooltipControl(spoken, tooltip: on ? spoken : nil, enabled: on, action: actions.record)
        .accessibilityIdentifier("widget-recorder")
    }

    /// The red disc (raised and dim while it can't record) with the record or stop mark.
    private func disc(_ shape: RecorderCardLook.Shape) -> some View {
        let lit = enabled || recording
        return ZStack {
            Circle().fill(lit ? VoltPalette.accent : VoltPalette.raised)
            VoltLineIcon(key: recording ? "stop" : "record", size: 20, fallback: recording ? "stop.fill" : "record.circle")
                .foregroundStyle(lit ? Color.white : MoreRowIcon.dim)
        }
        .frame(width: shape.disc, height: shape.disc)
    }

    /// The title (red and semibold while recording; muted while the disc can't record) over the detail. A compact card
    /// keeps one line: the full title, else the short one (the clock alone while recording).
    private func words(_ shape: RecorderCardLook.Shape) -> some View {
        let detail = RecorderCardLook.detail(recording: recording, parts: actions.recordingParts, saving: actions.saving, connecting: busy)
        return VStack(alignment: .leading, spacing: 2) {
            Group {
                if shape.compact {
                    ViewThatFits(in: .horizontal) {
                        Text(title).lineLimit(1).fixedSize()
                        Text(brief).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0) // the disc alone (RecordLead: no rung fits)
                    }
                } else {
                    // The title on as many lines as it takes, broken between words; a word wider than the lead takes
                    // the short title, then the disc alone (#910 r1 F06: "Enregistrement" in French).
                    ViewThatFits(in: .horizontal) {
                        WordWrapText(text: title)
                        WordWrapText(text: brief)
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
            .font(VoltTypeSpec(recording ? .semibold : .medium, 15, .headline).font)
            .foregroundStyle(recording ? VoltPalette.danger : enabled ? VoltPalette.text : VoltPalette.muted)
            if !shape.compact && !detail.isEmpty {
                Text(detail).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The arrow to the Ride page (buildRecorder's "more": 48 pt, "View rides").
    private var viewRides: some View {
        Button(action: actions.viewRides) {
            VoltLineIcon(key: "chevron", size: 16, fallback: "chevron.right").foregroundStyle(VoltPalette.muted)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityLabel(TextCatalog.string("dashboard_view_rides"))
        .accessibilityIdentifier("widget-recorder-rides")
    }
}
