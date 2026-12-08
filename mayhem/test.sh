#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# RUN the known-answer self-test that mayhem/build.sh produced (mayhem/csf_selftest.cpp).
EXPECTED=6
RUNNER="$SRC/mayhem/out/csf_selftest"
if [ ! -x "$RUNNER" ]; then
  echo "missing $RUNNER (build.sh should have built it)" >&2
  emit_ctrf "csf-selftest" 0 "$EXPECTED" 0
  exit 1
fi
log=$("$RUNNER" 2>&1); rc=$?
echo "$log"
passed=$(grep -c '^PASS ' <<<"$log" || true)
failed=$(grep -c '^FAIL ' <<<"$log" || true)
# Any expected case that printed nothing (crash, early exit, no-op binary) counts as failed.
missing=$(( EXPECTED - passed - failed ))
[ "$missing" -gt 0 ] && failed=$(( failed + missing ))
[ "$rc" -ne 0 ] && [ "$failed" -eq 0 ] && failed=1
grep -q '^DONE ' <<<"$log" || { [ "$failed" -eq 0 ] && failed=1; }

# RUN upstream's own Python test suite (python/tests) against the _CSF extension build.sh built.
EXPECTED_PY=1
PYLIB="$SRC/mayhem/out/py/lib"
if ls "$PYLIB"/_CSF*.so >/dev/null 2>&1 && [ -f "$PYLIB/CSF.py" ]; then
  pylog=$(cd "$SRC/mayhem/out" && PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PYLIB" \
    python3 -m pytest -p no:cacheprovider -rA "$SRC/python/tests" 2>&1); pyrc=$?
  echo "$pylog"
  pypassed=$(grep -c '^PASSED ' <<<"$pylog" || true)
  pyfailed=$(grep -cE '^(FAILED|ERROR) ' <<<"$pylog" || true)
  pymissing=$(( EXPECTED_PY - pypassed - pyfailed ))
  [ "$pymissing" -gt 0 ] && pyfailed=$(( pyfailed + pymissing ))
  [ "$pyrc" -ne 0 ] && [ "$pyfailed" -eq 0 ] && pyfailed=1
else
  echo "missing $PYLIB/_CSF*.so or CSF.py (build.sh should have built it)" >&2
  pypassed=0; pyfailed=$EXPECTED_PY
fi

emit_ctrf "csf-selftest+pytest" $(( passed + pypassed )) $(( failed + pyfailed )) 0
