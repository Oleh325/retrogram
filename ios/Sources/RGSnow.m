#import "RGSnow.h"
#import <QuartzCore/QuartzCore.h>

static const NSInteger kSnowTag = 0x5e0;

@implementation RGSnow

+ (UIImage *)flake {
    static UIImage *image;
    if (image) return image;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 8), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[] = { 1, 1, 1, 1, 1, 1, 1, 0 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawRadialGradient(c, g, CGPointMake(4, 4), 0, CGPointMake(4, 4), 4, 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.tag = kSnowTag;
        CAEmitterLayer *e = [CAEmitterLayer layer];
        e.emitterShape = kCAEmitterLayerLine;
        e.emitterMode = kCAEmitterLayerOutline;
        e.renderMode = kCAEmitterLayerOldestFirst;
        e.emitterPosition = CGPointMake(frame.size.width / 2, -4);
        e.emitterSize = CGSizeMake(frame.size.width * 1.2f, 1);
        e.contentsScale = [UIScreen mainScreen].scale;
        CAEmitterCell *flake = [CAEmitterCell emitterCell];
        flake.contents = (__bridge id)[RGSnow flake].CGImage;
        flake.birthRate = 7;
        flake.lifetime = 7;
        flake.velocity = 9;
        flake.velocityRange = 5;
        flake.yAcceleration = 2;
        flake.emissionLongitude = M_PI;    // (down)
        flake.emissionRange = M_PI / 6;
        flake.scale = 0.45f;
        flake.scaleRange = 0.3f;
        flake.alphaRange = 0.4f;
        flake.alphaSpeed = -0.08f;
        e.emitterCells = @[flake];
        e.frame = self.bounds;
        // (Already snowing when it shows, not starting from an empty bar.)
        e.beginTime = CACurrentMediaTime() - 6;
        [self.layer addSublayer:e];
    }
    return self;
}

+ (void)showIn:(UINavigationBar *)bar {
    if (!bar || [bar viewWithTag:kSnowTag]) return;
    RGSnow *snow = [[RGSnow alloc] initWithFrame:bar.bounds];
    // Over the bar's background, under its title and buttons.
    [bar insertSubview:snow atIndex:MIN(1, bar.subviews.count)];
}

+ (void)removeFrom:(UINavigationBar *)bar {
    [[bar viewWithTag:kSnowTag] removeFromSuperview];
}

@end
