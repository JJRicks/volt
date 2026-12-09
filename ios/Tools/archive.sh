#!/bin/bash
# Volt for iPhone: a Release archive for App Store Connect, and its export to an .ipa (ios/README.md, "Releasing").
# Nothing is uploaded: the .ipa goes to App Store Connect by hand (Xcode's Organizer or Transporter).
#
#   - a release build (VOLT_RELEASE=1): version-name.sh makes the version name MARKETING_VERSION exactly and refuses a
#     tree with changes; build-number.sh refuses a shallow clone;
#   - the store flavour, always (VOLT_STORE_ART=1): Volt's own scooter drawings and no NAVEE photo (store-art/README.md).
#     VOLT_STORE_ART set to anything else in the environment is refused, not ignored;
#   - the store identifiers from Config/Volt.xcconfig (VOLT_STORE_BUNDLE_ID, VOLT_STORE_TEAM; Local.xcconfig, the
#     command line's environment or the xcodebuild settings may set them too). While they're empty it archives with the
#     development ones (VOLT_BUNDLE_ID, VOLT_DEV_TEAM), says so, and doesn't export: App Store Connect wouldn't take it;
#   - the dSYMs kept: Volt.xcarchive/dSYMs, and a copy zipped beside it (dSYMs.zip) for crash reports;
#   - the export: Config/ExportOptions.plist (app-store-connect, written to disk) with the team filled in.
#
# Archive only from main, up to date with GitHub. The build number counts the commits since the versionCode bump on the
# branch checked out (Config/build-number.sh), which rises along main; two branches made from the same commit reach the
# same numbers, and App Store Connect refuses the second upload (ios/RELEASE-IDENTIFIERS.md, "Archive only from main").
#
# usage: ios/Tools/archive.sh [--unsigned] [--no-export] [--allow-provisioning] [<out dir>]
#   <out dir>              a new folder, relative to the directory you run this from, outside the checkout: a new
#                          folder inside it would leave the tree unclean, which the release build refuses. Default
#                          ios/App/build/release/<version>-<build number> (ignored by git). Must not exist yet.
#   --unsigned             archive without signing (CODE_SIGNING_ALLOWED=NO), e.g. a dry run with no team; no export
#   --no-export            stop after the archive
#   --allow-provisioning   pass -allowProvisioningUpdates: lets Xcode sign in to the Apple account signed into Xcode
#                          and create or renew certificates and profiles. Off by default; the owner's call.
# JOBS (default 4) caps xcodebuild's jobs. KEEP_DERIVED_DATA=1 keeps <out dir>/DerivedData (removed by default).
set -euo pipefail
unsigned="" export=1 provisioning=() out=""
for arg in "$@"; do
    case "$arg" in
        --unsigned) unsigned=1; export="" ;;
        --no-export) export="" ;;
        --allow-provisioning) provisioning=(-allowProvisioningUpdates) ;;
        -*) echo "archive.sh: unknown option $arg" >&2; exit 2 ;;
        *) [ -z "$out" ] || { echo "archive.sh: one out dir only" >&2; exit 2; }; out="$arg" ;;
    esac
done
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
APP="$ROOT/ios/App"
say() { echo "archive.sh: $*"; }
die() { echo "archive.sh: $*" >&2; exit 1; }

# Whether the folder $1 (one that exists) is the checkout or inside it: its physical path walked up to /, each folder
# compared with the checkout by device and inode, so no symlink, other spelling of its case or firmlink hides it. A
# folder that can't be entered counts as inside.
in_checkout() {
    local d
    d=$(cd -P -- "$1" 2>/dev/null && pwd -P) || return 0
    while :; do
        [ "$d" -ef "$ROOT" ] && return 0
        [ "$d" != / ] || return 1
        d=$(dirname "$d")
    done
}
# <out dir> from the caller's own directory (#1023 F04: it was read after the cd below, from ios/App), refused before
# anything runs when it would be inside the checkout. The default, ios/App/build/release, is ignored by git.
given_out=""
if [ -n "$out" ]; then
    given_out=1
    case "$out" in /*) ;; *) out="$PWD/$out" ;; esac
    { [ ! -e "$out" ] && [ ! -L "$out" ]; } || die "$out exists already"
    near="$out"
    while [ ! -d "$near" ]; do
        case "${near##*/}" in .|..) die "<out dir> has . or .. after a folder that doesn't exist yet: $out" ;; esac
        near=$(dirname "$near")
    done
    ! in_checkout "$near" || die "<out dir> must be outside the checkout ($ROOT), or left out for ios/App/build/release: $out"
fi
# The store flavour, always (#1021): set on xcodebuild's command line below, which no xcconfig or environment overrides.
[ "${VOLT_STORE_ART:-1}" = 1 ] \
    || die "an archive is always the store flavour, VOLT_STORE_ART=1 (store-art/README.md): unset VOLT_STORE_ART," \
           "which is '$VOLT_STORE_ART'"

command -v xcodegen >/dev/null || die "xcodegen is missing (brew install xcodegen)"
[ "$(git -C "$ROOT" rev-parse --is-shallow-repository 2>/dev/null)" = false ] || die "needs a full clone of Volt's repository (not shallow, not an archive)"
cd "$APP"
xcodegen generate --quiet
# A resolved build setting. -showBuildSettings leaves out empty settings and the environment's own variables, so a
# variable set in the environment is taken from there first.
setting() {
    if [ -n "${!1:-}" ]; then echo "${!1}"; return; fi
    awk -v k="$1" '$1 == k && $2 == "=" { sub(/^[^=]*= ?/, ""); print; exit }' <<< "$settings"
}
settings=$(xcodebuild -project Volt.xcodeproj -target Volt -configuration Release -showBuildSettings 2>/dev/null)
version=$(setting MARKETING_VERSION)
bundle=$(setting VOLT_STORE_BUNDLE_ID) team=$(setting VOLT_STORE_TEAM) store=1
if [ -z "$bundle" ] || [ -z "$team" ]; then
    store=""
    bundle=$(setting PRODUCT_BUNDLE_IDENTIFIER) team=$(setting DEVELOPMENT_TEAM)
    say "VOLT_STORE_BUNDLE_ID and VOLT_STORE_TEAM aren't both set: archiving with the development identifiers ($bundle)."
    say "App Store Connect won't take this archive; it isn't exported (ios/RELEASE-IDENTIFIERS.md)."
    export=""
fi
[ -n "$unsigned" ] || [ -n "$team" ] || die "no signing team: set VOLT_STORE_TEAM (or VOLT_DEV_TEAM for a dry run), or pass --unsigned"

# The release checks before the long build: the same scripts the build runs.
name=$(SRCROOT="$APP" MARKETING_VERSION="$version" VOLT_RELEASE=1 /bin/bash "$APP/Config/version-name.sh" --print) \
    || die "the tree isn't releasable (above); commit or remove the changes"
number=$(SRCROOT="$APP" VOLT_RELEASE=1 /bin/bash "$APP/Config/build-number.sh" --print) || die "no build number (above)"
[ -n "$number" ] || die "no build number"
out=${out:-"$APP/build/release/$name-$number"}
[ ! -e "$out" ] || die "$out exists already"
mkdir -p "$out"
out=$(cd -P "$out" && pwd)
# Checked again now it exists, by its physical path (a symlink met on the way can lead back into the checkout).
[ -z "$given_out" ] || ! in_checkout "$out" || die "<out dir> must be outside the checkout ($ROOT): $out"
archive="$out/Volt.xcarchive"
say "Volt $name ($number), $bundle, team ${team:-none}, the store flavour's drawings${unsigned:+, unsigned} -> $out"

signing=()
[ -z "$unsigned" ] || signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
xcodebuild -project Volt.xcodeproj -scheme Volt -configuration Release -destination 'generic/platform=iOS' \
    -archivePath "$archive" -derivedDataPath "$out/DerivedData" -jobs "${JOBS:-4}" ${provisioning[@]+"${provisioning[@]}"} \
    VOLT_RELEASE=1 VOLT_STORE_ART=1 VOLT_BUNDLE_ID="$bundle" VOLT_DEV_TEAM="$team" DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
    ${signing[@]+"${signing[@]}"} archive > "$out/archive.log" 2>&1 \
    || { grep -E 'error:|BUILD FAILED|ARCHIVE FAILED' "$out/archive.log" | head -n 20 >&2; die "the archive failed ($out/archive.log)"; }
[ -n "${KEEP_DERIVED_DATA:-}" ] || rm -rf "$out/DerivedData"

# What went in: one build number in the app and the extension, the release version name, and both dSYMs.
app="$archive/Products/Applications/Volt.app"
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null; }
[ "$(plist "$app" CFBundleVersion)" = "$number" ] || die "the app's CFBundleVersion is $(plist "$app" CFBundleVersion), not $number"
[ "$(plist "$app/PlugIns/VoltLive.appex" CFBundleVersion)" = "$number" ] || die "the widget extension's build number differs"
[ "$(plist "$app" voltVersionName)" = "$name" ] || die "the version name is $(plist "$app" voltVersionName), not $name"
[ "$(plist "$app" CFBundleShortVersionString)" = "$version" ] || die "CFBundleShortVersionString isn't $version"
[ "$(plist "$app" CFBundleIdentifier)" = "$bundle" ] || die "the bundle ID isn't $bundle"
[ "$(plist "$app" voltScooterArt)" = drawings ] || die "the pictures are $(plist "$app" voltScooterArt), not the drawings"
for dsym in Volt.app.dSYM VoltLive.appex.dSYM; do
    [ -d "$archive/dSYMs/$dsym" ] || die "no $dsym in the archive"
done
(cd "$archive" && ditto -c -k --keepParent dSYMs "$out/dSYMs.zip")
say "archived: $archive (dSYMs: $out/dSYMs.zip)"

if [ -z "$export" ]; then
    say "not exported${store:+ (--no-export)}${unsigned:+ (unsigned)}"
    exit 0
fi
cp "$APP/Config/ExportOptions.plist" "$out/ExportOptions.plist"
/usr/libexec/PlistBuddy -c "Set :teamID $team" "$out/ExportOptions.plist"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" -exportOptionsPlist "$out/ExportOptions.plist" \
    ${provisioning[@]+"${provisioning[@]}"} > "$out/export.log" 2>&1 \
    || { grep -E 'error:|EXPORT FAILED' "$out/export.log" | head -n 20 >&2; die "the export failed ($out/export.log)"; }
say "exported: $(ls "$out"/export/*.ipa) (not uploaded)"
