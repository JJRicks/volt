// Widgets Home's dock (HubDock) and its header's Ride button. The dock: as many subjects as fit beside "All" in
// HubPages' dock order at 60 pt each (grown with text), shown in Home's order, each the subject's line glyph on a raised
// square over its short name; "All" opens every subject (the sheet holds Clean Home's subjects list). Subjects the
// iPhone doesn't have yet are left out, as on Clean Home.

import SwiftUI
import VoltKit

enum WidgetsDockRule {
    /// A row picked in the All sheet: the sheet closes and the page opens on Home's stack, as Android's sheet does.
    static func openFromAll(_ route: Route, router: Router, close: () -> Void) {
        close()
        router.path.append(route)
    }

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
                ScrollView { CleanSubjectsList().padding(VoltMetrics.pageSide) }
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
        .onAppear {
            guard RenderSetup.current?.screen == "widgets-dock-all" else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { showingAll = true }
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
