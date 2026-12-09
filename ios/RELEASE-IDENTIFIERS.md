# Volt for iPhone: identifiers that are hard to change after the first upload

**Deadline for all of them: before the first upload to App Store Connect.** A TestFlight build counts as an upload.
After that, the bundle ID can never change for this app, and the others are tied to riders' saved data and files.

Each one is set once, in `App/Config/Volt.xcconfig`:
- the Info.plists and entitlements refer to its variable;
- the Swift code reads it back from the built Info.plist.

Changing one is a one-line edit there. `ReleaseIdentifiersTests` (VoltKit) checks that nothing else spells them, and
that each one's Current value in the table below begins with its value in backticks, or with "empty" while it has none.

"LLC namespace" means moving from `com.jjricks.*` to a reverse domain the LLC owns, for example
`com.example-llc.volt`. Nothing here requires that move: a bundle ID only has to be unique on the App Store, and
`com.jjricks.*` stays valid under any team. It's the owner's call, made together with the bundle ID.

| Variable | Current value | Tied to | If it moves to an LLC namespace |
|---|---|---|---|
| `VOLT_STORE_BUNDLE_ID` | empty (archives fall back to `VOLT_BUNDLE_ID` = `com.jjricks.volt.personaldev`) | The App Store record, the App ID on the account, the Keychain where owner keys are saved, the App Group, and the extension's ID (`<bundle ID>.live`). | Before the first upload: free. After it: impossible for this app. A new bundle ID is a new app: no update path, and riders lose their saved owner keys, rides and settings. **Choose it before the first upload** and register it on the LLC's account. |
| `VOLT_STORE_TEAM` | empty (archives fall back to `VOLT_DEV_TEAM`) | Signing; the App ID prefix that scopes the Keychain. | Upload from the LLC's own team from the start. A later App Store transfer between teams changes the prefix, and saved owner keys can become unreadable. |
| `VOLT_BUNDLE_ID` | `com.jjricks.volt.personaldev` | Development builds on the owner's phone (personal team). | Nothing to do: it stays the development ID. |
| `VOLT_APP_GROUP` | `group.$(VOLT_BUNDLE_ID)` (so `group.<store bundle ID>` in a store archive) | The container the home-screen widgets read their snapshot from. | It follows the bundle ID. Register the group on the account and add it to both App IDs. Moving it later only blanks the widgets until the app writes again. |
| `VOLT_MAINTENANCE_TASK_ID` | `com.jjricks.volt.maintenance-check` | The background refresh for the daily maintenance check. Only Volt knows this name. | Optional. Moving it later costs at most one missed check, since the next launch asks again under the new name. |
| `VOLT_BACKUP_UTI` | `com.jjricks.volt.backup` | The `.voltbackup` file type that Files and the share sheet open in Volt. Other apps may refer to it. | Decide with the bundle ID. The files themselves don't change, since the type comes from the `.voltbackup` extension. After release, a change can leave two apps declaring the same extension, for example an old development build. |
| `VOLT_RIDES_UTI` | `com.jjricks.volt.rides` | The `.voltrides` file type, as above. | As above. |
| `VOLT_URL_SCHEME` | `volt` | The Lock bar widget's tap (`volt://home/lock`), which only navigates. | Not namespaced. Keep it, or pick a more specific scheme before the first upload. The scheme is generic, so another app could claim `volt://` too, but the widget's link opens Volt itself. Changing it later is cheap, because the widgets are redrawn by the new version. |
| `VOLT_TIME_SENSITIVE_ALERTS` | `NO` | The battery alarm's Time Sensitive level (the `com.apple.developer.usernotifications.time-sensitive` entitlement). | Not an identifier. Set `YES` once the App ID has the capability (below). |

## Not in Volt.xcconfig, on purpose

- **The Keychain service `com.jjricks.volt.owner-key`** (VoltKit's `OwnerKeyStore`, a package that also builds on
  Linux). It is never to change: renaming it would hide every saved owner key from the updated app. The bundle ID
  already scopes it through the Keychain access group, so the LLC move doesn't need it changed.
- **The Bluetooth restoration ID `com.jjricks.volt.central`, the log subsystem `com.jjricks.volt`, and the queue
  labels.** These are internal. Changing one costs at most one state restoration after an update.

## What the owner switches on, on the Apple side (none of it done here)

1. When the LLC's enrolment is approved, note the team ID and choose the store bundle ID. Set `VOLT_STORE_TEAM` and
   `VOLT_STORE_BUNDLE_ID` in `App/Config/Volt.xcconfig`, and put the same values in the table above, in backticks in
   place of "empty" (`ReleaseIdentifiersTests` checks each row's Current value). A team ID isn't secret, so one
   committed line is fine.
2. Register two App IDs: the bundle ID and `<bundle ID>.live`. Turn on the **App Groups** capability on both, with
   `group.<bundle ID>`.
3. Turn on the **Time Sensitive Notifications** capability on the app's App ID. Then set
   `VOLT_TIME_SENSITIVE_ALERTS = YES`, in the table above too.
4. Create the Apple Distribution certificate and App Store profiles. Do it in Xcode (Settings › Accounts) or let
   `ios/Tools/archive.sh --allow-provisioning` do it.
5. Create the App Store Connect record for the bundle ID. Then run `ios/Tools/archive.sh` from main (below) and upload
   the .ipa with Xcode's Organizer or Transporter. The archive is always the store flavour: Volt's own scooter drawings
   and no NAVEE photo (`store-art/README.md`).
6. Decide the export-compliance answer before the first upload (`ITSAppUsesNonExemptEncryption`, not set yet). Volt
   uses only Apple's own AES (CommonCrypto for the scooter's protocol, CryptoKit for password-protected backups) and
   makes no network calls, so "exempt" is the likely answer. Check it against Apple's current questionnaire.

## Archive only from main

Upload only archives made from main, up to date with GitHub (`git switch main && git pull`). The build number is
Android's `versionCode` × 100000 plus the commits since that `versionCode`'s bump on the branch that's checked out
(`App/Config/build-number.sh`). Along main it only rises. Two branches made from the same commit count the same, though:
one commit on each gives both the same build number, and App Store Connect refuses the second upload.
