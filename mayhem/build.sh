#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's fuzz harness(es). EDIT per repo.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image
# (ghcr.io/savantenvs/base) already exports the build contract — use these, don't redefine:
#   CC, CXX             stock clang / clang++
#   LIB_FUZZING_ENGINE  -fsanitize=fuzzer   (link into each harness that has a LLVMFuzzer entry)
#   SANITIZER_FLAGS     -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
#                       (ASan + UBSan, both set to HALT — so Mayhem catches memory AND UB defects)
#   DEBUG_FLAGS         -g -gdwarf-3   (DWARF debug info — always on for fuzz/standalone builds,
#                       independent of the sanitizer off-switch; DWARF version must be < 4)
#   RUST_DEBUG_FLAGS    -C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3
#                       (thread through RUSTFLAGS on every cargo-fuzz build)
#   GO_DEBUG_FLAGS      -gcflags=all=-N -l
#                       (thread through go build / go-fuzz-build so the linked ELF keeps symbols)
#   SRC                 /mayhem (the repo source)
#
# Contract: build EVERYTHING here — one runnable binary per fuzz harness, AND the project's test
# suite (so mayhem/test.sh only has to RUN it, never compile). Keep it ADDITIVE (build upstream as
# upstream documents; don't edit upstream files). IMPORTANT: build the PROJECT ITSELF with
# $SANITIZER_FLAGS and $DEBUG_FLAGS (not just the harness) so the fuzzed code is instrumented
# AND carries DWARF < 4 symbols — otherwise ASan/UBSan only see the harness, not the library
# you're trying to find bugs in, and backtraces won't resolve project source lines. Build the TEST
# suite with the project's NORMAL flags (a clean, independent build) so test.sh stays an honest
# functional oracle and won't false-fail on benign UB. Leave the test binary/runner where test.sh
# expects it.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# Build knobs come from the ENVIRONMENT (overridable), with sane defaults — no if-statements,
# just parameter-expansion fallbacks. Default sanitizers are the base's ASan+UBSan (halting); override
# per build via the Dockerfile's `--build-arg SANITIZER_FLAGS="..."`.
# NB: SANITIZER_FLAGS uses `=` (no colon) on purpose — `=` only fills when the var is UNSET, so an
# explicit EMPTY value (`--build-arg SANITIZER_FLAGS=`) is honored and builds with NO sanitizers
# (useful when you want the program's natural crash / full backtrace, not an ASan report). The other
# knobs use `:=` (default on empty too). MAYHEM_JOBS sets build parallelism (falls back to nproc).
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
# DEBUG_FLAGS carries DWARF debug info INDEPENDENTLY of the sanitizer off-switch (so an empty
# SANITIZER_FLAGS still yields DWARF symbols). DWARF MUST be < 4 (Mayhem triage can't read >=4); clang-19's
# plain `-g` emits DWARF-5, so `-gdwarf-3` is explicit. Apply $DEBUG_FLAGS to the fuzz/harness/standalone
# builds (NOT the test/oracle build). Rust/Go carry the same intent via their language flags below.
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${RUST_DEBUG_FLAGS:=-C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3}"
: "${GO_DEBUG_FLAGS:=-gcflags=all=-N -l}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
# COVERAGE_FLAGS: empty by default → no effect on the normal oracle build. Set it via the Dockerfile's
# `--build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping"` to instrument the TEST
# build for source-coverage measurement (how much of the project the test suite actually exercises —
# a quality signal for the oracle; complements the anti-reward-hack sabotage check). APPEND it to the
# test build's compile+link flags in step 3 (NOT the fuzz build); after `test.sh` runs, merge with
# `llvm-profdata` and report with `llvm-cov`. Empty value is honored (`=`, not `:=`).
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS RUST_DEBUG_FLAGS GO_DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# CSF is eight C++ sources with no third-party deps (upstream CMake just globs src/*.cpp into a
# static lib). Compile them directly, out of tree under mayhem/out (gitignored), WITHOUT
# CSF_USE_OPENMP so every run is deterministic. Idempotent: objects are rebuilt each run.
OUT="$SRC/mayhem/out"
mkdir -p "$OUT/obj-fuzz" "$OUT/obj-test"
SRCS=(c2cdist Cloth Constraint CSF Particle point_cloud Rasterization XYZReader)

# 1) The library itself, instrumented with the sanitizers + DWARF-3, plus SanCov for libFuzzer.
for s in "${SRCS[@]}"; do
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -O1 -std=c++11 -I"$SRC/src" \
    -c "$SRC/src/$s.cpp" -o "$OUT/obj-fuzz/$s.o"
done
rm -f "$OUT/libCSF_fuzz.a"
ar rcs "$OUT/libCSF_fuzz.a" "$OUT"/obj-fuzz/*.o
$CXX $SANITIZER_FLAGS $DEBUG_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$OUT/lsan_off.o"
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/standalone_main.o"

# 2) Harnesses: libFuzzer binary + run-once standalone reproducer each.
for h in fuzz_csf_xyz fuzz_csf_params; do
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS -O1 -std=c++11 -I"$SRC/src" -I"$SRC/mayhem/harnesses" \
    -c "$SRC/mayhem/harnesses/$h.cpp" -o "$OUT/$h.o"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE "$OUT/$h.o" "$OUT/lsan_off.o" \
    "$OUT/libCSF_fuzz.a" -lm -o "$OUT/$h"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "$OUT/standalone_main.o" "$OUT/$h.o" "$OUT/lsan_off.o" \
    "$OUT/libCSF_fuzz.a" -lm -o "$OUT/$h-standalone"
done

# 3) Functional self-test (upstream has no C++ tests; its Python test is step 4): the library + mayhem/csf_selftest.cpp with
#    normal flags, no sanitizers. mayhem/test.sh runs it.
for s in "${SRCS[@]}"; do
  $CXX -O2 -std=c++11 $COVERAGE_FLAGS -I"$SRC/src" -c "$SRC/src/$s.cpp" -o "$OUT/obj-test/$s.o"
done
$CXX -O2 -std=c++11 $COVERAGE_FLAGS -I"$SRC/src" "$SRC/mayhem/csf_selftest.cpp" "$OUT"/obj-test/*.o \
  -lm -o "$OUT/csf_selftest"

# 4) Upstream's Python extension _CSF (setup.py: the checked-in SWIG wrapper + src/*.cpp, -fopenmp),
#    normal flags, for python/tests/csf_test.py. Built with gcc because setup.py passes -fopenmp and
#    the base ships libgomp, not libomp. Output stays under mayhem/out/py (gitignored); test.sh puts
#    its lib dir on PYTHONPATH.
rm -rf "$OUT/py"
CC=gcc CXX=g++ python3 setup.py -q build --build-base "$OUT/py" \
  --build-lib "$OUT/py/lib" --build-temp "$OUT/py/tmp"
test -f "$OUT/py/lib/CSF.py" && ls "$OUT"/py/lib/_CSF*.so >/dev/null

echo "built: $(ls "$OUT")"
