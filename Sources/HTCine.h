//
//  HTCine.h — MR Heart: the short-axis cine of a viewer as phases x slices, however the viewer holds it
//  (one flat list, or a 4D series), and the plugin's brush ROIs on its images.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
#import "HTCore.h"

@class ViewerController, DCMPix;

extern NSString *const HTNamePrefix;             // every ROI of the plugin starts with it
NSString *HTNameOfLabel(int label);              // HT_LV, HT_MYO, HT_RV
uint32_t HTColourOfLabel(int label);             // 0xRRGGBB
id HTValue(id object, NSString *key);            // valueForKey:, nil instead of an exception
NSString *HTStudyUID(ViewerController *v);
NSString *HTSeriesUID(ViewerController *v);
NSString *HTSeriesName(ViewerController *v);

@interface HTCine : NSObject
@property (weak, readonly) ViewerController *viewer;
@property (readonly) int phases, slices;
@property (readonly) HTSize size;
@property (readonly) HTAxes axes;
@property (readonly) NSArray<NSNumber *> *thickness;      // mm of heart each slice stands for: slice thickness and gap
@property (readonly) NSString *note;                      // about uneven phases or gaps, for the user; nil if none
+ (HTCine *)cineOfViewer:(ViewerController *)viewer error:(NSString **)error;
- (BOOL)sameAs:(HTCine *)other;                           // the same images in the same viewer
- (const float *)imageOfPhase:(int)phase slice:(int)slice;      // w*h; NULL if not loaded
// The addresses of all images (phases x slices), for work in the background. The pixels stay in memory as long as the
// returned object does, also when the viewer is closed. nil if the images are not loaded, or are in colour.
- (id)holdImages:(const float **)images;
- (NSString *)fileOfPhase:(int)phase slice:(int)slice;
- (void)showPhase:(int)phase slice:(int)slice;            // in the viewer
- (BOOL)currentPhase:(int *)phase slice:(int *)slice;     // of the image in the viewer
- (long)imageNumberOfPhase:(int)phase slice:(int)slice;   // as the viewer counts
// labels: w*h, one byte per pixel; NULL removes the plugin's ROIs from the image.
- (void)drawLabels:(const uint8_t *)labels phase:(int)phase slice:(int)slice;
- (void)beginStroke:(const uint8_t *)labels phase:(int)phase slice:(int)slice painting:(int)label;
// From the ROIs. NO if the image is not in the viewer any more; without ROIs all labels are 0.
- (BOOL)readLabels:(uint8_t *)labels phase:(int)phase slice:(int)slice;
- (void)detach;                                          // the viewer closes: its images must not be read any more
@end

void HTRemoveAll(ViewerController *v);           // every ROI of the plugin
void HTForgetViewer(ViewerController *v);        // call when a viewer closes
