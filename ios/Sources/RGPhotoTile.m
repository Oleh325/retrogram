#import "RGPhotoTile.h"
#import "RGTheme.h"
#import "RGLoader.h"
#import "RGImages.h"
#import "RGFormat.h"
#import "RGMedia.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

// GIFs playing in bubbles: at most this many at once (each one is a video
// decoder on the 4S).
static const NSInteger kMaxInline = 3;
static NSInteger inlineCount;

// Photos the user loaded in this run (shown again without a tap).
static NSMutableSet *loadedPhotos(void) {
    static NSMutableSet *set;
    if (!set) set = [NSMutableSet set];
    return set;
}

// The band along a playing video message's ring (0.8.2): touching or
// dragging along it moves in the message, like Telegram's. A UIControl,
// so the table doesn't take the drag for scrolling.
@interface RGRingControl : UIControl
@property (nonatomic, weak) RGPhotoTile *tile;
@end

@interface RGPhotoTile ()
@property (nonatomic, strong, readwrite) NSDictionary *photo;
@property (nonatomic, strong) UIImageView *rgPlay;          // video tiles, once their preview shows
@property (nonatomic, strong) RGLoader *rgLoader;          // arrow / ring with ✕ (0.5.6)
@property (nonatomic, assign) UIEdgeInsets rgCorners;
@property (nonatomic, assign) BOOL rgShown;                 // the real picture is up
// 0.8.1: what the tile plays, its corner label, a GIF looping in place
@property (nonatomic, strong) NSDictionary *media;
@property (nonatomic, strong) UIImageView *rgBadge;
@property (nonatomic, strong) UILabel *rgBadgeText;
@property (nonatomic, strong) AVPlayer *rgPlayer;
@property (nonatomic, strong) AVPlayerLayer *rgPlayerLayer;
@property (nonatomic, assign) BOOL rgWantPlay;
// a video message playing with sound (RGMedia's player, 0.8.2): its
// picture in the circle, the ring around it (drag it to move in it)
@property (nonatomic, assign) BOOL rgSound;
@property (nonatomic, strong) AVPlayerLayer *rgSoundLayer;
@property (nonatomic, strong) CAShapeLayer *rgRing;
@property (nonatomic, strong) RGRingControl *rgRingControl;
- (BOOL)onRing:(CGPoint)p;
- (void)ringAt:(CGPoint)p;
@end

// Photos whose download the user stopped (the loader's ✕): they don't
// start again by themselves (scrolling back, or later auto-download),
// only from a tap.
static NSMutableSet *cancelledPhotos(void) {
    static NSMutableSet *set;
    if (!set) set = [NSMutableSet set];
    return set;
}

@implementation RGRingControl
- (BOOL)rgTakesDrags { return YES; }
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event { return [self.tile onRing:point]; }
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event { [self.tile ringAt:[[touches anyObject] locationInView:self]]; }
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event { [self.tile ringAt:[[touches anyObject] locationInView:self]]; }
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {}
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {}
@end

@implementation RGPhotoTile

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = YES;
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tappedBy:)]];
        _rgLoader = [[RGLoader alloc] initWithSide:40];
        __weak RGPhotoTile *weakSelf = self;
        _rgLoader.onStart = ^{ [weakSelf startByHand]; };
        _rgLoader.onCancel = ^{ [weakSelf cancel]; };
        [self addSubview:_rgLoader];
        _rgPlay = [[UIImageView alloc] initWithImage:[RGFormat videoMarkImage]];
        [self addSubview:_rgPlay];
        _rgBadge = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[UIColor colorWithWhite:0 alpha:0.45]]];
        _rgBadgeText = [[UILabel alloc] init];
        _rgBadgeText.font = [UIFont boldSystemFontOfSize:11];
        _rgBadgeText.textColor = [UIColor whiteColor];
        _rgBadgeText.backgroundColor = [UIColor clearColor];
        [_rgBadge addSubview:_rgBadgeText];
        _rgBadge.hidden = YES;
        [self addSubview:_rgBadge];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mediaChanged:) name:RGMediaChanged object:nil];
        _rgRingControl = [[RGRingControl alloc] init];
        _rgRingControl.tile = self;
        _rgRingControl.hidden = YES;
        [self addSubview:_rgRingControl];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopInline];
}

- (void)showPhoto:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners {
    NSDictionary *media = [photo[@"media"] isKindOfClass:[NSDictionary class]] ? photo[@"media"] : nil;
    BOOL sameMedia = media && [[RGMedia keyOf:media] isEqualToString:[RGMedia keyOf:self.media]];
    if (!sameMedia || !CGSizeEqualToSize(frame.size, self.frame.size)) { [self stopInline]; [self soundOff]; self.rgWantPlay = NO; }
    self.media = media;
    [self showPicture:photo frame:frame corners:corners];
    [self refreshMedia];
}

- (void)showPicture:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners {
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
        [me refreshMedia];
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
    if (self.media && [[RGMedia shared] isLoading:self.media]) {   // (the ✕ while the video loads)
        self.rgWantPlay = NO;
        [[RGMedia shared] cancel:self.media];
        return;
    }
    NSString *src = self.photo[@"src"];
    if (!src.length) return;
    [cancelledPhotos() addObject:src];
    [loadedPhotos() removeObject:src];
    self.rgLoader.rgState = RGLoaderDownload;
    [RGImages cancel:src];
}

- (void)tapped {
    if (!self.photo) return;
    if (self.media) {
        // The preview first, if it waits for a tap; then the video.
        if (!self.rgShown && [self.photo[@"src"] length] && self.rgLoader.rgState == RGLoaderDownload &&
            ![[RGMedia shared] isLoading:self.media]) { [self startByHand]; return; }
        [self playTapped];
        return;
    }
    if (self.rgShown) {
        if (self.onOpen) self.onOpen(self);
    } else if (self.rgLoader.rgState == RGLoaderDownload) {
        [self startByHand];
    }
}

#pragma mark - videos, GIFs, video messages (0.8.1)

- (void)playTapped {
    RGMedia *m = [RGMedia shared];
    NSDictionary *media = self.media;
    if ([m isLoading:media]) return;   // (the ✕ stops it)
    NSString *file = [m fileFor:media];
    if (!file && [self isNote]) { [m play:media]; [self refreshMedia]; return; }   // (plays once loaded)
    if (!file) {
        self.rgWantPlay = YES;
        [m load:media byHand:YES];
        [self refreshMedia];
        return;
    }
    if ([self isNote]) { [m toggle:media]; return; }   // (with sound, or paused / resumed)
    if ([media[@"kind"] isEqual:@"gif"] && !self.rgPlayer) {
        [self startInline:file];
        if (self.rgPlayer) return;
    }
    if (self.onPlay) self.onPlay(self, media, file);   // (a GIF playing: bigger)
}

- (BOOL)isNote { return [self.media[@"kind"] isEqual:@"note"]; }

// The loader, the play mark and the corner label for the media's state.
- (void)refreshMedia {
    NSDictionary *media = self.media;
    if (!media) { self.rgBadge.hidden = YES; return; }
    RGMedia *m = [RGMedia shared];
    [m autoLoad:media];
    BOOL loading = [m isLoading:media];
    NSString *file = [m fileFor:media];
    BOOL gif = [media[@"kind"] isEqual:@"gif"];
    if (loading) {
        self.rgLoader.rgState = RGLoaderLoading;
        self.rgPlay.hidden = YES;
    } else if (self.rgShown || ![self.photo[@"src"] length]) {
        self.rgLoader.rgState = RGLoaderHidden;
        // GIFs: no play mark (the label says GIF); none while one plays.
        self.rgPlay.hidden = gif || self.rgPlayer != nil;
    }
    // GIFs and video messages loop silently in place (0.8.1).
    if (gif && file && !self.rgPlayer && !loading && (self.rgWantPlay || [RGMedia autoLoads:media])) {
        self.rgWantPlay = NO;
        [self startInline:file];
    }
    if ([self isNote]) {
        AVPlayer *shared = [m videoPlayerFor:media];
        if (shared) [self soundOn:shared];
        else {
            [self soundOff];
            if (file && !self.rgPlayer && !loading) [self startInline:file];
        }
        if (self.rgPlayer || self.rgSound) self.rgPlay.hidden = YES;
        if (self.rgSound) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.rgRing.strokeEnd = [m audioProgress];
            [CATransaction commit];
        }
    }
    NSString *label = loading ? [NSString stringWithFormat:@"%d%%", (int)roundf(100 * [m progressOf:media])]
        : [self.photo[@"label"] isKindOfClass:[NSString class]] ? self.photo[@"label"] : @"";
    self.rgBadge.hidden = !label.length || self.rgSound;   // (the ring says it then)
    if (!label.length) return;
    self.rgBadgeText.text = label;
    CGFloat w = ceilf([label sizeWithFont:self.rgBadgeText.font].width) + 12;
    CGSize size = self.bounds.size;
    // A video message's label sits at the bottom middle of its circle.
    self.rgBadge.frame = [self isNote] ? CGRectMake(roundf((size.width - w) / 2), size.height - 30, w, 18) : CGRectMake(6, 6, w, 18);
    self.rgBadgeText.frame = CGRectMake(6, 1, w - 12, 16);
}

- (void)mediaChanged:(NSNotification *)note {
    if (!self.media || ![note.object isEqual:[RGMedia keyOf:self.media]]) return;
    [self refreshMedia];
    NSString *file = [[RGMedia shared] fileFor:self.media];
    if (self.rgWantPlay && file && ![self.media[@"kind"] isEqual:@"gif"]) {
        self.rgWantPlay = NO;
        if (self.window && !self.hidden && self.onPlay) self.onPlay(self, self.media, file);
    }
    if (![[RGMedia shared] isLoading:self.media] && !file) self.rgWantPlay = NO;
}

// A GIF (as a silent MP4) looping in the tile, under its label.
- (void)startInline:(NSString *)file {
    if (self.rgPlayer || inlineCount >= kMaxInline || !self.window || self.hidden) return;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file] options:nil];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    NSArray *audio = [asset tracksWithMediaType:AVMediaTypeAudio];
    if (audio.count) {   // (silent: AVPlayer has no `muted` before iOS 7)
        NSMutableArray *params = [NSMutableArray array];
        for (AVAssetTrack *t in audio) {
            AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:t];
            [p setVolume:0 atTime:kCMTimeZero];
            [params addObject:p];
        }
        AVMutableAudioMix *mix = [AVMutableAudioMix audioMix];
        mix.inputParameters = params;
        item.audioMix = mix;
    }
    AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
    player.actionAtItemEnd = AVPlayerActionAtItemEndNone;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(looped:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:player];
    layer.frame = self.bounds;
    layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.path = [self cornersPath].CGPath;
    layer.mask = mask;
    [self.layer insertSublayer:layer atIndex:0];   // (over the picture, under the subviews)
    self.rgPlayer = player;
    self.rgPlayerLayer = layer;
    inlineCount++;
    self.rgPlay.hidden = YES;
    [player play];
}

- (void)looped:(NSNotification *)note {
    [self.rgPlayer seekToTime:kCMTimeZero];
    [self.rgPlayer play];
}

#pragma mark - a video message with sound, in its circle (0.8.2)

// RGMedia plays it (so the sound goes on off screen); the circle shows that
// player's picture and the ring while it's in view.
- (void)soundOn:(AVPlayer *)shared {
    if (self.rgSound && self.rgSoundLayer.player == shared) return;
    [self soundOff];
    [self stopInline];
    self.rgSound = YES;
    AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:shared];
    layer.frame = self.bounds;
    layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.path = [self cornersPath].CGPath;
    layer.mask = mask;
    [self.layer insertSublayer:layer atIndex:0];
    self.rgSoundLayer = layer;
    // The ring: from the top, clockwise, as far as it has played.
    CGSize s = self.bounds.size;
    CAShapeLayer *ring = [CAShapeLayer layer];
    ring.frame = self.bounds;
    ring.path = [UIBezierPath bezierPathWithArcCenter:CGPointMake(s.width / 2, s.height / 2) radius:s.width / 2 - 3
                                           startAngle:-M_PI_2 endAngle:1.5 * M_PI clockwise:YES].CGPath;
    ring.fillColor = [UIColor clearColor].CGColor;
    ring.strokeColor = [UIColor colorWithWhite:1 alpha:0.9].CGColor;
    ring.lineWidth = 3;
    ring.lineCap = kCALineCapRound;
    ring.strokeEnd = 0;
    [self.layer insertSublayer:ring above:layer];
    self.rgRing = ring;
    self.rgRingControl.frame = self.bounds;
    self.rgRingControl.hidden = NO;
    [self bringSubviewToFront:self.rgRingControl];
    self.rgBadge.hidden = YES;
}

// (The chat's swipe to reply leaves a playing circle's ring to it.)
- (BOOL)rgTakesDrags { return self.rgSound; }

- (void)soundOff {
    if (!self.rgSound) return;
    self.rgSound = NO;
    [self.rgSoundLayer removeFromSuperlayer];
    self.rgSoundLayer = nil;
    [self.rgRing removeFromSuperlayer];
    self.rgRing = nil;
    self.rgRingControl.hidden = YES;
}

// Near the ring of a playing video message.
- (BOOL)onRing:(CGPoint)p {
    if (!self.rgSound) return NO;
    CGFloat r = self.bounds.size.width / 2;
    CGFloat d = hypotf(p.x - r, p.y - r);
    return d > r - 36 && d < r + 10;
}

// Moves in it to where the finger is along the ring.
- (void)ringAt:(CGPoint)p {
    if (!self.rgSound) return;
    CGFloat r = self.bounds.size.width / 2;
    CGFloat angle = atan2f(p.x - r, r - p.y);   // 0 at the top, clockwise
    if (angle < 0) angle += 2 * M_PI;
    [[RGMedia shared] seekTo:angle / (2 * M_PI)];
}

// (A tap on the ring moves in it; elsewhere it pauses / resumes.)
- (void)tappedBy:(UITapGestureRecognizer *)g {
    if ([self onRing:[g locationInView:self]]) return;
    [self tapped];
}

- (void)stopInline {
    if (!self.rgPlayer) return;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:self.rgPlayer.currentItem];
    [self.rgPlayer pause];
    [self.rgPlayerLayer removeFromSuperlayer];
    self.rgPlayer = nil;
    self.rgPlayerLayer = nil;
    inlineCount--;
}

// The tile's shape: its corners' radii (UIEdgeInsets as RGImages has them:
// top-left, top-right, bottom-right, bottom-left).
- (UIBezierPath *)cornersPath {
    CGSize s = self.bounds.size;
    UIEdgeInsets k = self.rgCorners;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(k.top, 0)];
    [p addLineToPoint:CGPointMake(s.width - k.left, 0)];
    if (k.left) [p addArcWithCenter:CGPointMake(s.width - k.left, k.left) radius:k.left startAngle:-M_PI_2 endAngle:0 clockwise:YES];
    [p addLineToPoint:CGPointMake(s.width, s.height - k.bottom)];
    if (k.bottom) [p addArcWithCenter:CGPointMake(s.width - k.bottom, s.height - k.bottom) radius:k.bottom startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(k.right, s.height)];
    if (k.right) [p addArcWithCenter:CGPointMake(k.right, s.height - k.right) radius:k.right startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [p addLineToPoint:CGPointMake(0, k.top)];
    if (k.top) [p addArcWithCenter:CGPointMake(k.top, k.top) radius:k.top startAngle:M_PI endAngle:1.5 * M_PI clockwise:YES];
    [p closePath];
    return p;
}

// Off screen or hidden: the GIF stops (its decoder is freed).
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) { [self stopInline]; [self soundOff]; }   // (RGMedia's goes on: the sound stays)
    else if (self.media) [self refreshMedia];
}

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    if (hidden) { [self stopInline]; [self soundOff]; }
}

@end
