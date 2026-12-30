//
//  HTExport.m — see HTExport.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "HTExport.h"
#import "HTCine.h"
#import "VBLPdfDicom.h"
#import "ViewerController.h"
#import "DCMPix.h"

// The database API is declared here instead of importing DicomDatabase.h, whose dependencies differ
// between IsiX and Horos. Every call is checked with -respondsToSelector: first.
@interface NSObject (HTDicomDatabase)
+ (id)activeLocalDatabase;
- (NSArray *)addFilesAtPaths:(NSArray *)paths postNotifications:(BOOL)postNotifications dicomOnly:(BOOL)dicomOnly
         rereadExistingItems:(BOOL)rereadExistingItems generatedByOsiriX:(BOOL)generatedByOsiriX;
- (NSArray *)addFilesAtPaths:(NSArray *)paths;
- (NSString *)incomingDirPath;
- (const char *)incomingDirPathC;
- (NSInteger)importFilesFromIncomingDir;
+ (id)objectWithContentsOfFile:(NSString *)file decodingPixelData:(BOOL)decodePixelData;
- (id)attributeValueWithName:(NSString *)name;
@end

NSString *HTSupportFolder(NSString *sub)
{
    NSString *base = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [[base stringByAppendingPathComponent:@"MR Heart"] stringByAppendingPathComponent:sub ?: @""];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

static NSString *Text(id v)
{
    if ([v isKindOfClass:[NSString class]]) return v;
    if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
    return @"";
}

static NSString *Stamp(id date, NSString *format)
{
    if (![date isKindOfClass:[NSDate class]]) return @"";
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = format;
    return [f stringFromDate:date];
}

static NSString *NewUID(void)
{
    uuid_t bytes;
    [[NSUUID UUID] getUUIDBytes:bytes];
    char uid[64];
    vbl_uid_from_uuid_bytes(bytes, uid);
    return @(uid);
}

@implementation HTStudy
+ (HTStudy *)studyOfViewer:(ViewerController *)viewer
{
    NSArray *files = [viewer fileList:[viewer curMovieIndex]];
    id study = [files count] ? HTValue(HTValue(files[0], @"series"), @"study") : nil;
    HTStudy *s = [[HTStudy alloc] init];
    s.uid = Text(HTValue(study, @"studyInstanceUID"));
    if (![s.uid length]) return nil;
    // The patient's name exactly as in the file: the database shows it with spaces instead of ^.
    NSString *path = Text(HTValue([[viewer pixList:[viewer curMovieIndex]] firstObject], @"srcFile"));
    Class dcm = NSClassFromString(@"DCMObject");
    if ([path length] && [dcm respondsToSelector:@selector(objectWithContentsOfFile:decodingPixelData:)]) {
        @try {
            id object = [dcm objectWithContentsOfFile:path decodingPixelData:NO];
            if ([object respondsToSelector:@selector(attributeValueWithName:)]) s.name = Text([object attributeValueWithName:@"PatientsName"]);
        } @catch (NSException *e) {}
    }
    if (![s.name length]) s.name = [Text(HTValue(study, @"name")) stringByReplacingOccurrencesOfString:@" " withString:@"^"];
    s.patientID = Text(HTValue(study, @"patientID"));
    s.birthDate = Stamp(HTValue(study, @"dateOfBirth"), @"yyyyMMdd");
    NSString *sex = [Text(HTValue(study, @"patientSex")) uppercaseString];
    s.sex = [sex length] > 1 ? [sex substringToIndex:1] : sex;
    s.date = Stamp(HTValue(study, @"date"), @"yyyyMMdd");
    s.time = Stamp(HTValue(study, @"date"), @"HHmmss");
    s.studyID = Text(HTValue(study, @"id"));
    s.accession = Text(HTValue(study, @"accessionNumber"));
    s.referring = Text(HTValue(study, @"referringPhysician"));
    return s;
}
@end

@interface HTSeries ()
@property (strong) HTStudy *study;
@property (copy) NSString *uid, *title;
@property (assign) int number, count;
@end

@implementation HTSeries

- (instancetype)initWithStudy:(HTStudy *)study number:(int)number title:(NSString *)title
{
    if ((self = [super init])) { self.study = study; self.number = number; self.title = title; self.uid = NewUID(); }
    return self;
}

- (NSString *)addPages:(NSArray<NSDictionary *> *)pages
{
    if (![pages count]) return @"There is nothing to save.";
    Class databaseClass = NSClassFromString(@"DicomDatabase");
    id database = [databaseClass respondsToSelector:@selector(activeLocalDatabase)] ? [databaseClass activeLocalDatabase] : nil;
    if (!database) return @"The viewer's database is not available.";
    NSDate *now = [NSDate date];
    NSString *date = Stamp(now, @"yyyyMMdd"), *time = Stamp(now, @"HHmmss"), *folder = HTSupportFolder(@"Export");
    HTStudy *s = self.study;
    NSMutableArray<NSString *> *files = [NSMutableArray array];
    for (NSDictionary *page in pages) {
        NSString *sop = NewUID();
        VBLPdfDicomInfo info = {
            .patientName = [s.name UTF8String], .patientID = [s.patientID UTF8String], .patientBirthDate = [s.birthDate UTF8String],
            .patientSex = [s.sex UTF8String], .studyInstanceUID = [s.uid UTF8String], .studyDate = [s.date UTF8String],
            .studyTime = [s.time UTF8String], .studyID = [s.studyID UTF8String], .accessionNumber = [s.accession UTF8String],
            .referringPhysician = [s.referring UTF8String], .seriesInstanceUID = [self.uid UTF8String], .sopInstanceUID = [sop UTF8String],
            .seriesNumber = self.number, .seriesDescription = [self.title UTF8String], .documentTitle = [self.title UTF8String],
            .contentDate = [date UTF8String], .contentTime = [time UTF8String],
        };
        self.count++;
        NSString *path = [folder stringByAppendingPathComponent:[NSString stringWithFormat:@"mrheart_%@.dcm", [[NSUUID UUID] UUIDString]]];
        char err[256] = "";
        if (vbl_write_sc_dicom([path fileSystemRepresentation], [page[@"rgb"] bytes], [page[@"width"] intValue], [page[@"height"] intValue],
                               self.count, &info, err, sizeof err) != 0) return @(err);
        [files addObject:path];
    }
    // Into the database's INCOMING folder when the viewer exposes it, else added in place.
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *incoming = nil;
    if ([database respondsToSelector:@selector(incomingDirPath)]) incoming = [database incomingDirPath];
    else if ([database respondsToSelector:@selector(incomingDirPathC)]) { const char *c = [database incomingDirPathC]; if (c && *c) incoming = @(c); }
    if ([incoming length] && [fm fileExistsAtPath:incoming]) {
        BOOL moved = YES;
        for (NSString *path in files) {                // under a hidden name first: never picked up half-written
            NSString *name = [path lastPathComponent], *tmp = [incoming stringByAppendingPathComponent:[@"." stringByAppendingString:name]];
            if (![fm copyItemAtPath:path toPath:tmp error:NULL] || ![fm moveItemAtPath:tmp toPath:[incoming stringByAppendingPathComponent:name] error:NULL]) moved = NO;
        }
        if (moved) {
            for (NSString *path in files) [fm removeItemAtPath:path error:NULL];
            if ([database respondsToSelector:@selector(importFilesFromIncomingDir)]) (void)[database importFilesFromIncomingDir];
            return nil;
        }
    }
    if ([database respondsToSelector:@selector(addFilesAtPaths:postNotifications:dicomOnly:rereadExistingItems:generatedByOsiriX:)])
        (void)[database addFilesAtPaths:files postNotifications:YES dicomOnly:YES rereadExistingItems:YES generatedByOsiriX:YES];
    else if ([database respondsToSelector:@selector(addFilesAtPaths:)]) (void)[database addFilesAtPaths:files];
    else return @"This viewer version offers no way to add files to its database.";
    return nil;
}

@end

NSDictionary *HTPageFromImage(CGImageRef image)
{
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (!w || !h) return nil;
    NSMutableData *rgbx = [NSMutableData dataWithLength:w * h * 4], *rgb = [NSMutableData dataWithLength:w * h * 3];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef c = CGBitmapContextCreate([rgbx mutableBytes], w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!c) return nil;
    CGContextSetRGBFillColor(c, 1, 1, 1, 1);
    CGContextFillRect(c, CGRectMake(0, 0, w, h));
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), image);
    CGContextRelease(c);
    const uint8_t *s = [rgbx bytes];
    uint8_t *d = [rgb mutableBytes];
    for (size_t p = 0; p < w * h; p++) { d[3 * p] = s[4 * p]; d[3 * p + 1] = s[4 * p + 1]; d[3 * p + 2] = s[4 * p + 2]; }
    return @{@"rgb": rgb, @"width": @(w), @"height": @(h)};
}
