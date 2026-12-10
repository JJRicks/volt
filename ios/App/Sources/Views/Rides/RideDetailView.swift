// A ride's details (RidesScreen.showDetails: buildOverview, then detailSections), as a page: the date and the name
// with Rename; the readings chart; Journey and Battery & energy tiles; Scooter warning codes (#992, only on a ride with
// one); Electrical energy with its direction chip,
// rows and split; Measurement quality; the recovered and Saved automatically pills; the note; Export ride data; Delete.
// A ride with a phone recording adds its route map under the heading (RideRouteMap) and Phone & route (its fixes, GPS
// distance, Ascent / descent).

import SwiftUI
import VoltKit

struct RideDetailView: View {
    let id: String
    @EnvironmentObject private var model: AppModel
    var body: some View { RideDetailContent(id: id, rides: model.rides) }
}

private struct RideDetailContent: View {
    let id: String
    @ObservedObject var rides: RideController
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @Environment(\.dismiss) private var dismiss
    @State private var ride: RideStore.Summary?
    @State private var missing = false
    @State private var points: [RideStore.Point]?
    /// The ride's phone recording (GPS, barometer), when it has one.
    @State private var phone: PhoneTrack?
    /// The phone recording's read has answered (the route map's placeholder until then).
    @State private var phoneLoaded = false
    @State private var trend: RideController.TrendLoad?
    /// The Battery temperature line's points (RideStore.trendWithTemperatures) once read, and that read while it runs:
    /// started only while the chart wants it (RideChartData.replayTemperatures), cancelled when it stops wanting it (#969).
    @State private var temperaturePoints: [RideStore.Point]?
    @State private var temperatureLoad: RideController.TrendLoad?
    @State private var renaming = false
    @State private var deleting = false
    @State private var exporting: RideController.ExportRide?
    @State private var exportLoading = false
    @State private var expanding = false
    /// Bumped when the full chart closes, so the ride's chart reads the series chosen there.
    @State private var chartClosed = 0
    /// Scooter warning codes (#992): the summary's, else read while the section is on screen (RideWarningReader).
    @StateObject private var warnings = RideWarningReader()
    /// The page is shown (between its appear and disappear: another ride's details pushed over it disappears it).
    @State private var pageShown = false
    /// The pages open over riding details when this page appeared (RideChartCover): more later covers it, as the chart.
    @State private var ownDepth = 0
    @ObservedObject private var cover = RideChartCover.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let ride {
                page(ride)
            } else {
                VoltPage(title: "") {
                    if missing {
                        Text(L.rideUnavailable).font(VoltType.body.font).foregroundStyle(VoltPalette.muted)
                    } else {
                        RideDetailSkeleton()
                    }
                }
            }
        }
        .accessibilityIdentifier("ride-detail")
        .routeMapOutsideTaps()
        .defaultScrollAnchor(renderAnchor ?? (showsTop ? nil : .bottom))
        .onAppear(perform: load)
        .onAppear { ownDepth = cover.depth; pageShown = true; askWarnings() }
        .onChange(of: cover.depth) { _, _ in askWarnings() }
        .onChange(of: scenePhase) { _, _ in askWarnings() }
        .onAppear { if RideExportRender.scene != nil { RideExportRender.seed(id, in: rides); openExport() } }
        .onChange(of: points?.count) { _, count in if count != nil, RideExportRender.chartScene { expanding = true } }
        // Leaving the page drops a chart preview still being read.
        .onDisappear { trend?.cancel(); trend = nil; wantTemperatures(false); pageShown = false; askWarnings() }
        // A rename or the list reloading (a delete, a new save) brings the ride's current summary.
        .onChange(of: rides.rides.first { $0.id == id }?.label) { _, _ in reloadSummary() }
        .sheet(isPresented: $renaming) {
            if let ride {
                RenameRideSheet(name: RideHistoryText.name(ride)) { name, done in
                    rides.rename(id, to: name) { ok in
                        if ok { reloadSummary() }
                        done(ok)
                    }
                }
            }
        }
        .sheet(item: $exporting) { RideExportSheet(ride: $0, rides: rides) }
        // The full chart: the preview at once, then every kept point (RidesScreen.expand).
        .fullScreenCover(isPresented: $expanding, onDismiss: { chartClosed += 1 }) {
            if let ride, let points {
                RideChartFullView(id: id, ride: ride, preview: points, phone: phone, units: units, settings: rides.settings, rides: rides,
                                  temperaturePoints: temperaturePoints, temperatureUnit: temperature)
            }
        }
        #if DEBUG
        .renderAsk("ride-delete", after: 2) { deleting = true }
        #endif
        .alert(L.rideDeleteTitle(ride?.label ?? ""), isPresented: $deleting) {
            Button(L.rideDeleteKeep, role: .cancel) {}
            Button(L.rideDeleteAction, role: .destructive) {
                if rides.deleteRide(id) { rides.notify(L.rideDeleted); dismiss() } else { rides.notify(L.rideDeleteFailed) }
            }
        } message: {
            Text(L.rideDeleteMessage)
        }
    }

    /// The heading, chart and tiles; a render of the lower sections (-voltScroll bottom, DEBUG only) leaves them out.
    /// Renders only (DEBUG): -voltScroll <fraction> opens the page that far down (the Phone & route render).
    private var renderAnchor: UnitPoint? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "voltScroll").flatMap(Double.init).map { UnitPoint(x: 0.5, y: $0) }
        #else
        return nil
        #endif
    }

    private var showsTop: Bool {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "voltScroll") != "bottom"
        #else
        return true
        #endif
    }

    private func load() {
        reloadSummary()
        guard points == nil, trend == nil else { return }
        trend = rides.loadTrend(id) { loaded in points = loaded ?? []; trend = nil }
        rides.loadPhoneTrack(id) { phone = $0; phoneLoaded = true }
    }

    /// RidesScreen.ChartPanel.loadTemperatures / cancelTemperatures: the chart says whether it wants the ride's
    /// temperatures read (RideChartData.replayTemperatures); a read once answered is kept, and a failed one leaves the
    /// line on the preview's own points ("no data").
    private func wantTemperatures(_ wanted: Bool) {
        guard wanted else { temperatureLoad?.cancel(); temperatureLoad = nil; return }
        guard temperatureLoad == nil, temperaturePoints == nil else { return }
        temperatureLoad = rides.loadTemperatureTrend(id) { loaded in
            temperatureLoad = nil
            temperaturePoints = loaded ?? points ?? []
        }
    }

    private func reloadSummary() {
        rides.summary(id) { summary in
            if let summary { ride = summary; warnings.summary(summary) } else { missing = ride == nil }
            askWarnings()
        }
    }

    /// WarningSection.load: the codes are read while they aren't known yet and the section is on screen (the page shown,
    /// the app not in the background, no page opened over it: #992 round 1, F05); otherwise a read in progress is
    /// cancelled and its late answer dropped.
    private func askWarnings() {
        let onScreen = ride != nil && pageShown && scenePhase != .background && !RideChartCover.covered(depth: cover.depth, own: ownDepth)
        warnings.update(id: id, rides: rides, onScreen: onScreen)
    }

    private func page(_ s: RideStore.Summary) -> some View {
        let d = RideHistoryText.details(s, units: units, temperature: temperature)
        return VoltPage(title: "") {
            if showsTop {
                heading(s, d)
                RideRouteMap(id: id, phone: phone, loaded: phoneLoaded, units: units, rides: rides, files: openExport)
                RideChartPanel(points: points, phone: phone, ride: s, units: units, settings: rides.settings, expand: { expanding = true }, reread: chartClosed,
                               temperaturePoints: temperaturePoints, temperatureUnit: temperature, wantTemperatures: wantTemperatures)
                SettingsLabel(text: L.rideJourney)
                RideStatTiles(tiles: d.journey, reasons: [d.journeyReason, nil, nil, nil], descriptions: [nil, nil, nil, nil]) { rides.notify($0) }
                SettingsLabel(text: L.rideBatteryEnergy)
                RideStatTiles(tiles: d.energyTiles, reasons: [nil, d.efficiencyReason, nil, nil],
                              descriptions: [d.batteryDescription, nil, nil, nil]) { rides.notify($0) }
            }
            if let known = warnings.known { RideWarningCodesSection(known: known) { rows($0) } }
            // RidesScreen.phoneRide without its map (the maps lane): the fixes, GPS distance and Ascent / descent, the
            // Acceleration group, the motion samples. Only for a recording with a fix or a motion sample (PhoneOverview).
            if let phone, PhoneRouteText.shows(phone) { phoneRoute(PhoneRouteText.section(phone, units: units)) }
            // RidesScreen.detailSections: the label with its Direction chip 4 points after it; where the two don't fit one
            // line (the largest sizes), the chip goes under the label, so neither breaks a word.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 4) {
                    SettingsLabel(text: L.rideElectricalEnergy).fixedSize()
                    directionChip(d).fixedSize()
                }
                VStack(alignment: .leading, spacing: 0) {
                    SettingsLabel(text: L.rideElectricalEnergy, whole: true)
                    directionChip(d)
                }
            }
            SettingsGroup { rows(d.energyRows) }
            if let split = d.split, let ms = d.splitMs { DirectionSplit(words: split, confirmedMs: ms[0], unconfirmedMs: ms[1]) }
            SettingsLabel(text: L.rideMeasurementQuality)
            SettingsGroup { rows(d.qualityRows) }
            if let recovered = d.recoveredPill { RidePill(text: recovered, color: RideColors.orange).padding(.leading, 4) }
            if let automatic = d.automaticPill {
                RidePill(text: automatic, color: RideColors.blue).padding(.leading, 4)
                    .accessibilityLabel(d.automaticDescription ?? automatic)
            }
            if let notes = d.notes {
                SettingsLabel(text: L.rideNotesSection)
                VoltCard {
                    Text(notes).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // One button for every file this ride can export (RideExportFiles); the sheet says which apply.
            Button(action: openExport) {
                ViewThatFits(in: .horizontal) {
                    Label(L.rideExportData, systemImage: "arrow.down.to.line")
                    Label(L.rideExportDataShort, systemImage: "arrow.down.to.line")
                    Image(systemName: "arrow.down.to.line").accessibilityLabel(L.rideExportData)
                }
            }
            .buttonStyle(VoltSecondaryButtonStyle())
            .disabled(exportLoading)
            .padding(.top, 10)
            .accessibilityLabel(L.rideExportData)
            .accessibilityIdentifier("ride-export-open")
            Button(role: .destructive) { deleting = true } label: {
                Label(L.rideDelete, systemImage: "trash")
            }
            .buttonStyle(RideDangerButtonStyle())
            .accessibilityIdentifier("ride-delete")
        }
    }

    @ViewBuilder private func phoneRoute(_ route: PhoneRouteText.Section) -> some View {
        SettingsLabel(text: route.title)
        Text(route.caption).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4).accessibilityLabel(route.spokenCaption).accessibilityIdentifier("ride-phone-fixes")
        RideStatTiles(tiles: route.tiles, reasons: [nil, nil], descriptions: [nil, nil]) { rides.notify($0) }
        // The label with the LAB badge 4 points after it, centred on its words; under it where the two don't fit.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                SettingsLabel(text: route.accelerationTitle).fixedSize()
                LabBadge(text: L.labBadge)
            }
            VStack(alignment: .leading, spacing: 2) {
                SettingsLabel(text: route.accelerationTitle, whole: true)
                LabBadge(text: L.labBadge).padding(.leading, 4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(route.accelerationTitle + ", " + L.labDescription)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("ride-phone-acceleration")
        SettingsGroup { rows(route.acceleration) }
        Text(route.motionSamples).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4).accessibilityIdentifier("ride-phone-motion-samples")
    }

    /// The Direction ✓ / ? chip, which says its reason on a tap, in a 48-point target.
    private func directionChip(_ d: RideHistoryText.Details) -> some View {
        Button { rides.notify(d.directionReason) } label: {
            RidePill(text: d.directionChip, color: d.directionConfirmed ? VoltPalette.ok : RideColors.orange)
                .frame(minHeight: 48)
        }
        .buttonStyle(.voltRow)
        .accessibilityHint(d.directionReason)
    }

    /// RidesScreen.exportSheet: the ride's files read off the main thread, then the sheet; none without an analysis.
    private func openExport() {
        guard !exportLoading else { return }
        exportLoading = true
        rides.exportRide(id) { ride in
            exportLoading = false
            if let ride { exporting = ride } else { rides.notify(L.rideExportRecordingUnavailable) }
        }
    }

    private func heading(_ s: RideStore.Summary, _ d: RideHistoryText.Details) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(RideFormat.longDate(s.startWallMs, use24: RideFormat.uses24Hour()))
                .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            HStack(alignment: .center, spacing: 8) {
                Text(d.title).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text)
                    .lineLimit(3).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("ride-title")
                Button { renaming = true } label: {
                    Image(systemName: "pencil").voltSymbol(18).foregroundStyle(VoltPalette.text)
                        .frame(width: 52, height: 52)
                        .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.raised))
                }
                .buttonStyle(.voltRow)
                .accessibilityLabel(L.rideRename)
                .accessibilityIdentifier("ride-rename")
            }
            .padding(.top, 4).padding(.bottom, 12)
        }
    }

    @ViewBuilder private func rows(_ rows: [RideHistoryText.Row]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
            if i > 0 { Divider().padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal) }
            RideValueRow(row: row) { rides.notify($0) }
        }
    }
}

/// tiles(): two to a row, a row's tiles one height; at the accessibility sizes one to a row, so no word breaks.
struct RideStatTiles: View {
    let tiles: [RideHistoryText.Tile]
    let reasons: [String?]
    let descriptions: [String?]
    let tap: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let columns = typeSize.isAccessibilitySize ? 1 : 2
        VStack(spacing: 8) {
            ForEach(0..<(tiles.count + columns - 1) / columns, id: \.self) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(0..<columns, id: \.self) { c in
                        let i = row * columns + c
                        if i < tiles.count { tile(i) } else { Color.clear.frame(maxWidth: .infinity) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder private func tile(_ i: Int) -> some View {
        let t = tiles[i]
        let body = RideStatTile(tile: t)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(descriptions[i] ?? (t.label + ", " + t.value))
        if let reason = reasons[i] {
            Button { tap(reason) } label: { body }.buttonStyle(.voltRow).accessibilityHint(reason)
        } else {
            body
        }
    }
}

/// RidesScreen.tile: the glyph and label, then the value, its number bold and its unit small and muted; words with
/// no number ("Not measured") read quiet.
struct RideStatTile: View {
    let tile: RideHistoryText.Tile

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                // RidesScreen.tile: Android's own 16 dp line icon (ui.icon), muted.
                RideGlyph(key: tile.glyph, size: 16).foregroundStyle(VoltPalette.muted)
                Text(tile.label).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            value
        }
        .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(VoltPalette.surface))
    }

    @ViewBuilder private var value: some View {
        let text = tile.value
        if !text.contains(where: \.isNumber) && !"+-−≈".contains(text.first ?? " ") {
            Text(text).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.muted)
        } else {
            let (number, rest) = RideFormat.numberAndRest(text)
            (Text(number).font(VoltType.readingValue.font).foregroundStyle(VoltPalette.text)
             + Text(rest.isEmpty ? "" : " " + rest).font(VoltType.caption.weight(.medium).font).foregroundStyle(VoltPalette.muted))
        }
    }
}

/// RidesScreen.WarningSection's rows: under Battery & energy, only on a ride where the scooter sent a code (no heading
/// and no "No codes" row otherwise): one row per occurrence ("Code 36" · "3:42:18 PM · 4s"), then past the first 100 how
/// many more were left out, then the quiet note.
struct RideWarningCodesSection<Rows: View>: View {
    let known: RideWarningReader.Known
    @ViewBuilder let rows: ([RideHistoryText.Row]) -> Rows

    var body: some View {
        let use24 = RideFormat.uses24Hour()
        let clock: (Int64) -> String = {
            RidingShownFormat.clockSeconds(wallMs: $0, use24Hour: use24, zone: TimeZone.current, locale: Locale.current)
        }
        if let section = RideHistoryText.warningSection(known.codes, omitted: known.omitted, clock: clock) {
            SettingsLabel(text: section.title)
            SettingsGroup { rows(section.rows) }
                .accessibilityIdentifier("ride-warning-codes")
            if let more = section.more { note(more, id: "ride-warning-codes-more") }
            note(section.note, id: "ride-warning-codes-note")
        }
    }

    private func note(_ text: String, id: String) -> some View {
        Text(text).font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
            .padding(.horizontal, 4).accessibilityIdentifier(id)
    }
}

/// valueRow: the label and the value, bold and right-aligned (quiet when not measured); a partial Draw / Input row
/// carries the half-filled mark; a row with a reason says it on tap.
private struct RideValueRow: View {
    let row: RideHistoryText.Row
    let tap: (String) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The row's own width, measured (0 before it is).
    @State private var width: CGFloat = 0

    var body: some View {
        let stacked = RideValueRowFit.stacked(label: row.label, value: row.value, partial: row.partialSpoken != nil,
                                              quiet: row.quiet, width: width, typeSize: typeSize)
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: RideValueRowFit.gap))
        let content = layout {
            HStack(spacing: 6) {
                Text(row.label).font(VoltType.rowValue.font).foregroundStyle(VoltPalette.text)
                if row.partialSpoken != nil { HalfMark().frame(width: 12, height: 12).accessibilityHidden(true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(row.value).font(row.quiet ? VoltType.rowValue.font : VoltType.rowValue.weight(.bold).font)
                .foregroundStyle(row.quiet ? VoltPalette.muted : VoltPalette.text)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 11)
        .frame(minHeight: 48)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.partialSpoken ?? (row.label + ", " + row.value))
        if let reason = row.reason {
            Button { tap(reason) } label: { content }.buttonStyle(.voltRow).accessibilityHint(reason)
        } else {
            content
        }
    }
}

/// Whether a ride value row stacks its value under its name: always at the accessibility sizes, and otherwise when the
/// name's or the value's longest word can't fit whole in its half of the row (the narrow-label ladder: never a word
/// broken inside, as "Acceleration" at 320 pt with Volt's 140% and the largest standard size; #1024 r1). Judged by the
/// row's measured width; before it's measured (0), by the size alone.
enum RideValueRowFit {
    /// The space between the name and the value side by side.
    static let gap: CGFloat = 10
    /// The half-ring mark beside a partial row's name, and its spacing.
    static let mark: CGFloat = 12 + 6

    static func stacked(label: String, value: String, partial: Bool, quiet: Bool, width: CGFloat, typeSize: DynamicTypeSize) -> Bool {
        if typeSize.isAccessibilitySize { return true }
        guard width > 0 else { return false }
        let half: CGFloat = (width - 2 * VoltMetrics.groupCardPaddingHorizontal - gap) / 2
        let name: CGFloat = longest(label, VoltType.rowValue.uiFont(typeSize)) + (partial ? mark : 0)
        let shown: CGFloat = longest(value, (quiet ? VoltType.rowValue : VoltType.rowValue.weight(.bold)).uiFont(typeSize))
        return name > half || shown > half
    }

    /// The widest word of `text` (split at spaces) in `font`, rounded up.
    static func longest(_ text: String, _ font: UIFont) -> CGFloat {
        let words = text.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" || $0 == "\n" })
        var widest: CGFloat = 0
        for word in words { widest = max(widest, ceil((String(word) as NSString).size(withAttributes: [.font: font]).width)) }
        return widest
    }
}

/// partialGlyph: a ring with its left half filled, in orange.
private struct HalfMark: View {
    var body: some View {
        ZStack {
            Circle().strokeBorder(RideColors.orange, lineWidth: 1.5)
            Circle().inset(by: 1).trim(from: 0.25, to: 0.75).fill(RideColors.orange)
        }
    }
}

/// directionSplit: the confirmed-direction time against the rest, as a two-part bar with its two captions.
private struct DirectionSplit: View {
    let words: [String]
    let confirmedMs, unconfirmedMs: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geo in
                let a = Double(max(1, confirmedMs)), b = Double(max(1, unconfirmedMs))
                HStack(spacing: 0) {
                    Rectangle().fill(VoltPalette.accent).frame(width: geo.size.width * a / (a + b))
                    Rectangle().fill(VoltPalette.raised)
                }
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .frame(height: 8)
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(words[0]).frame(maxWidth: .infinity, alignment: .leading)
                    Text(words[1])
                }
                VStack(alignment: .leading, spacing: 2) { Text(words[0]); Text(words[1]) }
            }
            .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
        }
        .padding(.horizontal, 4).padding(.bottom, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words[2])
    }
}

/// pill(): a small rounded status chip tinted with one colour.
struct RidePill: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(VoltType.pill.weight(.semibold).font).foregroundStyle(color)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.13)))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Ui.dangerButton.
struct RideDangerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(VoltType.button.font)
            .padding(.horizontal, VoltMetrics.buttonPaddingHorizontal)
            .padding(.vertical, VoltMetrics.buttonPaddingVertical)
            .frame(maxWidth: .infinity, minHeight: VoltMetrics.buttonMinHeight)
            .foregroundStyle(VoltPalette.accentText)
            .background(RoundedRectangle(cornerRadius: VoltMetrics.buttonRadius, style: .continuous).fill(VoltPalette.accent.opacity(0.12)))
            .voltPress(configuration.isPressed, tint: VoltPress.dangerTint)
    }
}

/// detailSkeleton: shapes where the heading, chart and tiles will be while the ride is read.
private struct RideDetailSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            RoundedRectangle(cornerRadius: 6).fill(VoltPalette.raised).frame(width: 140, height: 12)
            RoundedRectangle(cornerRadius: 8).fill(VoltPalette.raised).frame(width: 220, height: 26)
            RoundedRectangle(cornerRadius: 20).fill(VoltPalette.surface).frame(height: 360)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L.ridesLoading)
    }
}

/// renameRide: the name (up to 200 characters), Cancel and Save; an empty name says so; Save waits for the write.
struct RenameRideSheet: View {
    @State var name: String
    let save: (String, @escaping (Bool) -> Void) -> Void
    @State private var empty = false
    @State private var saving = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    /// The longest start of `text` within the journal's 200 UTF-16 units, never splitting a character.
    static func limited(_ text: String, units: Int = 200) -> String {
        if text.utf16.count <= units { return text }
        var kept = "", count = 0
        for character in text {
            let size = character.utf16.count
            if count + size > units { break }
            kept.append(character); count += size
        }
        return kept
    }

    init(name: String, save: @escaping (String, @escaping (Bool) -> Void) -> Void) {
        _name = State(initialValue: name)
        self.save = save
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text(L.rideRename).font(VoltType.pageTitle.font).foregroundStyle(VoltPalette.text).accessibilityAddTraits(.isHeader)
                TextField(L.rideRenameHint, text: $name)
                    .font(VoltType.body.font)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VoltPalette.surface))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
                    // The journal keeps 200 UTF-16 units (RideStore.trim), so the field counts them, whole characters only.
                    .onChange(of: name) { _, value in
                        let kept = RenameRideSheet.limited(value)
                        if kept != value { name = kept }
                        empty = false; failed = false
                    }
                    .accessibilityIdentifier("ride-rename-field")
                if empty { Text(L.rideRenameEmpty).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText) }
                // A failed write says so here, in the sheet that stays open (and to VoiceOver), not on the page behind it.
                if failed {
                    Text(L.rideRenameFailed).font(VoltType.caption.font).foregroundStyle(VoltPalette.accentText)
                        .accessibilityIdentifier("ride-rename-failed")
                }
                Spacer()
            }
            .padding(VoltMetrics.pageSide)
            .background(VoltPalette.background.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L.cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L.rideRenameSave, action: commit).disabled(saving) }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium])
    }

    private func commit() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { empty = true; return }
        saving = true
        save(clean) { ok in
            saving = false
            if ok { dismiss(); return }
            failed = true
            UIAccessibility.post(notification: .announcement, argument: L.rideRenameFailed)
        }
    }
}

