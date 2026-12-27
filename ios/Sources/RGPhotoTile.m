#import "RGPhotoTile.h"
#import "RGPerf.h"
#import "RGAppearance.h"
#import "RGJSON.h"
#import "RGNowPlaying.h"
#import "RGTheme.h"
#import "RGLoader.h"
#import "RGRecorder.h"
#import "RGImages.h"
#import "RGFormat.h"
#import "RGMedia.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

// GIFs playing in bubbles: at most this many at once (each one is a video
// decoder on the 4S).
static const NSInteger kMaxInline = 3;
static NSInteger inlineCount;
// A playing GIF stopped (1.1.18): one waiting in view can start now.
static NSString * const RGInlineFreed = @"RGInlineFreed";

// Photos the user loaded in this run (shown again without a tap).
// (1.13.0) Spoilers revealed by a tap (message ids, or the picture's URL).
static NSMutableSet *revealedSpoilers(void) {
    static NSMutableSet *set;
    if (!set) set = [NSMutableSet set];
    return set;
}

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
@property (nonatomic, strong) UIView *rgNoteDot;   // 1.10.5: not played yet (voice's dot)
@property (nonatomic, strong) UIImageView *rgSpoiler;   // 1.13.0: the cover until a tap
@property (nonatomic, strong) AVPlayer *rgPlayer;
@property (nonatomic, strong) AVPlayerLayer *rgPlayerLayer;
@property (nonatomic, assign) BOOL rgWantPlay;
// a video message playing with sound (RGMedia's player, 0.8.2): its
// picture in the circle, the ring around it (drag it to move in it)
@property (nonatomic, assign) BOOL rgSound;
@property (nonatomic, strong) CALayer *rgSoundClip;   // where RGMedia's video layer goes while shown here
@property (nonatomic, weak) AVPlayer *rgSoundPlayer;
@property (nonatomic, strong) CAShapeLayer *rgRing;
@property (nonatomic, strong) RGRingControl *rgRingControl;
@property (nonatomic, assign) BOOL rgDragging;
@property (nonatomic, strong) CALayer *rgPlayerCover, *rgSoundCover;
// 1.1.18: players start only while the list is still (rgMayStart, set by
// startWhenStill), and a GIF's file is read off the main thread (rgStarting).
@property (nonatomic, assign) BOOL rgMayStart;
@property (nonatomic, copy) NSString *rgStarting;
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
+ (void)coverSpoilers {
    [revealedSpoilers() removeAllObjects];
}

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
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(inlineFreed:) name:RGInlineFreed object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(recordingStarted:) name:RGRecordingStarted object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(recordingEnded:) name:RGRecordingEnded object:nil];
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
    NSDictionary *media = RGDict(photo[@"media"]);
    BOOL sameMedia = media && [[RGMedia keyOf:media] isEqualToString:[RGMedia keyOf:self.media]];
    if (!sameMedia || !CGSizeEqualToSize(frame.size, self.frame.size)) { [self stopInline]; [self soundOff]; self.rgWantPlay = NO; }
    self.media = media;
    [self showPicture:photo frame:frame corners:corners];
    [self refreshMedia];
}

- (id)spoilerKey {
    return self.photo[@"msg"] ?: self.photo[@"src"] ?: @"";
}

// A spoiler not revealed yet: its blurry minithumbnail under the specks,
// nothing loaded (the picture would show for a moment).
- (BOOL)covered {
    return [self.photo[@"spoiler"] boolValue] && ![revealedSpoilers() containsObject:[self spoilerKey]];
}

- (void)showPicture:(NSDictionary *)photo frame:(CGRect)frame corners:(UIEdgeInsets)corners {
    self.photo = photo;
    self.rgCorners = corners;
    self.frame = frame;
    self.rgLoader.center = CGPointMake(roundf(frame.size.width / 2), roundf(frame.size.height / 2));
    self.rgPlay.center = self.rgLoader.center;
    self.rgPlay.hidden = YES;
    if ([self covered]) {
        self.rgShown = NO;
        [self showMini:photo size:frame.size corners:corners];
        self.rgLoader.rgState = RGLoaderHidden;
        if (!self.rgSpoiler) {
            self.rgSpoiler = [[UIImageView alloc] init];
            self.rgSpoiler.userInteractionEnabled = NO;
            [self addSubview:self.rgSpoiler];
        }
        self.rgSpoiler.frame = CGRectMake(0, 0, frame.size.width, frame.size.height);
        self.rgSpoiler.image = [RGImages spoilerCover:frame.size corners:corners];
        self.rgSpoiler.hidden = NO;
        [self bringSubviewToFront:self.rgSpoiler];
        return;
    }
    self.rgSpoiler.hidden = YES;
    NSString *src = photo[@"src"];
    UIImage *have = [RGImages cachedPhoto:src size:frame.size corners:corners];
    self.rgShown = have != nil;
    if (have) {
        self.image = have;
        self.rgLoader.rgState = RGLoaderHidden;
        self.rgPlay.hidden = ![photo[@"video"] boolValue];
        return;
    }
    [self showMini:photo size:frame.size corners:corners];
    if (!src.length) {           // a video without a preview picture
        self.rgLoader.rgState = RGLoaderHidden;
        self.rgPlay.hidden = ![photo[@"video"] boolValue];
        return;
    }
    if ([RGImages isLoading:src]) {   // (still on its way: the ring again; a media's arrow)
        self.rgLoader.rgState = self.media ? RGLoaderDownload : RGLoaderLoading;
        [self load];
        return;
    }
    BOOL cancelled = [cancelledPhotos() containsObject:src];
    BOOL known = !cancelled && ([loadedPhotos() containsObject:src] || [photo[@"cached"] boolValue] || [RGImages haveFile:src]);
    // Auto-download (0.6.2, Settings): loads as it comes into view, with
    // the ring and its ✕; one stopped by hand waits for a tap.
    BOOL automatic = !known && !cancelled && [RGTheme autoDownload];
    // (1.10.4) A video's, GIF's or video message's preview comes by itself
    // (also with auto-download off); meanwhile the arrow is the media's.
    if (self.media && !known && !cancelled) {
        self.rgLoader.rgState = RGLoaderDownload;
        [self load];
        return;
    }
    self.rgLoader.rgState = known ? RGLoaderHidden : automatic ? RGLoaderLoading : RGLoaderDownload;
    if (known || automatic) [self load];
}

// (1.22.2) The blurry minithumbnail if it's made, else the gray box and
// the minithumbnail once it's made in the background (made at once, an
// album's took up to 400 ms of the main thread when its row showed), unless
// the tile shows something else by then.
- (void)showMini:(NSDictionary *)photo size:(CGSize)size corners:(UIEdgeInsets)corners {
    NSString *mini = RGStrOrNil(photo[@"mini"]);
    UIImage *have = [RGImages cachedMini:mini size:size corners:corners];
    self.image = have ?: [self blank:size corners:corners];
    if (have || !mini.length) return;
    __weak RGPhotoTile *weakSelf = self;
    [RGImages mini:mini size:size corners:corners done:^(UIImage *image) {
        RGPhotoTile *me = weakSelf;
        if (!image || !me || me.photo != photo || me.rgShown || !CGSizeEqualToSize(me.frame.size, size)) return;
        me.image = image;
    }];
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
    // (1.4.4: a GIF's arrow loads the GIF itself, and its preview if
    // that isn't there yet. 1.7.1: a video's too, once its preview shows;
    // a video message's plays it once loaded.)
    // (1.10.4: the arrow always means the media itself: the preview comes
    // by itself, and a loaded video message waits for a tap on play.)
    if (self.media) {
        [[RGMedia shared] load:self.media byHand:YES];
        NSString *preview = self.photo[@"src"];
        if (!self.rgShown && preview.length && ![RGImages isLoading:preview]) {
            [cancelledPhotos() removeObject:preview];
            [self load];
        }
        [self refreshMedia];
        return;
    }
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
    if ([self covered]) {
        // (1.13.0) A tap reveals it (the next one opens / plays).
        [revealedSpoilers() addObject:[self spoilerKey]];
        [UIView transitionWithView:self duration:0.25 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            [self showPicture:self.photo frame:self.frame corners:self.rgCorners];
        } completion:nil];
        [self refreshMedia];
        return;
    }
    if (self.media && ![self.media[@"url"] length]) return;   // (ours, still being sent)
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
    if (!file) {
        // (1.7.1: like Telegram, a tap on the arrow only downloads it; the
        // play button then shows, and the next tap plays.)
        [m load:media byHand:YES];
        [self refreshMedia];
        return;
    }
    if ([self isNote]) { [m toggle:media]; return; }   // (with sound, or paused / resumed)
    if ([media[@"kind"] isEqual:@"gif"] && !self.rgPlayer) {
        [self startInline:file];
        if (self.rgPlayer || self.rgStarting) return;
    }
    if (self.onPlay) self.onPlay(self, media, file);   // (a GIF playing: bigger)
}

- (BOOL)isNote { return [self.media[@"kind"] isEqual:@"note"]; }

// The loader, the play mark and the corner label for the media's state.
- (void)refreshMedia {
    RGPERF("tile.refreshMedia");
    NSDictionary *media = self.media;
    if (!media) {
        // (A photo waiting to be sent, 1.3.1: its upload's percentage.)
        NSString *label = RGStr(self.photo[@"label"]);
        self.rgBadge.hidden = !label.length;
        if (label.length) [self placeBadge:label];
        return;
    }
    if ([self covered]) {   // (1.13.0: nothing until it's revealed)
        self.rgLoader.rgState = RGLoaderHidden;
        self.rgPlay.hidden = YES;
        self.rgBadge.hidden = YES;
        return;
    }
    if (![media[@"url"] length]) {
        // (1.12.0) Ours still being sent (a video message): no arrow, its
        // percentage.
        self.rgLoader.rgState = RGLoaderHidden;
        self.rgPlay.hidden = YES;
        NSString *label = RGStr(self.photo[@"label"]);
        self.rgBadge.hidden = !label.length;
        if (label.length) [self placeBadge:label];
        return;
    }
    RGMedia *m = [RGMedia shared];
    [m autoLoad:media];
    BOOL loading = [m isLoading:media];
    NSString *file = [m fileFor:media];
    BOOL gif = [media[@"kind"] isEqual:@"gif"];
    if (loading) {
        self.rgLoader.rgState = RGLoaderLoading;
        self.rgPlay.hidden = YES;
    } else if (self.rgShown || ![self.photo[@"src"] length]) {
        // (1.4.4: a GIF not on the phone yet shows the download arrow;
        // 1.7.1: videos and video messages too, the play mark once it's here.)
        self.rgLoader.rgState = !file ? RGLoaderDownload : RGLoaderHidden;
        // GIFs: no play mark (the label says GIF); none while one plays.
        self.rgPlay.hidden = gif || !file || self.rgPlayer != nil;
    }
    // GIFs and video messages loop silently in place (0.8.1): any GIF
    // that's on the phone, in view (1.1.18: not only with auto-download on).
    // (1.8.1: unless turned off in Settings; a tap still plays it.)
    if (gif && file && !self.rgPlayer && !loading && [RGTheme autoplayGifs]) {
        self.rgWantPlay = NO;
        if (self.rgMayStart) [self startInline:file];
        else [self startWhenStill];
    }
    if ([self isNote]) {
        AVPlayer *shared = [m videoPlayerFor:media];
        if (shared) {
            // (1.10.4: taken over at once, also while the list moves: it
            // only moves RGMedia's layer. A row redrawn for a reaction
            // waited for the list to be still, and the circle stood still.)
            if (self.rgSound && self.rgSoundPlayer == shared) { [self takeVideo]; [self revealVideo]; }
            else [self soundOn:shared];
        } else {
            [self soundOff];
            if (file && !self.rgPlayer && !loading && [RGTheme autoplayNotes]) {
                if (self.rgMayStart) [self startInline:file];
                else [self startWhenStill];
            }
        }
        // (1.8.0) This circle is the one playing: no floating circle while
        // it's on screen (RGNowPlaying checks where it is).
        [RGNowPlaying tile:self showsVideo:[m isCurrent:media]];
        if (self.rgPlayer || self.rgSound) self.rgPlay.hidden = YES;
        if (self.rgSound && !self.rgDragging) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            self.rgRing.strokeEnd = [m audioProgress];
            [CATransaction commit];
        }
    }
    NSString *label = loading ? [NSString stringWithFormat:@"%d%%", (int)roundf(100 * [m progressOf:media])]
        : RGStr(self.photo[@"label"]);
    // (1.8.0) A video message not played yet: a dot after its length,
    // the voice message's (1.10.5: a round blue one, not a "•").
    BOOL dot = !loading && label.length && [self isNote] && [m isUnheard:media];
    self.rgBadge.hidden = !label.length || self.rgSound;   // (the ring says it then)
    if (label.length) [self placeBadge:label dot:dot];
}

- (void)placeBadge:(NSString *)label {
    [self placeBadge:label dot:NO];
}

- (void)placeBadge:(NSString *)label dot:(BOOL)dot {
    self.rgBadgeText.text = label;
    CGFloat tw = ceilf([label sizeWithFont:self.rgBadgeText.font].width);
    CGFloat w = tw + 12 + (dot ? 12 : 0);
    if (dot && !self.rgNoteDot) {
        UIView *d = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
        d.layer.cornerRadius = 3;
        d.backgroundColor = [UIColor whiteColor];
        [self.rgBadge addSubview:d];
        self.rgNoteDot = d;
    }
    self.rgNoteDot.hidden = !dot;
    if (dot) self.rgNoteDot.frame = CGRectMake(6 + tw + 6, 6, 6, 6);
    CGSize size = self.bounds.size;
    // A video message's label sits at the bottom middle of its circle.
    self.rgBadge.frame = [self isNote] ? CGRectMake(roundf((size.width - w) / 2), size.height - 30, w, 18) : CGRectMake(6, 6, w, 18);
    self.rgBadgeText.frame = CGRectMake(6, 1, tw, 16);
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

// Starting a player while the list scrolls made it lag (1.1.18): the
// default run loop mode doesn't run while a finger moves the list or it
// coasts, so this waits until it's still.
- (void)startWhenStill {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startNow) object:nil];
    [self performSelector:@selector(startNow) withObject:nil afterDelay:0.05 inModes:@[NSDefaultRunLoopMode]];
}

- (void)startNow {
    if (!self.window || self.hidden || !self.media) return;
    self.rgMayStart = YES;
    [self refreshMedia];
    self.rgMayStart = NO;
}

// A GIF (as a silent MP4) looping in the tile, under its label. The file's
// tracks are read in the background first (they were read on the main
// thread: a hitch whenever one came into view).
// (1.12.0) Recording: the silent loops stop (they held up the microphone
// and the camera), and start again after.
static BOOL inlinePaused = NO;

- (void)recordingStarted:(NSNotification *)note {
    inlinePaused = YES;
    [self stopInline];
}

- (void)recordingEnded:(NSNotification *)note {
    inlinePaused = NO;
    if (self.window && !self.hidden && self.media) [self startWhenStill];
}

- (void)startInline:(NSString *)file {
    if (inlinePaused || [self covered]) return;
    if (self.rgPlayer || self.rgStarting || inlineCount >= kMaxInline || !self.window || self.hidden) return;
    self.rgStarting = file;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:file] options:nil];
    __weak RGPhotoTile *weakSelf = self;
    [asset loadValuesAsynchronouslyForKeys:@[@"tracks"] completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            RGPhotoTile *me = weakSelf;
            if (!me || ![me.rgStarting isEqualToString:file]) return;
            me.rgStarting = nil;
            if (me.rgPlayer || inlinePaused || inlineCount >= kMaxInline || !me.window || me.hidden) return;
            [me startInlineAsset:asset];
        });
    }];
}

- (void)startInlineAsset:(AVURLAsset *)asset {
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
    AVPlayerLayer *layer = [self clippedPlayerLayer:player];
    [self.layer insertSublayer:layer.superlayer atIndex:0];   // (over the picture, under the subviews)
    CALayer *cover = [self cornerCover];
    if (cover) [self.layer insertSublayer:cover above:layer.superlayer];
    else [self maskCorners:layer.superlayer];
    self.rgPlayerCover = cover;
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
    if (self.rgSound && self.rgSoundPlayer == shared) { [self takeVideo]; return; }
    [self soundOff];
    self.rgSound = YES;
    self.rgSoundPlayer = shared;
    CALayer *clip = [CALayer layer];
    clip.frame = self.bounds;
    clip.masksToBounds = YES;
    clip.hidden = YES;   // (until the video has a frame: revealVideo)
    if (self.rgPlayerLayer.superlayer) [self.layer insertSublayer:clip above:self.rgPlayerLayer.superlayer];
    else [self.layer insertSublayer:clip atIndex:0];
    self.rgSoundClip = clip;
    [self takeVideo];
    CALayer *cover = [self cornerCover];
    if (cover) [self.layer insertSublayer:cover above:clip];
    else [self maskCorners:clip];
    self.rgSoundCover = cover;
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
    [self.layer insertSublayer:ring above:cover ?: clip];   // (the player is in its clip layer)
    self.rgRing = ring;
    self.rgRingControl.frame = self.bounds;
    self.rgRingControl.hidden = NO;
    [self bringSubviewToFront:self.rgRingControl];
    self.rgBadge.hidden = YES;
}

// RGMedia's video layer into this tile (moved, not hooked again: cheap).
- (void)takeVideo {
    AVPlayerLayer *l = [RGMedia shared].videoLayer;
    if (!self.rgSound || !self.rgSoundClip || !l || l.player != self.rgSoundPlayer || l.superlayer == self.rgSoundClip) return;
    if ([RGNowPlaying circleShown]) return;   // (1.8.1: it gives it back when it goes)
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    l.frame = self.rgSoundClip.bounds;
    [self.rgSoundClip addSublayer:l];
    [CATransaction commit];
    [self revealVideo];
}

// (1.8.1) The video shows once it has a frame: until then the silent loop
// (or the picture) stays (a white square flashed while it started).
- (void)revealVideo {
    AVPlayerLayer *l = [RGMedia shared].videoLayer;
    BOOL ready = self.rgSoundClip && l.superlayer == self.rgSoundClip && l.readyForDisplay;
    if (ready == !self.rgSoundClip.hidden) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.rgSoundClip.hidden = !ready;
    [CATransaction commit];
    if (ready) [self stopInline];
}

// (The chat's swipe to reply leaves a playing circle's ring to it.)
- (BOOL)rgTakesDrags { return self.rgSound; }

- (void)soundOff {
    if (!self.rgSound) return;
    self.rgSound = NO;
    [RGNowPlaying tile:self showsVideo:NO];
    AVPlayerLayer *l = [RGMedia shared].videoLayer;
    if (l.superlayer && l.superlayer == self.rgSoundClip) [l removeFromSuperlayer];
    [self.rgSoundClip removeFromSuperlayer];
    self.rgSoundClip = nil;
    self.rgSoundPlayer = nil;
    [self.rgSoundCover removeFromSuperlayer];
    self.rgSoundCover = nil;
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

// Moves in it to where the finger is along the ring: the ring follows the
// finger at once, the player catches up (RGMedia seeks one at a time).
- (void)ringAt:(CGPoint)p {
    if (!self.rgSound) return;
    CGFloat r = self.bounds.size.width / 2;
    CGFloat angle = atan2f(p.x - r, r - p.y);   // 0 at the top, clockwise
    if (angle < 0) angle += 2 * M_PI;
    float fraction = angle / (2 * M_PI);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.rgRing.strokeEnd = fraction;
    [CATransaction commit];
    [[RGMedia shared] seekTo:fraction];
}

- (BOOL)ringContains:(CGPoint)p { return [self onRing:p]; }

- (void)ringDrag:(UIGestureRecognizerState)state at:(CGPoint)p {
    if (state == UIGestureRecognizerStateBegan) self.rgDragging = YES;
    if (state == UIGestureRecognizerStateBegan || state == UIGestureRecognizerStateChanged) { [self ringAt:p]; return; }
    // (Let go: the ring goes by the player again, once its seek is done.)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.rgDragging = NO;
    });
}

// (A tap on the ring moves in it; elsewhere it pauses / resumes.)
- (void)tappedBy:(UITapGestureRecognizer *)g {
    if ([self onRing:[g locationInView:self]]) return;
    [self tapped];
}

- (void)stopInline {
    self.rgStarting = nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(startNow) object:nil];
    if (!self.rgPlayer) return;
    [[NSNotificationCenter defaultCenter] removeObserver:self name:AVPlayerItemDidPlayToEndTimeNotification object:self.rgPlayer.currentItem];
    [self.rgPlayer pause];
    [self.rgPlayerLayer.superlayer removeFromSuperlayer];
    [self.rgPlayerCover removeFromSuperlayer];
    self.rgPlayerCover = nil;
    self.rgPlayer = nil;
    self.rgPlayerLayer = nil;
    inlineCount--;
    // (After this run of the loop: tiles leaving the screen stop one by one.)
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:RGInlineFreed object:nil];
    });
}

- (void)inlineFreed:(NSNotification *)note {
    if (!self.rgPlayer && self.window && !self.hidden && [self.media[@"kind"] isEqual:@"gif"] && [[RGMedia shared] fileFor:self.media])
        [self refreshMedia];
}

// A player filling the tile, in a layer that clips it to the tile (1.2.0:
// a tall GIF cropped to 300 pt played over the rows above and below once
// the round mask went; a plain rectangle clip costs nothing like a mask).
// The caller adds the player's superlayer.
- (AVPlayerLayer *)clippedPlayerLayer:(AVPlayer *)player {
    CALayer *clip = [CALayer layer];
    clip.frame = self.bounds;
    clip.masksToBounds = YES;
    AVPlayerLayer *layer = [AVPlayerLayer playerLayerWithPlayer:player];
    layer.frame = clip.bounds;
    layer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [clip addSublayer:layer];
    return layer;
}

- (void)flash:(UIColor *)color delay:(NSTimeInterval)delay duration:(NSTimeInterval)duration {
    for (CALayer *cover in @[self.rgPlayerCover ?: [NSNull null], self.rgSoundCover ?: [NSNull null]]) {
        if (![cover isKindOfClass:[CALayer class]]) continue;
        [[cover valueForKey:@"rgFlash"] removeFromSuperlayer];
        // The color over the corners only (the cover's picture as its mask).
        CALayer *tint = [CALayer layer];
        tint.frame = cover.bounds;
        tint.backgroundColor = color.CGColor;
        CALayer *mask = [CALayer layer];
        mask.frame = cover.bounds;
        mask.contents = cover.contents;
        mask.contentsScale = cover.contentsScale;
        tint.mask = mask;
        tint.opacity = 0;
        [cover addSublayer:tint];
        [cover setValue:tint forKey:@"rgFlash"];
        // (Held for the delay, then fading, like the row's.)
        CAKeyframeAnimation *k = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        k.values = @[@1, @1, @0];
        k.keyTimes = @[@0, @(delay / (delay + duration)), @1];
        k.duration = delay + duration;
        [tint addAnimation:k forKey:@"flash"];
    }
}

// The corners outside the tile's shape, in the color around it: a still
// picture (one per size, corners and color), or nil without corners.
- (CALayer *)cornerCover {
    if (![RGAppearance flatBackground]) return nil;   // (1.19.0: maskCorners: over a picture)
    UIEdgeInsets k = self.rgCorners;
    UIColor *color = self.aroundColor, *back = self.backColor;
    CGSize s = self.bounds.size;
    if (!color || (k.top < 0.5 && k.left < 0.5 && k.bottom < 0.5 && k.right < 0.5) || s.width < 1 || s.height < 1) return nil;
    static NSCache *covers;
    if (!covers) covers = [[NSCache alloc] init];
    NSString *key = [NSString stringWithFormat:@"%.0fx%.0f|%.1f,%.1f,%.1f,%.1f|%p|%p", s.width, s.height, k.top, k.left, k.bottom, k.right, color, back];
    UIImage *image = [covers objectForKey:key];
    if (!image) {
        UIGraphicsBeginImageContextWithOptions(s, NO, 0);
        CGContextRef c = UIGraphicsGetCurrentContext();
        if (back) {
            // The chat's background, then the bubble: the tile's shape grown
            // by the bubble's 3 pt rim, its corners 3 pt wider.
            [back setFill];
            CGContextFillRect(c, CGRectMake(0, 0, s.width, s.height));
            const CGFloat pad = 3;
            UIEdgeInsets wide = UIEdgeInsetsMake(k.top > 0.5 ? k.top + pad : 0, k.left > 0.5 ? k.left + pad : 0,
                                                 k.bottom > 0.5 ? k.bottom + pad : 0, k.right > 0.5 ? k.right + pad : 0);
            [color setFill];
            [[RGPhotoTile path:CGRectMake(-pad, -pad, s.width + 2 * pad, s.height + 2 * pad) corners:wide] fill];
        } else {
            [color setFill];
            CGContextFillRect(c, CGRectMake(0, 0, s.width, s.height));
        }
        CGContextSetBlendMode(c, kCGBlendModeClear);
        [[self cornersPath] fill];
        image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        [covers setObject:image forKey:key];
    }
    CALayer *cover = [CALayer layer];
    cover.frame = self.bounds;
    cover.contents = (id)image.CGImage;
    cover.contentsScale = image.scale;
    return cover;
}

// (1.19.0) Over a background picture a still cover can't match what's
// behind: the video's layer is masked to the tile's shape instead (iOS 6
// redraws it offscreen, slower: only then).
- (void)maskCorners:(CALayer *)clip {
    UIEdgeInsets k = self.rgCorners;
    if (!clip || [RGAppearance flatBackground] || (k.top < 0.5 && k.left < 0.5 && k.bottom < 0.5 && k.right < 0.5)) return;
    CAShapeLayer *mask = [CAShapeLayer layer];
    mask.frame = clip.bounds;
    mask.path = [self cornersPath].CGPath;
    clip.mask = mask;
}

// The tile's shape: its corners' radii (UIEdgeInsets as RGImages has them:
// top-left, top-right, bottom-right, bottom-left).
- (UIBezierPath *)cornersPath {
    return [RGPhotoTile path:self.bounds corners:self.rgCorners];
}

// A rect with these corner radii (top: top-left, left: top-right, bottom:
// bottom-right, right: bottom-left, as rgCorners has them).
+ (UIBezierPath *)path:(CGRect)r corners:(UIEdgeInsets)k {
    CGFloat x = r.origin.x, y = r.origin.y, w = r.size.width, h = r.size.height;
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(x + k.top, y)];
    [p addLineToPoint:CGPointMake(x + w - k.left, y)];
    if (k.left) [p addArcWithCenter:CGPointMake(x + w - k.left, y + k.left) radius:k.left startAngle:-M_PI_2 endAngle:0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x + w, y + h - k.bottom)];
    if (k.bottom) [p addArcWithCenter:CGPointMake(x + w - k.bottom, y + h - k.bottom) radius:k.bottom startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(x + k.right, y + h)];
    if (k.right) [p addArcWithCenter:CGPointMake(x + k.right, y + h - k.right) radius:k.right startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [p addLineToPoint:CGPointMake(x, y + k.top)];
    if (k.top) [p addArcWithCenter:CGPointMake(x + k.top, y + k.top) radius:k.top startAngle:M_PI endAngle:1.5 * M_PI clockwise:YES];
    [p closePath];
    return p;
}

// Off screen or hidden: the GIF stops (its decoder is freed).
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) { [self stopInline]; [self soundOff]; [RGNowPlaying tile:self showsVideo:NO]; }   // (RGMedia's goes on: the sound stays)
    else if (self.media) [self refreshMedia];
}

- (void)setHidden:(BOOL)hidden {
    [super setHidden:hidden];
    if (hidden) { [self stopInline]; [self soundOff]; [RGNowPlaying tile:self showsVideo:NO]; }
}

@end
