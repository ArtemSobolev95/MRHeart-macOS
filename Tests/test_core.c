// Clean-up, volumes, segments and normal values on drawn hearts, and the model file.
#include "HTCore.h"
#include "HTRef.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failed = 0;
#define CHECK(what, ok) do { int o = (ok); printf("%s  %s\n", o ? "ok    " : "FAILED", what); failed += !o; } while (0)
#define NEAR(a, b, e) (fabs((a) - (b)) <= (e))

int main(int argc, char **argv)
{
    char err[200] = "";
    HTNet *net = argc > 1 ? htnet_load(argv[1], err, sizeof err) : NULL;
    CHECK("the model file loads", net != NULL);
    // 10 slices of 1 mm pixels. LV centre (100, 100), cavity radius 22, wall 9 mm, thicker (13 mm) towards +x; the RV on the -x side.
    enum { W = 200, H = 200, S = 10 };
    HTSize s = {W, H, 1, 1};
    uint8_t *l = calloc(W * H * S, 1);
    for (int k = 0; k < S; k++) for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        double u = x - 100, v = y - 100, r = hypot(u, v), shrink = 1 - 0.05 * k, wall = u > 0 && fabs(v) < u ? 13 : 9;
        uint8_t *p = &l[(k * H + y) * W + x];
        if (r <= 22 * shrink) *p = HT_LV;
        else if (r <= 22 * shrink + wall) *p = HT_MYO;
        else if (k < 8 && x < 100 && r < 22 * shrink + 9 + 20 && fabs(v) < 25 * shrink) *p = HT_RV;
        if (k == 0 && *p == HT_MYO && fabs(atan2(v, u)) < 2) *p = HT_NONE;        // an open ring: the atrium
        if (hypot(x - 20, y - 20) < 6) *p = HT_LV;                                // a stray spot
    }
    ht_clean(l, S, &s);
    CHECK("a stray spot is removed", l[(3 * H + 20) * W + 20] == HT_NONE);
    CHECK("a slice with wall round less than half of the cavity is no ventricle", ht_area(l, &s, HT_LV) == 0);
    CHECK("the next one is", ht_area(l + W * H, &s, HT_LV) > 12);
    CHECK("the RV against the wall stays", ht_area(l + 2 * W * H, &s, HT_RV) > 3);
    CHECK("the base is found", ht_base_first(l, S, &s) == 1);
    // Image rows run to the patient's left, columns down and to the feet; the RV (-x) is on the patient's right.
    HTAxes a = {{1, 0, 0}, {0, 0.6, -0.8}};
    HTWall w;
    ht_wall(l, S, &s, &a, 1, NULL, &w);
    printf("        mean, mm:");
    for (int i = 0; i < 16; i++) printf(" %.1f", w.mean[i]);
    printf("\n        greatest %.1f mm in segment %d\n", w.greatest, w.greatestSegment + 1);
    CHECK("the RV insertion is found", w.found);
    CHECK("the septum is 9 mm", NEAR(w.mean[1], 9, 0.6) && NEAR(w.mean[2], 9, 0.6));
    CHECK("the thick side is lateral", w.greatestSegment == 4 || w.greatestSegment == 5 || w.greatestSegment == 10 || w.greatestSegment == 11 || w.greatestSegment == 15);
    CHECK("and 13 mm", NEAR(w.greatest, 13, 0.8));
    double before = ht_area(l + 3 * W * H, &s, HT_LV);
    ht_smooth(l + 3 * W * H, &s, 1);
    CHECK("smoothing keeps the area", NEAR(ht_area(l + 3 * W * H, &s, HT_LV), before, 0.02 * before));

    HTPerson man = {HT_MALE, 40, 180, 80, 0}, girl = {HT_FEMALE, 13, 155, 45, 0}, baby = {HT_MALE, 1, 76, 10, 0};
    CHECK("BSA by Mosteller", NEAR(ht_bsa(180, 80), 2, 1e-9));
    CHECK("adult LVEDV", ht_normal(HT_LVEDV, 150, &man).high == 204);
    CHECK("adult RVEF", ht_normal(HT_RVEF, 50, &man).low == 44);
    HTNormal n = ht_normal(HT_LVEDV, 111, &girl);
    CHECK("child by height, between the lines", n.source == HT_SOURCE_HEIGHT && NEAR(n.low, 85, 0.01) && NEAR(n.high, 142.5, 0.01) && n.hasZ);
    n = ht_normal(HT_LVEDV, 77.5 * pow(ht_bsa(76, 10), 1.38), &baby);
    CHECK("small child by BSA, mean has z 0", n.source == HT_SOURCE_BSA && NEAR(n.z, 0, 1e-9));
    // The two sets for children should roughly agree where both apply.
    for (int q = 0; q < HT_PARAMETERS; q++) {
        HTPerson p = girl;
        p.childMethod = HT_CHILD_HEIGHT; HTNormal h = ht_normal(q, 100, &p);
        p.childMethod = HT_CHILD_BSA; HTNormal b = ht_normal(q, 100, &p);
        if (h.source && b.source) printf("        parameter %2d: by height %5.0f-%-5.0f by BSA %5.0f-%.0f\n", q, h.low, h.high, b.low, b.high);
    }
    htnet_free(net);
    free(l);
    printf(failed ? "%d FAILED\n" : "all passed\n", failed);
    return failed;
}
