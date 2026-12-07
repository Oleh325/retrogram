#import "RGPhotoTile.h"
#import "RGTheme.h"
#import "RGLoader.h"
#import "RGImages.h"
#import "RGFormat.h"

// Photos the user loaded in this run (shown again without a tap).
static NSMutableSet *loadedPhotos(void) {
    static NSMutableSet *set;
    if (!set) set = [NSMutableSet set];
    return set;
}

@interface RGPhotoTile ()
@property (nonatomic, strong, readwrite) NSDictionary *photo;
@property (nonatomic, strong) UIImageView *rgPlay;          // video tiles, once their preview shows
@property (nonatomic, strong) RGLoader *rgLoader;          // arrow / ring with ✕ (0.5.6)
@property (nonatomic, assign) UIEdgeInsets rgCorners;
@property (nonatomic, assign) BOOL rgShown;                 // the real picture is up
@end

// Photos whose download the user stopped (the loader's ✕): they don't
// start again by themselves (scrolling back, or later auto-download),
// only from a tap.
static NSMutableSet *cancelledPhotos(void) {
    static NSMutableSet *set;
    if (!set) set = [NSMutableSet set];
    return set;
}

@implementation RGPhotoTile

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = YES;
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
        _rgLoader = [[RGLoader alloc] initWithSide:40];
        __weak RGPhotoTile *weakSelf = self;
        _rgLoader.onStart = ^{ [weakSelf startByHand]; };
        _rgLoader.onCancel = ^{ [weakSelf cancel]; };
        [self addSubview:_rgLoader];
        _rgPlay = [[UIImageView alloc] initWithImage:[RGFormat videoMarkImage]];
        [self addSubview:_rgPlay];
    }
    return self;
}

- (void)showPhoto:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners {
    self.photo = photo;
    self.rgCorners = corners;
    self.frame = frame;
    self.rgLoader.center = CGPointMake(roundf(frame.size.width / 2), roundf(frame.size.height / 2));
    self.rgPlay.center = self.rgLoader.center;
    self.rgPlay.hidden = YES;
    NSString *src = photo[@"src"];
    UIImage *have = [RGImages cachedPhoto:src size:frame.size corners:corners];
    self.rgShown = have != nil;
    if (have) {
        self.image = have;
        self.rgLoader.rgState = RGLoaderHidden;
        self.rgPlay.hidden = ![photo[@"video"] boolValue];
        return;
    }
    self.image = [RGImages mini:photo[@"mini"] size:frame.size corners:corners] ?: [self blank:frame.size corners:corners];
    if (!src.length) {           // a video without a preview picture
        self.rgLoader.rgState = RGLoaderHidden;
        self.rgPlay.hidden = ![photo[@"video"] boolValue];
        return;
    }
    if ([RGImages isLoading:src]) {   // (still on its way: the ring again)
        self.rgLoader.rgState = RGLoaderLoading;
        [self load];
        return;
    }
    BOOL cancelled = [cancelledPhotos() containsObject:src];
    BOOL known = !cancelled && ([loadedPhotos() containsObject:src] || [photo[@"cached"] boolValue] || [RGImages haveFile:src]);
    // Auto-download (0.6.2, Settings): loads as it comes into view, with
    // the ring and its ✕; one stopped by hand waits for a tap.
    BOOL automatic = !known && !cancelled && [RGTheme autoDownload];
    self.rgLoader.rgState = known ? RGLoaderHidden : automatic ? RGLoaderLoading : RGLoaderDownload;
    if (known || automatic) [self load];
}

// A gray box while there's nothing to show (one per size and corners).
- (UIImage *)blank:(CGSize)size corners:(UIEdgeInsets)k {
    static NSCache *blanks;
    if (!blanks) blanks = [[NSCache alloc] init];
    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f|%.0f|%d", size.width, size.height, MAX(k.top, k.left), RGThemeIndex];
    UIImage *have = [blanks objectForKey:key];
    if (have) return have;
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    [RGColor(0xb9c6d2, 0x2a323c) setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:MAX(k.top, k.left)] fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [blanks setObject:image forKey:key];
    return image;
}

- (void)load {
    NSDictionary *photo = self.photo;
    NSString *src = photo[@"src"];
    if (!src.length) return;
    [loadedPhotos() addObject:src];
    __weak RGPhotoTile *weakSelf = self;
    [RGImages photo:src size:self.frame.size corners:self.rgCorners done:^(UIImage *image) {
        RGPhotoTile *me = weakSelf;
        if (!me || me.photo != photo) return;   // the tile shows another photo now
        if (!image) {
            // Failed or stopped: the arrow again, for another try.
            [loadedPhotos() removeObject:src];
            me.rgLoader.rgState = RGLoaderDownload;
            return;
        }
        me.image = image;
        me.rgLoader.rgState = RGLoaderHidden;
        me.rgPlay.hidden = ![photo[@"video"] boolValue];
        me.rgShown = YES;
    }];
}

- (void)startByHand {
    NSString *src = self.photo[@"src"];
    if (!src.length) return;
    [cancelledPhotos() removeObject:src];
    self.rgLoader.rgState = RGLoaderLoading;
    [self load];
}

- (void)cancel {
    NSString *src = self.photo[@"src"];
    if (!src.length) return;
    [cancelledPhotos() addObject:src];
    [loadedPhotos() removeObject:src];
    self.rgLoader.rgState = RGLoaderDownload;
    [RGImages cancel:src];
}

- (void)tapped {
    if (!self.photo) return;
    if (self.rgShown) {
        if (self.onOpen) self.onOpen(self);
    } else if (self.rgLoader.rgState == RGLoaderDownload) {
        [self startByHand];
    }
}

@end
