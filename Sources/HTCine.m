//
//  HTCine.m — see HTCine.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "HTCine.h"
#import "ViewerController.h"
#if __has_include("ViewerController+ROI.h")      // IsiX keeps the ROI methods in a category
#import "ViewerController+ROI.h"
#endif
#import "DCMPix.h"
#import "DCMView.h"
#import "ROI.h"
#import "Notifications.h"

NSString *const HTNamePrefix = @"MR Heart ";

NSString *HTNameOfLabel(int label) { return label == HT_LV ? @"MR Heart LV" : label == HT_MYO ? @"MR Heart myocardium" : @"MR Heart RV"; }
uint32_t HTColourOfLabel(int label) { return label == HT_LV ? 0xF4433A : label == HT_MYO ? 0x35C759 : 0xFFC530; }

id HTValue(id object, NSString *key)
{
    @try { return [object valueForKey:key]; }
    @catch (NSException *e) { return nil; }
}

static id SeriesOf(ViewerController *v)
{
    NSArray *files = [v fileList:[v curMovieIndex]];
    return [files count] ? HTValue(files[0], @"series") : nil;
}

NSString *HTStudyUID(ViewerController *v)
{
    id uid = HTValue(HTValue(SeriesOf(v), @"study"), @"studyInstanceUID");
    return [uid isKindOfClass:[NSString class]] ? uid : nil;
}

NSString *HTSeriesUID(ViewerController *v)
{
    id series = SeriesOf(v), uid = HTValue(series, @"seriesInstanceUID") ?: HTValue(series, @"seriesDICOMUID");
    return [uid isKindOfClass:[NSString class]] ? uid : @"";
}

NSString *HTSeriesName(ViewerController *v)
{
    id name = HTValue(SeriesOf(v), @"name");
    return [name isKindOfClass:[NSString class]] ? name : @"";
}

#pragma mark - ROIs on one image

// Removed ROIs are kept for a few seconds, each with the address of its viewer: the viewer may hold
// an unowned pointer to one (under the mouse, or last selected) until its next redraw.
static NSMutableArray *Graveyard(void)
{
    static NSMutableArray *g = nil;
    if (!g) g = [NSMutableArray array];
    return g;
}

static void RemoveFromList(NSMutableArray *rois, NSIndexSet *idx, ViewerController *viewer)
{
    if (![idx count]) return;
    NSValue *owner = [NSValue valueWithPointer:(__bridge const void *)viewer];
    NSMutableArray *entries = [NSMutableArray array];
    for (ROI *r in [rois objectsAtIndexes:idx]) [entries addObject:@[r, owner]];
    [Graveyard() addObjectsFromArray:entries];
    [rois removeObjectsAtIndexes:idx];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [Graveyard() removeObjectsInArray:entries];
    });
}

void HTForgetViewer(ViewerController *v)
{
    const void *key = (__bridge const void *)v;
    for (NSArray *entry in Graveyard()) if ([entry[1] pointerValue] == key) [(ROI *)entry[0] setCurView:nil];
}

static NSIndexSet *IndexesNamed(NSArray *list, NSString *name)
{
    return [list indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) {
        return [r type] == tPlain && [[r name] isEqualToString:name];
    }];
}

void HTRemoveAll(ViewerController *v)
{
    BOOL any = NO;
    for (long m = 0; m < MAX(1, (long)[v maxMovieIndex]); m++)
        for (NSMutableArray *list in [v roiList:m]) {
            NSIndexSet *idx = [list indexesOfObjectsPassingTest:^BOOL(ROI *r, NSUInteger i, BOOL *stop) { return [[r name] hasPrefix:HTNamePrefix]; }];
            if (![idx count]) continue;
            any = YES;
            RemoveFromList(list, idx, v);
        }
    if (any) [v needsDisplayUpdate];
}

static ROI *NewBrush(const uint8_t *mask, BOOL fullSize, ViewerController *v, DCMPix *pix, int label)
{
    long w = [pix pwidth], h = [pix pheight], any = 0;
    unsigned char *tex = (unsigned char *)malloc((size_t)(w * h));
    if (!tex) return nil;
    for (long p = 0; p < w * h; p++) { tex[p] = mask[p] ? 255 : 0; any |= mask[p]; }
    if (!any && fullSize) tex[0] = 255;            // an ROI is never created empty; taken out below
    NSString *name = HTNameOfLabel(label);
    ROI *r = nil;
    if (any || fullSize)
        r = [[ROI alloc] initWithTexture:tex textWidth:(int)w textHeight:(int)h textName:name positionX:0 positionY:0
                                spacingX:[pix pixelSpacingX] spacingY:[pix pixelSpacingY] imageOrigin:NSMakePoint([pix originX], [pix originY])];
    free(tex);
    if (!r) return nil;
    [r setPix:pix];
    [r setCurView:[v imageView]];
    [r setName:name];
    uint32_t c = HTColourOfLabel(label);
    RGBColor colour = {(unsigned short)(((c >> 16) & 255) * 257), (unsigned short)(((c >> 8) & 255) * 257), (unsigned short)((c & 255) * 257)};
    [r setColor:colour];
    [r setOpacity:0.22];
    [r setDisplayTextualData:NO];                  // the measurements are in the plugin's window
    if (fullSize) {
        unsigned char *t = (unsigned char *)malloc((size_t)(w * h));
        if (!t) return nil;
        for (long p = 0; p < w * h; p++) t[p] = mask[p] ? 255 : 0;
        [r setTexture:t width:(int)w height:(int)h];   // takes ownership of t
    }
    return r;
}

// Changes the pixels of an ROI without replacing the ROI, when the mask fits its texture.
static BOOL UpdateInPlace(ROI *r, const uint8_t *mask, long w, long h)
{
    int tw = [r textureWidth], th = [r textureHeight], ox = [r textureUpLeftCornerX], oy = [r textureUpLeftCornerY];
    if (tw <= 0 || th <= 0 || ![r textureBuffer]) return NO;
    long any = 0;
    for (long p = 0; p < w * h; p++) {
        if (!mask[p]) continue;
        long x = p % w, y = p / w;
        if (x < ox || y < oy || x >= ox + tw || y >= oy + th) return NO;
        any = 1;
    }
    if (!any) return NO;
    unsigned char *t = (unsigned char *)malloc((size_t)tw * (size_t)th);
    if (!t) return NO;
    for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
        long X = x + ox, Y = y + oy;
        t[y * tw + x] = (X >= 0 && Y >= 0 && X < w && Y < h && mask[Y * w + X]) ? 255 : 0;
    }
    [r setTexture:t width:tw height:th];           // takes ownership of t
    return YES;
}

#pragma mark - The cine

typedef struct { int movie, index; } Where;

@interface HTCine ()
{
    HTSize _size;
    HTAxes _axes;
    NSMutableData *_where;                         // Where, phases x slices
}
@property (weak, readwrite) ViewerController *viewer;
@property (readwrite) int phases, slices;
@property (strong, readwrite) NSArray<NSNumber *> *thickness;
@property (copy, readwrite) NSString *note;
@property (strong) NSArray<NSArray *> *pixels;     // the DCMPix of each phase, by slice
@end

@implementation HTCine

- (HTSize)size { return _size; }
- (HTAxes)axes { return _axes; }
- (Where)where:(int)phase :(int)slice { return ((const Where *)[_where bytes])[phase * self.slices + slice]; }

+ (HTCine *)cineOfViewer:(ViewerController *)viewer error:(NSString **)error
{
#define FAIL(s) do { if (error) *error = (s); return nil; } while (0)
    if (!viewer) FAIL(@"No series is open.");
    long movies = MAX(1, (long)[viewer maxMovieIndex]);
    DCMPix *first = [[viewer pixList:0] firstObject];
    if (!first) FAIL(@"This series has no images.");
    double o[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};
    [first orientationDouble:o];
    double nx = o[1] * o[5] - o[2] * o[4], ny = o[2] * o[3] - o[0] * o[5], nz = o[0] * o[4] - o[1] * o[3];
    long w = [first pwidth], h = [first pheight];

    // Every image: @[position along the normal, instance number, movie, index, pix]
    NSMutableArray<NSArray *> *all = [NSMutableArray array];
    for (long m = 0; m < movies; m++) {
        NSArray *pixList = [viewer pixList:m], *files = [viewer fileList:m];
        for (NSUInteger i = 0; i < [pixList count]; i++) {
            DCMPix *p = pixList[i];
            double q[9] = {0};
            [p orientationDouble:q];
            double same = q[0] * o[0] + q[1] * o[1] + q[2] * o[2] + q[3] * o[3] + q[4] * o[4] + q[5] * o[5];
            if ([p pwidth] != w || [p pheight] != h || same < 1.99) FAIL(@"The images of this series differ in size or orientation. Open the short-axis cine alone.");
            id number = i < [files count] ? HTValue(files[i], @"instanceNumber") : nil;
            [all addObject:@[@([p originX] * nx + [p originY] * ny + [p originZ] * nz), [number isKindOfClass:[NSNumber class]] ? number : @0, @(m), @(i), p]];
        }
    }
    [all sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    NSMutableArray<NSMutableArray *> *stacks = [NSMutableArray array];       // the images of each slice position
    double level = 0;
    for (NSArray *a in all) {
        if (![stacks count] || [a[0] doubleValue] - level > 1) { [stacks addObject:[NSMutableArray array]]; level = [a[0] doubleValue]; }
        [[stacks lastObject] addObject:a];
    }
    // In time: by movie (4D), then by instance number, else as listed.
    for (NSMutableArray *s in stacks)
        [s sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
            for (int k = 2; k > 0; k--) { NSComparisonResult r = [a[(NSUInteger)k] compare:b[(NSUInteger)k]]; if (r != NSOrderedSame) return r; }
            return [a[3] compare:b[3]];
        }];
    NSCountedSet *counts = [NSCountedSet set];
    for (NSArray *s in stacks) [counts addObject:@([s count])];
    NSUInteger P = 0, votes = 0;
    for (NSNumber *c in counts) if ([counts countForObject:c] > votes || ([counts countForObject:c] == votes && [c unsignedIntegerValue] > P)) { votes = [counts countForObject:c]; P = [c unsignedIntegerValue]; }
    // Lone images, such as a localiser saved in the series, are no slices of the cine.
    NSIndexSet *few = [stacks indexesOfObjectsPassingTest:^BOOL(NSMutableArray *s, NSUInteger i, BOOL *stop) { return [s count] * 2 < P; }];
    [stacks removeObjectsAtIndexes:few];
    if (P < 5) FAIL(@"This is not a cine: there are fewer than 5 heart phases at each position. Bring the short-axis cine to the front.");
    if ([stacks count] < 4) FAIL(@"This cine has fewer than 4 slices. Bring the short-axis stack to the front. If every slice is a series of its own, select them all in the database and open them together in one window.");

    HTCine *c = [[HTCine alloc] init];
    c.viewer = viewer;
    c.phases = (int)P;
    c.slices = (int)[stacks count];
    c->_size = (HTSize){(int)w, (int)h, [first pixelSpacingX] > 0 ? [first pixelSpacingX] : 1, [first pixelSpacingY] > 0 ? [first pixelSpacingY] : 1};
    for (int i = 0; i < 3; i++) { c->_axes.row[i] = o[i]; c->_axes.col[i] = o[3 + i]; }
    c->_where = [NSMutableData dataWithLength:P * [stacks count] * sizeof(Where)];
    Where *where = [c->_where mutableBytes];
    NSMutableArray *pixels = [NSMutableArray array];
    BOOL repeated = NO, uneven = NO;
    for (NSUInteger p = 0; p < P; p++) {
        NSMutableArray *row = [NSMutableArray array];
        for (NSUInteger k = 0; k < [stacks count]; k++) {
            NSArray *s = stacks[k];
            NSUInteger have = [s count], at = p;
            if (have != P && have % P == 0) { at = have - P + p; repeated = YES; }            // measured again: the last time counts
            else if (have != P) { at = MIN(have - 1, (NSUInteger)((p + 0.5) * have / P)); uneven = YES; }
            NSArray *a = s[at];
            where[p * [stacks count] + k] = (Where){[a[2] intValue], [a[3] intValue]};
            [row addObject:a[4]];
        }
        [pixels addObject:row];
    }
    c.pixels = pixels;

    NSUInteger n = [stacks count];
    NSMutableArray<NSNumber *> *gaps = [NSMutableArray array], *thick = [NSMutableArray array];
    for (NSUInteger k = 1; k < n; k++) [gaps addObject:@([stacks[k][0][0] doubleValue] - [stacks[k - 1][0][0] doubleValue])];
    double median = [[gaps sortedArrayUsingSelector:@selector(compare:)][[gaps count] / 2] doubleValue], widest = 0;
    for (NSUInteger k = 0; k < n; k++) {
        double before = k ? [gaps[k - 1] doubleValue] : median, after = k + 1 < n ? [gaps[k] doubleValue] : median;
        [thick addObject:@((before + after) / 2)];
        widest = MAX(widest, MAX(before, after));
    }
    c.thickness = thick;
    NSMutableArray *notes = [NSMutableArray array];
    if (widest > 1.5 * median) [notes addObject:[NSString stringWithFormat:@"There is a gap of %.0f mm between two slices (usually %.0f mm): a slice may be missing.", widest, median]];
    if (repeated) [notes addObject:@"Some slices were measured twice: the last measurement is used."];
    if (uneven) [notes addObject:@"The slices have different numbers of phases: they were matched by their place in the cycle."];
    c.note = [notes count] ? [notes componentsJoinedByString:@" "] : nil;
    return c;
#undef FAIL
}

- (BOOL)sameAs:(HTCine *)other
{
    if (!other || other.viewer != self.viewer || !self.viewer || other.phases != self.phases || other.slices != self.slices) return NO;
    return other.pixels[0][0] == self.pixels[0][0] && [[other.pixels lastObject] lastObject] == [[self.pixels lastObject] lastObject];
}

- (const float *)imageOfPhase:(int)p slice:(int)k
{
    if (!self.viewer) return NULL;
    DCMPix *pix = self.pixels[(NSUInteger)p][(NSUInteger)k];
    return [pix isRGB] ? NULL : [pix fImage];
}

- (id)holdImages:(const float **)images
{
    ViewerController *v = self.viewer;
    if (!v || ![v isEverythingLoaded]) return nil;
    size_t size = (size_t)_size.w * (size_t)_size.h;
    NSMutableArray *held = [NSMutableArray array];
    NSMutableArray<NSData *> *volumes = [NSMutableArray array];
    for (long m = 0; m < MAX(1, (long)[v maxMovieIndex]); m++) { NSData *d = [v volumeData:m]; if (d) { [volumes addObject:d]; [held addObject:d]; } }
    for (int i = 0; i < self.phases * self.slices; i++) {
        const float *f = [self imageOfPhase:i / self.slices slice:i % self.slices];
        if (!f) return nil;
        BOOL inside = NO;
        for (NSData *d in volumes) { const char *a = [d bytes]; inside |= (const char *)f >= a && (const char *)(f + size) <= a + [d length]; }
        if (!inside) { NSData *copy = [NSData dataWithBytes:f length:size * sizeof(float)]; [held addObject:copy]; f = [copy bytes]; }
        images[i] = f;
    }
    return held;
}

- (NSString *)fileOfPhase:(int)p slice:(int)k
{
    if (!self.viewer) return nil;
    id path = HTValue(self.pixels[(NSUInteger)p][(NSUInteger)k], @"srcFile");
    return [path isKindOfClass:[NSString class]] ? path : nil;
}

- (long)imageNumberOfPhase:(int)p slice:(int)k { return [self where:p :k].index + 1; }

- (void)showPhase:(int)p slice:(int)k
{
    ViewerController *v = self.viewer;
    if (!v || p < 0 || k < 0 || p >= self.phases || k >= self.slices) return;
    Where a = [self where:p :k];
    if ([v curMovieIndex] != a.movie) [v setMovieIndex:(short)a.movie];
    long count = (long)[[v pixList:a.movie] count];
    if (a.index >= count) return;
    [v setImageIndex:[[v imageView] flippedData] ? count - 1 - a.index : a.index];
    [v needsDisplayUpdate];
}

- (BOOL)currentPhase:(int *)phase slice:(int *)slice
{
    ViewerController *v = self.viewer;
    if (!v) return NO;
    int movie = [v curMovieIndex], index = [[v imageView] curImage];
    const Where *a = [_where bytes];
    for (int i = 0; i < self.phases * self.slices; i++)
        if (a[i].movie == movie && a[i].index == index) { *phase = i / self.slices; *slice = i % self.slices; return YES; }
    return NO;
}

- (NSMutableArray *)listOfPhase:(int)p slice:(int)k
{
    ViewerController *v = self.viewer;
    Where a = [self where:p :k];
    if (!v || a.movie >= MAX(1, (int)[v maxMovieIndex])) return nil;
    NSArray *perImage = [v roiList:a.movie], *pixList = [v pixList:a.movie];
    // The viewer may show another series by now.
    if (a.index >= (int)[perImage count] || a.index >= (int)[pixList count] || pixList[(NSUInteger)a.index] != self.pixels[(NSUInteger)p][(NSUInteger)k]) return nil;
    return perImage[(NSUInteger)a.index];
}

- (void)drawLabels:(const uint8_t *)labels phase:(int)p slice:(int)k
{
    NSMutableArray *list = [self listOfPhase:p slice:k];
    if (!list) return;
    ViewerController *v = self.viewer;
    DCMPix *pix = self.pixels[(NSUInteger)p][(NSUInteger)k];
    size_t size = (size_t)_size.w * (size_t)_size.h;
    uint8_t *mask = malloc(size);
    if (!mask) return;
    for (int c = HT_LV; c <= HT_RV; c++) {
        long any = 0;
        for (size_t i = 0; i < size; i++) any += mask[i] = labels && labels[i] == c;
        NSIndexSet *old = IndexesNamed(list, HTNameOfLabel(c));
        if (any && [old count] == 1) {
            ROI *r = list[[old firstIndex]];
            if (UpdateInPlace(r, mask, _size.w, _size.h)) {
                [[NSNotificationCenter defaultCenter] postNotificationName:OsirixROIChangeNotification object:r userInfo:nil];
                continue;
            }
        }
        RemoveFromList(list, old, v);
        ROI *r = any ? NewBrush(mask, NO, v, pix, c) : nil;
        if (r) [list addObject:r];
    }
    free(mask);
}

// The painted ROI gets a texture as large as the image, so that the stroke can change it in place.
- (void)beginStroke:(const uint8_t *)labels phase:(int)p slice:(int)k painting:(int)label
{
    NSMutableArray *list = [self listOfPhase:p slice:k];
    size_t size = (size_t)_size.w * (size_t)_size.h;
    uint8_t *mask = list ? malloc(size) : NULL;
    if (!mask) return;
    for (size_t i = 0; i < size; i++) mask[i] = labels[i] == label;
    ROI *r = NewBrush(mask, YES, self.viewer, self.pixels[(NSUInteger)p][(NSUInteger)k], label);
    free(mask);
    if (!r) return;
    RemoveFromList(list, IndexesNamed(list, HTNameOfLabel(label)), self.viewer);
    [list addObject:r];
}

- (BOOL)readLabels:(uint8_t *)labels phase:(int)p slice:(int)k
{
    size_t size = (size_t)_size.w * (size_t)_size.h;
    memset(labels, 0, size);
    NSArray *list = [self listOfPhase:p slice:k];
    if (!list) return NO;
    static const int order[3] = {HT_RV, HT_MYO, HT_LV};       // the later one wins where two overlap
    for (int c = 0; c < 3; c++)
        for (ROI *r in list) {
            if ([r type] != tPlain || ![[r name] isEqualToString:HTNameOfLabel(order[c])]) continue;
            unsigned char *t = [r textureBuffer];
            int tw = [r textureWidth], th = [r textureHeight], ox = [r textureUpLeftCornerX], oy = [r textureUpLeftCornerY];
            if (!t || tw <= 0 || th <= 0) continue;
            for (int y = 0; y < th; y++) for (int x = 0; x < tw; x++) {
                int X = x + ox, Y = y + oy;
                if (t[y * tw + x] && X >= 0 && Y >= 0 && X < _size.w && Y < _size.h) labels[(size_t)Y * (size_t)_size.w + (size_t)X] = (uint8_t)order[c];
            }
        }
    return YES;
}

- (void)detach { self.viewer = nil; self.pixels = @[]; }

@end
