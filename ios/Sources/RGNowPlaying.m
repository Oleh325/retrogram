#import "RGLang.h"
#import "RGNowPlaying.h"
#import "RGPlayer.h"
#import "RGEmojiLabel.h"
#import "RGMedia.h"
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGChatViewController.h"
#import "RGPhotoTile.h"
#import <AVFoundation/AVFoundation.h>

#import <objc/runtime.h>

static const CGFloat kStripHeight = 36;
static char kInsetKey;   // on a scroll view: the room it was given

// iOS 6 gives a navigation bar the touches a few points below it, even
// over another view: taps on the strip opened the chat's info or went
// Back. While the strip shows, the bar takes only its own.
@interface RGNavBar : UINavigationBar
@end

@implementation RGNavBar
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if ([RGNowPlaying height] > 0 && point.y >= self.bounds.size.height) return NO;
    return [super pointInside:point withEvent:event];
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if ([RGNowPlaying height] > 0 && point.y >= self.bounds.size.height) return nil;
    return [super hitTest:point withEvent:event];
}
@end

@interface RGNowPlaying () <UINavigationControllerDelegate>
@property (nonatomic, weak) UINavigationController *rgNav;
@property (nonatomic, strong) UIButton *rgToggle, *rgClose, *rgSpeed;
@property (nonatomic, copy) NSString *rgSpeedShown;   // 1.10.8: the label drawn on rgSpeed
@property (nonatomic, strong) UILabel *rgLabel;
@property (nonatomic, copy) NSString *rgKey;      // the media shown
@property (nonatomic, assign) BOOL rgShown;
@property (nonatomic, assign) NSInteger rgIcon;   // -1: none drawn yet, 0: ▶, 1: ❚❚
@property (nonatomic, strong) UIView *rgProgress;  // how far it has played
@property (nonatomic, strong) NSHashTable *rgTiles;   // tiles showing the video message now
@property (nonatomic, strong) UIView *rgCircle;       // the floating circle (1.8.0)
@property (nonatomic, strong) NSTimer *rgCircleTimer;   // where the tiles are, 4 times a second
@property (nonatomic, assign) NSTimeInterval rgWantSince;   // none on screen since
@end

@implementation RGNowPlaying

+ (RGNowPlaying *)shared {
    static RGNowPlaying *strip;
    if (!strip) strip = [[RGNowPlaying alloc] initWithFrame:CGRectMake(0, 0, 320, kStripHeight)];
    return strip;
}

+ (void)attach:(UINavigationController *)nav {
    RGNowPlaying *s = [self shared];
    s.rgNav = nav;
    nav.delegate = s;
    if ([nav.navigationBar class] == [UINavigationBar class]) object_setClass(nav.navigationBar, [RGNavBar class]);
    [s restyle];
    [s removeFromSuperview];
    s.rgShown = NO;
    s.rgKey = nil;
    [s update];
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _rgToggle = [UIButton buttonWithType:UIButtonTypeCustom];
        // (Big tap areas: the whole height, 56 pt wide.)
        _rgToggle.frame = CGRectMake(0, 0, 56, kStripHeight);
        [_rgToggle addTarget:self action:@selector(toggleTapped) forControlEvents:UIControlEventTouchUpInside];
        _rgClose = [UIButton buttonWithType:UIButtonTypeCustom];
        _rgClose.frame = CGRectMake(frame.size.width - 56, 0, 56, kStripHeight);
        _rgClose.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [_rgClose addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];
        _rgLabel = [[RGEmojiLabel alloc] initWithFrame:CGRectMake(50, 0, frame.size.width - 50 - 56, kStripHeight)];
        _rgLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _rgLabel.backgroundColor = [UIColor clearColor];
        _rgLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        // 1.10.8: the speed (voice and video messages), left of ✕.
        _rgSpeed = [UIButton buttonWithType:UIButtonTypeCustom];
        _rgSpeed.frame = CGRectMake(frame.size.width - 56 - 40, 0, 44, kStripHeight);
        _rgSpeed.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        _rgSpeed.accessibilityLabel = RGL(@"Playback speed");
        [_rgSpeed addTarget:self action:@selector(speedTapped) forControlEvents:UIControlEventTouchUpInside];
        for (UIView *v in @[_rgToggle, _rgLabel, _rgSpeed, _rgClose]) [self addSubview:v];
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, kStripHeight - 1, frame.size.width, 1)];
        line.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        line.tag = 7;
        [self addSubview:line];
        // (1.8.0) The blue line along the bottom: how far it has played.
        _rgProgress = [[UIView alloc] initWithFrame:CGRectMake(0, kStripHeight - 2, 0, 2)];
        _rgProgress.userInteractionEnabled = NO;
        [self addSubview:_rgProgress];
        _rgIcon = -1;
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(stripTapped)]];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mediaChanged:) name:RGMediaChanged object:nil];
    }
    return self;
}

// The theme's colors (a theme change makes a new navigation controller).
- (void)restyle {
    self.backgroundColor = RGColor(0xf7f8fa, 0x1b2128);
    [self viewWithTag:7].backgroundColor = RGColor(0xd0d4d9, 0x0b0f14);
    [self.rgClose setImage:[RGNowPlaying closeImage:RGColor(0x8a96a3, 0x8b96a2)] forState:UIControlStateNormal];
    self.rgIcon = -1;   // (drawn again on the next update)
    self.rgSpeedShown = nil;
    self.rgProgress.backgroundColor = RGColor(0x3a84cf, 0x6fb0f0);
    self.rgKey = nil;
}

#pragma mark - showing

- (void)mediaChanged:(NSNotification *)note {
    [self update];
}

- (void)update {
    NSDictionary *media = [RGMedia shared].currentMedia;
    if (!media) {
        // (A moment's wait: the next voice message starts right after one
        // ends, and the bar shouldn't jump in between.)
        if (self.rgShown) {
            [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideIfIdle) object:nil];
            [self performSelector:@selector(hideIfIdle) withObject:nil afterDelay:0.6];
        }
        return;
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(hideIfIdle) object:nil];
    BOOL playing = [[RGMedia shared] isPlaying:media];
    float progress = MAX(0, MIN(1, [[RGMedia shared] audioProgress]));
    self.rgProgress.frame = CGRectMake(0, kStripHeight - 2, roundf(self.bounds.size.width * progress), 2);
    if (playing != self.rgIcon) {
        self.rgIcon = playing;
        [self.rgToggle setImage:[RGNowPlaying toggleImage:playing color:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateNormal];
    }
    // (1.10.8) The speed pill, for voice and video messages.
    BOOL speed = [RGMedia speedApplies:media];
    self.rgSpeed.hidden = !speed;
    CGFloat right = self.bounds.size.width - 56 - (speed ? 40 : 0);
    self.rgLabel.frame = CGRectMake(50, 0, right - 50, kStripHeight);
    NSString *label = [RGMedia speedLabel];
    if (speed && ![label isEqualToString:self.rgSpeedShown]) {
        self.rgSpeedShown = label;
        // (1x gray, like ✕; faster blue.)
        UIColor *color = [RGMedia speed] == 1 ? RGColor(0x8a96a3, 0x8b96a2) : RGColor(0x3a84cf, 0x6fb0f0);
        [self.rgSpeed setImage:[RGNowPlaying speedImage:label color:color] forState:UIControlStateNormal];
    }
    NSString *key = [RGMedia keyOf:media];
    if (![key isEqualToString:self.rgKey]) {
        self.rgKey = key;
        self.rgLabel.attributedText = [RGNowPlaying lineFor:media];
    }
    if (!self.rgShown) [self setStripShown:YES];

}

- (void)hideIfIdle {
    if (![RGMedia shared].currentMedia) [self setStripShown:NO];
}

+ (BOOL)circleShown {
    RGNowPlaying *s = [self shared];
    return s.rgCircle.superview != nil;
}

+ (void)tile:(UIView *)tile showsVideo:(BOOL)shows {
    RGNowPlaying *s = [self shared];
    if (!s.rgTiles) s.rgTiles = [NSHashTable weakObjectsHashTable];
    if (shows) [s.rgTiles addObject:tile];
    else [s.rgTiles removeObject:tile];
}

// A tile showing it is on screen: in a window, below the strip, at least
// 30 pt of it (rows kept aside by the table count as off screen).
- (BOOL)tileOnScreen {
    UIWindow *w = self.window;
    if (!w) return NO;
    CGFloat top = CGRectGetMaxY([self convertRect:self.bounds toView:nil]);
    CGRect visible = CGRectMake(0, top, w.bounds.size.width, w.bounds.size.height - top);
    for (UIView *t in self.rgTiles) {
        if (t.window != w || t.hidden) continue;
        BOOL shown = YES;
        for (UIView *v = t.superview; v; v = v.superview) if (v.hidden || v.alpha < 0.01) shown = NO;
        if (!shown) continue;
        CGRect r = CGRectIntersection([t convertRect:t.bounds toView:nil], visible);
        if (!CGRectIsNull(r) && r.size.height >= 30) return YES;
    }
    return NO;
}

// The floating circle: a video message playing with sound that no tile
// shows on screen (scrolled away, or another screen), under the strip on
// the right. The player is hooked to it only while it shows (iOS 6 runs
// few video pipelines at once: a hidden one kept the next video message
// from playing), after a second off screen (no flicker while the list
// follows), and its circle is a small mask (100 pt).
- (void)placeCircle {
    NSDictionary *media = [RGMedia shared].currentMedia;
    AVPlayer *player = [media[@"kind"] isEqual:@"note"] ? [[RGMedia shared] videoPlayerFor:media] : nil;
    BOOL want = player && self.rgShown && self.superview && ![self tileOnScreen];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (!want) {
        self.rgWantSince = 0;
        if (self.rgCircle.superview) {
            AVPlayerLayer *l = [RGMedia shared].videoLayer;
            if (l.superlayer && l.superlayer == self.rgCircle.layer) [l removeFromSuperlayer];
            [self.rgCircle removeFromSuperview];
            // (Back to the tile on screen.)
            for (UIView *t in self.rgTiles) if ([t isKindOfClass:[RGPhotoTile class]]) [(RGPhotoTile *)t takeVideo];
        }
        return;
    }
    if (!self.rgWantSince) self.rgWantSince = now;
    if (!self.rgCircle.superview && now - self.rgWantSince < 1.0) return;
    const CGFloat side = 96;
    if (!self.rgCircle) {
        UIView *c = [[UIView alloc] initWithFrame:CGRectMake(0, 0, side, side)];
        c.backgroundColor = [UIColor blackColor];
        c.layer.cornerRadius = side / 2;
        c.layer.masksToBounds = YES;
        // (A tap plays / pauses it; the strip goes to the message.)
        [c addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleTapped)]];
        self.rgCircle = c;
    }
    UIView *host = self.superview;
    CGRect f = CGRectMake(host.bounds.size.width - side - 8, CGRectGetMaxY(self.frame) + 8, side, side);
    if (!CGRectEqualToRect(self.rgCircle.frame, f)) self.rgCircle.frame = f;
    AVPlayerLayer *l = [RGMedia shared].videoLayer;
    if (l && l.superlayer != self.rgCircle.layer) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        l.frame = self.rgCircle.bounds;
        [self.rgCircle.layer addSublayer:l];
        [CATransaction commit];
    }
    // (1.10.4: on the strip's layer, just above it, under sheets like the
    // message menu.)
    NSArray *subs = host.subviews;
    NSUInteger mine = [subs indexOfObject:self];
    if (self.rgCircle.superview != host || mine == NSNotFound || [subs indexOfObject:self.rgCircle] != mine + 1)
        [host insertSubview:self.rgCircle aboveSubview:self];
}

+ (CGFloat)height {
    RGNowPlaying *s = [self shared];
    return s.rgShown ? kStripHeight : 0;
}

+ (void)hostMoved {
    [[self shared] place:[self shared].rgNav.topViewController];
}

- (void)setStripShown:(BOOL)shown {
    self.rgShown = shown;
    UINavigationController *nav = self.rgNav;
    for (UIViewController *vc in nav.viewControllers) [self makeRoomIn:vc];
    [self.rgCircleTimer invalidate];
    self.rgCircleTimer = nil;
    if (shown) {
        self.rgCircleTimer = [NSTimer timerWithTimeInterval:0.25 target:self selector:@selector(placeCircle) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:self.rgCircleTimer forMode:NSRunLoopCommonModes];
    }
    if (shown) [self place:nav.topViewController];
    else {
        [self removeFromSuperview];
        self.rgKey = nil;
    }
    [self placeCircle];
}

// Room for the strip: a host lays itself out; a table (or the scroll view
// a screen is) gets it as its top inset, given or taken back once.
- (void)makeRoomIn:(UIViewController *)vc {
    if (![vc isViewLoaded]) return;
    if ([vc conformsToProtocol:@protocol(RGNowPlayingHost)]) {
        [(id<RGNowPlayingHost>)vc nowPlayingResized];
        return;
    }
    if (![vc.view isKindOfClass:[UIScrollView class]]) return;
    UIScrollView *sv = (UIScrollView *)vc.view;
    CGFloat given = [objc_getAssociatedObject(sv, &kInsetKey) floatValue];
    CGFloat want = self.rgShown ? kStripHeight : 0;
    if (given == want) return;
    UIEdgeInsets in = sv.contentInset, bars = sv.scrollIndicatorInsets;
    in.top += want - given;
    bars.top += want - given;
    BOOL atTop = sv.contentOffset.y <= -sv.contentInset.top + 1;
    sv.contentInset = in;
    sv.scrollIndicatorInsets = bars;
    if (atTop) sv.contentOffset = CGPointMake(sv.contentOffset.x, -in.top);
    objc_setAssociatedObject(sv, &kInsetKey, @(want), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// Over the screen, just under the bar (a host's: lower, under its own).
- (void)place:(UIViewController *)vc {
    if (!self.rgShown) return;
    UINavigationController *nav = self.rgNav;
    CGFloat y = CGRectGetMaxY(nav.navigationBar.frame);
    if ([vc conformsToProtocol:@protocol(RGNowPlayingHost)]) y += [(id<RGNowPlayingHost>)vc nowPlayingOffset];
    self.frame = CGRectMake(0, y, nav.view.bounds.size.width, kStripHeight);
    // (1.10.4: just over the bar, under sheets shown over the screen, like
    // the message menu: on top of everything it covered them.)
    if (self.superview != nav.view || [nav.view.subviews indexOfObject:self] < [nav.view.subviews indexOfObject:nav.navigationBar])
        [nav.view insertSubview:self aboveSubview:nav.navigationBar];
    if (self.rgCircle.superview) [self placeCircle];
}

// New screens get their room; the strip follows the screen shown.
- (void)navigationController:(UINavigationController *)nav willShowViewController:(UIViewController *)vc animated:(BOOL)animated {
    [vc view];
    [self makeRoomIn:vc];
    [self place:vc];
}

- (void)navigationController:(UINavigationController *)nav didShowViewController:(UIViewController *)vc animated:(BOOL)animated {
    [self place:vc];
}

#pragma mark - taps

- (void)toggleTapped {
    NSDictionary *media = [RGMedia shared].currentMedia;
    if (media) [[RGMedia shared] toggle:media];
}

- (void)closeTapped {
    [RGMedia shared].upNext = nil;
    [[RGMedia shared] stopAudio];
    [[RGMedia shared] quietIfIdle];
}

// Music opens the player (1.16.0); voice and video messages the chat.
- (void)stripTapped {
    NSDictionary *current = [RGMedia shared].currentMedia;
    if ([current[@"kind"] isEqual:@"audio"]) { [RGPlayerViewController showFrom:self.rgNav]; return; }
    [RGNowPlaying showCurrentMessage:self.rgNav];
}

// The chat at the message: the open one if it's in the stack, else a new one.
+ (void)showCurrentMessage:(UINavigationController *)nav {
    [self showMessageOf:[RGMedia shared].currentMedia in:nav];
}

+ (void)showMessageOf:(NSDictionary *)media in:(UINavigationController *)nav {
    NSArray *parts = [[media[@"url"] description] componentsSeparatedByString:@"/"];   // /media/<chat>/<msg>
    if (parts.count < 4) return;
    long long chatId = [parts[2] longLongValue], msgId = [parts[3] longLongValue];
    if (!chatId || !msgId || !nav) return;
    for (UIViewController *vc in [nav.viewControllers reverseObjectEnumerator]) {
        if ([vc isKindOfClass:[RGChatViewController class]] && ((RGChatViewController *)vc).rgChatId == chatId) {
            if (nav.topViewController != vc) [nav popToViewController:vc animated:YES];
            [(RGChatViewController *)vc openAt:msgId];
            return;
        }
    }
    NSString *title = [media[@"chatTitle"] isKindOfClass:[NSString class]] ? media[@"chatTitle"] : @"";
    RGChatViewController *chat = [[RGChatViewController alloc] initWithChat:@{ @"id": @(chatId), @"title": title }];
    [chat openAt:msgId];
    [nav pushViewController:chat animated:YES];
}

#pragma mark - drawing

// "Alice  Voice message": the name bold, the kind gray.
+ (NSAttributedString *)lineFor:(NSDictionary *)media {
    NSString *kind = media[@"kind"];
    NSString *what = [kind isEqual:@"note"] ? RGL(@"Video message") : [kind isEqual:@"voice"] ? RGL(@"Voice message")
        : ([media[@"title"] isKindOfClass:[NSString class]] && [media[@"title"] length] ? media[@"title"] : RGL(@"Audio"));
    NSString *who = [media[@"who"] isKindOfClass:[NSString class]] ? media[@"who"] : @"";
    NSMutableAttributedString *line = [[NSMutableAttributedString alloc] init];
    if (who.length) {
        [line appendAttributedString:[[NSAttributedString alloc] initWithString:[who stringByAppendingString:@"  "] attributes:@{
            NSFontAttributeName: [UIFont boldSystemFontOfSize:13], NSForegroundColorAttributeName: RGColor(0x1d2733, 0xe8eaed) }]];
    }
    [line appendAttributedString:[[NSAttributedString alloc] initWithString:what attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: RGColor(0x7b8a99, 0x8b96a2) }]];
    return line;
}

+ (UIImage *)toggleImage:(BOOL)playing color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(16, 16), NO, 0);
    [color setFill];
    if (playing) {
        UIRectFill(CGRectMake(3, 2, 3.5f, 12));
        UIRectFill(CGRectMake(9.5f, 2, 3.5f, 12));
    } else {
        UIBezierPath *t = [UIBezierPath bezierPath];
        [t moveToPoint:CGPointMake(4, 2)];
        [t addLineToPoint:CGPointMake(14, 8)];
        [t addLineToPoint:CGPointMake(4, 14)];
        [t closePath];
        [t fill];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)speedTapped {
    [[RGMedia shared] nextSpeed];
}

// 1.10.8: "1.5x" in a rounded outline, like Telegram's.
+ (UIImage *)speedImage:(NSString *)label color:(UIColor *)color {
    UIFont *font = [UIFont boldSystemFontOfSize:12];
    CGSize t = [label sizeWithFont:font];
    CGFloat w = MAX(28, ceilf(t.width) + 10), h = 18;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0);
    [color set];
    UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.75, 0.75, w - 1.5, h - 1.5) cornerRadius:4];
    pill.lineWidth = 1.5;
    [pill stroke];
    [label drawAtPoint:CGPointMake(roundf((w - t.width) / 2), roundf((h - t.height) / 2)) withFont:font];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIImage *)closeImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 12), NO, 0);
    UIBezierPath *x = [UIBezierPath bezierPath];
    [x moveToPoint:CGPointMake(1.5f, 1.5f)];
    [x addLineToPoint:CGPointMake(10.5f, 10.5f)];
    [x moveToPoint:CGPointMake(10.5f, 1.5f)];
    [x addLineToPoint:CGPointMake(1.5f, 10.5f)];
    x.lineWidth = 1.8f;
    x.lineCapStyle = kCGLineCapRound;
    [color setStroke];
    [x stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@end
