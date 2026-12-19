# Volt for iPhone: release notes

The app bundles this file. After an update, Home's one-time What's new sheet shows the notes of the installed
version: the section under a `## <version> — <date>` heading, with its version written as the app's
`MARKETING_VERSION` (ios/App/project.yml). Write the notes as Android's CHANGELOG.md does: `- **Lead.** Words.`
points, `###` sub-headings, and `code` in backticks. Links keep their words and lose their addresses. The sheet
shows about 4,000 characters, never on a first install, and never twice for one version (ios/README.md, "What's
new").

The iPhone carries Android's version numbers: `MARKETING_VERSION` is AndroidManifest.xml's `versionName`. Android's
release bump moves it and adds a new section for that version above the others, with at least one point for the
iPhone; earlier sections stay as they are (RELEASING.md). The bottom section, under "unreleased", introduces the app
for the iPhone's first release; when that release ships, its own section says so and carries the date. The sheet doesn't show on a first install, so these notes reach testers updating from an
earlier build, and they're the source for the store listing's text.

## 2.0.10 — unreleased

Volt's first iPhone release: the Android app's companion for your electric scooter, now on the iPhone. It talks to the
scooter over Bluetooth, with no account and no server of its own. Your data leaves the phone in files you send, share
or export, in the iPhone's own backups, and, if you turn on the ride map, in Apple's map requests (your network address
and the map area).

- **Your scooter.** Live readings, lock and unlock, and the settings your model offers, the same as Volt for Android.
- **Rides.** Record rides with the scooter's readings, and optionally the phone's GPS route and the barometer's
  climbs. See each ride on a graph, and on a map when the ride recorded a GPS route, and export it.
- **Faster readings in rides.** With **Faster live readings** on (Experimental controls), a recording keeps the
  scooter's faster speed and power readings, each once the scooter's next update confirms it, with riding mode open or
  closed, on scooters already showing them. The expanded ride graph draws them, and a ride's Max speed and peaks can
  come from them. Rides recorded by Volt for Android 2.0.9 read the same way; older rides read as before.
- **Charging.** Time-to-full estimates, charge alerts, charge recordings, and Live charging on the Lock Screen and in
  the Dynamic Island.
- **Widgets.** Battery, charging and lock on the home screen.
- **Riding mode.** Big, glanceable numbers for the handlebar.
- **Security.** Handlebar PIN and proximity unlock, on scooters that have them.
- **Back up & restore,** including backups made by Volt for Android.
- **No scooter yet?** Try Volt with a simulated UT5 MAX.
- **Languages.** English, plus the same ten beta languages as Volt for Android.
