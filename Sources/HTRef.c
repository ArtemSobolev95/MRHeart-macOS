//
//  HTRef.c — see HTRef.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#include "HTRef.h"
#include <math.h>
#include <string.h>

double ht_bsa(double height, double weight) { return height > 0 && weight > 0 ? sqrt(height * weight / 3600) : 0; }
int ht_is_child(const HTPerson *p) { return p->age >= 0 && p->age < 18; }

// Lower and upper limit: men, women. SCMR 2025, table 3 (LV) and table 9 (RV).
static const double kAdult[HT_PARAMETERS][4] = {
    [HT_LVEDV] = {81, 204, 68, 158},   [HT_LVEDVI] = {49, 102, 46, 90},
    [HT_LVESV] = {17, 88, 14, 63},     [HT_LVESVI] = {11, 44, 11, 36},
    [HT_LVSV] = {53, 128, 45, 103},    [HT_LVSVI] = {30, 64, 29, 60},
    [HT_LVEF] = {51, 77, 54, 79},
    [HT_LVM] = {60, 150, 47, 101},     [HT_LVMI] = {39, 72, 33, 56},
    [HT_LVMVR] = {0.5, 1.3, 0.6, 1.0},
    [HT_LVCO] = {3.6, 8.6, 2.9, 7.0},  [HT_LVCI] = {1.9, 4.4, 1.8, 4.2},
    [HT_RVEDV] = {74, 231, 59, 172},   [HT_RVEDVI] = {47, 116, 44, 99},
    [HT_RVESV] = {26, 104, 17, 75},    [HT_RVESVI] = {16, 52, 13, 43},
    [HT_RVSV] = {33, 146, 32, 109},    [HT_RVSVI] = {21, 76, 25, 64},
    [HT_RVEF] = {44, 72, 47, 75},
};

// 5th and 95th centile by height, from 110 (boys) or 120 cm (girls) in steps of 10 cm.
typedef struct { double low[10], high[10]; } Centiles;
enum { C_LVEDV, C_LVESV, C_LVSV, C_LVM, C_RVEDV, C_RVESV, C_RVSV, C_COUNT };
static const Centiles kBoys[C_COUNT] = {                       // 110…200 cm
    {{47, 55, 65, 75, 88, 102, 118, 136, 157, 181}, {93, 108, 119, 130, 147, 167, 191, 220, 255, 295}},
    {{16, 19, 23, 27, 33, 39, 45, 53, 63, 73},      {29, 36, 43, 52, 64, 77, 93, 113, 137, 165}},
    {{19, 28, 36, 44, 51, 59, 67, 76, 84, 93},      {38, 50, 62, 75, 88, 101, 114, 126, 138, 150}},
    {{24, 28, 34, 40, 47, 56, 66, 78, 92, 108},     {39, 47, 56, 68, 82, 99, 120, 145, 175, 212}},
    {{46, 55, 64, 76, 89, 104, 121, 140, 160, 180}, {81, 95, 111, 129, 151, 177, 209, 247, 292, 345}},
    {{16, 20, 24, 29, 35, 42, 51, 61, 73, 88},      {32, 39, 47, 57, 70, 85, 103, 126, 153, 186}},
    {{26, 30, 35, 41, 48, 55, 64, 74, 85, 98},      {56, 62, 68, 77, 87, 99, 113, 129, 149, 171}},
};
static const Centiles kGirls[C_COUNT] = {                      // 120…180 cm
    {{17, 37, 56, 75, 95, 114, 132},  {94, 107, 121, 135, 150, 164, 179}},
    {{13, 19, 25, 31, 37, 43, 49},    {39, 46, 53, 60, 68, 75, 82}},
    {{14, 23, 32, 41, 49, 58, 67},    {44, 55, 67, 78, 90, 102, 113}},
    {{20, 27, 34, 41, 48, 54, 60},    {47, 58, 69, 81, 92, 104, 116}},
    {{26, 43, 60, 77, 94, 110, 127},  {81, 100, 119, 138, 157, 176, 195}},
    {{21, 26, 29, 30, 36, 48, 62},    {25, 36, 50, 65, 75, 79, 81}},
    {{15, 24, 32, 40, 48, 56, 63},    {41, 53, 66, 78, 91, 104, 117}},
};

// a (male, female), b, SD of log10(value). The paper prints the SD without its base; base 10 is what reproduces the
// spread of its curves and agrees with the centiles above (base e would give half the width).
static const double kPower[C_COUNT][4] = {
    {77.5, 67.8, 1.380, 0.0426}, {29.7, 26.1, 1.370, 0.0647}, {47.4, 41.7, 1.394, 0.0500}, {53, 45.2, 1.304, 0.0475},
    {83.8, 72.7, 1.469, 0.0499}, {35.3, 30.2, 1.559, 0.0737}, {48.2, 42.1, 1.407, 0.0524},
};

// The volume or mass behind a parameter, and whether it is divided by the BSA. -1 if there is none.
static int column(HTParameter q, int *indexed)
{
    *indexed = q == HT_LVEDVI || q == HT_LVESVI || q == HT_LVSVI || q == HT_LVMI || q == HT_RVEDVI || q == HT_RVESVI || q == HT_RVSVI;
    switch (q) {
        case HT_LVEDV: case HT_LVEDVI: return C_LVEDV;
        case HT_LVESV: case HT_LVESVI: return C_LVESV;
        case HT_LVSV: case HT_LVSVI: return C_LVSV;
        case HT_LVM: case HT_LVMI: return C_LVM;
        case HT_RVEDV: case HT_RVEDVI: return C_RVEDV;
        case HT_RVESV: case HT_RVESVI: return C_RVESV;
        case HT_RVSV: case HT_RVSVI: return C_RVSV;
        default: return -1;
    }
}

static int in_table(const HTPerson *p) { return p->height >= (p->sex == HT_FEMALE ? 120 : 110) && p->height <= (p->sex == HT_FEMALE ? 180 : 200); }

int ht_child_source(const HTPerson *p)
{
    if (p->sex == HT_SEX_UNKNOWN) return HT_SOURCE_NONE;
    int bsa = ht_bsa(p->height, p->weight) > 0;
    if (p->childMethod == HT_CHILD_HEIGHT) return in_table(p) ? HT_SOURCE_HEIGHT : HT_SOURCE_NONE;
    if (p->childMethod == HT_CHILD_BSA) return bsa ? HT_SOURCE_BSA : HT_SOURCE_NONE;
    // Few of the 154 children were shorter than 140 cm: below that, the values by BSA.
    if (in_table(p) && (p->height >= 140 || !bsa)) return HT_SOURCE_HEIGHT;
    return bsa ? HT_SOURCE_BSA : HT_SOURCE_NONE;
}

HTNormal ht_normal(HTParameter q, double value, const HTPerson *p)
{
    HTNormal r;
    memset(&r, 0, sizeof r);
    if (p->sex == HT_SEX_UNKNOWN || p->age < 0) return r;
    int f = p->sex == HT_FEMALE;
    if (!ht_is_child(p)) {
        r.source = HT_SOURCE_ADULT;
        r.low = kAdult[q][f ? 2 : 0];
        r.high = kAdult[q][f ? 3 : 1];
        return r;
    }
    double bsa = ht_bsa(p->height, p->weight);
    if (q == HT_LVEF || q == HT_RVEF) {                        // mean +- 2 SD (Buechel): LV 61.3 +- 4.1, RV 61.8 - 3.6 BSA +- 4.2
        if (q == HT_RVEF && bsa <= 0) return r;
        double mean = q == HT_LVEF ? 61.3 : 61.8 - 3.6 * bsa, sd = q == HT_LVEF ? 4.1 : 4.2;
        r.source = HT_SOURCE_BSA;
        r.low = mean - 2 * sd; r.high = mean + 2 * sd;
        r.hasZ = 1; r.z = (value - mean) / sd;
        return r;
    }
    int indexed, c = column(q, &indexed);
    if (c < 0 || (indexed && bsa <= 0)) return r;
    double divide = indexed ? bsa : 1;
    if (bsa > 0) {
        const double *k = kPower[c];
        double mean = k[f] * pow(bsa, k[2]);
        r.low = mean * pow(10, -2 * k[3]) / divide;
        r.high = mean * pow(10, 2 * k[3]) / divide;
        if (value > 0) { r.hasZ = 1; r.z = log10(value * divide / mean) / k[3]; }
    }
    r.source = ht_child_source(p);
    if (r.source == HT_SOURCE_HEIGHT) {
        const Centiles *t = f ? &kGirls[c] : &kBoys[c];
        int last = f ? 6 : 9;
        double x = (p->height - (f ? 120 : 110)) / 10;
        int i = (int)x;
        if (i >= last) i = last - 1;
        x -= i;
        r.low = (t->low[i] + x * (t->low[i + 1] - t->low[i])) / divide;
        r.high = (t->high[i] + x * (t->high[i + 1] - t->high[i])) / divide;
    }
    if (r.source == HT_SOURCE_NONE) r.low = r.high = 0;
    return r;
}

int ht_wall_normal(int s, int sex, double *low, double *high)  // SCMR 2025, table 45: short axis, end diastole
{
    static const signed char men[16][2] = {{5, 11}, {6, 12}, {6, 11}, {6, 11}, {5, 11}, {5, 11}, {4, 10}, {5, 10}, {6, 11}, {4, 10}, {4, 10}, {4, 10}, {4, 9}, {4, 10}, {4, 9}, {4, 9}};
    static const signed char women[16][2] = {{4, 9}, {5, 10}, {5, 9}, {4, 9}, {4, 9}, {4, 9}, {4, 8}, {4, 8}, {4, 9}, {4, 8}, {3, 8}, {3, 8}, {2, 10}, {3, 8}, {3, 7}, {4, 8}};
    if (s < 0 || s > 15 || sex == HT_SEX_UNKNOWN) return 0;
    const signed char *r = sex == HT_FEMALE ? women[s] : men[s];
    *low = r[0]; *high = r[1];
    return 1;
}
