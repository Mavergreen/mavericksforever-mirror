#!/usr/bin/env bats
# platform: host-agnostic

# .github/workflows/observer.yml: who holds which token, and which bytes go where. Read with PyYAML
# ($PYTHON, default python3), never run.

REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
WORKFLOW="$REPO/.github/workflows/observer.yml"

wf() {
    "${PYTHON:-python3}" -I -c '
import sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
exec(sys.argv[2])
' "$WORKFLOW" "$1"
}

@test "workflow: permissions are {} at the top, observe reads, mirror has none, publish alone writes; publish needs mirror needs observe" {
    run wf '
assert w["permissions"] == {}, w["permissions"]
j = w["jobs"]
assert j["observe"]["permissions"] == {"contents": "read"}
assert j["mirror"]["permissions"] == {}, j["mirror"].get("permissions")
assert j["publish"]["permissions"] == {"contents": "write"}
assert j["mirror"]["needs"] == "observe", j["mirror"].get("needs")
assert j["publish"]["needs"] == "mirror", j["publish"].get("needs")
assert [n for n, v in j.items() if "write" in v.get("permissions", {}).values()] == ["publish"]
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: observe and mirror have one leg per download in bin/products.sh, and one leg failing stops neither the other nor publish" {
    products=$(sh -c '. "$1"; echo $PRODUCTS' sh "$REPO/bin/products.sh")
    run wf '
want = sys.argv[3].split() if len(sys.argv) > 3 else None
for j in ("observe", "mirror"):
    s = w["jobs"][j]["strategy"]
    assert s["fail-fast"] is False, (j, s)
    assert s["matrix"]["product"] == "'"$products"'".split(), (j, s)
for j in ("mirror", "publish"):
    assert w["jobs"][j]["if"] == "${{ !cancelled() }}", j
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: mirror mints the pins-bot App token for this repo alone, contents write" {
    run wf '
steps = w["jobs"]["mirror"]["steps"]
app = [s for s in steps if s.get("uses", "").startswith("actions/create-github-app-token@")]
assert len(app) == 1 and app[0]["uses"] == "actions/create-github-app-token@v3", app
assert app[0]["with"] == {
    "client-id": "${{ vars.PINS_BOT_CLIENT_ID }}",
    "private-key": "${{ secrets.PINS_BOT_PRIVATE_KEY }}",
    "owner": "Mavergreen",
    "repositories": "mavericksforever-mirror",
    "permission-contents": "write",
}, app[0]["with"]
assert app[0]["id"] == "app"
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: the App token is only in the mirror step, as GH_TOKEN; after it only the mirrored JSON is uploaded; nothing else holds a secret" {
    run wf '
steps = w["jobs"]["mirror"]["steps"]
holders = [s for s in steps if "steps.app.outputs.token" in str(s)]
assert len(holders) == 1, holders
h = holders[0]
assert h["env"]["GH_TOKEN"] == "${{ steps.app.outputs.token }}", h
assert "bin/mirror.sh" in h["run"], h
after = steps[steps.index(h) + 1:]
assert len(after) == 1 and after[0]["uses"].startswith("actions/upload-artifact@"), after
assert after[0]["with"] == {"name": "mirrored-${{ matrix.product }}", "path": "observed/", "if-no-files-found": "error"}, after
assert "env" not in after[0] and "run" not in after[0]
for s in w["jobs"]["observe"]["steps"]:
    assert "secrets." not in str(s) and "token" not in str(s.get("env", {})).lower(), s
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: mirror checks out only github.sha, without credentials, sparse to its scripts, and runs nothing from the artifacts" {
    run wf '
import re
steps = w["jobs"]["mirror"]["steps"]
co = [s for s in steps if s.get("uses", "").startswith("actions/checkout@")]
assert len(co) == 1, co
c = co[0]["with"]
assert c["ref"] == "${{ github.sha }}" and c["persist-credentials"] is False, c
assert c["sparse-checkout"].split() == ["bin/mirror.sh", "bin/products.sh"], c
run = [s for s in steps if "run" in s]
assert len(run) == 1, run
r = run[0]["run"]
assert "sh src/bin/mirror.sh \"$PRODUCT\" \"observed/$PRODUCT.json\" \"dmg/$PRODUCT.dmg\"" in r, r
for line in r.splitlines():
    assert not re.search(r"(^\s*|[;&|]\s*)(sh|bash|python3?|\.)\s+\S*(observed|dmg)/|(^|\s)\./(observed|dmg)/", line), line
assert not re.search(r"\b(7z|7zz|hdiutil|open|mount|chmod)\b", r), r
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: the DMG travels only to mirror: observe uploads it apart from the JSON, and publish downloads only mirrored JSON" {
    run wf '
o = w["jobs"]["observe"]["steps"]
assert any("sh bin/observe.sh \"$PRODUCT\" \"out/$PRODUCT.json\" \"dmg/$PRODUCT.dmg\"" in s.get("run", "") for s in o), o
ups = {s["with"]["name"]: s["with"]["path"] for s in o if s.get("uses", "").startswith("actions/upload-artifact@")}
assert ups == {"observed-${{ matrix.product }}": "out/", "observed-dmg-${{ matrix.product }}": "dmg/"}, ups
def downloads(job):
    return [s["with"] for s in w["jobs"][job]["steps"] if s.get("uses", "").startswith("actions/download-artifact@")]
assert downloads("mirror") == [{"name": "observed-${{ matrix.product }}", "path": "observed"}, {"name": "observed-dmg-${{ matrix.product }}", "path": "dmg"}], downloads("mirror")
assert downloads("publish") == [{"pattern": "mirrored-*", "path": "mirrored", "merge-multiple": True}], downloads("publish")
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: publish never checks out or pushes main" {
    run wf '
for step in w["jobs"]["publish"]["steps"]:
    ref = str(step.get("with", {}).get("ref", ""))
    assert ref != "main" and "refs/heads/main" not in ref, step
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
    run grep -nE 'git (push|checkout|switch)[^#]*[ :]main\b' "$WORKFLOW"
    [ "$status" -ne 0 ]
}

@test "workflow: triggers are one daily cron and workflow_dispatch" {
    run wf '
on = w.get("on", w.get(True))
assert "workflow_dispatch" in on
cron = [c["cron"] for c in on["schedule"]]
assert len(cron) == 1 and cron[0].split()[2:] == ["*", "*", "*"], cron
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: publish runs nothing from the downloaded artifacts and checks out only github.sha" {
    run wf '
import re
steps = w["jobs"]["publish"]["steps"]
for s in steps:
    for line in s.get("run", "").splitlines():
        assert not re.search(r"(\bsh|\bbash|\bsource|\bpython3?( -\w+)*|^\s*\.|\./)\s+\S*mirrored/\S*\.(sh|py)", line), line
    if "checkout" in s.get("uses", ""):
        assert s["with"]["ref"] == "${{ github.sha }}" and s["with"]["persist-credentials"] is False, s
assert any("checkout" in s.get("uses", "") for s in steps)
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}

@test "workflow: every job has a timeout, and the download's curl has a --max-time" {
    run wf '
assert sorted(w["jobs"]) == ["mirror", "observe", "publish"], sorted(w["jobs"])
for j in ("observe", "mirror", "publish"):
    t = w["jobs"][j].get("timeout-minutes")
    assert isinstance(t, int) and 0 < t <= 30, (j, t)
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
    run grep -nE 'curl .*--max-time [0-9]+' "$REPO/bin/observe.sh"
    [ "$status" -eq 0 ]
}

@test "workflow: GH_TOKEN is only in the step that pushes; the merge step never has it" {
    run wf '
steps = w["jobs"]["publish"]["steps"]
assert "GH_TOKEN" not in str(w["jobs"]["publish"].get("env", {})) and "env" not in w
merge = [s for s in steps if "--merge" in s.get("run", "")]
assert len(merge) == 1, merge
m = merge[0]
assert "GH_TOKEN" not in str(m.get("env", {})) and "GH_TOKEN" not in m["run"] and "github.token" not in str(m) and "secrets." not in str(m), m
assert "git push" not in m["run"] and "extraheader" not in m["run"], m
holders = [s for s in steps if "GH_TOKEN" in str(s.get("env", {}))]
assert len(holders) == 1 and "git" in holders[0]["run"] and "push" in holders[0]["run"], holders
assert steps.index(holders[0]) > steps.index(m)
assert "--merge" not in holders[0]["run"]
print("ok")'
    [ "$status" -eq 0 ]
    [ "$output" = ok ]
}
