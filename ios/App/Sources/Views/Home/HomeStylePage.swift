// Settings › Home style (HomeStyleScreen): the Clean / Widgets choice (HomeStylePicker), then Clean Home's own choices:
// Quick actions (Edit Home), Overview readings (the battery card's two, one row opening their sheet: HomeReadingsSheet)
// and the moments' three switches, in the order the moments come (charging, recording, the last ride).
import SwiftUI
import VoltKit

struct HomeStylePage: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @AppStorage(PrefsRegistry.App.homeMomentCharging.name) private var chargingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRecording.name) private var recordingMoment = true
    @AppStorage(PrefsRegistry.App.homeMomentRide.name) private var rideMoment = true
    @State private var readingsOpen = false
    @State private var carryOpen = false
    @State private var carryAfterSheet = false

    var body: some View {
        VoltPage(title: TextCatalog.string("home_style_title")) {
            HomeStylePicker(widgets: model.widgetsHome) { model.setWidgetsHome($0) }
            SettingsGroup {
                // With no scooter saved there is nowhere to keep the four or the two (HomeStyleScreen's quickNames and
                // readings are null then): only the moments' switches show.
                if HomeStylePage.showsScooterRows(model) {
                    SettingsActionRow(title: TextCatalog.string("home_edit_quick_actions"), value: quickNames, identifier: "home-style-quick") {
                        router.homeEdit = .quick
                    }
                    SettingsDivider()
                    // One row for the two (HomeReadingsEditor.Row): its title over their names, opening their sheet.
                    SettingsActionRow(title: HomeReadingsText.title, subtitle: HomeReadingsText.summary(model.homeReadingKeys()),
                                      identifier: "home-style-overview-readings") { readingsOpen = true }
                    SettingsDivider()
                }
                SettingsToggleRow(title: TextCatalog.string("home_moment_charging"), isOn: $chargingMoment)
                SettingsDivider()
                SettingsToggleRow(title: TextCatalog.string("hub_moment_recording"), isOn: $recordingMoment)
                SettingsDivider()
                SettingsToggleRow(title: L.momentRide, isOn: $rideMoment)
            }
        }
        .sheet(isPresented: $readingsOpen, onDismiss: {
            if carryAfterSheet { carryAfterSheet = false; carryOpen = true }
        }) {
            HomeReadingsSheet(openCarry: { carryAfterSheet = true })
        }
        .sheet(isPresented: $carryOpen) { OdometerCarrySheet() }
        #if DEBUG
        .onAppear {
            if let screen = RenderSetup.current?.screen, screen.hasPrefix("home-readings-") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { readingsOpen = true }
            }
        }
        #endif
    }

    /// HomeStyleScreen: the Quick actions and Overview readings rows only with a scooter saved (an active profile).
    /// A running simulation keeps its own four and two in memory, so they show then too.
    static func showsScooterRows(_ model: AppModel) -> Bool {
        model.activeScooter != nil || model.homeConnection?.isSimulated == true
    }

    /// DashboardScreen.readingChooser's odometerCarry: while a carry-over exists, the way to its explanation and Remove
    /// below the Overview readings ("Odometer carried over" over what is carried), offered whichever two Home shows,
    /// so it's never stranded when the odometer isn't one of them. Nil without a carry-over.
    static func carryLine(_ record: OdometerCarry?, odometer: (Double) -> String) -> (title: String, includes: String)? {
        guard let record, let last = record.last, record.carriedKm > 0 else { return nil }
        let carried = odometer(record.carriedKm), day = OdometerCarrySheet.date(last.wall)
        let includes = record.carries.count == 1 ? TextCatalog.string("dashboard_odometer_carry_includes", carried, day)
            : TextCatalog.string("dashboard_odometer_carry_includes_many", carried, day)
        return (TextCatalog.string("dashboard_odometer_carry_title"), includes)
    }

    /// An odometer distance as Home writes one, in the unit settings.
    static func odometerText(_ km: Double) -> String {
        ReadingText.dashboard(key: "odometer_km", number: km, units: UnitPreferences.units(), temperature: UnitPreferences.temperature())
            ?? JavaFormat.fixed(km, 1)
    }

    private var quickNames: String {
        model.homeQuickIDs().compactMap { HomeQuickActions.entry($0).map(EditHomeSheet.fullName) }.joined(separator: ", ")
    }

    /// A reading's name as the battery card labels it.
    static func name(_ key: String) -> String {
        if key == HomeReadings.driveMode { return L.driveMode }
        if key == HomeReadings.odometer { return L.odometer }
        let metric = Telemetry().metrics.first { $0.key == key }
        return ScooterReadingLabels.label(key, fallback: metric?.label ?? key)
    }
}

/// HomeStylePicker: Clean and Widgets side by side (stacked where a half is too narrow or the text very large:
/// HomeStyleChoice.pickerSideBySide), each card its drawing (HomeStylePreview) over its name with the radio at the
/// name's right, or beside them when stacked, both cards the same height, the chosen one outlined in red; under them the
/// chosen style's line and that switching keeps the widget layout. Settings › Home style stores a pick at once; setup's
/// last step holds it until setup ends.
struct HomeStylePicker: View {
    let widgets: Bool
    let pick: (Bool) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.voltWindow) private var measuredWindow

    /// The stacked card's drawing width (HomeStylePicker: 104 dp).
    static let stackedPreviewWidth: CGFloat = 104
    /// A card's name (HomeStylePicker's 15.5 sp semibold).
    static let nameSpec = VoltTypeSpec(.semibold, 15.5, .body)
    /// Beside a side-by-side card's name: the card's padding (12 each side), the gap (8) and the radio (an 18 pt symbol,
    /// about 22 pt wide).
    static let nameChrome: CGFloat = 2 * 12 + 8 + 22

    /// Whether both names fit their side-by-side cards with no word broken (the narrow-label ladder; #953 F01): each
    /// name's longest word within a card's half of the width Android's rule measures (HomeStyleChoice.pickerSideBySide:
    /// (width - pickerChrome) / 2), less the card's padding, gap and radio. Italian's "Essenziale" at xxLarge with Volt's
    /// 120% on 375 pt (114 pt in 112.5) doesn't, so the cards stack.
    static func namesFitBeside(width: CGFloat, names: [String], typeSize: DynamicTypeSize) -> Bool {
        let room: CGFloat = (width - CGFloat(HomeStyleChoice.pickerChrome)) / 2 - nameChrome
        let font = nameSpec.uiFont(typeSize)
        for name in names {
            for word in name.split(whereSeparator: { $0 == " " || $0 == "\u{00A0}" }) {
                if ceil((String(word) as NSString).size(withAttributes: [.font: font]).width) > room { return false }
            }
        }
        return true
    }

    var body: some View {
        // Volt's window (HomeStyle.pickerSideBySide's screenWidthDp), not UIScreen.main: the Duo's outer display.
        let window = VoltScene.window(measuredWindow)
        let names = [TextCatalog.string("home_style_clean"), TextCatalog.string("home_style_widgets")]
        let sideBySide = HomeStyleChoice.pickerSideBySide(width: Double(window.width), textScale: Double(WidgetsGrid.textScale(typeSize)))
            && Self.namesFitBeside(width: window.width, names: names, typeSize: typeSize)
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if sideBySide {
                    HStack(alignment: .top, spacing: 10) { card(false, stacked: false, window: window); card(true, stacked: false, window: window) }
                } else {
                    // Each drawing beside its name while both names fit there whole; else both names under their
                    // drawings (the narrow-label ladder: "Widgets" never breaks inside the word, as at the largest text
                    // on 375 pt). Both cards alike.
                    ViewThatFits(in: .horizontal) {
                        VStack(spacing: 10) { card(false, stacked: true, beside: true, window: window); card(true, stacked: true, beside: true, window: window) }
                        VStack(spacing: 10) { card(false, stacked: true, beside: false, window: window); card(true, stacked: true, beside: false, window: window) }
                    }
                }
            }
            // EqualHeights: both cards as tall as the taller one.
            .fixedSize(horizontal: false, vertical: true)
            Text(TextCatalog.string(widgets ? "home_style_widgets_sub" : "home_style_clean_sub") + " " + TextCatalog.string("home_style_keeps_layout"))
                .font(VoltTypeSpec(.regular, 13.5, .footnote).font)
                .foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 2)
        }
        .padding(.bottom, 12 - VoltMetrics.cardGap)
    }

    private func card(_ isWidgets: Bool, stacked: Bool, beside: Bool = true, window: CGSize) -> some View {
        let selected = isWidgets == widgets
        let name = TextCatalog.string(isWidgets ? "home_style_widgets" : "home_style_clean")
        let cap = min(HomeStylePreview.maxHeight, (window.height * HomeStylePreview.windowShare).rounded())
        /// The name and the radio at its right; `whole`: the name on one line, never wrapped (to measure whether it fits
        /// beside the drawing).
        func title(whole: Bool) -> some View {
            HStack(spacing: 8) {
                Text(name).font(Self.nameSpec.font).foregroundStyle(VoltPalette.text)
                    .lineLimit(whole ? 1 : nil)
                    .fixedSize(horizontal: whole, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 18)).foregroundStyle(selected ? VoltPalette.accent : VoltPalette.muted)
            }
        }
        let stackedPreview = HomeStylePreview(clean: !isWidgets)
            .frame(width: Self.stackedPreviewWidth, height: HomeStylePreview.height(width: Self.stackedPreviewWidth, window: window.height))
        // Every tap is a pick, the selected card's too (HomeStylePicker.java's card click: picked.accept always), so a
        // tap on the style already shown still records it as chosen (#943 F02).
        return Button { pick(isWidgets) } label: {
            Group {
                if stacked && beside {
                    HStack(alignment: .center, spacing: 12) { stackedPreview; title(whole: true) }
                } else if stacked {
                    VStack(alignment: .leading, spacing: 10) { stackedPreview; title(whole: false) }
                } else {
                    VStack(spacing: 10) {
                        HomeStylePreview(clean: !isWidgets)
                            .aspectRatio(HomeStylePreview.virtualWidth / HomeStylePreview.virtualHeight, contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: cap)
                        title(whole: false)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(VoltPalette.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(selected ? VoltPalette.accent : VoltPalette.outline, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(TextCatalog.string(isWidgets ? "home_style_widgets_sub" : "home_style_clean_sub"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(isWidgets ? "home-style-widgets" : "home-style-clean")
    }
}
