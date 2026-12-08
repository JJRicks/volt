// Settings › About & permissions (MoreScreen.privacy): the version card with its tagline; Permissions (Bluetooth,
// Location, Notifications, each with its state); Your data's note; then Licenses & attribution and Connect selected
// scooter. Every row is MoreScreen.row: 58 dp, its 34 dp icon tile. Android's permission rows open Android's own pages;
// the iPhone's open Volt's page in the iPhone's Settings (Notifications its notification page). The iPhone names its
// Bluetooth permission "Bluetooth" where Android says "Nearby devices", as each system's Settings does.
// Your data's Online map opens Map settings (Apple's map on the iPhone). Below it, iPhone only, Privacy policy opens
// PrivacyPolicy.url in the browser (App Store guideline 5.1.1(i)); Android has no such row. Connection activity opens MoreScreen.commandEvidence's
// dialog: the controls' latest results and the connection's last 35 event lines. Android greys it (needsService) until its
// Bluetooth service is bound; the iPhone has no such service to wait for, so it is always ready, as Connect beside it.

import CoreBluetooth
import CoreLocation
import SwiftUI
import UIKit
import UserNotifications
import VoltKit

struct AboutView: View {
    @State private var licenses = false
    @State private var activity = false
    /// A Connect tap while Bluetooth hadn't answered yet: its words come with the first answer (#754 review).
    @State private var awaitingBluetooth = false
    @StateObject private var permissions = AboutPermissions()
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var router: Router
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VoltPage(title: L.aboutSection) {
            VoltCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L.aboutVersion(AppVersionName.name))
                        .font(VoltType.aboutVersion.font)
                        .foregroundStyle(VoltPalette.text)
                        .frame(minHeight: 48, alignment: .leading)
                        .accessibilityIdentifier("about-version")
                    Text(L.aboutTagline)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                }
            }
            SettingsLabel(text: L.aboutPermissions)
            SettingsGroup {
                // Each row asks iOS while iOS has never asked (Android's rows ask too); after that, iOS's Settings.
                permissionRow(L.aboutBluetooth, sub: L.aboutBluetoothSub, icon: "bluetooth", state: permissions.bluetooth,
                              identifier: "about-bluetooth") {
                    // Making the central is what asks (BluetoothHub.start); the hub's state change refreshes the row.
                    if AboutPermissions.asks(CBManager.authorization) { model.bluetooth.start() } else { open(UIApplication.openSettingsURLString) }
                }
                SettingsDivider()
                permissionRow(L.aboutLocation, sub: L.aboutLocationSub, icon: "route", state: permissions.location,
                              identifier: "about-location") {
                    if !model.phone.askLocationFromAbout({ permissions.refresh() }) { open(UIApplication.openSettingsURLString) }
                }
                SettingsDivider()
                // Notices.allowTapped: iOS's one prompt if it never asked, else iOS's notification settings for Volt.
                permissionRow(L.aboutNotifications, sub: L.aboutNotificationsSubIos, icon: "sound", state: permissions.notifications,
                              identifier: "about-notifications") { model.notices.allowTapped() }
            }
            SettingsLabel(text: L.aboutYourData)
            VoltCard {
                // MoreScreen.note: a caption with 7 dp above and below.
                Text(L.aboutDataNote)
                    .font(VoltType.caption.font)
                    .foregroundStyle(VoltPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            SettingsGroup {
                MapSettingsRow(title: L.aboutOnlineMap, defaults: model.settings, style: .more, icon: "map", identifier: "about-online-map")
                SettingsDivider()
                // iPhone only (App Store guideline 5.1.1(i)): the privacy policy, in the browser.
                SettingsActionRow(title: L.aboutPrivacyPolicy, style: .more, icon: "shield", identifier: "about-privacy-policy") {
                    open(PrivacyPolicy.url)
                }
            }
            SettingsGroup {
                SettingsActionRow(title: TextCatalog.string("more_about_activity"), style: .more, icon: "stats",
                                  identifier: "about-activity") { activity = true }
                SettingsDivider()
                SettingsActionRow(title: L.aboutLicenses, style: .more, icon: "copy", identifier: "about-licenses") { licenses = true }
                SettingsDivider()
                // Connect selected scooter needs Bluetooth (MoreScreen.needsService): without it, drawn as off and a tap
                // asks for it (serviceReady).
                // While simulating, Connect leaves the simulation as it is (connectAnswer): no refusal (#875 r1).
                let refused = SetupChecklist.bluetoothRefused(model.bluetooth.availability, simulating: model.connection?.isSimulated == true)
                SettingsActionRow(title: L.aboutConnect, style: .more, icon: "bluetooth", identifier: "about-connect", dimmed: refused) {
                    if refused { SetupChecklist.allowBluetooth(model) } else { connect() }
                }
                .accessibilityHint(refused ? L.allowBluetooth : "")
            }
        }
        .navigationTitle("")
        .sheet(isPresented: $licenses) { LicensesSheet() }
        .sheet(isPresented: $activity) {
            ConnectionActivitySheet(results: model.activity.results, events: model.activity.events.lines)
        }
        .onAppear { permissions.refresh() }
        .onReceive(model.bluetooth.$availability) { availability in
            permissions.refresh()
            guard awaitingBluetooth, availability != .unknown else { return }
            awaitingBluetooth = false
            if let words = AboutPermissions.bluetoothWords(availability) { model.rides.notify(words) }
        }
        .onReceive(model.notices.$permission) { _ in permissions.refresh() }
        // Back from the iPhone's Settings: the states as they are now.
        .onChange(of: scenePhase) { _, phase in if phase == .active { permissions.refresh() } }
    }

    private func permissionRow(_ title: String, sub: String, icon: String, state: AboutPermissions.State, identifier: String,
                               tap: @escaping () -> Void) -> some View {
        // MoreScreen.permissionValue: Allowed in green and semibold; any other state muted and regular.
        SettingsActionRow(title: title, subtitle: sub, value: state.words, valueColor: state.good ? VoltPalette.ok : VoltPalette.muted,
                          valueBold: state.good, style: .more, icon: icon, identifier: identifier, action: tap)
    }

    private func open(_ link: String) {
        guard let url = URL(string: link) else { return }
        SubPageAway.shared.opened(url)
    }

    /// MainActivity.connect: the active scooter connects (the simulation restarts); with none saved My scooters opens,
    /// and a scooter with no owner key yet opens Settings. With Bluetooth off, not allowed or missing, it says so, as
    /// Android's connect does (it asks to turn Bluetooth on, or says there is none).
    private func connect() {
        switch AboutView.connectAnswer(model.connectLast(), model.bluetooth.availability) {
        case .open(let path): router.path = path
        case .say(let words): model.rides.notify(words)
        case .waitForBluetooth: awaitingBluetooth = true
        case .nothing: break
        }
    }

    /// What Connect selected scooter does after connectLast: My scooters with no scooter, Settings for one without its
    /// key (Android's checklist lives there), nothing more while simulating (the simulation stays), else why Bluetooth
    /// can't be used, or, while Bluetooth hasn't answered yet, those words once it does.
    enum ConnectAnswer: Equatable { case open([Route]), say(String), waitForBluetooth, nothing }
    static func connectAnswer(_ result: AppModel.ConnectLast, _ availability: BluetoothAvailability) -> ConnectAnswer {
        switch result {
        case .noScooter: return .open([.settings, .scooters])
        case .notConfigured: return .open([.settings])
        case .simulation: return .nothing
        case .alreadyConnecting, .connecting:
            if availability == .unknown { return .waitForBluetooth }
            return AboutPermissions.bluetoothWords(availability).map { .say($0) } ?? .nothing
        }
    }
}

/// Volt's privacy policy, which About's Privacy policy row opens. For now PRIVACY.md on GitHub, as the account-number
/// guide (AccountNumberKey.guideURL); change this one line when the policy gets its own home.
enum PrivacyPolicy {
    static let url = "https://github.com/jjricks/volt/blob/main/PRIVACY.md"
}

/// About's permission states (MoreScreen.refreshPermissions), read again each time the page shows or Volt comes back.
@MainActor
final class AboutPermissions: ObservableObject {
    /// One permission's state: its words and whether it's the good one (Allowed).
    struct State: Equatable {
        let words: String
        let good: Bool
    }

    @Published private(set) var bluetooth = AboutPermissions.bluetooth(CBManager.authorization)
    @Published private(set) var location = AboutPermissions.location(.notDetermined, precise: false)
    @Published private(set) var notifications = AboutPermissions.notifications(.notDetermined)
    private lazy var manager = CLLocationManager()

    func refresh() {
        bluetooth = Self.bluetooth(CBManager.authorization)
        location = Self.location(manager.authorizationStatus, precise: manager.accuracyAuthorization == .fullAccuracy)
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            Task { @MainActor [weak self] in self?.notifications = Self.notifications(status) }
        }
    }

    /// Whether a permission row's tap asks iOS (iOS has never asked) rather than opening iOS's Settings.
    nonisolated static func asks(_ auth: CBManagerAuthorization) -> Bool { auth == .notDetermined }
    nonisolated static func asks(_ status: CLAuthorizationStatus) -> Bool { status == .notDetermined }

    /// Connect selected scooter's words when Bluetooth can't be used: off, not allowed, or missing; nil otherwise.
    nonisolated static func bluetoothWords(_ availability: BluetoothAvailability) -> String? {
        switch availability {
        case .off: return L.bluetoothOff
        case .unauthorized: return L.bluetoothDenied
        case .unsupported: return L.bluetoothUnsupported
        case .unknown, .ready: return nil
        }
    }

    /// Nearby devices: Allowed or Not allowed.
    nonisolated static func bluetooth(_ auth: CBManagerAuthorization) -> State {
        auth == .allowedAlways ? State(words: L.permissionAllowed, good: true) : State(words: L.permissionNotAllowed, good: false)
    }

    /// Location: Allowed (precise), Approximate (Android's coarse only: the iPhone's reduced accuracy), else Not allowed.
    nonisolated static func location(_ status: CLAuthorizationStatus, precise: Bool) -> State {
        let granted = status == .authorizedWhenInUse || status == .authorizedAlways
        if !granted { return State(words: L.permissionNotAllowed, good: false) }
        // refreshPermissions: fine or coarse both count as granted (green); coarse alone says Approximate.
        return State(words: precise ? L.permissionAllowed : L.permissionApproximate, good: true)
    }

    /// Notifications: Allowed, else Off (Android's areNotificationsEnabled).
    nonisolated static func notifications(_ status: UNAuthorizationStatus) -> State {
        switch status {
        case .authorized, .provisional, .ephemeral: return State(words: L.permissionAllowed, good: true)
        default: return State(words: L.off, good: false)
        }
    }
}

/// Licenses & attribution (MoreScreen.licenses): the notes that apply to the iPhone app, View full notices, and Close.
struct LicensesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notices = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach([L.licenseSaira, L.licenseProtocol, L.licensePhotos], id: \.self) { note in
                        Text(note)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    // Its row in a card with no background or padding of its own (MoreScreen.licenses' notices).
                    SettingsActionRow(title: L.noticesView, style: .more, icon: "copy", identifier: "about-notices") { notices = true }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.vertical, 12)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(L.aboutLicenses)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.close) { dismiss() } } }
            .navigationDestination(isPresented: $notices) { FullNoticesView() }
        }
    }
}

/// MoreScreen.commandEvidence: "Command evidence" and its "PIN and auth bytes hidden" line, each control's latest result
/// (or "No changes yet"), then "Connection activity" over the last 35 event lines (or "No connection activity yet."),
/// selectable, and Close. The lines are the event log's own English, as Android's are.
struct ConnectionActivitySheet: View {
    let results: [(key: String, token: String)]
    let events: [String]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(TextCatalog.string("more_lab_evidence_hidden"))
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    let lines = CommandEvidence.lines(results)
                    ForEach(Array((lines.isEmpty ? [TextCatalog.string("more_lab_no_changes")] : lines).enumerated()), id: \.offset) { _, line in
                        // MoreScreen.note: a caption with 7 dp above and below.
                        Text(line)
                            .font(VoltType.caption.font)
                            .foregroundStyle(VoltPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.vertical, 7)
                            .accessibilityIdentifier("activity-result")
                    }
                    Text(TextCatalog.string("more_lab_activity"))
                        .font(VoltType.activityHeading.font)
                        .foregroundStyle(VoltPalette.text)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                        .accessibilityAddTraits(.isHeader)
                    let shown = CommandEvidence.activity(events)
                    Text(shown.isEmpty ? TextCatalog.string("more_lab_no_activity") : shown.joined(separator: "\n") + "\n")
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("activity-lines")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, VoltMetrics.pageSide)
                .padding(.vertical, 12)
            }
            .background(VoltPalette.background.ignoresSafeArea())
            .navigationTitle(TextCatalog.string("more_lab_evidence"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.close) { dismiss() } } }
        }
    }
}

/// MoreScreen.fullNotices: each bundled licence text (licenses/*.txt), by file name, its name in bold over the text as
/// it ships, selectable. The iPhone bundles the ones that apply to it (Saira's).
struct FullNoticesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let files = FullNoticesView.files()
                if files.isEmpty {
                    Text(L.noticesUnreadable)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .padding(.vertical, 7)
                }
                ForEach(files) { file in
                    Text(file.name)
                        .font(VoltType.body.weight(.bold).font)
                        .foregroundStyle(VoltPalette.text)
                        .padding(.top, 12)
                        .padding(.bottom, 4)
                    Text(file.text)
                        .font(VoltType.caption.font)
                        .foregroundStyle(VoltPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, VoltMetrics.pageSide)
            .padding(.vertical, 12)
        }
        .background(VoltPalette.background.ignoresSafeArea())
        .navigationTitle(L.noticesFull)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One bundled notice: its shown name and its text.
    struct Notice: Identifiable {
        let name: String
        let text: String
        var id: String { name }
    }

    /// The bundled .txt notices sorted by file name: the name without ".txt", dashes as spaces, and the trimmed text.
    static func files(in bundle: Bundle = .main) -> [Notice] {
        let urls = bundle.urls(forResourcesWithExtension: "txt", subdirectory: nil) ?? []
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ")
            return Notice(name: name, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
