// Known-answer functional tests for the CSF library (upstream ships no C++ tests).
// Each case prints "PASS <name>" or "FAIL <name>: <why>"; mayhem/test.sh counts them.
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>
#include "CSF.h"

static int fails = 0;
static void report(const char *name, bool ok, const std::string &why = "") {
    if (ok) printf("PASS %s\n", name);
    else { printf("FAIL %s: %s\n", name, why.c_str()); fails++; }
}

// 21x21 flat ground at z=0 (1 m spacing) plus 9 "roof" points 6 m above it.
static std::vector<csf::Point> scene(std::vector<int> &expect_ground, std::vector<int> &expect_off) {
    std::vector<csf::Point> pts;
    for (int i = 0; i <= 20; i++)
        for (int j = 0; j <= 20; j++) {
            expect_ground.push_back((int)pts.size());
            pts.emplace_back(i, j, 0.0);
        }
    for (int i = 9; i <= 11; i++)
        for (int j = 9; j <= 11; j++) {
            expect_off.push_back((int)pts.size());
            pts.emplace_back(i + 0.5, j + 0.5, 6.0);
        }
    return pts;
}

static std::string tmpdir() { const char *t = getenv("TMPDIR"); return (t && *t) ? t : "/tmp"; }

int main() {
    std::cout.setstate(std::ios::failbit);  // library progress chatter

    // 1. ground/off-ground classification of a synthetic scene via setPointCloud(vector)
    std::vector<int> eg, eo;
    std::vector<csf::Point> pts = scene(eg, eo);
    {
        CSF c; c.params.interations = 500; c.params.bSloopSmooth = false;
        c.setPointCloud(pts);
        std::vector<int> g, o;
        c.do_filtering(g, o, false);
        std::sort(g.begin(), g.end()); std::sort(o.begin(), o.end());
        std::ostringstream w; w << "ground=" << g.size() << " off=" << o.size();
        report("classify_flat_scene", g == eg && o == eo, w.str());
    }
    // 2. the same scene through the MATLAB column-major setPointCloud(double*, rows)
    {
        int n = (int)pts.size();
        std::vector<double> m(3 * n);
        for (int i = 0; i < n; i++) { m[i] = pts[i].x; m[i + n] = pts[i].y; m[i + 2 * n] = pts[i].z; }
        CSF c; c.params.interations = 500; c.params.bSloopSmooth = true;
        c.setPointCloud(m.data(), n);
        std::vector<int> g, o;
        c.do_filtering(g, o, false);
        std::sort(g.begin(), g.end()); std::sort(o.begin(), o.end());
        std::ostringstream w; w << "ground=" << g.size() << " off=" << o.size();
        report("classify_matlab_layout_slope_smooth", g == eg && o == eo, w.str());
    }
    // 3. XYZ reader: axis convention (x, -z, y) and line parsing
    std::string in = tmpdir() + "/csf_selftest_in.xyz";
    {
        std::ofstream f(in); f << "1.5 2.25 -3\n4 5 6\n  7\t8\t9  \n";
    }
    CSF r; r.readPointsFromFile(in);
    {
        csf::PointCloud &pc = r.getPointCloud();
        bool ok = pc.size() == 3 && pc[0].x == 1.5 && pc[0].y == 3.0 && pc[0].z == 2.25 &&
                  pc[1].x == 4 && pc[1].y == -6 && pc[1].z == 5 && pc[2].x == 7 && pc[2].y == -9 && pc[2].z == 8;
        std::ostringstream w; w << "size=" << pc.size();
        report("read_xyz_axes", ok, w.str());
    }
    // 4. savePoints writes the selected points back in file axis order
    {
        std::string out = tmpdir() + "/csf_selftest_out.xyz";
        r.savePoints({2, 0}, out);
        std::ifstream f(out); std::stringstream ss; ss << f.rdbuf();
        std::string want = "7.00000000\t8.00000000\t9.00000000\n1.50000000\t2.25000000\t-3.00000000\n";
        report("save_points_format", ss.str() == want, "got [" + ss.str() + "]");
        remove(out.c_str());
    }
    remove(in.c_str());
    // 5. cloth export: grid size and the cloth settles on the flat ground
    {
        CSF c; c.params.interations = 500; c.params.bSloopSmooth = false;
        c.setPointCloud(pts);
        std::vector<double> v = c.do_cloth_export();
        // width = floor(20/1)+4 = 24, height = 24 -> 576 particles x 3
        bool ok = v.size() == 576 * 3;
        double maxabs = 0;
        // centre particle (row 12, col 12): its z (file-space height) is near 0
        if (ok) { size_t k = (12 * 24 + 12) * 3; maxabs = std::fabs(v[k + 2]); ok = maxabs < 0.5; }
        std::ostringstream w; w << "size=" << v.size() << " centre_h=" << maxabs;
        report("cloth_export_grid", ok, w.str());
    }
    // 6. class_threshold: a huge threshold classifies every point as ground
    {
        CSF c; c.params.interations = 500; c.params.class_threshold = 100.0;
        c.setPointCloud(pts);
        std::vector<int> g, o;
        c.do_filtering(g, o, false);
        std::ostringstream w; w << "ground=" << g.size() << " off=" << o.size();
        report("class_threshold_all_ground", g.size() == pts.size() && o.empty(), w.str());
    }
    printf("DONE %d failures\n", fails);
    return fails ? 1 : 0;
}
