// Widgets Home's dock (HubDock) and its header's Ride button. The dock: as many subjects as fit beside "All" in
// HubPages' dock order at 60 pt each (grown with text), shown in Home's order, each the subject's line glyph on a raised
// square over its short name; "All" opens Search and Settings, then every subject (HubDock.allSheet: a card of those two
// pages, then Clean Home's subjects list). Subjects the iPhone doesn't have yet are left out, as on Clean Home.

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
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @State private var width: CGFloat = 0
    @State private var showingAll = false
    /// The All sheet's own stack: a row's page is taken off it at once and opened on Home's (HubDock: the sheet closes).
    @State private var allPath: [Route] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let registry = AreaRegistry.shared.subjects
        let room = max(0, width - 2 * 14 - 2 * 4)
        let shown = WidgetsDockRule.subjects(width: room, textScale: WidgetsGrid.textScale(typeSize), available: Set(registry.keys))
        VStack(spacing: 0) {
        // The grab handle (51 x 6, the outline colour); the "All" item opens the sheet it stands for.
        Capsule().fill(VoltPalette.outline).frame(width: 51, height: 6).padding(.top, 4).padding(.bottom, 2)
            .accessibilityHidden(true)
        HStack(spacing: 0) {
            ForEach(shown, id: \.self) { id in
                if let subject = registry[id] {
                    NavigationLink(value: subject.route) {
                        item(icon: HubPages.icon(id), name: WidgetsDockRule.shortName(id))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(HubPages.title(id) ?? id)
                }
            }
            Button { showingAll = true } label: { item(icon: "more", name: TextCatalog.string("hub_all")) }
                .buttonStyle(.plain)
                .accessibilityLabel(TextCatalog.string("hub_dock_all"))
        }
        }
        .padding(.horizontal, 4).padding(.top, 4).padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
                .fill(VoltPalette.surface).ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(0.12), radius: 8, y: -2)
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sheet(isPresented: $showingAll) {
            NavigationStack(path: $allPath) {
                ScrollView {
                    VStack(spacing: 12) {
                        WidgetsAllPages()
                        CleanSubjectsList()
                    }
                    .padding(VoltMetrics.pageSide)
                }
                    .background(VoltPalette.background.ignoresSafeArea())
                    .navigationTitle(TextCatalog.string("hub_dock_all"))
                    .navigationBarTitleDisplayMode(.inline)
                    .navigationDestination(for: Route.self) { _ in Color.clear }
            }
            .onChange(of: allPath) { _, picked in
                guard let route = picked.first else { return }
                allPath = []
                WidgetsDockRule.openFromAll(route, router: router) { showingAll = false }
            }
            .presentationDetents([.medium, .large])
        }
        .accessibilityIdentifier("widgets-dock")
        #if DEBUG
        // Render widgets-dock-all: All opens, a row is picked (Battery), the sheet closes and the page shows on Home's stack.
        // widgets-dock-open: All opens and stays.
        .onAppear {
            guard let screen = RenderSetup.current?.screen, screen.hasPrefix("widgets-dock-") else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { showingAll = true }
            guard screen == "widgets-dock-all" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { allPath = [AreaRegistry.shared.subjects[HubPages.battery]!.route] }
        }
        #endif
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
private struct WidgetsAllPages: View {
    @ScaledMetric(relativeTo: .body) private var tile: CGFloat = 33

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

    private func line(_ page: String) -> some View {
        let title = HubPages.title(page) ?? page
        return NavigationLink(value: Route(page)) {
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
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
        .accessibilityIdentifier("widgets-ride")
    }
}

/// Redraws Home's cards with the ride controller (a recording's start, end and clock).
struct WidgetsRidesReader<Content: View>: View {
    @ObservedObject var rides: RideController
    @ViewBuilder let content: (RideController) -> Content
    var body: some View { content(rides) }

}
