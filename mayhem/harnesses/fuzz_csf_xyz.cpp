// Fuzz the XYZ text point-cloud format end to end through the public CSF API:
//   CSF::readPointsFromFile (read_xyz) -> CSF::do_filtering (cloth build, rasterization,
//   simulation, movable filter, cloud-to-cloud classification) -> CSF::savePoints.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>
#include <iostream>
#include "CSF.h"
#include "csf_guard.h"

static std::string scratch_dir() {
    const char *t = getenv("TMPDIR");
    return (t && *t) ? t : "/tmp";
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    csf_quiet();
    std::string path = scratch_dir() + "/csf_xyz_XXXXXX";
    int fd = mkstemp(&path[0]);
    if (fd < 0) return 0;
    size_t off = 0;
    while (off < size) {
        ssize_t n = write(fd, data + off, size - off);
        if (n <= 0) break;
        off += (size_t)n;
    }
    close(fd);

    CSF c;                       // default parameters, as the demo/params.cfg ship them
    c.params.interations = 30;   // simulation steps: bounded for exec speed (default 500)
    c.readPointsFromFile(path);
    unlink(path.c_str());
    if (!csf_grid_ok(c)) return -1;

    std::vector<int> ground, off_ground;
    c.do_filtering(ground, off_ground, false);   // false: don't write cloth_nodes.txt to cwd
    c.savePoints(ground, "/dev/null");
    c.savePoints(off_ground, "/dev/null");
    return 0;
}
