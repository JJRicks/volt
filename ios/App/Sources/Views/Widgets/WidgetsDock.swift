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
}

struct WidgetsDock: View {
    /// The All sheet the dock grows into (WidgetsDockSheet), drawn over Home by Home.
    @ObservedObject var sheet: WidgetsDockSheet
    @EnvironmentObject private var router: Router
    /// The dock's touch is down: a touch the system takes ends without its onEnded (an alert, a call), and the pull it
    /// started then settles by where it is (DragSheet.Pull's ACTION_CANCEL).
    @GestureState private var touching = false

    var body: some View {
        // While the sheet shows it draws the dock (its surface, then its buttons fading out), so the dock itself is hidden
        // in that same frame (HubDock's Source.handed). Its touch stays here: an upward swipe anywhere on it pulls the
        // sheet, which follows the finger from then on (HubDock.Dock, DragSheet.Pull).
        WidgetsDockFace(sheet: sheet, ghost: false)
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
    }
}

/// The dock's face: the grab handle over the items, on the dock's surface. ghost: the sheet's copy of the items, drawn on
/// its own surface where the dock was while they fade out, without the dock's surface and taking no touch.
struct WidgetsDockFace: View {
    @ObservedObject var sheet: WidgetsDockSheet
    let ghost: Bool
    @EnvironmentObject private var router: Router
    @State private var width: CGFloat = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let registry = AreaRegistry.shared.subjects
        let room = max(0, width - 2 * 14 - 2 * 4)
        let shown = WidgetsDockRule.subjects(width: room, textScale: WidgetsGrid.textScale(typeSize), available: Set(registry.keys))
        VStack(spacing: 0) {
            // The grab handle (51 x 6, the outline colour): the swipe up it stands for opens the All sheet, as "All" does.
            Capsule().fill(VoltPalette.outline).frame(width: 51, height: 6).padding(.top, 4).padding(.bottom, 2)
                .accessibilityHidden(true)
            HStack(spacing: 0) {
                ForEach(shown, id: \.self) { id in
                    if let subject = registry[id] {
                        Button { sheet.openItem(subject.route, router: router) } label: {
                            item(icon: HubPages.icon(id), name: WidgetsDockRule.shortName(id))
                        }
                        .buttonStyle(.voltRow)
                        .accessibilityLabel(HubPages.title(id) ?? id)
                    }
                }
                Button { sheet.openAll() } label: { item(icon: "more", name: TextCatalog.string("hub_all")) }
                    .buttonStyle(.voltRow)
                    .accessibilityLabel(TextCatalog.string("hub_dock_all"))
            }
        }
        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background {
            if !ghost {
                UnevenRoundedRectangle(topLeadingRadius: WidgetsDockSheet.dockCorner, topTrailingRadius: WidgetsDockSheet.dockCorner, style: .continuous)
                    .fill(VoltPalette.surface).ignoresSafeArea(edges: .bottom)
                    .shadow(color: .black.opacity(WidgetsDockSheet.dockShadow), radius: 8, y: -2)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func item(icon: String, name: String) -> some View {
        VStack(spacing: 6) {
            Group {
                if icon == "more" { Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)) }
                else { VoltLineIcon(key: icon, size: 20, fallback: CleanSubjectsList.symbol(icon)) }
            }
            .foregroundStyle(VoltPalette.accentText)
            .frame(width: 39, height: 39)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VoltPalette.raised))
            Text(name).font(VoltTypeSpec(.regular, 12, .footnote).font).foregroundStyle(VoltPalette.muted).lineLimit(1).fixedSize()
        }
        .frame(maxWidth: .infinity, minHeight: 60)
        .contentShape(Rectangle())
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

/// The header's Ride button: Android's red pill with the speedometer over RIDE; it opens riding mode's page.
struct WidgetsRideButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VoltLineIcon(key: "speed", size: 18)
                Text(TextCatalog.string("riding_ride_button")).font(VoltTypeSpec(.bold, 15, .headline).font).lineLimit(1).fixedSize()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Capsule().fill(VoltPalette.accent))
            .contentShape(Capsule())
        }
        .buttonStyle(.voltPill(onAccent: true))
        .accessibilityIdentifier("widgets-ride")
    }
}

/// Redraws Home's cards with the ride controller (a recording's start, end and clock).
struct WidgetsRidesReader<Content: View>: View {
    @ObservedObject var rides: RideController
    @ViewBuilder let content: (RideController) -> Content
    var body: some View { content(rides) }

}
