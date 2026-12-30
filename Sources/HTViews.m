//
//  HTViews.m — see HTViews.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "HTViews.h"
#import "HTCine.h"

@implementation HTCell
@end

static NSColor *RGB(uint32_t c, CGFloat alpha) { return [NSColor colorWithSRGBRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:alpha]; }

static NSDictionary *Look(CGFloat size, BOOL bold, NSColor *ink)
{
    return @{NSFontAttributeName: bold ? [NSFont boldSystemFontOfSize:size] : [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular], NSForegroundColorAttributeName: ink};
}

static void Text(NSString *s, NSPoint p, CGFloat align, NSDictionary *style)       // align: 0 left, 0.5 centre, 1 right; p: the baseline box's lower edge
{
    NSSize z = [s sizeWithAttributes:style];
    [s drawAtPoint:NSMakePoint(p.x - align * z.width, p.y) withAttributes:style];
}

#pragma mark - All slices

static int Compare(const void *a, const void *b) { float x = *(const float *)a, y = *(const float *)b; return x < y ? -1 : x > y; }

id HTThumbnail(const float *image, const uint8_t *labels, const HTSize *s, const HTPlace *place, double mm, int side)
{
    if (!image || side < 8) return nil;
    size_t n = (size_t)side * (size_t)side;
    float *v = malloc(n * sizeof(float)), *sorted = malloc(n * sizeof(float));
    uint8_t *tag = calloc(n, 1);
    NSMutableData *rgba = [NSMutableData dataWithLength:n * 4];
    uint8_t *out = [rgba mutableBytes];
    if (!v || !sorted || !tag || !out) { free(v); free(sorted); free(tag); return nil; }
    for (int j = 0; j < side; j++) for (int i = 0; i < side; i++) {
        double x = (place->x + ((i + 0.5) / side - 0.5) * mm) / s->sx - 0.5, y = (place->y + ((j + 0.5) / side - 0.5) * mm) / s->sy - 0.5;
        size_t at = (size_t)j * (size_t)side + (size_t)i;
        int a = (int)floor(x), b = (int)floor(y);
        if (a < 0 || b < 0 || a >= s->w - 1 || b >= s->h - 1) { v[at] = 0; continue; }
        float f = (float)(x - a), g = (float)(y - b);
        const float *p = image + (size_t)b * (size_t)s->w + a;
        v[at] = (1 - g) * ((1 - f) * p[0] + f * p[1]) + g * ((1 - f) * p[s->w] + f * p[s->w + 1]);
        if (labels) tag[at] = labels[(size_t)lrint(y) * (size_t)s->w + (size_t)lrint(x)];
    }
    memcpy(sorted, v, n * sizeof(float));
    qsort(sorted, n, sizeof(float), Compare);
    float lo = sorted[n / 100], hi = sorted[n - 1 - n / 100];
    for (size_t at = 0; at < n; at++) {
        float g = hi > lo ? (v[at] - lo) / (hi - lo) : 0;
        uint8_t grey = (uint8_t)(255 * MAX(0, MIN(1, g)));
        out[4 * at] = out[4 * at + 1] = out[4 * at + 2] = grey;
        out[4 * at + 3] = 255;
        size_t right = (at + 1) % (size_t)side ? at + 1 : at, below = at + (size_t)side < n ? at + (size_t)side : at;
        int a = tag[at], other = tag[right] != a ? tag[right] : tag[below];
        if (other == a) continue;
        // the LV's edge before the wall's, the wall's before the RV's
        int c = a == HT_LV || other == HT_LV ? HT_LV : a == HT_MYO || other == HT_MYO ? HT_MYO : HT_RV;
        uint32_t k = HTColourOfLabel(c);
        out[4 * at] = (k >> 16) & 255; out[4 * at + 1] = (k >> 8) & 255; out[4 * at + 2] = k & 255;
    }
    free(v); free(sorted); free(tag);
    CGDataProviderRef d = CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef im = CGImageCreate((size_t)side, (size_t)side, 8, 32, (size_t)side * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast, d, NULL, true, kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(d);
    return im ? CFBridgingRelease(im) : nil;
}

typedef struct { int across; CGFloat side, pair; } Grid;           // pairs (ED | ES) in a row; size of an image; width of a pair

static Grid GridFor(NSRect r, int slices)
{
    Grid best = {1, 0, 0};
    for (int across = 1; across <= 6; across++) {
        int rows = (slices + across - 1) / across;
        CGFloat pair = NSWidth(r) / across, side = MIN((pair - 10) / 2, (NSHeight(r) - 16) / rows - 4);
        if (side > best.side) best = (Grid){across, side, pair};
    }
    return best;
}

static NSRect CellRect(NSRect r, Grid g, int slice, int role)
{
    CGFloat x = NSMinX(r) + (slice % g.across) * g.pair + (g.pair - 2 * g.side - 2) / 2 + role * (g.side + 2);
    return NSMakeRect(x, NSMaxY(r) - 16 - (slice / g.across + 1) * (g.side + 4) + 4, g.side, g.side);
}

static NSRect ChipRect(NSRect cell, int ventricle) { return NSMakeRect(NSMinX(cell) + 3 + ventricle * 27, NSMinY(cell) + 3, 25, 14); }

void HTDrawOverview(NSRect r, NSArray<HTCell *> *cells, int slices, BOOL chips, int currentRole, int currentSlice, HTLanguage l, NSColor *ink)
{
    if (slices < 1 || ![cells count]) return;
    Grid g = GridFor(r, slices);
    if (g.side < 10) return;
    for (int a = 0; a < MIN(g.across, slices); a++) for (int role = 0; role < 2; role++) {
        NSRect c = CellRect(r, g, a, role);
        Text(role == HT_ED ? (l == HTRussian ? @"КД" : @"ED") : (l == HTRussian ? @"КС" : @"ES"), NSMakePoint(NSMidX(c), NSMaxY(r) - 13), 0.5, Look(9.5, YES, ink));
    }
    CGContextRef cg = [[NSGraphicsContext currentContext] CGContext];
    for (HTCell *x in cells) {
        NSRect c = CellRect(r, g, x.slice, x.role);
        if (x.image) CGContextDrawImage(cg, c, (__bridge CGImageRef)x.image);
        [[NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:0.55] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(NSMinX(c) + 2, NSMaxY(c) - 15, x.slice > 8 ? 17 : 11, 13) xRadius:3 yRadius:3] fill];
        Text([NSString stringWithFormat:@"%d", x.slice + 1], NSMakePoint(NSMinX(c) + 4, NSMaxY(c) - 14), 0, Look(9.5, YES, [NSColor whiteColor]));
        if (chips) for (int v = 0; v < 2; v++) {
            BOOL on = v ? x.rightOn : x.leftOn, there = v ? x.rightThere : x.leftThere;
            NSRect k = ChipRect(c, v);
            NSBezierPath *p = [NSBezierPath bezierPathWithRoundedRect:k xRadius:4 yRadius:4];
            NSColor *colour = RGB(HTColourOfLabel(v ? HT_RV : HT_LV), 1);
            [(on && there ? colour : [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:0.6]) setFill];
            [p fill];
            [(on && there ? colour : [NSColor colorWithSRGBRed:0.6 green:0.6 blue:0.6 alpha:1]) setStroke];
            [p stroke];
            Text(v ? (l == HTRussian ? @"ПЖ" : @"RV") : (l == HTRussian ? @"ЛЖ" : @"LV"), NSMakePoint(NSMidX(k), NSMinY(k) + 1), 0.5,
                 Look(9, YES, on && there ? (v ? [NSColor blackColor] : [NSColor whiteColor]) : [NSColor colorWithSRGBRed:0.7 green:0.7 blue:0.7 alpha:1]));
        }
        if (x.role == currentRole && x.slice == currentSlice) {
            [[NSColor systemBlueColor] setStroke];
            NSBezierPath *p = [NSBezierPath bezierPathWithRect:NSInsetRect(c, 1, 1)];
            [p setLineWidth:2.5];
            [p stroke];
        }
    }
}

@implementation HTOverview
{
    int _role, _slice;
}
- (instancetype)initWithFrame:(NSRect)f { if ((self = [super initWithFrame:f])) { _role = _slice = -1; } return self; }
- (void)setCells:(NSArray<HTCell *> *)c { _cells = c; [self setNeedsDisplay:YES]; }
- (void)setCurrentRole:(int)role slice:(int)slice { if (role == _role && slice == _slice) return; _role = role; _slice = slice; [self setNeedsDisplay:YES]; }
- (NSRect)area { return NSInsetRect([self bounds], 8, 6); }
- (void)drawRect:(NSRect)dirty { HTDrawOverview([self area], self.cells, self.slices, YES, _role, _slice, HTEnglish, [NSColor labelColor]); }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    if (self.slices < 1) return;
    Grid g = GridFor([self area], self.slices);
    for (HTCell *x in self.cells) {
        NSRect c = CellRect([self area], g, x.slice, x.role);
        if (!NSPointInRect(p, c)) continue;
        for (int v = 0; v < 2; v++) if (NSPointInRect(p, NSInsetRect(ChipRect(c, v), -1, -3))) { if (self.onToggle) self.onToggle(x.role, x.slice, v); return; }
        if (self.onSelect) self.onSelect(x.role, x.slice);
        return;
    }
}
@end

#pragma mark - Curve

static NSRect Plot(NSRect r) { return NSMakeRect(NSMinX(r) + 38, NSMinY(r) + 28, NSWidth(r) - 50, NSHeight(r) - 52); }

void HTDrawCurve(NSRect r, NSArray<NSNumber *> *lv, NSArray<NSNumber *> *rv, int ed, int es, double frameTime, HTLanguage l, NSColor *ink)
{
    NSUInteger n = [lv count];
    if (n < 2 || NSWidth(r) < 100 || NSHeight(r) < 90) return;
    NSRect p = Plot(r);
    double top = 20;
    for (NSNumber *v in [lv arrayByAddingObjectsFromArray:rv ?: @[]]) top = MAX(top, [v doubleValue]);
    double step = top > 400 ? 100 : top > 160 ? 50 : top > 60 ? 20 : 10;
    top = ceil(top * 1.05 / step) * step;
    NSColor *faint = [ink colorWithAlphaComponent:0.18];
    for (double v = 0; v <= top + 0.1; v += step) {
        CGFloat y = NSMinY(p) + v / top * NSHeight(p);
        [faint setStroke];
        [NSBezierPath strokeLineFromPoint:NSMakePoint(NSMinX(p), y) toPoint:NSMakePoint(NSMaxX(p), y)];
        Text([NSString stringWithFormat:@"%.0f", v], NSMakePoint(NSMinX(p) - 6, y - 6), 1, Look(9, NO, ink));
    }
    for (int k = 0; k < 2; k++) {
        int at = k ? es : ed;
        if (at < 0 || at >= (int)n) continue;
        CGFloat x = NSMinX(p) + (CGFloat)at / (n - 1) * NSWidth(p);
        NSBezierPath *line = [NSBezierPath bezierPath];
        CGFloat dash[2] = {3, 3};
        [line setLineDash:dash count:2 phase:0];
        [line moveToPoint:NSMakePoint(x, NSMinY(p))];
        [line lineToPoint:NSMakePoint(x, NSMaxY(p))];
        [[ink colorWithAlphaComponent:0.6] setStroke];
        [line stroke];
        Text(k ? (l == HTRussian ? @"КС" : @"ES") : (l == HTRussian ? @"КД" : @"ED"), NSMakePoint(x, NSMaxY(p) + 2), at == 0 ? 0 : at == (int)n - 1 ? 1 : 0.5, Look(9.5, YES, ink));
    }
    for (int side = 1; side >= 0; side--) {
        NSArray *a = side ? rv : lv;
        if ([a count] != n) continue;
        NSBezierPath *line = [NSBezierPath bezierPath];
        [line setLineWidth:2];
        [line setLineJoinStyle:NSLineJoinStyleRound];
        for (NSUInteger i = 0; i < n; i++) {
            NSPoint q = NSMakePoint(NSMinX(p) + (CGFloat)i / (n - 1) * NSWidth(p), NSMinY(p) + [a[i] doubleValue] / top * NSHeight(p));
            if (i) [line lineToPoint:q]; else [line moveToPoint:q];
        }
        [RGB(side ? 0xE0A000 : HTColourOfLabel(HT_LV), 1) setStroke];
        [line stroke];
    }
    NSString *time = frameTime > 0 ? [NSString stringWithFormat:l == HTRussian ? @"0–%.0f мс" : @"0–%.0f ms", frameTime * (n - 1)] : [NSString stringWithFormat:l == HTRussian ? @"фазы 1–%lu" : @"phases 1–%lu", (unsigned long)n];
    Text(time, NSMakePoint(NSMaxX(p), NSMinY(r) + 6), 1, Look(9.5, NO, ink));
    Text(l == HTRussian ? @"ЛЖ, мл" : @"LV, ml", NSMakePoint(NSMinX(p), NSMinY(r) + 6), 0, Look(9.5, YES, RGB(HTColourOfLabel(HT_LV), 1)));
    Text(l == HTRussian ? @"ПЖ, мл" : @"RV, ml", NSMakePoint(NSMinX(p) + 52, NSMinY(r) + 6), 0, Look(9.5, YES, RGB(0xE0A000, 1)));
}

@implementation HTCurveView
{
    NSArray *_lv, *_rv;
    int _ed, _es;
    double _ms;
}
- (void)setLV:(NSArray *)lv RV:(NSArray *)rv ed:(int)ed es:(int)es frameTime:(double)ms { _lv = lv; _rv = rv; _ed = ed; _es = es; _ms = ms; [self setNeedsDisplay:YES]; }
- (NSRect)area
{
    NSRect b = NSInsetRect([self bounds], 10, 10);
    CGFloat h = MIN(NSHeight(b), 380);
    return NSMakeRect(NSMinX(b), NSMaxY(b) - h, NSWidth(b), h);
}
- (void)drawRect:(NSRect)dirty { HTDrawCurve([self area], _lv, _rv, _ed, _es, _ms, HTEnglish, [NSColor labelColor]); }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)mouseDown:(NSEvent *)e
{
    NSRect p = Plot([self area]);
    CGFloat x = [self convertPoint:[e locationInWindow] fromView:nil].x;
    if ([_lv count] > 1 && self.onSelect) self.onSelect((int)MAX(0, MIN((long)[_lv count] - 1, lrint((x - NSMinX(p)) / NSWidth(p) * ([_lv count] - 1)))));
}
@end

#pragma mark - 17 segments

static void Sector(int s, CGFloat radius, CGFloat *r0, CGFloat *r1, CGFloat *a0, CGFloat *a1)      // degrees, anterior on top, the septum on the left
{
    if (s < 12) { *r1 = radius * (s < 6 ? 1 : 0.75); *r0 = *r1 - radius * 0.25; *a0 = 60 + (s % 6) * 60; *a1 = *a0 + 60; }
    else if (s < 16) { *r1 = radius * 0.5; *r0 = radius * 0.22; *a0 = 45 + (s - 12) * 90; *a1 = *a0 + 90; }
    else { *r1 = radius * 0.22; *r0 = 0; *a0 = 0; *a1 = 360; }
}

static NSBezierPath *Wedge(NSPoint c, CGFloat r0, CGFloat r1, CGFloat a0, CGFloat a1)
{
    NSBezierPath *p = [NSBezierPath bezierPath];
    if (a1 - a0 >= 360) { [p appendBezierPathWithOvalInRect:NSMakeRect(c.x - r1, c.y - r1, 2 * r1, 2 * r1)]; return p; }
    [p appendBezierPathWithArcWithCenter:c radius:r1 startAngle:a0 endAngle:a1];
    [p appendBezierPathWithArcWithCenter:c radius:MAX(r0, 0.01) startAngle:a1 endAngle:a0 clockwise:YES];
    [p closePath];
    return p;
}

static CGFloat BullRadius(NSRect r) { return MIN(NSWidth(r) / 2 - 62, NSHeight(r) / 2 - 18); }

void HTDrawBull(NSRect r, HTReport *report, HTBullMode mode, HTLanguage l, NSColor *ink)
{
    BOOL ru = l == HTRussian;
    NSPoint c = NSMakePoint(NSMidX(r), NSMidY(r));
    CGFloat radius = BullRadius(r);
    if (radius < 30) return;
    HTWall ed = report.wallED, es = report.wallES;
    for (int s = 0; s < HT_SEGMENTS; s++) {
        CGFloat r0, r1, a0, a1;
        Sector(s, radius, &r0, &r1, &a0, &a1);
        NSBezierPath *p = Wedge(c, r0, r1, a0, a1);
        NSColor *fill = [ink colorWithAlphaComponent:0.06], *on = ink;
        NSString *t = @"";
        if (mode == HTBullThickness && ed.mean[s] > 0) {
            t = HTNumber(ed.mean[s], 1, l);
            double lo, hi;
            if (report.age >= 18 && ht_wall_normal(s, report.sex, &lo, &hi)) {
                double v = round(ed.mean[s]);
                if (v > hi) { fill = RGB(0xF08A24, 1); on = [NSColor blackColor]; }
                else if (v < lo) { fill = RGB(0x4A90D9, 1); on = [NSColor whiteColor]; }
                else fill = RGB(0x35C759, 0.25);
            }
        } else if (mode == HTBullThickening && ed.mean[s] > 0 && es.mean[s] > 0) {
            double v = 100 * (es.mean[s] - ed.mean[s]) / ed.mean[s];
            t = [NSString stringWithFormat:@"%.0f", v];
            fill = RGB(0x4A90D9, 0.08 + 0.6 * MAX(0, MIN(1, v / 100)));
        } else if (mode == HTBullMotion && report.motionDone) {
            static const uint32_t k[HT_MOTION_GRADES] = {0x35C759, 0xFFD60A, 0xF08A24, 0xE0352B, 0x8E8E93};
            int g = [report motion:s];
            fill = RGB(k[g], g ? 1 : 0.3);
            if (g) on = [NSColor blackColor];
        }
        [fill setFill];
        [p fill];
        if (mode == HTBullLGE && report.lgeDone && [report lge:s]) {
            static const double part[HT_LGE_GRADES][2] = {{0, 0}, {0, 0.38}, {0, 0.7}, {0, 1}, {0.33, 0.67}, {0.62, 1}};      // from the cavity outwards
            int g = [report lge:s];
            [RGB(0xE0352B, 1) setFill];
            [Wedge(c, r0 + part[g][0] * (r1 - r0), r0 + part[g][1] * (r1 - r0), a0, a1) fill];
        }
        [[ink colorWithAlphaComponent:0.5] setStroke];
        [p stroke];
        CGFloat middle = (a0 + a1) / 2 * M_PI / 180, d = s == 16 ? 0 : (r0 + r1) / 2;
        NSPoint q = NSMakePoint(c.x + d * cos(middle), c.y + d * sin(middle));
        CGFloat size = MAX(8, MIN(13, radius / 14));
        if ([t length]) { Text(t, NSMakePoint(q.x, q.y - size * 0.75), 0.5, Look(size, YES, on)); }
        else Text([NSString stringWithFormat:@"%d", s + 1], NSMakePoint(q.x, q.y - size * 0.7), 0.5, Look(size - 1, NO, on));
    }
    CGFloat size = MAX(8, MIN(11, radius / 14));
    Text(ru ? @"Передняя" : @"Anterior", NSMakePoint(c.x, c.y + radius + 3), 0.5, Look(size, NO, ink));
    Text(ru ? @"Нижняя" : @"Inferior", NSMakePoint(c.x, c.y - radius - size - 6), 0.5, Look(size, NO, ink));
    Text(ru ? @"Перегородка" : @"Septum", NSMakePoint(c.x - radius - 5, c.y - size / 2), 1, Look(size, NO, ink));
    Text(ru ? @"Боковая" : @"Lateral", NSMakePoint(c.x + radius + 5, c.y - size / 2), 0, Look(size, NO, ink));
}

@implementation HTBullView
- (void)setMode:(HTBullMode)m { _mode = m; [self setNeedsDisplay:YES]; }
- (NSRect)area
{
    NSRect b = NSInsetRect([self bounds], 6, 6);
    CGFloat h = MIN(NSHeight(b), NSWidth(b) - 80);
    return NSMakeRect(NSMinX(b), NSMaxY(b) - h, NSWidth(b), h);
}
- (void)drawRect:(NSRect)dirty { if (self.report) HTDrawBull([self area], self.report, self.mode, HTEnglish, [NSColor labelColor]); }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (void)click:(NSEvent *)e back:(BOOL)back
{
    NSPoint p = [self convertPoint:[e locationInWindow] fromView:nil];
    NSRect r = [self area];
    CGFloat radius = BullRadius(r), dx = p.x - NSMidX(r), dy = p.y - NSMidY(r), d = hypot(dx, dy), a = atan2(dy, dx) * 180 / M_PI;
    for (int s = 0; s < HT_SEGMENTS; s++) {
        CGFloat r0, r1, a0, a1;
        Sector(s, radius, &r0, &r1, &a0, &a1);
        CGFloat t = fmod(a - a0 + 720, 360);
        if (d >= r0 && d < r1 && t < a1 - a0) { if (self.onClick) self.onClick(s, back); return; }
    }
}
- (void)mouseDown:(NSEvent *)e { [self click:e back:([e modifierFlags] & NSEventModifierFlagOption) != 0]; }
- (void)rightMouseDown:(NSEvent *)e { [self click:e back:YES]; }
@end

#pragma mark - Table

CGFloat HTDrawTable(CGFloat x, CGFloat top, CGFloat w, CGFloat h, NSArray<HTRow *> *rows, HTLanguage l, NSColor *ink)
{
    BOOL ru = l == HTRussian, z = NO, old = NO;
    for (HTRow *r in rows) { z |= r.normal.hasZ != 0; old |= r.previous != 0; }
    CGFloat size = MIN(12, h * 0.6), extra = (z ? 0.09 : 0) + (old ? 0.12 : 0);
    CGFloat name = x, value = x + w * (0.57 - extra / 2), range = x + w * (0.77 - extra * 0.75), bar = range + 10, barEnd = x + w * (1 - extra) - 6, zEnd = x + w * (old ? 0.88 : 1), oldEnd = x + w;
    NSDictionary *head = Look(size - 1, NO, [ink colorWithAlphaComponent:0.6]);
    CGFloat y = top - h;
    Text(ru ? @"норма" : @"normal", NSMakePoint(range, y + 3), 1, head);
    if (z) Text(@"z", NSMakePoint(zEnd, y + 3), 1, head);
    if (old) Text(ru ? @"ранее" : @"before", NSMakePoint(oldEnd, y + 3), 1, head);
    BOOL right = NO;
    for (HTRow *r in rows) {
        y -= h;
        if (r.parameter >= HT_RVEDV && !right) { right = YES; y -= h * 0.4; }
        [[ink colorWithAlphaComponent:0.12] setStroke];
        [NSBezierPath strokeLineFromPoint:NSMakePoint(x, y + h) toPoint:NSMakePoint(x + w, y + h)];
        NSColor *mark = r.flag ? [NSColor colorWithSRGBRed:0.85 green:0.33 blue:0.05 alpha:1] : ink;
        CGFloat b = y + (h - size * 1.25) / 2;
        Text(r.name, NSMakePoint(name, b), 0, Look(size, NO, ink));
        Text([NSString stringWithFormat:@"%@ %@", [r valueIn:l], r.unit], NSMakePoint(value, b), 1, Look(size, YES, mark));
        Text([r rangeIn:l], NSMakePoint(range, b), 1, Look(size, NO, ink));
        if (r.normal.hasZ) Text([NSString stringWithFormat:@"%@%@", r.normal.z >= 0.05 ? @"+" : @"", HTNumber(r.normal.z, 1, l)], NSMakePoint(zEnd, b), 1, Look(size, NO, ink));
        if (r.previous != 0) Text(HTNumber(r.previous, r.decimals, l), NSMakePoint(oldEnd, b), 1, Look(size, NO, ink));
        if (r.normal.source == HT_SOURCE_NONE || barEnd - bar < 24) continue;
        // The normal range is the middle half of the bar.
        CGFloat m = y + h / 2, long_ = barEnd - bar;
        [[ink colorWithAlphaComponent:0.12] setFill];
        [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(bar, m - 2.5, long_, 5) xRadius:2.5 yRadius:2.5] fill];
        [RGB(0x35C759, 0.6) setFill];
        NSRectFillUsingOperation(NSMakeRect(bar + long_ / 4, m - 2.5, long_ / 2, 5), NSCompositingOperationSourceOver);
        CGFloat t = 0.25 + 0.5 * (r.value - r.normal.low) / (r.normal.high - r.normal.low);
        t = MAX(0.03, MIN(0.97, t));
        [mark setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(bar + t * long_ - 4, m - 4, 8, 8)] fill];
    }
    return y;
}

@implementation HTTableView
- (void)setRows:(NSArray<HTRow *> *)rows
{
    _rows = rows;
    CGFloat shown = [[self enclosingScrollView] contentSize].height, h = MAX(21 * ([rows count] + 2), shown);      // the rows start at the top
    if (fabs(NSHeight([self frame]) - h) > 0.5) {
        [self setFrameSize:NSMakeSize(NSWidth([self frame]), h)];
        if (h > shown) [self scrollPoint:NSMakePoint(0, h - shown)];
    }
    [self setNeedsDisplay:YES];
}
- (void)drawRect:(NSRect)dirty { if ([self.rows count]) HTDrawTable(8, NSHeight([self bounds]) - 2, NSWidth([self bounds]) - 16, 21, self.rows, self.language, [NSColor labelColor]); }
@end
