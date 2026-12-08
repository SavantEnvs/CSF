// Shared input bound for the CSF harnesses: a resource limit, not an input-validity filter.
//
// CSF::do_cloth() sizes the cloth from the data itself:
//   width  = floor((bbMax.x - bbMin.x) / cloth_resolution) + 4
//   height = floor((bbMax.z - bbMin.z) / cloth_resolution) + 4
// and allocates width*height particles (Cloth ctor, particles.resize). Memory and time grow with
// (extent / resolution)^2, so the harness caps the cells per axis (like libFuzzer's -max_len),
// using only the public CSF::getPointCloud(). The cap applies only to a finite extent and bounds its
// magnitude: a negative resolution gives a negative grid, and two large negative axes multiply into
// an equally large allocation. Everything else reaches the library unmodified -- NaN/inf
// coordinates (read_xyz uses atof), a zero, negative or non-finite resolution -- because CSF
// documents none of them as a precondition.
#pragma once
#include <cmath>
#include "CSF.h"

static const double kMaxCellsPerAxis = 64.0;

static inline bool csf_grid_ok(CSF &c) {
    csf::PointCloud &pc = c.getPointCloud();
    if (pc.empty()) return true;
    double res = c.params.cloth_resolution;
    double minx = pc[0].x, maxx = pc[0].x, minz = pc[0].z, maxz = pc[0].z;
    for (const csf::Point &p : pc) {
        minx = std::fmin(minx, p.x); maxx = std::fmax(maxx, p.x);
        minz = std::fmin(minz, p.z); maxz = std::fmax(maxz, p.z);
    }
    double w = (maxx - minx) / res, h = (maxz - minz) / res;
    if (std::isfinite(w) && std::fabs(w) >= kMaxCellsPerAxis) return false;
    if (std::isfinite(h) && std::fabs(h) >= kMaxCellsPerAxis) return false;
    return true;
}

// The library logs progress to std::cout on every call; silence it once (process-global, read-only
// afterwards) so the fuzzer is not I/O bound.
static inline void csf_quiet() {
    static bool done = false;
    if (!done) { std::cout.setstate(std::ios::failbit); done = true; }
}
