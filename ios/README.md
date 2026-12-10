# Volt for iPhone

**Status: phase 1 ("Connect") under way.** The scooter core in Swift, a first iPhone app shell (`App/`: saved
scooters, Add a scooter, a dashboard with the lock bar, a Controls page, Simulation), a Mac tool for hardware checks, and the tests that keep
the Swift and the Android Java giving the same answers. Nothing here is in any store. The first
public version waits for feature parity with the Android app.

Works with NAVEE scooters. Volt is an independent community project, not affiliated with, endorsed by or sponsored by
NAVEE.

## Build and test

You need a Mac with Xcode 16 or later (Swift 5.9 or later). From this folder:

```sh
swift build      # VoltKit, VoltBLE and volt-probe
swift test       # unit tests, plus the parity cases in Parity/
```

CI (`.github/workflows/ios.yml`) runs whenever `ios/` or the Java behind the parity cases changes. VoltKit's tests
run on Linux; the app and the Apple-only code need a Mac (next section).

### Linux

VoltKit is plain Swift, so its build and tests also run on Linux, where GitHub has runners to spare. Apple platforms
compile exactly the code they did before: every Linux piece below sits behind `#if os(Linux)`, `#if canImport(...)` or
`#if !canImport(...)`, and exists only so the tests can run there.

What runs where in CI:

| Job | Runner | What it does |
| --- | --- | --- |
| `plan` | ubuntu | Seconds. `tools/ci/ci_plan.py` (cases in `tests/ci-plan-test.py`, run by `tests/run.sh`) decides whether the run has anything to check and whether a pull request needs the Mac. |
| `swift` | ubuntu, `swift:6.1.2-noble` container (the Swift version of the macOS runner's Xcode), pinned by digest | The text catalog checks (Python), then `swift build --build-tests` and `swift test`: VoltKit, ProbeCore, volt-digest, VoltBLE (empty off Apple platforms), every VoltKitTests and ProbeCoreTests case, parity cases included; then the replay kit (`tools/ios/replay-check.sh`, Java and Swift). Python 3 and OpenJDK 17 come from Ubuntu's packages. Builds and tests run as a plain user, because the storage tests that make a file read-only to fail a write don't fail as root. |
| `app` | macos-15, **started by hand only** (Actions → iPhone core → Run workflow; owner, Dec 8 2026: on the hosted queue it finished 3 of its last 60 runs, and the iPhone merge train runs the same app suite on a Mac for the exact merge it lands) | The app for the iOS Simulator (Debug and Release) and its unit tests, then `swift build` and `swift test` on macOS: the whole package, volt-probe and VoltBLE included, with every test, so the Apple code paths that Linux replaces are tested; then the replay kit (`tools/ios/replay-check.sh`, Temurin 17 via setup-java) with its two backup steps, which only the Mac can run. |

What is skipped when (both workflows; paths include every renamed file's old path):

| Check | Skipped when | Otherwise |
| --- | --- | --- |
| `swift`, `app` (iPhone workflow) | The run's commit is no longer the head of its branch or pull request (for a push to main, only when a commit after it, up to the head, has a run of this workflow that is still going or finished successfully past its plan: main's run is the backstop, a later non-iPhone merge starts none, and a cancelled or stood-down run checked nothing), or another run for the same commit started earlier, hasn't finished, hasn't failed a job and hasn't skipped its Mac job (a re-run counts from when it was re-run). The run then cancels itself, so it never ends green. | They run. |
| `app` | Every push and pull request: since Dec 8 2026 it runs only when started by hand (Actions → iPhone core → Run workflow), and the iPhone merge train runs the same app suite on a Mac for each merge. | A hand-started run runs it (the row above still applies). |
| `english-proof` (core workflow, `tests.yml`) | A pull request changes only `ios/`, `tests/ParityExport*.java` or `tests/parity-exports.tsv`. It shows as skipped. | It runs, under the same always-run cases. A release still proves zero English fallback over the whole app. |

Each job's concurrency group is per branch, so a newer commit cancels an older commit's waiting or running job.

The plan job and the core workflow's `changes` job fail if `tools/ci/ci_plan.py` crashes, and the jobs after them skip
only on an explicit "false": a missing answer runs them.

Known limits, accepted to keep the workflow readable:

- **Re-run failed jobs** on an old commit doesn't re-run `plan`, so the still-the-head rule isn't applied again; the
  re-run jobs then join the branch's groups and can cancel the newer commit's. Use it on the head only.
- **A hand-started run stands down** for an earlier run of its commit whose Mac decision isn't known yet (its `plan`
  hasn't finished). If that run then skips the Mac job, start the workflow again by hand.
- **A commit pushed** between `plan` reading the head and the jobs starting isn't seen; the newer commit's own run
  cancels the older jobs when its jobs start.

Linux-only stand-ins (test-only; never compiled for the iPhone or the Mac):

- **zlib module** (`Package.swift`, `VoltKit/Sources/LinuxZlib`): Darwin's SDK has `import zlib` built in; Linux gets
  the system zlib (`zlib1g-dev`, in the Swift image) as the same module.
- **volt-probe** (`Package.swift`): the executable is left out on Linux (its linker flags embed a macOS Info.plist, and
  it is CoreBluetooth only). ProbeCore and its tests build and run.
- **AES-128 and SHA-256** (`VoltKit/Sources/VoltKit/LinuxTestCrypto.swift`): plain Swift where CommonCrypto doesn't
  exist, for the owner check's AES-ECB (`Crypto.swift`) and the ride Bloom filter's SHA-256 (`RideChargeRule.swift`),
  plus a small `SHA256` with CryptoKit's shape for `ReplayDigest` and the tests that import CryptoKit.
  Not constant-time; `LinuxTestCryptoTests` holds them to FIPS 197, SP 800-38A and FIPS 180-4 answers, and the parity
  cases to Java's outputs. The charge recorder tests' SHA-256 (CryptoKit on Apple platforms) uses the same function.
- **Session clocks** (`Session.swift`): `CLOCK_BOOTTIME` and `CLOCK_MONOTONIC` instead of `mach_continuous_time` and
  `mach_absolute_time`.
- **Preference number types** (`Prefs/Prefs.swift`): Core Foundation's Boolean and floating-point checks become checks
  of `NSNumber.objCType` (swift-corelibs-foundation keeps a Bool as `c`, a Float or Double as `f` or `d`).
- **Replacing a file** (`LinuxTestFiles.swift`, used by `ChargeLibrary`, `ChargeRecorder` and `RideJournal`): swift-corelibs-foundation
  6.1's `FileManager.replaceItemAt` deletes the original and throws on Linux, so a same-directory `rename(2)` stands in.
- **autoreleasepool** (`LinuxTestFiles.swift`, used by `RideJournal`; volt-digest has its own copy): Linux has no
  Objective-C runtime, so the pool just runs its body.
- **volt-digest's memory figures** (standard error only): no Mach task info on Linux, so the footprint reads -1; the
  peak converts `ru_maxrss` from kilobytes, as Linux reports it.
- **Keychain**: `KeychainSecretBackend` is already Apple only; VoltKit's tests use `InMemorySecretBackend`, and the app's
  Keychain test runs in the `app` job.

Skipped on Linux (all three run in the `app` job): `WritePathReviewTests.testTheRealClocks` (it checks the Mach clocks
themselves), `RideRecorderTests.testRepairingALargeJournalStreams` (it measures the Mach memory footprint) and
`TextCatalogParityTests.testPluralRulesMatchApplesCLDR` (it checks Apple's stringsdict plural engine, which crashes in
swift-corelibs-foundation 6.1 on x86_64 Linux). One
assertion is Apple only: `RideRecorderTests.testTheHoldFolderIsOutOfBackupsAndPurgedAtOpen` checks the Undo folder's
`isExcludedFromBackup` on Apple platforms only (Linux has no device backups); the rest of that test runs everywhere. Linux only: `LinuxTestCryptoTests.testSHA256MatchesFIPS180` (Apple platforms don't compile the stand-in).

To run the Linux tests on a Mac with Docker, from the repository root:

```sh
docker run --rm -v "$PWD":/src -w /src/ios swift:6.1.2-noble \
  bash -c 'useradd -m tester && su tester -c "swift test --scratch-path /tmp/build"'
```

The build goes to `/tmp/build` inside the container, so it never touches the Mac's `ios/.build`.

## What's here

| Folder | What it is |
| --- | --- |
| `VoltKit/Sources/VoltKit` | Pure Swift, no Bluetooth. Frames, parsing and the stream decoder; the owner check and its AES; readings; model IDs and layers; the read policy; the session state machine; a simulated scooter. |
| `VoltKit/Sources/VoltBLE` | The CoreBluetooth transport behind the session (iPhone and Mac). |
| `Tools/volt-probe` | A read-only Mac command-line session for hardware checks (below). |
| `VoltKit/Sources/VoltKit/App` | The app's logic, kept out of the UI: saved scooters and the key-offer rules, owner keys in the Keychain, typed keys, model names, the charging rule, the dashboard readings, the simulation scene, the DEBUG-only dev key import. |
| `App` | The iPhone app (SwiftUI, XcodeGen), below. |
| `Parity` | Golden cases written from Volt's Java, which the Swift tests replay. |

### Ported from Volt's Java

| Swift | Java (src/com/jjricks/volt) |
| --- | --- |
| `Frame.swift`: `Wire`, `Frame`, `FrameDecoder` | `Protocol` (frames, parse, Decoder) |
| `Crypto.swift` | `Protocol.challengeResponse` (AES-128-ECB through CommonCrypto; XOR form) |
| `Telemetry.swift` | `Telemetry` (the readings; not riding mode's speed follower or the diagnostics tally) |
| `Models.swift` | `AdvertisedIdentity`, `DeviceDescriptor` (identity fields), `ModelRegistry.resolve` |
| `ReadPolicy.swift` | `ReadPolicy` |
| `Session.swift` | `BleController`'s owner check, read bundle and status poll, and its gated change path (send, acknowledgement, follow-up reads, confirmation by readback, timeout) |
| `Controls/` | `ModelRegistry` (every rule and per-model fact), `DeviceDescriptor`, `FeatureVariant`, `KickStartTry`, `ScooterCommands`, `WireCommands`, `StatusFields`, `CapabilityResolver`, `MutationGate`, `ScooterPowerState`, `KeepOnCharging` (decisions, no timers), `NaveeModels` (as `ScooterModels`), `SimulatorModels`, `SettingsRows`, `SettingsChange` |
| `App/ModelNames.swift` | `ModelRegistry.modelName` (with its KNOWN names) and `driveModeLabelProduct` |
| `App/OwnerKeyText.swift` | `KeyRoute.ofIdentityInput`'s typed-key shape |
| `Charging/` | Ported: charging. `ChargingEstimate` (every layer, `withUsableCapacity`, `withFinishAllowance`), the UT5 MAX references and pack model, `FastChargeTaper`, `ChargeSlowdown`, `FinishAllowance`, `UsableCapacity`, `ChargeReferenceGate`, `ChargeProgressTracker`, `ChargeCurrentAverage`, `ChargeEstimateHold`, `ChargerDetection`, `LearnedChargerMatch`, the learned curve's queries (`ChargeSessionStore.Curve`, `ChargeTaperMatcher`), `ChargeAlertPolicy`, `ChargeMeasureWindow`, `ChargeTimeReadings`' reading choice, `FinishingCurve.from`; `ChargeEstimator` runs them in `ScooterService`'s order. Not charge recording or its storage. |
| `Charging/` (the charging screens' logic) | `ChargeEstimateHistory`, `ChargeChartData` (a recording as the shared chart's series), `ChargeHistoryBars`, `ChargeTraceDetail`, `ChargeTimeReadings`' tile switch and touch, `LearnedCurveChart` and `LearnedCurveWords`, `ChargingFit`, `ChargePictureFit`, `ChargePercentShade`, `ChargeFolded`, `ChargeWireModels`, `ChargeTrackShape`, `ChargingPillStatus`' colours, glyphs and ladder (on `ChargingPillKind`), `ChargeBarDrag` (the bar's mark: a value for the guarded writer, never a frame), `ChargeLiveState`, `ChargeLiveUpdate` (the bar, chip and words; not Android 16's promotion), `ChargeLiveHold`, `ChargeWire`, `ChargeWirePulses`, `ChargeWireComet`, and `ChargeEvidence` (report diagnostics' charging evidence, its file byte for byte). No drawing. |
| `App/ChargingDisplay.swift` | The charging view's words and choices: `DashboardScreen`'s charging hero (`chargeTimeLabels`, `showChargeTime`, `duration`, the time tile's two readings), `ChargingPillStatus` (kind, rungs, degrees), and `ScooterService.chargeFrame`'s frame from the readings (`ChargeFrames`) |
| `Connection/` | `WorkReasons` (every answer), `ScooterService`'s ten-second background stop (`applyVisibility`, `backgroundStop`, `applyWorkPolicy`'s stop) as `BackgroundStop`, the `background_connection` and `auto_connect` settings' names, defaults and words (`ConnectionSettings`, `ConnectionWords`) |
| `App/LastKnownReadings.swift` | `TelemetryHistory`'s "latest" snapshot as Home uses it: the last readings per saved scooter, kept every five seconds while connected and when the link ends, shown dimmed after a restart |
| `Rides/` (range and rides) | `PowerSign`, `LiveRangeEstimator`, `RangeReadout`, `LearnedRangeEstimate`, `RangeSource`, `RangeFollowPolicy`, `RangeFigure` (numbers), `RideText`, `RideStore`'s summary maths and keep rule, the journal file (`RideJournal`, byte for byte) and the store on disk (`RideLibrary`, with `RideHold`'s Undo and `RideSummaryStore`'s saved summaries), `RideRecorder` (ScooterService's ride paths), `AutoStartPolicy`, `RideAutoStopPolicy`, `RideChargeRule`, `RideAutoEnds`, `RideTotals`, `RideTotalsLadder`, `RideAverages`, `ChartScale`, `RideChartData` (the scooter's series), the journal's FAST rows (2.0.9: `RideStore+Fast`, the expanded chart's merge in `RideChartData+Fast`, `Riding/FastRecording`; golden cases in `rides-fast-v1.json`) |
| `Search/` | `HubSearch` (matching, ranking, groups, the index's sources and the search page's layout rules; not the tabletop pane), `HubSearchTables`, `SearchFold`, `NaveeModels.displayFold` and `StatsLabels.matchesShown` (as `SearchFold.displayFold` and `matchesShown`) |
| `Prefs/` | `BackupRegistry`: every preference key and per-scooter prefix Android classifies (`PrefsRegistry`, in its order, by namespace), with Android's type, backup category, default and valid values; `Prefs` reads and writes them over `PrefStorage` (UserDefaults: app_settings keys under their own names, other namespaces as `<namespace>.<key>`; memory in tests). Not backups themselves. |
| `Home/HubNav.swift`, `Home/WhatsNewNotes.swift` | `HubNav`'s rule for closing sub-pages after a minute away (`closeSubPages`, `subPagesOpen`, `awayExpired`, `awayClockStarts`); `WhatsNewNotes` and `VersionName.numbers`/`compare` (the What's new sheet's notes) |

### Not ported yet

Nearly all of Android's screens and features are on the iPhone now (the PIN and releasing the scooter, Experimental
controls tries, ride and charge recording, the estimates, backups, Widgets Home and the rest). What isn't, or is only
partly:
- Android's two-pane layouts for unfolded phones and tablets, and its tabletop posture. The iPhone Duo has the first
  phase: Android's wide-layout rule and page column, and pages and riding mode that follow the window.
- Proximity unlock: iOS lets no app pair with a scooter or read its pairing, so the iPhone shows the switch and
  explains, never turns it on, and allows Off.
- Android's older guided tests: the iPhone starts none (a test journal restored from Android can still hold one, which
  it reviews and restores).
- Capturing the key from the NAVEE app on the same phone (Shizuku) and the in-app update check: neither applies on iOS
  (no app can read another's Bluetooth log, and the App Store updates the app).
- The other ten languages and their number formats: see "Text".
- Store builds: the bundle ID, team and signing are still the development ones.

**Controls are gated per model from the start.** Phase 0 names one control, lock, and only for a standard-transport
scooter (`ControlGate`). A model Volt hasn't identified gets readings and lock only, never another model's controls.
Settings come from `ModelRegistry`'s per-model rules, with no fallback to the UT5 MAX's list.

**How writes are gated.** The app asks the session for a model, control and value (`Session.change(_:to:)`,
`lock(_:)`). `ControlWriter` asks `MutationGate` (`CapabilityResolver` on this model's rule, fresh status, the motion
check and the value's domain) and only then builds the frame, through `WireCommands`, whose `WriteOpcode` has no case
for releasing the scooter (0x50), the PIN (0x63, 0x7A), proximity unlock (0x61), firmware, unbind or reset. The Security
page's writes have their own path (`SecurityWrites.swift`): `Session.readPin`, `setPin`, `enablePin`, `setProximity` and
`releaseOwner`, each through its own `MutationGate` kind (PIN_READ, PIN_SET, PIN_ENABLE, PROXIMITY, RELEASE: Java's rules,
`CapabilityResolver.decideRelease` included) and BleController's checks before sending, sealed to its own opcode; firmware,
unbind and reset still have none. The
result is a `MutationFrame` with no public initialiser, sent as `OutboundFrame.change`: the session sends one at a
time, checks it again just before it goes, lets nothing but reads, the owner check and that one change through
`MutationGate.mayTransmit`, and confirms it by reading the setting back. volt-probe's `ReadOnlyAllowList` is unchanged
and refuses every such frame.

### Differences from Android

- **No MAC address from iOS, but one in the advertisement.** CoreBluetooth gives each app its own identifier for a
  scooter and exposes no MAC. The scooter's manufacturer data carries it anyway (marker, model ID, then six address
  bytes), so a saved scooter can be matched by that address before connecting, by the saved identifier, and by its
  serial after the owner check. Keep the address out of logs.
- **The advertised name isn't a stable key.** The same UT5 MAX advertised its custom name, then an hour later plain
  "NAVEE".
- **No service UUID in the advertisement.** The scooter doesn't advertise its service, so a background scan can't find
  it. Reconnect by the saved identifier, or scan in the foreground by name.
- **Two clocks, as Android has.** `SessionScheduler.nowMs` counts device sleep (mach_continuous_time, Android's
  elapsedRealtime): it ages the status, motion and warning evidence that admits a change, so a parked report from before
  a sleep never admits Lock. `awakeMs` stops in sleep (Android's uptimeMillis): it times the scooter's silence.
- **The poll follows the scooter's replies** as well as a timer, because iOS suspends timers in the background and wakes
  the app only when the scooter sends something.
- **Charging without past charges.** The iPhone keeps no charge recordings yet, so the estimate runs without learned
  curves or learned usable capacity (Android learns both from saved charges): references, current rate and the finish
  allowance only. `UsableCapacity.Learned` carries its scooter's profile, and `ChargeEstimator` ignores one from another
  scooter, as it does curves. The charger is Automatic (detection); Android's charger setting lives in its charging
  settings, not on the dashboard, and isn't ported. In Simulation the charger is the scene's standard one, as Android's
  simulation does, and the plug-in hold never applies there. A restored finish (`FinishingCurve(points:)`) must pass
  `FinishingCurve.from`'s rules, and a saved charge-alert time outside the wall clock's range ends the saved session:
  iOS-only checks (Java keeps the values and its longs wrap).
- **Keeping the connection out of sight.** Android's rule is ported as it is: leaving Volt with no work (recording a
  ride or a charge, keep-on's hold, a watched charge alert, Live charging, saving a phone ride) and "Stay connected in
  background" off (the default) arms a ten-second stop; then the link ends ("Paused in background") and nothing
  reconnects until Volt is back, when "Connect automatically" connects. On the iPhone, "leaving" is the scene no longer
  being active (Control Center and the app switcher count, as Android's onPause does), and iOS suspends an app soon
  after it leaves, so the ten seconds run inside a background task; if iOS ends that time early the link ends then
  rather than late, and a Bluetooth event that wakes a suspended Volt runs an overdue stop. With the setting on, or a
  reason, CoreBluetooth holds the link (the bluetooth-central background mode) but Volt itself is suspended: its
  status poll doesn't run while out of sight, and the app wakes only when the scooter sends something. Every reason
  Android counts is wired on the iPhone (`AppModel.workReasons`, one line each); keep-on isn't one, as on Android (its
  restore defers the stop itself). The simulation is never paused, as Android's suspend leaves it.
- **Bluetooth state restoration (iPhone only).** iOS may end a suspended Volt to free memory. The app's one central
  carries a restore identifier and is made at launch once Bluetooth is allowed, so iOS keeps Volt's pending connect and
  status subscription after ending it and relaunches Volt in the background at the scooter's next event
  (`RestorationHost`, VoltKit's `Relaunch`). The relaunch opens the ride library without the recent rides (iOS allows
  about ten seconds), recovers an unfinished ride as any launch does, takes back only the active scooter's peripheral
  by its saved identifier (the same key boundary and owner check as any connect; anything else is let go with no key),
  and then counts as leaving Volt: the ten-second stop unless something keeps the link. iOS never relaunches after a
  force quit from the app switcher, after Bluetooth is switched off in Settings, or (since iOS 26) after Control
  Center's Bluetooth button; after a restart, not until the first unlock (Apple's TN3115). Each of those recovers at
  the next launch by the usual rules. A Keychain read refused before the first unlock never reads as "no key": the
  owner check waits for the unlock.
- **Last-known readings are kept in the app's settings** (one entry per saved scooter), not a Stats history database;
  the iPhone has no Stats history yet. Each save merges key by key over the kept ones, as Android's does; a damaged
  value (not finite, beyond a four-byte field (2^32), a percentage outside 0...100) is dropped on restore.
- **Search lists only what the iPhone draws.** Its index is Android's (HubSearch and HubSearchTables), gated by the
  iPhone's own pages: controls from its ControlPanel snapshot, pages it registers, and rows it draws. A result for a
  row the iPhone doesn't have yet (the update checks, Map settings' rows (a sheet on the iPhone), the headlight and clock rows)
  is left out (`SearchDestination.notOnPhone`, which SearchTests checks is still missing, and every result for a row
  must land on a row its page draws); Scooter name opens My scooters, where each card's pencil renames
  (`SearchDestination.wholePage`); Language is listed once Settings
  offers it. A reading opens Data's Readings with that row alone and its name in the field, as Android's, and a
  saved reading has no "Last seen" line of its own (the page's connection line says it). Swift has no Unicode script
  property, so `displayFold` names the Latin, Greek and Cyrillic blocks whose accents it strips.
- **The advertised model ID comes from the manufacturer data**, which iOS hands over already parsed. Android's fallback
  to raw scan-record bytes has no counterpart.
- **Owner key from the NAVEE account number (iPhone only).** "Use your NAVEE account number" is one of setup's ways on
  "Best ways for you" (2.0.8, #994: recommended to a rider keeping the NAVEE app; Make a new owner key's "Copy its key
  instead" opens it too): the rider types their own account's user ID, read with an HTTPS capture app from the App
  Store, and `AccountNumberKey` makes the key NAVEE's app sends (six big-endian bytes, 0x88 on top when the number
  leaves it zero: NewOwnerKey.java). The profile saves `key_route` `account_id`, Android's KeyRoute.ACCOUNT_ID. The app
  gives one sentence and links to the steps in [docs/iphone-account-number.md](../docs/iphone-account-number.md)
  (`AccountNumberKey.guideURL`): App Review guideline 2.4.4 rules out an in-app walkthrough of trusting a
  certificate. Volt makes no network call for it, and the number is never logged or kept. Android has its own capture
  routes, and NAVEE's Android app doesn't trust user-installed certificates by default.
- **Sub-pages close after a minute away** as Android's (`Areas/SubPageAway.swift`), with the iPhone's counterparts of
  its exceptions: setup and Add a scooter, anything Volt presents over its window (Android's own dialogs), a ride's
  details (a dialog on Android, a page here), and a page that just opened another app. A restart always opens Home:
  the iPhone keeps no page stack across launches. The clock lives with the process, so Android's boot count isn't kept.
- **What's new shows the installed version's notes and a restore's background-recording notice.**
  - The notes come from `ios/RELEASE-NOTES.md`, bundled whole.
  - Android's sheet also offers Clean Home, which doesn't apply (the iPhone has Clean only).
  - Android shows the notice after an update from a Volt without the background switch. No iPhone install is one, so
    the iPhone shows it only after a restore, as Android also does: a backup made before the switch, with Record rides
    automatically on.
  - Android's sheet also links to the release page, which the iPhone app doesn't have yet, so a cut list doesn't say
    "The release page has them all".
  - The notes show once after an update to a version with notes, never on a first install. The file holds the first
    release's notes, under Android's current version (the iPhone's `MARKETING_VERSION` is Android's `versionName`), so
    they show only to a tester who updates to it from an earlier numbered build.

## The app (`App/`)

iOS 17 or later, iPhone only, portrait, SwiftUI. It uses VoltKit and VoltBLE from this package. The look follows the
Android app (its palette, Saira, its cards, buttons and wording); navigation, Dynamic Type, safe areas and system
prompts are iOS's own.

```sh
brew install xcodegen              # once
cd App && xcodegen generate        # writes Volt.xcodeproj (not committed)
xcodebuild -project Volt.xcodeproj -scheme Volt -destination 'platform=iOS Simulator,name=iPhone 16e' test
```

- **Bundle ID and signing:** `App/Config/Volt.xcconfig` sets the development bundle ID `com.jjricks.volt.personaldev`
  (`VOLT_BUNDLE_ID`; the store ID is chosen later, `VOLT_STORE_BUNDLE_ID`). The signing team comes from `VOLT_DEV_TEAM`,
  empty unless `App/Config/Local.xcconfig` (not committed), the xcodebuild command line or the environment sets it.
  The identifiers that are hard to change once the app is public are each set once in that file:
  [RELEASE-IDENTIFIERS.md](RELEASE-IDENTIFIERS.md).
- **Screens:** My scooters (model, name, connection state; the pencil's Edit scooter: the name, the owner's answer to
  "Which model is it?" (`owner_model`, as Android's profile), Release on an owner's profile, Forget, Find at a new
  address); Add a scooter (a foreground scan, then the owner key,
  typed and masked with a reveal toggle; the QR route's place is marked); the dashboard (connection and owner-check
  state, battery, voltage, current, power, speed, the scooter's range estimate, the lock bar, odometer,
  charging (while charging, Android's charging view: the pill, the percent, the bar with the limit's marker, Charging
  power and the time to full or to the limit, two readings switched by a tap), drive mode, "Controls" and "More
  readings" by Telemetry's groups); Controls (the rows the resolver offers this model, in Android's page order:
  `ControlsPages`); Simulation ("Try it without a scooter").
- **Writes only through the gate.** The lock bar (a slide, as Android's Home lock) and the Controls page change the
  scooter only through `ScooterConnection.lock` / `change`, i.e. `Session.lock` / `Session.change` (CapabilityResolver,
  MutationGate, readback). `ControlPanel` (VoltKit) builds what they show: each row offers exactly the values its
  decision allows, so no value outside the official range is ever presented; never the PIN, proximity unlock,
  releasing the scooter, firmware, charge-start times or Scheduled charging (until Android's ChargeScheduleController
  flow is ported). A change with no readback in time reconnects, as on Android.
- **Whose key goes where:** before connecting, a scooter is a saved one by its CoreBluetooth identifier or by the
  address in its advertisement, and only when no other saved scooter fits as well; after the owner check its serial
  must match. A key is never offered to anything else, except the one scooter picked in Add. Keys live only in the
  Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`).
- **Background:** each Bluetooth event runs the session's overdue work (`DispatchSessionScheduler.runDue`), so every
  reply can bring the next request while iOS holds the app's timers; a dropped link is reopened with a pending
  connect, which never times out. Proved only on hardware (phase 1's exit test).
- **DEBUG builds only:** a one-time key import for a developer's real-iPhone test (`Documents/dev-import/key.txt`
  and `mac.txt`, deleted once imported; a refused import's files move to `dev-import/refused/<time>-<n>-key.txt`, never over an earlier one and never deleted, and a marker stops the same file being retried), a dashboard look switch (A, Volt; B, native iOS, for comparison), and
  `-voltRender <screen>` launch arguments that open a screen with made-up data for simulator renders, and
  `-VoltOpen <HubPages id>` (`battery`, `security`, `controls.assists`), which opens that page on the app's real
  connection for screenshots without a tap (only navigation; ignored with `-voltRender` or `-VoltHardwareSweep`; an
  unknown or hidden page leaves Home). None of it is in a Release build.
- **DEBUG wake log** (`App/Sources/WakeLogHook.swift`, `VoltKit/App/WakeLog.swift`):
  - **`-VoltWakeLog`** writes `Documents/wake-log-<UTC>.txt`. The milliseconds column uses the sleep-inclusive clock, so time asleep counts. The events are:
    - `state`;
    - `link connecting|ready|lost: <failure>`, and `link failed: <failure>` for a failure before the link is ready;
    - `scooter <model> …<last 4>` when another saved scooter connects, and `session simulated`;
    - `rx <cmd> <bytes>` and `tx <kind>`;
    - `timer` (the poll timer fired) and `poll-on-reply` (a late status reply brought the poll forward);
    - `bg-left`;
    - `launch foreground|background [bluetooth]`, `relaunch restored <n> mine <0|1> other <n> connect <0|1> recording <0|1>`,
      `ride samples <n> gaps <n>` and `kill` (state restoration, below).

    Never a payload, key, full serial or address.
  - **`-VoltWakeHold`** keeps the link out of sight for that launch, through a DEBUG work reason; the saved setting is untouched.
  - **`-VoltWakeQuiet <seconds>`** withholds polls for that long after 20 s in the background, and drops poll reads already queued. The silence watchdog counts from the window's end. The window ends at once when Volt comes back to the front.
  - **While a quiet window runs, controls are refused:** a change needs a status no older than seven seconds, and the window withholds the status read.
  - **`-VoltRestoreKill <seconds>`** ends Volt's own process (SIGKILL, as iOS ends a background app under memory
    pressure; never a force quit) once it has been out of sight that long, to test state restoration. iOS relaunches
    an app with no arguments, so `-VoltWakeLog` and `-VoltWakeQuiet` are kept from the last launch that gave them and
    reused by a launch in the background (a foreground launch without them clears them); `-VoltWakeHold` and
    `-VoltRestoreKill` are never carried over, so a relaunch keeps the link only by its own reasons.
  - **Reading a quiet run:** with no `quiet end` line, nothing woke the app during the window. iOS runs no timers in a suspended app, and the tool takes no background time on purpose, so the app runs again only when the scooter sends something. That absence is the result.

  Not in a Release build.

### Releasing

- **Version:** `MARKETING_VERSION` (`App/project.yml`) is Android's `versionName`, moved by Android's release bump
  (RELEASING.md, step 1). A release build (`VOLT_RELEASE=1`) shows it exactly; any other build shows
  `<version>-dev+<commit>` (`App/Config/version-name.sh`).
- **Build number** (`CFBundleVersion`): Android's `versionCode` × 100000 + the commits since the commit that set that
  `versionCode` (`git rev-list --count <bump>..HEAD`), e.g. `6702023` is the 2023rd commit after `versionCode` 67.
  Every build writes it into the app's and the widget extension's built Info.plist (`App/Config/build-number.sh`;
  `CURRENT_PROJECT_VERSION` is only a placeholder). It needs no Apple account and no counter to keep, and it always
  rises, which App Store Connect requires of every upload:
  - a later commit reaches every commit an earlier one does, plus itself, so its count is higher (merged branches'
    commits count too);
  - a `versionCode` bump starts the count again under the next multiple of 100000, above every number before it
    (Android's `versionCode` only rises);
  - the same commit always gets the same number, so an upload can be traced back to it.

  A release build refuses a tree it can't count: a shallow clone, a tree outside git, or no `versionCode` in
  AndroidManifest.xml. A development build falls back instead (`versionCode` × 100000 outside git; the placeholder
  with no manifest, as `git archive` of `ios/` alone). Diagnostics' `version_code` is this number. Tests:
  `BuildNumberScriptTests` (VoltKit) and `ReleasePlumbingTests` (the app).
- **Archive and export:** `Tools/archive.sh` (needs a full clone with no changes) builds a Release archive with
  `VOLT_RELEASE=1` and the store flavour's scooter drawings (`VOLT_STORE_ART=1`, always: no NAVEE photo), checks the
  build number, version name, bundle ID and pictures that went in, keeps both dSYMs (in the archive and zipped beside
  it), and exports an .ipa with `App/Config/ExportOptions.plist` (`app-store-connect`, written to disk). It never
  uploads. Archive only from main (RELEASE-IDENTIFIERS.md, "Archive only from main"): the build number rises along main,
  but two branches made from one commit reach the same numbers. An `<out dir>` is read from the directory it's run
  from, and must be outside the checkout. The bundle ID and team come from `VOLT_STORE_BUNDLE_ID` and
  `VOLT_STORE_TEAM`; while those are empty it archives with the development ones and doesn't export. `--unsigned`
  makes a dry run with no team; `--allow-provisioning` lets Xcode create or renew certificates and profiles on the
  Apple account signed into Xcode (the owner's call; off by default).
  ```sh
  ios/Tools/archive.sh --unsigned             # a dry run: ios/App/build/release/<version>-<build>/Volt.xcarchive
  ios/Tools/archive.sh                        # with VOLT_STORE_BUNDLE_ID and VOLT_STORE_TEAM set: archive and .ipa
  ```
- **Launch screen:** Android's launch window colour, `volt_bg` #111211, in light and dark appearance alike (Android's
  launch theme is always dark), from the asset `LaunchBackground` (`UILaunchScreen`).
- **Time Sensitive notifications:** the battery alarm asks for `.timeSensitive`, which needs the
  `com.apple.developer.usernotifications.time-sensitive` entitlement, and only a paid team's profile carries it.
  `VOLT_TIME_SENSITIVE_ALERTS = YES` in `App/Config/Volt.xcconfig` signs with `Sources/Volt-TimeSensitive.entitlements`
  (the plain entitlements plus that key) once the App ID has the capability; it's `NO` until then.

## Parity kit

`tests/ParityExport.java` runs Volt's Java over the repository's own fixtures and vectors (ProtocolTest's frames,
TelemetryTest's battery fixture, the test owner identity) and seeded random inputs, and writes what the Java computes
to `Parity/*.json`. Numbers are stored as the hex of their IEEE 754 bits, so the comparison is exact. The files and their exporters are listed in
`tests/parity-exports.tsv`, one line per file, sorted: a new exporter adds a line there (and nothing in `tests/run.sh`
or `ParityExport.main`), so exporters added in parallel don't conflict.

| File | Cases |
| --- | --- |
| `frames-v1.json` | Outbound frames (reads, lock, owner check), frames Java refuses, owner-check challenge replies (AES and XOR, all five keys), inbound parsing, the stream decoder chunk by chunk |
| `readings-v1.json` | The readings catalogue, the readings that change after every reply in 13 scenarios (477 replies, 360 of them seeded random), driving-mode names, number formatting |
| `controls-v1.json` | From `tests/ParityExportControls.java`: the catalogue and its builders, `validPayload` over every short payload, 1124 descriptors (every official-app and named model ID by region, firmware and identity) with their facts and rules, decisions and admissions with boundary values and frame bytes, the write gate by origin, `ScooterPowerState`, `KeepOnCharging`, the line-up and the simulator's models |
| `models-v1.json` | The advertised model ID, and the model layer for serial and model ID combinations |
| `controls-ui-v1.json` | `ControlsPages` (every page's rows, cards, links and Lab entries, `pageOf`) and the rows each of 53 models offers by MainActivity's rules (`tests/ParityExportControlsUi.java`) |
| `data-tabs-v1.json` | Data's tabs (`tests/ParityExportDataTabs.java`): `StatsFavouriteOrder` over 8 tables (resolve, 76 moves, encode), the chart windows and their words, unit symbols, the simulation's parked chart previews (960 values), `ChartScale` on a relative axis for 66 synthetic series, the Overview's range headline (33) and words, and Diagnostics' payload block with the commands it hides |
| `connection-v1.json` | `WorkReasons` over all 64 reason combinations with every answer, the ten-second background deadline, and the Background connection switch's key, default and English (`tests/ParityExportConnection.java`) |
| `app-v1.json` | Model names and drive-mode name tables for serial and model ID combinations, typed owner keys, the simulator's serial region (`tests/ParityExportApp.java`) |
| `rides-v1.json` | `tests/ParityExportRides.java`: PowerSign sequences; the live range over LiveRangeScenarios' rides and hand-made edges (compared within 1e-9 relative: it uses `exp`); the learned range over LearnedRangeEstimateTest's fixtures; 59 rides' summaries, evidence and shown text from their journal rows; 60 short rides through the keep rule; six rides' chart series (preview and full); the automatic ends; the riding totals across midnight, week, month and DST edges; the ladder and the averages |
| `text-v1.json` | From `tests/ParityExportText.java`: Java's `T` in all eleven languages (Android's folders, the folder's plural rules, the English fallback) for every formatted key and every plural at ten quantities, with distinct arguments (21,000+ cases); a SHA-256 per plain key over its text in every language (`plainKeys`, one line per key, so pull requests adding different strings don't collide); `ScooterReadingLabels` (full, short, compact) for every Telemetry reading and group in every language. See "Text". |
| `rides-recorder-v1.json` | `tests/ParityExportRideRecorder.java`: Java's `Double.toString` and `Double.valueOf` (about 16,000 numbers; 1e16 to 1e24 left out, where JDK 17 and 19+ print differently), the UTC stamp, CSV quoting and reading; 13 scripts through a real `RideStore` (samples, gaps, every stop reason, the short-ride rule with `RideHold`'s Undo and purge, rename, notes, delete, crashes with torn tails), whose journals Swift must write byte for byte and read into the same summaries; damaged journals and recovery; `AutoStartPolicy` (40 sequences, 6,000 steps) |
| `rides-summary-v1.json` | `tests/ParityExportRideSummary.java`: `RideSummaryStore`'s entry files (`no_backup/rides-index/<id>.sum`) for 5 synthetic rides (short, long, gaps, switch-off, unfinished), with the analysis version and format number; Swift reads Java's entries into the same summaries and previews without a replay, writes the same bytes before compression, and never serves the unfinished ride |
| `charging-v1.json` | From `tests/ParityExportCharging.java`: the charging layers' functions over grids (with `StockPackParity`'s cases), learned curves (synthetic evidence, and the committed owner charges through the production store) with their queries, 43 charges (33,483 readings) run frame by frame through the observers and the estimate (the committed owner charges, `StockVoltageReplayTrace`'s, synthetic ones), charge alert and measuring-window runs, and `FinishingCurve.from` over 87 finish recordings (valid, each rule broken, seeded damage). Its numbers are Java's `Double.toString`, which round-trips exactly. |
| `charging-views-v1.json` | From `tests/ParityExportChargingViews.java`: the charging screens' logic. Ten saved recordings (journals from `ChargeSessionStore` and by hand, as `ChargeEstimateHistoryTest` writes them) through `ChargeEstimateHistory`, `ChargeChartData` and `ChargeHistoryBars.of`; 24 learned summaries (by hand, the jump's, odd minutes, seeded, and learned through the store) through `LearnedCurveChart` and its words; the history bars, the trace line's ladder, the time tile's switch and touch scripts; `ChargingFit`'s plans at every slot height where the plan's decision changes (both sides) over densities, text sizes and line forms; `ChargePictureFit` slots and rules, the shade, the pictures' placement, the track; the pill; `ChargeBarDrag`'s rules, 700 gate states, touch and commit scripts; Live charging's cards, rules and scripted charges; nine `ChargeEvidence` runs (its file's length and CRC after every step, every byte at the end); the wire's path, pulses, schedule and comets. Values through `log10`, `pow`, `hypot`, `exp`, `log` or `cos` are written as text to nine digits ("e", compared within 1e-8 relative; "g" for floats, 1e-6), so the file is the same from either platform's JDK; everything else is exact (bits). |
| `prefs-v1.json` | From `tests/ParityExportPrefs.java`: every `BackupRegistry` rule from the running Java, its categories and namespaces, the defaults Android's read sites give each key (a scan of `src/`, constants resolved) and, for keys read through a function, what a missing key reads as; `Rule.matches`, `profile`, `rename`, `BackupRegistry.rule` and the text size bound. A new or changed Android setting fails `PrefsParityTests` until `PrefsRegistry` follows it. |
| `charge-recorder-v1.json` | From `tests/ParityExportChargeRecorder.java`: `ChargeSessionStore` recording runs (five generated charges, the store's spike, gap, pause and relabel sequences, automatic recordings kept and discarded) whose journals Swift must write byte for byte; 42 journals (those, plus damaged and edge variants) read back to the same facts line, evidence, usable steps and gauge charge; four folders through recovery, rotation by count and budget, compression (each gzip file compared by SHA-256), history, export (SHA-256) and the learning snapshot with every curve's summary and queries; `ChargeAutoRecordPolicy`, `ChargeRecoveryPolicy`, `ChargeInvite`, `ChargeEstimateTip` and `RecordChargerHint`. All exact. Java's own check of this file skips only the compressed files' bytes (`gzipSha256`, `gzip`), which depend on the JDK's zlib build; the Swift tests compare them against the Mac JDK's. |
| `capacity-v1.json` | From `tests/ParityExportCapacity.java`: Usable ride energy (`BatteryCapacityEstimate`) over `BatteryCapacityEstimateTest`'s synthetic rides, recorded through a real `RideStore` (41 cases over 33 distinct journals, each kept once): Swift replays each journal and its 600-point trend and must get Java's whole `Result`; plus `studentT90` and the short reasons. Exact, except the 90% ranges (through `sqrt`), within 1e-9 relative. |
| `backup-v1.json` | From `tests/ParityExportBackup.java`: synthetic files of every kind `BackupArchive.stage` accepts, written by Android's own writers over `BackupTestStore.rich` (complete and partial category backups, the older full backup, `.voltrides`, layout and owner files), refused copies (a wrong password, flips in each part of a sealed file, cut short, trailing bytes, damaged ride files, malformed JSON) and 36 crafted archives (path escapes, repeats, every manifest rule), each with everything Java's staging returns down to each staged file's SHA-256, or its refusal; the record key for ten passwords (ASCII, accented as one character and as letter + mark, emoji, 1,024 units, too short, too long) and the sealed records over a fixed header; settings encoded byte for byte and 872 damaged encodings. The files are pinned (an encrypted file's salt is random): Java re-stages the committed bytes on every check. Names that differ only in case are listed without Java's answer, which depends on the file system. |
| `backup-planner-v1.json` | From `tests/ParityExportBackupPlanner.java`: the restore golden's pinned phone and complete backup, with seven phone variants (as pinned, fresh, an owner key the backup lacks with and without a saved backup of it, a made key, the backup's own key, two scooters sharing one key). For each: `inventory` and `hasData`, then 30 plan requests (all categories and subsets, Add and Replace everything, Java's suggested mapping and the rider's own: skip, two scooters onto one, missing, unknown and unaddable targets) with Java's destinations and plan in every field, or its refusal in Android's words; for a plan, the staged journals after re-association and the store after applying it. Staging's findings come with the staged folder, so Swift builds the same Prepared without backup encryption. Also the made-key, odometer and maintenance record merges case by case. |
| `backup-restore-v1.json` | From `tests/ParityExportBackupPlan.java`: a synthetic phone (`BackupTestStore`) and a staged complete backup, restored by Android's `BackupTransaction` as Add and as Replace everything, and a `.voltrides` restore with a re-associated scooter. For each: Java's plan, the boundaries in order, the phone's whole content before and after (every file's SHA-256 and the encoded settings), and at every boundary and settings commit the folder Java's restore leaves when the process dies there, with whether recovery rolled back. Swift applies the same plans, dies at the same boundaries (its folders must equal Java's), recovers its own and Java's folders, and ends where Java ends. Stage names are normalised and file identities written as `path:<path>`; the reader fills in its own. |

A charging value that passes through `log`, `exp` or `pow` may differ from the JDK's in the last bit, so those are
compared within 1e-9 relative (the tests say which, and count them); every other number matches bit for bit.

`tests/run.sh` checks that the files still match the Java and fails if they don't. Two exceptions, `rides-v1.json` and `charging-v1.json` (`ParityExport.TOLERANT`): there the check lets a finite number differ from the committed one by up to 1e-9 relative, because their live-range, chart-scale and charging values go through `exp`, `log10` and `pow`, which the JDK computes with each platform's own math library (the CI's Linux and a Mac differ in the last bits). This applies to every number in those files, not only those; `charging-v1.json` is compared token by token, a frame line's numbers apart. A NaN or an infinity must keep its exact bits, and all other text in the file must match byte for byte. On the Swift side, only the live range, chart scales and the charging values above are compared with that tolerance; every other value is compared exactly. After a deliberate change to the
Java behind them, run `bash tests/parity-export.sh`, port the change to VoltKit, and commit both together.

## Text

Every word the app shows comes from one catalog, `VoltKit/Sources/VoltKit/Text/Volt.xcstrings.json`, keyed by Android's
string names, in all eleven of Volt's languages. `tools/l10n/gen_ios_catalog.py` generates it from Android's
`res/values*/strings*.xml` and the iPhone-only English in `ios/Text/strings_ios.xml` (same XML format and rules as
Android's; keys start with `ios_`). Never edit the catalog by hand: change the XML and run `bash tests/parity-export.sh`
(or `python3 tools/l10n/gen_ios_catalog.py --write`), which also rewrites `Parity/text-v1.json`. `tests/run.sh` and the
iOS workflow fail when either is out of date.

- **Format:** an Apple String Catalog (`.xcstrings`, JSON), Apple's one file for all languages, with plural variations
  by CLDR category and numbered arguments. Android's `%N$s` becomes `%N$@`, `%N$d` becomes `%N$lld`, `%%` stays; a key
  Android shows as written (no `%` in its English, or `formatted="false"`) has every `%` doubled. Argument numbers never
  change, so each translation keeps its own order. A language folder that lacks a key leaves it out (`pt-BR` first
  falls back to `pt-PT`'s `values-pt`, as Android does). It is stored as `.xcstrings.json` and copied into VoltKit's
  bundle as is: Xcode's String Catalog compiler would refuse its plurals, whose count is a separate quantity as on
  Android, not a format argument (rename it to `.xcstrings` to open it in Xcode's editor).
- **Rendering:** `TextCatalog.string(key, args...)` and `TextCatalog.plural(key, quantity, args...)`, as Android's
  `T.render` and `T.renderPlural`: the shown language's text, else English; a plural's item by the CLDR rules of the
  language whose text is shown ("other" when that item is missing); numbers as plain ASCII digits. `TextCatalog`
  renders itself rather than through `Bundle.localizedString`, so the text is Java's to the byte and the app never
  follows the phone's language on its own. The plural rules are also checked against Apple's own CLDR data.
- **Languages:** Android's eleven are switched on (`TextCatalog.enabledLanguages`, the same list as Android's
  `res/xml/locales_config.xml`), and both Info.plists declare them (`CFBundleLocalizations`, checked by
  `gen_ios_catalog.py`), so iOS Settings' per-app Language page offers them; System default follows it. The app reads
  English and the shown language from the catalog, another one when first asked for. Numbers go through `Fmt`
  (`Text/Fmt.swift`, Java's `Fmt`): Locale.US's ASCII while English is shown, the language's separators otherwise.
  The permission prompts come from `ios_permission_` keys (`App/Sources/InfoPlist.xcstrings`, generated), the widget
  gallery's words from `Live/Extension/Widgets.xcstrings` (generated); an iPhone-only key a language lacks shows English.
- **The iPhone-only keys' translations** live in `ios/Text/values-<qual>/strings_ios.xml`, the same folders as
  Android's `res/values-<qual>/` (`values-pt` is pt-PT, `values-pt-rBR` pt-BR, which falls back to `values-pt` for a key
  it lacks, as on Android). The translation council writes them (`l10n/README.md`, "The iPhone-only area": the area
  `ios`, `merge.py`), never by hand; a key no folder has stays English. `ParityExportText` reads the same folders, so
  `Parity/text-v1.json` covers them.
- **The app's constants** (`App/Sources/Strings.swift`'s `L`, `ControlsText`, `ChargingText`, `UnitWords`, `RideWords`)
  keep their names and read from the catalog, so views don't change. Reading names come from `ScooterReadingLabels`
  (Android's tables).
- **The English check:** `tools/l10n/ios_english_check.py` flags English-looking literals in the app's and VoltKit's
  Swift outside the catalog. `ios/Text/english-baseline.tsv` lists what is left per file and why (mostly English data
  and diagnostics that Android keeps in English too); a count may only go down.

## volt-probe

A Mac command-line tool that opens a read-only session with a scooter and prints its readings, to prove the port on
Apple's Bluetooth stack before there is an app.

```sh
swift build -c release --product volt-probe
"$(swift build -c release --show-bin-path)/volt-probe" --mac AA:BB:CC:DD:EE:FF --seconds 60
```

- **The owner key** is read as one line from standard input, or from a hidden prompt when standard input is a terminal:
  exactly 12 hex characters, as Volt stores it. It is never an argument, and it is never printed, logged or written to
  disk.
- **Read-only by construction.** The session can only build three kinds of frame: the owner check, its challenge reply
  and read requests. Every write is also checked twice at the radio boundary against an allow-list of exactly those:
  0x30, 0x31 and the reads 0x70–0x76, 0x79 and 0x7B. No lock or unlock, no setting, speed or riding-mode command, no
  PIN read, no release.
- **Only the scooter you name gets the key.** The owner check binds a reset scooter to whatever key it is offered, so
  the key goes only to the scooter named by `--mac` (recommended: the address its advertisement carries, either byte
  order), `--peripheral` or `--name` (refused when several scooters share the name), or to the strongest one after
  you confirm it.
- `--serial` stops the session unless the scooter's serial matches. `--help` lists every option.

**First hardware run (Dec 2 2026, a UT5 MAX on its charger):** the owner check passed with no challenge
(`challenge_free`). All nine reads answered OK (0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7B), the
scooter's 0x90 and 0x92 reports arrived, and 60 s of polling ended in a clean close with no allow-list refusals. An
earlier attempt by `--name` refused safely because the scooter's advertised name had changed.

## Credits

No code has been copied into `ios/` from another project.
