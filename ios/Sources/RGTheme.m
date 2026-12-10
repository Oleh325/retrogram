#import "RGTheme.h"

static NSString * const RGDarkKey = @"RGDark";
static NSString * const RGAutoKey = @"RGAutoDownload";
static NSString * const RGSmallEmojiKey = @"RGSmallEmoji";
static BOOL dark, autoDownload, smallEmoji, loaded;

static void load(void) {
    if (loaded) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    dark = [d boolForKey:RGDarkKey];
    autoDownload = [d boolForKey:RGAutoKey];
    smallEmoji = [d boolForKey:RGSmallEmojiKey];
    loaded = YES;
}

@implementation RGTheme

+ (BOOL)dark { load(); return dark; }

+ (void)setDark:(BOOL)on {
    load();
    dark = on;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:RGDarkKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)autoDownload { load(); return autoDownload; }

+ (void)setAutoDownload:(BOOL)on {
    load();
    autoDownload = on;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:RGAutoKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)smallEmoji { load(); return smallEmoji; }

+ (void)setSmallEmoji:(BOOL)on {
    load();
    smallEmoji = on;
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:RGSmallEmojiKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end

UIColor *RGColor(unsigned light, unsigned darkColor) {
    static NSMutableDictionary *colors;
    unsigned c = [RGTheme dark] ? darkColor : light;
    @synchronized ([RGTheme class]) {
        if (!colors) colors = [NSMutableDictionary dictionary];
        UIColor *have = colors[@(c)];
        if (have) return have;
        UIColor *color = [UIColor colorWithRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1];
        colors[@(c)] = color;
        return color;
    }
}

void RGStyleGroupedTable(UITableView *table) {
    if (![RGTheme dark]) return;
    table.backgroundView = nil;
    table.backgroundColor = RGColor(0, 0x12171d);
    table.separatorColor = RGColor(0, 0x0b0f14);
    // (Grouped tables are "etched" by default: a white line under each
    // group, which shows as a white edge on dark.)
    table.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
}

void RGStyleGroupedCell(UITableViewCell *cell) {
    if (![RGTheme dark]) return;
    cell.backgroundColor = RGColor(0, 0x1b2128);
    cell.textLabel.backgroundColor = cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    if (cell.textLabel.textColor != RGColor(0, 0xff6b6b) && cell.textLabel.textColor != RGColor(0, 0x6fb0f0))
        cell.textLabel.textColor = RGColor(0, 0xe8eaed);
    cell.detailTextLabel.textColor = RGColor(0, 0x8b96a2);
}

void RGStyleGroupedTitle(UIView *view) {
    if (![RGTheme dark] || ![view isKindOfClass:[UITableViewHeaderFooterView class]]) return;
    UILabel *l = ((UITableViewHeaderFooterView *)view).textLabel;
    l.textColor = RGColor(0, 0x8b96a2);
    l.shadowColor = [UIColor clearColor];
}

void RGStyleField(UITextField *field) {
    field.textColor = RGColor(0x000000, 0xe8eaed);
    if ([RGTheme dark]) field.keyboardAppearance = UIKeyboardAppearanceAlert;
}

UIImage *RGDarkFieldImage(CGFloat height) {
    CGFloat r = floorf(height / 2);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(2 * r + 1, height), NO, 0);
    UIBezierPath *edge = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, 2 * r, height - 1) cornerRadius:r - 0.5f];
    [RGColor(0, 0x12171d) setFill];
    [edge fill];
    [RGColor(0, 0x3a444f) setStroke];
    [edge stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:(NSInteger)r topCapHeight:(NSInteger)r];
}

UIImage *RGBlankCircle(CGFloat side, UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    [color setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, side, side));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static UIFont *groupFont(BOOL header) {
    return header ? [UIFont boldSystemFontOfSize:17] : [UIFont systemFontOfSize:15];
}

static CGFloat groupTextHeight(NSString *text, BOOL header) {
    return ceilf([text sizeWithFont:groupFont(header) constrainedToSize:CGSizeMake(282, 1000) lineBreakMode:NSLineBreakByWordWrapping].height);
}

CGFloat RGGroupTitleHeight(NSString *text, BOOL header) {
    if (!text.length) return 10;
    return groupTextHeight(text, header) + (header ? 17 : 18);
}

UIView *RGGroupTitleView(NSString *text, BOOL header, UILabel **labelOut) {
    if (!text.length) return nil;
    CGFloat h = groupTextHeight(text, header);
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, RGGroupTitleHeight(text, header))];
    v.backgroundColor = [UIColor clearColor];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(19, header ? 10 : 6, 282, h)];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.font = groupFont(header);
    l.numberOfLines = 0;
    l.text = text;
    l.textAlignment = header ? NSTextAlignmentLeft : NSTextAlignmentCenter;
    l.backgroundColor = [UIColor clearColor];
    if ([RGTheme dark]) {
        l.textColor = RGColor(0, 0x8b96a2);
    } else {
        l.textColor = RGColor(0x4c566c, 0);
        l.shadowColor = [UIColor whiteColor];
        l.shadowOffset = CGSizeMake(0, 1);
    }
    [v addSubview:l];
    if (labelOut) *labelOut = l;
    return v;
}
