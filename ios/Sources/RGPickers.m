#import "RGLang.h"
#import "RGJSON.h"
#import "RGPickers.h"
#import "RGImages.h"
#import "RGTheme.h"
#import <QuartzCore/QuartzCore.h>

// iOS 6's action sheet look (0.9.8, the user liked it best): a dark,
// half-transparent panel and glossy buttons (white, red for Delete, dark
// for Cancel; blue while pressed). Drawn once, stretchable.
// In the dark theme the white ones are dark gray, and Cancel darker (0.9.8).
typedef enum { RGGlossWhite, RGGlossRed, RGGlossDark, RGGlossPressed, RGGlossRedPressed, RGGlossNight, RGGlossNightCancel } RGGloss;

static RGGloss themed(RGGloss kind) {
    if (![RGTheme dark]) return kind;
    if (kind == RGGlossWhite) return RGGlossNight;
    if (kind == RGGlossDark) return RGGlossNightCancel;
    return kind;
}

static UIImage *glossImage(RGGloss kind) {
    static UIImage *made[7];
    kind = themed(kind);
    if (made[kind]) return made[kind];
    // top, middle (upper half), middle (lower half), bottom
    static const unsigned colors[7][4] = {
        { 0xffffff, 0xf0f0f0, 0xdedede, 0xe8e8e8 },
        { 0xee8080, 0xe05454, 0xcc2222, 0xd63232 },
        { 0x737985, 0x525862, 0x33373f, 0x3b3f47 },
        { 0x6fb2f7, 0x3b8cee, 0x146ae0, 0x2275e6 },
        { 0xb04646, 0x9e2c2c, 0x861414, 0x931c1c },
        { 0x4a5462, 0x37404b, 0x262d36, 0x2c333c },
        { 0x2c323a, 0x20252c, 0x121519, 0x171a1f } };
    CGFloat w = 21, h = 44, r = 7;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    // The outline, then the inside in two gradients (the gloss line between).
    [[UIColor colorWithWhite:0 alpha:0.75] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, w, h) cornerRadius:r] fill];
    CGContextSaveGState(c);
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 1, w - 2, h - 2) cornerRadius:r - 1] addClip];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    for (int half = 0; half < 2; half++) {
        unsigned a = colors[kind][half * 2], b = colors[kind][half * 2 + 1];
        CGFloat comps[8] = { ((a >> 16) & 255) / 255.0, ((a >> 8) & 255) / 255.0, (a & 255) / 255.0, 1,
                             ((b >> 16) & 255) / 255.0, ((b >> 8) & 255) / 255.0, (b & 255) / 255.0, 1 };
        CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
        CGFloat y0 = half ? h / 2 : 1, y1 = half ? h - 1 : h / 2;
        CGContextSaveGState(c);
        CGContextClipToRect(c, CGRectMake(0, y0, w, y1 - y0));
        CGContextDrawLinearGradient(c, g, CGPointMake(0, y0), CGPointMake(0, y1), 0);
        CGContextRestoreGState(c);
        CGGradientRelease(g);
    }
    CGColorSpaceRelease(space);
    // A light line along the top inside.
    [[UIColor colorWithWhite:1 alpha:kind == RGGlossWhite ? 0.9 : kind == RGGlossNight ? 0.18 : 0.35] setFill];
    CGContextFillRect(c, CGRectMake(0, 1, w, 1));
    CGContextRestoreGState(c);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    made[kind] = [image stretchableImageWithLeftCapWidth:10 topCapHeight:21]; // (no tiling: see RGFormat.h)
    return made[kind];
}

// A glossy sheet button; the title's colors and shadow go with its kind.
static UIButton *glossButton(NSString *title, RGGloss kind, CGRect frame) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:19];
    [b setTitle:title forState:UIControlStateNormal];
    [b setBackgroundImage:glossImage(kind) forState:UIControlStateNormal];
    [b setBackgroundImage:glossImage(kind == RGGlossRed ? RGGlossRedPressed : RGGlossPressed) forState:UIControlStateHighlighted];
    BOOL light = themed(kind) == RGGlossWhite;
    [b setTitleColor:light ? [UIColor blackColor] : [UIColor whiteColor] forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateHighlighted];
    [b setTitleShadowColor:light ? [UIColor colorWithWhite:1 alpha:0.8] : [UIColor colorWithWhite:0 alpha:0.5] forState:UIControlStateNormal];
    [b setTitleShadowColor:[UIColor colorWithWhite:0 alpha:0.5] forState:UIControlStateHighlighted];
    b.titleLabel.shadowOffset = light ? CGSizeMake(0, 1) : CGSizeMake(0, -1);
    b.reversesTitleShadowWhenHighlighted = light;
    return b;
}

// The backdrop and the panel, shared by all of them.
@interface RGOverlay : UIView
@property (nonatomic, strong) UIView *rgPanel;
@end

@implementation RGOverlay

- (id)initIn:(UIView *)view panelHeight:(CGFloat)h {
    if ((self = [super initWithFrame:view.bounds])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0];
        UIControl *back = [[UIControl alloc] initWithFrame:self.bounds];
        back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [back addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:back];
        UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, self.bounds.size.height, self.bounds.size.width, h)];
        panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        panel.backgroundColor = [UIColor clearColor];
        // iOS 6's sheet: dark blue-gray, half see-through, lighter at the top.
        CAGradientLayer *g = [CAGradientLayer layer];
        g.frame = panel.bounds;
        g.colors = @[(id)[UIColor colorWithRed:0.29 green:0.32 blue:0.38 alpha:0.88].CGColor,
                     (id)[UIColor colorWithRed:0.09 green:0.11 blue:0.15 alpha:0.88].CGColor];
        g.endPoint = CGPointMake(0.5, MIN(1, 120 / MAX(h, 1)));
        [panel.layer addSublayer:g];
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, panel.bounds.size.width, 1)];
        line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        line.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        [panel addSubview:line];
        UIView *shine = [[UIView alloc] initWithFrame:CGRectMake(0, 1, panel.bounds.size.width, 1)];
        shine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        shine.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
        [panel addSubview:shine];
        [self addSubview:panel];
        self.rgPanel = panel;
        [view addSubview:self];
    }
    return self;
}

- (void)open {
    [UIView animateWithDuration:0.25 animations:^{
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
        CGRect f = self.rgPanel.frame;
        f.origin.y = self.bounds.size.height - f.size.height;
        self.rgPanel.frame = f;
    }];
}

- (void)close {
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.25 animations:^{
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0];
        CGRect f = self.rgPanel.frame;
        f.origin.y = self.bounds.size.height;
        self.rgPanel.frame = f;
    } completion:^(BOOL done) {
        [self removeFromSuperview];
    }];
}

// Cancel at the bottom: the dark glossy button, like iOS 6's.
- (UIButton *)cancelAt:(CGFloat)y {
    UIButton *b = glossButton(RGL(@"Cancel"), RGGlossDark, CGRectMake(20, y, self.rgPanel.bounds.size.width - 40, 44));
    [b addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [self.rgPanel addSubview:b];
    return b;
}

@end

// A reaction's picture in a button (the emoji itself when there's none);
// ours on a light blue circle.
static UIButton *reactionButton(NSDictionary *r, CGRect frame, BOOL chosen, id target, SEL action) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.showsTouchWhenHighlighted = YES;
    if (chosen) {
        // A small circle just around the picture (0.9.8: it filled the
        // whole cell, and the first one stuck out of the row).
        CGFloat d = 34;
        UIView *ring = [[UIView alloc] initWithFrame:CGRectMake(roundf((frame.size.width - d) / 2), roundf((frame.size.height - d) / 2), d, d)];
        ring.backgroundColor = RGColor(0xc7ddf7, 0x34506e);
        ring.layer.cornerRadius = d / 2;
        ring.userInteractionEnabled = NO;
        [b addSubview:ring];
    }
    [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    CGFloat side = 26;
    UIImageView *pic = [[UIImageView alloc] initWithFrame:CGRectMake(roundf((frame.size.width - side) / 2), roundf((frame.size.height - side) / 2), side, side)];
    pic.contentMode = UIViewContentModeScaleAspectFit;
    pic.userInteractionEnabled = NO;
    [b addSubview:pic];
    NSString *url = RGStrOrNil(r[@"pic"]);
    NSString *emoji = RGStr(r[@"emoji"]);
    __weak UIImageView *weakPic = pic;
    __weak UIButton *weakButton = b;
    [RGImages full:url done:^(UIImage *image) {
        if (image) { weakPic.image = image; return; }
        [weakButton setTitle:emoji forState:UIControlStateNormal];
        weakButton.titleLabel.font = [UIFont systemFontOfSize:24];
    }];
    return b;
}

// ">" for the reactions row: opens all of them.
static UIImage *moreArrow(void) {
    static UIImage *madeFor[RGThemeSlots];
    UIImage *made = madeFor[RGThemeIndex];
    if (made) return made;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(10, 16), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(2, 2)];
    [p addLineToPoint:CGPointMake(8, 8)];
    [p addLineToPoint:CGPointMake(2, 14)];
    p.lineWidth = 2.5;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [[UIColor colorWithWhite:[RGTheme dark] ? 0.7 : 0.45 alpha:1] setStroke];
    [p stroke];
    made = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    madeFor[RGThemeIndex] = made;
    return made;
}

#pragma mark - all reactions

@interface RGReactionGrid ()
@property (nonatomic, weak) RGOverlay *rgOverlay;
@property (nonatomic, strong) NSArray *rgReactions;
@property (nonatomic, strong) NSSet *rgChosen;
@property (nonatomic, weak) UIScrollView *rgScroll;
@property (nonatomic, copy) void (^rgReacted)(NSDictionary *reaction);
@end

@implementation RGReactionGrid

static __weak RGReactionGrid *shownGrid;   // (1.22.1: updated in place)

static const CGFloat kGridCell = 46, kGridCols = 6;

+ (void)showIn:(UIView *)view reactions:(NSArray *)reactions chosen:(NSSet *)chosen reacted:(void (^)(NSDictionary *))reacted {
    NSInteger rows = (reactions.count + (NSInteger)kGridCols - 1) / (NSInteger)kGridCols;
    // At most 4.5 rows show: the half row says there's more.
    CGFloat gridH = MIN(rows, 4.5f) * kGridCell + 8;
    RGOverlay *o = [[RGOverlay alloc] initIn:view panelHeight:16 + gridH + 12 + 44 + 16];
    CGFloat w = o.rgPanel.bounds.size.width;
    // The emoji on a white glossy box.
    UIImageView *box = [[UIImageView alloc] initWithFrame:CGRectMake(20, 16, w - 40, gridH)];
    box.image = glossImage(RGGlossWhite);
    box.userInteractionEnabled = YES;
    [o.rgPanel addSubview:box];
    RGReactionGrid *grid = [[RGReactionGrid alloc] initWithFrame:CGRectInset(box.bounds, 1, 4)];
    grid.rgOverlay = o;
    grid.rgReactions = reactions;
    grid.rgReacted = reacted;
    grid.clipsToBounds = YES;
    [box addSubview:grid];
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:grid.bounds];
    [grid addSubview:scroll];
    grid.rgScroll = scroll;
    grid.rgChosen = chosen;
    [grid layButtons];
    shownGrid = grid;
    [o cancelAt:16 + gridH + 12];
    [o open];
}

- (void)layButtons {
    UIScrollView *scroll = self.rgScroll;
    for (UIView *v in [scroll.subviews copy]) if ([v isKindOfClass:[UIButton class]]) [v removeFromSuperview];
    NSArray *reactions = self.rgReactions;
    NSInteger rows = (reactions.count + (NSInteger)kGridCols - 1) / (NSInteger)kGridCols;
    scroll.contentSize = CGSizeMake(self.bounds.size.width, rows * kGridCell);
    CGFloat left = floorf((self.bounds.size.width - kGridCols * kGridCell) / 2);
    for (NSUInteger i = 0; i < reactions.count; i++) {
        NSDictionary *r = reactions[i];
        CGRect f = CGRectMake(left + (i % (NSUInteger)kGridCols) * kGridCell, (i / (NSUInteger)kGridCols) * kGridCell, kGridCell, kGridCell);
        UIButton *b = reactionButton(r, CGRectInset(f, 2, 2), [self.rgChosen containsObject:r[@"emoji"] ?: @""], self, @selector(tapped:));
        b.tag = i;
        [scroll addSubview:b];
    }
}

// (1.22.1) The chat's own list, come while the grid shows: in place (the
// grid's height stays; it scrolls).
+ (void)updateReactions:(NSArray *)reactions {
    RGReactionGrid *g = shownGrid;
    if (!g || !g.window || !reactions.count || [reactions isEqual:g.rgReactions]) return;
    g.rgReactions = reactions;
    [g layButtons];
}

- (void)tapped:(UIButton *)b {
    NSDictionary *r = b.tag < (NSInteger)self.rgReactions.count ? self.rgReactions[b.tag] : nil;
    void (^done)(NSDictionary *) = self.rgReacted;
    [self.rgOverlay close];
    if (r && done) done(r);
}

@end

@interface RGTimePicker ()
@property (nonatomic, weak) RGOverlay *rgOverlay;
@property (nonatomic, strong) UIDatePicker *rgWheels;
@property (nonatomic, copy) void (^rgPicked)(NSDate *date);
@end

@implementation RGTimePicker

+ (void)showIn:(UIView *)view picked:(void (^)(NSDate *))picked {
    RGOverlay *o = [[RGOverlay alloc] initIn:view panelHeight:44 + 216];
    RGTimePicker *p = [[RGTimePicker alloc] initWithFrame:o.rgPanel.bounds];
    p.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    p.rgOverlay = o;
    p.rgPicked = picked;
    [o.rgPanel addSubview:p];
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, p.bounds.size.width, 44)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    bar.barStyle = [RGTheme dark] ? UIBarStyleBlack : UIBarStyleDefault;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 140, 44)];
    title.text = RGL(@"Send at");
    title.textAlignment = NSTextAlignmentCenter;
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textColor = [UIColor whiteColor];
    title.shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
    title.shadowOffset = CGSizeMake(0, -1);
    title.backgroundColor = [UIColor clearColor];
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:NULL];
    bar.items = @[
        [[UIBarButtonItem alloc] initWithTitle:RGL(@"Cancel") style:UIBarButtonItemStyleBordered target:o action:@selector(close)],
        flex, [[UIBarButtonItem alloc] initWithCustomView:title], flex,
        [[UIBarButtonItem alloc] initWithTitle:RGL(@"Schedule") style:UIBarButtonItemStyleDone target:p action:@selector(done)] ];
    [p addSubview:bar];
    UIDatePicker *wheels = [[UIDatePicker alloc] initWithFrame:CGRectMake(0, 44, p.bounds.size.width, 216)];
    wheels.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    wheels.datePickerMode = UIDatePickerModeDateAndTime;
    wheels.minuteInterval = 1;
    wheels.minimumDate = [NSDate dateWithTimeIntervalSinceNow:120];
    wheels.maximumDate = [NSDate dateWithTimeIntervalSinceNow:365 * 86400 - 3600];
    wheels.date = [NSDate dateWithTimeIntervalSinceNow:3600];
    [p addSubview:wheels];
    p.rgWheels = wheels;
    [o open];
}

- (void)done {
    NSDate *date = self.rgWheels.date;
    [self.rgOverlay close];
    if (self.rgPicked) self.rgPicked(date);
}

@end

#pragma mark - the message menu

@interface RGMessageMenu ()
@property (nonatomic, weak) RGOverlay *rgOverlay;
@property (nonatomic, strong) NSArray *rgReactions, *rgActions;
@property (nonatomic, strong) NSSet *rgChosen;
@property (nonatomic, weak) UIView *rgHost;
@property (nonatomic, weak) UIImageView *rgBox;
@property (nonatomic, copy) void (^rgPicked)(NSString *action);
@property (nonatomic, copy) void (^rgReacted)(NSDictionary *reaction);
@end

@implementation RGMessageMenu

static __weak RGMessageMenu *shownMenu;   // (1.22.1: updated in place)

static const CGFloat kRowH = 48, kButtonH = 44, kGap = 9, kTop = 16, kShown = 6;

+ (void)showIn:(UIView *)view reactions:(NSArray *)reactions chosen:(NSSet *)chosen actions:(NSArray *)actions
    destructive:(NSString *)destructive picked:(void (^)(NSString *))picked reacted:(void (^)(NSDictionary *))reacted {
    NSMutableArray *all = [actions mutableCopy];
    if (destructive) [all addObject:destructive];
    // 1.10.7: two buttons a row where both titles fit half the width
    // (a long one gets the whole row), so the menu is about half as tall.
    CGFloat full = view.bounds.size.width - 40, half = floorf((full - kGap) / 2);
    UIFont *font = [UIFont boldSystemFontOfSize:19];
    NSMutableArray *frames = [NSMutableArray array];
    CGFloat y0 = reactions.count ? kRowH + kGap : 0, rowY = y0;
    for (NSUInteger i = 0; i < all.count; ) {
        BOOL fits = [all[i] sizeWithFont:font].width <= half - 16;
        BOOL nextFits = i + 1 < all.count && [all[i + 1] sizeWithFont:font].width <= half - 16;
        if (fits && nextFits) {
            [frames addObject:[NSValue valueWithCGRect:CGRectMake(20, rowY, half, kButtonH)]];
            [frames addObject:[NSValue valueWithCGRect:CGRectMake(20 + full - half, rowY, half, kButtonH)]];
            i += 2;
        } else {
            [frames addObject:[NSValue valueWithCGRect:CGRectMake(20, rowY, full, kButtonH)]];
            i += 1;
        }
        rowY += kButtonH + kGap;
    }
    CGFloat listH = all.count ? rowY - kGap : MAX(y0 - kGap, 0);
    // Cancel below a gap, and the list scrolls when it doesn't fit.
    CGFloat maxList = view.bounds.size.height - 40 - kTop - 16 - kButtonH - kTop;
    CGFloat shownH = MIN(listH, maxList);
    RGOverlay *o = [[RGOverlay alloc] initIn:view panelHeight:kTop + shownH + 16 + kButtonH + kTop];
    RGMessageMenu *menu = [[RGMessageMenu alloc] initWithFrame:CGRectMake(0, kTop, o.rgPanel.bounds.size.width, shownH)];
    menu.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    menu.rgOverlay = o;
    menu.rgReactions = reactions;
    menu.rgChosen = chosen;
    menu.rgHost = view;
    menu.rgActions = all;
    menu.rgPicked = picked;
    menu.rgReacted = reacted;
    [o.rgPanel addSubview:menu];
    UIScrollView *list = [[UIScrollView alloc] initWithFrame:menu.bounds];
    list.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    list.contentSize = CGSizeMake(menu.bounds.size.width, listH);
    list.alwaysBounceVertical = listH > shownH;
    list.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [menu addSubview:list];
    CGFloat w = menu.bounds.size.width;
    if (reactions.count) {
        // The most used ones (Telegram lists them first), and > for all.
        UIImageView *box = [[UIImageView alloc] initWithFrame:CGRectMake(20, 0, w - 40, kRowH)];
        box.image = glossImage(RGGlossWhite);
        box.userInteractionEnabled = YES;
        menu.rgBox = box;
        [menu layReactions];
        [list addSubview:box];
    }
    shownMenu = menu;
    for (NSUInteger i = 0; i < all.count; i++) {
        BOOL red = destructive && i == all.count - 1;
        CGRect f = [frames[i] CGRectValue];
        UIButton *b = glossButton(all[i], red ? RGGlossRed : RGGlossWhite, f);
        b.autoresizingMask = UIViewAutoresizingNone;
        b.tag = i;
        [b addTarget:menu action:@selector(actionTapped:) forControlEvents:UIControlEventTouchUpInside];
        [list addSubview:b];
    }
    [o cancelAt:kTop + shownH + 16];
    [o open];
}

// The row's buttons: the first six (Telegram lists the most used first)
// and > for all of them.
- (void)layReactions {
    UIImageView *box = self.rgBox;
    for (UIView *v in [box.subviews copy]) [v removeFromSuperview];
    NSArray *reactions = self.rgReactions;
    BOOL more = reactions.count > kShown;
    NSUInteger n = MIN(reactions.count, (NSUInteger)kShown);
    // Six cells and the arrow within the box (4 pt in from its ends).
    CGFloat arrowW = more ? 30 : 0;
    CGFloat cell = MIN(42, floorf((box.bounds.size.width - 8 - arrowW) / kShown));
    CGFloat x = 4 + floorf((box.bounds.size.width - 8 - arrowW - n * cell) / 2);
    for (NSUInteger i = 0; i < n; i++) {
        NSDictionary *r = reactions[i];
        UIButton *b = reactionButton(r, CGRectMake(x + i * cell, roundf((kRowH - cell) / 2), cell, cell), [self.rgChosen containsObject:r[@"emoji"] ?: @""], self, @selector(reactTapped:));
        b.tag = i;
        [box addSubview:b];
    }
    if (more) {
        UIButton *arrow = [UIButton buttonWithType:UIButtonTypeCustom];
        arrow.frame = CGRectMake(box.bounds.size.width - arrowW - 4, 0, arrowW, kRowH);
        arrow.contentHorizontalAlignment = UIControlContentHorizontalAlignmentCenter;
        arrow.accessibilityLabel = RGL(@"All reactions");
        arrow.showsTouchWhenHighlighted = YES;
        [arrow setImage:moreArrow() forState:UIControlStateNormal];
        [arrow addTarget:self action:@selector(moreTapped) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:arrow];
    }
}

// (1.22.1) The chat's own list, come while the menu (or its grid) shows:
// in place, so what was shown is what shows the next time.
+ (void)updateReactions:(NSArray *)reactions {
    [RGReactionGrid updateReactions:reactions];
    RGMessageMenu *m = shownMenu;
    if (!m || !m.window || !m.rgBox || !reactions.count || [reactions isEqual:m.rgReactions]) return;
    m.rgReactions = reactions;
    [m layReactions];
}

- (void)reactTapped:(UIButton *)b {
    NSDictionary *r = b.tag < (NSInteger)self.rgReactions.count ? self.rgReactions[b.tag] : nil;
    void (^done)(NSDictionary *) = self.rgReacted;
    [self.rgOverlay close];
    if (r && done) done(r);
}

// All of them, in the grid (after this panel has gone down).
- (void)moreTapped {
    UIView *host = self.rgHost;
    NSArray *reactions = self.rgReactions;
    NSSet *chosen = self.rgChosen;
    void (^done)(NSDictionary *) = self.rgReacted;
    [self.rgOverlay close];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (host.window) [RGReactionGrid showIn:host reactions:reactions chosen:chosen reacted:done];
    });
}

- (void)actionTapped:(UIButton *)b {
    NSString *a = b.tag < (NSInteger)self.rgActions.count ? self.rgActions[b.tag] : nil;
    void (^done)(NSString *) = self.rgPicked;
    [self.rgOverlay close];
    if (a && done) done(a);
}

@end
