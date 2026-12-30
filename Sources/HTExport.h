//
//  HTExport.h — MR Heart: files pictures and report pages as a new series of the study.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Cocoa/Cocoa.h>
@class ViewerController;

@interface HTStudy : NSObject           // what a new series needs to land in the same study
@property (copy) NSString *uid, *name, *patientID, *birthDate, *sex, *date, *time, *studyID, *accession, *referring;
+ (HTStudy *)studyOfViewer:(ViewerController *)viewer;      // nil if there is no Study Instance UID
@end

@interface HTSeries : NSObject          // pictures saved one after another land in the same series
- (instancetype)initWithStudy:(HTStudy *)study number:(int)number title:(NSString *)title;
// pages: @{@"rgb": NSData (w*h*3), @"width":, @"height":}. nil, or why they could not be saved.
- (NSString *)addPages:(NSArray<NSDictionary *> *)pages;
@end

NSDictionary *HTPageFromImage(CGImageRef image);
NSString *HTSupportFolder(NSString *sub);   // ~/Library/Application Support/MR Heart/<sub>, created
