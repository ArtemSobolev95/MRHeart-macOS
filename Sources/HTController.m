//
//  HTController.m — MR Heart for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
//  The labels of all phases are kept here (self.clean). The brush ROIs on the images of end diastole and end systole
//  show them; what the user changes on those ROIs with the viewer's own tools is read back.
//
#import "HTController.h"
#import "HTCine.h"
#import "HTReport.h"
#import "HTExport.h"
#import "HTViews.h"
#import "HTReportPDF.h"
#import "ViewerController.h"
#if __has_include("ViewerController+ROI.h")
#import "ViewerController+ROI.h"
#endif
#import "DCMPix.h"
#import "DCMView.h"
#if __has_include("DCMView+WindowLevel.h")       // IsiX keeps the coordinate conversions in a category
#import "DCMView+WindowLevel.h"
#endif
#import "ROI.h"
#import "Notifications.h"
#include <stdatomic.h>

static const CGFloat kLeftWidth = 440, kTextWidth = 412, kSideWidth = 640, kHeight = 700;
static NSString *const kKeyLanguage = @"MRHeartReportLanguage", *const kKeyRadius = @"MRHeartBrushRadius", *const kKeySide = @"MRHeartSidePane";
enum { MAX_SLICES = 64 };

typedef struct { atomic_int cancelled, done, failed; } Job;

@interface NSObject (HTDicomObject)
+ (id)objectWithContentsOfFile:(NSString *)file decodingPixelData:(BOOL)decodePixelData;
- (id)attributeValueWithName:(NSString *)name;
@end

@interface HTController ()
@property (strong) NSPanel *panel;
@property (strong) HTStudy *study;
@property (strong) HTCine *cine;
@property (copy) NSString *seriesUID;            // of the cine
@property (strong) HTReport *report;
@property (strong) NSMutableData *clean, *raw;   // labels, phases x slices x h x w: in use; as the network gave them. nil if there are none
@property (strong) NSMutableIndexSet *known;     // the phases with labels
@property (strong) NSArray<NSNumber *> *curveLV, *curveRV;
@property (strong) NSArray<HTCell *> *cells;
@property (assign) int ed, es;
@property (assign) HTPlace place;
@property (assign) BOOL textByUser, busy, refreshPending, drawing, readBack;
// Left
@property (strong) NSSegmentedControl *stepControl, *sideControl, *bullControl;
@property (strong) NSView *stepHost, *sideHost, *left, *side;
@property (strong) NSArray<NSView *> *steps, *sides;
@property (strong) NSTextField *seriesLabel, *noteLabel, *statusLabel, *resultLabel, *warningLabel, *bsaLabel, *sourceLabel, *checksLabel, *bullHint;
@property (strong) NSButton *segmentButton, *sideButton, *motionBox, *lgeBox;
@property (strong) NSProgressIndicator *progress;
@property (strong) NSPopUpButton *edPopup, *esPopup, *sexPopup, *childPopup, *languagePopup;
@property (strong) NSTextField *ageField, *heightField, *weightField, *rateField, *commentField, *radiusLabel;
@property (strong) NSSlider *radiusSlider;
@property (strong) HTTableView *table;
@property (strong) NSTextView *textView;
@property (strong) NSMutableArray<NSButton *> *toolButtons;            // drawn by the plugin, blue while active
// Right
@property (strong) HTOverview *overview;
@property (strong) HTCurveView *curveView;
@property (strong) HTBullView *bullView;
// Brush
@property (copy) NSString *tool;                 // "1" LV, "2" myocardium, "3" RV, "0" eraser
@property (strong) id mouseMonitor;
@property (assign) BOOL stroking;
@property (assign) int strokeLabel, strokeRole, strokeSlice;
@property (assign) NSPoint lastPoint;
@property (assign) CFAbsoluteTime lastDraw;
@property (strong) NSDictionary *undo;           // role, slice, labels and switches before the last change
@end

@implementation HTController
{
    HTNet *_net;
    Job *_job;                                   // the running segmentation
    BOOL _on[2][MAX_SLICES][2];                  // [HT_ED/HT_ES][slice][HT_LEFT/HT_RIGHT]: counted
}

+ (HTController *)sharedController
{
    static HTController *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [[HTController alloc] init]; });
    return shared;
}

- (instancetype)init
{
    if ((self = [super init])) {
        [[NSUserDefaults standardUserDefaults] registerDefaults:@{kKeyLanguage: @0, kKeyRadius: @5, kKeySide: @YES}];
        self.report = [[HTReport alloc] init];
        self.known = [NSMutableIndexSet indexSet];
        self.ed = self.es = -1;
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(viewerClosed:) name:OsirixCloseViewerNotification object:nil];
        [nc addObserver:self selector:@selector(roiChanged:) name:OsirixROIChangeNotification object:nil];
        [nc addObserver:self selector:@selector(roiChanged:) name:OsirixRemoveROINotification object:nil];
        [nc addObserver:self selector:@selector(imageShown:) name:OsirixDCMUpdateCurrentImageNotification object:nil];
        [nc addObserver:self selector:@selector(viewerLoaded:) name:OsirixViewerControllerDidLoadImagesNotification object:nil];
        [nc addObserver:self selector:@selector(appQuits:) name:NSApplicationWillTerminateNotification object:nil];
    }
    return self;
}

- (HTLanguage)language { return [[NSUserDefaults standardUserDefaults] integerForKey:kKeyLanguage] == 1 ? HTEnglish : HTRussian; }
- (void)say:(NSString *)s { [self.statusLabel setTextColor:[NSColor secondaryLabelColor]]; [self.statusLabel setStringValue:s ?: @""]; }
- (void)refuse:(NSString *)s { [self say:s]; [self.statusLabel setTextColor:[NSColor systemOrangeColor]]; NSBeep(); }

- (BOOL)confirm:(NSString *)question info:(NSString *)info button:(NSString *)button
{
    NSAlert *a = [[NSAlert alloc] init];
    [a setMessageText:question];
    [a setInformativeText:info ?: @""];
    [a addButtonWithTitle:button];
    [a addButtonWithTitle:@"Cancel"];
    return [a runModal] == NSAlertFirstButtonReturn;
}

#pragma mark - Labels

- (size_t)plane { HTSize s = self.cine.size; return (size_t)s.w * (size_t)s.h; }
- (int)phaseOf:(int)role { return role == HT_ED ? self.ed : self.es; }
- (int)roleOfPhase:(int)phase { return phase == self.ed ? HT_ED : phase == self.es ? HT_ES : -1; }
- (BOOL)hasContours { return self.clean && self.ed >= 0 && self.es >= 0; }

- (uint8_t *)labelsOfPhase:(int)p slice:(int)k
{
    return self.clean && p >= 0 && k >= 0 ? (uint8_t *)[self.clean mutableBytes] + ((size_t)p * (size_t)self.cine.slices + (size_t)k) * [self plane] : NULL;
}

static BOOL Contains(const uint8_t *l, size_t n, int a, int b) { for (size_t i = 0; i < n; i++) if (l[i] == a || l[i] == b) return YES; return NO; }

- (BOOL)role:(int)role slice:(int)k has:(int)ventricle
{
    const uint8_t *l = [self labelsOfPhase:[self phaseOf:role] slice:k];
    return l && (ventricle == HT_RIGHT ? Contains(l, [self plane], HT_RV, HT_RV) : Contains(l, [self plane], HT_LV, HT_MYO));
}

// Everything that has a contour counts.
- (void)switchOnRole:(int)role
{
    for (int k = 0; k < self.cine.slices; k++) for (int v = 0; v < 2; v++) _on[role][k][v] = [self role:role slice:k has:v];
}

// The labels that count, for the images and the measurements. Free the result.
- (uint8_t *)newCountedRole:(int)role slice:(int)k
{
    const uint8_t *l = [self labelsOfPhase:[self phaseOf:role] slice:k];
    size_t n = [self plane];
    uint8_t *c = l ? malloc(n) : NULL;
    if (!c) return NULL;
    for (size_t i = 0; i < n; i++) c[i] = l[i] == HT_NONE || !_on[role][k][l[i] == HT_RV ? HT_RIGHT : HT_LEFT] ? HT_NONE : l[i];
    return c;
}

- (void)drawRole:(int)role slice:(int)k
{
    uint8_t *c = [self newCountedRole:role slice:k];
    if (!c) return;
    self.drawing = YES;
    [self.cine drawLabels:c phase:[self phaseOf:role] slice:k];
    self.drawing = NO;
    free(c);
}

- (void)drawAll
{
    if (!self.cine.viewer) return;
    self.drawing = YES;
    HTRemoveAll(self.cine.viewer);
    self.drawing = NO;
    if (![self hasContours]) return;
    for (int role = 0; role < 2; role++) for (int k = 0; k < self.cine.slices; k++) [self drawRole:role slice:k];
    [self.cine.viewer needsDisplayUpdate];
}

- (void)rememberRole:(int)role slice:(int)k
{
    self.undo = @{@"role": @(role), @"slice": @(k), @"phase": @([self phaseOf:role]), @"labels": [NSData dataWithBytes:[self labelsOfPhase:[self phaseOf:role] slice:k] length:[self plane]],
                  @"left": @(_on[role][k][HT_LEFT]), @"right": @(_on[role][k][HT_RIGHT])};
}

- (void)changedRole:(int)role slice:(int)k
{
    [self drawRole:role slice:k];
    [self.cine.viewer needsDisplayUpdate];
    [self scheduleRefresh];
}

#pragma mark - Study

- (void)useViewer:(ViewerController *)v
{
    NSString *problem = nil;
    HTCine *cine = [HTCine cineOfViewer:v error:&problem];
    HTStudy *study = cine ? [HTStudy studyOfViewer:v] : nil;
    if (cine && cine.slices > MAX_SLICES) { cine = nil; problem = @"This series has more than 64 slice positions: it is not a short-axis cine."; }
    if (!cine || !study) { [self refuse:problem ?: @"This series belongs to no study in the database."]; return; }
    if (self.busy) { [self refuse:@"Wait until the segmentation has finished, or stop it."]; return; }
    [self saveState];
    [self stopTool];
    self.study = study;
    self.cine = cine;
    self.seriesUID = HTSeriesUID(v);
    self.clean = self.raw = nil;
    [self.known removeAllIndexes];
    self.curveLV = self.curveRV = nil;
    self.cells = nil;
    self.ed = self.es = -1;
    self.undo = nil;
    self.textByUser = NO;
    memset(_on, 0, sizeof _on);
    [self.report clear];
    [self readHeaders];
    [self loadState];
    [self findPrevious];
    [self fillPhases];
    [self drawAll];
    [self refresh];
    [self say:[self hasContours] ? @"The contours and results saved earlier are back." : @"Click “Segment Heart”."];
}

static double Num(id v) { return [v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSString class]] ? [v doubleValue] : [v isKindOfClass:[NSArray class]] && [v count] ? Num([v firstObject]) : 0; }

static NSDate *Day(NSString *s)
{
    if ([s length] != 8) return nil;
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyyMMdd";
    return [f dateFromString:s];
}

// Sex, age, height and weight, heart rate and the time between phases, as far as the files have them.
- (void)readHeaders
{
    HTReport *r = self.report;
    r.sex = [self.study.sex isEqualToString:@"M"] ? HT_MALE : [self.study.sex isEqualToString:@"F"] ? HT_FEMALE : HT_SEX_UNKNOWN;
    NSDate *born = Day(self.study.birthDate), *then = Day(self.study.date);
    if (born && then && [then compare:born] != NSOrderedAscending) r.age = [then timeIntervalSinceDate:born] / (365.25 * 86400);
    r.phases = self.cine.phases;
    Class dcm = NSClassFromString(@"DCMObject");
    if (![dcm respondsToSelector:@selector(objectWithContentsOfFile:decodingPixelData:)]) return;
    double first = -1, last = -1, interval = 0, rate = 0;
    int k = self.cine.slices / 2;
    NSString *before = nil;
    for (int p = 0; p < self.cine.phases; p += MAX(1, self.cine.phases - 1)) {              // the first and the last phase
        NSString *path = [self.cine fileOfPhase:p slice:k];
        if (![path length] || [path isEqualToString:before]) break;                        // one file for all phases: no times to read
        before = path;
        @try {
            id o = [dcm objectWithContentsOfFile:path decodingPixelData:NO];
            if (![o respondsToSelector:@selector(attributeValueWithName:)]) break;
            id t = [o attributeValueWithName:@"TriggerTime"];
            if (t) { if (p == 0) first = Num(t); else last = Num(t); }
            if (p == 0) {
                interval = Num([o attributeValueWithName:@"NominalInterval"]);
                rate = Num([o attributeValueWithName:@"HeartRate"]);
                double size = Num([o attributeValueWithName:@"PatientsSize"]), weight = Num([o attributeValueWithName:@"PatientsWeight"]);
                if (size > 0.3 && size < 2.5) r.height = round(size * 1000) / 10;          // metres in DICOM
                else if (size >= 30 && size < 250) r.height = size;                         // some scanners write cm
                if (weight > 1 && weight < 400) r.weight = weight;
            }
        } @catch (NSException *e) { break; }
    }
    if (first >= 0 && last > first && last - first < 3000) r.frameTime = (last - first) / (self.cine.phases - 1);
    if (interval > 250 && interval < 3000) r.heartRate = round(60000 / interval);
    else if (rate > 20 && rate < 250) r.heartRate = round(rate);
    else if (r.frameTime > 0) { double t = 60000 / (r.frameTime * self.cine.phases); if (t > 20 && t < 250) r.heartRate = round(t); }
    if (r.frameTime <= 0 && r.heartRate > 0) r.frameTime = 60000 / r.heartRate / self.cine.phases;
}

- (void)useFrontSeries:(id)sender
{
    ViewerController *v = [ViewerController frontMostDisplayed2DViewer];
    if (!v) { [self refuse:@"Open the short-axis cine first."]; return; }
    [self useViewer:v];
}

- (void)showForViewer:(ViewerController *)viewer
{
    if (!self.panel) [self buildPanel];
    if (![self.panel isVisible]) {
        NSRect vf = viewer ? [[viewer window] frame] : [[NSScreen mainScreen] visibleFrame], screen = [[[viewer window] screen] ?: [NSScreen mainScreen] visibleFrame], f = [self.panel frame];
        f.origin.x = MAX(NSMinX(screen), MIN(NSMaxX(vf), NSMaxX(screen)) - NSWidth(f) - 10);
        f.origin.y = MAX(NSMinY(screen), MIN(NSMaxY(vf), NSMaxY(screen)) - NSHeight(f) - 40);
        [self.panel setFrame:f display:YES];
    }
    [self.panel orderFront:nil];
    if (!viewer || self.busy) return;
    if (self.cine && [[HTCine cineOfViewer:viewer error:NULL] sameAs:self.cine]) return;
    [self useViewer:viewer];
}

#pragma mark State on disk

- (NSString *)pathWithExtension:(NSString *)extension
{
    if (![self.study.uid length]) return nil;
    NSMutableCharacterSet *ok = [NSMutableCharacterSet alphanumericCharacterSet];
    [ok addCharactersInString:@".-"];
    NSString *name = [[self.study.uid componentsSeparatedByCharactersInSet:[ok invertedSet]] componentsJoinedByString:@"_"];
    return [[HTSupportFolder(@"Reports") stringByAppendingPathComponent:name] stringByAppendingPathExtension:extension];
}

static void Write(NSData *d, NSString *path)
{
    [d writeToFile:path options:NSDataWritingAtomic error:NULL];
    [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0600} ofItemAtPath:path error:NULL];
}

- (void)saveState
{
    NSString *path = [self pathWithExtension:@"json"];
    if (!path || !self.cine) return;
    NSMutableDictionary *d = [[self.report state] mutableCopy];
    d[@"patientID"] = self.study.patientID ?: @"";
    d[@"name"] = self.study.name ?: @"";
    d[@"date"] = self.study.date ?: @"";
    d[@"series"] = self.seriesUID ?: @"";
    if (self.textByUser) d[@"text"] = [[self.textView string] copy];
    if ([self hasContours]) {
        HTSize s = self.cine.size;
        NSMutableArray *on = [NSMutableArray array];
        NSMutableData *labels = [NSMutableData data];
        for (int role = 0; role < 2; role++) {
            [labels appendBytes:[self labelsOfPhase:[self phaseOf:role] slice:0] length:[self plane] * (size_t)self.cine.slices];
            for (int k = 0; k < self.cine.slices; k++) for (int v = 0; v < 2; v++) [on addObject:@(_on[role][k][v])];
        }
        d[@"contours"] = @{@"w": @(s.w), @"h": @(s.h), @"slices": @(self.cine.slices), @"phases": @(self.cine.phases), @"ed": @(self.ed), @"es": @(self.es), @"on": on,
                           @"lv": self.curveLV ?: @[], @"rv": self.curveRV ?: @[], @"place": @[@(self.place.x), @(self.place.y), @(self.place.diameter)]};
        NSData *packed = [labels compressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
        if (packed) Write(packed, [self pathWithExtension:@"labels"]);
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:NULL];
    if (json) Write(json, path);
}

static NSDictionary *ReadJSON(NSString *path)
{
    NSData *json = path ? [NSData dataWithContentsOfFile:path] : nil;
    id d = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL] : nil;
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static NSArray *Numbers(id a, NSUInteger count)
{
    if (![a isKindOfClass:[NSArray class]] || [a count] != count) return nil;
    for (id x in a) if (![x isKindOfClass:[NSNumber class]]) return nil;
    return a;
}

- (void)loadState
{
    NSDictionary *d = ReadJSON([self pathWithExtension:@"json"]);
    if (!d) return;
    double frame = self.report.frameTime;
    [self.report setState:d];
    self.report.frameTime = frame;
    self.report.phases = self.cine.phases;
    if ([d[@"text"] isKindOfClass:[NSString class]]) { [self.textView setString:d[@"text"]]; self.textByUser = YES; }
    NSDictionary *c = d[@"contours"];
    HTSize s = self.cine.size;
    int n = self.cine.slices, P = self.cine.phases;
    if (![c isKindOfClass:[NSDictionary class]] || ![d[@"series"] isEqual:self.seriesUID ?: @""]) return;
    if (Num(c[@"w"]) != s.w || Num(c[@"h"]) != s.h || Num(c[@"slices"]) != n || Num(c[@"phases"]) != P) return;
    int ed = (int)Num(c[@"ed"]), es = (int)Num(c[@"es"]);
    NSArray *on = Numbers(c[@"on"], (NSUInteger)n * 4), *place = Numbers(c[@"place"], 3);
    NSData *packed = [NSData dataWithContentsOfFile:[self pathWithExtension:@"labels"]];
    NSData *labels = packed ? [packed decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL] : nil;
    size_t volume = [self plane] * (size_t)n;
    if (ed < 0 || es < 0 || ed >= P || es >= P || !on || !place || [labels length] != 2 * volume) return;
    self.clean = [NSMutableData dataWithLength:volume * (size_t)P];
    if (![self.clean mutableBytes]) { self.clean = nil; return; }
    self.ed = ed; self.es = es;
    for (int role = 0; role < 2; role++) {
        uint8_t *to = [self labelsOfPhase:[self phaseOf:role] slice:0];
        memcpy(to, (const uint8_t *)[labels bytes] + (size_t)role * volume, volume);
        for (size_t i = 0; i < volume; i++) if (to[i] >= HT_LABELS) to[i] = HT_NONE;
        for (int k = 0; k < n; k++) for (int v = 0; v < 2; v++) _on[role][k][v] = [on[(NSUInteger)((role * n + k) * 2 + v)] boolValue];
    }
    [self.known addIndex:(NSUInteger)ed];
    [self.known addIndex:(NSUInteger)es];
    self.place = (HTPlace){[place[0] doubleValue], [place[1] doubleValue], [place[2] doubleValue]};
    self.curveLV = Numbers(c[@"lv"], (NSUInteger)P);
    self.curveRV = Numbers(c[@"rv"], (NSUInteger)P);
}

// The latest earlier study of this patient that was read with the plugin.
- (void)findPrevious
{
    self.report.previous = nil;
    if (![self.study.patientID length] || [self.study.date length] != 8) return;
    NSString *folder = HTSupportFolder(@"Reports"), *own = [[self pathWithExtension:@"json"] lastPathComponent], *latest = @"";
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
        if (![[f pathExtension] isEqualToString:@"json"] || [f isEqualToString:own]) continue;
        NSDictionary *d = ReadJSON([folder stringByAppendingPathComponent:f]);
        NSString *date = d[@"date"];
        // The number and the name: numbers repeat between hospitals.
        if (![d[@"patientID"] isEqual:self.study.patientID] || ![d[@"name"] isEqual:self.study.name ?: @""] || ![date isKindOfClass:[NSString class]] || [date length] != 8) continue;
        if (![d[@"values"] isKindOfClass:[NSDictionary class]] || !d[@"values"][@"0"]) continue;
        if ([date compare:self.study.date] != NSOrderedAscending || [date compare:latest] != NSOrderedDescending) continue;
        latest = date;
        self.report.previous = @{@"date": date, @"values": d[@"values"]};
    }
}

- (void)resetAll:(id)sender
{
    if (!self.study || !self.cine) { [self refuse:@"No cine is open in the plugin."]; return; }
    if (self.busy) { [self refuse:@"Stop the segmentation first."]; return; }
    if (![self confirm:@"Reset everything for this study?" info:@"This removes all contours, the segments you marked and the report text. It cannot be undone. Reports already saved to the study stay." button:@"Reset All"]) return;
    [self stopTool];
    for (NSString *x in @[@"json", @"labels"]) [[NSFileManager defaultManager] removeItemAtPath:[self pathWithExtension:x] error:NULL];
    ViewerController *v = self.cine.viewer;
    self.clean = nil;                                      // so that nothing is saved again by -useViewer:
    HTCine *old = self.cine;
    self.cine = nil;
    if (v) { self.drawing = YES; HTRemoveAll(v); self.drawing = NO; [self useViewer:v]; }
    else self.cine = old;
    [self say:@"Everything was reset."];
}

- (void)appQuits:(NSNotification *)n { [self saveState]; }

#pragma mark - Panel

static NSTextField *Label(NSString *s)
{
    NSTextField *f = [NSTextField wrappingLabelWithString:s];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setPreferredMaxLayoutWidth:kTextWidth];
    return f;
}
static NSTextField *Caption(NSString *s, CGFloat width)
{
    NSTextField *f = [NSTextField labelWithString:s];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setAlignment:NSTextAlignmentRight];
    if (width > 0) [[f.widthAnchor constraintEqualToConstant:width] setActive:YES];
    return f;
}
static NSTextField *Heading(NSString *s)
{
    NSTextField *f = [NSTextField labelWithString:s];
    [f setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize] + 1]];
    return f;
}
static NSButton *Button(NSString *title, id target, SEL action)
{
    NSButton *b = [NSButton buttonWithTitle:title target:target action:action];
    [b setControlSize:NSControlSizeSmall];
    [b setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    return b;
}
static NSButton *Box(NSString *title, id target, SEL action)
{
    NSButton *b = [NSButton checkboxWithTitle:title target:target action:action];
    [b setControlSize:NSControlSizeSmall];
    [b setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    return b;
}
static NSPopUpButton *Popup(NSArray *titles, id target, SEL action)
{
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [p setControlSize:NSControlSizeSmall];
    [p setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [p addItemsWithTitles:titles];
    [p setTarget:target];
    [p setAction:action];
    return p;
}
static NSStackView *Row(NSArray *views)
{
    NSStackView *s = [NSStackView stackViewWithViews:views];
    [s setOrientation:NSUserInterfaceLayoutOrientationHorizontal];
    [s setSpacing:6];
    return s;
}
static NSStackView *Column(NSArray *views)
{
    NSStackView *s = [NSStackView stackViewWithViews:views];
    [s setOrientation:NSUserInterfaceLayoutOrientationVertical];
    [s setAlignment:NSLayoutAttributeLeading];
    [s setSpacing:8];
    [s setEdgeInsets:NSEdgeInsetsMake(10, 14, 10, 14)];
    [s setTranslatesAutoresizingMaskIntoConstraints:NO];
    return s;
}
static NSBox *Line(void)
{
    NSBox *b = [[NSBox alloc] init];
    [b setBoxType:NSBoxSeparator];
    [[b.widthAnchor constraintEqualToConstant:kTextWidth] setActive:YES];
    return b;
}
static void Fill(NSView *host, NSView *v)
{
    [v setTranslatesAutoresizingMaskIntoConstraints:NO];
    [host addSubview:v];
    [NSLayoutConstraint activateConstraints:@[[v.topAnchor constraintEqualToAnchor:host.topAnchor], [v.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
                                              [v.trailingAnchor constraintEqualToAnchor:host.trailingAnchor], [v.bottomAnchor constraintEqualToAnchor:host.bottomAnchor]]];
}
static NSScrollView *Scroll(NSView *document, CGFloat minHeight)
{
    NSScrollView *s = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kTextWidth, minHeight)];
    [s setHasVerticalScroller:YES];
    [s setBorderType:NSBezelBorder];
    [s setDocumentView:document];
    [[s.widthAnchor constraintEqualToConstant:kTextWidth] setActive:YES];
    [[s.heightAnchor constraintGreaterThanOrEqualToConstant:minHeight] setActive:YES];
    [s setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];
    return s;
}

- (NSTextField *)field:(CGFloat)width
{
    NSTextField *f = [NSTextField textFieldWithString:@""];
    [f setControlSize:NSControlSizeSmall];
    [f setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
    [f setDelegate:self];
    [[f.widthAnchor constraintEqualToConstant:width] setActive:YES];
    return f;
}

// Blue while its tool is active. Drawn with a layer: macOS greys a standard button's colour when the
// panel is not the key window, which it rarely is while you paint in the viewer.
- (NSButton *)toolButton:(NSString *)title tool:(NSString *)tool
{
    NSButton *b = Button(title, self, @selector(toolClicked:));
    [b setIdentifier:tool];
    [b setButtonType:NSButtonTypeMomentaryChange];
    [b setBordered:NO];
    [b setWantsLayer:YES];
    b.layer.cornerRadius = 5;
    b.layer.borderWidth = 0.5;
    [[b.widthAnchor constraintEqualToConstant:[b intrinsicContentSize].width + 20] setActive:YES];
    [[b.heightAnchor constraintEqualToConstant:22] setActive:YES];
    [self.toolButtons addObject:b];
    return b;
}

- (void)styleToolButtons
{
    for (NSButton *b in self.toolButtons) {
        BOOL on = [[b identifier] isEqualToString:self.tool ?: @""];
        b.layer.backgroundColor = (on ? [NSColor systemBlueColor] : [NSColor colorWithWhite:0.5 alpha:0.15]).CGColor;
        b.layer.borderColor = (on ? [NSColor systemBlueColor] : [NSColor colorWithWhite:0.5 alpha:0.45]).CGColor;
        NSMutableParagraphStyle *ps = [[NSMutableParagraphStyle alloc] init];
        [ps setAlignment:NSTextAlignmentCenter];
        CGFloat size = [NSFont smallSystemFontSize];
        [b setAttributedTitle:[[NSAttributedString alloc] initWithString:[b title] attributes:@{
            NSForegroundColorAttributeName: on ? [NSColor whiteColor] : [NSColor labelColor],
            NSFontAttributeName: on ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size], NSParagraphStyleAttributeName: ps}]];
    }
}

- (void)radiusChanged:(NSSlider *)sender
{
    if (sender) [[NSUserDefaults standardUserDefaults] setDouble:round([sender doubleValue] * 2) / 2 forKey:kKeyRadius];
    double r = [[NSUserDefaults standardUserDefaults] doubleForKey:kKeyRadius];
    [self.radiusSlider setDoubleValue:r];
    [self.radiusLabel setStringValue:[NSString stringWithFormat:@"%.1f mm", r]];
}

- (NSView *)buildContourStep
{
    self.seriesLabel = Label(@"Short-axis cine: —");
    [self.seriesLabel setFont:[NSFont boldSystemFontOfSize:[NSFont smallSystemFontSize]]];
    self.noteLabel = Label(@"");
    [self.noteLabel setTextColor:[NSColor systemOrangeColor]];
    self.segmentButton = Button(@"Segment Heart", self, @selector(segment:));
    self.progress = [[NSProgressIndicator alloc] init];
    [self.progress setStyle:NSProgressIndicatorStyleBar];
    [self.progress setIndeterminate:NO];
    [self.progress setMaxValue:1];
    [self.progress setHidden:YES];
    [self.progress setControlSize:NSControlSizeSmall];
    [[self.progress.widthAnchor constraintEqualToConstant:180] setActive:YES];
    self.edPopup = Popup(@[], self, @selector(phaseChosen:));
    self.esPopup = Popup(@[], self, @selector(phaseChosen:));
    self.radiusSlider = [NSSlider sliderWithValue:5 minValue:0.5 maxValue:20 target:self action:@selector(radiusChanged:)];
    [self.radiusSlider setControlSize:NSControlSizeSmall];
    [[self.radiusSlider.widthAnchor constraintEqualToConstant:140] setActive:YES];
    self.radiusLabel = [NSTextField labelWithString:@""];
    [self.radiusLabel setFont:[NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] weight:NSFontWeightRegular]];
    self.resultLabel = Label(@"");
    [self.resultLabel setFont:[NSFont monospacedDigitSystemFontOfSize:[NSFont smallSystemFontSize] + 1 weight:NSFontWeightRegular]];
    [self.resultLabel setSelectable:YES];
    self.warningLabel = Label(@"");
    [self.warningLabel setTextColor:[NSColor systemOrangeColor]];
    return Column(@[
        self.seriesLabel, self.noteLabel,
        Row(@[Button(@"Use Front Series", self, @selector(useFrontSeries:)), self.segmentButton, self.progress]),
        Row(@[Caption(@"End diastole", 0), self.edPopup, Caption(@"End systole", 0), self.esPopup]),
        Line(),
        Heading(@"Check and correct"),
        Label(@"Look through “All Slices” first. Click LV or RV on a slice to count it or not, above all at the base. Click a slice to open it in the viewer, then paint: each brush takes the pixels from the other parts. To move the inner edge use LV or Wall, for the outer edge Wall or Eraser. ⌥ erases with any brush."),
        Row(@[[self toolButton:@"LV Cavity" tool:@"1"], [self toolButton:@"Wall" tool:@"2"], [self toolButton:@"RV Cavity" tool:@"3"], [self toolButton:@"Eraser" tool:@"0"], Button(@"Undo", self, @selector(undoLast:))]),
        Row(@[Caption(@"Brush radius", 0), self.radiusSlider, self.radiusLabel]),
        Row(@[Caption(@"This image:", 0), Button(@"Copy Previous Slice", self, @selector(copyBefore:)), Button(@"Copy Next Slice", self, @selector(copyAfter:)), Button(@"Clear", self, @selector(clearImage:))]),
        Line(),
        self.resultLabel,
        self.warningLabel]);
}

- (NSView *)buildResultStep
{
    self.sexPopup = Popup(@[@"—", @"Male", @"Female"], self, @selector(personChanged:));
    self.ageField = [self field:50];
    self.heightField = [self field:50];
    self.weightField = [self field:50];
    self.rateField = [self field:50];
    self.bsaLabel = Caption(@"", 0);
    self.childPopup = Popup(@[@"automatic", @"by height (5th–95th centile)", @"by BSA (± 2 SD)"], self, @selector(personChanged:));
    self.sourceLabel = Label(@"");
    [self.sourceLabel setTextColor:[NSColor secondaryLabelColor]];
    self.table = [[HTTableView alloc] initWithFrame:NSMakeRect(0, 0, kTextWidth - 18, 100)];
    [self.table setAutoresizingMask:NSViewWidthSizable];
    NSStackView *all = Column(@[
        Row(@[Caption(@"Sex", 62), self.sexPopup, Caption(@"Age, years", 0), self.ageField, Caption(@"Heart rate", 0), self.rateField]),
        Row(@[Caption(@"Height, cm", 62), self.heightField, Caption(@"Weight, kg", 0), self.weightField, self.bsaLabel]),
        Row(@[Caption(@"Children", 62), self.childPopup]),
        Scroll(self.table, 300),
        self.sourceLabel]);
    [all setDistribution:NSStackViewDistributionFill];
    return all;
}

- (NSView *)buildReportStep
{
    self.languagePopup = Popup(@[@"Русский", @"English"], self, @selector(languageChanged:));
    [self.languagePopup selectItemAtIndex:[self language]];
    self.commentField = [self field:kTextWidth - 70];
    self.checksLabel = Label(@"");
    [self.checksLabel setTextColor:[NSColor systemOrangeColor]];
    self.motionBox = Box(@"Wall motion assessed", self, @selector(judgedChanged:));
    self.lgeBox = Box(@"Late enhancement assessed", self, @selector(judgedChanged:));
    self.textView = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, kTextWidth, 200)];
    [self.textView setRichText:NO];
    [self.textView setFont:[NSFont systemFontOfSize:12]];
    [self.textView setAutoresizingMask:NSViewWidthSizable];
    [self.textView setVerticallyResizable:YES];
    [[self.textView textContainer] setWidthTracksTextView:YES];
    [self.textView setAllowsUndo:YES];
    [self.textView setDelegate:self];
    NSStackView *all = Column(@[
        Row(@[self.motionBox, self.lgeBox]),
        Label(@"When ticked, the report states what you marked on “17 Segments”, or that nothing was found."),
        Row(@[Caption(@"Comment", 58), self.commentField]),
        Line(),
        self.checksLabel,
        Row(@[Caption(@"Report language", 0), self.languagePopup, Button(@"Regenerate Text", self, @selector(regenerate:))]),
        Scroll(self.textView, 160),
        Row(@[Button(@"Copy Report", self, @selector(copyReport:)), Button(@"Save PDF to Study", self, @selector(savePDF:))])]);
    [all setDistribution:NSStackViewDistributionFill];           // the text takes the height that is left
    return all;
}

- (NSView *)buildBullSide
{
    NSView *v = [[NSView alloc] init];
    self.bullControl = [NSSegmentedControl segmentedControlWithLabels:@[@"Thickness (ED), mm", @"Thickening, %", @"Wall Motion", @"Late Enhancement"]
                                                         trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(bullChosen:)];
    [self.bullControl setSelectedSegment:0];
    [self.bullControl setControlSize:NSControlSizeSmall];
    self.bullHint = Label(@"");
    [self.bullHint setPreferredMaxLayoutWidth:kSideWidth - 40];
    self.bullView = [[HTBullView alloc] initWithFrame:NSZeroRect];
    self.bullView.report = self.report;
    __weak HTController *weakSelf = self;
    self.bullView.onClick = ^(int segment, BOOL back) { [weakSelf segmentClicked:segment back:back]; };
    for (NSView *s in @[self.bullControl, self.bullHint, self.bullView]) { [s setTranslatesAutoresizingMaskIntoConstraints:NO]; [v addSubview:s]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.bullControl.topAnchor constraintEqualToAnchor:v.topAnchor constant:8], [self.bullControl.centerXAnchor constraintEqualToAnchor:v.centerXAnchor],
        [self.bullHint.topAnchor constraintEqualToAnchor:self.bullControl.bottomAnchor constant:8], [self.bullHint.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:16],
        [self.bullHint.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-16],
        [self.bullView.topAnchor constraintEqualToAnchor:self.bullHint.bottomAnchor constant:4], [self.bullView.leadingAnchor constraintEqualToAnchor:v.leadingAnchor],
        [self.bullView.trailingAnchor constraintEqualToAnchor:v.trailingAnchor], [self.bullView.bottomAnchor constraintEqualToAnchor:v.bottomAnchor]]];
    [self bullChosen:nil];
    return v;
}

- (void)buildPanel
{
    self.toolButtons = [NSMutableArray array];
    BOOL wide = [[NSUserDefaults standardUserDefaults] boolForKey:kKeySide];
    self.panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, kLeftWidth + (wide ? kSideWidth : 0), kHeight)
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                              backing:NSBackingStoreBuffered defer:YES];
    [self.panel setTitle:@"MR Heart"];
    [self.panel setReleasedWhenClosed:NO];
    [self.panel setHidesOnDeactivate:NO];
    [self.panel setFloatingPanel:YES];
    [self.panel setBecomesKeyOnlyIfNeeded:YES];
    [self.panel setDelegate:self];

    self.steps = @[[self buildContourStep], [self buildResultStep], [self buildReportStep]];
    self.stepControl = [NSSegmentedControl segmentedControlWithLabels:@[@"1. Contours", @"2. Results", @"3. Report"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(stepChosen:)];
    [self.stepControl setSelectedSegment:0];
    self.sideButton = Button(wide ? @"Hide Side ▸" : @"Show Side ▸", self, @selector(toggleSide:));
    self.stepHost = [[NSView alloc] init];
    self.statusLabel = Label(@"");
    [self.statusLabel setTextColor:[NSColor secondaryLabelColor]];
    [self.statusLabel setPreferredMaxLayoutWidth:kTextWidth - 100];
    [self.statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSButton *reset = Button(@"Reset All…", self, @selector(resetAll:));
    [reset setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    self.left = [[NSView alloc] init];
    for (NSView *v in @[self.stepControl, self.sideButton, self.stepHost, self.statusLabel, reset]) { [v setTranslatesAutoresizingMaskIntoConstraints:NO]; [self.left addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.left.widthAnchor constraintEqualToConstant:kLeftWidth],
        [self.stepControl.topAnchor constraintEqualToAnchor:self.left.topAnchor constant:10], [self.stepControl.leadingAnchor constraintEqualToAnchor:self.left.leadingAnchor constant:14],
        [self.sideButton.centerYAnchor constraintEqualToAnchor:self.stepControl.centerYAnchor], [self.sideButton.trailingAnchor constraintEqualToAnchor:self.left.trailingAnchor constant:-14],
        [self.stepHost.topAnchor constraintEqualToAnchor:self.stepControl.bottomAnchor constant:4], [self.stepHost.leadingAnchor constraintEqualToAnchor:self.left.leadingAnchor],
        [self.stepHost.trailingAnchor constraintEqualToAnchor:self.left.trailingAnchor], [self.stepHost.bottomAnchor constraintEqualToAnchor:self.statusLabel.topAnchor constant:-4],
        [self.statusLabel.leadingAnchor constraintEqualToAnchor:self.left.leadingAnchor constant:14], [self.statusLabel.trailingAnchor constraintLessThanOrEqualToAnchor:reset.leadingAnchor constant:-8],
        [self.statusLabel.bottomAnchor constraintEqualToAnchor:self.left.bottomAnchor constant:-10], [self.statusLabel.heightAnchor constraintGreaterThanOrEqualToConstant:28],
        [reset.trailingAnchor constraintEqualToAnchor:self.left.trailingAnchor constant:-14], [reset.bottomAnchor constraintEqualToAnchor:self.left.bottomAnchor constant:-10]]];

    __weak HTController *weakSelf = self;
    self.overview = [[HTOverview alloc] initWithFrame:NSZeroRect];
    self.overview.onSelect = ^(int role, int slice) { [weakSelf openRole:role slice:slice]; };
    self.overview.onToggle = ^(int role, int slice, int ventricle) { [weakSelf toggleRole:role slice:slice ventricle:ventricle]; };
    self.curveView = [[HTCurveView alloc] initWithFrame:NSZeroRect];
    self.curveView.onSelect = ^(int phase) {
        HTController *s = weakSelf;
        int p = 0, k = s.cine.slices / 2;
        [s.cine currentPhase:&p slice:&k];
        [s.cine showPhase:phase slice:k];
    };
    self.sides = @[self.overview, self.curveView, [self buildBullSide]];
    self.side = [[NSView alloc] init];
    self.sideHost = [[NSView alloc] init];
    self.sideControl = [NSSegmentedControl segmentedControlWithLabels:@[@"All Slices", @"Volume Curve", @"17 Segments"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(sideChosen:)];
    [self.sideControl setSelectedSegment:0];
    for (NSView *v in @[self.sideControl, self.sideHost]) { [v setTranslatesAutoresizingMaskIntoConstraints:NO]; [self.side addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.sideControl.topAnchor constraintEqualToAnchor:self.side.topAnchor constant:10], [self.sideControl.centerXAnchor constraintEqualToAnchor:self.side.centerXAnchor],
        [self.sideHost.topAnchor constraintEqualToAnchor:self.sideControl.bottomAnchor constant:6], [self.sideHost.leadingAnchor constraintEqualToAnchor:self.side.leadingAnchor],
        [self.sideHost.trailingAnchor constraintEqualToAnchor:self.side.trailingAnchor], [self.sideHost.bottomAnchor constraintEqualToAnchor:self.side.bottomAnchor]]];
    NSView *content = [self.panel contentView];
    for (NSView *v in @[self.left, self.side]) { [v setTranslatesAutoresizingMaskIntoConstraints:NO]; [content addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [self.left.topAnchor constraintEqualToAnchor:content.topAnchor], [self.left.bottomAnchor constraintEqualToAnchor:content.bottomAnchor], [self.left.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.side.topAnchor constraintEqualToAnchor:content.topAnchor], [self.side.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [self.side.leadingAnchor constraintEqualToAnchor:self.left.trailingAnchor], [self.side.trailingAnchor constraintEqualToAnchor:content.trailingAnchor]]];
    [self.side setHidden:!wide];
    [self.panel setContentMinSize:NSMakeSize(kLeftWidth, 640)];
    [self radiusChanged:nil];
    [self styleToolButtons];
    [self stepChosen:nil];
    [self sideChosen:nil];
}

static void Swap(NSView *host, NSView *v)
{
    for (NSView *old in [[host subviews] copy]) [old removeFromSuperview];
    Fill(host, v);
}

- (void)stepChosen:(id)sender
{
    NSInteger i = MAX(0, [self.stepControl selectedSegment]);
    NSView *v = self.steps[(NSUInteger)i];
    for (NSView *old in [[self.stepHost subviews] copy]) [old removeFromSuperview];
    [self.stepHost addSubview:v];
    NSMutableArray *c = [@[[v.topAnchor constraintEqualToAnchor:self.stepHost.topAnchor], [v.leadingAnchor constraintEqualToAnchor:self.stepHost.leadingAnchor],
                           [v.trailingAnchor constraintLessThanOrEqualToAnchor:self.stepHost.trailingAnchor]] mutableCopy];
    [c addObject:i ? [v.bottomAnchor constraintEqualToAnchor:self.stepHost.bottomAnchor] : [v.bottomAnchor constraintLessThanOrEqualToAnchor:self.stepHost.bottomAnchor]];
    [NSLayoutConstraint activateConstraints:c];
    [self.stepHost layoutSubtreeIfNeeded];
    if (i == 1) [self.table setRows:self.table.rows];            // its height follows the scroll view's
}

- (void)sideChosen:(id)sender { Swap(self.sideHost, self.sides[(NSUInteger)MAX(0, [self.sideControl selectedSegment])]); }

- (void)toggleSide:(id)sender
{
    BOOL show = [self.side isHidden];
    [[NSUserDefaults standardUserDefaults] setBool:show forKey:kKeySide];
    NSRect f = [self.panel frame];
    CGFloat w = NSWidth(f) - NSWidth([[self.panel contentView] frame]) + kLeftWidth + (show ? kSideWidth : 0);
    f.origin.x += NSWidth(f) - w;
    f.size.width = w;
    [self.side setHidden:!show];
    [self.panel setFrame:f display:YES];
    [self.sideButton setTitle:show ? @"Hide Side ▸" : @"Show Side ▸"];
}

- (void)windowWillClose:(NSNotification *)n { [self stopTool]; [self saveState]; }

#pragma mark - Showing

- (void)fillPhases
{
    for (NSPopUpButton *p in @[self.edPopup, self.esPopup]) {
        [p removeAllItems];
        for (int i = 0; i < self.cine.phases; i++) [p addItemWithTitle:[NSString stringWithFormat:@"phase %d", i + 1]];
        [p setEnabled:[self hasContours]];
    }
    if (![self hasContours]) return;
    [self.edPopup selectItemAtIndex:self.ed];
    [self.esPopup selectItemAtIndex:self.es];
}

static void Put(NSTextField *f, NSString *s) { if (![f currentEditor]) [f setStringValue:s]; }
static NSString *Short(double v) { return v > 0 ? [NSString stringWithFormat:@"%g", round(v * 10) / 10] : @""; }

- (void)showAll
{
    HTReport *r = self.report;
    BOOL open = self.cine && self.cine.viewer;
    [self.seriesLabel setStringValue:open ? [NSString stringWithFormat:@"Short-axis cine: %@ (%d slices, %d phases)", HTSeriesName(self.cine.viewer), self.cine.slices, self.cine.phases]
                                          : self.cine ? @"Short-axis cine: closed. Open it again to change contours." : @"Short-axis cine: not open"];
    [self.seriesLabel setTextColor:open ? [NSColor labelColor] : [NSColor systemOrangeColor]];
    [self.noteLabel setStringValue:self.cine.note ?: @""];
    [self.noteLabel setHidden:![self.cine.note length]];
    if (r.lvedv > 0 || r.rvedv > 0)
        [self.resultLabel setStringValue:[NSString stringWithFormat:@"LV:  EDV %.0f ml,  ESV %.0f ml,  EF %.0f%%,  mass %.0f g\nRV:  EDV %.0f ml,  ESV %.0f ml,  EF %.0f%%",
            r.lvedv, r.lvesv, [r valueOf:HT_LVEF], r.mass, r.rvedv, r.rvesv, [r valueOf:HT_RVEF]]];
    else [self.resultLabel setStringValue:@"No contours yet."];
    NSString *w = [[r warningsIn:HTEnglish] componentsJoinedByString:@"\n"];
    [self.warningLabel setStringValue:w];
    [self.checksLabel setStringValue:w];
    [self.checksLabel setHidden:![w length]];

    [self.sexPopup selectItemAtIndex:r.sex];
    Put(self.ageField, r.age >= 0 ? Short(MAX(r.age, 0.1)) : @"");
    Put(self.heightField, Short(r.height));
    Put(self.weightField, Short(r.weight));
    Put(self.rateField, Short(r.heartRate));
    double bsa = ht_bsa(r.height, r.weight);
    [self.bsaLabel setStringValue:bsa > 0 ? [NSString stringWithFormat:@"BSA %.2f m²", bsa] : @""];
    HTPerson p = [r person];
    [self.childPopup selectItemAtIndex:r.childMethod];
    [self.childPopup setEnabled:ht_is_child(&p) != 0];
    [self.sourceLabel setStringValue:[r sourceIn:HTEnglish]];
    self.table.language = HTEnglish;
    [self.table setRows:[r rowsIn:HTEnglish]];

    [self.motionBox setState:r.motionDone ? NSControlStateValueOn : NSControlStateValueOff];
    [self.lgeBox setState:r.lgeDone ? NSControlStateValueOn : NSControlStateValueOff];
    Put(self.commentField, r.comment ?: @"");
    if (!self.textByUser) [self.textView setString:[r textIn:[self language]]];
    [self.bullView setNeedsDisplay:YES];
}

// After any change the user makes to the report.
- (void)changed
{
    [self showAll];
    [self saveState];
    if (self.textByUser) [self say:@"The report text was edited by hand, so it was not changed. “Regenerate Text” writes it anew."];
}

- (void)personChanged:(id)sender
{
    self.report.sex = (int)[self.sexPopup indexOfSelectedItem];
    self.report.childMethod = (int)[self.childPopup indexOfSelectedItem];
    [self changed];
}

static double Typed(NSTextField *f) { double v = [[[f stringValue] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]; return v > 0 && v < 1000 ? v : 0; }

- (void)controlTextDidEndEditing:(NSNotification *)n
{
    id f = [n object];
    HTReport *r = self.report;
    // Only what was changed: the field shows a rounded value.
    if (f == self.ageField && ![[f stringValue] isEqualToString:r.age >= 0 ? Short(MAX(r.age, 0.1)) : @""]) r.age = [[f stringValue] length] ? Typed(f) : -1;
    if (f == self.heightField && ![[f stringValue] isEqualToString:Short(r.height)]) r.height = Typed(f) < 3 ? Typed(f) * 100 : Typed(f);      // 1.75 means 175 cm
    if (f == self.weightField && ![[f stringValue] isEqualToString:Short(r.weight)]) r.weight = Typed(f);
    if (f == self.rateField && ![[f stringValue] isEqualToString:Short(r.heartRate)]) r.heartRate = Typed(f);
    if (f == self.commentField) r.comment = [f stringValue];
    dispatch_async(dispatch_get_main_queue(), ^{ [self changed]; });      // once the field editor has gone
}

- (void)textDidChange:(NSNotification *)n { if ([n object] == self.textView) self.textByUser = YES; }

- (void)languageChanged:(id)sender
{
    [[NSUserDefaults standardUserDefaults] setInteger:[self.languagePopup indexOfSelectedItem] forKey:kKeyLanguage];
    [self changed];
}

- (void)regenerate:(id)sender { self.textByUser = NO; [self changed]; [self say:@"The report text was written anew."]; }

- (void)judgedChanged:(id)sender
{
    self.report.motionDone = [self.motionBox state] == NSControlStateValueOn;
    self.report.lgeDone = [self.lgeBox state] == NSControlStateValueOn;
    [self changed];
}

- (void)bullChosen:(id)sender
{
    HTBullMode m = (HTBullMode)MAX(0, [self.bullControl selectedSegment]);
    self.bullView.mode = m;
    [self.bullHint setStringValue:@[@"Mean wall thickness of each segment in end diastole. For adults, green is within the normal range of the segment (SCMR 2025), orange above, blue below.",
                                    @"How much the wall of each segment thickens from end diastole to end systole. The slices move through the heart, so the base and apex are less exact.",
                                    @"Click a segment: hypokinesia (yellow), akinesia (orange), dyskinesia (red), not assessed (grey), normal. Right-click goes back.",
                                    @"Click a segment: subendocardial under 50%, subendocardial 50% or more, transmural, mid-wall, subepicardial, none. Right-click goes back."][(NSUInteger)m]];
}

- (void)segmentClicked:(int)s back:(BOOL)back
{
    HTReport *r = self.report;
    int step = back ? -1 : 1;
    if (self.bullView.mode == HTBullMotion) {
        r.motionDone = YES;
        [r setMotion:[r motion:s] + step of:s];
        [self say:[NSString stringWithFormat:@"Segment %d, %@: %@.", s + 1, HTSegmentName(s, HTEnglish), HTMotionName([r motion:s], HTEnglish)]];
    } else if (self.bullView.mode == HTBullLGE) {
        r.lgeDone = YES;
        [r setLGE:[r lge:s] + step of:s];
        [self say:[NSString stringWithFormat:@"Segment %d, %@: late enhancement %@.", s + 1, HTSegmentName(s, HTEnglish), HTLGEName([r lge:s], HTEnglish)]];
    } else return;
    [self showAll];
    [self saveState];
}

- (void)copyReport:(id)sender
{
    [self.panel makeFirstResponder:nil];
    NSPasteboard *p = [NSPasteboard generalPasteboard];
    [p clearContents];
    [p setString:[self.textView string] forType:NSPasteboardTypeString];
    NSUInteger w = [[self.report warningsIn:HTEnglish] count];
    [self say:w ? [NSString stringWithFormat:@"Report copied. %lu note%@ above to check.", (unsigned long)w, w == 1 ? @"" : @"s"] : @"Report copied."];
}

- (void)savePDF:(id)sender
{
    if (!self.study || self.report.lvedv + self.report.rvedv <= 0) { [self refuse:@"There are no results to save yet."]; return; }
    [self.panel makeFirstResponder:nil];
    NSArray *pages = HTReportPages([self.textView string], self.study, self.report, self.curveLV, self.curveRV, self.ed, self.es, self.cells, self.cine.slices, [self language]);
    HTSeries *series = [[HTSeries alloc] initWithStudy:self.study number:9803 title:@"MR Heart report"];
    NSString *problem = [series addPages:pages];
    if (problem) [self refuse:problem];
    else [self say:[NSString stringWithFormat:@"The report (%lu pages) was added to the study as the series “MR Heart report”.", (unsigned long)[pages count]]];
}

#pragma mark - Segmentation

- (void)segment:(id)sender
{
    if (self.busy) { if (_job) atomic_store(&_job->cancelled, 1); [self say:@"Stopping…"]; return; }
    ViewerController *v = self.cine.viewer;
    if (!v) { [self refuse:@"Bring the short-axis cine to the front and click “Use Front Series”."]; return; }
    if (![[HTCine cineOfViewer:v error:NULL] sameAs:self.cine]) { [self refuse:@"That window shows other images now. Click “Use Front Series”."]; return; }
    if ([self hasContours] && ![self confirm:@"Replace the contours?" info:@"The contours of all slices, with any corrections you made, will be replaced." button:@"Replace"]) return;
    HTCine *cine = self.cine;
    int P = cine.phases, S = cine.slices, n = P * S;
    size_t plane = [self plane];
    const float **images = calloc((size_t)n, sizeof *images);
    id held = images ? [cine holdImages:images] : nil;
    NSMutableData *raw = [NSMutableData dataWithLength:plane * (size_t)n], *clean = [NSMutableData dataWithLength:plane * (size_t)n];
    uint8_t *to = [raw mutableBytes], *work = [clean mutableBytes];
    if (!held || !to || !work) { free(images); [self refuse:held ? @"There is not enough memory." : @"The images are not loaded yet, or are in colour. Wait until the series has loaded and try again."]; return; }
    [self stopTool];
    self.undo = nil;
    self.busy = YES;
    [self.segmentButton setTitle:@"Stop"];
    [self.progress setDoubleValue:0];
    [self.progress setHidden:NO];
    [self say:@"Finding the heart…"];
    Job *job = calloc(1, sizeof *job);
    atomic_init(&job->cancelled, 0); atomic_init(&job->done, 0); atomic_init(&job->failed, 0);
    _job = job;
    HTNet *known = _net;
    NSString *model = [[NSBundle bundleForClass:[self class]] pathForResource:@"ventricles" ofType:@"htnet"];
    HTSize size = cine.size;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char err[256] = "the model file is missing from the plugin";
        HTNet *net = known ?: (model ? htnet_load([model fileSystemRepresentation], err, sizeof err) : NULL);
        HTPlace place = {0, 0, 0};
        int found = net ? ht_locate(net, images, S, &size, &place) : -1;
        if (!found) found = ht_locate(net, images + (P / 2) * S, S, &size, &place);
        if (found == 1) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self say:@"Outlining the ventricles on all slices and phases…"]; });
            dispatch_apply((size_t)n, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
                if (atomic_load(&job->cancelled) || atomic_load(&job->failed)) return;
                if (ht_segment(net, images[i], &size, &place, to + i * plane)) atomic_store(&job->failed, 1);
                int done = atomic_fetch_add(&job->done, 1) + 1;
                if (done % 5 == 0) dispatch_async(dispatch_get_main_queue(), ^{ if (self.busy) [self.progress setDoubleValue:(double)done / n]; });
            });
            if (!atomic_load(&job->cancelled) && !atomic_load(&job->failed)) {
                memcpy(work, to, plane * (size_t)n);
                dispatch_apply((size_t)P, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t p) {
                    uint8_t *l = work + p * (size_t)S * plane;
                    if (ht_clean(l, S, &size)) atomic_store(&job->failed, 1);
                    for (int k = 0; k < S; k++) ht_smooth(l + (size_t)k * plane, &size, 0.013 * place.diameter);
                });
            }
        }
        (void)[held count];                      // the pixels were needed until here
        free(images);
        NSString *why = net ? @"there is not enough memory" : @(err);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_net = net;
            self->_job = NULL;
            BOOL stopped = atomic_load(&job->cancelled) != 0, failed = found < 0 || atomic_load(&job->failed);
            free(job);
            self.busy = NO;
            [self.segmentButton setTitle:@"Segment Heart"];
            [self.progress setHidden:YES];
            if (stopped) { [self say:@"Stopped. Nothing was changed."]; return; }
            if (failed) { [self refuse:[NSString stringWithFormat:@"The heart could not be segmented: %@.", why]]; return; }
            if (!found) { [self refuse:@"No left ventricle was found. Is this the short-axis cine?"]; return; }
            if (self.cine != cine || !cine.viewer || ![[HTCine cineOfViewer:cine.viewer error:NULL] sameAs:cine]) { [self say:@"The cine was closed before the segmentation finished."]; return; }
            self.raw = raw;
            self.clean = clean;
            self.place = place;
            [self.known addIndexesInRange:NSMakeRange(0, (NSUInteger)P)];
            [self measureCurve];
            if (![self choosePhases]) { self.clean = self.raw = nil; [self.known removeAllIndexes]; [self refuse:@"No left ventricle was found. Is this the short-axis cine?"]; return; }
            [self switchOnRole:HT_ED];
            [self switchOnRole:HT_ES];
            [self fillPhases];
            [self drawAll];
            [self refresh];
            if ([self.side isHidden]) [self toggleSide:nil];
            [self.sideControl setSelectedSegment:0];
            [self sideChosen:nil];
            [self openRole:HT_ED slice:S / 2];
            [self say:@"Done. Check all slices, above all the base: switch LV or RV off where the slice already shows an atrium or a great vessel."];
        });
    });
}

- (void)measureCurve
{
    NSMutableArray *lv = [NSMutableArray array], *rv = [NSMutableArray array];
    HTSize s = self.cine.size;
    for (int p = 0; p < self.cine.phases; p++) {
        double a = 0, b = 0;
        for (int k = 0; k < self.cine.slices; k++) {
            const uint8_t *l = [self labelsOfPhase:p slice:k];
            double t = [self.cine.thickness[(NSUInteger)k] doubleValue] / 10;       // cm^2 x cm = ml
            a += ht_area(l, &s, HT_LV) * t;
            b += ht_area(l, &s, HT_RV) * t;
        }
        [lv addObject:@(a)];
        [rv addObject:@(b)];
    }
    self.curveLV = lv;
    self.curveRV = rv;
}

// The largest and the smallest LV volume, on the curve averaged over three phases (the cycle is closed).
- (BOOL)choosePhases
{
    int P = self.cine.phases, hi = 0, lo = 0;
    double most = -1, least = INFINITY;
    for (int p = 0; p < P; p++) {
        double v = ([self.curveLV[(NSUInteger)((p + P - 1) % P)] doubleValue] + 2 * [self.curveLV[(NSUInteger)p] doubleValue] + [self.curveLV[(NSUInteger)((p + 1) % P)] doubleValue]) / 4;
        if (v > most) { most = v; hi = p; }
        if (v < least) { least = v; lo = p; }
    }
    self.ed = hi;
    self.es = lo;
    return most > 0;
}

- (void)phaseChosen:(NSPopUpButton *)sender
{
    if (![self hasContours]) return;
    int role = sender == self.edPopup ? HT_ED : HT_ES, p = (int)[sender indexOfSelectedItem];
    if (p == [self phaseOf:role]) return;
    if (p == [self phaseOf:!role]) { [self fillPhases]; [self refuse:@"End diastole and end systole must be different phases."]; return; }
    if (![self.known containsIndex:(NSUInteger)p]) { [self fillPhases]; [self refuse:@"Only the contours of end diastole and end systole were saved. To choose another phase, click “Segment Heart” again."]; return; }
    [self stopTool];
    self.undo = nil;
    if (role == HT_ED) self.ed = p; else self.es = p;
    [self switchOnRole:role];
    [self drawAll];
    [self refresh];
    int now = 0, k = self.cine.slices / 2;
    [self.cine currentPhase:&now slice:&k];
    [self openRole:role slice:k];
}

#pragma mark - Slices

- (void)openRole:(int)role slice:(int)k
{
    if (!self.cine.viewer) { [self refuse:@"The cine is closed. Open it again to see the slice."]; return; }
    [self.cine showPhase:[self phaseOf:role] slice:k];
    [self.overview setCurrentRole:role slice:k];
}

- (void)toggleRole:(int)role slice:(int)k ventricle:(int)v
{
    if (![self hasContours]) return;
    if (self.busy) return;
    [self rememberRole:role slice:k];
    if (!_on[role][k][v] && ![self role:role slice:k has:v]) {
        // Nothing here after the clean-up: what the network itself saw.
        uint8_t *l = [self labelsOfPhase:[self phaseOf:role] slice:k];
        const uint8_t *r = self.raw ? (const uint8_t *)[self.raw bytes] + ((size_t)[self phaseOf:role] * (size_t)self.cine.slices + (size_t)k) * [self plane] : NULL;
        size_t n = [self plane];
        BOOL any = r && (v == HT_RIGHT ? Contains(r, n, HT_RV, HT_RV) : Contains(r, n, HT_LV, HT_LV));
        if (!any) { [self openRole:role slice:k]; [self refuse:[NSString stringWithFormat:@"The network found no %@ on this slice. Paint it with the brush.", v ? @"RV" : @"LV"]]; return; }
        for (size_t i = 0; i < n; i++) if ((v == HT_RIGHT) == (r[i] == HT_RV) && r[i] && !l[i]) l[i] = r[i];
    }
    _on[role][k][v] = !_on[role][k][v];
    [self openRole:role slice:k];
    [self changedRole:role slice:k];
    [self say:[NSString stringWithFormat:@"%@, slice %d: %@ %@.", role == HT_ED ? @"End diastole" : @"End systole", k + 1, v ? @"RV" : @"LV", _on[role][k][v] ? @"counted" : @"not counted"]];
}

// The image in the viewer, when it can be edited. Says why not.
- (BOOL)editableRole:(int *)role slice:(int *)k
{
    int p = 0;
    if (![self hasContours]) { [self refuse:@"Click “Segment Heart” first."]; return NO; }
    if (self.busy) { [self refuse:@"Wait until the segmentation has finished."]; return NO; }
    if (![self.cine currentPhase:&p slice:k]) { [self refuse:@"The cine is not open in its window."]; return NO; }
    *role = [self roleOfPhase:p];
    if (*role < 0) { [self refuse:[NSString stringWithFormat:@"This is phase %d. Contours are edited in end diastole (phase %d) and end systole (phase %d): click a slice under “All Slices”.", p + 1, self.ed + 1, self.es + 1]]; return NO; }
    return YES;
}

- (void)copyFrom:(int)offset
{
    int role, k;
    if (![self editableRole:&role slice:&k]) return;
    int from = k + offset;
    if (from < 0 || from >= self.cine.slices || (!_on[role][from][0] && !_on[role][from][1])) { [self refuse:@"There are no contours on that slice."]; return; }
    uint8_t *c = [self newCountedRole:role slice:from];
    if (!c) return;
    [self rememberRole:role slice:k];
    memcpy([self labelsOfPhase:[self phaseOf:role] slice:k], c, [self plane]);
    free(c);
    for (int v = 0; v < 2; v++) _on[role][k][v] = [self role:role slice:k has:v];
    [self changedRole:role slice:k];
    [self say:[NSString stringWithFormat:@"The contours of slice %d were copied here. Fit them with the brushes.", from + 1]];
}

- (void)copyBefore:(id)sender { [self copyFrom:-1]; }
- (void)copyAfter:(id)sender { [self copyFrom:1]; }

- (void)clearImage:(id)sender
{
    int role, k;
    if (![self editableRole:&role slice:&k]) return;
    [self rememberRole:role slice:k];
    memset([self labelsOfPhase:[self phaseOf:role] slice:k], 0, [self plane]);
    _on[role][k][0] = _on[role][k][1] = NO;
    [self changedRole:role slice:k];
    [self say:@"The contours of this image were removed. “Undo” brings them back."];
}

- (void)undoLast:(id)sender
{
    NSDictionary *u = self.undo;
    int role = [u[@"role"] intValue], k = [u[@"slice"] intValue];
    if (!u || self.stroking || ![self hasContours] || [u[@"phase"] intValue] != [self phaseOf:role] || [u[@"labels"] length] != [self plane]) { [self refuse:@"There is nothing to undo."]; return; }
    memcpy([self labelsOfPhase:[self phaseOf:role] slice:k], [u[@"labels"] bytes], [self plane]);
    _on[role][k][HT_LEFT] = [u[@"left"] boolValue];
    _on[role][k][HT_RIGHT] = [u[@"right"] boolValue];
    self.undo = nil;
    [self openRole:role slice:k];
    [self changedRole:role slice:k];
    [self say:@"The last change was undone."];
}

#pragma mark - Brush

- (void)toolClicked:(NSButton *)b
{
    NSString *tool = [b identifier];
    if ([tool isEqualToString:self.tool ?: @""]) { [self stopTool]; return; }
    if (![self hasContours] || !self.cine.viewer) { [self styleToolButtons]; [self refuse:self.cine.viewer ? @"Click “Segment Heart” first." : @"Open the short-axis cine first."]; return; }
    self.tool = tool;
    if (!self.mouseMonitor) {
        __weak HTController *weakSelf = self;
        self.mouseMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp
                                                                  handler:^NSEvent *(NSEvent *e) { HTController *s = weakSelf; return s ? [s mouse:e] : e; }];
    }
    [self.cine.viewer setROIToolTag:tWL];                  // no ROI tool of the viewer under the brush
    [self styleToolButtons];
    [self say:@"Drag on the image in end diastole or end systole. Click the button again to stop."];
}

- (void)stopTool
{
    if (self.stroking) [self endStroke];
    if (self.mouseMonitor) [NSEvent removeMonitor:self.mouseMonitor];
    self.mouseMonitor = nil;
    self.tool = nil;
    [self styleToolButtons];
}

- (NSEvent *)mouse:(NSEvent *)e
{
    ViewerController *v = self.cine.viewer;
    DCMView *view = [v imageView];
    if ([e type] == NSEventTypeLeftMouseDown) {
        if (self.stroking) [self endStroke];
        if (!view || [e window] != [view window] || !NSPointInRect([view convertPoint:[e locationInWindow] fromView:nil], [view visibleRect])) return e;
        [self beginStroke:e in:view];
        return nil;
    }
    if (!self.stroking) return e;
    if (!v) { self.stroking = NO; return e; }
    NSPoint p = [self imagePoint:e in:view];
    [self paintFrom:self.lastPoint to:p];
    self.lastPoint = p;
    if ([e type] == NSEventTypeLeftMouseUp) [self endStroke];
    else if (CFAbsoluteTimeGetCurrent() - self.lastDraw > 0.04) [self drawStroke];
    return nil;                                            // the viewer does not see the brush's events
}

- (NSPoint)imagePoint:(NSEvent *)e in:(DCMView *)view { return [view ConvertFromNSView2GL:[view convertPoint:[e locationInWindow] fromView:nil]]; }

- (void)beginStroke:(NSEvent *)e in:(DCMView *)view
{
    int role, k;
    if (![self editableRole:&role slice:&k]) return;
    int label = [e modifierFlags] & NSEventModifierFlagOption ? HT_NONE : [self.tool intValue];
    [self rememberRole:role slice:k];
    uint8_t *l = [self labelsOfPhase:[self phaseOf:role] slice:k];
    // Contours that are switched off do not come back by painting: they go first.
    for (int v = 0; v < 2; v++) {
        if (_on[role][k][v]) continue;
        for (size_t i = 0; i < [self plane]; i++) if (l[i] && (l[i] == HT_RV) == (v == HT_RIGHT)) l[i] = HT_NONE;
        if (label && (label == HT_RV) == (v == HT_RIGHT)) _on[role][k][v] = YES;
    }
    self.strokeLabel = label;
    self.strokeRole = role;
    self.strokeSlice = k;
    self.stroking = YES;
    if (label) { self.drawing = YES; [self.cine beginStroke:l phase:[self phaseOf:role] slice:k painting:label]; self.drawing = NO; }
    self.lastPoint = [self imagePoint:e in:view];
    [self paintFrom:self.lastPoint to:self.lastPoint];
    [self drawStroke];
}

- (void)paintFrom:(NSPoint)a to:(NSPoint)b
{
    uint8_t *l = [self labelsOfPhase:[self phaseOf:self.strokeRole] slice:self.strokeSlice];
    if (!l) return;
    HTSize s = self.cine.size;
    double r = MAX([[NSUserDefaults standardUserDefaults] doubleForKey:kKeyRadius], 0.51 * hypot(s.sx, s.sy));       // at least the pixel under the pointer
    int steps = MAX(1, (int)ceil(hypot((b.x - a.x) * s.sx, (b.y - a.y) * s.sy) / (0.3 * r)));
    long rx = (long)ceil(r / s.sx) + 1, ry = (long)ceil(r / s.sy) + 1;
    for (int i = 0; i <= steps; i++) {
        double t = (double)i / steps, cx = a.x + (b.x - a.x) * t, cy = a.y + (b.y - a.y) * t;
        for (long y = MAX(0, (long)floor(cy) - ry); y <= MIN(s.h - 1, (long)floor(cy) + ry); y++)
            for (long x = MAX(0, (long)floor(cx) - rx); x <= MIN(s.w - 1, (long)floor(cx) + rx); x++)
                if (hypot((x + 0.5 - cx) * s.sx, (y + 0.5 - cy) * s.sy) <= r) l[(size_t)y * (size_t)s.w + (size_t)x] = (uint8_t)self.strokeLabel;
    }
}

- (void)drawStroke
{
    [self drawRole:self.strokeRole slice:self.strokeSlice];
    [self.cine.viewer needsDisplayUpdate];
    self.lastDraw = CFAbsoluteTimeGetCurrent();
}

- (void)endStroke
{
    self.stroking = NO;
    for (int v = 0; v < 2; v++) if (_on[self.strokeRole][self.strokeSlice][v]) _on[self.strokeRole][self.strokeSlice][v] = [self role:self.strokeRole slice:self.strokeSlice has:v];
    [self drawStroke];
    [self scheduleRefresh];
}

#pragma mark - Measuring

// The user changed or deleted one of the plugin's ROIs with the viewer's own tools.
- (void)roiChanged:(NSNotification *)n
{
    if (self.drawing || self.stroking || ![self hasContours]) return;
    id roi = [n object];
    if ([roi isKindOfClass:[ROI class]] && ![[roi name] hasPrefix:HTNamePrefix]) return;
    self.readBack = YES;
    [self scheduleRefresh];
}

- (void)readBackImage
{
    self.readBack = NO;
    int p = 0, k = 0;
    if (![self hasContours] || self.busy || ![self.cine currentPhase:&p slice:&k]) return;
    int role = [self roleOfPhase:p];
    if (role < 0) return;
    size_t n = [self plane];
    uint8_t *now = malloc(n), *was = [self newCountedRole:role slice:k];
    if (now && was) {
        if ([self.cine readLabels:now phase:p slice:k] && memcmp(now, was, n)) {
            [self rememberRole:role slice:k];
            memcpy([self labelsOfPhase:p slice:k], now, n);
            for (int v = 0; v < 2; v++) _on[role][k][v] = [self role:role slice:k has:v];
        }
    }
    free(now); free(was);
}

- (void)imageShown:(NSNotification *)n
{
    if (!self.cine.viewer || ![self.panel isVisible] || [n object] != [self.cine.viewer imageView]) return;
    int p = 0, k = 0;
    BOOL ok = [self.cine currentPhase:&p slice:&k] && [self roleOfPhase:p] >= 0;
    [self.overview setCurrentRole:ok ? [self roleOfPhase:p] : -1 slice:ok ? k : -1];
}

- (void)viewerLoaded:(NSNotification *)n
{
    if (!self.panel || !self.study) return;
    // Once the viewer has put its saved ROIs on the images.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.busy || ![self.panel isVisible]) return;
        if (self.cine.viewer && [[HTCine cineOfViewer:self.cine.viewer error:NULL] sameAs:self.cine]) return;
        for (ViewerController *v in [ViewerController getDisplayed2DViewers])
            if ([self.seriesUID length] && [HTSeriesUID(v) isEqualToString:self.seriesUID] && [HTStudyUID(v) isEqualToString:self.study.uid]) { [self useViewer:v]; return; }
    });
}

- (void)viewerClosed:(NSNotification *)n
{
    id v = [n object];
    if (![v isKindOfClass:[ViewerController class]]) return;
    HTForgetViewer(v);
    if (v != self.cine.viewer) return;
    if (_job) atomic_store(&_job->cancelled, 1);
    self.stroking = NO;
    [self stopTool];
    self.readBack = NO;
    [self saveState];                            // what was measured stays in the window; the contours come back with the series
    [self.cine detach];
    dispatch_async(dispatch_get_main_queue(), ^{ if (self.panel) [self showAll]; });
}

- (void)scheduleRefresh
{
    if (self.refreshPending || !self.panel) return;
    self.refreshPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.refreshPending = NO;
        if (self.stroking) return;               // the end of the stroke schedules another
        [self refresh];
    });
}

// Measures the contours that count, and shows everything.
- (void)refresh
{
    if (!self.study || !self.cine) return;
    if (self.readBack) [self readBackImage];
    HTReport *r = self.report;
    if ([self hasContours]) {
        int S = self.cine.slices;
        HTSize s = self.cine.size;
        size_t plane = [self plane];
        HTAxes axes = self.cine.axes;
        double volume[2][HT_LABELS] = {{0}};
        HTWall wall[2];
        NSMutableArray<HTCell *> *cells = [NSMutableArray array];
        NSMutableData *all = [NSMutableData dataWithLength:plane * (size_t)S];
        BOOL pictures = self.cine.viewer != nil;
        for (int role = 0; role < 2; role++) {
            uint8_t *to = [all mutableBytes];
            for (int k = 0; k < S; k++) {
                uint8_t *c = [self newCountedRole:role slice:k];
                if (!c) return;
                memcpy(to + (size_t)k * plane, c, plane);
                free(c);
                for (int l = 1; l < HT_LABELS; l++) volume[role][l] += ht_area(to + (size_t)k * plane, &s, l) * [self.cine.thickness[(NSUInteger)k] doubleValue] / 10;
                if (!pictures) continue;
                HTCell *x = [[HTCell alloc] init];
                x.role = role; x.slice = k;
                x.leftOn = _on[role][k][HT_LEFT]; x.rightOn = _on[role][k][HT_RIGHT];
                x.leftThere = [self role:role slice:k has:HT_LEFT]; x.rightThere = [self role:role slice:k has:HT_RIGHT];
                x.image = HTThumbnail([self.cine imageOfPhase:[self phaseOf:role] slice:k], to + (size_t)k * plane, &s, &_place, MAX(60, self.place.diameter * 1.9), 220);
                [cells addObject:x];
            }
            ht_wall(to, S, &s, &axes, ht_base_first(to, S, &s), NULL, &wall[role]);
        }
        r.lvedv = volume[HT_ED][HT_LV]; r.lvesv = volume[HT_ES][HT_LV];
        r.rvedv = volume[HT_ED][HT_RV]; r.rvesv = volume[HT_ES][HT_RV];
        r.mass = volume[HT_ED][HT_MYO] * 1.05; r.massES = volume[HT_ES][HT_MYO] * 1.05;      // 1.05 g/ml
        r.wallED = wall[HT_ED]; r.wallES = wall[HT_ES];
        if (pictures) self.cells = cells;
        // The curve follows the corrections at its two ends.
        if ([self.curveLV count] == (NSUInteger)self.cine.phases && [self.curveRV count] == (NSUInteger)self.cine.phases) {
            NSMutableArray *a = [self.curveLV mutableCopy], *b = [self.curveRV mutableCopy];
            for (int role = 0; role < 2; role++) { a[(NSUInteger)[self phaseOf:role]] = @(volume[role][HT_LV]); b[(NSUInteger)[self phaseOf:role]] = @(volume[role][HT_RV]); }
            self.curveLV = a; self.curveRV = b;
        }
    } else {
        HTWall none = {{0}, {0}, 0, -1, -1, {0}, 0};
        r.lvedv = r.lvesv = r.rvedv = r.rvesv = r.mass = r.massES = 0;
        r.wallED = none; r.wallES = none;
        self.cells = nil;
    }
    self.overview.slices = self.cine.slices;
    [self.overview setCells:self.cells];
    [self.curveView setLV:self.curveLV RV:self.curveRV ed:self.ed es:self.es frameTime:r.frameTime];
    [self showAll];
    [self saveState];
}

@end
