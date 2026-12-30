//
//  HTReportPDF.m — see HTReportPDF.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//  Compiled with ARC.
//
#import "HTReportPDF.h"
#import "VBLPDFRaster.h"
#import <CoreText/CoreText.h>

static const CGFloat W = 595, H = 842, M = 48;

static NSString *Date(NSString *d) { return [d length] == 8 ? [NSString stringWithFormat:@"%@.%@.%@", [d substringFromIndex:6], [d substringWithRange:NSMakeRange(4, 2)], [d substringToIndex:4]] : @"—"; }

static NSDictionary *TextStyle(CGFloat size, BOOL bold, CGFloat grey)
{
    NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
    [p setLineSpacing:2];
    [p setParagraphSpacing:2];
    return @{NSFontAttributeName: bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
             NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:grey green:grey blue:grey alpha:1], NSParagraphStyleAttributeName: p};
}

static void Header(HTStudy *s, HTLanguage l, int page)
{
    BOOL ru = l == HTRussian;
    NSString *name = [s.name stringByReplacingOccurrencesOfString:@"^" withString:@" "];
    NSString *t = [NSString stringWithFormat:ru ? @"%@   ID %@   д.р. %@   исследование %@" : @"%@   ID %@   born %@   study %@", name, s.patientID, Date(s.birthDate), Date(s.date)];
    [t drawInRect:NSMakeRect(M, H - 40, W - 2 * M, 14) withAttributes:TextStyle(9, NO, 0.3)];
    [[NSString stringWithFormat:@"%d", page] drawAtPoint:NSMakePoint(W - M, 24) withAttributes:TextStyle(8, NO, 0.5)];
    [(ru ? @"MR Heart: контуры и результаты должен проверить врач. Не сертифицированное медицинское изделие." : @"MR Heart: contours and results to be verified by the radiologist. Not a certified medical device.")
        drawInRect:NSMakeRect(M, 20, W - 2 * M - 20, 14) withAttributes:TextStyle(7.5, NO, 0.5)];
}

NSArray<NSDictionary *> *HTReportPages(NSString *text, HTStudy *study, HTReport *report, NSArray *lv, NSArray *rv, int ed, int es,
                                       NSArray<HTCell *> *cells, int slices, HTLanguage l)
{
    BOOL ru = l == HTRussian;
    NSMutableData *pdf = [NSMutableData data];
    CGDataConsumerRef consumer = CGDataConsumerCreateWithCFData((__bridge CFMutableDataRef)pdf);
    CGRect media = CGRectMake(0, 0, W, H);
    CGContextRef c = CGPDFContextCreate(consumer, &media, NULL);
    CGDataConsumerRelease(consumer);
    if (!c) return nil;
    [NSGraphicsContext saveGraphicsState];
    [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithCGContext:c flipped:NO]];
    NSColor *ink = [NSColor colorWithSRGBRed:0 green:0 blue:0 alpha:1];
    int page = 0;

    // Results
    CGPDFContextBeginPage(c, NULL);
    Header(study, l, ++page);
    [(ru ? @"МРТ сердца: результаты" : @"Cardiac MRI: results") drawAtPoint:NSMakePoint(M, H - 76) withAttributes:TextStyle(15, YES, 0)];
    CGFloat y = HTDrawTable(M, H - 80, W - 2 * M, 19, [report rowsIn:l], l, ink);
    [[report sourceIn:l] drawInRect:NSMakeRect(M, y - 34, W - 2 * M, 28) withAttributes:TextStyle(8, NO, 0.35)];
    y -= 44;
    CGFloat high = MIN(240, y - 60);
    HTDrawCurve(NSMakeRect(M - 10, y - high - 14, (W - 2 * M) / 2, high), lv, rv, ed, es, report.frameTime, l, ink);
    HTDrawBull(NSMakeRect(W / 2 + 6, y - high - 14, (W - 2 * M) / 2, high), report, HTBullThickness, l, ink);
    [(ru ? @"Объём желудочков (автоматические контуры)" : @"Ventricular volume (automatic contours)") drawAtPoint:NSMakePoint(M, y - 10) withAttributes:TextStyle(9, YES, 0)];
    [(ru ? @"Толщина стенки ЛЖ в конце диастолы, мм" : @"End-diastolic LV wall thickness, mm") drawAtPoint:NSMakePoint(W / 2 + 20, y - 10) withAttributes:TextStyle(9, YES, 0)];
    CGPDFContextEndPage(c);

    // Text
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] init];
    NSSet *heads = [NSSet setWithArray:@[@"Левый желудочек", @"Правый желудочек", @"Заключение", @"Left ventricle", @"Right ventricle", @"Impression"]];
    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < [lines count]; i++)
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:[lines[i] stringByAppendingString:@"\n"] attributes:TextStyle(i == 0 ? 15 : 11, i == 0 || [heads containsObject:lines[i]], 0)]];
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)a);
    for (CFIndex at = 0; at < (CFIndex)[a length];) {
        CGPDFContextBeginPage(c, NULL);
        Header(study, l, ++page);
        CGPathRef path = CGPathCreateWithRect(CGRectMake(M, 48, W - 2 * M, H - 48 - 56), NULL);
        CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(at, 0), path, NULL);
        CGContextSetTextMatrix(c, CGAffineTransformIdentity);
        CTFrameDraw(frame, c);
        CFRange shown = CTFrameGetVisibleStringRange(frame);
        CFRelease(frame);
        CGPathRelease(path);
        CGPDFContextEndPage(c);
        if (shown.length <= 0) break;
        at += shown.length;
    }
    CFRelease(setter);

    // Contours: only what was counted is drawn
    if ([cells count]) {
        CGPDFContextBeginPage(c, NULL);
        Header(study, l, ++page);
        [(ru ? @"Контуры в конце диастолы и систолы" : @"Contours in end diastole and end systole") drawAtPoint:NSMakePoint(M, H - 76) withAttributes:TextStyle(13, YES, 0)];
        HTDrawOverview(NSMakeRect(M - 10, 48, W - 2 * M + 20, H - 48 - 88), cells, slices, NO, -1, -1, l, ink);
        CGPDFContextEndPage(c);
    }
    [NSGraphicsContext restoreGraphicsState];
    CGPDFContextClose(c);
    CGContextRelease(c);
    return VBLPDFPagesAsRGB(pdf, 150, NULL);
}
