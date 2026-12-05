// Widgets Home's Ride recorder card rules (DashboardScreen.buildRecorder, RecordLead, refreshRecorder, RecorderTap.card)
// that need no window. What they draw is checked in RecorderCardRenderTests.

import SwiftUI
import XCTest
import VoltKit
@testable import Volt

final class RecorderCardTests: XCTestCase {
    /// RecordLead.onMeasure: compact under 100 pt × text size; the arrow under the lead below 96 pt; the disc alone below
    /// 92 pt of lead (48 pt go to the arrow); the words under the disc below 170 pt.
    func testShape() {
        let wide = RecorderCardLook.shape(width: 343, height: 120, textScale: 1, titleFits: true)
        XCTAssertEqual(wide, .init(compact: false, stacked: false, iconOnly: false, narrow: false))
        XCTAssertEqual(wide.disc, 40)
        let half = RecorderCardLook.shape(width: 137, height: 120, textScale: 1, titleFits: true)
        XCTAssertTrue(half.iconOnly, "137 − 48 = 89 pt of lead: under 92, the disc alone")
        let words = RecorderCardLook.shape(width: 140, height: 120, textScale: 1, titleFits: true)
        XCTAssertFalse(words.iconOnly, "92 pt of lead")
        XCTAssertTrue(words.narrow, "under 170: the words under the disc")
        XCTAssertFalse(RecorderCardLook.shape(width: 218, height: 120, textScale: 1, titleFits: true).narrow, "170 pt of lead")
        let tiny = RecorderCardLook.shape(width: 90, height: 120, textScale: 1, titleFits: true)
        XCTAssertTrue(tiny.stacked, "under 96: the arrow under the lead")
        XCTAssertTrue(tiny.iconOnly)
        XCTAssertTrue(RecorderCardLook.shape(width: 380, height: 250, textScale: 2, titleFits: true).narrow, "twice the text: 332 pt of lead, 340 needed")
        let short = RecorderCardLook.shape(width: 343, height: 90, textScale: 1, titleFits: true)
        XCTAssertTrue(short.compact)
        XCTAssertEqual(short.disc, 28)
        XCTAssertFalse(short.narrow, "a compact card keeps one row")
        XCTAssertTrue(RecorderCardLook.shape(width: 343, height: 90, textScale: 1, titleFits: false).iconOnly, "no rung beside the disc")
        XCTAssertTrue(RecorderCardLook.shape(width: 343, height: 150, textScale: 2, titleFits: true).compact, "under 200 pt at twice the text")
        // #910 r1 F02: a one-row card keeps its arrow beside the lead, however narrow.
        let oneRowNarrow = RecorderCardLook.shape(width: 90, height: 54, textScale: 1, titleFits: false)
        XCTAssertFalse(oneRowNarrow.stacked)
        XCTAssertTrue(oneRowNarrow.iconOnly)
    }

    /// #910 r1 F05: a one-row recorder card (54 pt: a 64 pt row less the grid's gap) holds the 48 pt lead at every text
    /// size; other cards keep their padding.
    func testOneRowCardHoldsTheLead() {
        for type in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            let scale = WidgetsGrid.textScale(type)
            let height = (64 * max(1, scale)).rounded() - WidgetsGrid.gap
            let pad = WidgetCard.verticalPadding("ride", height: height, textScale: scale)
            XCTAssertGreaterThanOrEqual(height - 2 * pad, 48, "\(type)")
        }
        XCTAssertEqual(WidgetCard.verticalPadding("ride", height: 182, textScale: 1), 12, "a two-row recorder")
        XCTAssertEqual(WidgetCard.verticalPadding("metric", height: 54, textScale: 1), 12)
        XCTAssertEqual(WidgetCard.verticalPadding("battery", height: 54, textScale: 1), 8)
    }

    /// #910 r1 F01: the compact title's measure, at the title's own size for the text size.
    func testTitleFits() {
        let brief = TextCatalog.string("dashboard_record_short")
        XCTAssertTrue(RecorderCardLook.titleFits(brief, room: 343 - 48 - 44 - 1, semibold: false, typeSize: .large))
        XCTAssertFalse(RecorderCardLook.titleFits(brief, room: 20, semibold: false, typeSize: .large))
        XCTAssertFalse(RecorderCardLook.titleFits(brief, room: 165 - 48 - 44 - 1, semibold: false, typeSize: .accessibility5),
                       "a half card at the largest text: the disc alone")
        XCTAssertTrue(RecorderCardLook.titleFits("12:34", room: 165 - 48 - 44 - 1, semibold: true, typeSize: .large))
    }

    /// refreshRecorder's detail line and DashboardWords.recordingSpoken.
    func testWords() {
        XCTAssertEqual(RecorderCardLook.detail(recording: true, parts: [], saving: false, connecting: false), TextCatalog.string("dashboard_measuring"))
        XCTAssertEqual(RecorderCardLook.detail(recording: true, parts: ["2.4 mi", "61 Wh"], saving: false, connecting: false), "2.4 mi · 61 Wh")
        XCTAssertEqual(RecorderCardLook.detail(recording: false, parts: [], saving: true, connecting: true), TextCatalog.string("dashboard_saving_ride"))
        XCTAssertEqual(RecorderCardLook.detail(recording: false, parts: [], saving: false, connecting: true), TextCatalog.string("dashboard_connecting"))
        XCTAssertEqual(RecorderCardLook.detail(recording: false, parts: [], saving: false, connecting: false), "")
        let km = TextCatalog.string("fmt_quantity", "3.9", TextCatalog.string("units_km"))
        let mi = TextCatalog.string("fmt_quantity", "2.4", TextCatalog.string("units_mi"))
        let wh = TextCatalog.string("fmt_quantity", "61", TextCatalog.string("units_watt_hour"))
        XCTAssertEqual(RecorderCardLook.parts(distanceKm: 3.9, measuredWh: 60.6, units: "km"), [km, wh])
        XCTAssertEqual(RecorderCardLook.parts(distanceKm: 3.9, measuredWh: nil, units: "mi"), [mi])
        XCTAssertEqual(RecorderCardLook.parts(distanceKm: 3.9, measuredWh: nil, units: "dual"), [TextCatalog.string("fmt_dual", mi, km)])
        XCTAssertEqual(RecorderCardLook.parts(distanceKm: nil, measuredWh: nil, units: "km"), [])
        XCTAssertEqual(RecorderCardLook.recordingSpoken(clock: "4:05", parts: []), TextCatalog.string("dashboard_recording_spoken", "4:05"))
        XCTAssertEqual(RecorderCardLook.recordingSpoken(clock: "4:05", parts: [km, wh]),
                       TextCatalog.string("dashboard_recording_spoken_parts", "4:05", km + TextCatalog.string("dashboard_recording_spoken_separator") + wh))
    }

    /// refreshRecorder's enabled disc and RecorderTap.card: the card starts or connects as the disc would, never stops.
    func testTaps() {
        XCTAssertTrue(RecorderCardLook.leadEnabled(recording: false, ready: true, saving: false, connecting: false))
        XCTAssertTrue(RecorderCardLook.leadEnabled(recording: false, ready: false, saving: false, connecting: false), "disconnected: connects")
        XCTAssertFalse(RecorderCardLook.leadEnabled(recording: false, ready: false, saving: false, connecting: true), "connecting")
        XCTAssertFalse(RecorderCardLook.leadEnabled(recording: false, ready: true, saving: true, connecting: false), "saving")
        XCTAssertTrue(RecorderCardLook.leadEnabled(recording: true, ready: true, saving: false, connecting: false))
        XCTAssertTrue(RecorderCardLook.cardStarts(leadEnabled: true, recording: false))
        XCTAssertFalse(RecorderCardLook.cardStarts(leadEnabled: true, recording: true), "the card never stops a ride")
        XCTAssertFalse(RecorderCardLook.cardStarts(leadEnabled: false, recording: false))
    }
}
