#import "RGLang.h"
#import "RGAppearance.h"
#import "RGJSON.h"
#import "RGMediaRow.h"
#import "RGMedia.h"
#import "RGImages.h"
#import "RGTheme.h"
#import <QuartzCore/QuartzCore.h>

// A voice message's waveform (Telegram's 0-31 values as bars) or, for
// music, a line with a knob (0.8.2): the played part in the row's color.
// While it's the one playing, a drag (or a tap) along it moves in it; else
// a tap starts it. Its touches are its own (the button under it doesn't
// get them, and the chat's swipe to reply leaves it: rgTakesDrags).
// (A UIControl: a table doesn't take a control's touches for scrolling,
// like a slider's.)
@interface RGSeekView : UIControl
@property (nonatomic, strong) NSArray *values;   // nil: a line
@property (nonatomic, assign) float progress;
@property (nonatomic, strong) UIColor *tint, *rest;
@property (nonatomic, strong) NSDictionary *media;
@end

@implementation RGSeekView

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (BOOL)rgTakesDrags { return YES; }

- (void)setProgress:(float)progress {
    if (fabsf(progress - _progress) < 0.002f) return;
    _progress = progress;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGSize s = self.bounds.size;
    if (self.values.count) {
        NSInteger bars = MAX(1, (NSInteger)((s.width + 1) / 3));
        NSUInteger n = self.values.count;
        for (NSInteger i = 0; i < bars; i++) {
            // Each bar: the loudest of its share of the values.
            NSUInteger from = i * n / bars, to = MAX(from + 1, (i + 1) * n / bars);
            int v = 0;
            for (NSUInteger k = from; k < to && k < n; k++) v = MAX(v, [self.values[k] intValue]);
            CGFloat h = MAX(2, roundf(2 + (s.height - 2) * v / 31.0f));
            [((i + 0.5f) / bars <= self.progress ? self.tint : self.rest) setFill];
            CGContextFillRect(c, CGRectMake(i * 3, s.height - h, 2, h));
        }
        return;
    }
    CGFloat y = roundf(s.height / 2) - 1, x = roundf(self.progress * (s.width - 8)) + 4;
    [self.rest setFill];
    CGContextFillRect(c, CGRectMake(0, y, s.width, 2));
    [self.tint setFill];
    CGContextFillRect(c, CGRectMake(0, y, x, 2));
    CGContextFillEllipseInRect(c, CGRectMake(x - 4, y - 3, 8, 8));
}

- (void)seekAt:(UITouch *)t {
    float f = MAX(0, MIN(1, [t locationInView:self].x / MAX(1, self.bounds.size.width)));
    self.progress = f;
    [[RGMedia shared] seekTo:f];
}

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    if ([[RGMedia shared] isCurrent:self.media]) [self seekAt:[touches anyObject]];
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
    if ([[RGMedia shared] isCurrent:self.media]) [self seekAt:[touches anyObject]];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    if (![[RGMedia shared] isCurrent:self.media]) [[RGMedia shared] toggle:self.media];
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
}

@end

typedef NS_ENUM(NSInteger, RGRowIcon) { RGIconPlay, RGIconPause, RGIconDownload, RGIconLoading, RGIconExt };

@interface RGMediaRow ()
@property (nonatomic, strong) NSDictionary *media;
@property (nonatomic, assign) BOOL rgOut, rgWantOpen;
@property (nonatomic, assign) CGFloat rgRoom;
@property (nonatomic, strong) UIImageView *rgIcon, *rgRing;
// 1.21.1: a song's cover (round) or a file's thumbnail under the icon
@property (nonatomic, strong) UIImageView *rgPicture;
@property (nonatomic, copy) NSString *rgPictureURL;
@property (nonatomic, strong) UILabel *rgExt, *rgTitle, *rgSub;
@property (nonatomic, strong) RGSeekView *rgSeek;
@property (nonatomic, strong) UIButton *rgText;   // 1.10.5: →A
@property (nonatomic, strong) UIView *rgUnheard;   // 1.8.0: not listened yet
@end

@implementation RGMediaRow

+ (NSString *)sizeText:(long long)bytes {
    if (bytes <= 0) return @"";
    if (bytes < 1024 * 1024) return [NSString stringWithFormat:@"%lld KB", MAX(1, (bytes + 512) / 1024)];
    return [NSString stringWithFormat:@"%.1f MB", bytes / 1048576.0];
}

+ (NSString *)durationText:(NSTimeInterval)seconds {
    long s = lround(MAX(0, seconds));
    return [NSString stringWithFormat:@"%ld:%02ld", s / 60, s % 60];
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _rgPicture = [[UIImageView alloc] initWithFrame:CGRectMake(0, 2, 40, 40)];
        _rgPicture.userInteractionEnabled = NO;
        [self addSubview:_rgPicture];
        _rgIcon = [[UIImageView alloc] initWithFrame:CGRectMake(0, 2, 40, 40)];
        _rgRing = [[UIImageView alloc] initWithFrame:CGRectMake(0, 2, 40, 40)];
        _rgExt = [self label:[UIFont boldSystemFontOfSize:11]];
        _rgExt.frame = CGRectMake(0, 2, 40, 40);
        _rgExt.textAlignment = NSTextAlignmentCenter;
        _rgExt.textColor = [UIColor whiteColor];
        _rgExt.adjustsFontSizeToFitWidth = YES;
        _rgTitle = [self label:[UIFont boldSystemFontOfSize:14]];
        _rgSub = [self label:[UIFont systemFontOfSize:12]];
        _rgUnheard = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
        _rgUnheard.layer.cornerRadius = 3;
        _rgUnheard.hidden = YES;
        for (UIView *v in @[_rgIcon, _rgRing, _rgExt, _rgTitle, _rgSub, _rgUnheard]) { v.userInteractionEnabled = NO; [self addSubview:v]; }
        _rgSeek = [[RGSeekView alloc] initWithFrame:CGRectZero];
        [self addSubview:_rgSeek];
        [self addTarget:self action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mediaChanged:) name:RGMediaChanged object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (UILabel *)label:(UIFont *)font {
    UILabel *l = [[UILabel alloc] init];
    l.font = font;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

// "→A" / "∧" drawn as strokes, as heavy as the app's other icons (the
// font's glyphs were too thin).
static UIImage *transcribeIcon(BOOL shown, UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 26), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [color setStroke];
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    if (shown) {
        CGContextSetLineWidth(c, 2.6f);
        CGContextMoveToPoint(c, 9, 16.5f);
        CGContextAddLineToPoint(c, 15, 10.5f);
        CGContextAddLineToPoint(c, 21, 16.5f);
        CGContextStrokePath(c);
    } else {
        CGContextSetLineWidth(c, 2.2f);
        // the arrow
        CGContextMoveToPoint(c, 5, 13);
        CGContextAddLineToPoint(c, 14, 13);
        CGContextMoveToPoint(c, 10.5f, 9.5f);
        CGContextAddLineToPoint(c, 14, 13);
        CGContextAddLineToPoint(c, 10.5f, 16.5f);
        CGContextStrokePath(c);
        // the A: the bold font's (drawn as strokes it looked stretched)
        [color setFill];
        UIFont *font = [UIFont boldSystemFontOfSize:14];
        CGSize a = [@"A" sizeWithFont:font];
        [@"A" drawAtPoint:CGPointMake(16, roundf((26 - a.height) / 2)) withFont:font];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIButton *)transcribeButton:(BOOL)shown tint:(UIColor *)tint back:(UIColor *)back {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, 30, 26);
    b.backgroundColor = back;
    b.layer.cornerRadius = 7;
    [b setImage:transcribeIcon(shown, tint) forState:UIControlStateNormal];
    [b setImage:transcribeIcon(shown, [tint colorWithAlphaComponent:0.4f]) forState:UIControlStateHighlighted];
    b.adjustsImageWhenHighlighted = NO;
    return b;
}

- (void)textTapped {
    if (self.onTranscribe && self.media) self.onTranscribe(self.media);
}

- (void)showMedia:(NSDictionary *)media out:(BOOL)out room:(CGFloat)room {
    if (![[RGMedia keyOf:media] isEqualToString:[RGMedia keyOf:self.media]]) self.rgWantOpen = NO;
    self.media = media;
    self.rgOut = out;
    self.rgRoom = room;
    CGFloat w = self.bounds.size.width;
    self.rgTitle.frame = CGRectMake(50, 3, w - 50, 18);
    self.rgSub.frame = CGRectMake(50, 23, w - 50 - room, 16);
    self.rgTitle.textColor = RGSide(out, RGRoleText, 0x1d2733, 0xe8eaed, 0x1d2733, 0xe8eaed);
    self.rgSub.textColor = RGSide(out, RGRoleMeta, 0x5aa64b, 0x8fc58a, 0x7b8a99, 0x8b96a2);
    NSString *kind = media[@"kind"];
    NSString *title = RGStr(media[@"title"]);
    if ([kind isEqual:@"voice"]) title = RGL(@"Voice message");
    else if ([kind isEqual:@"note"]) title = RGL(@"Video message");
    else if (!title.length && [kind isEqual:@"video"]) title = RGL(@"Video");
    else if (!title.length && [kind isEqual:@"gif"]) title = @"GIF";
    self.rgTitle.text = title.length ? title : [kind isEqual:@"file"] ? RGL(@"File") : RGL(@"Audio");
    self.rgTitle.lineBreakMode = [kind isEqual:@"file"] ? NSLineBreakByTruncatingMiddle : NSLineBreakByTruncatingTail;
    // A voice message: its waveform instead of the title (0.8.2).
    NSArray *wave = RGArrOrNil(media[@"waveform"]);
    BOOL voice = [kind isEqual:@"voice"];
    self.rgSeek.media = media;
    self.rgSeek.values = voice ? (wave.count ? wave : @[@4]) : nil;
    self.rgSeek.tint = [self tint];
    [self restColor];
    self.rgTitle.hidden = voice;
    // (1.10.5) →A at the row's right, the waveform shorter for it.
    BOOL text = voice && [media[@"transcribe"] boolValue];
    [self.rgText removeFromSuperview];
    self.rgText = nil;
    if (text) {
        UIColor *tint = [self tint];
        UIButton *b = [RGMediaRow transcribeButton:[media[@"textShown"] boolValue] tint:tint back:[tint colorWithAlphaComponent:0.15f]];
        b.frame = CGRectMake(w - 32, 3, 30, 26);
        [b addTarget:self action:@selector(textTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:b];
        self.rgText = b;
    }
    if (voice) self.rgSeek.frame = CGRectMake(50, 2, MIN(w - 50 - (text ? 38 : 0), 150), 20);
    [self showPicture];
    [[RGMedia shared] autoLoad:media];
    [self refresh];
}

// (1.21.1) The row's picture (`pic`: { src, mini }): a song's cover cut
// round, a file's thumbnail with the square's corners; its blur first.
- (BOOL)hasPicture {
    NSString *kind = self.media[@"kind"];
    return ([kind isEqual:@"audio"] || [kind isEqual:@"file"]) && RGStr(RGDict(self.media[@"pic"])[@"src"]).length;
}

- (void)showPicture {
    NSDictionary *pic = [self hasPicture] ? RGDict(self.media[@"pic"]) : nil;
    NSString *src = RGStr(pic[@"src"]);
    BOOL round = [self.media[@"kind"] isEqual:@"audio"];
    if (!src.length) { self.rgPicture.image = nil; self.rgPictureURL = nil; return; }
    if ([src isEqualToString:self.rgPictureURL] && self.rgPicture.image) return;
    self.rgPictureURL = src;
    UIEdgeInsets corners = round ? UIEdgeInsetsMake(20, 20, 20, 20) : UIEdgeInsetsMake(7, 7, 7, 7);
    CGSize size = CGSizeMake(40, 40);
    UIImage *have = round ? [RGImages cachedCircle:src side:40] : [RGImages cachedPhoto:src size:size corners:corners];
    if (have) { self.rgPicture.image = have; return; }
    NSString *mini = RGStr(pic[@"mini"]);
    self.rgPicture.image = mini.length ? [RGImages mini:mini size:size corners:corners] : nil;
    __weak RGMediaRow *weakSelf = self;
    RGImageDone done = ^(UIImage *image) {
        RGMediaRow *me = weakSelf;
        if (image && me && [me.rgPictureURL isEqualToString:src]) me.rgPicture.image = image;
    };
    if (round) [RGImages circle:src side:40 done:done];
    else [RGImages photo:src size:size corners:corners done:done];
}

// Files, and videos / GIFs without a preview picture: loaded, then opened
// (only voice and music play here).
// (1.10.2) The waveform is all in the row's color until it's been played,
// then its unplayed part is pale, as before.
- (void)restColor {
    UIColor *pale = RGSide(self.rgOut, RGRolePale, 0xa8d99a, 0x4b6e48, 0xc5d6e8, 0x3c5368);
    // (1.18.3: not while it's the one playing: then the played part has
    // to show, also on ours the other side hasn't heard yet)
    UIColor *rest = [[RGMedia shared] isUnheard:self.media] && ![[RGMedia shared] isCurrent:self.media] ? [self tint] : pale;
    if (rest == self.rgSeek.rest) return;
    self.rgSeek.rest = rest;
    [self.rgSeek setNeedsDisplay];
}

- (BOOL)isFile {
    NSString *kind = self.media[@"kind"];
    return ![kind isEqual:@"voice"] && ![kind isEqual:@"audio"];
}

- (void)refresh {
    NSDictionary *media = self.media;
    if (!media) return;
    RGMedia *m = [RGMedia shared];
    BOOL loading = [m isLoading:media];
    BOOL here = [m fileFor:media] != nil;
    NSString *kind = media[@"kind"];
    NSTimeInterval duration = [media[@"duration"] doubleValue];
    NSString *size = [RGMediaRow sizeText:[media[@"size"] longLongValue]];
    RGRowIcon icon;
    NSString *sub;
    if (loading) {
        icon = RGIconLoading;
        int percent = (int)roundf(100 * [m progressOf:media]);
        sub = size.length && ![kind isEqual:@"voice"] ? [NSString stringWithFormat:RGL(@"%d%% of %@"), percent, size] : [NSString stringWithFormat:RGL(@"Loading... %d%%"), percent];
    } else if ([self isFile]) {
        // (1.21.1: a picture opens in the viewer, without a download first)
        icon = here || RGStr(media[@"image"]).length ? RGIconExt : RGIconDownload;
        NSString *ext = [media[@"ext"] isKindOfClass:[NSString class]] ? [media[@"ext"] uppercaseString] : @"";
        if (!ext.length && ![kind isEqual:@"file"]) ext = [kind isEqual:@"gif"] ? @"GIF" : @"MP4";
        sub = ext.length && size.length ? [NSString stringWithFormat:@"%@ %@", size, ext] : size;
        self.rgExt.text = ext.length ? ext : @"FILE";
    } else {
        BOOL current = [m isCurrent:media];
        icon = [m isPlaying:media] ? RGIconPause : RGIconPlay;
        // (1.10.4) Not on the phone yet: the download arrow (a tap still
        // loads and plays it).
        if (!current && !here) icon = RGIconDownload;
        NSString *length = duration > 0 ? [RGMediaRow durationText:duration] : @"";
        if (current) sub = length.length ? [NSString stringWithFormat:@"%@ / %@", [RGMediaRow durationText:[m audioTime]], length] : [RGMediaRow durationText:[m audioTime]];
        else if ([kind isEqual:@"audio"] && size.length) sub = length.length ? [NSString stringWithFormat:@"%@ · %@", length, size] : size;
        else sub = length;
    }
    // (1.12.0) Ours still being sent: what the outbox says, no arrow.
    if ([media[@"label"] isKindOfClass:[NSString class]] && [media[@"label"] length]) {
        sub = size.length && [self isFile] ? [NSString stringWithFormat:@"%@ · %@", size, media[@"label"]] : media[@"label"];
        if (icon == RGIconDownload) icon = [self isFile] ? RGIconExt : RGIconPlay;
    }
    self.rgSub.text = sub;
    // The waveform / the music's line: as far as it has played.
    BOOL current = [m isCurrent:media];
    self.rgSeek.progress = current ? [m audioProgress] : 0;
    if ([kind isEqual:@"audio"]) {
        // Music: while it's the one playing, a line to move in it, and
        // just the time played beside it.
        CGFloat w = self.bounds.size.width, room = self.rgRoom;
        self.rgSeek.hidden = !current;
        self.rgSub.frame = current ? CGRectMake(w - room - 40, 23, 40, 16) : CGRectMake(50, 23, w - 50 - room, 16);
        self.rgSub.textAlignment = current ? NSTextAlignmentRight : NSTextAlignmentLeft;
        if (current) {
            self.rgSub.text = [RGMediaRow durationText:[m audioTime]];
            self.rgSeek.frame = CGRectMake(50, 24, w - 50 - room - 46, 14);
        }
    } else {
        self.rgSeek.hidden = ![kind isEqual:@"voice"];
        self.rgSub.textAlignment = NSTextAlignmentLeft;
    }
    // (1.8.0) Our voice message the other side hasn't played: a dot after
    // its length, in the waveform's color.
    [self restColor];
    BOOL unheard = [kind isEqual:@"voice"] && [m isUnheard:media] && !loading && !current;
    self.rgUnheard.hidden = !unheard;
    if (unheard) {
        self.rgUnheard.backgroundColor = [self tint];
        CGFloat tw = ceilf([sub ?: @"" sizeWithFont:self.rgSub.font].width);
        self.rgUnheard.frame = CGRectMake(self.rgSub.frame.origin.x + tw + 5, self.rgSub.frame.origin.y + 5, 6, 6);
    }
    // (1.21.1) Over a picture: the icons on a dark veil; a file that's
    // here shows just its picture.
    BOOL picture = [self hasPicture];
    self.rgPicture.hidden = !picture;
    self.rgIcon.image = picture && icon == RGIconExt ? nil : [self iconImage:icon];
    self.rgExt.hidden = icon != RGIconExt || picture;
    self.rgRing.hidden = icon != RGIconLoading;
    if (icon == RGIconLoading) [self spin];
    else [self.rgRing.layer removeAllAnimations];
}

- (void)spin {
    if (!self.rgRing.image) self.rgRing.image = [RGMediaRow ringImage];
    if ([self.rgRing.layer animationForKey:@"spin"] || !self.window) return;
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
    a.toValue = @(2 * M_PI);
    a.duration = 1;
    a.repeatCount = HUGE_VALF;
    [self.rgRing.layer addAnimation:a forKey:@"spin"];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && !self.rgRing.hidden) [self spin];
}

- (void)mediaChanged:(NSNotification *)note {
    NSString *key = [RGMedia keyOf:self.media];
    if (!key.length || ![note.object isEqual:key]) return;
    [self refresh];
    if (self.rgWantOpen && [[RGMedia shared] fileFor:self.media]) {
        self.rgWantOpen = NO;
        if (self.onOpen && self.window) self.onOpen(self.media, [[RGMedia shared] fileFor:self.media]);
    }
    if (![[RGMedia shared] isLoading:self.media]) self.rgWantOpen = NO;
}

- (void)tapped {
    NSDictionary *media = self.media;
    if (!media || ![media[@"url"] length]) return;   // (1.12.0: ours still being sent)
    RGMedia *m = [RGMedia shared];
    if ([m isLoading:media]) { [m cancel:media]; return; }
    if ([self isFile]) {
        // (1.21.1) A picture sent as a file: the photo viewer, no download.
        if ([media[@"image"] isKindOfClass:[NSString class]] && [media[@"image"] length]) { if (self.onOpen) self.onOpen(media, nil); return; }
        NSString *file = [m fileFor:media];
        if (file) { if (self.onOpen) self.onOpen(media, file); return; }
        // (1.10.4: downloads only; a tap on it opens it, like Telegram.)
        [m load:media byHand:YES];
        return;
    }
    // (1.10.4) Not here yet: the arrow downloads it only; the play button
    // then shows, and plays it (several can load, then be played in any
    // order).
    if (![m fileFor:media] && ![m isCurrent:media]) { [m load:media byHand:YES]; return; }
    [m toggle:media];
}

#pragma mark - pictures

- (UIColor *)tint {
    return RGSide(self.rgOut, RGRoleAccent, 0x5fb35a, 0x5d9b58, 0x3a8bd6, 0x4a8fd0);
}

- (UIImage *)iconImage:(RGRowIcon)icon {
    static NSCache *cache;
    if (!cache) cache = [[NSCache alloc] init];
    BOOL square = [self isFile];
    BOOL veil = [self hasPicture];
    NSString *key = [NSString stringWithFormat:@"%d|%d|%d|%d|%d", (int)icon, (int)self.rgOut, (int)square, (int)RGThemeIndex, (int)veil];
    UIImage *have = [cache objectForKey:key];
    if (have) return have;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [(veil ? [UIColor colorWithWhite:0 alpha:0.35f] : [self tint]) setFill];
    if (square) [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 40, 40) cornerRadius:7] fill];
    else CGContextFillEllipseInRect(c, CGRectMake(0, 0, 40, 40));
    [[UIColor whiteColor] setFill];
    [[UIColor whiteColor] setStroke];
    if (icon == RGIconPlay) {
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(15, 11)];
        [p addLineToPoint:CGPointMake(30, 20)];
        [p addLineToPoint:CGPointMake(15, 29)];
        [p closePath];
        [p fill];
    } else if (icon == RGIconPause) {
        CGContextFillRect(c, CGRectMake(13, 12, 5, 16));
        CGContextFillRect(c, CGRectMake(22, 12, 5, 16));
    } else if (icon == RGIconDownload) {
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(20, 11)];
        [p addLineToPoint:CGPointMake(20, 28)];
        [p moveToPoint:CGPointMake(13, 21.5)];
        [p addLineToPoint:CGPointMake(20, 28.5)];
        [p addLineToPoint:CGPointMake(27, 21.5)];
        p.lineWidth = 2.5;
        p.lineCapStyle = kCGLineCapRound;
        p.lineJoinStyle = kCGLineJoinRound;
        [p stroke];
    } else if (icon == RGIconLoading) {
        UIBezierPath *p = [UIBezierPath bezierPath];
        [p moveToPoint:CGPointMake(15, 15)];
        [p addLineToPoint:CGPointMake(25, 25)];
        [p moveToPoint:CGPointMake(25, 15)];
        [p addLineToPoint:CGPointMake(15, 25)];
        p.lineWidth = 2;
        p.lineCapStyle = kCGLineCapRound;
        [p stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    [cache setObject:image forKey:key];
    return image;
}

// A quarter of a white ring, turned while loading.
+ (UIImage *)ringImage {
    static UIImage *ring;
    if (ring) return ring;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPathWithArcCenter:CGPointMake(20, 20) radius:16 startAngle:-M_PI_2 endAngle:M_PI_2 * 0.6 clockwise:YES];
    p.lineWidth = 2.5;
    p.lineCapStyle = kCGLineCapRound;
    [[UIColor whiteColor] setStroke];
    [p stroke];
    ring = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return ring;
}

@end
