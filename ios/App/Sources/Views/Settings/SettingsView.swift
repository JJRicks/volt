// Settings (HubPages.SETTINGS) as Android lays it out (MoreScreen's index): one card of app-wide choices (Home style,
// Appearance, Units, Text size, Language, Haptic feedback), "Scooters & data" (My scooters with its line, Back up &
// restore), "About" (About & permissions, Developer options), then the version footer and Report an issue. Every row is an index row
// (MoreScreen.indexRow: 48 dp at least, 8 dp above and below, no icon tile), with its value beside its name. The
// Language row shows only once a language other than English is finished (LanguageSheet.offered); English is the
// iPhone's only one today, so there is no row. Updates is left out (the App Store and TestFlight update the app). With
// Bluetooth refused, the Allow Bluetooth card leads the page and the rows that need it (My scooters, the checklist's
// import) are drawn as off, a tap asking for Bluetooth (MoreScreen.lead, needsService).

import MessageUI
import SwiftUI
import VoltKit

extension VoltType {
    /// The version footer under Settings (MoreScreen: 11.5 sp, muted, centred).
    static let settingsFooter = VoltTypeSpec(.regular, 11.5, .caption)
    /// The text-size sheet's sample (MoreScreen.textSize: 18 sp bold, previewed at the chosen scale).
    static let textSample = VoltTypeSpec(.bold, 18, .body)
    /// The About card's version line (MoreScreen.privacy: 17 sp bold).
    static let aboutVersion = VoltTypeSpec(.bold, 17, .title3)
    /// Connection activity's heading (MoreScreen.commandEvidence: 16 sp bold).
    static let activityHeading = VoltTypeSpec(.bold, 16, .title3)
}

/// Volt's version as Android's AppVersion.name gives it, its versionName: "0.1.0" for a release build, else a development
/// build of that version with its commit, "0.1.0-dev+abc1234" ("-dirty" with uncommitted changes, "0.1.0-dev" from a
/// source archive). Set at build time (Config/version-name.sh writes voltVersionName); "unknown" when there is none.
enum AppVersionName {
    static var name: String { name(Bundle.main.infoDictionary ?? [:]) }

    /// The bundle's numeric version (CFBundleShortVersionString), as release notes' headings name it; "unknown" without.
    static var number: String {
        let text = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return text.isEmpty ? "unknown" : text
    }

    /// The build's voltVersionName, else the bundle's own version (CFBundleShortVersionString), else "unknown".
    static func name(_ info: [String: Any]) -> String {
        for key in ["voltVersionName", "CFBundleShortVersionString"] {
            if let text = info[key] as? String, !text.isEmpty, !text.contains("$(") { return text }
        }
        return "unknown"
    }

    /// The form build.sh's navee_version_name gives Android's versionName (Config/version-name.sh gives the iPhone's).
    static func wellFormed(_ name: String) -> Bool {
        name.range(of: #"^[0-9]{1,4}(\.[0-9]{1,4}){1,3}(-dev(\+[0-9a-f]{7,12}(-dirty)?)?)?$"#, options: .regularExpression) != nil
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
            // Bluetooth refused: the card that asks for it leads Settings (MoreScreen.lead); until a scooter is set up,
            // the setup checklist (MoreScreen.onboarding) comes before the app's choices.
            BluetoothAllowCard(hub: model.bluetooth)
            SetupChecklistCard(hub: model.bluetooth)
            appGroup
            SettingsLabel(text: L.settingsSectionScooters)
            SettingsGroup {
                ScootersIndexRow(hub: model.bluetooth, subtitle: scootersSubtitle, name: scootersName)
                SettingsDivider()
                SettingsActionRow(title: L.backupAndRestore, style: .index, identifier: "data-backup") { AppSession.current?.askBackup() }
                    .searchAnchor(HubSearchTables.settingBackup)
            }
            SettingsLabel(text: L.settingsSectionAbout)
            aboutGroup
            footer
            // MoreScreen's index ends with Report an issue under the version footer (reportLink, 8 dp below it).
            IssueReportLink()
                .padding(.bottom, 8)
        }
        .navigationTitle("")
        #if DEBUG
        .onAppear { openRenderSheet() }
        #endif
    }

    /// The card of app-wide choices (MoreScreen.preferences), in Android's order.
    private var appGroup: some View {
            SettingsGroup {
                // Android's Home style page (HubPages.SETTINGS_HOME): Clean's quick actions, overview readings and moments.
                SettingsLinkRow(title: TextCatalog.string("home_style_title"), value: TextCatalog.string(model.widgetsHome ? "home_style_widgets" : "home_style_clean"),
                                style: .index, route: Route(HubPages.settingsHome))
                    .searchAnchor(HubSearchTables.settingHomeStyle)
                SettingsDivider()
                SettingsActionRow(title: L.appearance, value: Appearance.value(theme), style: .index,
                                  identifier: "preference-appearance") { router.settingsSheet = .appearance }
                SettingsDivider()
                SettingsLinkRow(title: L.unitsRow, value: unitsValue, style: .index, route: .units)
                    .searchAnchor(HubSearchTables.settingUnits)
                SettingsDivider()
                SettingsActionRow(title: L.textSize, value: TextSize.percent(Float(textScale)), style: .index,
                                  identifier: "preference-text-size") { router.settingsSheet = .textSize }
                    .searchAnchor(HubSearchTables.settingDisplay)
                SettingsDivider()
                // placeLanguageRow: right above Haptic feedback, and only once offered.
                if AppLanguages.offered() {
                    SettingsActionRow(title: L.language, value: languageValue, style: .index,
                                      identifier: "preference_language") { router.settingsSheet = .language }
                        .searchAnchor(HubSearchTables.settingLanguage)
                    SettingsDivider()
                }
                SettingsToggleRow(title: L.hapticFeedback, style: .index, isOn: $haptics)
                    .accessibilityIdentifier("setting-haptics")
                    .searchAnchor(HubSearchTables.settingHaptics)
            }
    }

    private var developerValue: String? { simulating ? L.simulating : nil }

    private var aboutGroup: some View {
            SettingsGroup {
                SettingsLinkRow(title: L.aboutSection, style: .index, route: .about)
                SettingsDivider()
                SettingsLinkRow(title: L.developerOptions, value: developerValue, valueColor: VoltPalette.lab, style: .index, route: .developer)
                    .searchAnchor(HubSearchTables.settingDeveloper)
            }
    }

    /// My scooters' index row. Without Bluetooth (MoreScreen.needsService, refreshWithoutService) it's drawn as off,
    /// its line says what it waits for (the checklist's Allow Bluetooth), and a tap asks for Bluetooth (serviceReady)
    /// instead of opening the page.
    private struct ScootersIndexRow: View {
        @EnvironmentObject private var model: AppModel
        @ObservedObject var hub: BluetoothHub
        let subtitle: String
        /// The scooter's name in the line: the only part a too-long name's one-line cut shortens (#902 r2 F03).
        var name: String? = nil

        var body: some View {
            // While simulating, My scooters opens as it does offline: profiles and preferences need no radio (#886 r1).
            if SetupChecklist.bluetoothRefused(hub.availability, simulating: model.connection?.isSimulated == true) {
                SettingsActionRow(title: L.scooters, subtitle: L.allowBluetooth, style: .index, identifier: "my-scooters-menu",
                                  dimmed: true) { SetupChecklist.allowBluetooth(model) }
            } else {
                SettingsLinkRow(title: L.scooters, subtitle: subtitle, subtitleCuts: name, style: .index, route: .scooters)
            }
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

    /// My scooters' line (MoreScreen.refreshProfiles): "UT5 MAX · connected" (· connecting, · not connected), the
    /// simulated model's name while simulating, or "Add a scooter to begin" with none saved.
    private var scootersSubtitle: String {
        guard let name = scootersName else { return ScootersIndexLine.text(none: true, name: "", link: .disconnected) }
        return ScootersIndexLine.text(none: false, name: name, link: SettingsView.link(scootersConnection?.phase))
    }

    /// Android's one connection: the active scooter's, or the simulation that stands in for it.
    private var scootersConnection: ScooterConnection? {
        guard let active = model.activeScooter else { return nil }
        return model.connection.flatMap { $0.isSimulated || $0.scooterID == active.id ? $0 : nil }
    }

    /// The name My scooters' line shows: the simulated model's while simulating, else the active scooter's.
    private var scootersName: String? {
        guard let active = model.activeScooter else { return nil }
        return scootersConnection?.isSimulated == true ? SimulatorModels.find("", nil).name : model.displayName(active)
    }

    /// BleController's state as My scooters' line names it: ready is connected; DISCONNECTED (no connection, idle,
    /// closed or stopped, and Bluetooth off, not allowed or missing, where Android's link never leaves DISCONNECTED) is
    /// not connected; anything between is connecting.
    static func link(_ phase: ScooterConnection.Phase?) -> ScootersIndexLine.Link {
        guard let phase else { return .disconnected }
        if phase == .ready { return .connected }
        if case .waitingForBluetooth(let why) = phase, why == .off || why == .unauthorized || why == .unsupported { return .disconnected }
        return AppModel.disconnected(phase) ? .disconnected : .connecting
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
    /// The value's colour: muted, or Android's permission states (green and semibold when allowed).
    var valueColor: Color = VoltPalette.muted
    var valueBold = false
    var style: SettingsRowStyle = .setting
    /// The row's icon tile (MoreScreen.row's iconKey), if it has one.
    var icon: String? = nil
    var identifier: String = ""
    /// MoreScreen.Row.enabled: off, the name is muted, the chevron faint and a tap does nothing.
    var enabled = true
    /// MoreScreen's serviceRows without Bluetooth: drawn as off, but a tap still runs (it asks for Bluetooth).
    var dimmed = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var valueFont: Font { valueBold ? VoltType.rowValue.weight(.semibold).font : VoltType.rowValue.font }

    var body: some View {
        Button(action: action) {
            HStack(spacing: VoltMetrics.rowIconGap) {
                if let icon { MoreRowIcon(key: icon, enabled: enabled && !dimmed) }
                VStack(alignment: .leading, spacing: 2) {
                    // Never a word broken mid-way (About's "Notifications" at the largest sizes).
                    WholeWordText(text: title)
                        .font(VoltType.body.font)
                        .foregroundStyle(enabled && !dimmed ? VoltPalette.text : VoltPalette.muted)
                    if let subtitle {
                        WholeWordText(text: subtitle)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                    }
                    // The largest text: the value goes under the name (SettingsRows.valueBeside), never cut.
                    if let value, typeSize.isAccessibilitySize {
                        Text(value)
                            .font(valueFont)
                            .foregroundStyle(valueColor)
                    }
                }
                Spacer(minLength: 8)
                if let value, !typeSize.isAccessibilitySize {
                    Text(value)
                        .font(valueFont)
                        .foregroundStyle(valueColor)
                        .multilineTextAlignment(.trailing)
                }
                Image(systemName: "chevron.right")
                    .voltSymbol(13, weight: .semibold)
                    .foregroundStyle(VoltPalette.muted)
                    .opacity(enabled && !dimmed ? 1 : 0.4)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal)
            .padding(.vertical, style.paddingVertical)
            .frame(minHeight: style.minHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.voltRow)
        .disabled(!enabled)
        .accessibilityIdentifier(identifier)
    }
}

/// A sheet's frame: its title in the bar, the page colour, and Done (or Cancel and Apply) as bar buttons in the system's
/// own font, so the way out stays reachable at every text size.
struct SettingsSheetFrame<Content: View, Actions: ToolbarContent>: View {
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

/// Appearance's choice over Settings (MoreScreen.appearanceSheet): its title, the three-way selector (Dark, Follow
/// system, Light) without its caption, and Done; a pick applies at once. Android's dialog is a short sheet here, as
/// Telemetry refresh's is. At the largest text sizes the selector becomes a list, so no choice is cut.
struct AppearanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Appearance.pref.name) private var theme: String?

    var body: some View {
        // An unknown stored value shows Dark selected (themeIndex) and is not rewritten until a pick.
        let selection = Binding<String>(get: { Appearance.themes[Appearance.index(theme)] },
                                        // A pick writes unless it is already the stored value, so Dark (shown for an
                                        // unknown value) replaces it.
                                        set: { picked in if picked != theme { theme = picked } })
        SettingsSheetFrame(title: L.appearance) {
            if typeSize.isAccessibilitySize {
                UnitsField(title: L.appearance, options: Array(zip(Appearance.names, Appearance.themes)).map { (label: $0.0, value: $0.1) },
                           selection: selection, showsTitle: false)
                    .accessibilityIdentifier("appearance-selector")
            } else {
                // Android's SegmentedSelector: every tap writes, the shown choice included, so an unknown restored value
                // (shown as Dark, applied as Light, as on Android) is replaced by tapping Dark (#754 review).
                VoltSegmentedChoices(title: L.appearance, labels: Appearance.names, selected: Appearance.index(theme)) { i in
                    if i != Appearance.index(theme) { VoltHaptics.tick() }
                    theme = Appearance.themes[i]
                }
                .accessibilityIdentifier("appearance-selector")
            }
        } actions: {
            ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A card of choices, one per line (LanguageSheet's options): 52 dp at least, the chosen one bold in the accent, no
/// mark, and a beta language's orange Beta chip beside its name.
struct ChoiceList: View {
    let options: [(String, String)]
    let selected: String
    /// The choices that get the Beta chip.
    var betas: Set<String> = []
    var identifier: String = ""
    let pick: (String) -> Void

    var body: some View {
        SettingsGroup {
            ForEach(Array(options.enumerated()), id: \.element.1) { index, option in
                if index > 0 { SettingsDivider() }
                // The caller decides what a tap on the shown choice does.
                Button { pick(option.1) } label: {
                    ChoiceLine(title: option.0, chosen: option.1 == selected, beta: betas.contains(option.1))
                }
                    .buttonStyle(.voltRow)
                    .accessibilityAddTraits(option.1 == selected ? .isSelected : [])
                    .accessibilityIdentifier(identifier + "-" + option.1)
            }
        }
    }
}

/// One choice's line (LanguageSheet.show): 15 sp, bold and accented when chosen; 4 dp more in than the card's sides,
/// 8 dp above and below.
private struct ChoiceLine: View {
    let title: String
    let chosen: Bool
    var beta = false

    private var font: Font { chosen ? VoltType.body.weight(.bold).font : VoltType.body.font }
    private var colour: Color { chosen ? VoltPalette.accentText : VoltPalette.text }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(font)
                .foregroundStyle(colour)
                .fixedSize(horizontal: false, vertical: true)
            if beta { BetaChip() }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal + 4)
        .padding(.vertical, 8)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

extension VoltType {
    /// LanguageSheet's Beta chip: 11.5 sp regular.
    static let betaChip = VoltTypeSpec(.regular, 11.5, .caption)
}

/// LanguageSheet's Beta chip: orange words in a pill outlined (1 dp) in the orange at 120/255, 8 dp by 2 dp inside.
private struct BetaChip: View {
    var body: some View {
        Text(L.languageBeta)
            .font(VoltType.betaChip.font)
            .foregroundStyle(RidingColors.orange)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(RidingColors.orange.opacity(120.0 / 255), lineWidth: 1))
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
                    // MoreScreen.value: 15 sp bold in the accent.
                    Text(TextSize.percent(scale))
                        .font(VoltType.body.weight(.bold).font)
                        .foregroundStyle(VoltPalette.accentText)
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
/// In progress section with the rest, greyed, not buttons, read as "Deutsch, in progress"; then Android's note and its
/// two buttons, Report a translation error and Request a language (English email drafts to Volt's report address, with
/// nothing attached). A pick closes the sheet and the app is drawn again in the new language. The iPhone keeps its own
/// language gate (AppLanguages.iosStatuses): only finished languages are offered.
struct LanguageSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PrefsRegistry.App.appLanguage.name) private var language = ""
    @State private var mail: ReportDraft?
    @State private var share: ReportDraft?

    /// LanguageSheet.email: the translation error's draft (the language Volt shows, beta or not, System default or not), or
    /// the language request's (the phone's first language).
    static func draft(translation: Bool, choice: String, preferred: [String] = Locale.preferredLanguages,
                      appVersion: String = AppVersionName.name, iosVersion: String = UIDevice.current.systemVersion,
                      statuses: [String] = AppLanguages.iosStatuses()) -> ReportDraft {
        if translation {
            let shown = AppLanguages.shown(choice: choice, preferred: preferred)
            let i = AppLanguages.indexOf(shown)
            let beta = i >= 0 && i < statuses.count && statuses[i] == "beta"
            return ReportDraft(subject: IssueReport.translationSubject(shown),
                               body: IssueReport.translationBody(appVersion: appVersion, iosVersion: iosVersion, language: shown,
                                                                 beta: beta, systemDefault: choice.isEmpty),
                               file: nil)
        }
        return ReportDraft(subject: IssueReport.languageRequestSubject(),
                           body: IssueReport.languageRequestBody(appVersion: appVersion, phoneLanguage: preferred.first), file: nil)
    }

    /// The email opens (Mail, or the share sheet where Mail isn't set up); the sheet closes once it's done with, as
    /// Android's closes when the email app opens.
    private func email(translation: Bool) {
        let d = LanguageSheet.draft(translation: translation, choice: language.trimmingCharacters(in: .whitespaces))
        switch ReportDraft.delivery(canSendMail: MFMailComposeViewController.canSendMail()) {
        case .mail: mail = d
        case .share: share = d
        }
    }

    /// The phone's first language in its own words, ignoring Volt's choice (for "System default (English)").
    static var systemName: String {
        AppLanguages.systemName(Locale(identifier: Locale.preferredLanguages.first ?? "en"))
    }

    var body: some View {
        let statuses = AppLanguages.iosStatuses()
        let current = language.trimmingCharacters(in: .whitespaces)
        var options: [(String, String)] = [(L.languageSystem(Self.systemName), "")]
        var betas: Set<String> = []
        for i in AppLanguages.choices(statuses) {
            options.append((AppLanguages.endonyms[i], AppLanguages.tags[i]))
            if statuses[i] == "beta" { betas.insert(AppLanguages.tags[i]) }
        }
        return SettingsSheetFrame(title: L.language) {
            ChoiceList(options: options, selected: current, betas: betas, identifier: "language_option") { tag in
                dismiss()
                // LanguageSheet: the current choice only closes the sheet.
                if tag != current { AppSettingsState.prefs.set(PrefsRegistry.App.appLanguage, tag) }
            }
            let drafts = AppLanguages.inProgress(statuses)
            if !drafts.isEmpty {
                SettingsLabel(text: L.languageInProgress)
                SettingsGroup {
                    ForEach(Array(drafts.enumerated()), id: \.element) { k, i in
                        if k > 0 { SettingsDivider() }
                        // LanguageSheet.inProgress: as a choice's row (52 dp, 4 dp more in, 8 dp above and below), muted.
                        Text(AppLanguages.endonyms[i])
                            .font(VoltType.body.font)
                            .foregroundStyle(VoltPalette.muted)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, VoltMetrics.groupCardPaddingHorizontal + 4)
                            // Not a button, for a tap or VoiceOver: read as text, "Deutsch, in progress".
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(L.languageInProgress(AppLanguages.endonyms[i]))
                            .accessibilityAddTraits(.isStaticText)
                            .accessibilityIdentifier("language_in_progress_option-" + AppLanguages.tags[i])
                    }
                }
                .accessibilityIdentifier("language_in_progress")
            }
            // The note under the list (Ui.caption, 4 dp in, 12 above), then the two buttons (16 above the first, 6
            // between). Android's line about its own per-app language setting (API 33) has no iPhone counterpart.
            Text(TextCatalog.string("more_language_note"))
                .font(VoltType.caption.font).foregroundStyle(VoltPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4).padding(.top, 12 - VoltMetrics.cardGap)
                .accessibilityIdentifier("language_note")
            VStack(spacing: 6) {
                Button(TextCatalog.string("more_language_report_error")) { email(translation: true) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("language_report_error")
                Button(TextCatalog.string("more_language_request")) { email(translation: false) }
                    .buttonStyle(VoltSecondaryButtonStyle())
                    .accessibilityIdentifier("language_request")
            }
            .padding(.top, 16 - VoltMetrics.cardGap)
        } actions: {
            ToolbarItem(placement: .confirmationAction) { Button(L.done) { dismiss() } }
        }
        .presentationDetents([.large])
        .sheet(item: $mail) { d in
            MailDraft(draft: d, attachment: nil) { _ in mail = nil; dismiss() }
                .ignoresSafeArea()
        }
        .sheet(item: $share) { d in
            ReportShareSheet(draft: d, attachment: nil) { _ in share = nil; dismiss() }
        }
    }
}
