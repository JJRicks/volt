// Settings › About & permissions (MoreScreen.privacy): the version card with its tagline, Permissions, and Licenses &
// attribution. Android's permission rows open Android's own pages; the iPhone's one permission is Bluetooth, and its row
// opens the iPhone's Settings page for Volt. Location and Notifications are left out (the iPhone records no routes and
// posts no notifications yet), as are Your data's note (it points at Back up & restore), Online map, Connection activity
// and Connect selected scooter (work/ios-port/settings-STATE.md).

import SwiftUI
import UIKit
import VoltKit

struct AboutView: View {
    @State private var licenses = false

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
                SettingsActionRow(title: L.aboutBluetooth, subtitle: L.aboutBluetoothSub, identifier: "about-bluetooth") { openSettings() }
            }
            SettingsGroup {
                SettingsActionRow(title: L.aboutLicenses, identifier: "about-licenses") { licenses = true }
            }
        }
        .navigationTitle("")
        .sheet(isPresented: $licenses) { LicensesSheet() }
    }

    /// The iPhone's Settings page for Volt (Android's app details page): Bluetooth, and later Location and Notifications.
    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// Licenses & attribution (MoreScreen.licenses): the notes that apply to the iPhone app, and Close.
struct LicensesSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach([L.licenseSaira, L.licenseProtocol], id: \.self) { note in
                        Text(note)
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
            .navigationTitle(L.aboutLicenses)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L.close) { dismiss() } } }
        }
    }
}
