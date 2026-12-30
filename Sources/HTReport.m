//
//  HTReport.m — see HTReport.h.
//  Copyright (c) 2026 Artem Sobolev. BSD 3-Clause licence (see LICENSE).
//
#import "HTReport.h"

static NSString *Pick(HTLanguage l, NSString *ru, NSString *en) { return l == HTRussian ? ru : en; }

NSString *HTNumber(double v, int decimals, HTLanguage l)
{
    if (fabs(v) < 0.5 * pow(10, -decimals)) v = 0;               // no "-0"
    NSString *s = [NSString stringWithFormat:@"%.*f", decimals, v];
    return l == HTRussian ? [s stringByReplacingOccurrencesOfString:@"." withString:@","] : s;
}

NSString *HTMotionName(int g, HTLanguage l)
{
    switch (g) {
        case 1: return Pick(l, @"гипокинезия", @"hypokinesia");
        case 2: return Pick(l, @"акинезия", @"akinesia");
        case 3: return Pick(l, @"дискинезия", @"dyskinesia");
        case 4: return Pick(l, @"не оценивалась", @"not assessed");
        default: return Pick(l, @"нормокинезия", @"normal");
    }
}

NSString *HTLGEName(int g, HTLanguage l)
{
    switch (g) {
        case 1: return Pick(l, @"субэндокардиальное, менее 50 % толщины стенки", @"subendocardial, less than 50% of the wall");
        case 2: return Pick(l, @"субэндокардиальное, 50 % толщины стенки и более", @"subendocardial, 50% of the wall or more");
        case 3: return Pick(l, @"трансмуральное", @"transmural");
        case 4: return Pick(l, @"интрамиокардиальное", @"mid-wall");
        case 5: return Pick(l, @"субэпикардиальное", @"subepicardial");
        default: return Pick(l, @"нет", @"none");
    }
}

NSString *HTSegmentName(int s, HTLanguage l)
{
    static NSString *const ru[6] = {@"передний", @"переднеперегородочный", @"нижнеперегородочный", @"нижний", @"нижнебоковой", @"переднебоковой"};
    static NSString *const en[6] = {@"anterior", @"anteroseptal", @"inferoseptal", @"inferior", @"inferolateral", @"anterolateral"};
    static NSString *const ruApex[5] = {@"верхушечный передний", @"верхушечный перегородочный", @"верхушечный нижний", @"верхушечный боковой", @"верхушка"};
    static NSString *const enApex[5] = {@"apical anterior", @"apical septal", @"apical inferior", @"apical lateral", @"apex"};
    if (s < 0 || s >= HT_SEGMENTS) return @"";
    if (s >= 12) return l == HTRussian ? ruApex[s - 12] : enApex[s - 12];
    return l == HTRussian ? [NSString stringWithFormat:@"%@ %@", s < 6 ? @"базальный" : @"средний", ru[s % 6]]
                          : [NSString stringWithFormat:@"%@ %@", s < 6 ? @"basal" : @"mid", en[s % 6]];
}

@implementation HTRow
@synthesize parameter, name, unit, value, previous, decimals, flag, normal;
- (NSString *)valueIn:(HTLanguage)l { return HTNumber(value, decimals, l); }
- (NSString *)rangeIn:(HTLanguage)l
{
    return normal.source == HT_SOURCE_NONE ? @"" : [NSString stringWithFormat:@"%@–%@", HTNumber(normal.low, decimals, l), HTNumber(normal.high, decimals, l)];
}
@end

typedef struct { NSString *ru, *en, *ruUnit, *enUnit; int decimals; } Info;

static Info InfoOf(HTParameter q)
{
    static NSString *const ml = @"мл", *const mlE = @"ml", *const i = @"мл/м²", *const iE = @"ml/m²";
    switch (q) {
        case HT_LVEDV: return (Info){@"КДО ЛЖ", @"LVEDV", ml, mlE, 0};
        case HT_LVEDVI: return (Info){@"КДО ЛЖ / ППТ", @"LVEDV / BSA", i, iE, 0};
        case HT_LVESV: return (Info){@"КСО ЛЖ", @"LVESV", ml, mlE, 0};
        case HT_LVESVI: return (Info){@"КСО ЛЖ / ППТ", @"LVESV / BSA", i, iE, 0};
        case HT_LVSV: return (Info){@"Ударный объём ЛЖ", @"LV stroke volume", ml, mlE, 0};
        case HT_LVSVI: return (Info){@"Ударный объём ЛЖ / ППТ", @"LV stroke volume / BSA", i, iE, 0};
        case HT_LVEF: return (Info){@"ФВ ЛЖ", @"LVEF", @"%", @"%", 0};
        case HT_LVM: return (Info){@"Масса миокарда ЛЖ", @"LV mass", @"г", @"g", 0};
        case HT_LVMI: return (Info){@"Масса миокарда ЛЖ / ППТ", @"LV mass / BSA", @"г/м²", @"g/m²", 0};
        case HT_LVMVR: return (Info){@"Масса ЛЖ / КДО", @"LV mass / LVEDV", @"г/мл", @"g/ml", 1};
        case HT_LVCO: return (Info){@"Сердечный выброс", @"Cardiac output", @"л/мин", @"l/min", 1};
        case HT_LVCI: return (Info){@"Сердечный индекс", @"Cardiac index", @"л/мин/м²", @"l/min/m²", 1};
        case HT_RVEDV: return (Info){@"КДО ПЖ", @"RVEDV", ml, mlE, 0};
        case HT_RVEDVI: return (Info){@"КДО ПЖ / ППТ", @"RVEDV / BSA", i, iE, 0};
        case HT_RVESV: return (Info){@"КСО ПЖ", @"RVESV", ml, mlE, 0};
        case HT_RVESVI: return (Info){@"КСО ПЖ / ППТ", @"RVESV / BSA", i, iE, 0};
        case HT_RVSV: return (Info){@"Ударный объём ПЖ", @"RV stroke volume", ml, mlE, 0};
        case HT_RVSVI: return (Info){@"Ударный объём ПЖ / ППТ", @"RV stroke volume / BSA", i, iE, 0};
        default: return (Info){@"ФВ ПЖ", @"RVEF", @"%", @"%", 0};
    }
}

static NSString *Date(NSString *d)
{
    return [d length] == 8 ? [NSString stringWithFormat:@"%@.%@.%@", [d substringFromIndex:6], [d substringWithRange:NSMakeRange(4, 2)], [d substringToIndex:4]] : @"—";
}

static NSString *Years(int n)
{
    int t = n % 10, h = n % 100;
    return t == 1 && h != 11 ? @"год" : t >= 2 && t <= 4 && (h < 12 || h > 14) ? @"года" : @"лет";
}

@implementation HTReport
@synthesize sex, childMethod, age, height, weight, heartRate, lvedv, lvesv, rvedv, rvesv, mass, massES, wallED, wallES, frameTime, phases, comment, lgeDone, motionDone, previous;

- (instancetype)init { if ((self = [super init])) [self clear]; return self; }

- (void)clear
{
    self.sex = HT_SEX_UNKNOWN; self.childMethod = HT_CHILD_AUTO;
    self.age = -1;
    self.height = self.weight = self.heartRate = self.frameTime = 0;
    self.phases = 0;
    self.lvedv = self.lvesv = self.rvedv = self.rvesv = self.mass = self.massES = 0;
    HTWall none;
    memset(&none, 0, sizeof none);
    none.greatestSegment = none.greatestSlice = -1;
    self.wallED = none; self.wallES = none;
    self.comment = @""; self.lgeDone = self.motionDone = NO; self.previous = nil;
    memset(_motion, 0, sizeof _motion);
    memset(_lge, 0, sizeof _lge);
}

- (int)motion:(int)s { return _motion[s]; }
- (int)lge:(int)s { return _lge[s]; }
- (void)setMotion:(int)g of:(int)s { _motion[s] = (g % HT_MOTION_GRADES + HT_MOTION_GRADES) % HT_MOTION_GRADES; }
- (void)setLGE:(int)g of:(int)s { _lge[s] = (g % HT_LGE_GRADES + HT_LGE_GRADES) % HT_LGE_GRADES; }

- (HTPerson)person { return (HTPerson){self.sex, self.age, self.height, self.weight, self.childMethod}; }

- (double)valueOf:(HTParameter)q
{
    double bsa = ht_bsa(self.height, self.weight), i = bsa > 0 ? 1 / bsa : 0;
    double sv = self.lvedv > 0 && self.lvesv > 0 ? self.lvedv - self.lvesv : 0, rsv = self.rvedv > 0 && self.rvesv > 0 ? self.rvedv - self.rvesv : 0;
    switch (q) {
        case HT_LVEDV: return self.lvedv;
        case HT_LVEDVI: return self.lvedv * i;
        case HT_LVESV: return self.lvesv;
        case HT_LVESVI: return self.lvesv * i;
        case HT_LVSV: return sv;
        case HT_LVSVI: return sv * i;
        case HT_LVEF: return self.lvedv > 0 ? 100 * sv / self.lvedv : 0;
        case HT_LVM: return self.mass;
        case HT_LVMI: return self.mass * i;
        case HT_LVMVR: return self.lvedv > 0 ? self.mass / self.lvedv : 0;
        case HT_LVCO: return sv * self.heartRate / 1000;
        case HT_LVCI: return sv * self.heartRate / 1000 * i;
        case HT_RVEDV: return self.rvedv;
        case HT_RVEDVI: return self.rvedv * i;
        case HT_RVESV: return self.rvesv;
        case HT_RVESVI: return self.rvesv * i;
        case HT_RVSV: return rsv;
        case HT_RVSVI: return rsv * i;
        case HT_RVEF: return self.rvedv > 0 ? 100 * rsv / self.rvedv : 0;
        default: return 0;
    }
}

- (HTRow *)row:(HTParameter)q in:(HTLanguage)l
{
    double v = [self valueOf:q];
    if (v == 0) return nil;
    HTPerson p = [self person];
    Info info = InfoOf(q);
    HTRow *r = [[HTRow alloc] init];
    r.parameter = q;
    r.name = l == HTRussian ? info.ru : info.en;
    r.unit = l == HTRussian ? info.ruUnit : info.enUnit;
    r.decimals = info.decimals;
    r.value = v;
    HTNormal n = ht_normal(q, v, &p);
    r.normal = n;
    if (n.source != HT_SOURCE_NONE) {                            // compared as printed, so that "77 (51–77)" carries no mark
        double e = pow(10, r.decimals), a = round(v * e), lo = round(n.low * e), hi = round(n.high * e);
        r.flag = a < lo ? -1 : a > hi ? 1 : 0;
    }
    id old = [[self.previous objectForKey:@"values"] objectForKey:[NSString stringWithFormat:@"%d", (int)q]];
    if ([old isKindOfClass:[NSNumber class]]) r.previous = [old doubleValue];
    return r;
}

- (NSArray *)rowsIn:(HTLanguage)l
{
    NSMutableArray *a = [NSMutableArray array];
    for (int q = 0; q < HT_PARAMETERS; q++) { HTRow *r = [self row:(HTParameter)q in:l]; if (r) [a addObject:r]; }
    return a;
}

- (NSDictionary *)values
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (int q = 0; q < HT_PARAMETERS; q++) { double v = [self valueOf:(HTParameter)q]; if (v != 0) [d setObject:[NSNumber numberWithDouble:v] forKey:[NSString stringWithFormat:@"%d", q]]; }
    return d;
}

- (NSString *)sourceIn:(HTLanguage)l
{
    HTPerson p = [self person];
    if (p.sex == HT_SEX_UNKNOWN || p.age < 0) return Pick(l, @"Нормальные значения не показаны: не указаны пол или возраст.", @"No normal values: sex or age is missing.");
    if (!ht_is_child(&p)) return Pick(l, @"Норма: SCMR 2025, взрослые, с учётом пола; папиллярные мышцы включены в объём полости.",
                                         @"Normal values: SCMR 2025, adults, by sex; papillary muscles counted in the cavity.");
    NSString *z = Pick(l, @" z: Valsangiacomo Buechel 2009, по ППТ (Мостеллер).", @" z: Valsangiacomo Buechel 2009, by BSA (Mosteller).");
    switch (ht_child_source(&p)) {
        case HT_SOURCE_HEIGHT: return [Pick(l, @"Норма: SCMR 2025 (Voges 2023), дети, 5–95-й центили по росту; ФВ: среднее ± 2 SD (Valsangiacomo Buechel 2009).",
                                               @"Normal values: SCMR 2025 (Voges 2023), children, 5th–95th centile by height; EF: mean ± 2 SD (Valsangiacomo Buechel 2009).")
                                          stringByAppendingString:ht_bsa(p.height, p.weight) > 0 ? z : @""];
        case HT_SOURCE_BSA: return [Pick(l, @"Норма: Valsangiacomo Buechel 2009, дети, ± 2 SD по ППТ (Мостеллер); папиллярные мышцы включены в объём полости.",
                                            @"Normal values: Valsangiacomo Buechel 2009, children, ± 2 SD by BSA (Mosteller); papillary muscles counted in the cavity.") copy];
        default: return Pick(l, @"Нормальные значения объёмов не показаны: нужны рост и масса тела ребёнка.", @"No normal values for volumes: the child's height and weight are needed.");
    }
}

- (NSArray *)warningsIn:(HTLanguage)l
{
    NSMutableArray *a = [NSMutableArray array];
    double sv = [self valueOf:HT_LVSV], rsv = [self valueOf:HT_RVSV];
    if (self.lvedv > 0 && sv <= 0) [a addObject:Pick(l, @"КСО ЛЖ не меньше КДО: проверьте фазы и контуры.", @"LVESV is not below LVEDV: check the phases and contours.")];
    // In a healthy heart the two are nearly equal.
    if (sv > 0 && rsv > 0 && fabs(sv - rsv) > 10 && fabs(sv - rsv) > 0.15 * MAX(sv, rsv))
        [a addObject:[NSString stringWithFormat:Pick(l, @"Ударные объёмы различаются: ЛЖ %.0f мл, ПЖ %.0f мл. Проверьте базальные срезы, прежде всего ПЖ; если контуры верны — регургитация или шунт.",
                                                        @"Stroke volumes differ: LV %.0f ml, RV %.0f ml. Check the basal slices, of the RV above all; if the contours are right, regurgitation or a shunt."), sv, rsv]];
    if (self.mass > 0 && self.massES > 0 && fabs(self.mass - self.massES) > 0.15 * self.mass)
        [a addObject:[NSString stringWithFormat:Pick(l, @"Масса ЛЖ в диастолу %.0f г, в систолу %.0f г: они должны быть близки. Проверьте базальные срезы и наружный контур.",
                                                        @"LV mass is %.0f g in diastole and %.0f g in systole: they should agree. Check the basal slices and the outer contour."), self.mass, self.massES]];
    if (self.wallED.greatest > 0 && !self.wallED.found && self.lvedv > 0)
        [a addObject:Pick(l, @"Место прикрепления ПЖ не найдено: номера сегментов приблизительны.", @"The RV insertion was not found: the segment numbers are approximate.")];
    if (self.age >= 18 && self.wallED.greatest >= 14.5)
        [a addObject:Pick(l, @"Толщина стенки 15 мм и более: диагностический порог ГКМП у взрослых при отсутствии другой причины (ESC 2023). Измерьте толщину вручную.",
                             @"Wall thickness of 15 mm or more: the diagnostic threshold for HCM in adults without another cause (ESC 2023). Measure it by hand.")];
    if (self.frameTime > 50) [a addObject:[NSString stringWithFormat:Pick(l, @"Временное разрешение %.0f мс: КСО может быть завышен.", @"Temporal resolution is %.0f ms: the ESV may be overestimated."), self.frameTime]];
    if (self.lvedv > 0 && ht_bsa(self.height, self.weight) <= 0) [a addObject:Pick(l, @"Не указаны рост или масса тела: индексы не рассчитаны.", @"Height or weight is missing: no indexed values.")];
    if (self.lvedv > 0 && self.heartRate <= 0) [a addObject:Pick(l, @"Не указана ЧСС: сердечный выброс не рассчитан.", @"The heart rate is missing: no cardiac output.")];
    if (self.sex == HT_SEX_UNKNOWN || self.age < 0) [a addObject:[self sourceIn:l]];
    return a;
}

// "сегменты 1, 2, 7 (базальный передний, …)" grouped by grade.
- (NSString *)segmentsOf:(const int *)grades motion:(BOOL)motion in:(HTLanguage)l
{
    NSMutableArray *groups = [NSMutableArray array];
    for (int g = 1; g < (motion ? HT_MOTION_GRADES : HT_LGE_GRADES); g++) {
        NSMutableArray *names = [NSMutableArray array];
        for (int s = 0; s < HT_SEGMENTS; s++) if (grades[s] == g) [names addObject:[NSString stringWithFormat:@"%@ (%d)", HTSegmentName(s, l), s + 1]];
        if ([names count]) [groups addObject:[NSString stringWithFormat:@"%@ — %@", motion ? HTMotionName(g, l) : HTLGEName(g, l), [names componentsJoinedByString:@", "]]];
    }
    return [groups componentsJoinedByString:@"; "];
}

- (NSString *)line:(HTRow *)r in:(HTLanguage)l
{
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@: %@%@%@", r.name, [r valueIn:l], l == HTEnglish && [r.unit isEqualToString:@"%"] ? @"" : @" ", r.unit];
    NSMutableArray *in = [NSMutableArray array];
    if (r.normal.source != HT_SOURCE_NONE) [in addObject:[NSString stringWithFormat:Pick(l, @"норма %@", @"normal %@"), [r rangeIn:l]]];
    if (r.normal.hasZ) [in addObject:[NSString stringWithFormat:@"z %@%@", r.normal.z >= 0.05 ? @"+" : @"", HTNumber(r.normal.z, 1, l)]];
    if ([in count]) [s appendFormat:@" (%@)", [in componentsJoinedByString:@"; "]];
    if (r.flag) [s appendString:r.flag > 0 ? Pick(l, @" — выше нормы", @" — above normal") : Pick(l, @" — ниже нормы", @" — below normal")];
    return s;
}

- (NSString *)textIn:(HTLanguage)l
{
    BOOL ru = l == HTRussian;
    NSMutableArray *t = [NSMutableArray array];
    [t addObject:Pick(l, @"МРТ сердца: объёмы, функция и масса желудочков", @"Cardiac MRI: ventricular volumes, function and mass")];
    NSMutableArray *who = [NSMutableArray array];
    if (self.sex) [who addObject:self.sex == HT_MALE ? Pick(l, @"мужской пол", @"male") : Pick(l, @"женский пол", @"female")];
    if (self.age >= 2) [who addObject:ru ? [NSString stringWithFormat:@"%d %@", (int)self.age, Years((int)self.age)] : [NSString stringWithFormat:@"%d years", (int)self.age]];
    else if (self.age >= 0) [who addObject:[NSString stringWithFormat:Pick(l, @"%d мес.", @"%d months"), (int)(self.age * 12)]];
    if (self.height > 0) [who addObject:[NSString stringWithFormat:Pick(l, @"рост %.0f см", @"height %.0f cm"), self.height]];
    if (self.weight > 0) [who addObject:[NSString stringWithFormat:Pick(l, @"масса тела %@ кг", @"weight %@ kg"), HTNumber(self.weight, self.weight < 20 ? 1 : 0, l)]];
    double bsa = ht_bsa(self.height, self.weight);
    if (bsa > 0) [who addObject:[NSString stringWithFormat:Pick(l, @"ППТ %@ м²", @"BSA %@ m²"), HTNumber(bsa, 2, l)]];
    if (self.heartRate > 0) [who addObject:[NSString stringWithFormat:Pick(l, @"ЧСС %.0f в мин", @"heart rate %.0f/min"), self.heartRate]];
    if ([who count]) {
        NSString *w = [who componentsJoinedByString:@", "];
        [t addObject:[[[w substringToIndex:1] uppercaseString] stringByAppendingFormat:@"%@.", [w substringFromIndex:1]]];
    }

    NSArray *rows = [self rowsIn:l];
    BOOL lv = self.lvedv > 0, rv = self.rvedv > 0;
    if (lv) {
        [t addObject:@""];
        [t addObject:Pick(l, @"Левый желудочек", @"Left ventricle")];
        for (HTRow *r in rows) if (r.parameter < HT_RVEDV) [t addObject:[self line:r in:l]];
        HTWall w = self.wallED;
        if (w.greatest > 0 && w.greatestSegment >= 0) {
            double lo, hi;
            NSString *n = self.age >= 18 && ht_wall_normal(w.greatestSegment, self.sex, &lo, &hi) ? [NSString stringWithFormat:Pick(l, @"; норма сегмента %.0f–%.0f мм", @"; normal for this segment %.0f–%.0f mm"), lo, hi] : @"";
            [t addObject:[NSString stringWithFormat:Pick(l, @"Наибольшая толщина стенки в конце диастолы: %.0f мм (%@ сегмент, %d%@).", @"Greatest end-diastolic wall thickness: %.0f mm (%@ segment, %d%@)."),
                          w.greatest, HTSegmentName(w.greatestSegment, l), w.greatestSegment + 1, n]];
        }
        NSString *motion = [self segmentsOf:_motion motion:YES in:l];
        if (self.motionDone) [t addObject:[motion length] ? [NSString stringWithFormat:Pick(l, @"Локальная сократимость: %@.", @"Regional wall motion: %@."), motion]
                                                   : Pick(l, @"Нарушений локальной сократимости не выявлено.", @"No regional wall motion abnormality.")];
    }
    if (rv) {
        [t addObject:@""];
        [t addObject:Pick(l, @"Правый желудочек", @"Right ventricle")];
        for (HTRow *r in rows) if (r.parameter >= HT_RVEDV) [t addObject:[self line:r in:l]];
    }
    NSString *lge = [self segmentsOf:_lge motion:NO in:l];
    if (self.lgeDone) {
        [t addObject:@""];
        [t addObject:[lge length] ? [NSString stringWithFormat:Pick(l, @"Отсроченное контрастирование миокарда ЛЖ: %@.", @"Late gadolinium enhancement of the LV: %@."), lge]
                                  : Pick(l, @"Участков отсроченного контрастирования миокарда ЛЖ не выявлено.", @"No late gadolinium enhancement of the LV.")];
    }
    if ([self.comment length]) { [t addObject:@""]; [t addObject:self.comment]; }

    NSMutableArray *change = [NSMutableArray array];
    static const HTParameter compared[] = {HT_LVEDV, HT_LVESV, HT_LVEF, HT_LVM, HT_RVEDV, HT_RVESV, HT_RVEF};
    for (HTRow *r in rows) for (int i = 0; i < 7; i++)
        if (r.parameter == compared[i] && r.previous != 0)
            [change addObject:[NSString stringWithFormat:@"%@ %@ → %@ %@", r.name, HTNumber(r.previous, r.decimals, l), [r valueIn:l], r.unit]];
    if ([change count]) {
        [t addObject:@""];
        [t addObject:[NSString stringWithFormat:Pick(l, @"В сравнении с исследованием от %@: %@.", @"Compared with the study of %@: %@."), Date([self.previous objectForKey:@"date"]), [change componentsJoinedByString:@"; "]]];
    }
    if (lv || rv) { [t addObject:@""]; [t addObject:[self sourceIn:l]]; }

    // Impression
    NSMutableArray *c = [NSMutableArray array];
    BOOL child = self.age >= 0 && self.age < 18, indexed = bsa > 0 && !child;      // adults by BSA; children's values are for their size already
    for (int side = 0; side < 2; side++) {
        if (!(side ? rv : lv)) continue;
        HTRow *size = [self row:side ? (indexed ? HT_RVEDVI : HT_RVEDV) : (indexed ? HT_LVEDVI : HT_LVEDV) in:l], *ef = [self row:side ? HT_RVEF : HT_LVEF in:l];
        NSString *name = side ? Pick(l, @"ПЖ", @"RV") : Pick(l, @"ЛЖ", @"LV");
        if (size && size.normal.source != HT_SOURCE_NONE)
            [c addObject:[NSString stringWithFormat:size.flag > 0 ? Pick(l, @"Полость %@ расширена.", @"The %@ is dilated.") : size.flag < 0 ? Pick(l, @"Объём полости %@ ниже нормы.", @"The %@ cavity is smaller than normal.")
                                                                  : Pick(l, @"Объём полости %@ в пределах нормы.", @"The %@ volume is normal."), name]];
        if (ef) {
            NSString *judged = ef.normal.source == HT_SOURCE_NONE ? @"" : ef.flag < 0 ? Pick(l, @" снижена", @" is reduced") : ef.flag > 0 ? Pick(l, @" выше нормы", @" is above normal") : Pick(l, @" в пределах нормы", @" is normal");
            [c addObject:[NSString stringWithFormat:Pick(l, @"Фракция выброса %@%@: %@ %%.", @"%@ ejection fraction%@: %@%%."), name, judged, [ef valueIn:l]]];
        }
        if (!side) {
            HTRow *m = [self row:indexed ? HT_LVMI : HT_LVM in:l];
            if (m && m.normal.source != HT_SOURCE_NONE)
                [c addObject:m.flag > 0 ? Pick(l, @"Масса миокарда ЛЖ увеличена.", @"LV mass is increased.") : m.flag < 0 ? Pick(l, @"Масса миокарда ЛЖ ниже нормы.", @"LV mass is below normal.") : Pick(l, @"Масса миокарда ЛЖ в пределах нормы.", @"LV mass is normal.")];
            NSString *motion = [self segmentsOf:_motion motion:YES in:l];
            BOOL abnormal = NO;
            for (int s = 0; s < HT_SEGMENTS; s++) if (_motion[s] >= 1 && _motion[s] <= 3) abnormal = YES;
            if (self.motionDone && abnormal) [c addObject:[NSString stringWithFormat:Pick(l, @"Нарушения локальной сократимости ЛЖ: %@.", @"Regional LV wall motion abnormalities: %@."), motion]];
        }
    }
    if (self.lgeDone && [lge length]) [c addObject:[NSString stringWithFormat:Pick(l, @"Отсроченное контрастирование миокарда ЛЖ: %@.", @"LV late gadolinium enhancement: %@."), lge]];
    if ([c count]) {
        [t addObject:@""];
        [t addObject:Pick(l, @"Заключение", @"Impression")];
        [t addObjectsFromArray:c];
    }
    return [t componentsJoinedByString:@"\n"];
}

#pragma mark State

static NSArray *Ints(const int *v, int n) { NSMutableArray *a = [NSMutableArray array]; for (int i = 0; i < n; i++) [a addObject:[NSNumber numberWithInt:v[i]]]; return a; }

- (NSDictionary *)state
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *k in [NSArray arrayWithObjects:@"sex", @"childMethod", @"age", @"height", @"weight", @"heartRate", @"comment", @"lgeDone", @"motionDone", nil]) {
        id v = [self valueForKey:k];
        if (v) [d setObject:v forKey:k];
    }
    [d setObject:Ints(_motion, HT_SEGMENTS) forKey:@"motion"];
    [d setObject:Ints(_lge, HT_SEGMENTS) forKey:@"lge"];
    [d setObject:[self values] forKey:@"values"];
    return d;
}

- (void)setState:(NSDictionary *)d
{
    [self clear];
    for (NSString *k in [NSArray arrayWithObjects:@"sex", @"childMethod", @"age", @"height", @"weight", @"heartRate", @"lgeDone", @"motionDone", nil])
        if ([[d objectForKey:k] isKindOfClass:[NSNumber class]]) [self setValue:[d objectForKey:k] forKey:k];
    if ([[d objectForKey:@"comment"] isKindOfClass:[NSString class]]) self.comment = [d objectForKey:@"comment"];
    for (int w = 0; w < 2; w++) {
        id a = [d objectForKey:w ? @"lge" : @"motion"];
        if (![a isKindOfClass:[NSArray class]] || [a count] != HT_SEGMENTS) continue;
        for (int s = 0; s < HT_SEGMENTS; s++) {
            id v = [a objectAtIndex:(NSUInteger)s];
            if ([v isKindOfClass:[NSNumber class]]) { if (w) [self setLGE:[v intValue] of:s]; else [self setMotion:[v intValue] of:s]; }
        }
    }
}

@end
