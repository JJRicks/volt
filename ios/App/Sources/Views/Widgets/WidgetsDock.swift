// Widgets Home's dock (HubDock) and its header's Ride button. The dock: as many subjects as fit beside "All" in
// HubPages' dock order at 60 pt each (grown with text), shown in Home's order, each the subject's line glyph on a raised
// square over its short name; "All" opens Search and Settings, then every subject (HubDock.allSheet: a card of those two
// pages, then Clean Home's subjects list). Subjects the iPhone doesn't have yet are left out, as on Clean Home. An upward
// swipe on the dock pulls that sheet up under the finger, the dock itself growing into it (WidgetsDockSheet).

import SwiftUI
import VoltKit

enum WidgetsDockRule {
    /// A row picked in the All sheet: the sheet closes and the page opens on Home's stack, as Android's sheet does.
    @MainActor static func openFromAll(_ route: Route, router: Router, close: () -> Void) {
        close()
        // Search from here is a fresh open: an empty field with the keyboard up (MainActivity.openSearch).
        if route.page == HubPages.search { SearchLanding.shared.startFresh() }
        router.path.append(route)
    }

    /// The pages above the subjects in the All sheet, in HubDock.allSheet's order (Clean's header buttons, the same jobs).
    static let allPages = [HubPages.search, HubPages.settings]

    static let dockOrder = [HubPages.ride, HubPages.battery, HubPages.controls, HubPages.data, HubPages.lights, HubPages.service, HubPages.security]
    static let itemPt: CGFloat = 60

    /// HubDock's measures (HubPages.DOCK_SIDE_DP, DOCK_PADDING_DP, DOCK_LIFT_DP; HubDock.ITEM_DP, WIDE_ITEM_DP, WIDE_SIDE_DP):
    /// on a phone the items keep the old tab bar's place, 14 from each side plus the dock's 4 of padding, and their row is
    /// lifted 10 over the dock's 4 above the home indicator; an item is at least 64 tall. A wide window centres the dock
    /// with at least 24 at each side, each item at most 96 wide.
    static let sidePt: CGFloat = 14, paddingPt: CGFloat = 4, liftPt: CGFloat = 10, itemMinPt: CGFloat = 64
    static let wideItemPt: CGFloat = 96, wideSidePt: CGFloat = 24
    /// Ui.nav's caption: 10 (sp) under the tile with a 5 gap, at most two lines of whole words, 2 in from each side of its
    /// item, 3 between its lines.
    static let caption = VoltTypeSpec(.regular, 10, .caption2)
    static let captionGap: CGFloat = 5, captionSide: CGFloat = 2, captionLines = 2, captionLineGap: CGFloat = 3

    /// A subject's short name under its dock icon (hub_subject_<name>_short).
    static func shortName(_ id: String) -> String {
        let key = "hub_subject_" + id.replacingOccurrences(of: "hub.", with: "") + "_short"
        return TextCatalog.string(key)
    }

    /// HubPages.dockSubjects(widthDp, textScale) over the subjects the iPhone has.
    static func subjects(width: CGFloat, textScale: CGFloat, available: Set<String>) -> [String] {
        let item = itemPt * max(1, textScale)
        let slots = Int((width / item).rounded(.down))
        let count = max(1, min(HubPages.subjects.count, slots - 1))
        let order = dockOrder.filter { available.contains($0) }
        return HubPages.subjects.filter { id in order.firstIndex(of: id).map { $0 < count } ?? false }
    }

    /// Whether the dock takes the wide layout: the window (not the dock) at Volt's text scale (MainActivity: expanded =
    /// Ui.wideLayout(), WideLayout.wide).
    static func wide(windowWidth: CGFloat, textScale: CGFloat) -> Bool {
        // Whole points, saturated (a window is never near Int's range, but a bad measure must not trap).
        windowWidth.isFinite && windowWidth > 0
            && WideLayout.wide(widthDp: Int(min(windowWidth, 100_000).rounded(.down)), textScale: Float(textScale))
    }

    /// The subjects a dock shows: every one the iPhone has when wide (HubDock: shown = SUBJECTS), else as many as fit the
    /// phone's room (the width the dock is given less its sides and padding).
    static func shown(room: CGFloat, wide: Bool, textScale: CGFloat, available: Set<String>) -> [String] {
        if wide { return HubPages.subjects.filter { available.contains($0) } }
        return subjects(width: max(0, room - 2 * sidePt - 2 * paddingPt), textScale: textScale, available: available)
    }

    /// The dock's own width: the room it's given on a phone; wide, at most 96 an item plus its padding, never more than
    /// the window less its 24 margins (HubDock.Dock.onMeasure, layoutParams), nor than its room (a sideways iPhone's
    /// safe area).
    static func width(windowWidth: CGFloat, room: CGFloat, wide: Bool, items: Int) -> CGFloat {
        guard wide else { return room }
        return max(0, min(wideItemPt * CGFloat(items) + 2 * paddingPt, windowWidth - 2 * wideSidePt, room))
    }

    /// The dock's padding at its sides: the tab bar's margin plus its padding on a phone, the padding alone when wide.
    static func sidePadding(wide: Bool) -> CGFloat { wide ? paddingPt : sidePt + paddingPt }

    /// HubPages.wideDockNames: true when every full name fits on one line in its item (the item's width less 2 a side),
    /// so a wide dock shows full names; else every item shows its short name, keeping the row even.
    static func wideNames(_ nameWidths: [CGFloat], room: CGFloat, items: Int) -> Bool {
        guard items > 0 else { return false }
        let dock = min(wideItemPt * CGFloat(items) + 2 * paddingPt, room)
        let caption = (dock - 2 * paddingPt) / CGFloat(items) - 2 * captionSide
        return nameWidths.allSatisfy { $0 <= caption }
    }

    /// Ui.nav's ladder (StatusRungs with maxLines 2, an icon beside it): the first rung that keeps to two lines broken only
    /// between words in `room`; nil when none does, and the item shows its icon alone.
    static func captionRung(_ rungs: [String], room: CGFloat, measure: (String) -> CGFloat) -> String? {
        rungs.first { wholeLines($0, room: room, lines: captionLines, measure: measure) }
    }

    /// Whether text wraps into at most `lines` lines of `room`, breaking only at spaces (StatusRungs.wholeLines: a word
    /// wider than the line fails, as a cut word would).
    static func wholeLines(_ text: String, room: CGFloat, lines: Int, measure: (String) -> CGFloat) -> Bool {
        if text.isEmpty { return true }
        guard room > 0 else { return false }
        var used = 1
        var line = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            if measure(word) > room { return false }
            let next = line.isEmpty ? word : line + " " + word
            if measure(next) <= room { line = next; continue }
            used += 1
            if used > lines { return false }
            line = word
        }
        return true
    }

    /// The dock's edge (HubDock: the stroke and shadow): its 1 pt hairline, the text colour over the dock's surface at .12
    /// (light) or .14 (dark), and its elevation-8 shadow's ambient and spot strengths (the window's .12 and .36, times .35 and
    /// .4 light, 1 and 1 dark).
    static func hairStrength(dark: Bool) -> Double { dark ? 0.14 : 0.12 }
    static func shadow(dark: Bool) -> (ambient: Double, spot: Double) { dark ? (0.12, 0.36) : (0.12 * 0.35, 0.36 * 0.4) }
}

/// The window's width as Home measured it (system bars included), for the dock's wide rule.
private struct WidgetsWindowWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
extension EnvironmentValues {
    var widgetsWindowWidth: CGFloat {
        get { self[WidgetsWindowWidthKey.self] }
        set { self[WidgetsWindowWidthKey.self] = newValue }
    }
}

struct WidgetsDock: View {
    /// The All sheet the dock grows into (WidgetsDockSheet), drawn over Home by Home.
    @ObservedObject var sheet: WidgetsDockSheet
    @EnvironmentObject private var router: Router
    /// The dock's touch is down: a touch the system takes ends without its onEnded (an alert, a call), and the pull it
    /// started then settles by where it is (DragSheet.Pull's ACTION_CANCEL).
    @GestureState private var touching = false
    /// The width the page gives the dock (its safe area's), which a wide dock centres in.
    @State private var room: CGFloat = 0

    var body: some View {
        // While the sheet shows it draws the dock (its surface, then its buttons fading out), so the dock itself is hidden
        // in that same frame (HubDock's Source.handed). Its touch stays here: an upward swipe anywhere on it pulls the
        // sheet, which follows the finger from then on (HubDock.Dock, DragSheet.Pull).
        WidgetsDockFace(sheet: sheet, ghost: false, room: room)
            .opacity(sheet.handed ? 0 : 1)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($touching) { _, down, _ in down = true }
                .onChanged { sheet.dockChanged($0) }
                .onEnded { sheet.dockEnded($0) })
            .onChange(of: touching) { _, down in if !down { sheet.dockTouchGone() } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { sheet.dockMoved($0) }
            // The dock goes (Home edited, or left for a page): the sheet goes too, or finishes its close.
            .onDisappear { sheet.leave() }
            .accessibilityIdentifier("widgets-dock")
            #if DEBUG
            // Render widgets-dock-all: All opens, a row is picked (Battery), the sheet closes and the page shows on Home's stack.
            // widgets-dock-open: All opens and stays.
            .onAppear {
                guard let screen = RenderSetup.current?.screen, screen.hasPrefix("widgets-dock-") else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { sheet.openAll() }
                guard screen == "widgets-dock-all" else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                    sheet.openRow(AreaRegistry.shared.subjects[HubPages.battery]!.route, router: router)
                }
            }
            #endif
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }
}

/// The dock's face: the grab handle over the items, on the dock's surface. ghost: the sheet's copy of the items, drawn on
/// its own surface where the dock was while they fade out, without the dock's surface and taking no touch.
struct WidgetsDockFace: View {
    @ObservedObject var sheet: WidgetsDockSheet
    let ghost: Bool
    /// The width the dock may take (the page's, or the sheet's copy's own); 0 until measured: then its own width.
    var room: CGFloat = 0
    @EnvironmentObject private var router: Router
    @EnvironmentObject private var model: AppModel
    @State private var measuredWidth: CGFloat = 0
    @Environment(\.widgetsWindowWidth) private var windowWidth
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    /// Counts the phone's significant time changes (midnight, a new zone): read below, so the dock redraws and a reminder
    /// that turns due with the new day shows its dot while Home stays open.
    @State private var timeChanges = 0

    var body: some View {
        let _ = timeChanges
        let registry = AreaRegistry.shared.subjects
        // The room it's given (else its own width), and the window as Home measured it (else, a test's bare dock, the room).
        let room = self.room > 0 ? self.room : measuredWidth
        let window = windowWidth > 0 ? windowWidth : room
        let scale = WidgetsGrid.textScale(typeSize)
        let wide = WidgetsDockRule.wide(windowWidth: window, textScale: scale)
        let shown = WidgetsDockRule.shown(room: room, wide: wide, textScale: scale, available: Set(registry.keys))
        let dockWidth = WidgetsDockRule.width(windowWidth: window, room: room, wide: wide, items: shown.count + 1)
        let side = WidgetsDockRule.sidePadding(wide: wide)
        let itemWidth = max(0, (dockWidth - 2 * side) / CGFloat(shown.count + 1))
        let font = WidgetsDockRule.caption.uiFont(typeSize)
        let measure: (String) -> CGFloat = { ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up) }
        let fullNames = wide && WidgetsDockRule.wideNames(shown.map { measure(HubPages.title($0) ?? $0) },
                                                          room: min(window - 2 * WidgetsDockRule.wideSidePt, room), items: shown.count + 1)
        let captionRoom = itemWidth - 2 * WidgetsDockRule.captionSide
        // A check is due: Service's tile shows it, or All's when Service isn't shown (HubDock: `if (service == null)
        // service = all`, then refresh's MaintenanceScreen.markTab).
        let serviceDue = model.serviceDue()
        let allDue = serviceDue && !shown.contains(HubPages.service)
        let snoozeEnd = model.maintenance.nextSnoozeEnd(model.maintenanceScope)
        VStack(spacing: 0) {
            // The grab handle (51 x 6, the outline colour): the swipe up it stands for opens the All sheet, as "All" does.
            Capsule().fill(VoltPalette.outline).frame(width: 51, height: 6).padding(.top, 4).padding(.bottom, 2)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 0) {
                ForEach(shown, id: \.self) { id in
                    if let subject = registry[id] {
                        let short = WidgetsDockRule.shortName(id)
                        let name = HubPages.title(id) ?? id
                        // Service's orange dot while a check is due, and "…, maintenance due" said (HubDock.refresh:
                        // MaintenanceScreen.markTab), as the All sheet's row.
                        let due = id == HubPages.service && serviceDue
                        // Its full name on a long press (HubDock.item's setTooltipText; parity A19).
                        TooltipButton(tooltip: name, name: SubjectRow.spokenName(name, due: due), action: {
                            // Ui.nav's click: the tick, then the page.
                            VoltHaptics.tick()
                            sheet.openItem(subject.route, router: router)
                        }) {
                            item(icon: HubPages.icon(id),
                                 caption: WidgetsDockRule.captionRung([fullNames ? name : short, short], room: captionRoom, measure: measure),
                                 width: itemWidth, due: due)
                        }
                        .buttonStyle(WidgetsDockFace.press)
                    }
                }
                let all = TextCatalog.string("hub_all")
                let allName = TextCatalog.string("hub_dock_all")
                // Spoken "All subjects, maintenance due" while it stands for a due Service (markTab's maintenanceTabDue).
                TooltipButton(tooltip: allName, name: SubjectRow.spokenName(allName, due: allDue), action: {
                    VoltHaptics.tick()
                    sheet.openAll()
                }) {
                    item(icon: "more", caption: WidgetsDockRule.captionRung([all], room: captionRoom, measure: measure), width: itemWidth,
                         due: allDue)
                }
                .buttonStyle(WidgetsDockFace.press)
            }
        }
        .padding(.horizontal, side)
        .padding(.top, WidgetsDockRule.paddingPt)
        .padding(.bottom, WidgetsDockRule.paddingPt + WidgetsDockRule.liftPt)
        // Wide: its own width, centred by the dock's frame; a phone's fills its room.
        .frame(width: wide ? dockWidth : nil)
        .frame(maxWidth: wide ? nil : .infinity)
        .background {
            if !ghost { WidgetsDockEdge(wide: wide, scheme: scheme) }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            timeChanges &+= 1
        }
        // And once when a snooze ends (its clock time, mid-day), so a check due under it shows its dot (#1078 r2 P3).
        .task(id: snoozeEnd) {
            guard let snoozeEnd else { return }
            if await WidgetsDockFace.waitPast(snoozeEnd, now: model.maintenance.now) { timeChanges &+= 1 }
        }
    }

    /// Waits until the wall clock (`now`, ms) reaches `end`, sleeping again after an early wake; false when cancelled.
    /// The continuous clock counts the time the phone slept, so a snooze that ended meanwhile redraws on waking.
    static func waitPast(_ end: Int64, now: () -> Int64,
                         sleep: (Int64) async throws -> Void = { try await Task.sleep(for: .milliseconds($0), clock: .continuous) }) async -> Bool {
        while !Task.isCancelled {
            let left = end - now()
            if left <= 0 { return true }
            do { try await sleep(left) } catch { return false }
        }
        return false
    }

    /// Ui.nav's press: the accent at 30/255 in the item's 18 pt corners, and Ui.pressFeedback's 98%.
    static let press = VoltPressStyle(tint: VoltPalette.accent.opacity(30.0 / 255), shape: .rounded(18), scales: true)

    /// Ui.nav's item as HubDock tiles it: the line icon on a 39 pt raised square (12 pt corners), the caption 5 under it,
    /// 4 above and below, at least 64 tall; a name that keeps to no two lines leaves the icon alone.
    private func item(icon: String, caption: String?, width: CGFloat, due: Bool = false) -> some View {
        VStack(spacing: WidgetsDockRule.captionGap) {
            VoltLineIcon(key: icon, size: 20, fallback: CleanSubjectsList.symbol(icon))
                .foregroundStyle(VoltPalette.accentText)
                .frame(width: 39, height: 39)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VoltPalette.raised))
                .overlay(alignment: .topTrailing) { if due { WidgetsDueDot().offset(x: WidgetsDueDot.side / 2, y: -WidgetsDueDot.side / 3) } }
            if let caption {
                Text(caption)
                    .font(WidgetsDockRule.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .multilineTextAlignment(.center)
                    .lineLimit(WidgetsDockRule.captionLines)
                    .lineSpacing(WidgetsDockRule.captionLineGap)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, WidgetsDockRule.captionSide)
            }
        }
        .padding(.vertical, 4)
        .frame(width: width)
        .frame(minHeight: WidgetsDockRule.itemMinPt)
        .contentShape(Rectangle())
    }
}

/// Service's "check due" dot on its dock tile (MaintenanceScreen.markTab in the dock's orange): 12 pt, the orange inside
/// a 2 pt ring of the page's background, its centre on the tile's top-trailing edge and a third of it above the tile.
struct WidgetsDueDot: View {
    static let side: CGFloat = 12, ring: CGFloat = 2

    var body: some View {
        Circle().fill(ServicePalette.orange)
            .padding(WidgetsDueDot.ring)
            .background(Circle().fill(VoltPalette.background))
            .frame(width: WidgetsDueDot.side, height: WidgetsDueDot.side)
            .accessibilityHidden(true)
            .accessibilityIdentifier("widgets-dock-due")
    }
}

/// The dock's surface (HubDock.sheet): its fill with only the top corners rounded, its 1 pt hairline and its shadow. The
/// outline's bottom edge, and on a phone its sides, lie just outside the screen (HubPages.dockSheetInsets), so only the
/// top edge and corners draw it; a wide dock keeps its sides.
struct WidgetsDockEdge: View {
    let wide: Bool
    let scheme: ColorScheme

    var body: some View {
        let colours = WidgetsDockColours(scheme: scheme)
        let shadow = WidgetsDockRule.shadow(dark: scheme == .dark)
        let shape = UnevenRoundedRectangle(topLeadingRadius: WidgetsDockSheet.dockCorner, topTrailingRadius: WidgetsDockSheet.dockCorner,
                                           style: .continuous)
        shape
            .fill(WidgetsDockColours.colour(colours.dock))
            .overlay(shape.strokeBorder(WidgetsDockColours.colour(colours.hair), lineWidth: 1))
            .shadow(color: .black.opacity(shadow.ambient), radius: 8, y: 0)
            .shadow(color: .black.opacity(shadow.spot), radius: 8, y: 4)
            .padding(.horizontal, wide ? 0 : -1)
            .padding(.bottom, -1)
            .ignoresSafeArea(edges: .bottom)
    }
}

/// The All sheet's first card (HubDock.allSheet's pageLine rows): Search, a rule, Settings, each its page's glyph on the
/// raised tile, its name and the chevron, as a subject row without a summary. A row is a link on the sheet's own stack,
/// so it opens on Home's as a subject does (WidgetsDockRule.openFromAll).
struct WidgetsAllPages: View {
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 33
    @Environment(\.sheetRowOpen) private var rowOpen

    var body: some View {
        VoltCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(WidgetsDockRule.allPages.enumerated()), id: \.element) { index, page in
                    if index > 0 { Rectangle().fill(VoltPalette.outline).frame(height: 1) }
                    line(page)
                }
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.groupCardPaddingVertical)
        }
    }

    @ViewBuilder private func line(_ page: String) -> some View {
        let title = HubPages.title(page) ?? page
        if let rowOpen {
            Button { rowOpen(Route(page)) } label: { label(page, title) }.modifier(AllPageRow(page: page, title: title))
        } else {
            NavigationLink(value: Route(page)) { label(page, title) }.modifier(AllPageRow(page: page, title: title))
        }
    }

    private func label(_ page: String, _ title: String) -> some View {
            HStack(spacing: 12) {
                VoltLineIcon(key: HubPages.icon(page), size: tile * 18 / 33)
                    .foregroundStyle(VoltPalette.accentText)
                    .frame(width: tile, height: tile)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VoltPalette.raised))
                    .accessibilityHidden(true)
                Text(title)
                    .font(VoltTypeSpec(.medium, 15.5, .body).font)
                    .foregroundStyle(VoltPalette.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                VoltLineIcon(key: "chevron", size: CleanSubjectsList.chevronPt)
                    .foregroundStyle(VoltPalette.muted)
                    .padding(.leading, 8)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 5)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
    }
}

private struct AllPageRow: ViewModifier {
    let page: String, title: String
    func body(content: Content) -> some View {
        content
            .buttonStyle(.voltRow)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            // Clean's header tags, as Android's rows carry them.
            .accessibilityIdentifier(page == HubPages.search ? "home-search" : "home-settings")
    }
}

/// The header's Ride button (RidingScreen.entry): Android's red pill, 40 tall, with the 20 pt speedometer and RIDE (14 bold,
/// .06 tracking), 14 in at the start and 18 at the end, in a 48 target; it opens riding mode's page. On a tight header
/// (the labelled pill would take more than a third of the window: RidingFocus.rideLabelFits) it is the same red 40 pt
/// disc with the speedometer alone; the word never shrinks.
struct WidgetsRideButton: View {
    let action: () -> Void
    @Environment(\.widgetsWindowWidth) private var windowWidth
    @Environment(\.dynamicTypeSize) private var typeSize

    static let word = VoltTypeSpec(.bold, 14, .headline)
    static let tracking: CGFloat = 0.06 * 14

    /// RidingScreen.entry's onMeasure: the labelled pill (20 + 8 + 32 around the word) against the header, the window
    /// less 36. No window measured yet (a bare test view): labelled.
    static func labelled(wordWidth: CGFloat, windowWidth: CGFloat) -> Bool {
        guard windowWidth > 0 else { return true }
        return RidingFocus.rideLabelFits(labelledWidthPx: Float(20 + 8 + 32 + wordWidth), headerWidthPx: Float(windowWidth - 36))
    }

    var body: some View {
        let title = TextCatalog.string("riding_ride_button")
        let font = WidgetsRideButton.word.uiFont(typeSize)
        let width = (title as NSString).size(withAttributes: [.font: font, .kern: WidgetsRideButton.tracking]).width
        let fits = WidgetsRideButton.labelled(wordWidth: width, windowWidth: windowWidth)
        Button(action: action) {
            HStack(spacing: 8) {
                VoltLineIcon(key: "speed", size: 20)
                if fits {
                    Text(title).font(WidgetsRideButton.word.font).tracking(WidgetsRideButton.tracking).lineLimit(1).fixedSize()
                }
            }
            .foregroundStyle(.white)
            .padding(.leading, fits ? 14 : 0).padding(.trailing, fits ? 18 : 0)
            .frame(width: fits ? nil : 40, height: 40)
            .background(Capsule().fill(VoltPalette.accent))
            .frame(minWidth: 48, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltPill(onAccent: true))
        .accessibilityLabel(TextCatalog.string("riding_ride_description"))
        .accessibilityIdentifier("widgets-ride")
    }
}

/// Redraws Home's cards with the ride controller (a recording's start, end and clock).
struct WidgetsRidesReader<Content: View>: View {
    @ObservedObject var rides: RideController
    @ViewBuilder let content: (RideController) -> Content
    var body: some View { content(rides) }

}
