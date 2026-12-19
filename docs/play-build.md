# The Google Play build

Google Play takes an Android App Bundle (`.aab`), not an APK, and its policies rule out three things the GitHub build has. `VOLT_STORE=play bash build.sh` builds that bundle from the same sources, text and version as the GitHub APK, without them. Without `VOLT_STORE`, `build.sh` builds the GitHub APK exactly as before; the Play build never writes `dist/volt.apk` or its build folder.

| | GitHub APK (default) | Play bundle (`VOLT_STORE=play`) |
| --- | --- | --- |
| Output | `dist/volt.apk` | `dist/volt-play.aab` (`VOLT_AAB_PATH`) |
| Scooter pictures | the NAVEE product photos (`res/drawable-nodpi`) | Volt's own drawings (`store-art/`), same names and sizes |
| Setup's key routes | every route | no Shizuku capture and no computer helper (below) |
| Updates | the GitHub update check, manual and automatic | "Check for updates" opens Volt's Play page; no automatic check |
| Signed with | the APK's key (`NAVEE_SIGNING_*` or the local key) | the Play upload key (`VOLT_UPLOAD_*`) |

## What it leaves out, and why

- **Shizuku key capture.** Play's Device and Network Abuse policy forbids apps that get around Android's sandbox to read other apps. The bundle has no Shizuku setup screen, no `moe.shizuku` permission, no `rikka.shizuku.ShizukuProvider`, no `<queries>` (Shizuku's manager and the NAVEE app; only the capture helper reads the NAVEE app's entry), and no Shizuku or AndroidX-annotation classes in its dex, nor their licence texts. Setup's computer-helper route (`setup/capture-owner.py`) goes with it. Setup still offers every other way in: a backup (Restore), an owner file, a key typed in (the pairing website's included), "Use your NAVEE account number", the Chrome and USB route, and a new owner key for a reset scooter (`SetupWays.offered(PLAY)`). A route a GitHub build saved before the Play build was installed over it reads as the Chrome and USB route (`SetupWays.offeredRoute`).
- **Self-update.** Play forbids an app updating itself other than through Play. The automatic GitHub check, its switch, its search entry and its job service are gone; "Check for updates" opens `market://details?id=com.jjricks.volt`, or `https://play.google.com/store/apps/details?id=com.jjricks.volt` without the Play Store app (`StoreBuild.PLAY_PAGES`). So is `ACCESS_NETWORK_STATE`, which only the job's network constraint used.
- **The product photos.** Permission to redistribute them isn't established ([public release](public-release.md)). The bundle carries the drawings, as the iPhone's store build does; three folded drawings stand a pixel or three off their photos' tyre rows, and the Play build uses the drawings' rows (`ChargeFolded.forKey(key, true)`).

The Play build adds no text: every string it shows is one the GitHub build has.

## How it's built

`build.sh`'s `navee_build_play` runs the GitHub build's steps with these differences. `tools/play/play_build.py` does the Play-only parts and refuses rather than guess:

1. **Manifest** (`manifest`): the GitHub manifest less the entries above. Each must be there exactly once, a new `<queries>` entry needs a decision, and nothing naming Shizuku may be left.
2. **Resources** (`res`): `res/` with every photo replaced by its drawing. Every photo needs a drawing and the other way round, and no file in the result may be a photo, under any name.
3. **Assets** (`assets`): the licence texts of the libraries left out are removed.
4. **Code** (`store-build`, `classes`): `src/com/jjricks/volt/StoreBuild.java` is replaced by a copy with `PLAY = true`. Every Play difference in the code is a test of that compile-time constant, so javac leaves the other side out. The bundle then drops the Shizuku capture classes (`DROPPED`), checks that no kept class names one of them or the Shizuku library, and checks that "Check for updates" (`MoreScreen.checkForUpdates`) and the job's start-up (`UpdateCheckJob.sync`) can't reach the GitHub check. d8 gets the kept classes only, without the Shizuku jars, and `module` refuses a dex that still holds Shizuku's package name (`moe.shizuku`, `rikka.shizuku`). The setup page's "get the source" link opens the repository rather than the APK downloads.
5. **Bundle**: aapt2 links the resources in the bundle's protobuf format. The same resources are converted back to the APK format for the GitHub APK's checks: the English is the catalog's (G3), and no pseudo-locale or English-overriding configuration ships. `module` lays out the base module (`manifest/`, `dex/`, `res/`, `resources.pb`, `assets/`), bundletool's `build-bundle` makes the bundle with `tools/play/BundleConfig.json`, and jarsigner signs it with the upload key. Then `jarsigner -verify` and `bundletool validate` check it.

`BundleConfig.json` turns off Play's language splits. Volt has its own language picker, so every install keeps every language: a phone set to Spanish can still switch Volt to German.

`versionCode` and `versionName` come from `AndroidManifest.xml`, as for the APK. GitHub and Play releases share one sequence, so the same release has the same `versionCode` in both, and a newer one is higher in both. Without `VOLT_RELEASE=1` the bundle's `versionName` carries the dev marker (`2.0.9-dev+abc1234`); Play shows it, so upload only `VOLT_RELEASE=1` bundles.

## Build it

It needs everything the APK needs (docs/building.md), plus aapt2 from build-tools 36.1.0, the JDK's jarsigner, and bundletool. **bundletool 1.18.3** (Apache-2.0) is pinned by its SHA-256, `a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29`. Fetch it once, with the Shizuku jars, which the Play build still compiles against:

```sh
python3 setup/shizuku-dependencies.py --fetch
python3 setup/bundletool.py --fetch
```

Then build with the upload key:

```sh
export VOLT_UPLOAD_KEYSTORE=/path/to/upload.p12 VOLT_UPLOAD_ALIAS=upload
read -rs VOLT_UPLOAD_PASSWORD && export VOLT_UPLOAD_PASSWORD
VOLT_STORE=play bash build.sh
```

| Variable | Meaning |
| --- | --- |
| `VOLT_STORE` | `play` for the bundle; unset or empty for the GitHub APK. Anything else is refused. |
| `VOLT_AAB_PATH` | the bundle's path; default `dist/volt-play.aab` |
| `VOLT_UPLOAD_KEYSTORE`, `VOLT_UPLOAD_ALIAS`, `VOLT_UPLOAD_PASSWORD` | the upload key, all three required; the keystore and key share the password |
| `VOLT_RELEASE=1` | as for the APK: a clean tree and every shipped language fully translated |

`VOLT_STORE`, `VOLT_AAB_PATH` and the three upload settings may also sit in the ignored `local-build.env`; explicit environment values (even empty ones) win. `VOLT_PSEUDO_LOCALES=1` is refused with `VOLT_STORE=play`. The upload key isn't the app signing key: phones get APKs Play signs with the app signing key under Play App Signing. To try a bundle without Play, make a throwaway key the same way and never upload what it signs:

```sh
keytool -genkeypair -alias upload -keyalg RSA -keysize 3072 -validity 365 -dname CN=throwaway \
    -storetype PKCS12 -keystore /tmp/throwaway-upload.p12
```

## Check a bundle

bundletool makes the APKs Play would make, signed with any key you give it (a throwaway one is fine for an emulator):

```sh
java -jar .local/bundletool/bundletool-all-1.18.3.jar validate --bundle=dist/volt-play.aab
java -jar .local/bundletool/bundletool-all-1.18.3.jar build-apks --bundle=dist/volt-play.aab \
    --output=/tmp/volt-play.apks --mode=universal --ks=/tmp/throwaway-upload.p12 --ks-key-alias=upload
java -jar .local/bundletool/bundletool-all-1.18.3.jar build-apks --bundle=dist/volt-play.aab \
    --output=/tmp/volt-play-split.apks --ks=/tmp/throwaway-upload.p12 --ks-key-alias=upload
java -jar .local/bundletool/bundletool-all-1.18.3.jar install-apks --apks=/tmp/volt-play-split.apks \
    --device-id=emulator-5554 --adb="$ANDROID_SDK_ROOT/platform-tools/adb"
```

The universal `.apks` holds `universal.apk`, which installs with `adb install`. Neither one can update a Volt signed with another key. The split set should hold a base APK and no `-xx` language splits.

`tests/play-build-test.py` (run by `tests/run.sh`) tests `play_build.py`'s steps on the real manifest, resources and drawings, and `tests/PlayBuildTest.java` tests the Java side: the flag's default, the Play pages, setup's routes and the drawings' tyre rows.
