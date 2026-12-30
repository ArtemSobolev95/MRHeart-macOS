//
//  HTReport.h — MR Heart: the results of one study, their comparison with normal values and with the previous study,
//  and the report text in Russian or English. Foundation only.
//
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import <Foundation/Foundation.h>
#include "HTCore.h"
#include "HTRef.h"

typedef enum { HTRussian = 0, HTEnglish = 1 } HTLanguage;

enum { HT_MOTION_GRADES = 5, HT_LGE_GRADES = 6 };
NSString *HTMotionName(int grade, HTLanguage l);         // 0 normal, 1 hypo-, 2 a-, 3 dyskinesia, 4 not assessed
NSString *HTLGEName(int grade, HTLanguage l);            // 0 none, 1 subendocardial < 50 %, 2 >= 50 %, 3 transmural, 4 mid-wall, 5 subepicardial
NSString *HTSegmentName(int segment, HTLanguage l);      // 0…16
NSString *HTNumber(double v, int decimals, HTLanguage l);

@interface HTRow : NSObject                              // one line of the table of results
#ifndef __APPLE__                                        // only for running Tests/ on Linux
{ HTParameter parameter; NSString *name, *unit; double value, previous; int decimals, flag; HTNormal normal; }
#endif
@property (assign) HTParameter parameter;
@property (copy) NSString *name, *unit;
@property (assign) double value, previous;               // previous: 0 if there is none
@property (assign) int decimals, flag;                   // flag: -1 below, 0 within, +1 above the normal range
@property (assign) HTNormal normal;
- (NSString *)valueIn:(HTLanguage)l;
- (NSString *)rangeIn:(HTLanguage)l;                     // "49–102", "" if there is none
@end

@interface HTReport : NSObject
{
    int _motion[HT_SEGMENTS], _lge[HT_SEGMENTS];
#ifndef __APPLE__                                        // only for running Tests/ on Linux
    int sex, childMethod, phases; BOOL lgeDone, motionDone; HTWall wallED, wallES; NSString *comment; NSDictionary *previous;
    double age, height, weight, heartRate, lvedv, lvesv, rvedv, rvesv, mass, massES, frameTime;
#endif
}
// The person
@property (assign) int sex, childMethod;                 // HT_MALE …; HT_CHILD_AUTO …
@property (assign) double age, height, weight, heartRate;        // years (< 0 unknown), cm, kg, per minute
// Measured: ml and g; 0 = not measured
@property (assign) double lvedv, lvesv, rvedv, rvesv, mass, massES;
@property (assign) HTWall wallED, wallES;
@property (assign) double frameTime;                     // ms between phases, 0 unknown
@property (assign) int phases;
// Judged by the reader
@property (copy) NSString *comment;
@property (assign) BOOL lgeDone, motionDone;             // NO: the report says nothing about it
- (int)motion:(int)segment;
- (int)lge:(int)segment;
- (void)setMotion:(int)grade of:(int)segment;
- (void)setLGE:(int)grade of:(int)segment;
// The previous study: @{@"date": @"yyyyMMdd", @"values": @{parameter number as text: value}}
@property (copy) NSDictionary *previous;

- (HTPerson)person;
- (double)valueOf:(HTParameter)q;                        // 0 if it cannot be calculated
- (NSArray *)rowsIn:(HTLanguage)l;                       // HTRow
- (NSArray *)warningsIn:(HTLanguage)l;                   // NSString: contradictions and limits, for the reader and not for the report
- (NSString *)textIn:(HTLanguage)l;
- (NSString *)sourceIn:(HTLanguage)l;                    // which normal values are in use
- (NSDictionary *)values;                                // for a later study to compare with
- (NSDictionary *)state;
- (void)setState:(NSDictionary *)d;
- (void)clear;
@end
