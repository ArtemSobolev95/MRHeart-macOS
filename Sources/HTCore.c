//
//  HTCore.c — see HTCore.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#include "HTCore.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define N HTNET_SIZE
#define PI 3.14159265358979323846

static double clamp(double v, double lo, double hi) { return v < lo ? lo : v > hi ? hi : v; }

// Bilinear value at pixel coordinates (x, y), where 0 is the centre of the first pixel. 0 outside.
static float sample(const float *p, int w, int h, double x, double y)
{
    if (x < -0.5 || y < -0.5 || x > w - 0.5 || y > h - 0.5) return 0;
    x = clamp(x, 0, w - 1); y = clamp(y, 0, h - 1);
    int i = (int)x, j = (int)y, i1 = i + 1 < w ? i + 1 : i, j1 = j + 1 < h ? j + 1 : j;
    float a = (float)(x - i), b = (float)(y - j);
    return (1 - b) * ((1 - a) * p[(long)j * w + i] + a * p[(long)j * w + i1]) + b * ((1 - a) * p[(long)j1 * w + i] + a * p[(long)j1 * w + i1]);
}

// The network's square around (cx, cy) mm, `step` mm per pixel, turned by quarter turns.
static void look(const float *image, const HTSize *s, double cx, double cy, double step, int turn, float *in)
{
    float lo = INFINITY, hi = -INFINITY;
    // Larger pixels than the image's: average, so that nothing is skipped.
    int sub = (int)clamp(ceil(step / (s->sx < s->sy ? s->sx : s->sy) - 0.01), 1, 4);
    for (int v = 0; v < N; v++) for (int u = 0; u < N; u++) {
        double sum = 0;
        for (int b = 0; b < sub; b++) for (int a = 0; a < sub; a++) {
            double x = (u - N / 2.0 + (a + 0.5) / sub) * step, y = (v - N / 2.0 + (b + 0.5) / sub) * step, t;
            for (int k = 0; k < turn; k++) { t = x; x = -y; y = t; }
            sum += sample(image, s->w, s->h, (cx + x) / s->sx - 0.5, (cy + y) / s->sy - 0.5);
        }
        float f = in[v * N + u] = (float)(sum / (sub * sub));
        if (f < lo) lo = f;
        if (f > hi) hi = f;
    }
    float r = hi > lo ? 1 / (hi - lo) : 0;
    for (int i = 0; i < N * N; i++) in[i] = (in[i] - lo) * r;
}

int ht_locate(const HTNet *net, const float *const *images, int n, const HTSize *s, HTPlace *place)
{
    double W = s->w * s->sx, H = s->h * s->sy, step = fmax(W, H) / N;
    float *in = malloc(sizeof(float) * N * N), *out = malloc(sizeof(float) * N * N * HTNET_CLASSES);
    float *map = calloc(N * N, sizeof(float));                  // LV + myocardium, over the slices
    double *disc = calloc((size_t)n, sizeof(double));
    int status = -1;
    if (!in || !out || !map || !disc) goto done;
    for (int k = 0; k < n; k++) {
        look(images[k], s, W / 2, H / 2, step, 0, in);
        if (htnet_run(net, in, out)) goto done;
        for (int i = 0; i < N * N; i++) map[i] += out[N * N * HT_LV + i];
    }
    // The LV lies at one place through most of the slices: the peak of the smoothed sum, then its surroundings.
    status = 0;
    int r = (int)ceil(12 / step);
    double best = 0;
    int bx = 0, by = 0;
    for (int y = r; y < N - r; y++) for (int x = r; x < N - r; x++) {
        double t = 0;
        for (int b = -r; b <= r; b += 2) for (int a = -r; a <= r; a += 2) t += map[(y + b) * N + x + a];
        if (t > best) { best = t; bx = x; by = y; }
    }
    if (best <= 0) goto done;
    int count = 0;
    double sx = 0, sy = 0, sw = 0;
    for (int k = 0; k < n; k++) {                               // the epicardial disc on each slice, near the peak
        look(images[k], s, W / 2, H / 2, step, 0, in);
        if (htnet_run(net, in, out)) { status = -1; goto done; }
        double area = 0, cx = 0, cy = 0, lv = 0;
        for (int y = 0; y < N; y++) for (int x = 0; x < N; x++) {
            if (hypot(x - bx, y - by) * step > 60) continue;
            double p = out[N * N * HT_LV + y * N + x], q = p + out[N * N * HT_MYO + y * N + x];
            if (q < 0.5) continue;
            area++; cx += x; cy += y;
            if (p > 0.5) lv++;
        }
        if (lv < 0.1 * area || area * step * step < 100) continue;
        disc[count++] = 2 * sqrt(area * step * step / PI);
        sx += cx; sy += cy; sw += area;
    }
    if (!count) goto done;
    for (int i = 1; i < count; i++) for (int j = i; j > 0 && disc[j] < disc[j - 1]; j--) { double t = disc[j]; disc[j] = disc[j - 1]; disc[j - 1] = t; }
    place->diameter = disc[(count * 3) / 4 < count ? (count * 3) / 4 : count - 1];
    place->x = W / 2 + (sx / sw - N / 2.0 + 0.5) * step;
    place->y = H / 2 + (sy / sw - N / 2.0 + 0.5) * step;
    status = 1;
done:
    free(in); free(out); free(map); free(disc);
    return status;
}

int ht_segment(const HTNet *net, const float *image, const HTSize *s, const HTPlace *place, uint8_t *labels)
{
    size_t size = (size_t)s->w * (size_t)s->h;
    float *in = malloc(sizeof(float) * N * N), *out = malloc(sizeof(float) * N * N * HTNET_CLASSES), *sum = calloc(size * HTNET_CLASSES, sizeof(float));
    int status = in && out && sum ? 0 : -1;
    double base = clamp(place->diameter / 62, 0.35, 1.5);       // the heart as large as in the training images, also a child's
    for (int scale = 0; !status && scale < 2; scale++) {
        double step = base * (scale ? 1.15 : 0.88);
        for (int turn = 0; !status && turn < 4; turn++) {
            look(image, s, place->x, place->y, step, turn, in);
            if (htnet_run(net, in, out)) { status = -1; break; }
            for (int y = 0; y < s->h; y++) for (int x = 0; x < s->w; x++) {
                double u = (x + 0.5) * s->sx - place->x, v = (y + 0.5) * s->sy - place->y, t;
                for (int k = 0; k < turn; k++) { t = u; u = v; v = -t; }       // back
                u = u / step + N / 2.0 - 0.5; v = v / step + N / 2.0 - 0.5;
                if (u < 0 || v < 0 || u > N - 1 || v > N - 1) continue;
                size_t i = (size_t)y * (size_t)s->w + (size_t)x;
                for (int c = 1; c < HTNET_CLASSES; c++) sum[size * (size_t)c + i] += sample(out + (size_t)c * N * N, N, N, u, v);
            }
        }
    }
    if (!status) for (size_t i = 0; i < size; i++) {
        float none = 8;
        for (int c = 1; c < HTNET_CLASSES; c++) none -= sum[size * (size_t)c + i];
        int best = 0;
        for (int c = 1; c < HTNET_CLASSES; c++) if (sum[size * (size_t)c + i] > none) { none = sum[size * (size_t)c + i]; best = c; }
        labels[i] = (uint8_t)best;
    }
    free(in); free(out); free(sum);
    return status;
}

// ---- Clean-up ----

// Marks the connected parts (4 neighbours) of in != 0 with 1, 2, … and returns how many. stack: w*h ints.
static int parts(const uint8_t *in, int w, int h, int *mark, int *stack)
{
    int n = 0;
    memset(mark, 0, sizeof(int) * (size_t)w * (size_t)h);
    for (int p = 0; p < w * h; p++) {
        if (!in[p] || mark[p]) continue;
        int top = 0;
        mark[p] = ++n;
        stack[top++] = p;
        while (top) {
            int q = stack[--top], x = q % w, y = q / w;
            int near[4] = {x > 0 ? q - 1 : -1, x < w - 1 ? q + 1 : -1, y > 0 ? q - w : -1, y < h - 1 ? q + w : -1};
            for (int k = 0; k < 4; k++) if (near[k] >= 0 && in[near[k]] && !mark[near[k]]) { mark[near[k]] = n; stack[top++] = near[k]; }
        }
    }
    return n;
}

double ht_area(const uint8_t *l, const HTSize *s, int label)
{
    long n = 0;
    for (long i = 0; i < (long)s->w * s->h; i++) n += l[i] == label;
    return (double)n * s->sx * s->sy / 100;
}

static int centre(const uint8_t *l, const HTSize *s, int label, double *cx, double *cy)
{
    double x = 0, y = 0;
    long n = 0;
    for (int j = 0; j < s->h; j++) for (int i = 0; i < s->w; i++) if (l[(long)j * s->w + i] == label) { x += i; y += j; n++; }
    if (!n) return 0;
    *cx = x / n; *cy = y / n;
    return 1;
}

static int at(const uint8_t *l, const HTSize *s, double x, double y)
{
    int i = (int)floor(x + 0.5), j = (int)floor(y + 0.5);
    return i < 0 || j < 0 || i >= s->w || j >= s->h ? HT_NONE : l[(long)j * s->w + i];
}

double ht_ring(const uint8_t *l, const HTSize *s)
{
    double cx, cy, step = 0.5 * fmin(s->sx, s->sy), reach = hypot(s->w * s->sx, s->h * s->sy);
    if (!centre(l, s, HT_LV, &cx, &cy)) return 0;
    int hit = 0;
    for (int a = 0; a < 72; a++) {
        double c = cos(a * PI / 36), d = sin(a * PI / 36), last = 0;
        for (double r = 0; r < reach; r += step) {               // the outermost cavity on this ray
            double x = cx + r * c / s->sx, y = cy + r * d / s->sy;
            if (x < 0 || y < 0 || x > s->w - 1 || y > s->h - 1) break;
            if (at(l, s, x, y) == HT_LV) last = r;
        }
        int wall = 0;
        for (double r = last; r <= last + 3 + 2 * step; r += step) wall |= at(l, s, cx + r * c / s->sx, cy + r * d / s->sy) == HT_MYO;
        hit += wall;
    }
    return hit / 72.0;
}

int ht_base_first(const uint8_t *labels, int n, const HTSize *s)
{
    size_t plane = (size_t)s->w * (size_t)s->h;
    int first = -1, last = -1;
    for (int k = 0; k < n; k++) if (ht_area(labels + (size_t)k * plane, s, HT_LV) > 0) { if (first < 0) first = k; last = k; }
    if (first < 0) return 1;
    int third = (last - first + 1) / 3;
    if (third < 1) third = 1;
    double a = 0, b = 0;
    for (int k = 0; k < third; k++) for (int c = HT_LV; c <= HT_RV; c += 2) {
        a += ht_area(labels + (size_t)(first + k) * plane, s, c);
        b += ht_area(labels + (size_t)(last - k) * plane, s, c);
    }
    return a >= b;
}

// 1 where `label` is within r mm. out: w*h.
static void grow(const uint8_t *l, const HTSize *s, int label, double r, uint8_t *out)
{
    int rx = (int)(r / s->sx), ry = (int)(r / s->sy);
    memset(out, 0, (size_t)s->w * (size_t)s->h);
    for (int y = 0; y < s->h; y++) for (int x = 0; x < s->w; x++) {
        if (l[(long)y * s->w + x] != label) continue;
        // only the edge pixels need their surroundings marked
        int inner = x > 0 && y > 0 && x < s->w - 1 && y < s->h - 1 && l[(long)y * s->w + x - 1] == label && l[(long)y * s->w + x + 1] == label
                    && l[(long)(y - 1) * s->w + x] == label && l[(long)(y + 1) * s->w + x] == label;
        if (inner) { out[(long)y * s->w + x] = 1; continue; }
        for (int b = -ry; b <= ry; b++) for (int a = -rx; a <= rx; a++) {
            int i = x + a, j = y + b;
            if (i >= 0 && j >= 0 && i < s->w && j < s->h && hypot(a * s->sx, b * s->sy) <= r) out[(long)j * s->w + i] = 1;
        }
    }
}

typedef struct { uint8_t *mask, *near; int *mark, *stack; } Room;

static void wipe(uint8_t *l, size_t plane, int a, int b) { for (size_t i = 0; i < plane; i++) if (l[i] == a || l[i] == b) l[i] = HT_NONE; }

// Keeps one LV on a slice: the part of cavity + wall that overlaps `before` (the slice next to it) most, or without
// it the one with the best ring. Fills the holes. Returns 0 if nothing is left.
static int one_lv(uint8_t *l, const uint8_t *before, const HTSize *s, Room *m)
{
    int w = s->w, h = s->h, size = w * h;
    for (int i = 0; i < size; i++) m->mask[i] = l[i] == HT_LV || l[i] == HT_MYO;
    int n = parts(m->mask, w, h, m->mark, m->stack), best = 0;
    if (!n) return 0;
    double *score = calloc((size_t)n + 1, sizeof(double)), *area = calloc((size_t)n + 1, sizeof(double));
    if (!score || !area) { free(score); free(area); return 0; }
    for (int i = 0; i < size; i++) if (m->mark[i]) {
        area[m->mark[i]]++;
        if (before ? before[i] == HT_LV || before[i] == HT_MYO : l[i] == HT_LV) score[m->mark[i]]++;
    }
    for (int p = 1; p <= n; p++) if (score[p] > 0 && (!best || score[p] > score[best])) best = p;
    int ok = best && (!before || score[best] > 0.3 * area[best]);
    for (int i = 0; i < size; i++) if (m->mask[i] && (!ok || m->mark[i] != best)) l[i] = HT_NONE;
    free(score); free(area);
    if (!ok) return 0;
    // one cavity: the largest
    for (int i = 0; i < size; i++) m->mask[i] = l[i] == HT_LV;
    n = parts(m->mask, w, h, m->mark, m->stack);
    if (n > 1) {
        long *count = calloc((size_t)n + 1, sizeof(long));
        if (count) {
            int big = 1;
            for (int i = 0; i < size; i++) if (m->mark[i]) count[m->mark[i]]++;
            for (int p = 2; p <= n; p++) if (count[p] > count[big]) big = p;
            for (int i = 0; i < size; i++) if (m->mark[i] && m->mark[i] != big) l[i] = HT_MYO;
            free(count);
        }
    }
    // holes: background that does not reach the edge of the image
    for (int i = 0; i < size; i++) m->mask[i] = l[i] != HT_LV && l[i] != HT_MYO;
    n = parts(m->mask, w, h, m->mark, m->stack);
    uint8_t *open = calloc((size_t)n + 1, 1);
    if (open) {
        for (int x = 0; x < w; x++) { open[m->mark[x]] = 1; open[m->mark[(h - 1) * w + x]] = 1; }
        for (int y = 0; y < h; y++) { open[m->mark[y * w]] = 1; open[m->mark[y * w + w - 1]] = 1; }
        for (int i = 0; i < size; i++) if (m->mark[i] && !open[m->mark[i]]) {
            // cavity if a cavity pixel is nearer to the left or above, else wall
            int j = i;
            while (j % w && m->mark[j]) j--;
            l[i] = l[j] == HT_LV ? HT_LV : HT_MYO;
        }
        free(open);
    }
    return 1;
}

static void one_rv(uint8_t *l, const HTSize *s, Room *m)
{
    int size = s->w * s->h;
    for (int i = 0; i < size; i++) m->mask[i] = l[i] == HT_RV;
    int n = parts(m->mask, s->w, s->h, m->mark, m->stack);
    if (!n) return;
    grow(l, s, HT_MYO, 4, m->near);
    long *touch = calloc((size_t)n + 1, sizeof(long)), *area = calloc((size_t)n + 1, sizeof(long)), most = 0;
    if (!touch || !area) { free(touch); free(area); return; }
    for (int i = 0; i < size; i++) if (m->mark[i]) { area[m->mark[i]]++; touch[m->mark[i]] += m->near[i]; }
    for (int p = 1; p <= n; p++) if (touch[p] && area[p] > most) most = area[p];
    long heart = 0;
    for (int i = 0; i < size; i++) heart += l[i] == HT_LV || l[i] == HT_MYO;
    if (most < heart / 25) most = 5 * heart;                    // crumbs at the apex: none is kept
    for (int i = 0; i < size; i++) if (m->mark[i] && (!touch[m->mark[i]] || area[m->mark[i]] < most / 5)) l[i] = HT_NONE;
    free(touch); free(area);
}

int ht_clean(uint8_t *labels, int n, const HTSize *s)
{
    size_t plane = (size_t)s->w * (size_t)s->h;
    Room m = {malloc(plane), malloc(plane), malloc(plane * sizeof(int)), malloc(plane * sizeof(int))};
    double *ring = calloc((size_t)n, sizeof(double)), *area = calloc((size_t)n, sizeof(double));
    int status = m.mask && m.near && m.mark && m.stack && ring && area ? 0 : -1;
#define SLICE(k) (labels + (size_t)(k) * plane)
    if (!status) {
        int start = -1;
        double best = 0;
        for (int k = 0; k < n; k++) {
            ring[k] = ht_ring(SLICE(k), s);
            area[k] = ht_area(SLICE(k), s, HT_LV);
            double middle = 1 - fabs((k + 0.5) / n - 0.5);      // of equal ones the middle slice
            if (ring[k] * ring[k] * area[k] * middle > best) { best = ring[k] * ring[k] * area[k] * middle; start = k; }
        }
        if (start < 0) memset(labels, 0, plane * (size_t)n);
        else {
            one_lv(SLICE(start), NULL, s, &m);
            for (int side = -1; side <= 1; side += 2) {
                int alive = 1;
                for (int k = start + side; k >= 0 && k < n; k += side) {
                    uint8_t *l = SLICE(k);
                    alive = alive && one_lv(l, SLICE(k - side), s, &m);
                    if (alive) {
                        double lv = ht_area(l, s, HT_LV), wall = ht_area(l, s, HT_MYO);
                        ring[k] = ht_ring(l, s);
                        if (lv > 0 && ring[k] < 0.5) alive = 0;                             // the atrium, or the outflow tract
                        // A wall without a cavity: the apex, or an emptied cavity; not a stray spot.
                        if (lv <= 0 && wall < 0.25 * ht_area(SLICE(k - side), s, HT_MYO)) alive = 0;
                    }
                    if (!alive) memset(l, 0, plane);
                }
            }
            for (int k = 0; k < n; k++) {
                if (ht_area(SLICE(k), s, HT_LV) + ht_area(SLICE(k), s, HT_MYO) > 0) one_rv(SLICE(k), s, &m);
                else wipe(SLICE(k), plane, HT_RV, HT_RV);
            }
        }
    }
#undef SLICE
    free(m.mask); free(m.near); free(m.mark); free(m.stack); free(ring); free(area);
    return status;
}

// Blurs f (w*h) with a Gaussian of (gx, gy) pixels. tmp: w*h.
static void blur(float *f, float *tmp, int w, int h, double gx, double gy)
{
    float k[2][41];
    int r[2];
    for (int d = 0; d < 2; d++) {
        double g = d ? gy : gx, sum = 0;
        r[d] = (int)clamp(ceil(3 * g), 0, 20);
        for (int i = -r[d]; i <= r[d]; i++) { k[d][i + r[d]] = g > 0 ? (float)exp(-i * i / (2 * g * g)) : 1; sum += k[d][i + r[d]]; }
        for (int i = 0; i <= 2 * r[d]; i++) k[d][i] /= (float)sum;
    }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float t = 0;
        for (int i = -r[0]; i <= r[0]; i++) if (x + i >= 0 && x + i < w) t += k[0][i + r[0]] * f[(long)y * w + x + i];
        tmp[(long)y * w + x] = t;
    }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        float t = 0;
        for (int i = -r[1]; i <= r[1]; i++) if (y + i >= 0 && y + i < h) t += k[1][i + r[1]] * tmp[(long)(y + i) * w + x];
        f[(long)y * w + x] = t;
    }
}

void ht_smooth(uint8_t *l, const HTSize *s, double mm)
{
    size_t size = (size_t)s->w * (size_t)s->h;
    float *f = malloc(sizeof(float) * size), *tmp = malloc(sizeof(float) * size), *best = calloc(size, sizeof(float)), *all = calloc(size, sizeof(float));
    uint8_t *out = calloc(size, 1);
    if (f && tmp && best && all && out) {
        for (int c = 1; c < HT_LABELS; c++) {
            for (size_t i = 0; i < size; i++) f[i] = l[i] == c;
            blur(f, tmp, s->w, s->h, mm / s->sx, mm / s->sy);
            for (size_t i = 0; i < size; i++) { all[i] += f[i]; if (f[i] > best[i]) { best[i] = f[i]; out[i] = (uint8_t)c; } }
        }
        for (size_t i = 0; i < size; i++) l[i] = 1 - all[i] < best[i] ? out[i] : HT_NONE;
    }
    free(f); free(tmp); free(best); free(all); free(out);
}

// ---- Segments ----

#define RAYS 180
typedef struct { double x, y; } Point;

// The outermost crossing of 0.5 along each ray from (cx, cy); f is a smooth mask. mm. Returns 0 where there is none.
static double crossing(const float *f, const HTSize *s, double cx, double cy, double angle, double reach)
{
    double step = 0.25 * fmin(s->sx, s->sy), c = cos(angle), d = sin(angle), found = 0, before = 0;
    for (double r = 0; r < reach; r += step) {
        double x = cx + r * c / s->sx, y = cy + r * d / s->sy;
        if (x < 0 || y < 0 || x > s->w - 1 || y > s->h - 1) break;
        double v = sample(f, s->w, s->h, x, y);
        if (r > 0 && before >= 0.5 && v < 0.5) found = r - step * (0.5 - v) / (before - v);
        before = v;
    }
    return found;
}

static double to_segment(Point p, Point a, Point b)
{
    double dx = b.x - a.x, dy = b.y - a.y, l = dx * dx + dy * dy, t = l > 0 ? clamp(((p.x - a.x) * dx + (p.y - a.y) * dy) / l, 0, 1) : 0;
    return hypot(a.x + t * dx - p.x, a.y + t * dy - p.y);
}

static double turn(double a) { a = fmod(a, 2 * PI); return a < 0 ? a + 2 * PI : a; }

void ht_wall(const uint8_t *labels, int n, const HTSize *s, const HTAxes *axes, int baseFirst, const uint8_t *on, HTWall *out)
{
    memset(out, 0, sizeof *out);
    out->greatestSegment = out->greatestSlice = -1;
    size_t plane = (size_t)s->w * (size_t)s->h;
    int first = -1, last = -1;
    for (int k = 0; k < n; k++) if ((!on || on[k]) && ht_area(labels + (size_t)k * plane, s, HT_LV) > 0.3) { if (first < 0) first = k; last = k; }
    if (first < 0) return;
    int count = last - first + 1;

    // The RV insertion: the ends of the arc where the RV lies against the wall. "Anterior" is the end further towards
    // the front and the head. Averaged over the slices, as unit vectors.
    double ax = 0, ay = 0, sxm = 0, sym = 0;
    for (int k = first; k <= last; k++) {
        const uint8_t *l = labels + (size_t)k * plane;
        double cx, cy;
        if (!centre(l, s, HT_LV, &cx, &cy)) continue;
        int touch[RAYS], any = 0;
        for (int a = 0; a < RAYS; a++) {
            double c = cos(2 * PI * a / RAYS), d = sin(2 * PI * a / RAYS), step = 0.5 * fmin(s->sx, s->sy), wall = -1;
            touch[a] = 0;
            for (double r = 0; r < 120; r += step) {
                int v = at(l, s, cx + r * c / s->sx, cy + r * d / s->sy);
                if (v == HT_MYO) wall = r;
                else if (v == HT_RV && wall >= 0 && r - wall < 4) { touch[a] = 1; any++; break; }
                else if (wall >= 0 && r - wall >= 4) break;
            }
        }
        if (any < RAYS / 12 || any > RAYS / 2) continue;
        // The longest arc, small gaps bridged.
        int bestStart = 0, best = 0;
        for (int a = 0; a < RAYS; a++) {
            if (!touch[a] || touch[(a + RAYS - 1) % RAYS]) continue;
            int length = 1, gap = 0;
            for (int i = 1; i < RAYS; i++) { if (touch[(a + i) % RAYS]) { length = i + 1; gap = 0; } else if (++gap > RAYS / 24) break; }
            if (length > best) { best = length; bestStart = a; }
        }
        if (best < RAYS / 12) continue;
        double e[2] = {2 * PI * bestStart / RAYS, 2 * PI * (bestStart + best - 1) / RAYS}, front[2];
        for (int i = 0; i < 2; i++) {
            double c = cos(e[i]), d = sin(e[i]);
            front[i] = -(axes->row[1] * c + axes->col[1] * d) + (axes->row[2] * c + axes->col[2] * d);
        }
        double anterior = front[0] >= front[1] ? e[0] : e[1], middle = (e[0] + e[1]) / 2;
        ax += cos(anterior); ay += sin(anterior);
        sxm += cos(middle); sym += sin(middle);
    }
    double start, way = 1;                                       // the angle of the anterior insertion; +1 or -1 towards the septum
    if (hypot(ax, ay) > 0.1 && hypot(sxm, sym) > 0.1) {
        out->found = 1;
        start = atan2(ay, ax);
        way = turn(atan2(sym, sxm) - start) < PI ? 1 : -1;
    } else {                                                     // no RV: from the patient's axes, septum to the right and front
        double a0 = atan2(-axes->col[1] + axes->col[2], -axes->row[1] + axes->row[2]), right = atan2(-axes->col[0], -axes->row[0]);
        way = turn(right - a0) < PI ? 1 : -1;
        start = a0 + way * PI / 6;
    }

    float *f = malloc(sizeof(float) * plane), *g = malloc(sizeof(float) * plane), *tmp = malloc(sizeof(float) * plane);
    double sum[HT_SEGMENTS] = {0}, number[HT_SEGMENTS] = {0};
    if (f && g && tmp) for (int k = first; k <= last; k++) {
        const uint8_t *l = labels + (size_t)k * plane;
        double cx, cy;
        if ((on && !on[k]) || !centre(l, s, HT_LV, &cx, &cy) || ht_area(l, s, HT_LV) <= 0.3) continue;
        int depth = baseFirst ? k - first : last - k, level = count < 3 ? 1 : depth * 3 / count;
        out->slices[level]++;
        for (size_t i = 0; i < plane; i++) { f[i] = l[i] == HT_LV; g[i] = l[i] == HT_LV || l[i] == HT_MYO; }
        blur(f, tmp, s->w, s->h, 0.8 / s->sx, 0.8 / s->sy);
        blur(g, tmp, s->w, s->h, 0.8 / s->sx, 0.8 / s->sy);
        Point inner[RAYS], outer[RAYS];
        double ri[RAYS], ro[RAYS], t[RAYS];
        for (int a = 0; a < RAYS; a++) {
            double q = 2 * PI * a / RAYS;
            ri[a] = crossing(f, s, cx, cy, q, 120);
            ro[a] = crossing(g, s, cx, cy, q, 160);
            inner[a] = (Point){ri[a] * cos(q), ri[a] * sin(q)};
            outer[a] = (Point){ro[a] * cos(q), ro[a] * sin(q)};
        }
        for (int a = 0; a < RAYS; a++) {
            t[a] = 0;
            if (ri[a] <= 0 || ro[a] - ri[a] < 1) continue;       // no wall here: the valve plane
            double d = INFINITY;
            for (int i = -RAYS / 6; i < RAYS / 6; i++) {
                int b = (a + i + RAYS) % RAYS, c = (b + 1) % RAYS;
                if (ro[b] - ri[b] < 1 || ro[c] - ri[c] < 1) continue;
                double e = to_segment(inner[a], outer[b], outer[c]);
                if (e < d) d = e;
            }
            if (isfinite(d)) t[a] = d;
        }
        for (int a = 0; a < RAYS; a++) {
            double m = 0;                                        // over 10 degrees, so that one pixel does not decide
            int have = 0;
            for (int i = -2; i <= 2; i++) if (t[(a + i + RAYS) % RAYS] > 0) { m += t[(a + i + RAYS) % RAYS]; have++; }
            if (have < 5) continue;
            m /= have;
            double q = turn(way * (2 * PI * a / RAYS - start)) * 180 / PI;    // degrees from the anterior insertion, across the septum
            static const int six[6] = {1, 2, 3, 4, 5, 0}, four[4] = {1, 2, 3, 0};
            int seg = level < 2 ? level * 6 + six[(int)(q / 60) % 6] : 12 + four[(int)(turn((q - 15) * PI / 180) * 180 / PI / 90) % 4];
            sum[seg] += m; number[seg]++;
            if (m > out->max[seg]) out->max[seg] = m;
            if (m > out->greatest) { out->greatest = m; out->greatestSegment = seg; out->greatestSlice = k; }
        }
    }
    for (int i = 0; i < HT_SEGMENTS; i++) if (number[i] >= 5) out->mean[i] = sum[i] / number[i]; else out->max[i] = 0;
    free(f); free(g); free(tmp);
}
