#import "RGLang.h"
#import "RGFormat.h"
#import "RGAppearance.h"
#import "RGTheme.h"

@implementation RGFormat

+ (UIColor *)accentColor:(NSInteger)colorId chatId:(long long)chatId {
    static const unsigned colors[7] = { 0xe17076, 0xfaa774, 0xa695e7, 0x7bc862, 0x6ec9cb, 0x65aadd, 0xee7aae };
    NSInteger i = colorId >= 0 && colorId < 7 ? colorId : (NSInteger)(llabs(chatId) % 7);
    unsigned c = colors[i];
    return [UIColor colorWithRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1];
}

static NSString *initials(NSString *title) {
    NSArray *words = [[title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]
        componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableString *out = [NSMutableString string];
    for (NSString *w in words) {
        if (!w.length) continue;
        NSRange r = [w rangeOfComposedCharacterSequenceAtIndex:0];
        [out appendString:[[w substringWithRange:r] uppercaseString]];
        if (out.length >= 2 || [words indexOfObject:w] > 0) break;
    }
    return out.length ? out : @"?";
}

// (1.17.0) The Replies chat's id: Telegram's @replies, unless a chat row
// says another one is (`replies`).
static long long sRepliesId = 1271266957;
+ (void)noteRepliesChat:(long long)chatId { if (chatId) sRepliesId = chatId; }

+ (UIImage *)avatarForTitle:(NSString *)title colorId:(NSInteger)colorId chatId:(long long)chatId saved:(BOOL)saved side:(CGFloat)side {
    BOOL replies = !saved && chatId && chatId == sRepliesId;
    static NSCache *cache = nil;
    if (!cache) cache = [[NSCache alloc] init];
    NSString *key = [NSString stringWithFormat:@"%lld|%ld|%d|%@|%.0f|%ld", chatId, (long)colorId, saved, title, side, (long)[RGTheme appColor]];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    UIColor *color = saved || replies ? [UIColor colorWithRed:0.40 green:0.67 blue:0.87 alpha:1] : [self accentColor:colorId chatId:chatId];
    [color setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, side, side));
    if (saved) {
        // The website's bookmark (viewBox 24: M6 3h12v18l-6-4.5L6 21z), half the circle.
        UIImage *mark = [self icon:@"bookmark" side:roundf(side / 2) color:[UIColor whiteColor]];
        [mark drawAtPoint:CGPointMake(roundf(side / 4), roundf(side / 4) - 1)];
    } else if (replies) {
        // (1.17.0) Telegram's Replies picture: a reply arrow, up and left.
        UIImage *mark = [self icon:@"replies" side:roundf(side * 0.56) color:[UIColor whiteColor]];
        [mark drawAtPoint:CGPointMake(roundf((side - mark.size.width) / 2), roundf((side - mark.size.height) / 2))];
    } else {
        NSString *text = initials(title);
        UIFont *font = [UIFont boldSystemFontOfSize:side * 0.38];
        CGSize size = [text sizeWithFont:font];
        [[UIColor whiteColor] set];
        [text drawAtPoint:CGPointMake((side - size.width) / 2, (side - size.height) / 2) withFont:font];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [cache setObject:image forKey:key];
    return image;
}

+ (NSString *)listTime:(NSTimeInterval)unix {
    if (unix <= 0) return @"";
    static NSDateFormatter *timeF, *dayF, *dateF;
    static NSString *code;   // (1.14.0: day names in the app's language)
    if (!timeF || ![code isEqual:[RGLang current]]) {
        code = [RGLang current];
        timeF = [[NSDateFormatter alloc] init];
        timeF.timeStyle = NSDateFormatterShortStyle;
        timeF.dateStyle = NSDateFormatterNoStyle;
        dayF = [[NSDateFormatter alloc] init];
        dayF.locale = [RGLang locale];
        dayF.dateFormat = @"EEE";
        dateF = [[NSDateFormatter alloc] init];
        dateF.dateFormat = @"dd.MM.yy";
    }
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:unix];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDate *today = nil;
    [cal rangeOfUnit:NSDayCalendarUnit startDate:&today interval:NULL forDate:[NSDate date]];
    NSTimeInterval ago = [today timeIntervalSinceDate:date];
    if (ago <= 0) return [timeF stringFromDate:date];
    if (ago < 6 * 86400) return [dayF stringFromDate:date];
    return [dateF stringFromDate:date];
}

+ (UIImage *)badgeImageWithColor:(UIColor *)color {
    CGFloat side = 20;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    [color setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, side, side));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:10 topCapHeight:10]; // (no tiling: see RGFormat.h)
}

+ (NSString *)shortDate:(NSTimeInterval)unix {
    // (Per thread, like timeOfDay: rows are measured in the background.)
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSDateFormatter *f = local[@"RGShortDate"];
    if (!f) {
        f = [[NSDateFormatter alloc] init];
        f.dateFormat = @"dd.MM.yy";
        local[@"RGShortDate"] = f;
    }
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:unix]];
}

+ (NSString *)mediumDate:(NSTimeInterval)unix {
    // Month and day in the app's language (the year too when it isn't
    // this one), then Telegram's "%@ at %@" with the time: "Dec 14 at
    // 11:01", "12月25日 11:29 AM". One formatter per thread and language.
    NSString *code = [RGLang current] ?: @"";
    BOOL thisYear = [RGFormat yearOf:unix] == [RGFormat yearOf:[[NSDate date] timeIntervalSince1970]];
    NSString *key = [NSString stringWithFormat:@"RGMediumDate-%@-%d", code, thisYear];
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSDateFormatter *f = local[key];
    if (!f) {
        f = [[NSDateFormatter alloc] init];
        f.locale = [RGLang locale];
        f.dateFormat = [NSDateFormatter dateFormatFromTemplate:thisYear ? @"MMMd" : @"MMMdy" options:0 locale:f.locale];
        local[key] = f;
    }
    NSString *day = [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:unix]];
    return [NSString stringWithFormat:RGL(@"%@ at %@"), day, [self timeOfDay:unix]];
}

// The local year (dayNumber is yyyymmdd).
+ (NSInteger)yearOf:(NSTimeInterval)unix {
    return [self dayNumber:unix] / 10000;
}

+ (NSString *)viewCount:(long long)n {
    if (n < 1000) return [NSString stringWithFormat:@"%lld", n];
    double v = n < 1000000 ? n / 1000.0 : n / 1000000.0;
    NSString *unit = n < 1000000 ? @"K" : @"M";
    if (v < 10) return [NSString stringWithFormat:@"%.1f%@", floor(v * 10) / 10, unit];
    return [NSString stringWithFormat:@"%lld%@", (long long)floor(v), unit];
}

+ (NSString *)timeOfDay:(NSTimeInterval)unix {
    // One formatter per thread: messages are measured in the background
    // too (0.5.6), and iOS 6's NSDateFormatter isn't thread-safe.
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSDateFormatter *f = local[@"RGTimeOfDay"];
    if (!f) {
        f = [[NSDateFormatter alloc] init];
        f.timeStyle = NSDateFormatterShortStyle;
        f.dateStyle = NSDateFormatterNoStyle;
        local[@"RGTimeOfDay"] = f;
    }
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:unix]];
}

// (1.22.2) Asked for every message of every list shown: plain arithmetic
// on the local time (the zone's offset at that moment, so daylight saving
// counts) instead of NSCalendar, which took most of building a chat's rows
// on the 4S. yyyymmdd on the Gregorian calendar (only compared, and its
// year with the year's).
+ (NSInteger)dayNumber:(NSTimeInterval)unix {
    long long t = (long long)floor(unix);
    t += [[NSTimeZone defaultTimeZone] secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:unix]];
    long long z = (t >= 0 ? t / 86400 : (t - 86399) / 86400) + 719468;   // days from 0000-03-01
    long long era = (z >= 0 ? z : z - 146096) / 146097;
    long long doe = z - era * 146097;
    long long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    long long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    long long mp = (5 * doy + 2) / 153;
    long long d = doy - (153 * mp + 2) / 5 + 1;
    long long m = mp < 10 ? mp + 3 : mp - 9;
    long long y = yoe + era * 400 + (m <= 2 ? 1 : 0);
    return (NSInteger)(y * 10000 + m * 100 + d);
}

+ (NSString *)dayLabel:(NSTimeInterval)unix {
    // (Made on any thread: rows are measured in the background.)
    NSMutableDictionary *local = [NSThread currentThread].threadDictionary;
    NSString *code = [RGLang current];
    if (![local[@"RGDayCode"] isEqual:code]) {
        NSLocale *locale = [RGLang locale];
        NSDateFormatter *a = [[NSDateFormatter alloc] init], *b = [[NSDateFormatter alloc] init];
        a.locale = locale;
        b.locale = locale;
        a.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMM" options:0 locale:locale];
        b.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMMyyyy" options:0 locale:locale];
        local[@"RGDayThis"] = a;
        local[@"RGDayOther"] = b;
        local[@"RGDayCode"] = code;
    }
    NSDateFormatter *thisYear = local[@"RGDayThis"], *otherYear = local[@"RGDayOther"];
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSInteger day = [self dayNumber:unix], today = [self dayNumber:now];
    // (1.22.2) Each day's label is made once (a channel has a line per
    // post), until the day or the language changes.
    NSMutableDictionary *labels = local[@"RGDayLabels"];
    if (!labels || ![labels[@"today"] isEqual:@(today)] || ![labels[@"code"] isEqual:code]) {
        labels = [@{ @"today": @(today), @"code": code ?: @"" } mutableCopy];
        local[@"RGDayLabels"] = labels;
    }
    NSString *had = labels[@(day)];
    if (had) return had;
    NSString *label;
    if (day == today) label = RGL(@"Today");
    else if (day == [self dayNumber:now - 86400]) label = RGL(@"Yesterday");
    else {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:unix];
        label = day / 10000 == today / 10000 ? [thisYear stringFromDate:date] : [otherYear stringFromDate:date];
    }
    if (label) labels[@(day)] = label;
    return label;
}

// Read ticks like the website's (and Telegram's): each an "L" of 1.5 pt
// lines, 3 x 7 inside, turned 45°; the second 4 pt right of the first.
// 11 x 10 pt for one, 15 x 10 for two (the CSS .ticks box).
+ (UIImage *)ticksImage:(BOOL)read color:(UIColor *)color {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%d%@", read, color];
    if (cache[key]) return cache[key];
    CGSize size = CGSizeMake(read ? 15 : 11, 10);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [color setStroke];
    CGFloat lefts[2] = { 3, 7 };
    for (int i = 0; i < (read ? 2 : 1); i++) {
        // The CSS box: 3 x 7 plus the 1.5 borders, turned about its center.
        CGFloat w = 4.5f, h = 8.5f, lw = 1.5f;
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, lefts[i] + w / 2, h / 2);
        CGContextRotateCTM(c, (CGFloat)M_PI_4);
        CGContextTranslateCTM(c, -w / 2, -h / 2);
        CGContextSetLineWidth(c, lw);
        CGContextSetLineJoin(c, kCGLineJoinMiter);
        CGContextSetLineCap(c, kCGLineCapButt);
        CGContextMoveToPoint(c, 0, h - lw / 2);
        CGContextAddLineToPoint(c, w - lw / 2, h - lw / 2);
        CGContextAddLineToPoint(c, w - lw / 2, 0);
        CGContextStrokePath(c);
        CGContextRestoreGState(c);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    cache[key] = image;
    return image;
}

#pragma mark - the iOS 6 look (0.2.0)

+ (UIColor *)hex:(unsigned)c {
    c = RGTinted(c);   // (1.19.1: the app color)
    return [UIColor colorWithRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1];
}

// A rounded rect with its own radius per corner.
static UIBezierPath *cornerPath(CGRect r, CGFloat tl, CGFloat tr, CGFloat br, CGFloat bl) {
    UIBezierPath *p = [UIBezierPath bezierPath];
    CGFloat x0 = CGRectGetMinX(r), y0 = CGRectGetMinY(r), x1 = CGRectGetMaxX(r), y1 = CGRectGetMaxY(r);
    [p moveToPoint:CGPointMake(x0 + tl, y0)];
    [p addLineToPoint:CGPointMake(x1 - tr, y0)];
    if (tr) [p addArcWithCenter:CGPointMake(x1 - tr, y0 + tr) radius:tr startAngle:-M_PI_2 endAngle:0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x1, y1 - br)];
    if (br) [p addArcWithCenter:CGPointMake(x1 - br, y1 - br) radius:br startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(x0 + bl, y1)];
    if (bl) [p addArcWithCenter:CGPointMake(x0 + bl, y1 - bl) radius:bl startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [p addLineToPoint:CGPointMake(x0, y0 + tl)];
    if (tl) [p addArcWithCenter:CGPointMake(x0 + tl, y0 + tl) radius:tl startAngle:M_PI endAngle:3 * M_PI_2 clockwise:YES];
    [p closePath];
    return p;
}

// A vertical band from y0 to y1 of white (white = 1) or black, its alpha
// going from a0 to a1 (the glossy bubbles, 1.18.3).
static void glossBand(CGContextRef ctx, CGFloat y0, CGFloat y1, CGFloat white, CGFloat a0, CGFloat a1) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat c[8] = { white, white, white, a0, white, white, white, a1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, c, NULL, 2);
    CGContextDrawLinearGradient(ctx, g, CGPointMake(0, y0), CGPointMake(0, y1), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
}

+ (UIImage *)bubbleImageOut:(BOOL)out first:(BOOL)first last:(BOOL)last {
    return [self bubbleImageOut:out first:first last:last round:NO];
}

// round: a group's last bubble without a tail (a photo): its bottom corner
// on the sender's side is round (16) instead of square.
+ (UIImage *)bubbleImageOut:(BOOL)out first:(BOOL)first last:(BOOL)last round:(BOOL)round {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%d%d%d%d%d%d%@", out, first, last, round, RGThemeIndex, [RGTheme glossyBubbles], [RGAppearance ident]];
    if (cache[key]) return cache[key];
    // (1.19.0: the chosen corners; the picture is just big enough for them,
    // its middle row and column stretched)
    CGFloat near = [RGAppearance nearRadius], far = [RGAppearance radius];
    CGFloat w = 2 * far + 8, h = 2 * far + 1;
    CGFloat top = first ? far : near, bottom = round ? far : (last ? 0 : near);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0);
    CGRect body = CGRectMake(0, 0, w, h - 1);
    UIBezierPath *edge = out ? cornerPath(CGRectOffset(body, 0, 1), far, top, bottom, far) : cornerPath(CGRectOffset(body, 0, 1), top, far, far, bottom);
    UIBezierPath *fill = out ? cornerPath(body, far, top, bottom, far) : cornerPath(body, top, far, far, bottom);
    // The website's 1 px bottom border: rgba(0, 0, 0, 0.14) (out: a green one).
    [[UIColor colorWithWhite:0 alpha:[RGTheme dark] ? 0.4 : out ? 0.12 : 0.14] setFill];
    [edge fill];
    [RGSide(out, RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36) setFill];
    [fill fill];
    if ([RGTheme glossyBubbles]) {
        // (1.18.3) iOS 6's Messages look: a highlight in the top cap and a
        // shade in the bottom one; the stretched row between (y 16) stays
        // the plain color, so tall bubbles don't streak.
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGContextSaveGState(ctx);
        [fill addClip];
        glossBand(ctx, 0, far - 1, 1, [RGTheme dark] ? 0.1 : 0.6, 0);
        glossBand(ctx, h - far, h - 1, 0, 0, [RGTheme dark] ? 0.14 : 0.07);
        CGContextRestoreGState(ctx);
    }
    UIImage *image = [UIGraphicsGetImageFromCurrentImageContext() stretchableImageWithLeftCapWidth:(NSInteger)far + 1 topCapHeight:(NSInteger)far];
    UIGraphicsEndImageContext();
    cache[key] = image;
    return image;
}

+ (UIImage *)tailImageOut:(BOOL)out {
    static UIImage *tails[RGThemeSlots][2][2];   // [theme][out][glossy]
    static NSString *madeIn;          // (1.19.0: the look they're made in)
    if (![madeIn isEqualToString:[RGAppearance ident]]) {
        for (int i = 0; i < RGThemeSlots * 4; i++) tails[i / 4][(i / 2) % 2][i % 2] = nil;   // (ARC lets them go)
        madeIn = [RGAppearance ident];
    }
    BOOL gloss = [RGTheme glossyBubbles];
    UIImage *have = tails[RGThemeIndex][out ? 1 : 0][gloss ? 1 : 0];
    if (have) return have;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(7, 12), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    if (out) { // M0 0V12H7C4 11.4 1 9 0 3Z
        [p moveToPoint:CGPointMake(0, 0)]; [p addLineToPoint:CGPointMake(0, 12)]; [p addLineToPoint:CGPointMake(7, 12)];
        [p addCurveToPoint:CGPointMake(0, 3) controlPoint1:CGPointMake(4, 11.4) controlPoint2:CGPointMake(1, 9)];
    } else {   // M7 0V12H0C3 11.4 6 9 7 3Z
        [p moveToPoint:CGPointMake(7, 0)]; [p addLineToPoint:CGPointMake(7, 12)]; [p addLineToPoint:CGPointMake(0, 12)];
        [p addCurveToPoint:CGPointMake(7, 3) controlPoint1:CGPointMake(3, 11.4) controlPoint2:CGPointMake(6, 9)];
    }
    [p closePath];
    [RGSide(out, RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36) setFill];
    [p fill];
    if (gloss) {   // (the bubble's bottom shade, which the tail continues)
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        CGContextSaveGState(ctx);
        [p addClip];
        CGFloat lo = [RGTheme dark] ? 0.14 : 0.07;
        glossBand(ctx, 0, 12, 0, lo * 3 / 15, lo);
        CGContextRestoreGState(ctx);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    tails[RGThemeIndex][out ? 1 : 0][gloss ? 1 : 0] = image;
    return image;
}

static void drawGradient(CGContextRef c, CGRect r, NSArray *colors, const CGFloat *stops) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    NSMutableArray *cg = [NSMutableArray array];
    for (UIColor *color in colors) [cg addObject:(__bridge id)color.CGColor];
    CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)cg, stops);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, CGRectGetMinY(r)), CGPointMake(0, CGRectGetMaxY(r)), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
}

+ (UIImage *)navBarImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 44), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    const CGFloat stops[] = { 0, 0.5, 0.51, 1 };
    // Dark (0.6.2): the website's .dark #header.
    BOOL dark = [RGTheme dark];
    drawGradient(c, CGRectMake(0, 0, 1, 43), dark ? @[[self hex:0x34414f], [self hex:0x263240], [self hex:0x202b37], [self hex:0x1b242e]]
        : @[[self hex:0x6a9dd6], [self hex:0x4a7fbb], [self hex:0x3f72ad], [self hex:0x3a6aa3]], stops);
    [[UIColor colorWithWhite:1 alpha:dark ? 0.12 : 0.35] setFill];
    UIRectFillUsingBlendMode(CGRectMake(0, 0, 1, 1), kCGBlendModeNormal);
    [(dark ? [self hex:0x0b0f14] : [self hex:0x2a5384]) setFill];
    UIRectFill(CGRectMake(0, 43, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:0 topCapHeight:0];
}

+ (UIImage *)sendButtonImage {
    return [self roundButtonWith:@"send"];
}

+ (UIImage *)roundButtonWith:(NSString *)icon {
    CGFloat side = 34;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = CGRectMake(0, 0, side, side);
    CGContextSaveGState(c);
    CGContextAddEllipseInRect(c, r);
    CGContextClip(c);
    const CGFloat stops[] = { 0, 1 };
    drawGradient(c, r, @[[self hex:0x64a8ea], [self hex:0x3a84cf]], stops);
    // inset 0 1px 0 rgba(255,255,255,0.3)
    [[UIColor colorWithWhite:1 alpha:0.3] setStroke];
    CGContextSetLineWidth(c, 1);
    CGContextStrokeEllipseInRect(c, CGRectMake(0.5, 1.5, side - 1, side - 1));
    CGContextRestoreGState(c);
    [[self hex:0x2f6fae] setStroke];
    CGContextSetLineWidth(c, 1);
    CGContextStrokeEllipseInRect(c, CGRectInset(r, 0.5, 0.5));
    // The plane, 18 pt, a little right of center (it points right).
    UIImage *plane = [self icon:icon side:18 color:[UIColor whiteColor]];
    [plane drawAtPoint:CGPointMake((side - 18) / 2 + ([icon isEqualToString:@"send"] ? 1 : 0), (side - 18) / 2)];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIImage *)icon:(NSString *)name side:(CGFloat)side color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [color setFill];
    [color setStroke];
    if ([name isEqualToString:@"send"]) {
        // viewBox 24: M2.5 20.6 22 12 2.5 3.4 2.5 10.2 15.5 12 2.5 13.8z
        CGContextScaleCTM(c, side / 24, side / 24);
        CGFloat pts[] = { 2.5, 20.6, 22, 12, 2.5, 3.4, 2.5, 10.2, 15.5, 12, 2.5, 13.8 };
        CGContextMoveToPoint(c, pts[0], pts[1]);
        for (int i = 2; i < 12; i += 2) CGContextAddLineToPoint(c, pts[i], pts[i + 1]);
        CGContextClosePath(c);
        CGContextFillPath(c);
    } else if ([name isEqualToString:@"menu"]) {
        // 1.22.3, viewBox 24: a bot's menu, three rounded lines (Telegram's)
        CGContextScaleCTM(c, side / 24, side / 24);
        for (int i = 0; i < 3; i++) [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4, 5.5f + i * 5.5f, 16, 2.2f) cornerRadius:1.1f] fill];
    } else if ([name isEqualToString:@"mic"]) {
        // 1.12.0, viewBox 24: a capsule, its stand (stroke 1.8)
        CGContextScaleCTM(c, side / 24, side / 24);
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(8.5, 2.5, 7, 12.5) cornerRadius:3.5] fill];
        CGContextSetLineWidth(c, 1.8);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextAddArc(c, 12, 11, 6, M_PI, 0, 1);
        CGContextMoveToPoint(c, 12, 17); CGContextAddLineToPoint(c, 12, 21);
        CGContextMoveToPoint(c, 8.5, 21); CGContextAddLineToPoint(c, 15.5, 21);
        CGContextStrokePath(c);
    } else if ([name isEqualToString:@"camcorder"]) {
        // 1.12.0, viewBox 24: a video message, like Telegram's: a rounded
        // square with a small circle in it (strokes 1.9)
        CGContextScaleCTM(c, side / 24, side / 24);
        UIBezierPath *box = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1.5, 1.5, 21, 21) cornerRadius:6.5];
        box.lineWidth = 1.9;
        [box stroke];
        UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(7.5, 7.5, 9, 9)];
        dot.lineWidth = 1.9;
        [dot stroke];
    } else if ([name isEqualToString:@"check"]) {
        // viewBox 24, stroke 3, round: M4.5 12.5l5 5L19.5 7
        CGContextScaleCTM(c, side / 24, side / 24);
        CGContextSetLineWidth(c, 3);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextMoveToPoint(c, 4.5, 12.5); CGContextAddLineToPoint(c, 9.5, 17.5); CGContextAddLineToPoint(c, 19.5, 7);
        CGContextStrokePath(c);
    } else if ([name isEqualToString:@"mute"]) {
        // viewBox 16: M2 5.5h2.6L8 2.5v11L4.6 10.5H2z, and an X (stroke 1.5)
        CGContextScaleCTM(c, side / 16, side / 16);
        CGContextMoveToPoint(c, 2, 5.5); CGContextAddLineToPoint(c, 4.6, 5.5); CGContextAddLineToPoint(c, 8, 2.5);
        CGContextAddLineToPoint(c, 8, 13.5); CGContextAddLineToPoint(c, 4.6, 10.5); CGContextAddLineToPoint(c, 2, 10.5);
        CGContextClosePath(c);
        CGContextFillPath(c);
        CGContextSetLineWidth(c, 1.5);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextMoveToPoint(c, 10.5, 6); CGContextAddLineToPoint(c, 14.5, 10);
        CGContextMoveToPoint(c, 14.5, 6); CGContextAddLineToPoint(c, 10.5, 10);
        CGContextStrokePath(c);
    } else if ([name isEqualToString:@"download"]) {
        // viewBox 24, stroke 2.4, round: M12 4.5v12 M6.5 11l5.5 5.5 5.5-5.5 M6 20h12
        CGContextScaleCTM(c, side / 24, side / 24);
        CGContextSetLineWidth(c, 2.4);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        CGContextMoveToPoint(c, 12, 4.5); CGContextAddLineToPoint(c, 12, 16.5);
        CGContextMoveToPoint(c, 6.5, 11); CGContextAddLineToPoint(c, 12, 16.5); CGContextAddLineToPoint(c, 17.5, 11);
        CGContextMoveToPoint(c, 6, 20); CGContextAddLineToPoint(c, 18, 20);
        CGContextStrokePath(c);
    } else if ([name isEqualToString:@"bookmark"]) {
        // (1.17.0: wider, with rounded top corners, like Telegram's)
        CGContextScaleCTM(c, side / 24, side / 24);
        CGContextMoveToPoint(c, 4, 21.5);
        CGContextAddLineToPoint(c, 4, 4.5);
        CGContextAddArcToPoint(c, 4, 2.5, 6, 2.5, 2);
        CGContextAddLineToPoint(c, 18, 2.5);
        CGContextAddArcToPoint(c, 20, 2.5, 20, 4.5, 2);
        CGContextAddLineToPoint(c, 20, 21.5);
        CGContextAddLineToPoint(c, 12, 15.5);
        CGContextClosePath(c);
        CGContextFillPath(c);
    } else if ([name isEqualToString:@"replies"]) {
        // (1.17.0) An arrowhead pointing left at the top, its shaft
        // curving down to the bottom right.
        CGContextScaleCTM(c, side / 24, side / 24);
        CGContextSetLineWidth(c, 2.6);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineJoin(c, kCGLineJoinRound);
        [color setStroke];
        CGContextMoveToPoint(c, 9.5, 3.5);
        CGContextAddLineToPoint(c, 3.5, 9.5);
        CGContextAddLineToPoint(c, 9.5, 15.5);
        CGContextStrokePath(c);
        CGContextMoveToPoint(c, 4, 9.5);
        CGContextAddLineToPoint(c, 13, 9.5);
        CGContextAddCurveToPoint(c, 17.5, 9.5, 20.5, 12.5, 20.5, 17);
        CGContextAddLineToPoint(c, 20.5, 20.5);
        CGContextStrokePath(c);
    } else if ([name isEqualToString:@"pin"]) {
        CGContextScaleCTM(c, side / 16, side / 16);
        CGFloat pts[] = { 10.6, 1.4, 14.6, 5.4, 13.2, 6.1, 10.9, 8.4, 11.3, 11.6, 10.3, 12.6, 7.5, 9.8, 3.2, 14.1,
            1.9, 14.1, 1.9, 12.8, 6.2, 8.5, 3.4, 5.7, 4.4, 4.7, 7.6, 5.1, 9.9, 2.8 };
        CGContextMoveToPoint(c, pts[0], pts[1]);
        for (int i = 2; i < 30; i += 2) CGContextAddLineToPoint(c, pts[i], pts[i + 1]);
        CGContextClosePath(c);
        CGContextFillPath(c);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// A video tile's mark (the website's): a 34 pt dark circle with a white
// triangle, 13 x 16.
+ (UIImage *)videoMarkImage {
    static UIImage *image;
    if (image) return image;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(34, 34), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor colorWithWhite:0 alpha:0.45] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(0, 0, 34, 34));
    [[UIColor whiteColor] setFill];
    CGContextMoveToPoint(c, 13, 9); CGContextAddLineToPoint(c, 26, 17); CGContextAddLineToPoint(c, 13, 25);
    CGContextClosePath(c);
    CGContextFillPath(c);
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

#pragma mark - Select's buttons (1.15.0, shared since 1.16.1)

// The website's compose bar (also the select bars).
+ (UIImage *)composeBarImage:(CGFloat)kBarHeight {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, kBarHeight), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    // The website's compose bar: #f7f7f8 -> #dfe2e6 (dark: #26303a -> #1b2128).
    BOOL dark = [RGTheme dark];
    CGFloat light[] = { 0xf7 / 255.0, 0xf7 / 255.0, 0xf8 / 255.0, 1, 0xdf / 255.0, 0xe2 / 255.0, 0xe6 / 255.0, 1 };
    CGFloat night[] = { 0x26 / 255.0, 0x30 / 255.0, 0x3a / 255.0, 1, 0x1b / 255.0, 0x21 / 255.0, 0x28 / 255.0, 1 };
    CGFloat *comps = dark ? night : light;
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, kBarHeight), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    [(dark ? RGColor(0, 0x0b0f14) : [UIColor colorWithWhite:0.62 alpha:1]) setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:0 topCapHeight:0]; // (no tiling: see RGFormat.h)
}

+ (UIButton *)selectBarButton:(NSString *)title icon:(NSString *)icon right:(BOOL)right {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.6;
    [b setTitle:title forState:UIControlStateNormal];
    UIColor *on = RGColor(0x2a74c4, 0x8fc1f2), *down = RGColor(0x1d5c99, 0x3a5878), *off = RGColor(0xb8bfc6, 0x4d5864);
    [b setTitleColor:on forState:UIControlStateNormal];
    [b setTitleColor:down forState:UIControlStateHighlighted];
    [b setTitleColor:off forState:UIControlStateDisabled];
    [b setImage:[self selectIcon:icon color:on] forState:UIControlStateNormal];
    [b setImage:[self selectIcon:icon color:down] forState:UIControlStateHighlighted];
    [b setImage:[self selectIcon:icon color:off] forState:UIControlStateDisabled];
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    if (right) {
        // (The arrow after the word: picture and title change places.)
        CGFloat tw = ceilf([title sizeWithFont:b.titleLabel.font].width), iw = 24, gap = 6;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
        b.titleEdgeInsets = UIEdgeInsetsMake(0, -iw - gap, 0, iw + gap);
        b.imageEdgeInsets = UIEdgeInsetsMake(0, tw, 0, -tw);
    } else {
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
    }
    return b;
}

// Drawn icons (no artwork of others'): close ✕, save (a tray with an
// arrow down), delete (a bin), reply / forward (curved arrows).
+ (UIImage *)selectIcon:(NSString *)kind color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    if ([kind isEqual:@"close"]) {
        [p moveToPoint:CGPointMake(6, 6)]; [p addLineToPoint:CGPointMake(18, 18)];
        [p moveToPoint:CGPointMake(18, 6)]; [p addLineToPoint:CGPointMake(6, 18)];
        p.lineWidth = 2.4;
    } else if ([kind isEqual:@"save"]) {
        [p moveToPoint:CGPointMake(12, 3)]; [p addLineToPoint:CGPointMake(12, 15)];
        [p moveToPoint:CGPointMake(7, 10)]; [p addLineToPoint:CGPointMake(12, 15)]; [p addLineToPoint:CGPointMake(17, 10)];
        [p moveToPoint:CGPointMake(4, 14)]; [p addLineToPoint:CGPointMake(4, 20)]; [p addLineToPoint:CGPointMake(20, 20)]; [p addLineToPoint:CGPointMake(20, 14)];
    } else if ([kind isEqual:@"delete"]) {
        [p moveToPoint:CGPointMake(4, 6.5)]; [p addLineToPoint:CGPointMake(20, 6.5)];
        [p moveToPoint:CGPointMake(9.5, 6.5)]; [p addLineToPoint:CGPointMake(9.5, 3.5)]; [p addLineToPoint:CGPointMake(14.5, 3.5)]; [p addLineToPoint:CGPointMake(14.5, 6.5)];
        [p moveToPoint:CGPointMake(6, 6.5)]; [p addLineToPoint:CGPointMake(7, 20.5)]; [p addLineToPoint:CGPointMake(17, 20.5)]; [p addLineToPoint:CGPointMake(18, 6.5)];
        [p moveToPoint:CGPointMake(10, 10)]; [p addLineToPoint:CGPointMake(10.3, 17)];
        [p moveToPoint:CGPointMake(14, 10)]; [p addLineToPoint:CGPointMake(13.7, 17)];
    } else if ([kind isEqual:@"eye"]) {
        // (1.16.1: Show in Chat) an eye with soft corners, the pupil with
        // room around it
        [p moveToPoint:CGPointMake(2.5, 12)];
        [p addCurveToPoint:CGPointMake(12, 5) controlPoint1:CGPointMake(4.5, 8.5) controlPoint2:CGPointMake(8, 5)];
        [p addCurveToPoint:CGPointMake(21.5, 12) controlPoint1:CGPointMake(16, 5) controlPoint2:CGPointMake(19.5, 8.5)];
        [p addCurveToPoint:CGPointMake(12, 19) controlPoint1:CGPointMake(19.5, 15.5) controlPoint2:CGPointMake(16, 19)];
        [p addCurveToPoint:CGPointMake(2.5, 12) controlPoint1:CGPointMake(8, 19) controlPoint2:CGPointMake(4.5, 15.5)];
        [p closePath];
        [p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9.75, 9.75, 4.5, 4.5)]];
    } else if ([kind isEqual:@"arrow"]) {
        // (1.16.1: Forward in the media list) a straight arrow →
        [p moveToPoint:CGPointMake(3, 12)]; [p addLineToPoint:CGPointMake(20, 12)];
        [p moveToPoint:CGPointMake(14, 6)]; [p addLineToPoint:CGPointMake(20, 12)]; [p addLineToPoint:CGPointMake(14, 18)];
    } else {
        // (1.17.0) The Replies picture's arrow (icon "replies"): reply
        // points up and left, forward is its mirror.
        BOOL fwd = [kind isEqual:@"forward"];
        CGFloat (^X)(CGFloat) = ^CGFloat(CGFloat x) { return fwd ? 24 - x : x; };
        p.lineWidth = 2.2;
        [p moveToPoint:CGPointMake(X(9.5), 3.5)]; [p addLineToPoint:CGPointMake(X(3.5), 9.5)]; [p addLineToPoint:CGPointMake(X(9.5), 15.5)];
        [p moveToPoint:CGPointMake(X(4), 9.5)]; [p addLineToPoint:CGPointMake(X(13), 9.5)];
        [p addCurveToPoint:CGPointMake(X(20.5), 17) controlPoint1:CGPointMake(X(17.5), 9.5) controlPoint2:CGPointMake(X(20.5), 12.5)];
        [p addLineToPoint:CGPointMake(X(20.5), 20.5)];
    }
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@end
