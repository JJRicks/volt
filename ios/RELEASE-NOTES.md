# Volt for iPhone: release notes

The app bundles this file. After an update, Home's one-time What's new sheet shows the notes of the installed
version: the section under a `## <version> — <date>` heading, with its version written as the app's
`MARKETING_VERSION` (ios/App/project.yml). Write the notes as Android's CHANGELOG.md does: `- **Lead.** Words.`
points, `###` sub-headings, and `code` in backticks. Links keep their words and lose their addresses. The sheet
shows about 4,000 characters, never on a first install, and never twice for one version (ios/README.md, "What's
new").

The iPhone carries Android's version numbers: `MARKETING_VERSION` is AndroidManifest.xml's `versionName`, and Android's
release bump moves it, and this file's first heading, with them (RELEASING.md). Until the iPhone's first release, that
heading stays "— unreleased" and moves to each new version; put the date in it on the iPhone's release day. The sheet
never shows on a first install, so these notes are for testers updating from an earlier build and for the store listing.

## 2.0.7 — unreleased

Volt's first iPhone release: the Android app's companion for your electric scooter, now on the iPhone. It talks to the
scooter over Bluetooth, with no account and no server, and Volt itself sends nothing anywhere.

- **Your scooter.** Live readings, lock and unlock, and the settings your model offers, the same as Volt for Android.
- **Rides.** Record rides with the scooter's readings, and optionally the phone's GPS route and the barometer's
  climbs. See each ride on a graph, and on a map when its GPS route was on, and export it.
- **Charging.** Time-to-full estimates, charge alerts, charge recordings, and Live charging on the Lock Screen and in
  the Dynamic Island.
- **Widgets.** Battery, charging and lock on the home screen.
- **Riding mode.** Big, glanceable numbers for the handlebar.
- **Security.** Handlebar PIN and proximity unlock, on scooters that have them.
- **Back up & restore,** including backups made by Volt for Android.
- **No scooter yet?** Try Volt with a simulated UT5 MAX.
- **Languages.** English only for now; the other ten come in a later version.
