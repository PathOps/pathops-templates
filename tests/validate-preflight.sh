#!/usr/bin/env bash
# Component tests of generic-container's Preflight Validation (Decision 0072):
# the validate-preflight Pipeline and its acceptance-tests Task, and the
# Playwright tests they run. No Cell:
#
#   definitions  the Pipeline's Tasks are resolved from this repository at
#                $(params.gitops-revision) under .pathops/tekton/ with the
#                resolution token; the Task's steps are non-root with no
#                privilege escalation, no capabilities, RuntimeDefault seccomp
#                and bounded memory; its images are pinned by digest
#   versions     package.json's @playwright/test is the exact version of the
#                test step's Playwright image, and package-lock.json has it
#   tests        acceptance.spec.ts.tmpl names only the default Route's
#                Preflight hostname; rendered, the test step's npm ci and
#                "playwright test --list" run in its own pinned image (docker;
#                npm's registry): the dependencies install and the test
#                compiles (it is not run: it needs the deployed Route)
#
# usage: tests/validate-preflight.sh      (or: make test)
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
TEMPLATE=$ROOT/templates/generic-container/gitops-preflight
PIPELINE=$TEMPLATE/.pathops/tekton/pipelines/validate-preflight.yaml
TASK=$TEMPLATE/.pathops/tekton/tasks/acceptance-tests.yaml
TESTS=$TEMPLATE/.pathops/tests
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

PASSED=0 FAILED=0
pass() {
  PASSED=$((PASSED + 1))
  echo "PASS $1"
}
fail() {
  FAILED=$((FAILED + 1))
  echo "FAIL $1"
  [ -z "${2:-}" ] || sed 's/^/     | /' "$2"
}
check() { # name file: the python checks' output (empty: pass)
  if [ -s "$2" ]; then fail "$1" "$2"; else pass "$1"; fi
}

python3 -I - "$PIPELINE" >"$T/pipeline" 2>&1 <<'PY'
import sys, yaml
p = yaml.safe_load(open(sys.argv[1]))
def err(m): print(m)
if p.get("kind") != "Pipeline" or p["metadata"]["name"] != "validate-preflight":
    err("not the Pipeline validate-preflight")
params = {x["name"] for x in p["spec"]["params"]}
want = {"gitops-revision", "gitops-server-url", "gitops-org", "gitops-repository", "gitops-resolution-secret", "gitops-ssh-url", "deployment-id"}
if params != want:
    err(f"params {sorted(params)} are not the trigger's {sorted(want)}")
if [w["name"] for w in p["spec"]["workspaces"]] != ["gitops-reader"]:
    err("the only workspace is gitops-reader")
tasks = p["spec"]["tasks"]
if not tasks:
    err("no Task")
for t in tasks:
    ref = t.get("taskRef")
    if not ref:
        continue
    rp = {x["name"]: x["value"] for x in ref.get("params", [])}
    if ref.get("resolver") != "git":
        err(f"{t['name']}: not the git resolver")
    exp = {"scmType": "gitea", "serverURL": "$(params.gitops-server-url)", "org": "$(params.gitops-org)",
           "repo": "$(params.gitops-repository)", "revision": "$(params.gitops-revision)",
           "token": "$(params.gitops-resolution-secret)", "tokenKey": "token"}
    for k, v in exp.items():
        if rp.get(k) != v:
            err(f"{t['name']}: {k} is {rp.get(k)!r}, not {v!r}")
    if not str(rp.get("pathInRepo", "")).startswith(".pathops/tekton/"):
        err(f"{t['name']}: pathInRepo is not under .pathops/tekton/")
    tp = {x["name"]: x["value"] for x in t.get("params", [])}
    if tp.get("gitops-revision") != "$(params.gitops-revision)":
        err(f"{t['name']}: does not check out $(params.gitops-revision)")
PY
check "the Pipeline resolves its Tasks at gitops-revision" "$T/pipeline"

python3 -I - "$TASK" >"$T/task" 2>&1 <<'PY'
import re, sys, yaml
t = yaml.safe_load(open(sys.argv[1]))
def err(m): print(m)
steps = t["spec"]["steps"]
if [s["name"] for s in steps] != ["checkout", "test"]:
    err("the steps are not checkout, test")
for s in steps:
    sc = s.get("securityContext", {})
    if not (sc.get("runAsNonRoot") is True and isinstance(sc.get("runAsUser"), int) and sc["runAsUser"] > 0):
        err(f"{s['name']}: not non-root")
    if sc.get("allowPrivilegeEscalation") is not False or sc.get("capabilities") != {"drop": ["ALL"]} \
            or sc.get("seccompProfile") != {"type": "RuntimeDefault"}:
        err(f"{s['name']}: not restricted")
    if not s.get("computeResources", {}).get("limits", {}).get("memory"):
        err(f"{s['name']}: no memory limit")
    if not re.fullmatch(r"[^@\s]+:[^@\s]+@sha256:[0-9a-f]{64}", s["image"]):
        err(f"{s['name']}: image {s['image']} not pinned by tag and digest")
vols = {v["name"]: v for v in t["spec"].get("volumes", [])}
for name in ("work", "shm"):
    if not vols.get(name, {}).get("emptyDir", {}).get("sizeLimit"):
        err(f"volume {name}: not a bounded emptyDir")
if "retries" in yaml.safe_dump(t):
    err("the Task sets retries")
PY
check "the Task's steps are restricted, bounded and pinned" "$T/task"

IMAGE=$(python3 -I -c 'import sys, yaml; print({s["name"]: s for s in yaml.safe_load(open(sys.argv[1]))["spec"]["steps"]}["test"]["image"])' "$TASK")
python3 -I - "$IMAGE" "$TESTS" >"$T/versions" 2>&1 <<'PY'
import json, re, sys
image, tests = sys.argv[1], sys.argv[2]
m = re.fullmatch(r"mcr\.microsoft\.com/playwright:v(\d+\.\d+\.\d+)-noble@sha256:[0-9a-f]{64}", image)
if not m:
    print(f"{image} is not the official Playwright image")
    sys.exit()
v = m.group(1)
pkg = json.load(open(tests + "/package.json"))
lock = json.load(open(tests + "/package-lock.json"))
if pkg.get("devDependencies", {}).get("@playwright/test") != v:
    print(f"package.json @playwright/test is not exactly {v}")
for p in ("node_modules/@playwright/test", "node_modules/playwright", "node_modules/playwright-core"):
    if lock.get("packages", {}).get(p, {}).get("version") != v:
        print(f"package-lock.json {p} is not {v}")
PY
check "@playwright/test is the image's version, locked" "$T/versions"

python3 -I - "$TESTS/acceptance.spec.ts.tmpl" >"$T/spec" 2>&1 <<'PY'
import re, sys
s = open(sys.argv[1]).read()
names = set(re.findall(r"\{\{\s*([^}]*?)\s*\}\}", s))
if names != {"route.preflight.host"}:
    print(f"placeholders {sorted(names)}: only route.preflight.host")
if "https://{{ route.preflight.host }}/" not in s:
    print("the test does not open the default Route over HTTPS")
if "Created by PathOps from the generic-container Golden Path." not in s:
    print("the test does not check the page's text")
if "ignoreHTTPSErrors" in s:
    print("TLS verification is relaxed")
PY
check "the test opens the default Route over HTTPS" "$T/spec"

# Rendered (the value of a Route hostname), the test step's own commands in
# its image: npm ci and the test's compilation.
mkdir -p "$T/tests" && cp "$TESTS"/package.json "$TESTS"/package-lock.json "$TESTS"/playwright.config.ts "$T/tests/"
sed 's/{{ route.preflight.host }}/demo-preflight-cell.example.test/' "$TESTS/acceptance.spec.ts.tmpl" >"$T/tests/acceptance.spec.ts"
# The files go in on stdin (no bind mount: nothing the step's user writes is
# left on the host).
if tar -C "$T/tests" -cf - . | docker run --rm -i --user 1001:1001 -e HOME=/tmp/home -e CI=1 -e PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD=1 "$IMAGE" \
  sh -c 'mkdir -p "$HOME" /tmp/tests && cd /tmp/tests && tar -xf - && npm ci --ignore-scripts --no-audit --no-fund && npx playwright test --list' \
  >"$T/run" 2>&1 &&
  grep -q 'application displays the expected content' "$T/run" && grep -q 'Total: 1 test' "$T/run"; then
  pass "npm ci and the test compile in the step's image"
else
  fail "npm ci and the test compile in the step's image" "$T/run"
fi

echo "$PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
