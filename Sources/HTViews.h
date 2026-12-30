//
//  HTViews.h — MR Heart: the pictures of the plugin's window and of the PDF: all slices, the volume curve, the 17
//  segments and the table of results. The drawing functions expect a context that is not flipped.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import "HTReport.h"

enum { HT_ED = 0, HT_ES = 1 };
enum { HT_LEFT = 0, HT_RIGHT = 1 };                      // the ventricles

@interface HTCell : NSObject                             // one image in the overview
@property (assign) int role, slice;                      // HT_ED or HT_ES
@property (strong) id image;                             // CGImage
@property (assign) BOOL leftOn, rightOn, leftThere, rightThere;     // counted; there is a contour, also if not counted
@end

typedef enum { HTBullThickness = 0, HTBullThickening, HTBullMotion, HTBullLGE } HTBullMode;

// The image around the heart with its contours. side: pixels; mm: width of the part shown.
id HTThumbnail(const float *image, const uint8_t *labels, const HTSize *s, const HTPlace *place, double mm, int side);

void HTDrawOverview(NSRect r, NSArray<HTCell *> *cells, int slices, BOOL chips, int currentRole, int currentSlice, HTLanguage l, NSColor *ink);
void HTDrawCurve(NSRect r, NSArray<NSNumber *> *lv, NSArray<NSNumber *> *rv, int ed, int es, double frameTime, HTLanguage l, NSColor *ink);
void HTDrawBull(NSRect r, HTReport *report, HTBullMode mode, HTLanguage l, NSColor *ink);
CGFloat HTDrawTable(CGFloat x, CGFloat top, CGFloat width, CGFloat rowHeight, NSArray<HTRow *> *rows, HTLanguage l, NSColor *ink);   // returns the bottom

@interface HTOverview : NSView
@property (strong, nonatomic) NSArray<HTCell *> *cells;
@property (assign) int slices;
@property (copy) void (^onSelect)(int role, int slice);
@property (copy) void (^onToggle)(int role, int slice, int ventricle);
- (void)setCurrentRole:(int)role slice:(int)slice;       // -1: none
@end

@interface HTCurveView : NSView
- (void)setLV:(NSArray *)lv RV:(NSArray *)rv ed:(int)ed es:(int)es frameTime:(double)ms;
@property (copy) void (^onSelect)(int phase);
@end

@interface HTBullView : NSView
@property (strong) HTReport *report;
@property (assign, nonatomic) HTBullMode mode;
@property (copy) void (^onClick)(int segment, BOOL back);
@end

@interface HTTableView : NSView                          // for a scroll view; sets its own height
@property (strong, nonatomic) NSArray<HTRow *> *rows;
@property (assign) HTLanguage language;
@end
