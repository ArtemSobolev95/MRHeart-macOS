//
//  HTNet.h — runs MONAI's ventricular_short_axis_3label network (2D residual U-Net) on the CPU, in plain C.
//  No Python, no PyTorch: only a matrix multiplication (Accelerate on the Mac).
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  The network and its weights: Eric Kerfoot, King's College London, MIT licence (see Sources/Model/README.md).
//
#ifndef HTNET_H
#define HTNET_H

typedef struct HTNet HTNet;

#define HTNET_SIZE 256
#define HTNET_CLASSES 4         // background, LV cavity, myocardium, RV cavity

// NULL on failure, with a message in err.
HTNet *htnet_load(const char *path, char *err, int errlen);
void htnet_free(HTNet *net);

// in: 256 x 256 values, 0…1. out: 4 x 256 x 256 probabilities. 0 on success, -1 out of memory.
// Safe to call from several threads at once with the same net.
int htnet_run(const HTNet *net, const float *in, float *out);

#endif
