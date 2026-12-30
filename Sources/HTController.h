//
//  HTController.h — MR Heart for IsiX DICOM Viewer and Horos: the plugin's window.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
@class ViewerController;

@interface HTController : NSObject <NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate>
+ (HTController *)sharedController;
- (void)showForViewer:(ViewerController *)viewer;
@end
