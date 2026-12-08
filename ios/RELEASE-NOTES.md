# Volt for iPhone: release notes

The app bundles this file. After an update, Home's one-time What's new sheet shows the notes of the installed
version: the section under a `## <version> — <date>` heading, with its version written as the app's
`MARKETING_VERSION` (ios/App/project.yml). Write the notes as Android's CHANGELOG.md does: `- **Lead.** Words.`
points, `###` sub-headings, and `code` in backticks. Links keep their words and lose their addresses. The sheet
shows about 4,000 characters, never on a first install, and never twice for one version (ios/README.md, "What's
new").

The sheet never shows on a first install, so 0.1.0's notes are for testers updating from an earlier build and for the
store listing. Put the release date in its heading on release day; if the first version isn't 0.1.0, change the heading
and `MARKETING_VERSION` together.

## 0.1.0 — unreleased

Volt's first iPhone release: the Android app's companion for your electric scooter, now on the iPhone. It talks to the
scooter over Bluetooth, with no account and no server, and everything it keeps stays on the phone.

- **Your scooter.** Live readings, lock and unlock, and the settings your model offers, the same as Volt for Android.
- **Rides.** Record rides with the scooter's readings, and optionally the phone's GPS route and the barometer's
  climbs. See each ride on a map and a graph, and export it.
- **Charging.** Time-to-full estimates, charge alerts, charge recordings, and Live charging on the Lock Screen and in
  the Dynamic Island.
- **Widgets.** Battery, charging and lock on the home screen.
- **Riding mode.** Big, glanceable numbers for the handlebar.
- **Security.** Handlebar PIN and proximity unlock, on scooters that have them.
- **Back up & restore,** including backups made by Volt for Android.
- **No scooter yet?** Try Volt with a simulated UT5 MAX.
- **Languages.** English only for now; the other ten come in a later version.
