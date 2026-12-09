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

# The app's build inputs (project.yml and Package.swift): the app's and the extension's sources and settings, its
# privacy manifest and asset catalog, VoltKit's sources and the package, the release notes, and the resources taken from
# the Android tree; the scooter pictures of both flavours (Config/scooter-art.sh); and AndroidManifest.xml, whose
# versionCode Config/build-number.sh makes the build number from (#1023 F01, #1021 F01). VersionNameScriptTests checks
# that every source folder project.yml gives the app and its extension is here.
INPUTS="ios/App/Sources ios/App/Live ios/App/Config ios/App/Privacy ios/App/Resources ios/App/project.yml ios/Package.swift
ios/VoltKit/Sources ios/RELEASE-NOTES.md res/font/saira_regular.ttf res/font/saira_medium.ttf res/font/saira_semibold.ttf
res/font/saira_bold.ttf res/drawable-nodpi store-art/res/drawable-nodpi licenses/Saira-OFL.txt AndroidManifest.xml"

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
# A relative path as the file system spells it, one component at a time from each directory's own entries (an exact
# match first, else one differing only in case), so a renamed input root reads renamed (#937 F02): find prints a start
# point as it's given, which a case-insensitive file system opens under its old spelling. Fails when it isn't there.
disk_spelling() {
    local cur="" c e exact other
    local IFS=/
    set -f
    for c in $1; do
        exact="" other=""
        while IFS= read -r -d '' e; do
            e="${e##*/}"
            if [ "$e" = "$c" ]; then exact="$e"; elif [ -z "$other" ]; then other="$e"; fi
        done < <(find "${cur:-.}" -mindepth 1 -maxdepth 1 -iname "$c" -print0 2>/dev/null)
        e="${exact:-$other}"
        [ -n "$e" ] || { set +f; return 1; }
        cur="${cur:+$cur/}$e"
    done
    set +f
    printf '%s\n' "$cur"
}
# Every input file on disk as the file system spells it, one per line, sorted (run from the checkout's root).
disk_paths() {
    local r real
    for r in $INPUTS; do
        real="$(disk_spelling "$r")" || continue
        find "$real" \( -type f -o -type l \) -print 2>/dev/null
    done | LC_ALL=C sort -u
}
# The case-only renames git can't see (#912 r1 F01): with core.ignorecase, as on macOS, ls-files keeps the index's
# spelling and hash-object finds the renamed file under it, so the old name would read as committed. Prints
# "<git's name><TAB><the name on disk>" for each listed name that isn't on disk as spelled while one differing only in
# case is. Both sides are compared composed (NFC) and case-folded in full Unicode (#937 F03: rück.webp renamed
# Rück.webp, stored decomposed), so a name macOS keeps decomposed isn't a rename. Without perl's Unicode::Normalize,
# ASCII letters are folded alone, as before.
case_renames() {
    local list="$1" disk
    disk="$(cd "$root" && disk_paths)"
    if perl -MUnicode::Normalize -Mfeature=fc -e 1 2>/dev/null; then
        perl -CSD -MUnicode::Normalize -Mfeature=fc -e '
            my ($listed, $ondisk) = @ARGV;
            my (%disk, %folded);
            open(my $d, "<", $ondisk) or exit 1;
            while (<$d>) { chomp; my $n = NFC($_); $disk{$n} = 1; $folded{fc($n)} //= $_; }
            open(my $l, "<", $listed) or exit 1;
            while (<$l>) {
                chomp; my $n = NFC($_);
                next if $disk{$n};
                my $on = $folded{fc($n)};
                print "$_\t$on\n" if defined $on;
            }' <(printf '%s\n' "$list") <(printf '%s\n' "$disk")
    else
        local p want on
        LC_ALL=C comm -23 <(printf '%s\n' "$list") <(printf '%s\n' "$disk") | while IFS= read -r p; do
            want="$(printf '%s' "$p" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
            # The name goes in through the environment: awk -v would read its backslashes as escapes (#952 F01).
            on="$(printf '%s\n' "$disk" | VOLT_WANT="$want" LC_ALL=C awk 'tolower($0) == ENVIRON["VOLT_WANT"] { print; exit }')"
            [ -z "$on" ] || printf '%s\t%s\n' "$p" "$on"
        done
    fi
}
# Prints "blob<TAB>path" for each input file as it is in the working tree, sorted. A tracked file that's gone fails the
# hashing: a failed check. The names go to hash-object as arguments, NUL-separated, not one per line: --stdin-paths
# drops a trailing carriage return, so a name ending in one was hashed as another (#937 F01).
worktree_inputs() {
    local list="$1"
    [ -n "$list" ] || return 0
    local hashes
    hashes="$(printf '%s\n' "$list" | LC_ALL=C tr '\n' '\0' | (cd "$root" && xargs -0 git hash-object -- 2>/dev/null))" || return 1
    [ "$(printf '%s\n' "$hashes" | wc -l)" -eq "$(printf '%s\n' "$list" | wc -l)" ] || return 1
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
# Prints nothing for a clean tree; fails when git can't answer. A case-only rename names its file and what fixes it: a
# commit can't, as git sees no change (#937 F04).
changes() {
    local all list renamed here there
    all="$(git -C "$root" status --porcelain --untracked-files=all 2>/dev/null)" || return 1
    [ -z "$all" ] || printf '%s\n' "$all"
    list="$(input_paths)" || return 1
    renamed="$(case_renames "$list")" || return 1
    if [ -n "$renamed" ]; then
        printf '%s\n' "$renamed" | while IFS=$'\t' read -r was now; do
            echo "?? $was is renamed $now on disk, by case alone, which git doesn't see: git mv '$was' '$now', or rename it back"
        done
    fi
    here="$(worktree_inputs "$list")" || return 1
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
            echo "error: VOLT_RELEASE=1 refuses uncommitted, untracked or ignored changes, and build inputs that aren't as committed; commit or remove them first (a case-only rename: git mv it, or rename it back)" >&2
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
