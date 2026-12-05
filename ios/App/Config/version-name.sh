#!/bin/bash
# Volt for iPhone: the version About and the Settings footer show (voltVersionName in the built Info.plist), in the form
# of Android's versionName (build.sh's navee_version_name). A release build (VOLT_RELEASE=1) is MARKETING_VERSION
# exactly, and is refused with uncommitted changes. Any other build is a development build of that version with its
# commit, "0.1.0-dev+abc1234", plus "-dirty" when the checkout has changes git doesn't ignore; outside a Volt git
# checkout (a source archive) it is "0.1.0-dev". Run by Xcode after the app's other build steps (project.yml).
set -u
plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
root="$(cd "${SRCROOT}/../.." && pwd)"
version="${MARKETING_VERSION}"
if ! [[ "$version" =~ ^[0-9]{1,4}(\.[0-9]{1,4}){1,3}$ ]]; then
    echo "error: MARKETING_VERSION must be numeric, like 1.11.1; the build adds any dev marker (got: $version)" >&2
    exit 1
fi
sha="" dirty=""
if top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" && [ "$top" -ef "$root" ] \
        && sha="$(git -C "$root" rev-parse --short=7 HEAD 2>/dev/null)" && [[ "$sha" =~ ^[0-9a-f]{7,12}$ ]]; then
    # A failed status counts as dirty.
    if ! status="$(git -C "$root" status --porcelain 2>/dev/null)" || [ -n "$status" ]; then dirty="-dirty"; fi
else
    sha=""
fi
case "${VOLT_RELEASE:-}" in
    1)
        if [ -n "$dirty" ]; then
            echo "error: VOLT_RELEASE=1 refuses uncommitted or untracked changes; commit or remove them first" >&2
            exit 1
        fi
        name="$version" ;;
    ''|0)
        if [ -n "$sha" ]; then name="$version-dev+$sha$dirty"; else name="$version-dev"; fi ;;
    *)
        echo "error: VOLT_RELEASE must be 1 (release build) or unset; got: $VOLT_RELEASE" >&2
        exit 1 ;;
esac
/usr/libexec/PlistBuddy -c "Set :voltVersionName $name" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :voltVersionName string $name" "$plist"
echo "Version name: $name"
