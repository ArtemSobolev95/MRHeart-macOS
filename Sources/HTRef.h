//
//  HTRef.h — MR Heart: normal values, in plain C.
//
//  Papillary muscles and trabeculae belong to the cavity and not to the mass, as the network draws them; only
//  reference values measured in that way are used.
//
//  Adults (18 and over): Kawel-Boehm N, et al. Society for Cardiovascular Magnetic Resonance reference values
//    ("normal values") in cardiovascular magnetic resonance: 2025 update. J Cardiovasc Magn Reson 2025;27:101853,
//    tables 3, 9 and 45 (CC BY 4.0). Limits as printed there.
//  Children: the same paper, tables 24, 26, 28, 30 and 32: centiles by height, 154 children, 13.9 +- 2.8 years
//    (Voges I, et al. J Magn Reson Imaging 2023;57:774-788);
//    and Valsangiacomo Buechel ER, et al. J Cardiovasc Magn Reson 2009;11:19: 50 children from 7 months to 18 years,
//    normal value = a BSA^b, BSA by Mosteller.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#ifndef HTREF_H
#define HTREF_H

typedef enum {
    HT_LVEDV, HT_LVEDVI, HT_LVESV, HT_LVESVI, HT_LVSV, HT_LVSVI, HT_LVEF, HT_LVM, HT_LVMI, HT_LVMVR, HT_LVCO, HT_LVCI,
    HT_RVEDV, HT_RVEDVI, HT_RVESV, HT_RVESVI, HT_RVSV, HT_RVSVI, HT_RVEF, HT_PARAMETERS
} HTParameter;

enum { HT_SEX_UNKNOWN = 0, HT_MALE = 1, HT_FEMALE = 2 };
enum { HT_CHILD_AUTO = 0, HT_CHILD_HEIGHT = 1, HT_CHILD_BSA = 2 };       // which children's values give the range
enum { HT_SOURCE_NONE = 0, HT_SOURCE_ADULT, HT_SOURCE_HEIGHT, HT_SOURCE_BSA };

typedef struct {
    int sex;
    double age;              // years; < 0 unknown
    double height, weight;   // cm, kg; 0 unknown
    int childMethod;
} HTPerson;

typedef struct {
    int source;              // HT_SOURCE_NONE: no range for this value and person
    double low, high;        // the normal range
    int hasZ;
    double z;                // children, by BSA
} HTNormal;

double ht_bsa(double height, double weight);     // Mosteller, m^2; 0 if unknown
int ht_is_child(const HTPerson *p);
int ht_child_source(const HTPerson *p);          // the source in use for a child: HT_SOURCE_HEIGHT, HT_SOURCE_BSA or HT_SOURCE_NONE
HTNormal ht_normal(HTParameter q, double value, const HTPerson *p);

// Wall thickness of segment 0…15 in end diastole, adults, mm. 0 if there is no value.
int ht_wall_normal(int segment, int sex, double *low, double *high);

#endif
