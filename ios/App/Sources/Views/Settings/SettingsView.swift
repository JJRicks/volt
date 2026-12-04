// Settings (HubPages.SETTINGS) as Android lays it out (MoreScreen's index): one card of app-wide choices (Appearance,
// Units, Text size, Language, Haptic feedback), "Scooters & data" (My scooters), "About" (About & permissions, Developer
// options), then the version footer. Android's rows have no icon tiles here, and each row's value sits beside its name.
// Rows the iPhone doesn't have yet are left out (work/ios-port/settings-STATE.md lists them): Home style, Updates (the App Store and TestFlight update the app), the setup checklist and the issue report link.

import SwiftUI
import VoltKit

extension VoltType {
    /// The version footer under Settings (MoreScreen: 11.5 sp, muted, centred).
    static let settingsFooter = VoltTypeSpec(.regular, 11.5, .caption)
    /// The text-size sheet's sample (MoreScreen.textSize: 18 sp bold, previewed at the chosen scale).
    static let textSample = VoltTypeSpec(.bold, 18, .body)
    /// The About card's version line (MoreScreen.privacy: 17 sp bold).
    static let aboutVersion = VoltTypeSpec(.bold, 17, .title3)
}

/// Volt's version as Android's AppVersion.name gives it: the installed version, "unknown" when there is none.
enum AppVersionName {
    static var name: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return version.isEmpty ? "unknown" : version
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(UnitPreferences.unitsKey) private var units = UnitPreferences.unitsDefault
    @AppStorage(UnitPreferences.temperatureKey) private var temperature = UnitPreferences.temperatureDefault
    @AppStorage(TimeFormat.pref.name) private var timeFormat: String?
    @AppStorage(Appearance.pref.name) private var theme: String?
    @AppStorage(TextSize.pref.name) private var textScale: Double = Double(TextSize.fallback)
    @AppStorage(PrefsRegistry.App.appLanguage.name) private var language = ""
    @AppStorage(PrefsRegistry.App.hapticsEnabled.name) private var haptics = true
    @EnvironmentObject private var router: Router

    var body: some View {
        VoltPage(title: L.settings) {
            appGroup
            SettingsLabel(text: L.settingsSectionScooters)
            SettingsGroup {
                SettingsLinkRow(title: L.scooters, subtitle: scootersSubtitle, route: .scooters)
                SettingsDivider()
                SettingsActionRow(title: L.backupAndRestore, identifier: "data-backup") { AppSession.current?.askBackup() }
                    .searchAnchor(HubSearchTables.settingBackup)
            }
            SettingsLabel(text: L.settingsSectionAbout)
            aboutGroup
            footer
        }
        .navigationTitle("")
        #if DEBUG
        .onAppear { openRenderSheet() }
        #endif
    }

    /// The card of app-wide choices (MoreScreen.preferences).
    private var appGroup: some View {
            SettingsGroup {
                SettingsActionRow(title: L.appearance, value: Appearance.value(theme), identifier: "preference-appearance") { router.settingsSheet = .appearance }
                SettingsDivider()
                SettingsLinkRow(title: L.unitsRow, value: unitsValue, route: .units).searchAnchor(HubSearchTables.settingUnits)
                SettingsDivider()
                // Android's Home style page (HubPages.SETTINGS_HOME): Clean's quick actions, overview readings and moments.
                SettingsLinkRow(title: TextCatalog.string("home_style_title"), value: TextCatalog.string("home_style_clean"),
                                route: Route(HubPages.settingsHome))
                    .searchAnchor(HubSearchTables.settingHomeStyle)
                SettingsDivider()
                SettingsActionRow(title: L.textSize, value: TextSize.percent(Float(textScale)), identifier: "preference-text-size") { router.settingsSheet = .textSize }
                    .searchAnchor(HubSearchTables.settingDisplay)
                SettingsDivider()
                SettingsActionRow(title: L.language, value: languageValue, identifier: "preference_language") { router.settingsSheet = .language }
                    .searchAnchor(HubSearchTables.settingLanguage)
                SettingsDivider()
                SettingsToggleRow(title: L.hapticFeedback, isOn: $haptics)
                    .accessibilityIdentifier("setting-haptics")
                    .searchAnchor(HubSearchTables.settingHaptics)
            }
    }

    private var developerValue: String? { simulating ? L.simulating : nil }

    private var aboutGroup: some View {
            SettingsGroup {
                SettingsLinkRow(title: L.aboutSection, route: .about)
                SettingsDivider()
                SettingsLinkRow(title: L.developerOptions, value: developerValue, valueColor: VoltPalette.lab, route: .developer)
                    .searchAnchor(HubSearchTables.settingDeveloper)
            }
    }

    private var footer: some View {
            Text(L.settingsFooter(AppVersionName.name))
                .font(VoltType.settingsFooter.font)
                .foregroundStyle(VoltPalette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
    }

    #if DEBUG
    private func openRenderSheet() {
        guard RenderSetup.current != nil, let name = UserDefaults.standard.string(forKey: "voltSettingsSheet") else { return }
        router.settingsSheet = SettingsSheet(rawValue: name)
    }
    #endif

    private var unitsValue: String {
        let hours24: Bool = DisplayTime.is24Hour(timeFormat, phone24Hour: DisplayTime.phone24Hour())
        return UnitPreferences.summary(units: units, temperature: temperature, hours24: hours24)
    }

    private var languageValue: String {
        AppLanguages.value(choice: language.trimmingCharacters(in: .whitespaces), systemName: LanguageSheet.systemName)
    }

    private var simulating: Bool { model.connection?.isSimulated == true && model.connection?.phase != .closed }

    /// Android's "UT5 MAX · connected": the active scooter and its state.
    private var scootersSubtitle: String? {
        guard let active = model.activeScooter, let row = model.rows().first(where: { $0.id == active.id }) else { return nil }
        return row.title + " · " + row.status.lowercased()
    }
}

/// Ui.divider between a card's rows: the raised colour, 1 pt, inside the card's side padding.
struct SettingsDivider: View {
    var body: some View {
        Rectangle().fill(VoltPalette.raised).frame(height: 1).padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .accessibilityHidden(true)
    }
}

/// Settings' sheets, presented from the app's root, outside the page stack a text-size or language change rebuilds:
/// a change of the iPhone's text size (which rebuilds the stack while Volt's size is above 100%) keeps the open sheet
/// and its pending choice.
struct SettingsSheetView: View {
    let which: SettingsSheet
    @AppStorage(TextSize.pref.name) private var textScale: Double = Double(TextSize.fallback)

    var body: some View {
        switch which {
        case .appearance: AppearanceSheet()
        case .textSize: TextSizeSheet(stored: Float(textScale))
        case .language: LanguageSheet()
        case .telemetryRefresh: TelemetryRefreshSheet() // My scooters' Telemetry refresh (ScootersView)
        }
    }
}

enum SettingsSheet: String, Identifiable {
    case appearance, textSize, language, telemetryRefresh
    var id: String { rawValue }
}

/// A Settings row that opens a sheet over the page (Android's row with its value, then ›).
struct SettingsActionRow: View {
    let title: String
    /// Android's sub-line under the row's name, if any.
    var subtitle: String? = nil
    var value: String? = nil
    var identifier: String = ""
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(VoltType.body.font)
                        .foregroundStyle(VoltPalette.text)
                    if let subtitle {
                        Text(subtitle)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                    }
                    // The largest text: the value goes under the name (SettingsRows.valueBeside), never cut.
                    if let value, typeSize.isAccessibilitySize {
                        Text(value)
                            .font(VoltType.rowValue.font)
                            .foregroundStyle(VoltPalette.muted)
                    }
                }
                Spacer(minLength: 8)
                if let value, !typeSize.isAccessibilitySize {
                    Text(value)
                        .font(VoltType.rowValue.font)
                        .foregroundStyle(VoltPalette.muted)
                        .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, VoltMetrics.rowPaddingVertical)
            .frame(minHeight: VoltMetrics.rowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

/// A sheet's frame: its title in the bar, the page colour, and Done (or Cancel and Apply) as bar buttons in the system's
/// own font, so the way out stays reachable at every text size.
private struct SettingsSheetFrame<Content: View, Actions: ToolbarContent>: View {
    let title: String
    @ViewBuilder let content: Content
    @ToolbarContentBuilder let actions: Actions

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: VoltMetrics.cardGap) { content }
                    .padding(.horizontal, VoltMetrics.pageSide)
                    .padding(.vertical, 12)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(VoltPalette.background, for: .navigationBar)
            .toolbar { actions }
        }
    }
}

// MARK: Appearance

/// Appearance's choice over Settings (MoreScreen.appearanceSheet): Dark, Follow system or Light; a pick applies at once.
struct AppearanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Appearance.pref.name) private var theme: String?

    var body: some View {
        SettingsSheetFrame(title: L.appearance) {
            ChoiceList(options: Array(zip(Appearance.names, Appearance.themes)),
                       // An unknown stored value shows Dark selected (themeIndex) and is not rewritten until a pick.
                       selected: Appearance.themes[Appearance.index(theme)],
                       identifier: "appearance-option") { picked in
                // A pick writes unless it is already the stored value, so Dark (shown for an unknown value) replaces it.
                if picked != theme { theme = picked }
            }
        } actions: {
            ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A card of choices, one per line, the chosen one marked (Android's selector, as a list so no choice is ever cut).
struct ChoiceList: View {
    let options: [(String, String)]
    let selected: String
    var identifier: String = ""
    let pick: (String) -> Void

    var body: some View {
        SettingsGroup {
            ForEach(Array(options.enumerated()), id: \.element.1) { index, option in
                if index > 0 { Rectangle().fill(VoltPalette.raised).frame(height: 1) }
                // The caller decides what a tap on the shown choice does (Appearance writes it over an unknown value).
                Button { pick(option.1) } label: { ChoiceLine(title: option.0, chosen: option.1 == selected) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option.1 == selected ? .isSelected : [])
                    .accessibilityIdentifier(identifier + "-" + option.1)
            }
        }
    }
}

/// One choice's line: its name, accented and checked when chosen.
private struct ChoiceLine: View {
    let title: String
    let chosen: Bool

    private var font: Font { chosen ? VoltType.body.weight(.semibold).font : VoltType.body.font }
    private var colour: Color { chosen ? VoltPalette.accentText : VoltPalette.text }

    var body: some View {
        HStack {
            Text(title)
                .font(font)
                .foregroundStyle(colour)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if chosen {
                Image(systemName: "checkmark").foregroundStyle(VoltPalette.accentText).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

// MARK: Text size

/// MoreScreen.textSize: the sample line at the chosen size, a slider from 80% to 140% in 5% steps, the percent, and
/// Cancel or Apply. Apply stores text_scale and the app is drawn again at the new size.
struct TextSizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var progress: Double

    init(stored: Float) { _progress = State(initialValue: Double(TextSize.progress(stored: stored))) }

    private var scale: Float { TextSize.scale(progress: Int(progress)) }

    /// The sample at the chosen size, capped exactly as the app will draw it (VoltTextScale.capped), so the preview never
    /// shows growth Apply can't give.
    private var sampleFont: Font {
        let spec = VoltType.textSample
        let applied = CGFloat(TextSize.applied(scale))
        let factor: CGFloat = VoltTextScale.capped(applied, for: spec.style)
        return Saira.font(spec.weight, spec.size * factor, relativeTo: spec.style)
    }

    var body: some View {
        SettingsSheetFrame(title: L.textSize) {
            VoltCard {
                VStack(alignment: .leading, spacing: 14) {
                    // The sample previews the size on its own: Volt's current size isn't applied on top of it.
                    Text(L.textSizeSample)
                        .font(sampleFont)
                        .foregroundStyle(VoltPalette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("text-size-sample")
                    Slider(value: $progress, in: 0...Double(TextSize.maxProgress), step: 1)
                        .tint(VoltPalette.accent)
                        .accessibilityLabel(L.textSize)
                        .accessibilityValue(TextSize.percent(scale))
                        .accessibilityIdentifier("text-size-slider")
                    Text(TextSize.percent(scale))
                        .font(.body)
                        .foregroundStyle(VoltPalette.text)
                        .accessibilityHidden(true)
                        .accessibilityIdentifier("text-size-percent")
                }
            }
        } actions: {
            ToolbarItem(placement: .cancellationAction) { Button(L.cancel) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(L.apply) {
                    let chosen = scale
                    dismiss()
                    AppSettingsState.prefs.set(TextSize.pref, chosen)
                }
                .accessibilityIdentifier("text-size-apply")
            }
        }
        // The sheet's own controls stay usable at every combination of the two sizes: system text in the bar, the
        // content scrolls, and the sample is the only Volt-sized text in it.
        .presentationDetents([.large])
    }
}

// MARK: Language

/// LanguageSheet.show: System default first, then the languages the iPhone has finished (English only today), then the
/// In progress section with the rest, greyed, not buttons, read as "Deutsch, in progress". A pick closes the sheet and
/// the app is drawn again in the new language.
struct LanguageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrefsRegistry.App.appLanguage.name) private var language = ""

    /// The phone's first language in its own words, ignoring Volt's choice (for "System default (English)").
    static var systemName: String {
        AppLanguages.systemName(Locale(identifier: Locale.preferredLanguages.first ?? "en"))
    }

    var body: some View {
        let statuses = AppLanguages.iosStatuses()
        let current = language.trimmingCharacters(in: .whitespaces)
        var options: [(String, String)] = [(L.languageSystem(Self.systemName), "")]
        for i in AppLanguages.choices(statuses) { options.append((AppLanguages.endonyms[i], AppLanguages.tags[i])) }
        return SettingsSheetFrame(title: L.language) {
            ChoiceList(options: options, selected: current, identifier: "language_option") { tag in
                dismiss()
                // LanguageSheet: the current choice only closes the sheet.
                if tag != current { AppSettingsState.prefs.set(PrefsRegistry.App.appLanguage, tag) }
            }
            let drafts = AppLanguages.inProgress(statuses)
            if !drafts.isEmpty {
                SettingsLabel(text: L.languageInProgress)
                SettingsGroup {
                    ForEach(Array(drafts.enumerated()), id: \.element) { k, i in
                        if k > 0 { Rectangle().fill(VoltPalette.raised).frame(height: 1) }
                        Text(AppLanguages.endonyms[i])
                            .font(VoltType.body.font)
                            .foregroundStyle(VoltPalette.muted)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
                            // Not a button, for a tap or VoiceOver: read as text, "Deutsch, in progress".
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L.languageInProgress(AppLanguages.endonyms[i]))
                            .accessibilityAddTraits(.isStaticText)
                            .accessibilityIdentifier("language_in_progress_option-" + AppLanguages.tags[i])
                    }
                }
                .accessibilityIdentifier("language_in_progress")
            }
            // Android's note under the list points at its Report a translation error and Request a language buttons
            // (English email drafts); the iPhone has neither yet, so neither the note nor the buttons show.
        } actions: {
            ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } }
        }
        .presentationDetents([.large])
    }
}
