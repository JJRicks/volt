// The online map's settings on the iPhone (MapPreferences, MapStyleControls; IOS-ANDROID-DIFFERENCES.md, Maps): the
// ride maps' Basemap and Dark map switches (RideRow), the consent step (MapPreferences.consent, naming Apple), Map
// settings (Online map [Off, Apple Maps], Map on Home's last ride and Dark map; Android's custom provider editor and map
// storage rows have no MapKit meaning and aren't shown), and the Map settings rows of Recording settings and About ›
// Your data with their summary. Everything reads and writes through VoltKit's AppleMapSettings: the iPhone's own keys
// (the card's switch among them: AppleMaps.cardKey) and the shared style; Android's just_back_basemap is never read.

import SwiftUI
import VoltKit

/// The online map's settings, kept current: every view showing them has one, all reading the same store.
final class MapSettingsModel: ObservableObject {
    let settings: AppleMapSettings
    @Published private(set) var rideMapsOn = false
    /// Map on Home's last ride, on and agreed to.
    @Published private(set) var cardOn = false
    @Published private(set) var style: String?
    private var observer: NSObjectProtocol?

    init(_ defaults: UserDefaults) {
        settings = AppleMapSettings(UserDefaultsPrefStorage(defaults))
        refresh()
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func refresh() {
        let on = settings.rideMapsOn, card = settings.cardOn, style = settings.style
        if on != rideMapsOn { rideMapsOn = on }
        if card != cardOn { cardOn = card }
        if style != self.style { self.style = style }
    }

    func dark(_ scheme: ColorScheme) -> Bool { MapStyle.dark(style, darkTheme: scheme == .dark) }

    /// The ride maps' switch: true when the consent step must ask first (nothing changes until it's approved).
    func setRideMaps(_ on: Bool) -> Bool {
        let step = settings.setRideMaps(on)
        refresh()
        return step == .ask
    }

    func approve() { settings.approveRideMaps(); refresh() }

    /// Map on Home's last ride (MapPreferences.setJustBack): true when the consent step must ask first.
    func setCard(_ on: Bool) -> Bool {
        let step = settings.setCard(on)
        refresh()
        return step == .ask
    }

    func approveCard() { settings.approveCard(); refresh() }

    func setDark(_ dark: Bool) { settings.setDark(dark); refresh() }

    /// Whether Map settings shows Dark map (MapStyle.shown): while either online map is on.
    var darkMapShown: Bool { MapStyle.shown(rideMaps: rideMapsOn, card: cardOn) }

    /// JustBackBasemap.summary for the Map settings rows: Off, Apple Maps, or Apple Maps · Last ride.
    var summary: String {
        AppleMaps.summary(rideMaps: rideMapsOn, card: cardOn, provider: AppleMaps.providerName, off: L.off, home: L.mapsLastRide)
    }
}

/// MapPreferences.consent: the provider, Android's privacy line naming Apple, Cancel and Enable basemap.
struct MapConsentAlert: ViewModifier {
    @Binding var isPresented: Bool
    let approved: () -> Void

    func body(content: Content) -> some View {
        content.alert(L.mapsConsentTitle, isPresented: $isPresented) {
            Button(L.cancel, role: .cancel) {}
            Button(L.mapsConsentEnable) { approved() }
        } message: {
            Text(AppleMaps.providerName + "\n\n" + AppleMaps.consentMessage)
        }
    }
}

extension View {
    func mapConsent(_ isPresented: Binding<Bool>, approved: @escaping () -> Void) -> some View {
        modifier(MapConsentAlert(isPresented: isPresented, approved: approved))
    }
}

// MARK: - The ride maps' row (MapStyleControls.RideRow)

/// Basemap, and while it's on Dark map: side by side, half each, when both whole labels fit (MapStyle.beside), else
/// Dark map on its own line under Basemap. No label is ever shortened.
struct RouteBasemapRow: View {
    @ObservedObject var maps: MapSettingsModel
    @Environment(\.colorScheme) private var scheme
    @State private var asking = false

    var body: some View {
        BasemapRowLayout(styleShown: maps.rideMapsOn) {
            switchView(L.mapsBasemap, on: Binding(get: { maps.rideMapsOn }, set: { on in asking = maps.setRideMaps(on) }))
                .padding(4)
                .accessibilityIdentifier("route-basemap")
            if maps.rideMapsOn {
                switchView(L.mapsDarkMap, on: Binding(get: { maps.dark(scheme) }, set: { maps.setDark($0) }))
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("ride_map_style")
            }
        }
        .mapConsent($asking) { maps.approve() }
        #if DEBUG
        .task {
            guard RouteMapRender.consent else { return }
            RouteMapRender.consent = false
            try? await Task.sleep(nanoseconds: 900_000_000)
            asking = maps.setRideMaps(true)
        }
        #endif
    }

    private func switchView(_ title: String, on: Binding<Bool>) -> some View {
        Toggle(isOn: on) {
            Text(title).font(VoltType.body.font).foregroundStyle(VoltPalette.text).fixedSize()
        }
        .tint(VoltPalette.accent)
        .frame(minHeight: 48)
    }
}

/// RideRow.onMeasure and arrange: two halves after Dark map's 16 pt gap and 4 pt end inset when both natural widths
/// fit, else stacked (Dark map inset 4 pt at the end).
struct BasemapRowLayout: Layout {
    let styleShown: Bool
    static let gap: CGFloat = 16, inset: CGFloat = 4

    private func beside(_ width: CGFloat, _ subviews: Subviews) -> Bool {
        guard styleShown, subviews.count > 1, width.isFinite else { return true }
        let basemap = subviews[0].sizeThatFits(.unspecified).width, style = subviews[1].sizeThatFits(.unspecified).width
        return MapStyle.beside(width: Int(width.rounded(.down)), gap: Int(Self.gap), inset: Int(Self.inset),
                               basemap: Int(basemap.rounded(.up)), style: Int(style.rounded(.up)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +)
        let frames = place(width, subviews)
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(bounds.width, subviews)) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ width: CGFloat, _ subviews: Subviews) -> [CGRect] {
        guard subviews.count > 1 else {
            return subviews.map { CGRect(origin: .zero, size: CGSize(width: width, height: $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)) }
        }
        if beside(width, subviews) {
            let half = ((width - Self.gap - Self.inset) / 2).rounded(.down)
            let h0 = subviews[0].sizeThatFits(ProposedViewSize(width: half, height: nil)).height
            let h1 = subviews[1].sizeThatFits(ProposedViewSize(width: half, height: nil)).height
            let height = max(h0, h1)
            return [CGRect(x: 0, y: (height - h0) / 2, width: half, height: h0),
                    CGRect(x: half + Self.gap, y: (height - h1) / 2, width: half, height: h1)]
        }
        let h0 = subviews[0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        let inner = width - 2 * Self.inset
        let h1 = subviews[1].sizeThatFits(ProposedViewSize(width: inner, height: nil)).height
        return [CGRect(x: 0, y: 0, width: width, height: h0), CGRect(x: Self.inset, y: h0, width: inner, height: h1)]
    }
}

/// The map's status line under the row (RidesScreen.mapPanel's mapStatus): orange caption, only while there's one.
struct RouteMapStatusLine: View {
    let message: String

    var body: some View {
        if !message.isEmpty {
            Text(message)
                .font(VoltType.caption.font)
                .foregroundStyle(RideColors.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4).padding(.top, 6)
                .accessibilityIdentifier("route-map-status")
        }
    }
}

// MARK: - Map settings (MapPreferences.show)

/// Map settings' sheet: Online map [Off, Apple Maps], Map on Home's last ride (JustBackControl), Dark map while an online
/// map is on, Done.
struct MapSettingsSheet: View {
    @StateObject private var maps: MapSettingsModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var asking = false
    @State private var askingCard = false

    init(defaults: UserDefaults) { _maps = StateObject(wrappedValue: MapSettingsModel(defaults)) }

    var body: some View {
        let options: [(label: String, value: String)] = [(L.off, "off"), (AppleMaps.providerName, "apple")]
        let choice = Binding<String>(get: { AppleMaps.choice(rideMapsOn: maps.rideMapsOn) == 1 ? "apple" : "off" },
                                     set: { picked in asking = maps.setRideMaps(picked == "apple") })
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) {
                    UnitsField(title: L.mapsOnlineMap, options: options, selection: choice)
                        .accessibilityIdentifier("map-settings-provider")
                    SettingsGroup {
                        SettingsToggleRow(title: L.mapsJustBack, isOn: Binding(get: { maps.cardOn }, set: { askingCard = maps.setCard($0) }))
                    }
                    .accessibilityIdentifier("map-settings-just-back")
                    // Its own consent step, on its own view (one alert per view).
                    .mapConsent($askingCard) { maps.approveCard() }
                    if maps.darkMapShown {
                        SettingsGroup {
                            SettingsToggleRow(title: L.mapsDarkMap, isOn: Binding(get: { maps.dark(scheme) }, set: { maps.setDark($0) }))
                        }
                        .accessibilityIdentifier("map_settings_style")
                    }
                }
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.vertical, 12)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.mapsSettingsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(VoltPalette.background, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .mapConsent($asking) { maps.approve() }
    }
}

/// A Map settings row with its summary (Recording settings' Map settings, About's Online map); opens the sheet.
struct MapSettingsRow: View {
    let title: String
    let defaults: UserDefaults
    var style: SettingsRowStyle = .setting
    var icon: String? = nil
    let identifier: String
    @StateObject private var maps: MapSettingsModel
    @State private var open = false

    init(title: String, defaults: UserDefaults, style: SettingsRowStyle = .setting, icon: String? = nil, identifier: String) {
        self.title = title; self.defaults = defaults; self.style = style; self.icon = icon; self.identifier = identifier
        _maps = StateObject(wrappedValue: MapSettingsModel(defaults))
    }

    var body: some View {
        SettingsActionRow(title: title, value: maps.summary, style: style, icon: icon, identifier: identifier) { open = true }
            .sheet(isPresented: $open) { MapSettingsSheet(defaults: defaults) }
            #if DEBUG
            .task {
                guard RouteMapRender.mapSettings, identifier == "preference-map" else { return }
                RouteMapRender.mapSettings = false
                try? await Task.sleep(nanoseconds: 600_000_000)
                open = true
            }
            #endif
    }
}
