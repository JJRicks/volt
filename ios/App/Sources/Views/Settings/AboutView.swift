// Settings › About & permissions (MoreScreen.privacy): the version card with its tagline; Permissions (Bluetooth,
// Location, Notifications, each with its state); Your data's note; then Licenses & attribution and Connect selected
// scooter. Every row is MoreScreen.row: 58 dp, its 34 dp icon tile. Android's permission rows open Android's own pages;
// the iPhone's open Volt's page in the iPhone's Settings (Notifications its notification page). The iPhone names its
// Bluetooth permission "Bluetooth" where Android says "Nearby devices", as each system's Settings does.
// Not here yet (work/ios-port/parity-p7-STATE.md): Online map (the iPhone has no online map) and Connection activity
// (the iPhone keeps no command result log yet).

import CoreBluetooth
import CoreLocation
import SwiftUI
import UIKit
import UserNotifications
import VoltKit

struct AboutView: View {
    @State private var licenses = false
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
                permissionRow(L.aboutBluetooth, sub: L.aboutBluetoothSub, icon: "bluetooth", state: permissions.bluetooth,
                              identifier: "about-bluetooth", open: UIApplication.openSettingsURLString)
                SettingsDivider()
                permissionRow(L.aboutLocation, sub: L.aboutLocationSub, icon: "route", state: permissions.location,
                              identifier: "about-location", open: UIApplication.openSettingsURLString)
                SettingsDivider()
                permissionRow(L.aboutNotifications, sub: L.aboutNotificationsSub, icon: "sound", state: permissions.notifications,
                              identifier: "about-notifications", open: UIApplication.openNotificationSettingsURLString)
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
                SettingsActionRow(title: L.aboutLicenses, style: .more, icon: "copy", identifier: "about-licenses") { licenses = true }
                SettingsDivider()
                SettingsActionRow(title: L.aboutConnect, style: .more, icon: "bluetooth", identifier: "about-connect") { connect() }
            }
        }
        .navigationTitle("")
        .sheet(isPresented: $licenses) { LicensesSheet() }
        .onAppear { permissions.refresh() }
        // Back from the iPhone's Settings: the states as they are now.
        .onChange(of: scenePhase) { _, phase in if phase == .active { permissions.refresh() } }
    }

    private func permissionRow(_ title: String, sub: String, icon: String, state: AboutPermissions.State, identifier: String,
                               open: String) -> some View {
        // MoreScreen.permissionValue: Allowed in green and semibold; any other state muted and regular.
        SettingsActionRow(title: title, subtitle: sub, value: state.words, valueColor: state.good ? VoltPalette.ok : VoltPalette.muted,
                          valueBold: state.good, style: .more, icon: icon, identifier: identifier) {
            guard let url = URL(string: open) else { return }
            UIApplication.shared.open(url)
        }
    }

    /// MainActivity.connect: the active scooter connects (the simulation restarts); with none saved My scooters opens,
    /// and a scooter with no owner key yet opens Settings.
    private func connect() {
        switch model.connectLast() {
        case .noScooter: router.path = [.settings, .scooters]
        case .notConfigured: router.path = [.settings]
        default: break
        }
    }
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
