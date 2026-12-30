//
//  HTNet.c — see HTNet.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#include "HTNet.h"
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <Accelerate/Accelerate.h>
#else
#include <cblas.h>
#endif

enum { LEVELS = 4, TENSORS = (LEVELS + 1) * 3 + LEVELS * 2 };

typedef struct {
    int transposed, cin, cout, k;       // k: 1 or 3
    float slope;                        // PReLU slope after an instance normalisation; NAN = neither
    float *w, *b;                       // cout x (cin * k^2); cout
} Conv;

struct HTNet { Conv c[TENSORS]; };

static const int kWidth[LEVELS + 1] = {16, 32, 64, 128, 256};

void htnet_free(HTNet *net)
{
    if (!net) return;
    for (int i = 0; i < TENSORS; i++) { free(net->c[i].w); free(net->c[i].b); }
    free(net);
}

// The shape every tensor must have, so that a damaged file is refused instead of read out of bounds.
static Conv expected(int i)
{
    Conv e = {0, 0, 0, 3, 0, NULL, NULL};
    if (i < (LEVELS + 1) * 3) {                         // encoder and bottom: two convolutions, then the residual one
        int l = i / 3, u = i % 3, in = l ? kWidth[l - 1] : 1;
        e.cout = kWidth[l];
        e.cin = u == 1 ? e.cout : in;
        if (l == LEVELS && u == 2) e.k = 1;
        return e;
    }
    i -= (LEVELS + 1) * 3;
    int l = LEVELS - 1 - i / 2, out = l ? kWidth[l - 1] : HTNET_CLASSES;
    e.cout = out;
    e.transposed = i % 2 == 0;
    e.cin = !e.transposed ? out : l == LEVELS - 1 ? kWidth[l] + kWidth[LEVELS] : 2 * kWidth[l];
    return e;
}

static int read_conv(FILE *f, Conv *c, const Conv *e)
{
    int32_t h[4];
    if (fread(h, 4, 4, f) != 4 || fread(&c->slope, 4, 1, f) != 1) return 0;
    if (h[0] != e->transposed || h[1] != e->cin || h[2] != e->cout || h[3] != e->k) return 0;
    c->transposed = h[0]; c->cin = h[1]; c->cout = h[2]; c->k = h[3];
    size_t per = (size_t)c->cin * (size_t)(c->k * c->k), out = (size_t)c->cout, n = per * out;
    float *scale = malloc(sizeof(float) * out);
    int8_t *q = malloc(n);
    c->b = malloc(sizeof(float) * out);
    c->w = malloc(sizeof(float) * n);
    int ok = scale && q && c->b && c->w && fread(scale, 4, out, f) == out && fread(c->b, 4, out, f) == out && fread(q, 1, n, f) == n;
    if (ok) for (size_t o = 0; o < out; o++) for (size_t i = 0; i < per; i++) c->w[o * per + i] = scale[o] * (float)q[o * per + i];
    free(scale); free(q);
    return ok;
}

HTNet *htnet_load(const char *path, char *err, int errlen)
{
    FILE *f = fopen(path, "rb");
    if (!f) { snprintf(err, (size_t)errlen, "the model file cannot be opened"); return NULL; }
    char magic[8];
    HTNet *net = calloc(1, sizeof *net);
    int ok = net && fread(magic, 1, 8, f) == 8 && !memcmp(magic, "HTNET001", 8);
    for (int i = 0; ok && i < TENSORS; i++) { Conv e = expected(i); ok = read_conv(f, &net->c[i], &e); }
    fclose(f);
    if (!ok) { snprintf(err, (size_t)errlen, "the model file is damaged"); htnet_free(net); return NULL; }
    return net;
}

// Bias, instance normalisation and PReLU.
static void finish(const Conv *c, float *x, long n)
{
    for (int o = 0; o < c->cout; o++) {
        float *p = x + (long)o * n, s = c->slope;
        if (isnan(s)) { float b = c->b[o]; for (long i = 0; i < n; i++) p[i] += b; continue; }
        double m = 0, v = 0;                            // the bias drops out of the normalisation
        for (long i = 0; i < n; i++) m += p[i];
        m /= (double)n;
        for (long i = 0; i < n; i++) { double d = p[i] - m; v += d * d; }
        float mean = (float)m, r = (float)(1 / sqrt(v / (double)n + 1e-5));
        for (long i = 0; i < n; i++) { float t = (p[i] - mean) * r; p[i] = t > 0 ? t : t * s; }
    }
}

// x: cin x n^2 -> y: cout x m^2, m = n / stride. Padding 1 for k = 3, 0 for k = 1.
static int conv(const Conv *c, const float *x, int n, int stride, float *y)
{
    int m = n / stride, k = c->k, r = k / 2;
    long rows = (long)c->cin * k * k, plane = (long)m * m;
    float *col = malloc(sizeof(float) * (size_t)(rows * plane)), *dst = col;
    if (!col) return -1;
    for (int ch = 0; ch < c->cin; ch++) {
        const float *src = x + (long)ch * n * n;
        for (int b = -r; b <= r; b++) for (int e = -r; e <= r; e++, dst += plane)
            for (int i = 0; i < m; i++) {
                float *row = dst + (long)i * m;
                int yy = i * stride + b;
                if (yy < 0 || yy >= n) { memset(row, 0, sizeof(float) * (size_t)m); continue; }
                const float *s = src + (long)yy * n;
                if (stride == 1) {
                    int lo = e < 0 ? -e : 0, hi = e > 0 ? n - e : n;
                    for (int j = 0; j < lo; j++) row[j] = 0;
                    memcpy(row + lo, s + lo + e, sizeof(float) * (size_t)(hi - lo));
                    for (int j = hi; j < m; j++) row[j] = 0;
                } else for (int j = 0; j < m; j++) { int xx = j * stride + e; row[j] = (xx < 0 || xx >= n) ? 0 : s[xx]; }
            }
    }
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, c->cout, (int)plane, (int)rows, 1.0f, c->w, (int)rows, col, (int)plane, 0.0f, y, (int)plane);
    free(col);
    finish(c, y, plane);
    return 0;
}

// Transposed convolution, stride 2, padding 1, output padding 1: m = 2 n.
static int conv_up(const Conv *c, const float *x, int n, float *y)
{
    int m = 2 * n;
    long rows = (long)c->cout * 9, plane = (long)n * n, out = (long)m * m;
    float *wt = malloc(sizeof(float) * (size_t)(rows * c->cin)), *col = malloc(sizeof(float) * (size_t)(rows * plane));
    if (!wt || !col) { free(wt); free(col); return -1; }
    for (int o = 0; o < c->cout; o++) for (int i = 0; i < c->cin; i++) for (int t = 0; t < 9; t++)
        wt[((long)o * 9 + t) * c->cin + i] = c->w[((long)o * c->cin + i) * 9 + t];
    cblas_sgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans, (int)rows, (int)plane, c->cin, 1.0f, wt, c->cin, x, (int)plane, 0.0f, col, (int)plane);
    memset(y, 0, sizeof(float) * (size_t)(out * c->cout));
    const float *src = col;
    for (int o = 0; o < c->cout; o++) for (int b = -1; b <= 1; b++) for (int e = -1; e <= 1; e++, src += plane)
        for (int i = 0; i < n; i++) {
            int yy = 2 * i + b;
            if (yy < 0) continue;
            float *row = y + (long)o * out + (long)yy * m;
            const float *s = src + (long)i * n;
            for (int j = (e < 0 ? 1 : 0); j < n; j++) row[2 * j + e] += s[j];
        }
    free(wt); free(col);
    finish(c, y, out);
    return 0;
}

static float *channels(int c, int n) { return malloc(sizeof(float) * (size_t)c * (size_t)n * (size_t)n); }

// Two convolutions plus the residual one. The caller frees the result; NULL on failure.
static float *res_unit(const Conv *c, const float *x, int n, int stride)
{
    int m = n / stride;
    long total = (long)c->cout * m * m;
    float *a = channels(c->cout, m), *b = channels(c->cout, m);
    int bad = !a || !b || conv(&c[0], x, n, stride, a) || conv(&c[1], a, m, 1, b) || conv(&c[2], x, n, stride, a);
    if (!bad) for (long i = 0; i < total; i++) a[i] += b[i];
    free(b);
    if (bad) { free(a); return NULL; }
    return a;
}

int htnet_run(const HTNet *net, const float *in, float *out)
{
    float *skip[LEVELS] = {0}, *x = NULL;
    int n = HTNET_SIZE, status = -1;
    for (int l = 0; l < LEVELS; l++) {
        skip[l] = res_unit(&net->c[l * 3], l ? skip[l - 1] : in, n, 2);
        if (!skip[l]) goto done;
        n /= 2;
    }
    x = res_unit(&net->c[LEVELS * 3], skip[LEVELS - 1], n, 1);
    if (!x) goto done;
    int width = kWidth[LEVELS];
    for (int l = LEVELS - 1; l >= 0; l--) {
        const Conv *up = &net->c[(LEVELS + 1) * 3 + (LEVELS - 1 - l) * 2];
        long n2 = (long)n * n;
        float *cat = channels(kWidth[l] + width, n), *a = channels(up->cout, 2 * n), *b = channels(up->cout, 2 * n);
        int bad = !cat || !a || !b;
        if (!bad) {
            memcpy(cat, skip[l], sizeof(float) * (size_t)(n2 * kWidth[l]));
            memcpy(cat + n2 * kWidth[l], x, sizeof(float) * (size_t)(n2 * width));
            bad = conv_up(up, cat, n, a) || conv(up + 1, a, 2 * n, 1, b);
        }
        if (!bad) for (long i = 0; i < n2 * 4 * up->cout; i++) a[i] += b[i];
        free(cat); free(b); free(x);
        x = a;
        if (bad) goto done;
        n *= 2;
        width = up->cout;
    }
    long n2 = (long)n * n;
    for (long i = 0; i < n2; i++) {                     // softmax
        float top = x[i], sum = 0;
        for (int c = 1; c < HTNET_CLASSES; c++) if (x[c * n2 + i] > top) top = x[c * n2 + i];
        for (int c = 0; c < HTNET_CLASSES; c++) sum += out[c * n2 + i] = expf(x[c * n2 + i] - top);
        for (int c = 0; c < HTNET_CLASSES; c++) out[c * n2 + i] /= sum;
    }
    status = 0;
done:
    for (int l = 0; l < LEVELS; l++) free(skip[l]);
    free(x);
    return status;
}
