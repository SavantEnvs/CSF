#!/usr/bin/env python3
"""Write the csf_params seeds (mayhem/csf_params/testsuite/*.bin) for fuzz_csf_params.cpp.

FuzzedDataProvider reads every value used by that harness from the END of the buffer
(ConsumeIntegral / ConsumeBool / ConsumeProbability), so a seed is the harness's consumption
stream reversed. Each seed is the self-test scene (21x21 ground plane at height 0, 1 m spacing,
plus a 3x3 roof 6 m up) with upstream-like parameters.

    python3 -I mayhem/csf_params/gen_seeds.py   # rewrites the testsuite directory
"""
import os
import struct

U64 = (1 << 64) - 1


def u64(v):  # ConsumeIntegral<uint64_t>: first byte read is the most significant
    return list(struct.pack(">Q", v))


def prob(v, lo, hi):  # ConsumeFloatingPointInRange<double>(lo, hi)
    return u64(round((v - lo) / (hi - lo) * U64))


def seed(smooth, time_step, threshold, resolution, rigidness, iterations, export, pts):
    s = [int(smooth)]
    for v in (time_step, threshold):  # param_double: selector byte 0 = realistic range
        s += [0] + prob(v, -1.0, 10.0)
    s += prob(resolution, -1.0, 16.0)
    s += [rigidness, iterations, int(export)]  # ranges 0..20, 0..50: one byte each
    for p in pts:
        for c in p:
            s += prob(c, -512.0, 512.0)
    return bytes(reversed(s))


def scene():
    pts = [(i, j, 0.0) for i in range(21) for j in range(21)]
    pts += [(i + 0.5, j + 0.5, 6.0) for i in range(9, 12) for j in range(9, 12)]
    return pts


SEEDS = {
    # name: smooth, time_step, class_threshold, resolution, rigidness, iterations, export
    "plane_roof_default.bin": (False, 0.65, 0.5, 1.0, 3, 20, False),
    "plane_roof_smooth.bin": (True, 0.65, 0.5, 0.5, 2, 30, False),
    "plane_roof_export.bin": (False, 0.65, 0.5, 2.0, 1, 20, True),
}

if __name__ == "__main__":
    out = os.path.join(os.path.dirname(os.path.abspath(__file__)), "testsuite")
    os.makedirs(out, exist_ok=True)
    for name, args in SEEDS.items():
        with open(os.path.join(out, name), "wb") as f:
            f.write(seed(*args, scene()))
