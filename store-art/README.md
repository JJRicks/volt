# Store art: Volt's own scooter drawings

Every scooter picture Volt bundles in `res/drawable-nodpi` is a NAVEE photo, and permission to redistribute them isn't
established (NOTICE). App store builds bundle these original drawings instead. The GitHub builds keep the photos for now.

- `res/drawable-nodpi/*.webp`: one drawing for each of the 57 photos, with the same file name and pixel size. That covers
  40 main pictures, 15 folded stills and 2 charging pictures. The folder is laid out as an Android resource root, and
  Android's Play bundle (`VOLT_STORE=play bash build.sh`, [docs/play-build.md](../docs/play-build.md)) puts it over `res/`
  with no renames: `tools/play/play_build.py` refuses a photo without a drawing and any photo left in the bundle.
- `svg/*.svg`: the hand-written sources. They hold no photo pixels, no tracing, and no wordmark, logo or model lettering
  (StoreArtScriptTests checks that they have no `<text>`, `<image>` or outside links).
- `tools/measure-geometry.py`: re-measures the charging pictures' placement numbers on both sets (numpy and `dwebp`).

## The iPhone's store flavour

Build with `VOLT_STORE_ART=1`, set in `ios/App/Config/Local.xcconfig` or on the command line
(`xcodebuild … VOLT_STORE_ART=1`). The default is 0, the photos. `ios/Tools/archive.sh`, which makes the App Store
archive, always builds with 1.

- The Volt target's "Scooter pictures" build phase (`ios/App/Config/scooter-art.sh`) copies one set into the app.
  - It first removes anything either set could have left behind, so switching flavours in one build folder never mixes
    them.
  - It refuses a store build that holds a photo under any name: every `.webp` in the app, copied now or left by an
    earlier build, is hashed against every photo and a match compared byte for byte.
  - It writes `voltScooterArt` (`photos` or `drawings`) into the built Info.plist.
- The app reads that mark (`ScooterArt.bundled`) to pick the geometry measured on its set.
  - Three drawings' folded stills stand a pixel or three off the photos' tyre rows: ST3 Pro 471, N65i 350, N65i II 521.
    VoltKit's `ChargeFolded.forKey(_:art:)` carries those rows.
  - The charging pictures hold the photos' numbers within a pixel, so both sets share `ChargeWireModels`.
- Proof:
  - `StoreArtScriptTests` (VoltKit, also on Linux) runs the script both ways and compares every copied file, byte for
    byte, with every photo.
  - `StoreArtBundleTests` (the app's tests) checks the built app itself. Run it on a store build:
    `xcodebuild test … VOLT_STORE_ART=1 -only-testing:VoltTests/StoreArtBundleTests`.

## Changing a drawing

Edit its SVG. Then export it at the photo's exact size with a transparent background as WebP with alpha (`cwebp -q 92
-alpha_q 100 -exact`), and keep the picture where the photo's is. Folded and charging pictures must keep their exact
size, their tyre row and, for the charging pictures, the cable, cells and panel numbers in
`ios/VoltKit/Sources/VoltKit/Charging/ChargingFit.swift`. Run `tools/measure-geometry.py` afterwards. If a folded
drawing's tyre row moves, update `ScooterArt.swift`.
