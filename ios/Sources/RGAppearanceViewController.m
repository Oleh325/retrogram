#import "RGAppearanceViewController.h"
#import "RGAppearance.h"
#import "RGLang.h"
#import "RGJSON.h"
#import "RGAlert.h"
#import "RGTheme.h"
#import "RGAPI.h"
#import "RGMessageCell.h"
#import "RGChatViewController.h"
#import "RGAppDelegate.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreImage/CoreImage.h>

static UIColor *hexOf(unsigned rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0 blue:(rgb & 0xff) / 255.0 alpha:1];
}

static unsigned rgbOf(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) { CGFloat w = 0; [c getWhite:&w alpha:&a]; r = g = b = w; }
    return ((unsigned)lroundf(r * 255) << 16) | ((unsigned)lroundf(g * 255) << 8) | (unsigned)lroundf(b * 255);
}

// What the user changed here: rows kept in memory are made anew.
static BOOL lookTouched;
static void touched(void) {
    lookTouched = YES;
}

#pragma mark - the preview

@implementation RGLookPreview {
    RGBackdrop *_backdrop;
    NSMutableArray *_cells;
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        self.userInteractionEnabled = NO;
        _backdrop = [[RGBackdrop alloc] initWithFrame:self.bounds];
        _backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_backdrop];
        _cells = [NSMutableArray array];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:RGLookChanged object:nil];
        [self reload];
    }
    return self;
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)setBackground:(NSDictionary *)background {
    _background = background;
    _backdrop.showing = background;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self reload];
}

- (void)reload {
    for (UIView *v in _cells) [v removeFromSuperview];
    [_cells removeAllObjects];
    CGFloat w = self.bounds.size.width;
    if (w < 1) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSString *asked = RGL(@"Good morning! Do you know what time it is?");
    NSDictionary *theirs = @{ @"id": @1, @"date": @(now - 600), @"out": @NO, @"text": RGL(@"Good morning! 👋"), @"state": @"sent" };
    NSDictionary *mine = @{ @"id": @2, @"date": @(now - 540), @"out": @YES, @"text": asked, @"state": @"sent", @"read": @YES };
    NSDictionary *answer = @{ @"id": @3, @"date": @(now - 480), @"out": @NO, @"text": RGL(@"It's morning in Tokyo 😎"), @"state": @"sent",
                              @"reply": @{ @"id": @2, @"name": RGL(@"You"), @"text": asked, @"color": @-1, @"senderId": @0 } };
    NSArray *rows = @[[@{ @"kind": @"day", @"text": RGL(@"Today") } mutableCopy],
                      [@{ @"kind": @"msg", @"msg": theirs, @"first": @YES, @"last": @YES, @"name": @NO, @"avatar": @NO } mutableCopy],
                      [@{ @"kind": @"msg", @"msg": mine, @"first": @YES, @"last": @YES, @"name": @NO, @"avatar": @NO } mutableCopy],
                      [@{ @"kind": @"msg", @"msg": answer, @"first": @YES, @"last": @YES, @"name": @NO, @"avatar": @NO } mutableCopy]];
    CGFloat total = 0;
    NSMutableArray *heights = [NSMutableArray array];
    for (NSMutableDictionary *r in rows) {
        CGFloat h = [RGMessageCell prepare:r width:w];
        [heights addObject:@(h)];
        total += h;
    }
    CGFloat y = MAX(0, self.bounds.size.height - total - 14);
    for (NSUInteger i = 0; i < rows.count; i++) {
        CGFloat h = [heights[i] floatValue];
        RGMessageCell *cell = [[RGMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.frame = CGRectMake(0, y, w, h);
        [cell showRow:rows[i]];
        cell.backgroundColor = [UIColor clearColor];
        cell.contentView.backgroundColor = [UIColor clearColor];
        [self addSubview:cell];
        [_cells addObject:cell];
        y += h;
    }
}

@end

#pragma mark - a slider row

@interface RGSliderCell : UITableViewCell
@property (nonatomic, strong) UISlider *slider;
- (id)initWithTitle:(NSString *)title min:(float)min max:(float)max value:(float)value;
@end

@implementation RGSliderCell
- (id)initWithTitle:(NSString *)title min:(float)min max:(float)max value:(float)value {
    if ((self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.textLabel.text = title;
        _slider = [[UISlider alloc] init];
        _slider.minimumValue = min;
        _slider.maximumValue = max;
        _slider.value = value;
        [self.contentView addSubview:_slider];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat left = MIN(150, b.size.width / 2 - 10);
    self.textLabel.frame = CGRectMake(10, 0, left - 14, b.size.height);
    self.textLabel.adjustsFontSizeToFitWidth = YES;
    self.slider.frame = CGRectMake(left, 0, b.size.width - left - 10, b.size.height);
}
@end

#pragma mark - a bubble's color

@interface RGBubbleColorViewController : UITableViewController
- (id)initOut:(BOOL)out;
@end

@interface RGBubbleColorViewController ()
@property (nonatomic) BOOL rgOut;
@property (nonatomic, strong) RGSliderCell *rgHue, *rgSat, *rgBright;
@end

@implementation RGBubbleColorViewController

- (id)initOut:(BOOL)out {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.rgOut = out;
        self.title = out ? RGL(@"Your Bubbles") : RGL(@"Their Bubbles");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    RGLookPreview *preview = [[RGLookPreview alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 270)];
    preview.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView = preview;
    float h, s, v;
    [self current:&h sat:&s bright:&v];
    self.rgHue = [[RGSliderCell alloc] initWithTitle:RGL(@"Hue") min:0 max:1 value:h];
    self.rgSat = [[RGSliderCell alloc] initWithTitle:RGL(@"Saturation") min:0 max:1 value:s];
    self.rgBright = [[RGSliderCell alloc] initWithTitle:RGL(@"Brightness") min:0 max:1 value:v];
    for (RGSliderCell *c in @[self.rgHue, self.rgSat, self.rgBright])
        [c.slider addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged];
}

- (void)current:(float *)h sat:(float *)s bright:(float *)v {
    UIColor *c = RGSide(self.rgOut, RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36);
    CGFloat hh = 0, ss = 0, vv = 0, a = 0;
    [c getHue:&hh saturation:&ss brightness:&vv alpha:&a];
    *h = hh; *s = ss; *v = vv;
}

- (void)slid {
    UIColor *c = [UIColor colorWithHue:self.rgHue.slider.value saturation:self.rgSat.slider.value brightness:self.rgBright.slider.value alpha:1];
    [RGAppearance setBubbleColor:@(rgbOf(c)) out:self.rgOut];
    touched();
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return section == 0 ? 1 : 3; }
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == 0 ? 112 : 44;
}
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 1 ? RGL(@"Custom") : nil;
}
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForHeaderInSection:section], YES);
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

// A round swatch (a ring when chosen); the theme's own color has a dot.
static UIImage *swatch(unsigned rgb, BOOL chosen, BOOL theDefault) {
    CGFloat side = 40;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [hexOf(rgb) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(5, 5, side - 10, side - 10));
    [[UIColor colorWithWhite:0.5 alpha:0.5] setStroke];
    CGContextSetLineWidth(c, 1);
    CGContextStrokeEllipseInRect(c, CGRectMake(5.5, 5.5, side - 11, side - 11));
    if (chosen) {
        [RGColor(0x2481cc, 0x6fb0f0) setStroke];
        CGContextSetLineWidth(c, 2.5);
        CGContextStrokeEllipseInRect(c, CGRectMake(1.5, 1.5, side - 3, side - 3));
    }
    if (theDefault) {
        [[UIColor colorWithWhite:0.45 alpha:0.8] setFill];
        CGContextFillEllipseInRect(c, CGRectMake(side / 2 - 3, side / 2 - 3, 6, 6));
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == 1) return @[self.rgHue, self.rgSat, self.rgBright][indexPath.row];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    NSNumber *chosen = [RGAppearance bubbleColor:self.rgOut];
    NSMutableArray *colors = [NSMutableArray arrayWithObject:[NSNull null]];   // (the theme's own)
    [colors addObjectsFromArray:[RGAppearance bubblePresets:self.rgOut]];
    unsigned own = rgbOf(self.rgOut ? RGColor(0xe3fbcd, 0x2c4a33) : RGColor(0xffffff, 0x232c36));
    CGFloat w = tableView.bounds.size.width - 20, step = floorf((w - 10) / 5);
    for (NSUInteger i = 0; i < colors.count && i < 10; i++) {
        BOOL theDefault = colors[i] == [NSNull null];
        unsigned rgb = theDefault ? own : [colors[i] unsignedIntValue];
        BOOL on = theDefault ? !chosen : [chosen isEqual:colors[i]];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(5 + (i % 5) * step + (step - 44) / 2, 10 + (i / 5) * 48, 44, 44);
        [b setImage:swatch(rgb, on, theDefault) forState:UIControlStateNormal];
        b.tag = (NSInteger)i;
        [b addTarget:self action:@selector(picked:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:b];
    }
    return cell;
}

- (void)picked:(UIButton *)b {
    NSArray *presets = [RGAppearance bubblePresets:self.rgOut];
    NSNumber *color = b.tag == 0 ? nil : presets[b.tag - 1];
    [RGAppearance setBubbleColor:color out:self.rgOut];
    touched();
    float h, s, v;
    [self current:&h sat:&s bright:&v];
    self.rgHue.slider.value = h;
    self.rgSat.slider.value = s;
    self.rgBright.slider.value = v;
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:0]] withRowAnimation:UITableViewRowAnimationNone];
}

@end

#pragma mark - a background, full screen, before it's set

// Core Image's blur (iOS 6), on a smaller copy: softer and quicker.
static UIImage *blurredImage(UIImage *image) {
    CGSize small = CGSizeMake(roundf(image.size.width / 4), roundf(image.size.height / 4));
    UIGraphicsBeginImageContextWithOptions(small, YES, 1);
    [image drawInRect:CGRectMake(0, 0, small.width, small.height)];
    UIImage *down = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    CIImage *input = [CIImage imageWithCGImage:down.CGImage];
    CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
    [blur setValue:input forKey:kCIInputImageKey];
    [blur setValue:@4 forKey:@"inputRadius"];
    CIContext *context = [CIContext contextWithOptions:nil];
    CGImageRef made = [context createCGImage:blur.outputImage fromRect:input.extent];
    if (!made) return image;
    UIImage *soft = [UIImage imageWithCGImage:made];
    CGImageRelease(made);
    UIGraphicsBeginImageContextWithOptions(image.size, YES, 1);
    [soft drawInRect:CGRectMake(0, 0, image.size.width, image.size.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}


@interface RGBackgroundPreviewController : UIViewController
@property (nonatomic, strong) NSDictionary *rgBackground;
@property (nonatomic, strong) RGLookPreview *rgPreview;
@property (nonatomic, strong) UIButton *rgBlur;
@property (nonatomic, copy) void (^onDone)(NSDictionary *chosen);   // nil: cancelled
// 1.19.1: a Telegram pattern (the grid's item: key, colors, intensity,
// pattern), shown over the colors picked here.
@property (nonatomic, strong) NSDictionary *rgPattern;
@property (nonatomic, strong) NSArray *rgPatternColors;
@property (nonatomic, strong) UISlider *rgIntensity;
@property (nonatomic, strong) UIScrollView *rgSwatches;
@property (nonatomic) NSInteger rgPatternSeq;
@property (nonatomic) BOOL rgPatternReady;   // (the shown picture is the chosen colors')
@end

// A circle of one color or a gradient's colors (top to bottom), ringed
// when chosen.
static UIImage *colorsSwatch(NSArray *colors, BOOL chosen) {
    CGFloat side = 40;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = CGRectMake(5, 5, side - 10, side - 10);
    CGContextSaveGState(c);
    CGContextAddEllipseInRect(c, r);
    CGContextClip(c);
    if (colors.count > 1) {
        NSMutableArray *cg = [NSMutableArray array];
        for (NSNumber *n in colors) [cg addObject:(__bridge id)hexOf([n unsignedIntValue]).CGColor];
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGGradientRef g = CGGradientCreateWithColors(space, (__bridge CFArrayRef)cg, NULL);
        CGContextDrawLinearGradient(c, g, CGPointMake(0, r.origin.y), CGPointMake(0, CGRectGetMaxY(r)), 0);
        CGGradientRelease(g);
        CGColorSpaceRelease(space);
    } else {
        [hexOf([colors.firstObject unsignedIntValue]) setFill];
        CGContextFillRect(c, r);
    }
    CGContextRestoreGState(c);
    [[UIColor colorWithWhite:0.5 alpha:0.5] setStroke];
    CGContextSetLineWidth(c, 1);
    CGContextStrokeEllipseInRect(c, CGRectInset(r, 0.5, 0.5));
    if (chosen) {
        [[UIColor whiteColor] setStroke];
        CGContextSetLineWidth(c, 2.5);
        CGContextStrokeEllipseInRect(c, CGRectMake(1.5, 1.5, side - 3, side - 3));
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@implementation RGBackgroundPreviewController

- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    view.backgroundColor = [UIColor blackColor];
    self.view = view;
    CGRect b = view.bounds;
    RGLookPreview *preview = [[RGLookPreview alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - 44)];
    preview.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    preview.background = self.rgBackground ?: @{};
    [view addSubview:preview];
    self.rgPreview = preview;
    if (self.rgPattern) [self addPatternPanel];
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, b.size.height - 44, b.size.width, 44)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    bar.barStyle = UIBarStyleBlack;
    UIBarButtonItem *cancel = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Cancel") style:UIBarButtonItemStyleBordered target:self action:@selector(cancel)];
    UIBarButtonItem *set = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Set") style:UIBarButtonItemStyleDone target:self action:@selector(set)];
    UIBarButtonItem *space = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    NSMutableArray *items = [NSMutableArray arrayWithObjects:cancel, space, nil];
    if ([self.rgBackground[@"kind"] isEqual:@"photo"]) {
        // A photo may be blurred (made once, beside it).
        UIButton *blur = [UIButton buttonWithType:UIButtonTypeCustom];
        blur.frame = CGRectMake(0, 0, 90, 30);
        blur.titleLabel.font = [UIFont boldSystemFontOfSize:13];
        blur.layer.cornerRadius = 6;
        blur.layer.borderWidth = 1;
        blur.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.6].CGColor;
        [blur setTitle:RGL(@"Blur") forState:UIControlStateNormal];
        [blur addTarget:self action:@selector(toggleBlur) forControlEvents:UIControlEventTouchUpInside];
        self.rgBlur = blur;
        [items addObject:[[UIBarButtonItem alloc] initWithCustomView:blur]];
        [items addObject:[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil]];
        [self showBlur];
    }
    [items addObject:set];
    bar.items = items;
    [view addSubview:bar];
}

#pragma mark - a pattern's colors (1.19.1)

// Over the preview's bottom: the colors to put it on (its own, then the
// plain colors and gradients), and how strongly it shows.
- (void)addPatternPanel {
    CGRect b = self.view.bounds;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, b.size.height - 44 - 96, b.size.width, 96)];
    panel.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    panel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6f];
    [self.view addSubview:panel];
    UIScrollView *swatches = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 4, b.size.width, 48)];
    swatches.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    swatches.showsHorizontalScrollIndicator = NO;
    [panel addSubview:swatches];
    self.rgSwatches = swatches;
    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(20, 54, b.size.width - 40, 36)];
    slider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    slider.minimumValue = 10;
    slider.maximumValue = 100;
    NSInteger own = labs((long)[self.rgPattern[@"intensity"] integerValue]);
    slider.value = own >= 10 ? own : 50;
    slider.continuous = NO;   // (a picture is made for each change)
    [slider addTarget:self action:@selector(patternChanged) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:slider];
    self.rgIntensity = slider;
    self.rgPatternColors = RGArr(self.rgPattern[@"colors"]);
    self.rgPatternReady = YES;   // (its own colors: the grid's picture)
    [self showSwatches];
}

- (NSArray *)patternChoices {
    NSMutableArray *list = [NSMutableArray array];
    NSArray *own = RGArr(self.rgPattern[@"colors"]);
    if (own.count) [list addObject:own];
    for (NSNumber *c in [RGAppearance colorPresets]) if (![list containsObject:@[c]]) [list addObject:@[c]];
    for (NSArray *g in [RGAppearance gradientPresets]) if (![list containsObject:g]) [list addObject:g];
    return list;
}

- (void)showSwatches {
    for (UIView *v in [self.rgSwatches.subviews copy]) [v removeFromSuperview];
    NSArray *choices = [self patternChoices];
    for (NSUInteger i = 0; i < choices.count; i++) {
        UIButton *sw = [UIButton buttonWithType:UIButtonTypeCustom];
        sw.frame = CGRectMake(6 + i * 44, 2, 44, 44);
        [sw setImage:colorsSwatch(choices[i], [choices[i] isEqual:self.rgPatternColors]) forState:UIControlStateNormal];
        sw.tag = (NSInteger)i;
        [sw addTarget:self action:@selector(patternColorTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.rgSwatches addSubview:sw];
    }
    self.rgSwatches.contentSize = CGSizeMake(12 + choices.count * 44, 48);
}

- (void)patternColorTapped:(UIButton *)sw {
    NSArray *choices = [self patternChoices];
    if (sw.tag >= (NSInteger)choices.count) return;
    self.rgPatternColors = choices[sw.tag];
    [self showSwatches];
    [self patternChanged];
}

// The server draws the pattern over these colors (once, for everyone);
// the colors show meanwhile.
- (void)patternChanged {
    NSArray *colors = self.rgPatternColors;
    NSInteger intensity = lroundf(self.rgIntensity.value) * ([RGTheme dark] ? -1 : 1);
    NSInteger seq = ++self.rgPatternSeq;
    self.rgPatternReady = NO;
    self.rgPreview.background = @{ @"kind": colors.count > 1 ? @"gradient" : @"color", @"colors": colors };
    NSMutableArray *hex = [NSMutableArray array];
    for (NSNumber *n in colors) [hex addObject:[NSString stringWithFormat:@"%06x", [n unsignedIntValue] & 0xffffff]];
    NSString *path = [NSString stringWithFormat:@"/api/v1/background/%@/with?colors=%@&intensity=%ld",
                      RGStr(self.rgPattern[@"key"]), [hex componentsJoinedByString:@","], (long)intensity];
    [[RGAPI shared] get:path done:^(NSInteger status, id got, NSString *error) {
        NSString *key = RGStrOrNil(RGDict(got)[@"key"]);
        if (seq != self.rgPatternSeq) return;
        if (!key) { if (error) RGAlert(nil, error); return; }
        [RGAppearance fetchBackground:key thumb:NO done:^(NSString *file) {
            if (seq != self.rgPatternSeq || !file) return;
            self.rgBackground = @{ @"kind": @"telegram", @"key": key, @"pattern": RGStr(self.rgPattern[@"pattern"]), @"colors": colors };
            self.rgPreview.background = self.rgBackground;
            self.rgPatternReady = YES;
        }];
    }];
}

- (BOOL)blurred { return [RGStr(self.rgBackground[@"file"]) hasSuffix:@"-b.jpg"]; }

- (void)showBlur {
    BOOL on = [self blurred];
    self.rgBlur.backgroundColor = on ? [UIColor colorWithWhite:1 alpha:0.85] : [UIColor clearColor];
    [self.rgBlur setTitleColor:on ? [UIColor blackColor] : [UIColor whiteColor] forState:UIControlStateNormal];
}

- (void)toggleBlur {
    NSString *file = RGStr(self.rgBackground[@"file"]);
    NSString *plain = [self blurred] ? [[file substringToIndex:file.length - 6] stringByAppendingString:@".jpg"] : file;
    NSString *next = plain;
    if (![self blurred]) {
        next = [[plain stringByDeletingPathExtension] stringByAppendingString:@"-b.jpg"];
        NSString *dir = [RGAppearance folder];
        NSString *target = [dir stringByAppendingPathComponent:next];
        if (![[NSFileManager defaultManager] fileExistsAtPath:target]) {
            UIImage *image = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:plain]];
            NSData *data = image ? UIImageJPEGRepresentation(blurredImage(image), 0.85f) : nil;
            if (![data writeToFile:target atomically:YES]) return;
        }
    }
    self.rgBackground = @{ @"kind": @"photo", @"file": next };
    self.rgPreview.background = self.rgBackground;
    [self showBlur];
}

- (void)cancel {
    void (^done)(NSDictionary *) = self.onDone;
    [self dismissViewControllerAnimated:YES completion:^{ if (done) done(nil); }];
}

- (void)set {
    if (self.rgPattern && !self.rgPatternReady) return;   // (its picture is still being made)
    void (^done)(NSDictionary *) = self.onDone;
    NSDictionary *chosen = self.rgBackground ?: @{};
    [self dismissViewControllerAnimated:YES completion:^{ if (done) done(chosen); }];
}

@end

#pragma mark - the background grid

// Each tile's background, by the button's tag (made anew with the grid).
static NSMutableDictionary *tileBackgrounds;
static void rememberTile(UIButton *b, NSDictionary *bg) {
    if (!tileBackgrounds) tileBackgrounds = [NSMutableDictionary dictionary];
    b.tag = (NSInteger)tileBackgrounds.count + 1;
    tileBackgrounds[@(b.tag)] = bg ?: [NSNull null];
}

@interface RGBackgroundViewController : UIViewController <UINavigationControllerDelegate, UIImagePickerControllerDelegate>
+ (void)dropUnusedPhotos;
@property (nonatomic, strong) UIScrollView *rgScroll;
@property (nonatomic, strong) NSArray *rgTelegram;   // the server's items
@property (nonatomic, copy) NSString *rgError;
@end

@implementation RGBackgroundViewController

- (id)init {
    if ((self = [super init])) self.title = RGL(@"Chat Background");
    return self;
}

- (NSString *)listFile {
    return [[RGAppearance folder] stringByAppendingPathComponent:[RGTheme dark] ? @"list-dark.json" : @"list-light.json"];
}

- (void)loadView {
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    scroll.backgroundColor = RGColor(0xd6dae0, 0x12171d);
    scroll.alwaysBounceVertical = YES;
    self.view = scroll;
    self.rgScroll = scroll;
    // Telegram's list as kept (for good, like its pictures), then asked again.
    NSData *kept = [NSData dataWithContentsOfFile:[self listFile]];
    id json = kept ? [NSJSONSerialization JSONObjectWithData:kept options:0 error:NULL] : nil;
    self.rgTelegram = RGArrOrNil(RGDict(json)[@"items"]);
    [self layout];
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/backgrounds?dark=%d", [RGTheme dark] ? 1 : 0] done:^(NSInteger status, id got, NSString *error) {
        NSArray *items = RGArrOrNil(RGDict(got)[@"items"]);
        if (!items) {
            if (!self.rgTelegram.count) { self.rgError = error ?: RGL(@"Couldn't load Telegram's backgrounds."); [self layout]; }
            return;
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:@{ @"items": items } options:0 error:NULL];
        [data writeToFile:[self listFile] atomically:YES];
        if ([items isEqual:self.rgTelegram]) return;
        self.rgTelegram = items;
        self.rgError = nil;
        [self layout];
    }];
}

- (UILabel *)title:(NSString *)text y:(CGFloat)y {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(12, y, self.view.bounds.size.width - 24, 26)];
    l.backgroundColor = [UIColor clearColor];
    l.font = [UIFont boldSystemFontOfSize:15];
    l.textColor = RGColor(0x4c566c, 0x9fb0c0);
    l.text = text;
    [self.rgScroll addSubview:l];
    return l;
}

// A tile: the background as it would look (a color, a gradient, or a
// picture), a check on the one in use.
- (UIButton *)tile:(NSDictionary *)bg frame:(CGRect)f {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = f;
    b.layer.cornerRadius = 6;
    b.clipsToBounds = YES;
    RGBackdrop *look = [[RGBackdrop alloc] initWithFrame:b.bounds];
    // (Telegram's: its colors under the small picture; the big one only
    // when it's looked at)
    NSArray *colors = RGArr(bg[@"colors"]);
    if ([bg[@"kind"] isEqual:@"telegram"]) look.showing = colors.count ? @{ @"kind": colors.count > 1 ? @"gradient" : @"color", @"colors": colors } : @{};
    else look.showing = bg ?: @{};
    [b addSubview:look];
    NSDictionary *now = [RGAppearance background];
    BOOL chosen = (!bg && !now) || (bg && [bg isEqual:now]) ||
        (bg && [bg[@"kind"] isEqual:@"telegram"] && [now[@"kind"] isEqual:@"telegram"] && [bg[@"key"] isEqual:now[@"key"]]);
    if (bg[@"pattern"] && [now[@"pattern"] isEqual:bg[@"pattern"]]) chosen = YES;
    if (chosen) {
        // (1.19.1: Select's tick, as on a chosen photo)
        UIImageView *check = [[UIImageView alloc] initWithImage:[RGMessageCell checkImage:YES small:YES]];
        check.frame = CGRectMake(f.size.width - 26, 6, 20, 20);
        check.tag = 77;
        [b addSubview:check];
    }
    [self.rgScroll addSubview:b];
    return b;
}

- (void)layout {
    for (UIView *v in [self.rgScroll.subviews copy]) if (![v isKindOfClass:[UIImageView class]]) [v removeFromSuperview];
    [tileBackgrounds removeAllObjects];
    CGFloat w = self.view.bounds.size.width, gap = 8;
    CGFloat tw = floorf((w - 4 * gap) / 3), th = roundf(tw * 1.4f);
    CGFloat y = 12;
    // (1.19.1: drawn in the theme's colors, like a grouped row: iOS 6's
    // rounded button stays white in the dark theme)
    UIButton *library = [UIButton buttonWithType:UIButtonTypeCustom];
    library.frame = CGRectMake(gap, y, w - 2 * gap, 44);
    library.backgroundColor = RGColor(0xffffff, 0x1b2128);
    library.layer.cornerRadius = 8;
    library.layer.borderWidth = 1;
    library.layer.borderColor = RGColor(0xaab2bd, 0x0b0f14).CGColor;
    library.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    [library setTitleColor:RGColor(0x385487, 0x6fb0f0) forState:UIControlStateNormal];
    [library setTitleColor:RGColor(0x9aa8bd, 0x3a5878) forState:UIControlStateHighlighted];
    [library setTitle:RGL(@"Choose from Library") forState:UIControlStateNormal];
    [library addTarget:self action:@selector(chooseFromLibrary) forControlEvents:UIControlEventTouchUpInside];
    [self.rgScroll addSubview:library];
    y += 44 + 12;
    [self title:RGL(@"Colors") y:y];
    y += 30;
    NSMutableArray *mine = [NSMutableArray arrayWithObject:[NSNull null]];
    for (NSNumber *c in [RGAppearance colorPresets]) [mine addObject:@{ @"kind": @"color", @"colors": @[c] }];
    for (NSArray *g in [RGAppearance gradientPresets]) [mine addObject:@{ @"kind": @"gradient", @"colors": g }];
    NSDictionary *now = [RGAppearance background];
    if ([now[@"kind"] isEqual:@"photo"]) [mine insertObject:now atIndex:1];   // (the photo in use)
    y = [self tiles:mine from:y w:tw h:th gap:gap];
    // Telegram's: its patterns (each shape once, 1.19.1: drawn over the
    // colors picked for it), then its other backgrounds.
    NSMutableArray *tg = [NSMutableArray array], *patterns = [NSMutableArray array];
    NSMutableSet *shapes = [NSMutableSet set];
    for (NSDictionary *item in self.rgTelegram) {
        if (!RGStr(item[@"key"]).length) continue;
        NSString *shape = RGStrOrNil(item[@"pattern"]);
        if (shape) {
            if ([shapes containsObject:shape]) continue;
            [shapes addObject:shape];
            [patterns addObject:@{ @"kind": @"telegram", @"key": item[@"key"], @"colors": RGArr(item[@"colors"]), @"pattern": shape,
                                   @"intensity": [item[@"intensity"] isKindOfClass:[NSNumber class]] ? item[@"intensity"] : @50 }];
        } else {
            [tg addObject:@{ @"kind": @"telegram", @"key": item[@"key"], @"colors": RGArr(item[@"colors"]) }];
        }
    }
    if (self.rgError) {
        [self title:@"Telegram" y:y];
        y += 30;
        UILabel *l = [self title:self.rgError y:y];
        l.font = [UIFont systemFontOfSize:14];
        l.numberOfLines = 0;
        y += 40;
    }
    if (patterns.count) {
        [self title:RGL(@"Patterns") y:y];
        y += 30;
        y = [self tiles:patterns from:y w:tw h:th gap:gap];
    }
    if (tg.count) {
        [self title:@"Telegram" y:y];
        y += 30;
        y = [self tiles:tg from:y w:tw h:th gap:gap];
    }
    self.rgScroll.contentSize = CGSizeMake(w, y + 10);
}

- (CGFloat)tiles:(NSArray *)list from:(CGFloat)y w:(CGFloat)tw h:(CGFloat)th gap:(CGFloat)gap {
    for (NSUInteger i = 0; i < list.count; i++) {
        NSDictionary *bg = list[i] == [NSNull null] ? nil : list[i];
        CGRect f = CGRectMake(gap + (i % 3) * (tw + gap), y + (i / 3) * (th + gap), tw, th);
        UIButton *b = [self tile:bg frame:f];
        // Telegram's: the small picture (kept for good), else its colors.
        if ([bg[@"kind"] isEqual:@"telegram"]) {
            NSString *key = bg[@"key"];
            UIImageView *pic = [[UIImageView alloc] initWithFrame:b.bounds];
            pic.contentMode = UIViewContentModeScaleAspectFill;
            pic.clipsToBounds = YES;
            pic.userInteractionEnabled = NO;
            UIView *check = [b viewWithTag:77];
            if (check) [b insertSubview:pic belowSubview:check]; else [b addSubview:pic];
            NSString *have = [RGAppearance backgroundPath:key thumb:YES];
            if (have) pic.image = [RGAppearance pictureAt:have];
            else [RGAppearance fetchBackground:key thumb:YES done:^(NSString *path) { if (path) pic.image = [RGAppearance pictureAt:path]; }];
        }
        rememberTile(b, bg);
        [b addTarget:self action:@selector(tileTapped:) forControlEvents:UIControlEventTouchUpInside];
    }
    return y + ((list.count + 2) / 3) * (th + gap) + 8;
}

- (void)tileTapped:(UIButton *)b {
    id bg = tileBackgrounds[@(b.tag)];
    [self preview:bg == [NSNull null] ? nil : bg];
}

- (void)preview:(NSDictionary *)bg {
    RGBackgroundPreviewController *vc = [[RGBackgroundPreviewController alloc] init];
    if (bg[@"pattern"]) {
        vc.rgPattern = bg;
        bg = @{ @"kind": @"telegram", @"key": bg[@"key"], @"pattern": bg[@"pattern"], @"colors": bg[@"colors"] ?: @[] };
    }
    vc.rgBackground = bg;
    __weak RGBackgroundViewController *me = self;
    vc.onDone = ^(NSDictionary *chosen) {
        if (chosen) {
            [RGAppearance setBackground:chosen.count ? chosen : nil];
            touched();
        }
        [RGBackgroundViewController dropUnusedPhotos];
        [me layout];
    };
    [self presentViewController:vc animated:YES completion:nil];
}

// Photos of ours no theme uses any more go.
+ (void)dropUnusedPhotos {
    NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"RGLook"];
    NSMutableSet *used = [NSMutableSet set];
    for (NSString *side in @[@"light", @"dark"]) {
        NSString *file = RGStr(RGDict(RGDict(all[side])[@"bg"])[@"file"]);
        if (!file.length) continue;
        [used addObject:file];
        // (a blurred one keeps its sharp one, and the other way round)
        if ([file hasSuffix:@"-b.jpg"]) [used addObject:[[file substringToIndex:file.length - 6] stringByAppendingString:@".jpg"]];
        else [used addObject:[[file stringByDeletingPathExtension] stringByAppendingString:@"-b.jpg"]];
    }
    NSString *dir = [RGAppearance folder];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL])
        if ([name hasPrefix:@"photo-"] && ![used containsObject:name])
            [[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingPathComponent:name] error:NULL];
}

- (void)chooseFromLibrary {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) return;
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

// The photo, upright and cut to the screen's shape (640 x 1136: also
// for taller phones), kept with the backgrounds.
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    NSString *name = [NSString stringWithFormat:@"photo-%lld.jpg", (long long)([[NSDate date] timeIntervalSince1970] * 1000)];
    NSString *file = nil;
    if (image) {
        CGSize size = CGSizeMake(640, 1136);
        CGFloat scale = MAX(size.width / image.size.width, size.height / image.size.height);
        CGSize drawn = CGSizeMake(image.size.width * scale, image.size.height * scale);
        UIGraphicsBeginImageContextWithOptions(size, YES, 1);
        [image drawInRect:CGRectMake((size.width - drawn.width) / 2, (size.height - drawn.height) / 2, drawn.width, drawn.height)];
        UIImage *cut = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        file = [[RGAppearance folder] stringByAppendingPathComponent:name];
        if (![UIImageJPEGRepresentation(cut, 0.85f) writeToFile:file atomically:YES]) file = nil;
    }
    [picker dismissViewControllerAnimated:YES completion:^{
        if (file) [self preview:@{ @"kind": @"photo", @"file": name }];
    }];
}

@end

#pragma mark - the page

enum { kThemeSec, kChatSec, kOtherSec, kResetSec, kSecs };

@interface RGAppearanceViewController () <UIActionSheetDelegate>
@property (nonatomic, strong) UISwitch *rgDark, *rgGloss, *rgOwnThemes, *rgEmoji, *rgSnow;
@property (nonatomic, strong) RGSliderCell *rgText, *rgCorners;
@end

@implementation RGAppearanceViewController

- (id)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) self.title = RGL(@"Appearance");
    return self;
}

- (UISwitch *)switchOn:(BOOL)on action:(SEL)action {
    UISwitch *s = [[UISwitch alloc] init];
    s.on = on;
    [s addTarget:self action:action forControlEvents:UIControlEventValueChanged];
    return s;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 284)];
    head.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    RGLookPreview *preview = [[RGLookPreview alloc] initWithFrame:CGRectMake(10, 12, head.bounds.size.width - 20, 272)];
    preview.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    preview.layer.cornerRadius = 10;
    preview.layer.borderWidth = 1;
    preview.layer.borderColor = RGColor(0xaab2bd, 0x0b0f14).CGColor;
    [head addSubview:preview];
    self.tableView.tableHeaderView = head;
    self.rgDark = [self switchOn:[RGTheme dark] action:@selector(darkChanged)];
    self.rgGloss = [self switchOn:[RGTheme glossyBubbles] action:@selector(glossChanged)];
    self.rgOwnThemes = [self switchOn:[RGAppearance chatThemes] action:@selector(ownThemesChanged)];
    self.rgEmoji = [self switchOn:![RGTheme smallEmoji] action:@selector(emojiChanged)];
    self.rgSnow = [self switchOn:[RGTheme snowOn] action:@selector(snowChanged)];
    self.rgText = [[RGSliderCell alloc] initWithTitle:RGL(@"Text Size") min:13 max:22 value:[RGAppearance textSize]];
    [self.rgText.slider addTarget:self action:@selector(textSlid) forControlEvents:UIControlEventValueChanged];
    self.rgCorners = [[RGSliderCell alloc] initWithTitle:RGL(@"Bubble Corners") min:6 max:18 value:[RGAppearance radius]];
    [self.rgCorners.slider addTarget:self action:@selector(cornersSlid) forControlEvents:UIControlEventValueChanged];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(lookChanged) name:RGLookChanged object:nil];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (lookTouched && (self.isMovingFromParentViewController || !self.navigationController)) {
        lookTouched = NO;
        [RGChatViewController clearMemory];   // (kept rows have the old look)
    }
}

- (void)lookChanged {
    // (the Reset row comes and goes; the sliders' cells stay)
    if ([self.tableView numberOfSections] == kSecs && [self.tableView numberOfRowsInSection:kResetSec] != [self tableView:self.tableView numberOfRowsInSection:kResetSec])
        [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:kResetSec] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)darkChanged {
    [RGTheme setDark:self.rgDark.on];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate restyleShowing:[[RGAppearanceViewController alloc] init]];
    });
}

- (void)glossChanged {
    [RGTheme setGlossyBubbles:self.rgGloss.on];
    touched();
    [[NSNotificationCenter defaultCenter] postNotificationName:RGLookChanged object:nil];
}

- (void)ownThemesChanged {
    [RGAppearance setChatThemes:self.rgOwnThemes.on];
    touched();
}

- (void)emojiChanged {
    [RGTheme setSmallEmoji:!self.rgEmoji.on];
    touched();
}

- (void)snowChanged {
    [RGTheme setSnowOn:self.rgSnow.on];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"RGSnowChanged" object:nil];
}

- (void)textSlid {
    float v = roundf(self.rgText.slider.value);
    if (fabsf(v - [RGAppearance textSize]) < 0.5f) return;
    [RGAppearance setTextSize:v];
    touched();
}

- (void)cornersSlid {
    float v = roundf(self.rgCorners.slider.value);
    if (fabsf(v - [RGAppearance radius]) < 0.5f) return;
    [RGAppearance setRadius:v];
    touched();
}

#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return kSecs; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == kThemeSec) return 2;
    if (section == kChatSec) return 6;
    if (section == kOtherSec) return [RGTheme snowSeason] ? 3 : 2;
    return [RGAppearance isDefault] ? 0 : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == kChatSec) return RGL(@"Chat");
    return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == kOtherSec && [RGTheme snowSeason])
        return [NSString stringWithFormat:@"%@ %@", RGL(@"Chats' themes: a chat's own background and colors, when it has them in Telegram."),
                RGL(@"A message that is just one emoji shows it big and animated, like Telegram. Off: as a regular emoji. Winter snow: snow in the chat list's bar for the holidays (December and January).")];
    if (section == kOtherSec)
        return [NSString stringWithFormat:@"%@ %@", RGL(@"Chats' themes: a chat's own background and colors, when it has them in Telegram."),
                RGL(@"A message that is just one emoji shows it big and animated, like Telegram. Off: as a regular emoji.")];
    if (section == kResetSec && ![RGAppearance isDefault]) return RGL(@"Colors and the background for this theme; the sizes for both.");
    return nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForHeaderInSection:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForHeaderInSection:section], YES);
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.section == kThemeSec && indexPath.row == 1 ? 92 : 44;
}

// 1.19.1: the app's color, a row of circles under its name; a tap makes
// the screens again in it (like the dark theme), back here.
- (void)appColorsIn:(UITableViewCell *)cell {
    cell.textLabel.text = nil;
    CGFloat w = self.tableView.bounds.size.width - 20;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(10, 8, w - 20, 24)];
    title.backgroundColor = [UIColor clearColor];
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textColor = RGColor(0x000000, 0xe8eaed);
    title.text = RGL(@"App Color");
    [cell.contentView addSubview:title];
    NSArray *colors = [RGTheme appColors];
    NSArray *names = @[RGL(@"Blue"), RGL(@"Cyan"), RGL(@"Green"), RGL(@"Purple"), RGL(@"Pink"), RGL(@"Red"), RGL(@"Orange"), RGL(@"Graphite")];
    CGFloat step = floorf((w - 8) / colors.count);
    for (NSUInteger i = 0; i < colors.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(4 + i * step + (step - 40) / 2, 38, 40, 44);
        [b setImage:swatch([colors[i][1] unsignedIntValue], (NSInteger)i == [RGTheme appColor], NO) forState:UIControlStateNormal];
        b.accessibilityLabel = i < names.count ? names[i] : nil;
        b.tag = (NSInteger)i;
        [b addTarget:self action:@selector(appColorTapped:) forControlEvents:UIControlEventTouchUpInside];
        [cell.contentView addSubview:b];
    }
}

- (void)appColorTapped:(UIButton *)b {
    if (b.tag == [RGTheme appColor]) return;
    [RGTheme setAppColor:b.tag];
    [RGChatViewController clearMemory];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate restyleShowing:[[RGAppearanceViewController alloc] init]];
    });
}

- (NSString *)backgroundName {
    NSString *kind = RGStr([RGAppearance background][@"kind"]);
    if ([kind isEqual:@"color"]) return RGL(@"Color");
    if ([kind isEqual:@"gradient"]) return RGL(@"Gradient");
    if ([kind isEqual:@"photo"]) return RGL(@"Photo");
    if ([kind isEqual:@"telegram"]) return @"Telegram";
    return RGL(@"Default");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSInteger s = indexPath.section, r = indexPath.row;
    if (s == kChatSec && r == 3) return self.rgText;
    if (s == kChatSec && r == 4) return self.rgCorners;
    // (Value1 lays its label out at the left whatever its alignment: the
    // centered Reset row is a default one.)
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:s == kResetSec ? UITableViewCellStyleDefault : UITableViewCellStyleValue1 reuseIdentifier:nil];
    if (s == kThemeSec && r == 1) {
        cell.textLabel.text = RGL(@"App Color");
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        [self appColorsIn:cell];
    } else if (s == kThemeSec) {
        cell.textLabel.text = RGL(@"Dark theme");
        cell.accessoryView = self.rgDark;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (s == kChatSec && r == 5) {
        cell.textLabel.text = RGL(@"Glossy bubbles");
        cell.accessoryView = self.rgGloss;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (s == kChatSec) {
        cell.textLabel.text = @[RGL(@"Chat Background"), RGL(@"Your Bubbles"), RGL(@"Their Bubbles")][r];
        cell.detailTextLabel.text = r == 0 ? [self backgroundName]
            : [RGAppearance bubbleColor:r == 1] ? RGL(@"Custom") : RGL(@"Default");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if (s == kOtherSec) {
        cell.textLabel.text = @[RGL(@"Chats' themes"), RGL(@"Big animated emoji"), RGL(@"Winter snow")][r];
        cell.accessoryView = @[self.rgOwnThemes, self.rgEmoji, self.rgSnow][r];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.textLabel.text = RGL(@"Reset to Default");
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = RGColor(0xd9383a, 0xff6b6b);
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger s = indexPath.section, r = indexPath.row;
    if (s == kChatSec && r == 0) [self.navigationController pushViewController:[[RGBackgroundViewController alloc] init] animated:YES];
    else if (s == kChatSec && r <= 2) [self.navigationController pushViewController:[[RGBubbleColorViewController alloc] initOut:r == 1] animated:YES];
    else if (s == kResetSec) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:RGL(@"Cancel")
                                             destructiveButtonTitle:RGL(@"Reset to Default") otherButtonTitles:nil];
        [sheet showInView:self.view.window];
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index != sheet.destructiveButtonIndex) return;
    [RGAppearance reset];
    [RGBackgroundViewController dropUnusedPhotos];
    touched();
    self.rgText.slider.value = [RGAppearance textSize];
    self.rgCorners.slider.value = [RGAppearance radius];
    [self.tableView reloadData];
}

@end
