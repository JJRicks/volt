#!/bin/bash
# Volt for iPhone: the scooter pictures the app bundles (Home's battery card, the welcome screen, the widgets and the
# charging pictures), by flavour (store-art/README.md):
#   VOLT_STORE_ART=1  the App Store flavour: our own drawings, store-art/res/drawable-nodpi. No NAVEE photo is copied,
#                     and the build fails if any picture in the app is one, under any name. ios/Tools/archive.sh always
#                     builds this flavour.
#   VOLT_STORE_ART=0  (or unset) the dev and GitHub builds: the photos Android bundles, res/drawable-nodpi.
# Both folders hold the same 57 file names at the same pixel sizes (StoreArtScriptTests), so the app reads either set
# by the same names. Every picture either set could have left in the bundle is removed first, so switching flavours in
# one build folder never mixes them. The built Info.plist then says which set it holds (voltScooterArt: photos or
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

# The store flavour must hold no photo under any name (#1021 F02): every .webp in the destination, at any depth and in
# any case, copied now or left there by an earlier build, is hashed (cksum's CRC and size) against every photo, and a
# match is compared byte for byte. One that is a photo fails the build.
if [ "$set_name" = drawings ]; then
    all_photos=("$photos"/*.webp)
    sums=()
    for p in ${all_photos[@]+"${all_photos[@]}"}; do sums+=("$(cksum < "$p")"); done
    leaked=0
    if [ ${#sums[@]} -gt 0 ]; then
        while IFS= read -r -d '' f; do
            sum="$(cksum < "$f")"
            for i in "${!sums[@]}"; do
                if [ "${sums[$i]}" = "$sum" ] && cmp -s "$f" "${all_photos[$i]}"; then
                    echo "error: scooter-art.sh: ${f#"$dest"/} is the NAVEE photo $(basename "${all_photos[$i]}");" \
                        "a store build holds none (if an earlier build left it, clean the build folder)" >&2
                    leaked=$((leaked + 1))
                fi
            done
        done < <(find "$dest" \( -type f -o -type l \) -iname '*.webp' -print0)
    fi
    [ "$leaked" -eq 0 ] || exit 1
fi

if [ -n "$plist" ]; then
    /usr/libexec/PlistBuddy -c "Set :voltScooterArt $set_name" "$plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Add :voltScooterArt string $set_name" "$plist"
fi
echo "scooter-art: ${#sources[@]} pictures ($set_name) into $dest"
