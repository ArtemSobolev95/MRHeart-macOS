//
//  HTReportPDF.h — MR Heart: the report as pages (pictures) for a series of the study.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import "HTViews.h"
#import "HTExport.h"

// The table with curve and segments, the text, and all slices with their contours.
NSArray<NSDictionary *> *HTReportPages(NSString *text, HTStudy *study, HTReport *report, NSArray *lv, NSArray *rv, int ed, int es,
                                       NSArray<HTCell *> *cells, int slices, HTLanguage l);
