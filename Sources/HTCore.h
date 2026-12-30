//
//  HTCore.h — MR Heart: everything that does not need the viewer, in plain C.
//  Segmentation of short-axis cine images around the network, clean-up of the labels, volumes,
//  the 17 segments and wall thickness.
//
//  Labels: one byte per pixel, rows top to bottom. A phase is n slices one after another.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#ifndef HTCORE_H
#define HTCORE_H

#include "HTNet.h"
#include <stdint.h>

enum { HT_NONE = 0, HT_LV = 1, HT_MYO = 2, HT_RV = 3, HT_LABELS = 4 };

typedef struct { int w, h; double sx, sy; } HTSize;             // pixels, and mm per pixel

// ---- Segmentation ----

typedef struct { double x, y, diameter; } HTPlace;              // LV centre (mm from the image corner), epicardial diameter (mm)

// Finds the heart on the slices of one phase. images: n slices of w*h floats. 1 found, 0 not found, -1 no memory.
int ht_locate(const HTNet *net, const float *const *images, int n, const HTSize *s, HTPlace *place);

// One image -> labels (w*h), as the network sees them: the mean of 8 looks (2 scales x 4 rotations).
// 0 on success, -1 no memory. Thread-safe.
int ht_segment(const HTNet *net, const float *image, const HTSize *s, const HTPlace *place, uint8_t *labels);

// Applies anatomy to one phase: one ventricle per slice, followed from the middle to both ends; the LV ends at
// the base where myocardium surrounds less than half of its cavity; the RV must lie against the LV and is kept
// where the LV is. 0 on success, -1 no memory.
int ht_clean(uint8_t *labels, int n, const HTSize *s);

// The part of the way round the LV cavity (0…1) where myocardium borders it. 0 without a cavity.
double ht_ring(const uint8_t *labels, const HTSize *s);

// 1 if the first slice is the basal end, 0 if the last one is (from the cavity areas of one phase).
int ht_base_first(const uint8_t *labels, int n, const HTSize *s);

// A label's edge smoothed on one image, without changing its area much.
void ht_smooth(uint8_t *labels, const HTSize *s, double mm);

double ht_area(const uint8_t *labels, const HTSize *s, int label);     // cm^2

// ---- Segments ----

#define HT_SEGMENTS 17
typedef struct {
    double mean[HT_SEGMENTS], max[HT_SEGMENTS];     // wall thickness, mm; 0 = not measured (the 17th never is)
    double greatest;                                // the thickest place, and where
    int greatestSegment, greatestSlice;             // 0…16; -1 if none
    int slices[3];                                  // slices taken as basal, mid, apical
    int found;                                      // 1 if the RV insertion was found, so that the numbering is right
} HTWall;

// Direction cosines of the image rows and columns in the patient (x left, y posterior, z superior).
typedef struct { double row[3], col[3]; } HTAxes;

// on: which slices count for the LV (n bytes, NULL = all).
void ht_wall(const uint8_t *labels, int n, const HTSize *s, const HTAxes *axes, int baseFirst, const uint8_t *on, HTWall *out);

#endif
