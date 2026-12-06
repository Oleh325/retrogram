#import "RGLoader.h"
#import <QuartzCore/QuartzCore.h>
#import "RGFormat.h"

@interface RGLoader ()
@property (nonatomic, assign) CGFloat rgSide;
@property (nonatomic, strong) UIImageView *rgCircle, *rgArrow, *rgRing, *rgCross;
@end

@implementation RGLoader

static UIImage *draw(CGFloat side, void (^paint)(CGContextRef c)) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    paint(UIGraphicsGetCurrentContext());
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// Pictures per size, made once.
+ (NSDictionary *)images:(CGFloat)side {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSNumber *key = @(side);
    if (cache[key]) return cache[key];
    CGFloat k = side / 40;   // the website's sizes are for 40
    UIImage *circle = draw(side, ^(CGContextRef c) {
        CGContextSetFillColorWithColor(c, [UIColor colorWithWhite:0 alpha:0.45].CGColor);
        CGContextFillEllipseInRect(c, CGRectMake(0, 0, side, side));
    });
    UIImage *arrow = [RGFormat icon:@"download" side:roundf(22 * k) color:[UIColor whiteColor]];
    // The ring: nearly as big as the circle (0.5.7), 2.5 wide, faint,
    // with a white quarter on top; turned by an animation.
    CGFloat ringSide = side;
    UIImage *ring = draw(ringSide, ^(CGContextRef c) {
        CGFloat w = 2.5f * k, r = side / 2 - 3 * k - w / 2, mid = side / 2;
        CGContextSetLineWidth(c, w);
        CGContextSetStrokeColorWithColor(c, [UIColor colorWithWhite:1 alpha:0.3].CGColor);
        CGContextStrokeEllipseInRect(c, CGRectMake(mid - r, mid - r, 2 * r, 2 * r));
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetStrokeColorWithColor(c, [UIColor whiteColor].CGColor);
        CGContextAddArc(c, mid, mid, r, -3 * M_PI_4, -M_PI_4, 0);
        CGContextStrokePath(c);
    });
    // The ✕ inside: 14 across (for 40), round ends.
    CGFloat crossSide = roundf(16 * k);
    UIImage *cross = draw(crossSide, ^(CGContextRef c) {
        CGFloat a = 2 * k, b = crossSide - a;
        CGContextSetLineWidth(c, 2.2f * k);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetStrokeColorWithColor(c, [UIColor whiteColor].CGColor);
        CGContextMoveToPoint(c, a, a); CGContextAddLineToPoint(c, b, b);
        CGContextMoveToPoint(c, b, a); CGContextAddLineToPoint(c, a, b);
        CGContextStrokePath(c);
    });
    cache[key] = @{ @"circle": circle, @"arrow": arrow, @"ring": ring, @"cross": cross };
    return cache[key];
}

- (UIImageView *)part:(UIImage *)image {
    UIImageView *v = [[UIImageView alloc] initWithImage:image];
    v.userInteractionEnabled = NO;
    v.center = CGPointMake(self.rgSide / 2, self.rgSide / 2);
    v.frame = CGRectIntegral(v.frame);
    [self addSubview:v];
    return v;
}

- (id)initWithSide:(CGFloat)side {
    if ((self = [super initWithFrame:CGRectMake(0, 0, side, side)])) {
        _rgSide = side;
        NSDictionary *images = [RGLoader images:side];
        _rgCircle = [self part:images[@"circle"]];
        _rgArrow = [self part:images[@"arrow"]];
        _rgRing = [self part:images[@"ring"]];
        _rgCross = [self part:images[@"cross"]];
        // A finger-sized target around the circle.
        [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
        self.rgState = RGLoaderDownload;
    }
    return self;
}

// A bigger area to hit than the circle (44 pt at least).
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.rgState == RGLoaderHidden) return NO;
    CGFloat grow = MAX(0, (44 - self.rgSide) / 2) + 4;
    return CGRectContainsPoint(CGRectInset(self.bounds, -grow, -grow), point);
}

- (void)setRgState:(RGLoaderState)state {
    BOOL spinning = state == RGLoaderLoading || state == RGLoaderBusy;
    BOOL wasSpinning = (_rgState == RGLoaderLoading || _rgState == RGLoaderBusy) && self.rgRing.layer.animationKeys.count;
    _rgState = state;
    self.hidden = state == RGLoaderHidden;
    self.userInteractionEnabled = state == RGLoaderDownload || state == RGLoaderLoading;
    self.rgArrow.hidden = state != RGLoaderDownload;
    self.rgRing.hidden = !spinning;
    self.rgCross.hidden = state != RGLoaderLoading;
    if (spinning) {
        if (!wasSpinning) [self spin];
    } else {
        [self.rgRing.layer removeAnimationForKey:@"spin"];
    }
}

- (void)spin {
    CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation"];
    turn.fromValue = @0;
    turn.toValue = @(2 * M_PI);
    turn.duration = 0.8;
    turn.repeatCount = HUGE_VALF;
    [self.rgRing.layer addAnimation:turn forKey:@"spin"];
}

// A cell coming back on screen (or the app coming back) drops animations.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    BOOL spinning = self.rgState == RGLoaderLoading || self.rgState == RGLoaderBusy;
    if (self.window && spinning && ![self.rgRing.layer animationForKey:@"spin"]) [self spin];
}

- (void)tapped {
    if (self.rgState == RGLoaderDownload && self.onStart) self.onStart();
    else if (self.rgState == RGLoaderLoading && self.onCancel) self.onCancel();
}

@end
