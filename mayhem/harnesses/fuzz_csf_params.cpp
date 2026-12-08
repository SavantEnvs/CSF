// Fuzz the CSF filter through its programmatic API with attacker-chosen parameters (the
// params.cfg surface: slop_smooth, time_step, class_threshold, cloth_resolution, rigidness,
// iterations) and a binary point cloud: CSF::setPointCloud -> do_filtering + do_cloth_export.
#include <cstdint>
#include <cstring>
#include <iostream>
#include <vector>
#include <fuzzer/FuzzedDataProvider.h>
#include "CSF.h"
#include "csf_guard.h"

// A parameter double: usually from a realistic range (upstream defaults: time_step 0.65,
// class_threshold 0.5), so the cloth moves by finite amounts and the threshold splits the cloud.
// FuzzedDataProvider's full-range ConsumeFloatingPoint only yields 0 or |v| >= ~1e289, so a
// selector byte picks either the range or 8 raw bytes (any bit pattern: NaN, inf, denormals, huge).
static double param_double(FuzzedDataProvider &fdp, double lo, double hi) {
    if (fdp.ConsumeBool()) {
        uint64_t bits = fdp.ConsumeIntegral<uint64_t>();
        double v;
        std::memcpy(&v, &bits, sizeof v);
        return v;
    }
    return fdp.ConsumeFloatingPointInRange<double>(lo, hi);
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    csf_quiet();
    FuzzedDataProvider fdp(data, size);
    CSF c;
    c.params.bSloopSmooth     = fdp.ConsumeBool();
    c.params.time_step        = param_double(fdp, -1.0, 10.0);
    c.params.class_threshold  = param_double(fdp, -1.0, 10.0);
    c.params.cloth_resolution = fdp.ConsumeFloatingPointInRange<double>(-1.0, 16.0);
    c.params.rigidness        = fdp.ConsumeIntegralInRange<int>(0, 20);   // params.cfg: atoi, any int
    c.params.interations      = fdp.ConsumeIntegralInRange<int>(0, 50);   // bounded for exec speed
    bool export_cloth = fdp.ConsumeBool();

    std::vector<csf::Point> pts;
    while (fdp.remaining_bytes() >= 3 * sizeof(double)) {
        // Coordinates from a LiDAR-tile-sized range; the grid guard still applies.
        double x = fdp.ConsumeFloatingPointInRange<double>(-512.0, 512.0);
        double y = fdp.ConsumeFloatingPointInRange<double>(-512.0, 512.0);
        double z = fdp.ConsumeFloatingPointInRange<double>(-512.0, 512.0);
        pts.emplace_back(x, y, z);
    }
    c.setPointCloud(pts);
    if (!csf_grid_ok(c)) return -1;

    if (export_cloth) {
        std::vector<double> cloth = c.do_cloth_export();
        (void)cloth;
    } else {
        std::vector<int> ground, off_ground;
        c.do_filtering(ground, off_ground, false);
    }
    return 0;
}
