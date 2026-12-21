#import "RGLang.h"
#import "RGTheme.h"
#import "RGTextView.h"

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

+ (BOOL)snowOn { return ![[NSUserDefaults standardUserDefaults] boolForKey:@"RGNoSnow"]; }

+ (void)setSnowOn:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:!on forKey:@"RGNoSnow"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (NSString *)quickReaction {
    NSString *e = [[NSUserDefaults standardUserDefaults] stringForKey:@"RGQuickReaction"];
    return e ?: @"\u2764";
}

+ (void)setQuickReaction:(NSString *)emoji {
    [[NSUserDefaults standardUserDefaults] setObject:emoji ?: @"" forKey:@"RGQuickReaction"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// Telegram's usual free reactions (the server's USUAL_REACTIONS), with
// their pictures' links (the emoji pack's names).
+ (NSArray *)quickReactionChoices {
    NSArray *all = @[@"👍", @"👎", @"\u2764", @"🔥", @"🥰", @"👏", @"😁", @"🤔", @"🤯", @"😱", @"🤬", @"😢", @"🎉", @"🤩", @"🤮", @"💩",
        @"🙏", @"👌", @"🕊", @"🤡", @"🥱", @"🥴", @"😍", @"🐳", @"\u2764\u200d🔥", @"🌚", @"🌭", @"💯", @"🤣", @"\u26a1", @"🍌", @"🏆",
        @"💔", @"🤨", @"😐", @"🍓", @"🍾", @"💋", @"😈", @"😴"];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *e in all) {
        // (Only a picture of the whole emoji: ❤‍🔥 found the plain ❤, 1.12.0.
        // The pack names it with VS16 after the heart: asked that way too.)
        NSString *pic = nil;
        for (NSString *form in @[e, [e stringByReplacingOccurrencesOfString:@"\u2764\u200d" withString:@"\u2764\ufe0f\u200d"]]) {
            NSArray *found = [RGTextView emojiIn:form];
            if (found.count == 1 && [found[0][0] integerValue] == 0 && [found[0][1] integerValue] == (NSInteger)form.length) { pic = found[0][2]; break; }
        }
        if (!pic) {   // (not in the pack: the server's picture by its name)
            NSMutableArray *hex = [NSMutableArray array];
            [e enumerateSubstringsInRange:NSMakeRange(0, e.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *ch, NSRange r, NSRange er, BOOL *stop) {
                for (NSUInteger i = 0; i < ch.length; i++) {
                    unichar u = [ch characterAtIndex:i];
                    uint32_t cp = u;
                    if (u >= 0xD800 && u < 0xDC00 && i + 1 < ch.length) { cp = 0x10000 + ((u - 0xD800) << 10) + ([ch characterAtIndex:i + 1] - 0xDC00); i++; }
                    [hex addObject:[NSString stringWithFormat:@"%x", cp]];
                }
            }];
            pic = [NSString stringWithFormat:@"/emoji/%@.png?v=tg2", [hex componentsJoinedByString:@"-"]];
        }
        [out addObject:@{ @"emoji": e, @"pic": pic }];
    }
    return out;
}

+ (NSArray *)swipeActions {
    return @[@[@"folders", RGL(@"Change Folders")], @[@"pin", RGL(@"Pin")], @[@"read", RGL(@"Read")], @[@"archive", RGL(@"Archive")],
             @[@"mute", RGL(@"Mute")], @[@"delete", RGL(@"Delete")]];
}

+ (NSString *)swipeAction {
    NSString *a = [[NSUserDefaults standardUserDefaults] stringForKey:@"RGSwipeAction"];
    for (NSArray *k in [self swipeActions]) if ([k[0] isEqual:a]) return a;
    return @"folders";
}

+ (void)setSwipeAction:(NSString *)action {
    [[NSUserDefaults standardUserDefaults] setObject:action forKey:@"RGSwipeAction"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)snowNow {
    return [self snowOn] && [self snowSeason];
}

+ (BOOL)snowSeason {
    NSInteger month = [[[NSCalendar currentCalendar] components:NSMonthCalendarUnit fromDate:[NSDate date]] month];
    return month == 12 || month == 1;
}

// (1.16.1: only while Experimental is shown, where the switch now is)
+ (BOOL)unreadFirst {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    return [d boolForKey:@"RGUnreadFirst"] && [d boolForKey:@"RGExperimental"];
}
+ (void)setUnreadFirst:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"RGUnreadFirst"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// (Kept as "no" keys, so a missing one means on.)
+ (BOOL)autoplayGifs { return ![[NSUserDefaults standardUserDefaults] boolForKey:@"RGNoAutoGifs"]; }
+ (void)setAutoplayGifs:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:!on forKey:@"RGNoAutoGifs"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
+ (BOOL)autoplayNotes { return ![[NSUserDefaults standardUserDefaults] boolForKey:@"RGNoAutoNotes"]; }
+ (void)setAutoplayNotes:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:!on forKey:@"RGNoAutoNotes"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (BOOL)glossyBubbles { return [[NSUserDefaults standardUserDefaults] boolForKey:@"RGGlossyBubbles"]; }

+ (void)setGlossyBubbles:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:@"RGGlossyBubbles"];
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

// The website's magnifier (.search-icon): a 2 pt ring, 12 across, and a
// handle, #8a939c, so it matches the browser's (iOS 6's is darker).
static UIImage *searchMagnifier(void) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(15, 15), NO, 0);
    [[UIColor colorWithRed:0x8a / 255.0 green:0x93 / 255.0 blue:0x9c / 255.0 alpha:1] setStroke];
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 10, 10)];
    ring.lineWidth = 2;
    [ring stroke];
    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(9.6, 9.6)];
    [handle addLineToPoint:CGPointMake(13.5, 13.5)];
    handle.lineWidth = 2;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// (1.18.3) The ✕ that clears a search: a #8a939c circle (the magnifier's
// gray) with the cross cut out in the field's dark color. iOS 6's own was
// a pale circle that hardly showed on the dark field.
static UIImage *darkClearImage(void) {
    static UIImage *image;
    if (image) return image;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(19, 19), NO, 0);
    [[UIColor colorWithRed:0x8a / 255.0 green:0x93 / 255.0 blue:0x9c / 255.0 alpha:1] setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(2, 2, 15, 15));
    UIBezierPath *x = [UIBezierPath bezierPath];
    [x moveToPoint:CGPointMake(6.5, 6.5)]; [x addLineToPoint:CGPointMake(12.5, 12.5)];
    [x moveToPoint:CGPointMake(12.5, 6.5)]; [x addLineToPoint:CGPointMake(6.5, 12.5)];
    x.lineWidth = 1.8;
    x.lineCapStyle = kCGLineCapRound;
    [[UIColor colorWithRed:0x12 / 255.0 green:0x17 / 255.0 blue:0x1d / 255.0 alpha:1] setStroke];
    [x stroke];
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@interface UITextField (RGDarkClear)
@end
@implementation UITextField (RGDarkClear)
// Like iOS's own: asks the delegate, empties, and says the text changed.
- (void)rgClearText {
    if ([self.delegate respondsToSelector:@selector(textFieldShouldClear:)] && ![self.delegate textFieldShouldClear:self]) return;
    self.text = @"";
    [self sendActionsForControlEvents:UIControlEventEditingChanged];
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:self];
}
// (Shown only with text in the box, like iOS's.)
- (void)rgShowClear {
    self.rightView.hidden = !self.text.length;
}
@end

void RGDarkClear(UITextField *field) {
    if (![RGTheme dark] || field.clearButtonMode == UITextFieldViewModeNever || field.rightView) return;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, 27, 19);
    [b setImage:darkClearImage() forState:UIControlStateNormal];
    [b addTarget:field action:@selector(rgClearText) forControlEvents:UIControlEventTouchUpInside];
    field.rightView = b;
    field.rightViewMode = field.clearButtonMode;
    field.clearButtonMode = UITextFieldViewModeNever;
    [field addTarget:field action:@selector(rgShowClear) forControlEvents:UIControlEventEditingChanged | UIControlEventEditingDidBegin];
    b.hidden = !field.text.length;
}

// The website's dark search bar (0.6.2): iOS 6 only tints the bar's
// gradient and keeps its field white, so both are drawn, and the field's
// text and keyboard made dark.
void RGStyleSearchBar(UISearchBar *bar) {
    BOOL dark = [RGTheme dark];
    bar.tintColor = dark ? RGColor(0, 0x2a333d) : [UIColor colorWithRed:0.75 green:0.79 blue:0.84 alpha:1];
    [bar setImage:searchMagnifier() forSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal];
    if (!dark) return;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 44), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[] = { 0x2a / 255.0, 0x33 / 255.0, 0x3d / 255.0, 1, 0x1f / 255.0, 0x26 / 255.0, 0x2e / 255.0, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, 43), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    [RGColor(0, 0x0b0f14) setFill];
    UIRectFill(CGRectMake(0, 43, 1, 1));
    UIImage *back = [UIGraphicsGetImageFromCurrentImageContext() stretchableImageWithLeftCapWidth:0 topCapHeight:0];
    UIGraphicsEndImageContext();
    bar.backgroundImage = back;
    [bar setSearchFieldBackgroundImage:RGDarkFieldImage(30) forState:UIControlStateNormal];
    [bar setImage:darkClearImage() forSearchBarIcon:UISearchBarIconClear state:UIControlStateNormal];
    [bar setImage:darkClearImage() forSearchBarIcon:UISearchBarIconClear state:UIControlStateHighlighted];
    for (UIView *v in bar.subviews) {
        if (![v isKindOfClass:[UITextField class]]) continue;
        UITextField *field = (UITextField *)v;
        field.textColor = RGColor(0, 0xe8eaed);
        field.keyboardAppearance = UIKeyboardAppearanceAlert;
    }
}
