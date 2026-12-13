#!/bin/sh
# platform: host-agnostic -- CI's Linux runner only (curl, sha256sum, 7z, python3), never 10.9
#
# Observe one Mavericks Forever download (bin/products.sh). Its URL is overwritten in place, with
# no versioned releases, so a scheduled workflow downloads it, reads the version out of the
# package's Distribution file and records the DMG's SHA-256. Renovate reads the recorded JSON
# from this repo's observed branch (<short>.json) as a custom datasource.
#
#   observe.sh SHORT OUT.json [DMG_OUT]
#       Write {"releases":[{"version":"<v>","digest":"<sha256>"}]} for the current download, and
#       with DMG_OUT the downloaded DMG itself, the bytes that were hashed, for the mirror job.
#       A download is real only if it is at least P_MIN bytes, `7z l` lists P_PKG and the
#       version matches YYYY.MM.DD. Otherwise exit non-zero and write neither file. The DMG and
#       the package are read with 7z, never mounted or run.
#   observe.sh --merge EXISTING.json NEW.json OUT.json
#       Write the union: EXISTING's releases, with NEW's version replaced by NEW's entry or
#       added, sorted by version ascending. A missing or empty EXISTING means just NEW.
#       Malformed JSON: exit non-zero and write nothing. Keeping every version seen, each with
#       its last-seen digest, lets Renovate find a digest for a stale-version PR too.
#
# Sourcing this file (OBSERVE_LIB=1) defines the functions and runs nothing.
# OBSERVE_URL overrides the download URL (tests). SEVENZIP names the 7-Zip to use (default 7z;
# p7zip 16.02 cannot read MIP.dmg's zlib UDIF, 7-Zip 21 and later can).

# PRODUCTS_SH: where products.sh is when this file is sourced ($0 is then the shell, not this file).
. "${PRODUCTS_SH:-$(cd "$(dirname "$0")" && pwd)/products.sh}"

# pkg_version DISTRIBUTION PKGID: the exact id only (AquaTransport.ModernRootCertificates, say,
# has its own version).
pkg_version() {
    id=$(printf '%s' "$2" | sed 's/\./\\./g')
    sed -n "s/.*<pkg-ref id=\"$id\" version=\"\([^\"]*\)\".*/\1/p" "$1" | head -n 1
}

observe_fail() {
    echo "observe: $*" >&2
    exit 1
}

observe() {
    out=$1 dmg_out=${2:-}
    url=${OBSERVE_URL:-$P_URL}
    z=${SEVENZIP:-7z}
    work=$(mktemp -d "${TMPDIR:-/tmp}/observe.XXXXXX") || exit 1
    trap 'rm -rf "$work"' EXIT
    mkdir "$work/dmg" "$work/pkg" || exit 1

    curl -fsSL --retry 3 --max-time 600 -o "$work/$P_DMG" "$url" || observe_fail "download failed: $url"
    size=$(wc -c < "$work/$P_DMG")
    [ "$size" -ge "$P_MIN" ] || observe_fail "download is only $size bytes"
    pkgre=$(printf '%s' "$P_PKG" | sed 's/\./\\./g')
    "$z" l "$work/$P_DMG" > "$work/list" 2>&1; zst=$?
    grep -Eq "(^|[ /])$pkgre\$" "$work/list" || {
        tail -n 12 "$work/list" | sed 's/^/    /' >&2
        observe_fail "the download lists no $P_PKG ($z l exited $zst; its last lines are above)"
    }
    "$z" x -y "-o$work/dmg" "$work/$P_DMG" >/dev/null 2>&1 || observe_fail "cannot unpack the DMG"
    pkg=$(find "$work/dmg" -name "$P_PKG" -type f | head -n 1)
    [ -n "$pkg" ] || observe_fail "the DMG holds no $P_PKG"
    "$z" x -y "-o$work/pkg" "$pkg" Distribution >/dev/null 2>&1 || observe_fail "cannot unpack $P_PKG"
    [ -f "$work/pkg/Distribution" ] || observe_fail "$P_PKG holds no Distribution"

    version=$(pkg_version "$work/pkg/Distribution" "$P_PKGID")
    printf '%s\n' "$version" | grep -Eq '^[0-9]{4}\.[0-9]{2}\.[0-9]{2}$' ||
        observe_fail "no valid $P_PKGID version in Distribution (got '$version')"
    digest=$(sha256sum "$work/$P_DMG" | cut -d' ' -f1)

    printf '{"releases":[{"version":"%s","digest":"%s"}]}\n' "$version" "$digest" > "$work/out.json" || exit 1
    if [ -n "$dmg_out" ]; then
        mv "$work/$P_DMG" "$dmg_out" 2>/dev/null || cp "$work/$P_DMG" "$dmg_out" || exit 1
    fi
    mv "$work/out.json" "$out" 2>/dev/null || cp "$work/out.json" "$out" || exit 1
}

merge() {
    existing=$1 new=$2 out=$3
    tmp=$(mktemp "${TMPDIR:-/tmp}/observe-merge.XXXXXX") || exit 1
    if python3 -I -c '
import json, os, re, sys
existing, new = sys.argv[1], sys.argv[2]
def load(path, allow_empty):
    if not os.path.exists(path) or os.path.getsize(path) == 0:
        if allow_empty:
            return []
        raise SystemExit("missing " + path)
    d = json.load(open(path))
    rels = d["releases"]
    for r in rels:
        if not (isinstance(r["version"], str) and isinstance(r["digest"], str)):
            raise ValueError("bad release")
        if not re.fullmatch(r"[0-9a-f]{64}", r["digest"]):
            raise ValueError("bad digest")
        if not re.fullmatch(r"[0-9]{4}\.[0-9]{2}\.[0-9]{2}", r["version"]):
            raise ValueError("bad version")
    return rels
by = {r["version"]: r["digest"] for r in load(existing, True)}
for r in load(new, False):
    by[r["version"]] = r["digest"]
rels = [{"version": v, "digest": by[v]} for v in sorted(by)]
print(json.dumps({"releases": rels}, separators=(",", ":")))
' "$existing" "$new" > "$tmp"; then
        mv "$tmp" "$out" 2>/dev/null || { cp "$tmp" "$out" && rm -f "$tmp"; } || exit 1
    else
        rm -f "$tmp"
        observe_fail "cannot merge $existing and $new"
    fi
}

if [ -z "${OBSERVE_LIB:-}" ]; then
    case "${1:-}" in
    --merge)
        [ $# -eq 4 ] || observe_fail "usage: $0 --merge EXISTING.json NEW.json OUT.json"
        merge "$2" "$3" "$4" ;;
    -*|"") observe_fail "usage: $0 SHORT OUT.json [DMG_OUT] | --merge EXISTING.json NEW.json OUT.json" ;;
    *) product_facts "$1" || observe_fail "unknown download '$1' (known: $PRODUCTS)"
       shift
       [ $# -ge 1 ] && [ $# -le 2 ] || observe_fail "usage: $0 SHORT OUT.json [DMG_OUT]"
       observe "$1" "${2:-}" ;;
    esac
fi
