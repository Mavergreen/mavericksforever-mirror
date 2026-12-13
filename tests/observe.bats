#!/usr/bin/env bats
# platform: host-agnostic

# The observer: bin/observe.sh, for each download in bin/products.sh. curl and 7z are
# stubs on PATH inside $BATS_TEST_TMPDIR; no test touches the network.

REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SCRIPT="$REPO/bin/observe.sh"
FIXTURE="$REPO/tests/fixtures/aquatransport/Distribution"

setup() {
    STUBS="$BATS_TEST_TMPDIR/stubs"
    mkdir -p "$STUBS"
    export STUB_DISTRIBUTION="$FIXTURE"
    export STUB_DMG_PKG=yes STUB_PKG=AquaTransport.pkg
    export STUB_BODY="$BATS_TEST_TMPDIR/body"
    head -c 2097152 /dev/zero > "$STUB_BODY"
    cat > "$STUBS/curl" <<'STUB'
#!/bin/sh
out=
while [ $# -gt 0 ]; do
    case "$1" in
    -o) out=$2; shift ;;
    esac
    shift
done
cp "$STUB_BODY" "$out"
STUB
    cat > "$STUBS/7z" <<'STUB'
#!/bin/sh
cmd=$1; shift
outdir=; file=
for a in "$@"; do
    case "$a" in
    -o*) outdir=${a#-o} ;;
    -*) ;;
    *) [ -n "$file" ] || file=$a ;;
    esac
done
case "$cmd:$file" in
l:*.dmg)
    head -c 5 "$file" | grep -q '<html' && exit 2
    echo "${STUB_PKG%.pkg}/Readme.rtf"
    [ "$STUB_DMG_PKG" = yes ] && echo "${STUB_PKG%.pkg}/$STUB_PKG"
    exit 0 ;;
x:*.dmg)
    mkdir -p "$outdir/${STUB_PKG%.pkg}"
    : > "$outdir/${STUB_PKG%.pkg}/$STUB_PKG"
    exit 0 ;;
x:*.pkg)
    cp "$STUB_DISTRIBUTION" "$outdir/Distribution"
    exit 0 ;;
esac
exit 2
STUB
    chmod +x "$STUBS/curl" "$STUBS/7z"
    export PATH="$STUBS:$PATH"
    export OBSERVE_URL=https://example.invalid/AquaTransport.dmg
}

sha_of_body() { sha256sum "$STUB_BODY" | cut -d' ' -f1; }

@test "pkg_version prints the Wowfunhappy.AquaTransport pkg-ref's version, not another's" {
    PRODUCTS_SH="$REPO/bin/products.sh" OBSERVE_LIB=1 run sh -c '. "$1"; pkg_version "$2" Wowfunhappy.AquaTransport' sh "$SCRIPT" "$FIXTURE"
    [ "$status" -eq 0 ]
    [ "$output" = "2026.10.09" ]
}

@test "a good download writes exactly the JSON shape, with the body's SHA-256" {
    run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -eq 0 ]
    run python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(d, sort_keys=True))' "$BATS_TEST_TMPDIR/out.json"
    [ "$output" = "{\"releases\": [{\"digest\": \"$(sha_of_body)\", \"version\": \"2026.10.09\"}]}" ]
}

@test "an HTML body writes nothing and fails" {
    { echo '<html>'; head -c 2097152 /dev/zero | tr '\0' 'x'; } > "$STUB_BODY"
    run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "an HTTP error (curl -f exits 22) writes nothing and fails" {
    cat > "$STUBS/curl" <<'STUB'
#!/bin/sh
exit 22
STUB
    run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "observe mode rejects a third argument" {
    run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.dmg" extra
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
    [ ! -e "$BATS_TEST_TMPDIR/out.dmg" ]
}

@test "with DMG_OUT, a good download also writes the DMG, byte-identical to what was hashed" {
    run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.dmg"
    [ "$status" -eq 0 ]
    cmp "$STUB_BODY" "$BATS_TEST_TMPDIR/out.dmg"
    grep -q "$(sha_of_body)" "$BATS_TEST_TMPDIR/out.json"
}

@test "with DMG_OUT, every bad download leaves neither file" {
    for case in html short nopkg; do
        rm -f "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.dmg"
        head -c 2097152 /dev/zero > "$STUB_BODY"
        pkg=yes
        case $case in
        html) { echo '<html>'; head -c 2097152 /dev/zero | tr '\0' 'x'; } > "$STUB_BODY" ;;
        short) printf '0123456789' > "$STUB_BODY" ;;
        nopkg) pkg=no ;;
        esac
        STUB_DMG_PKG=$pkg run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.dmg"
        [ "$status" -ne 0 ]
        [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
        [ ! -e "$BATS_TEST_TMPDIR/out.dmg" ]
    done
}

@test "a 10-byte body writes nothing and fails" {
    printf '0123456789' > "$STUB_BODY"
    run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "a DMG without AquaTransport.pkg writes nothing and fails" {
    STUB_DMG_PKG=no run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "a Distribution without the pkg-ref writes nothing and fails" {
    grep -v 'id="Wowfunhappy.AquaTransport" version' "$FIXTURE" > "$BATS_TEST_TMPDIR/d"
    STUB_DISTRIBUTION="$BATS_TEST_TMPDIR/d" run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "a version like latest writes nothing and fails" {
    sed 's/version="2026.10.09"/version="latest"/' "$FIXTURE" > "$BATS_TEST_TMPDIR/d"
    STUB_DISTRIBUTION="$BATS_TEST_TMPDIR/d" run "$SCRIPT" aquatransport "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

# --merge EXISTING.json NEW.json OUT.json

merge_versions() {
    python3 -I -c 'import json,sys; print(" ".join(r["version"]+"="+r["digest"] for r in json.load(open(sys.argv[1]))["releases"]))' "$1"
}

@test "--merge appends a new version, sorted ascending" {
    echo '{"releases":[{"version":"2026.10.09","digest":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"},{"version":"2026.08.01","digest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}' > "$BATS_TEST_TMPDIR/e.json"
    echo '{"releases":[{"version":"2026.11.02","digest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}]}' > "$BATS_TEST_TMPDIR/n.json"
    run "$SCRIPT" --merge "$BATS_TEST_TMPDIR/e.json" "$BATS_TEST_TMPDIR/n.json" "$BATS_TEST_TMPDIR/o.json"
    [ "$status" -eq 0 ]
    [ "$(merge_versions "$BATS_TEST_TMPDIR/o.json")" = "2026.08.01=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 2026.10.09=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb 2026.11.02=cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" ]
}

@test "--merge replaces the same version's digest" {
    echo '{"releases":[{"version":"2026.10.09","digest":"dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd"},{"version":"2026.08.01","digest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}]}' > "$BATS_TEST_TMPDIR/e.json"
    echo '{"releases":[{"version":"2026.10.09","digest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"}]}' > "$BATS_TEST_TMPDIR/n.json"
    run "$SCRIPT" --merge "$BATS_TEST_TMPDIR/e.json" "$BATS_TEST_TMPDIR/n.json" "$BATS_TEST_TMPDIR/o.json"
    [ "$status" -eq 0 ]
    [ "$(merge_versions "$BATS_TEST_TMPDIR/o.json")" = "2026.08.01=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa 2026.10.09=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" ]
}

@test "--merge with an empty or missing existing file is just the new entry" {
    echo '{"releases":[{"version":"2026.10.09","digest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"}]}' > "$BATS_TEST_TMPDIR/n.json"
    : > "$BATS_TEST_TMPDIR/empty.json"
    run "$SCRIPT" --merge "$BATS_TEST_TMPDIR/empty.json" "$BATS_TEST_TMPDIR/n.json" "$BATS_TEST_TMPDIR/o1.json"
    [ "$status" -eq 0 ]
    [ "$(merge_versions "$BATS_TEST_TMPDIR/o1.json")" = "2026.10.09=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" ]
    run "$SCRIPT" --merge "$BATS_TEST_TMPDIR/absent.json" "$BATS_TEST_TMPDIR/n.json" "$BATS_TEST_TMPDIR/o2.json"
    [ "$status" -eq 0 ]
    [ "$(merge_versions "$BATS_TEST_TMPDIR/o2.json")" = "2026.10.09=eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee" ]
}

@test "--merge with malformed existing JSON fails and writes nothing" {
    echo '{"releases":[' > "$BATS_TEST_TMPDIR/e.json"
    echo '{"releases":[{"version":"2026.10.09","digest":"eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee"}]}' > "$BATS_TEST_TMPDIR/n.json"
    run "$SCRIPT" --merge "$BATS_TEST_TMPDIR/e.json" "$BATS_TEST_TMPDIR/n.json" "$BATS_TEST_TMPDIR/o.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/o.json" ]
}

@test "--merge refuses an invalid NEW and writes nothing" {
    good="$(printf 'e%.0s' $(seq 64))"
    echo '{"releases":[]}' > "$BATS_TEST_TMPDIR/e.json"
    n=0
    for bad in '{}' \
        "{\"releases\":[{\"version\":\"latest\",\"digest\":\"$good\"}]}" \
        '{"releases":[{"version":"2026.10.09","digest":5}]}' \
        '{"releases":[{"version":"2026.10.09","digest":"xyz"}]}'; do
        n=$((n+1))
        echo "$bad" > "$BATS_TEST_TMPDIR/n.json"
        run "$SCRIPT" --merge "$BATS_TEST_TMPDIR/e.json" "$BATS_TEST_TMPDIR/n.json" "$BATS_TEST_TMPDIR/o$n.json"
        [ "$status" -ne 0 ]
        [ ! -e "$BATS_TEST_TMPDIR/o$n.json" ]
    done
}


# MIP: the same reading, its own package, id and floor

@test "pkg_version prints the com.Wowfunhappy.MavMIP pkg-ref's version from MIP's real Distribution" {
    PRODUCTS_SH="$REPO/bin/products.sh" OBSERVE_LIB=1 run sh -c '. "$1"; pkg_version "$2" com.Wowfunhappy.MavMIP' sh "$SCRIPT" "$REPO/tests/fixtures/mip/Distribution"
    [ "$status" -eq 0 ]
    [ "$output" = "2026.11.25" ]
}

@test "mip: a good download (MIP.pkg in the DMG) writes its version and the body's SHA-256" {
    head -c 131072 /dev/zero > "$STUB_BODY"
    STUB_PKG=MIP.pkg STUB_DISTRIBUTION="$REPO/tests/fixtures/mip/Distribution" run "$SCRIPT" mip "$BATS_TEST_TMPDIR/out.json" "$BATS_TEST_TMPDIR/out.dmg"
    [ "$status" -eq 0 ]
    [ "$(cat "$BATS_TEST_TMPDIR/out.json")" = "{\"releases\":[{\"version\":\"2026.11.25\",\"digest\":\"$(sha_of_body)\"}]}" ]
    cmp "$STUB_BODY" "$BATS_TEST_TMPDIR/out.dmg"
}

@test "mip: a body under 64 KiB writes nothing and fails" {
    head -c 1000 /dev/zero > "$STUB_BODY"
    STUB_PKG=MIP.pkg STUB_DISTRIBUTION="$REPO/tests/fixtures/mip/Distribution" run "$SCRIPT" mip "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "mip: a DMG holding AquaTransport.pkg, not MIP.pkg, writes nothing and fails" {
    run "$SCRIPT" mip "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [[ "$output" == *"no MIP.pkg"* ]] || false
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}

@test "mip: the default URL is Mavericks Forever's MIP.dmg" {
    PRODUCTS_SH="$REPO/bin/products.sh" run sh -c '. "$1"; product_facts mip; echo "$P_URL"' sh "$REPO/bin/products.sh"
    [ "$output" = "https://mavericksforever.com/downloads/MIP.dmg" ]
}

@test "an unknown download name writes nothing and fails, naming the known ones" {
    run "$SCRIPT" simbl "$BATS_TEST_TMPDIR/out.json"
    [ "$status" -ne 0 ]
    [[ "$output" == *"aquatransport mip"* ]] || false
    [ ! -e "$BATS_TEST_TMPDIR/out.json" ]
}
