#import "RGPlayer.h"
#import "RGMedia.h"
#import "RGLang.h"
#import "RGTheme.h"
#import "RGImages.h"
#import "RGNowPlaying.h"

static const CGFloat kCover = 180;
static const CGFloat kHeadH = 350;

@interface RGPlayerViewController () <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *rgTable;
@property (nonatomic, strong) UIImageView *rgCover;
@property (nonatomic, strong) UILabel *rgTitle, *rgArtist, *rgElapsed, *rgLeft;
@property (nonatomic, strong) UISlider *rgSlider;
@property (nonatomic, strong) UIButton *rgPrev, *rgToggle, *rgNext;
@property (nonatomic, assign) BOOL rgSliding;
@property (nonatomic, copy) NSString *rgShownKey;     // the song the header shows
@property (nonatomic, assign) NSUInteger rgShownCount;
@property (nonatomic, weak) UINavigationController *rgFrom;
@property (nonatomic, strong) NSDictionary *rgLast;   // the song shown (stays while the next one loads, or after it stopped)
@end

@implementation RGPlayerViewController

+ (void)showFrom:(UINavigationController *)nav {
    if (!nav || nav.presentedViewController) return;
    RGPlayerViewController *player = [[RGPlayerViewController alloc] init];
    player.rgFrom = nav;
    UINavigationController *wrap = [[UINavigationController alloc] initWithRootViewController:player];
    wrap.navigationBar.barStyle = nav.navigationBar.barStyle;
    wrap.navigationBar.tintColor = nav.navigationBar.tintColor;
    [wrap.navigationBar setBackgroundImage:[nav.navigationBar backgroundImageForBarMetrics:UIBarMetricsDefault] forBarMetrics:UIBarMetricsDefault];
    [nav presentViewController:wrap animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = RGL(@"Music");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Done") style:UIBarButtonItemStyleDone
        target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Show in Chat") style:UIBarButtonItemStyleBordered
        target:self action:@selector(showInChat)];
    UIColor *back = RGColor(0xf4f5f7, 0x161b21);
    self.view.backgroundColor = back;
    CGFloat w = self.view.bounds.size.width;

    UITableView *table = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    table.dataSource = self;
    table.delegate = self;
    table.rowHeight = 52;
    table.backgroundColor = back;
    table.separatorColor = RGColor(0xdde1e5, 0x29313a);
    [self.view addSubview:table];
    self.rgTable = table;

    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, kHeadH)];
    head.backgroundColor = back;
    UIImageView *cover = [[UIImageView alloc] initWithFrame:CGRectMake(floorf((w - kCover) / 2), 16, kCover, kCover)];
    cover.contentMode = UIViewContentModeScaleAspectFill;
    cover.clipsToBounds = YES;
    cover.layer.cornerRadius = 6;
    [head addSubview:cover];
    self.rgCover = cover;
    self.rgTitle = [self label:[UIFont boldSystemFontOfSize:17] color:RGColor(0x1d2733, 0xe8eaed) frame:CGRectMake(16, 206, w - 32, 22)];
    self.rgArtist = [self label:[UIFont systemFontOfSize:14] color:RGColor(0x7b8a99, 0x8b96a2) frame:CGRectMake(16, 228, w - 32, 18)];
    [head addSubview:self.rgTitle];
    [head addSubview:self.rgArtist];
    UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(18, 252, w - 36, 24)];
    slider.minimumTrackTintColor = RGColor(0x3a84cf, 0x6fb0f0);
    [slider addTarget:self action:@selector(slideBegan) forControlEvents:UIControlEventTouchDown];
    [slider addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(slideEnded) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [head addSubview:slider];
    self.rgSlider = slider;
    self.rgElapsed = [self label:[UIFont systemFontOfSize:12] color:RGColor(0x7b8a99, 0x8b96a2) frame:CGRectMake(20, 278, 80, 14)];
    self.rgElapsed.textAlignment = NSTextAlignmentLeft;
    self.rgLeft = [self label:[UIFont systemFontOfSize:12] color:RGColor(0x7b8a99, 0x8b96a2) frame:CGRectMake(w - 100, 278, 80, 14)];
    self.rgLeft.textAlignment = NSTextAlignmentRight;
    [head addSubview:self.rgElapsed];
    [head addSubview:self.rgLeft];
    self.rgPrev = [self button:@selector(prevTapped) frame:CGRectMake(floorf(w / 2) - 106, 294, 60, 48)];
    self.rgToggle = [self button:@selector(toggleTapped) frame:CGRectMake(floorf(w / 2) - 30, 294, 60, 48)];
    self.rgNext = [self button:@selector(nextTapped) frame:CGRectMake(floorf(w / 2) + 46, 294, 60, 48)];
    for (UIButton *b in @[self.rgPrev, self.rgToggle, self.rgNext]) [head addSubview:b];
    UIColor *on = RGColor(0x1d2733, 0xe8eaed), *off = RGColor(0xc2c8ce, 0x3d4650);
    [self.rgPrev setImage:[RGPlayerViewController icon:@"prev" color:on] forState:UIControlStateNormal];
    [self.rgPrev setImage:[RGPlayerViewController icon:@"prev" color:off] forState:UIControlStateDisabled];
    [self.rgNext setImage:[RGPlayerViewController icon:@"next" color:on] forState:UIControlStateNormal];
    [self.rgNext setImage:[RGPlayerViewController icon:@"next" color:off] forState:UIControlStateDisabled];
    table.tableHeaderView = head;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed) name:RGMediaChanged object:nil];
    [self changed];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UILabel *)label:(UIFont *)font color:(UIColor *)color frame:(CGRect)frame {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.font = font;
    l.textColor = color;
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

- (UIButton *)button:(SEL)action frame:(CGRect)frame {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.showsTouchWhenHighlighted = YES;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// Drawn icons: ⏮ ⏭ (a bar and two triangles), play, pause.
+ (UIImage *)icon:(NSString *)kind color:(UIColor *)color {
    BOOL big = [kind isEqual:@"play"] || [kind isEqual:@"pause"];
    CGFloat s = big ? 34 : 28;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), NO, 0);
    [color setFill];
    if ([kind isEqual:@"play"]) {
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(8, 4)]; [p addLineToPoint:CGPointMake(30, 17)]; [p addLineToPoint:CGPointMake(8, 30)]; [p closePath];
        [p fill];
    } else if ([kind isEqual:@"pause"]) {
        UIRectFill(CGRectMake(7, 5, 7, 24));
        UIRectFill(CGRectMake(20, 5, 7, 24));
    } else {
        BOOL next = [kind isEqual:@"next"];
        CGFloat (^X)(CGFloat) = ^CGFloat(CGFloat x) { return next ? s - x : x; };
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(X(14), 7)]; [p addLineToPoint:CGPointMake(X(4), 14)]; [p addLineToPoint:CGPointMake(X(14), 21)]; [p closePath];
        [p moveToPoint:CGPointMake(X(24), 7)]; [p addLineToPoint:CGPointMake(X(14), 14)]; [p addLineToPoint:CGPointMake(X(24), 21)]; [p closePath];
        [p fill];
        UIRectFill(CGRectMake(next ? s - 5 : 2.5f, 7, 2.5f, 14));
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// No cover: a drawn note on a soft square.
+ (UIImage *)placeholder {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(kCover, kCover), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[] = { 0.45, 0.64, 0.86, 1,   0.27, 0.45, 0.72, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointMake(0, 0), CGPointMake(kCover, kCover), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    // (1.16.1) Two beamed eighth notes: tilted heads, stems, a beam.
    [[UIColor colorWithWhite:1 alpha:0.92] setFill];
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    for (NSInteger k = 0; k < 2; k++) {
        CGFloat hx = k ? 106 : 58, hy = k ? 112 : 124;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, hx, hy);
        CGContextRotateCTM(ctx, -0.42);
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(-15, -10.5, 30, 21)] fill];
        CGContextRestoreGState(ctx);
        UIRectFill(CGRectMake(hx + 8.5, hy - 70, 5.5, 68));
    }
    UIBezierPath *beam = [UIBezierPath bezierPath];
    [beam moveToPoint:CGPointMake(66.5, 54)];
    [beam addLineToPoint:CGPointMake(120, 42)];
    [beam addLineToPoint:CGPointMake(120, 55)];
    [beam addLineToPoint:CGPointMake(66.5, 67)];
    [beam closePath];
    [beam fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (NSString *)songOf:(NSDictionary *)m {
    if ([m[@"song"] isKindOfClass:[NSString class]] && [m[@"song"] length]) return m[@"song"];
    if ([m[@"name"] isKindOfClass:[NSString class]] && [m[@"name"] length]) return m[@"name"];
    return RGL(@"Unknown Track");
}

+ (NSString *)artistOf:(NSDictionary *)m {
    return [m[@"artist"] isKindOfClass:[NSString class]] && [m[@"artist"] length] ? m[@"artist"] : RGL(@"Unknown Artist");
}

+ (NSString *)clock:(NSTimeInterval)t {
    long s = (long)MAX(0, floor(t + 0.5));
    return s >= 3600 ? [NSString stringWithFormat:@"%ld:%02ld:%02ld", s / 3600, (s / 60) % 60, s % 60]
        : [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

// What plays changed (also ten times a second while it plays).
- (void)changed {
    RGMedia *media = [RGMedia shared];
    // (Nothing plays between two songs while the next one downloads, or
    // once stopped: the last one stays, a tap on play starts it again.)
    NSDictionary *m = media.currentMedia ?: self.rgLast;
    if (!m) return;
    self.rgLast = m;
    NSString *key = [RGMedia keyOf:m];
    if (![key isEqualToString:self.rgShownKey]) {
        self.rgShownKey = key;
        self.rgTitle.text = [RGPlayerViewController songOf:m];
        self.rgArtist.text = [RGPlayerViewController artistOf:m];
        self.rgCover.image = [RGPlayerViewController placeholder];
        NSString *cover = [m[@"cover"] isKindOfClass:[NSString class]] ? m[@"cover"] : nil;
        if (cover) {
            __weak RGPlayerViewController *weakSelf = self;
            [RGImages full:cover done:^(UIImage *image) {
                RGPlayerViewController *me = weakSelf;
                if (me && image && [me.rgShownKey isEqualToString:key]) me.rgCover.image = image;
            }];
        }
        [self.rgTable reloadData];   // (1.16.1: stays at the top, where the controls are)
    } else if (media.playlist.count != self.rgShownCount) [self.rgTable reloadData];
    self.rgShownCount = media.playlist.count;
    BOOL playing = [media isPlaying:m];
    UIColor *on = RGColor(0x1d2733, 0xe8eaed);
    [self.rgToggle setImage:[RGPlayerViewController icon:playing ? @"pause" : @"play" color:on] forState:UIControlStateNormal];
    self.rgPrev.enabled = [media hasPrevious] || playing;
    self.rgNext.enabled = [media hasNext];
    NSTimeInterval d = [media audioDuration] ?: [m[@"duration"] doubleValue], t = [media audioTime];
    if (!self.rgSliding) self.rgSlider.value = d > 0 ? t / d : 0;
    if (self.rgSliding) t = self.rgSlider.value * d;
    self.rgElapsed.text = [RGPlayerViewController clock:t];
    self.rgLeft.text = [@"-" stringByAppendingString:[RGPlayerViewController clock:MAX(0, d - t)]];
}

- (void)slideBegan { self.rgSliding = YES; }
- (void)slid { [self changed]; }
- (void)slideEnded {
    self.rgSliding = NO;
    [[RGMedia shared] seekTo:self.rgSlider.value];
}

- (void)prevTapped { [[RGMedia shared] playPrevious]; }
- (void)nextTapped { [[RGMedia shared] playNext]; }
- (void)toggleTapped {
    NSDictionary *m = [RGMedia shared].currentMedia ?: self.rgLast;
    if (m) [[RGMedia shared] toggle:m];
}

- (void)showInChat {
    UINavigationController *from = self.rgFrom;
    NSDictionary *m = [RGMedia shared].currentMedia ?: self.rgLast;
    [self dismissViewControllerAnimated:YES completion:^{ [RGNowPlaying showMessageOf:m in:from]; }];
}

- (void)close {
    if (self.presentingViewController || self.navigationController.presentingViewController)
        [self.navigationController dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - the playlist

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return [RGMedia shared].playlist.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"song"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"song"];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
        cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
    }
    NSArray *list = [RGMedia shared].playlist;
    NSDictionary *m = indexPath.row < (NSInteger)list.count ? list[indexPath.row] : nil;
    BOOL current = indexPath.row == [RGMedia shared].playlistIndex;
    cell.textLabel.text = [RGPlayerViewController songOf:m];
    NSString *time = [m[@"duration"] doubleValue] > 0 ? [RGPlayerViewController clock:[m[@"duration"] doubleValue]] : @"";
    cell.detailTextLabel.text = time.length ? [NSString stringWithFormat:@"%@ · %@", [RGPlayerViewController artistOf:m], time] : [RGPlayerViewController artistOf:m];
    cell.textLabel.textColor = current ? RGColor(0x2a74c4, 0x8fc1f2) : RGColor(0x1d2733, 0xe8eaed);
    cell.detailTextLabel.textColor = RGColor(0x7b8a99, 0x8b96a2);
    cell.textLabel.backgroundColor = cell.detailTextLabel.backgroundColor = [UIColor clearColor];
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = RGColor(0xffffff, 0x1c2229);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray *list = [RGMedia shared].playlist;
    if (indexPath.row >= (NSInteger)list.count) return;
    NSDictionary *m = list[indexPath.row];
    if ([[RGMedia shared] isCurrent:m]) { [[RGMedia shared] toggle:m]; return; }
    [[RGMedia shared] play:m];
}

@end
