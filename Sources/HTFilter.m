//
//  HTFilter.m — MR Heart for IsiX DICOM Viewer and Horos
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import "HTFilter.h"
#import "HTController.h"

@implementation HTFilter

- (void) initPlugin
{
    [HTController sharedController];
}

- (long) filterImage:(NSString*) menuName
{
    [[HTController sharedController] showForViewer:viewerController];
    return 0;
}

@end
