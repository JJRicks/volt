#!/bin/bash
# Volt for iPhone: the build number (CFBundleVersion) of the app and of its widget extension, written into each one's
# built Info.plist at every build (project.yml; both bundles must carry the same number). App Store Connect refuses a
# build number it has already seen, so the number rises with every later commit, with no Apple account and no counter
# file to keep:
#
#     CFBundleVersion = Android's versionCode × 100000 + the commits since the commit that set that versionCode
#
# e.g. 6700123 is the 123rd commit after versionCode 67. Any later commit reaches every commit an earlier one does, plus
# itself, so its count is higher; a versionCode bump (RELEASING.md: versionCode only rises) starts the count again under
# a higher multiple. "The commits since" are `git rev-list --count <bump>..HEAD`, merged branches' commits included.
# Read from AndroidManifest.xml and the git history (ios/README.md, "Build number"; tests: BuildNumberScriptTests).
#
# A release build (VOLT_RELEASE=1, as version-name.sh) refuses what it can't count: no git checkout of its own, a
# shallow clone, a versionCode it can't find or that no commit set. A development build falls back instead: versionCode
# × 100000 outside a checkout, the shallow history's count in a shallow clone, and with no manifest at all it leaves the
# project's placeholder (CURRENT_PROJECT_VERSION). "--print" prints the number (or nothing) instead of writing it.
set -u
root="$(cd "${SRCROOT}/../.." && pwd)"
release=""
case "${VOLT_RELEASE:-}" in
    1) release=1 ;;
    ''|0) ;;
    *) echo "error: VOLT_RELEASE must be 1 (release build) or unset; got: $VOLT_RELEASE" >&2; exit 1 ;;
esac
refuse() {
    if [ -n "$release" ]; then echo "error: build number: $1; a release build needs a full clone of Volt's repository" >&2; exit 1; fi
    echo "warning: build number: $1" >&2
}

code=""
[ -f "$root/AndroidManifest.xml" ] \
    && code="$(sed -n 's/.*android:versionCode="\([0-9]\{1,5\}\)".*/\1/p' "$root/AndroidManifest.xml" | head -n 1)"
number=""
if [ -z "$code" ]; then
    refuse "no android:versionCode in AndroidManifest.xml; keeping the project's placeholder"
else
    count=0
    if top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" && [ "$top" -ef "$root" ] \
            && git -C "$root" rev-parse -q --verify HEAD >/dev/null 2>&1; then
        [ "$(git -C "$root" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
            || refuse "a shallow clone counts only the commits it has"
        # The newest commit (by ancestry, not date) that added or removed this versionCode's text: the bump.
        bump="$(git -C "$root" log --topo-order --format=%H -S"android:versionCode=\"$code\"" HEAD -- AndroidManifest.xml 2>/dev/null | head -n 1)"
        if [ -z "$bump" ]; then
            refuse "no commit sets versionCode $code; counting from 0"
        elif ! count="$(git -C "$root" rev-list --count "$bump..HEAD" 2>/dev/null)" || ! [[ "$count" =~ ^[0-9]+$ ]]; then
            count=0
            refuse "git couldn't count the commits since $bump; counting from 0"
        fi
    else
        refuse "not Volt's own git checkout; counting from 0"
    fi
    if [ "$count" -ge 100000 ]; then
        echo "error: build number: $count commits since versionCode $code's bump; raise versionCode (RELEASING.md)" >&2
        exit 1
    fi
    number=$((10#$code * 100000 + count))
fi

if [ "${1:-}" = "--print" ]; then echo "$number"; exit 0; fi
[ -n "$number" ] || exit 0
plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $number" "$plist"
echo "Build number: $number"
