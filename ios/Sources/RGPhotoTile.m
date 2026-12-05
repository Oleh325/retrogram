#import "RGPhotoTile.h"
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
@property (nonatomic, strong) UIImageView *rgDownload;
@property (nonatomic, strong) UIImageView *rgPlay;          // video tiles, once their preview shows
@property (nonatomic, strong) UIActivityIndicatorView *rgSpinner;
@property (nonatomic, assign) UIEdgeInsets rgCorners;
@property (nonatomic, assign) BOOL rgShown;                 // the real picture is up
@end

@implementation RGPhotoTile

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = YES;
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
        _rgDownload = [[UIImageView alloc] initWithImage:[RGFormat downloadButtonImage]];
        _rgSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
        _rgSpinner.hidesWhenStopped = YES;
        _rgSpinner.center = CGPointMake(20, 20);
        [_rgDownload addSubview:_rgSpinner];
        [self addSubview:_rgDownload];
        _rgPlay = [[UIImageView alloc] initWithImage:[RGFormat videoMarkImage]];
        [self addSubview:_rgPlay];
    }
    return self;
}

- (void)showPhoto:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners {
    self.photo = photo;
    self.rgCorners = corners;
    self.frame = frame;
    self.rgDownload.center = CGPointMake(roundf(frame.size.width / 2), roundf(frame.size.height / 2));
    self.rgPlay.center = self.rgDownload.center;
    self.rgPlay.hidden = YES;
    [self.rgSpinner stopAnimating];
    NSString *src = photo[@"src"];
    UIImage *have = [RGImages cachedPhoto:src size:frame.size corners:corners];
    self.rgShown = have != nil;
    if (have) {
        self.image = have;
        self.rgDownload.hidden = YES;
        self.rgPlay.hidden = ![photo[@"video"] boolValue];
        return;
    }
    self.image = [RGImages mini:photo[@"mini"] size:frame.size corners:corners] ?: [self blank:frame.size corners:corners];
    if (!src.length) {           // a video without a preview picture
        self.rgDownload.hidden = YES;
        self.rgPlay.hidden = ![photo[@"video"] boolValue];
        return;
    }
    BOOL known = [loadedPhotos() containsObject:src] || [photo[@"cached"] boolValue] || [RGImages haveFile:src];
    self.rgDownload.hidden = known;
    if (known) [self load];
}

// A gray box while there's nothing to show.
- (UIImage *)blank:(CGSize)size corners:(UIEdgeInsets)k {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    [[UIColor colorWithRed:0xb9 / 255.0 green:0xc6 / 255.0 blue:0xd2 / 255.0 alpha:1] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height) cornerRadius:MAX(k.top, k.left)] fill];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)load {
    NSDictionary *photo = self.photo;
    NSString *src = photo[@"src"];
    if (!src.length) return;
    [loadedPhotos() addObject:src];
    if (!self.rgDownload.hidden) [self.rgSpinner startAnimating];
    __weak RGPhotoTile *weakSelf = self;
    [RGImages photo:src size:self.frame.size corners:self.rgCorners done:^(UIImage *image) {
        RGPhotoTile *me = weakSelf;
        if (!me || me.photo != photo) return;   // the tile shows another photo now
        [me.rgSpinner stopAnimating];
        if (!image) {
            // Failed: the button again, for another try.
            [loadedPhotos() removeObject:src];
            me.rgDownload.hidden = NO;
            return;
        }
        me.image = image;
        me.rgDownload.hidden = YES;
        me.rgPlay.hidden = ![photo[@"video"] boolValue];
        me.rgShown = YES;
    }];
}

- (void)tapped {
    if (!self.photo) return;
    if (self.rgShown) {
        if (self.onOpen) self.onOpen(self);
    } else if (![self.rgSpinner isAnimating] && [self.photo[@"src"] length]) {
        self.rgDownload.hidden = NO;
        [self load];
    }
}

@end
