#!/bin/bash
# Volt for iPhone: the scooter pictures the app bundles (Home's battery card, the welcome screen, the widgets and the
# charging pictures), by flavour (store-art/README.md):
#   VOLT_STORE_ART=1  the App Store flavour: our own drawings, store-art/res/drawable-nodpi. No NAVEE photo is copied.
#   VOLT_STORE_ART=0  (or unset) the dev and GitHub builds: the photos Android bundles, res/drawable-nodpi.
# Both folders hold the same 57 file names at the same pixel sizes (StoreArtScriptTests), so the app reads either set
# by the same names. Every picture either set could have left in the bundle is removed first, so switching flavours in
# one build folder never mixes them. The built Info.plist then says which set it holds (VoltScooterArt: photos or
# drawings), and the app picks the geometry measured on that set (ScooterArt).
#
# Xcode runs it as the Volt target's "Scooter pictures" build phase. For tests: scooter-art.sh --dest DIR [--plist FILE].
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../../.." && pwd)"
photos="$root/res/drawable-nodpi"
drawings="$root/store-art/res/drawable-nodpi"

dest=""
plist=""
if [ -n "${TARGET_BUILD_DIR:-}" ] && [ -n "${UNLOCALIZED_RESOURCES_FOLDER_PATH:-}" ]; then
    dest="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"
    plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
fi
while [ $# -gt 0 ]; do
    case "$1" in
        --dest) dest="$2"; shift 2 ;;
        --plist) plist="$2"; shift 2 ;;
        *) echo "error: scooter-art.sh: unknown argument $1" >&2; exit 2 ;;
    esac
done
[ -n "$dest" ] || { echo "error: scooter-art.sh: no destination (run it from Xcode, or give --dest DIR)" >&2; exit 2; }

case "${VOLT_STORE_ART:-0}" in
    1) src="$drawings"; set_name="drawings" ;;
    0 | "") src="$photos"; set_name="photos" ;;
    *) echo "error: VOLT_STORE_ART must be 0 (photos) or 1 (the store flavour's drawings), not '${VOLT_STORE_ART}'" >&2; exit 1 ;;
esac

shopt -s nullglob
sources=("$src"/*.webp)
[ ${#sources[@]} -gt 0 ] || { echo "error: scooter-art.sh: no pictures in $src" >&2; exit 1; }
for f in "$photos"/*.webp "$drawings"/*.webp; do
    rm -f "$dest/$(basename "$f")"
done
cp "${sources[@]}" "$dest/"

# The store flavour must hold no photo: every copied file differs from the photo of its own name.
if [ "$set_name" = drawings ]; then
    for f in "${sources[@]}"; do
        n="$(basename "$f")"
        if [ -f "$photos/$n" ] && cmp -s "$dest/$n" "$photos/$n"; then
            echo "error: scooter-art.sh: store-art's $n is the NAVEE photo" >&2
            exit 1
        fi
    done
fi

if [ -n "$plist" ]; then
    /usr/libexec/PlistBuddy -c "Set :VoltScooterArt $set_name" "$plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :VoltScooterArt string $set_name" "$plist"
fi
echo "scooter-art: ${#sources[@]} pictures ($set_name) into $dest"
