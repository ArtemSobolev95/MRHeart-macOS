// The report text for an adult and for children. Build: see Tests/run.sh.
#import "HTReport.h"
static void Show(HTReport *r, HTLanguage l)
{
    printf("%s\n--- notes\n%s\n==========\n", [[r textIn:l] UTF8String], [[[r warningsIn:l] componentsJoinedByString:@"\n"] UTF8String]);
}
int main(void)
{
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    HTReport *r = [[HTReport alloc] init];
    r.sex = HT_MALE; r.age = 52; r.height = 180; r.weight = 82; r.heartRate = 64;
    r.lvedv = 262; r.lvesv = 171; r.rvedv = 170; r.rvesv = 105; r.mass = 165; r.massES = 170;
    HTWall w = r.wallED; w.greatest = 11.4; w.greatestSegment = 1; w.found = 1; r.wallED = w;
    [r setMotion:1 of:1]; [r setMotion:1 of:7]; [r setMotion:2 of:13]; [r setLGE:3 of:13]; r.lgeDone = r.motionDone = YES;
    r.previous = [NSDictionary dictionaryWithObjectsAndKeys:@"20260314", @"date", [NSDictionary dictionaryWithObjectsAndKeys:[NSNumber numberWithDouble:241], @"0", [NSNumber numberWithDouble:41.2], @"6", nil], @"values", nil];
    Show(r, HTRussian); Show(r, HTEnglish);
    HTReport *copy = [[HTReport alloc] init];
    [copy setState:[r state]];
    printf("state kept: %d\n", copy.age == 52 && [copy motion:7] == 1 && [copy lge:13] == 3 && copy.lgeDone);
    HTReport *c = [[HTReport alloc] init];
    c.sex = HT_FEMALE; c.age = 13; c.height = 155; c.weight = 45; c.heartRate = 80; c.lvedv = 118; c.lvesv = 45; c.rvedv = 125; c.rvesv = 52; c.mass = 70;
    Show(c, HTRussian);
    c.sex = HT_MALE; c.age = 1.3; c.height = 78; c.weight = 10.2; c.lvedv = 33; c.lvesv = 12; c.rvedv = 34; c.rvesv = 13; c.mass = 21; c.heartRate = 120;
    Show(c, HTEnglish);
    [pool release];
    return 0;
}
