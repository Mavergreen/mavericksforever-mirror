#!/bin/sh
# platform: host-agnostic -- CI's Linux runner only (gh, sha256sum, python3), never 10.9
#
# Mirror one observed Mavericks Forever download (bin/products.sh) to this repo. Upstream
# overwrites its one URL in place, so a pinned version is fetchable only from a copy kept the day
# it was seen. Each (download, version, digest) is its own release, tagged
# <short>-<version>-<digest[:12]> (aquatransport-2026.12.08-57c08b150508, mip-2026.11.25-7c5fc4cfb073),
# holding the DMG under its upstream name; a version whose bytes upstream replaces gets a new
# release beside the old one. Nothing is ever deleted or replaced: a tag whose asset has other
# bytes is a failure for a person to look at. The DMG is hashed and uploaded, never opened.
# (Releases filed before 2026-12-13 are Aqua Transport's alone, tagged <version>-<digest[:12]>; they stay.)
#
# Each release also carries its source: <DMG name less .dmg>-source-<commit>.tar.gz, GitHub's
# tarball of P_UPSTREAM at the tip of P_BRANCH when the download was first seen. Upstream tags
# no builds and the binaries carry no stamp, so that is the best match, not a proof; the notes say
# so. The tarball must hold P_SOURCE_HOLDS (its license), or nothing is written.
#
#   mirror.sh SHORT [--first-seen YYYY-MM-DD] [--note TEXT] [--source-commit SHA] OBSERVED.json DMG
#       OBSERVED.json holds exactly one release, as observe.sh writes it; DMG must hash to its
#       digest. A tag that exists with that digest and a source asset is success with nothing
#       fetched or written; one missing either asset gets what it lacks; a new tag is created
#       with both. After any write the release is read back, and anything but that digest on the
#       DMG asset, or no source asset, fails. Needs GH_TOKEN with contents: write on MIRROR_REPO
#       (default Mavergreen/mavericksforever-mirror). --first-seen (default today, UTC), --note
#       and --source-commit (default the branch's tip now) are for a backfill. UPSTREAM_REPO
#       overrides P_UPSTREAM (tests).
#
# gh release create with assets makes a draft, uploads, then publishes, and the tag exists only
# once it is published. A run cut short mid-upload leaves a draft that releases/tags/TAG cannot
# see, so the next run makes its own; the leftover draft is harmless and a person deletes it. The
# mirror's immutable releases refuse any change to a published release, so a published release
# missing an asset (which gh does not leave) fails the upload for a person to look at.
#
# Sourcing this file (MIRROR_LIB=1, with PRODUCTS_SH naming products.sh) defines the functions
# and runs nothing.

# PRODUCTS_SH: where products.sh is when this file is sourced ($0 is then the shell, not this file).
. "${PRODUCTS_SH:-$(cd "$(dirname "$0")" && pwd)/products.sh}"

# mirror_tag SHORT VERSION DIGEST
mirror_tag() {
    printf '%s-%s-%s\n' "$1" "$2" "$(printf '%s' "$3" | cut -c1-12)"
}

mirror_fail() {
    echo "mirror: $*" >&2
    exit 1
}

source_asset() {
    printf '%s%s.tar.gz\n' "$P_SOURCE_PREFIX" "$1"
}

# release_state TAG: print "DIGEST SOURCE": the sha256 of the release's P_DMG and the
# name of its P_SOURCE_PREFIX*.tar.gz, each "-" if it has none; exit 3 if there is no such
# release, 1 on any other failure.
release_state() {
    err=$(mktemp "${TMPDIR:-/tmp}/mirror.XXXXXX") || return 1
    if json=$(gh api "repos/$repo/releases/tags/$1" 2>"$err"); then
        rm -f "$err"
        printf '%s' "$json" | python3 -I -c '
import json, sys
import re
dmg = src = "-"
want, prefix = sys.argv[1], sys.argv[2]
for a in json.load(sys.stdin).get("assets", []):
    n, d = a.get("name") or "", a.get("digest") or ""
    if n == want and d.startswith("sha256:") and len(d) > 7:
        dmg = d[len("sha256:"):]
    elif n == want:
        dmg = "?"
    elif re.fullmatch(re.escape(prefix) + r"[0-9a-f]{40}\.tar\.gz", n):
        src = n
print(dmg, src)
' "$P_DMG" "$P_SOURCE_PREFIX" || return 1
        return 0
    fi
    if grep -q 'HTTP 404' "$err"; then rm -f "$err"; return 3; fi
    cat "$err" >&2
    rm -f "$err"
    return 1
}

# fetch_source DIR: resolve the source commit (--source-commit, else P_BRANCH's tip now), fetch its
# tarball into DIR as source_asset's name, check it holds P_SOURCE_HOLDS, and print its path.
fetch_source() {
    commit=$source_commit
    if [ -z "$commit" ]; then
        commit=$(gh api "repos/$upstream/commits/$P_BRANCH" --jq .sha) ||
            mirror_fail "could not read $upstream $P_BRANCH's tip"
        printf '%s\n' "$commit" | grep -Eq '^[0-9a-f]{40}$' ||
            mirror_fail "$upstream $P_BRANCH's tip '$commit' is not a commit id"
    fi
    out="$1/$(source_asset "$commit")"
    gh api "repos/$upstream/tarball/$commit" > "$out" ||
        mirror_fail "could not fetch $upstream at $commit"
    holds=$(printf '%s' "$P_SOURCE_HOLDS" | sed 's/\./\\./g')
    tar tzf "$out" 2>/dev/null | grep -Eq "^[^/]+/$holds\$" ||
        mirror_fail "$upstream at $commit has no $P_SOURCE_HOLDS: not the source this release needs beside the DMG"
    printf '%s\n' "$out"
}

mirror() {
    observed=$1 dmg=$2
    read_out=$(python3 -I -c '
import json, re, sys
rels = json.load(open(sys.argv[1]))["releases"]
if len(rels) != 1:
    raise SystemExit("want exactly one release")
v, d = rels[0]["version"], rels[0]["digest"]
if not re.fullmatch(r"[0-9]{4}\.[0-9]{2}\.[0-9]{2}", v) or not re.fullmatch(r"[0-9a-f]{64}", d):
    raise SystemExit("bad version or digest")
print(v, d)
' "$observed") || mirror_fail "cannot read one release from $observed"
    version=${read_out% *} digest=${read_out#* }
    [ -f "$dmg" ] || mirror_fail "no DMG at $dmg"
    got=$(sha256sum "$dmg" | cut -d' ' -f1)
    [ "$got" = "$digest" ] || mirror_fail "$dmg has sha256 $got, not the observed $digest"
    tag=$(mirror_tag "$P_SHORT" "$version" "$digest")

    state=$(release_state "$tag"); rc=$?
    have=${state% *} have_src=${state#* }
    work=$(mktemp -d "${TMPDIR:-/tmp}/mirror.XXXXXX") || mirror_fail "no temporary directory"
    trap 'rm -rf "$work"' EXIT
    # gh names an asset after its file, so the upload is always P_DMG.
    if [ "${dmg##*/}" != "$P_DMG" ]; then
        cp "$dmg" "$work/$P_DMG" || mirror_fail "could not copy $dmg"
        dmg=$work/$P_DMG
    fi
    case $rc in
    0)
        [ "$have" != "?" ] ||
            mirror_fail "$repo $tag has a $P_DMG with no digest (an upload cut short?): left as it is for a person to look at"
        [ "$have" = "$digest" ] || [ "$have" = - ] ||
            mirror_fail "$repo $tag holds sha256 $have, not $digest: left as it is for a person to look at"
        if [ "$have" = "$digest" ] && [ "$have_src" != - ]; then
            echo "mirror: $repo $tag already holds $digest and $have_src"
            return 0
        fi
        set --
        [ "$have" = "$digest" ] || set -- "$dmg"
        if [ "$have_src" = - ]; then src=$(fetch_source "$work") || exit 1; set -- "$@" "$src"; fi
        gh release upload "$tag" "$@" --repo "$repo" || mirror_fail "could not upload to $repo $tag" ;;
    3)
        src=$(fetch_source "$work") || exit 1
        commit=${src##*/$P_SOURCE_PREFIX} commit=${commit%.tar.gz}
        notes="$P_DMG ($P_NAME $version), byte-exact as downloaded from $P_URL.

SHA-256: $digest
First seen: $first_seen

$(product_license) $(source_asset "$commit") is the source of https://github.com/$upstream at that commit.
Source: https://github.com/$upstream/tree/$commit
It is the tip of $P_BRANCH when this download was first seen. Upstream tags no builds, so this is the best match, not a proven build commit."
        [ -z "$note" ] || notes="$notes
$note"
        gh release create "$tag" "$dmg" "$src" --repo "$repo" --title "$tag" --notes "$notes" ||
            mirror_fail "could not create $repo $tag" ;;
    *) mirror_fail "could not read $repo $tag" ;;
    esac

    state=$(release_state "$tag") || mirror_fail "could not read $repo $tag back"
    have=${state% *} have_src=${state#* }
    [ "$have" = "$digest" ] || mirror_fail "$repo $tag holds '${have}' after the write, not $digest"
    [ "$have_src" != - ] || mirror_fail "$repo $tag has no source asset after the write"
    echo "mirror: $repo $tag now holds $digest and $have_src"
}

if [ -z "${MIRROR_LIB:-}" ]; then
    product_facts "${1:-}" || mirror_fail "usage: $0 SHORT [options] OBSERVED.json DMG (SHORT: $PRODUCTS)"
    shift
    repo=${MIRROR_REPO:-Mavergreen/mavericksforever-mirror}
    upstream=${UPSTREAM_REPO:-$P_UPSTREAM}
    first_seen=$(date -u +%Y-%m-%d) note='' source_commit=''
    while [ $# -gt 0 ]; do
        case $1 in
        --first-seen) [ $# -ge 2 ] || mirror_fail "--first-seen needs a date"
            printf '%s\n' "$2" | grep -Eq '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' ||
                mirror_fail "--first-seen '$2' is not YYYY-MM-DD"
            first_seen=$2; shift 2 ;;
        --note) [ $# -ge 2 ] || mirror_fail "--note needs text"
            note=$2; shift 2 ;;
        --source-commit) [ $# -ge 2 ] || mirror_fail "--source-commit needs a commit id"
            printf '%s\n' "$2" | grep -Eq '^[0-9a-f]{40}$' ||
                mirror_fail "--source-commit '$2' is not a full 40-hex commit id"
            source_commit=$2; shift 2 ;;
        -*) mirror_fail "unknown option $1" ;;
        *) break ;;
        esac
    done
    [ $# -eq 2 ] || mirror_fail "usage: $0 SHORT [--first-seen YYYY-MM-DD] [--note TEXT] [--source-commit SHA] OBSERVED.json DMG"
    mirror "$1" "$2"
fi
