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
# The count is per branch: two branches made from one commit reach the same numbers, so archive only from main
# (ios/RELEASE-IDENTIFIERS.md, "Archive only from main").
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

# The versionCode attribute: android:versionCode="N" starting its own line, as the manifest has always written it, so
# text quoting it elsewhere (a comment) is neither read as the code nor taken for its bump (#1023 F02). Only that exact
# form, with no space around '=': a commented-out `android:versionCode = "66"` line isn't the attribute (#1033 r1 F01).
attr_sed='s/^[[:space:]]*android:versionCode="\([0-9]\{1,5\}\)".*/\1/p'
attr_ere='^[[:space:]]*android:versionCode="'
# The versionCode at a commit ("" when it has none, or no manifest).
code_at() { git -C "$root" show "$1:AndroidManifest.xml" 2>/dev/null | sed -n "$attr_sed" | head -n 1; }

code=""
[ -f "$root/AndroidManifest.xml" ] && code="$(sed -n "$attr_sed" "$root/AndroidManifest.xml" | head -n 1)"
number=""
if [ -z "$code" ]; then
    refuse "no android:versionCode in AndroidManifest.xml; keeping the project's placeholder"
else
    count=0
    if top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" && [ "$top" -ef "$root" ] \
            && git -C "$root" rev-parse -q --verify HEAD >/dev/null 2>&1; then
        [ "$(git -C "$root" rev-parse --is-shallow-repository 2>/dev/null)" = false ] \
            || refuse "a shallow clone counts only the commits it has"
        # The bump: the newest commit (by ancestry, not date) that set the attribute to this value. -G lists the commits
        # whose diff adds or removes the attribute's line with it; each is confirmed by its own value and its parent's,
        # so an edit that keeps the value (a re-indent, a moved line) isn't one. A root commit has no parent: "".
        bump=""
        while IFS= read -r c; do
            [ "$(code_at "$c")" = "$code" ] && [ "$(code_at "$c^")" != "$code" ] && { bump="$c"; break; }
        done < <(git -C "$root" log --topo-order --format=%H -G"$attr_ere$code\"" HEAD -- AndroidManifest.xml 2>/dev/null)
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
