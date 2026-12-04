#import "RGFormat.h"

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

+ (UIImage *)avatarForTitle:(NSString *)title colorId:(NSInteger)colorId chatId:(long long)chatId saved:(BOOL)saved side:(CGFloat)side {
    static NSCache *cache = nil;
    if (!cache) cache = [[NSCache alloc] init];
    NSString *key = [NSString stringWithFormat:@"%lld|%ld|%d|%@|%.0f", chatId, (long)colorId, saved, title, side];
    UIImage *cached = [cache objectForKey:key];
    if (cached) return cached;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    UIColor *color = saved ? [UIColor colorWithRed:0.40 green:0.67 blue:0.87 alpha:1] : [self accentColor:colorId chatId:chatId];
    [color setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, side, side));
    NSString *text = saved ? @"★" : initials(title);
    UIFont *font = [UIFont boldSystemFontOfSize:side * 0.38];
    CGSize size = [text sizeWithFont:font];
    [[UIColor whiteColor] set];
    [text drawAtPoint:CGPointMake((side - size.width) / 2, (side - size.height) / 2) withFont:font];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [cache setObject:image forKey:key];
    return image;
}

+ (NSString *)listTime:(NSTimeInterval)unix {
    if (unix <= 0) return @"";
    static NSDateFormatter *timeF, *dayF, *dateF;
    if (!timeF) {
        timeF = [[NSDateFormatter alloc] init];
        timeF.timeStyle = NSDateFormatterShortStyle;
        timeF.dateStyle = NSDateFormatterNoStyle;
        dayF = [[NSDateFormatter alloc] init];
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

+ (NSString *)timeOfDay:(NSTimeInterval)unix {
    static NSDateFormatter *f;
    if (!f) {
        f = [[NSDateFormatter alloc] init];
        f.timeStyle = NSDateFormatterShortStyle;
        f.dateStyle = NSDateFormatterNoStyle;
    }
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:unix]];
}

+ (NSInteger)dayNumber:(NSTimeInterval)unix {
    NSDateComponents *c = [[NSCalendar currentCalendar] components:NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit
        fromDate:[NSDate dateWithTimeIntervalSince1970:unix]];
    return c.year * 10000 + c.month * 100 + c.day;
}

+ (NSString *)dayLabel:(NSTimeInterval)unix {
    static NSDateFormatter *thisYear, *otherYear;
    if (!thisYear) {
        thisYear = [[NSDateFormatter alloc] init];
        thisYear.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMM" options:0 locale:[NSLocale currentLocale]];
        otherYear = [[NSDateFormatter alloc] init];
        otherYear.dateFormat = [NSDateFormatter dateFormatFromTemplate:@"dMMMMyyyy" options:0 locale:[NSLocale currentLocale]];
    }
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSInteger day = [self dayNumber:unix];
    if (day == [self dayNumber:now]) return @"Today";
    if (day == [self dayNumber:now - 86400]) return @"Yesterday";
    NSDate *date = [NSDate dateWithTimeIntervalSince1970:unix];
    return day / 10000 == [self dayNumber:now] / 10000 ? [thisYear stringFromDate:date] : [otherYear stringFromDate:date];
}

+ (UIImage *)bubbleImageWithColor:(UIColor *)color edge:(UIColor *)edge {
    CGFloat side = 32, r = 14;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    [edge setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 1, side, side - 1) cornerRadius:r] fill];
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, side, side - 1) cornerRadius:r] fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:15 topCapHeight:15];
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

@end
