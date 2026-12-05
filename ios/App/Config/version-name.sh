#!/bin/bash
# Volt for iPhone: the version About and the Settings footer show (voltVersionName in the built Info.plist), in the form
# of Android's versionName (build.sh's navee_version_name). A release build (VOLT_RELEASE=1) is MARKETING_VERSION
# exactly, and is refused with uncommitted changes. Any other build is a development build of that version with its
# commit, "0.1.0-dev+abc1234", plus "-dirty" when the checkout has changes; outside Volt's own git checkout (a source
# archive, even one unpacked inside another repository) it is "0.1.0-dev". Run by Xcode after the app's other build
# steps (project.yml). "--print" prints the name instead of writing it (tests: VersionNameScriptTests).
#
# "Changes", as Android's navee_build_changes: anything git status sees, untracked files included whatever
# status.showUntrackedFiles says, and every file the app is built from that isn't HEAD's own copy, so ignore files and
# index flags (assume-unchanged, skip-worktree) can't hide one. A failed check counts as dirty.
set -u
root="$(cd "${SRCROOT}/../.." && pwd)"
version="${MARKETING_VERSION}"
if ! [[ "$version" =~ ^[0-9]{1,4}(\.[0-9]{1,4}){1,3}$ ]]; then
    echo "error: MARKETING_VERSION must be numeric, like 1.11.1; the build adds any dev marker (got: $version)" >&2
    exit 1
fi

# The app's build inputs (project.yml and Package.swift): the app's and the extension's sources and settings, VoltKit's
# sources and the package, the release notes, and the resources taken from the Android tree.
INPUTS="ios/App/Sources ios/App/Live ios/App/Config ios/App/project.yml ios/Package.swift ios/VoltKit/Sources ios/RELEASE-NOTES.md
res/font/saira_regular.ttf res/font/saira_medium.ttf res/font/saira_semibold.ttf res/font/saira_bold.ttf res/drawable-nodpi
licenses/Saira-OFL.txt"

# The input files in the working tree, one per line, sorted: every file git knows there plus every other file, ignored ones
# included (ls-files --others without excludes), named as git names them, so a name macOS stores decomposed reads as
# ls-tree gives it. Read NUL-separated (-z), so no name is quoted: a quoted one (a directory named with a '"') would slip
# past the filters. Left out: .DS_Store anywhere (never built) and Config/Local.xcconfig, the developer's own signing
# settings (ignored, never committed; as Android's signing key lives outside the tree). A name with a line break can't
# be listed this way: a failed check.
input_paths() {
    # shellcheck disable=SC2086
    (set -o pipefail
     git -C "$root" -c core.quotePath=false ls-files -z --cached --others -- $INPUTS | while IFS= read -r -d '' p; do
         case "$p" in *$'\n'*) exit 1 ;; esac
         [ "${p##*/}" = .DS_Store ] && continue
         [ "$p" = ios/App/Config/Local.xcconfig ] && continue
         printf '%s\n' "$p"
     done | LC_ALL=C sort -u)
}
# Prints "blob<TAB>path" for each input file as it is in the working tree, sorted. A tracked file that's gone fails the
# hashing: a failed check. So does a case-only rename git can't see (#912 r1 F01): with core.ignorecase, as on macOS,
# ls-files keeps the index's spelling and hash-object finds the renamed file under it, so the old name would read as
# committed; a listed name that isn't on disk as spelled, while one differing only in case is, fails the check.
worktree_inputs() {
    local list
    list="$(input_paths)" || return 1
    [ -n "$list" ] || return 0
    local disk missing
    # shellcheck disable=SC2086
    disk="$(cd "$root" && find $INPUTS \( -type f -o -type l \) -print 2>/dev/null | LC_ALL=C sort -u)"
    missing="$(LC_ALL=C comm -23 <(printf '%s\n' "$list") <(printf '%s\n' "$disk"))"
    if [ -n "$missing" ] && [ -n "$(LC_ALL=C comm -12 <(printf '%s\n' "$missing" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u) \
            <(printf '%s\n' "$disk" | LC_ALL=C tr '[:upper:]' '[:lower:]' | LC_ALL=C sort -u))" ]; then
        return 1
    fi
    local hashes
    hashes="$(printf '%s\n' "$list" | (cd "$root" && git hash-object --stdin-paths 2>/dev/null))" || return 1
    paste <(printf '%s\n' "$hashes") <(printf '%s\n' "$list") | LC_ALL=C sort
}
# The same for HEAD's copies, from ls-tree's plain "<mode> <type> <blob><TAB><path>" records (any git: --format needs
# 2.36), NUL-separated as above. A failed ls-tree fails here, never reads as an empty list.
head_inputs() {
    # shellcheck disable=SC2086
    (set -o pipefail
     git -C "$root" -c core.quotePath=false ls-tree -z -r HEAD -- $INPUTS | while IFS= read -r -d '' record; do
         p="${record#*$'\t'}"
         case "$p" in *$'\n'*) exit 1 ;; esac
         [ "${p##*/}" = .DS_Store ] && continue
         meta="${record%%$'\t'*}"
         printf '%s\t%s\n' "${meta##* }" "$p"
     done | LC_ALL=C sort)
}
# Prints nothing for a clean tree; fails when git can't answer.
changes() {
    local all here there
    all="$(git -C "$root" status --porcelain --untracked-files=all 2>/dev/null)" || return 1
    [ -z "$all" ] || printf '%s\n' "$all"
    here="$(worktree_inputs)" || return 1
    there="$(head_inputs)" || return 1
    [ "$here" = "$there" ] || echo "?? a build input isn't as committed"
}

sha="" dirty=""
if top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null)" && [ "$top" -ef "$root" ] \
        && sha="$(git -C "$root" rev-parse --short=7 HEAD 2>/dev/null)" && [[ "$sha" =~ ^[0-9a-f]{7,12}$ ]]; then
    if ! status="$(changes)" || [ -n "$status" ]; then dirty="-dirty"; fi
else
    sha=""
fi
case "${VOLT_RELEASE:-}" in
    1)
        if [ -n "$dirty" ]; then
            echo "error: VOLT_RELEASE=1 refuses uncommitted, untracked or ignored changes, and build inputs that aren't as committed; commit or remove them first" >&2
            changes >&2 || true
            exit 1
        fi
        name="$version" ;;
    ''|0)
        if [ -n "$sha" ]; then name="$version-dev+$sha$dirty"; else name="$version-dev"; fi ;;
    *)
        echo "error: VOLT_RELEASE must be 1 (release build) or unset; got: $VOLT_RELEASE" >&2
        exit 1 ;;
esac
if [ "${1:-}" = "--print" ]; then echo "$name"; exit 0; fi
plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
/usr/libexec/PlistBuddy -c "Set :voltVersionName $name" "$plist" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :voltVersionName string $name" "$plist"
echo "Version name: $name"
