#import "RGLang.h"
#import "RGPerf.h"
#import "RGTextView.h"
#import "RGTheme.h"
#import "RGImages.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>

static NSString * const RGLinkKind = @"RGLinkKind";
static NSString * const RGLinkValue = @"RGLinkValue";
static NSString * const RGSpoiler = @"RGSpoiler";     // its offset, as NSNumber
static NSString * const RGStrike = @"RGStrike";
static NSString * const RGQuote = @"RGQuote";
static NSString * const RGEmojiPic = @"RGEmojiPic";   // an emoji drawn as a picture (1.4.4): its link
static NSString * const RGEmojiTint = @"RGEmojiTint";     // (1.20.0) a text-colored custom emoji: the text's color
static NSString * const RGEmojiNative = @"RGEmojiNative";   // one iOS 6 has: drawn with its own font, as a picture
static NSString * const RGEmojiAnim = @"RGEmojiAnim";       // (1.20.2) a custom emoji that can play: its id

#import <objc/runtime.h>

// 1.20.2: custom emoji playing in texts (messages, the chat and topic
// lists), only in views on screen. At most kMaxKinds different ones at a
// time (iOS 6 keeps every frame in memory; the same emoji elsewhere shares
// its frames) and kMaxPlaces places. Spots are noted while the text draws
// (drawEmojiIn), then put in place (commit).
static const NSUInteger kMaxKinds = 24, kMaxPlaces = 60;
static NSCountedSet *playingKinds;
static NSUInteger playingPlaces;
static NSHashTable *emojiHosts;

@interface RGEmojiPlay : NSObject
@property (nonatomic, weak) UIView *host;
@property (nonatomic, strong) NSMutableArray *pending;          // spots of this draw: { key, id, box }
@property (nonatomic, strong) NSMutableDictionary *overlays;    // key -> { view, id, on }
@property (nonatomic, assign) BOOL scheduled, wants;
@end

@implementation RGEmojiPlay
- (void)releaseAll {
    BOOL any = self.overlays.count > 0;
    // (One that played was left out of the drawn text: drawn again with
    // its still, else its place stayed empty when it came back on screen.)
    if (any) [self.host setNeedsDisplay];
    for (NSDictionary *o in self.overlays.allValues) {
        [o[@"view"] removeFromSuperview];
        [playingKinds removeObject:o[@"id"]];
        playingPlaces--;
    }
    [self.overlays removeAllObjects];
    if (any) dispatch_async(dispatch_get_main_queue(), ^{
        for (UIView *v in [emojiHosts allObjects]) {
            RGEmojiPlay *st = objc_getAssociatedObject(v, @selector(emojiPlay));
            if (st.wants && v.window) [v setNeedsDisplay];
        }
    });
}
- (void)dealloc { [self releaseAll]; }
@end

static RGEmojiPlay *playOf(UIView *v, BOOL make) {
    RGEmojiPlay *st = objc_getAssociatedObject(v, @selector(emojiPlay));
    if (!st && make) {
        st = [[RGEmojiPlay alloc] init];
        st.host = v;
        st.overlays = [NSMutableDictionary dictionary];
        objc_setAssociatedObject(v, @selector(emojiPlay), st, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (!emojiHosts) {
            emojiHosts = [NSHashTable weakObjectsHashTable];
            playingKinds = [NSCountedSet set];
            [[NSNotificationCenter defaultCenter] addObserverForName:@"RGAnimatedEmojiChanged" object:nil queue:nil usingBlock:^(NSNotification *n) {
                for (UIView *h in [emojiHosts allObjects]) {
                    if (![RGTheme animatedEmoji]) [playOf(h, NO) releaseAll];
                    [h setNeedsDisplay];
                }
            }];
        }
        [emojiHosts addObject:v];
    }
    return st;
}

// Shown: in a window, and nothing up the chain hidden.
static BOOL isShown(UIView *v) {
    if (!v.window) return NO;
    for (UIView *u = v; u; u = u.superview) if (u.hidden || u.alpha < 0.01f) return NO;
    return YES;
}

// (1.20.2) Players that stopped while their text stayed (iOS 6's table
// hides a row that scrolled away and shows it again; the hidden image view
// stops, and nothing redraws the text) are started again, twice a second
// while any play.
static NSTimer *emojiTimer;

@interface RGEmojiTick : NSObject
@end

@implementation RGEmojiTick
+ (void)tick:(NSTimer *)timer {
    RGPERF("emoji.tick");
    if (!playingPlaces) { [emojiTimer invalidate]; emojiTimer = nil; return; }
    for (UIView *h in [emojiHosts allObjects]) {
        RGEmojiPlay *st = objc_getAssociatedObject(h, @selector(emojiPlay));
        if (!st.overlays.count || !isShown(h)) continue;
        BOOL restarted = NO;
        for (NSDictionary *o in st.overlays.allValues) {
            UIImageView *v = o[@"view"];
            if ([o[@"on"] boolValue] && !v.isAnimating) { [v startAnimating]; restarted = YES; }
        }
        if (restarted) [h setNeedsDisplay];   // (the still under it goes)
    }
}
@end

static void startEmojiTimer(void) {
    if (emojiTimer) return;
    emojiTimer = [NSTimer timerWithTimeInterval:0.5 target:[RGEmojiTick class] selector:@selector(tick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:emojiTimer forMode:NSRunLoopCommonModes];
}

// The spots this draw noted, put in place: gone ones stop, new ones play
// while there's room.
static void commitEmoji(RGEmojiPlay *st) {
    st.scheduled = NO;
    UIView *host = st.host;
    NSArray *spots = st.pending ?: @[];
    st.pending = nil;
    if (!host || !host.window || ![RGTheme animatedEmoji]) { [st releaseAll]; return; }
    NSMutableSet *keys = [NSMutableSet set];
    for (NSDictionary *sp in spots) [keys addObject:sp[@"key"]];
    BOOL freed = NO;
    for (NSString *k in [st.overlays allKeys]) {
        if ([keys containsObject:k]) continue;
        NSDictionary *o = st.overlays[k];
        if ([o[@"on"] boolValue]) [host setNeedsDisplay];
        [o[@"view"] removeFromSuperview];
        [playingKinds removeObject:o[@"id"]];
        playingPlaces--;
        [st.overlays removeObjectForKey:k];
        freed = YES;
    }
    st.wants = NO;
    for (NSDictionary *sp in spots) {
        NSString *k = sp[@"key"], *cid = sp[@"id"];
        if (st.overlays[k]) {
            UIImageView *v = st.overlays[k][@"view"];
            if ([st.overlays[k][@"on"] boolValue] && !v.isAnimating && isShown(host)) {
                [v startAnimating];
                if (v.isAnimating) [host setNeedsDisplay];
            }
            continue;
        }
        if (playingPlaces >= kMaxPlaces || (![playingKinds countForObject:cid] && playingKinds.count >= kMaxKinds)) { st.wants = YES; continue; }
        [playingKinds addObject:cid];
        playingPlaces++;
        CGRect box = [sp[@"box"] CGRectValue];
        UIImageView *v = [[UIImageView alloc] initWithFrame:box];
        v.userInteractionEnabled = NO;
        v.backgroundColor = [UIColor clearColor];
        [host addSubview:v];
        NSMutableDictionary *o = [@{ @"view": v, @"id": cid } mutableCopy];
        st.overlays[k] = o;
        NSString *url = [NSString stringWithFormat:@"/api/v1/custom-emoji/%@?s=64&m=anim", cid];
        __weak RGEmojiPlay *weakSt = st;
        [RGImages emojiAnimation:url size:box.size done:^(UIImage *image) {
            RGEmojiPlay *me = weakSt;
            if (!me || me.overlays[k] != o) return;
            if (!image.images.count) return;   // (a still one: its picture stays; the place stays taken)
            // (Frames as animationImages, the first as its image: an
            // animated UIImage as `image` came back blank on iOS 6 after its
            // view had left the screen.)
            v.animationImages = image.images;
            v.animationDuration = image.duration > 0 ? image.duration : image.images.count / 15.0;
            v.image = image.images.firstObject;
            [v startAnimating];
            o[@"on"] = @YES;
            startEmojiTimer();
            [me.host setNeedsDisplay];   // (its still goes)
        }];
    }
    if (freed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            for (UIView *h in [emojiHosts allObjects]) {
                RGEmojiPlay *o = playOf(h, NO);
                if (o.wants && h.window && h != host) [h setNeedsDisplay];
            }
        });
    }
}

// An emoji iOS 6 has, drawn once with the phone's Apple Color Emoji into a
// picture (1.4.4): measuring many in a text took ~30 ms each, drawing one
// picture is cheap. Kept per emoji and size.
static UIImage *nativeEmoji(NSString *emoji, CGFloat side) {
    static NSCache *made;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ made = [[NSCache alloc] init]; made.countLimit = 400; });
    NSString *key = [NSString stringWithFormat:@"%@|%.0f", emoji, side];
    UIImage *have = [made objectForKey:key];
    if (have) return have;
    CTFontRef font = CTFontCreateWithName(CFSTR("AppleColorEmoji"), roundf(side * 0.84f), NULL);
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:emoji attributes:@{ (NSString *)kCTFontAttributeName: (__bridge id)font }];
    CFRelease(font);
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)a);
    CGFloat ascent = 0, descent = 0;
    CGFloat w = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetTextMatrix(c, CGAffineTransformIdentity);
    CGContextTranslateCTM(c, 0, side);
    CGContextScaleCTM(c, 1, -1);
    CGContextSetTextPosition(c, roundf((side - w) / 2), roundf((side - ascent - descent) / 2 + descent));
    CTLineDraw(line, c);
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    CFRelease(line);
    if (image) [made setObject:image forKey:key];
    return image;
}

// An emoji picture's room: a square a bit bigger than the text, sitting on
// the baseline like a letter (most of it above).
static CGFloat emojiSide(CGFloat pointSize) { return roundf(pointSize * 1.25f); }
static CGFloat emojiAscent(void *ref) { return roundf(*(CGFloat *)ref * 0.8f); }
static CGFloat emojiDescent(void *ref) { CGFloat s = *(CGFloat *)ref; return s - roundf(s * 0.8f); }
static CGFloat emojiWidth(void *ref) { return *(CGFloat *)ref + 1; }

static CTRunDelegateRef emojiDelegate(CGFloat side) {
    // One per size, kept for good (there are only a few sizes).
    static NSMutableDictionary *made;
    @synchronized ([RGTextView class]) {
        if (!made) made = [NSMutableDictionary dictionary];
        id have = made[@(side)];
        if (have) return (__bridge CTRunDelegateRef)have;
        CGFloat *ref = malloc(sizeof(CGFloat));
        *ref = side;
        CTRunDelegateCallbacks cb;
        memset(&cb, 0, sizeof(cb));
        cb.version = kCTRunDelegateVersion1;
        cb.getAscent = emojiAscent;
        cb.getDescent = emojiDescent;
        cb.getWidth = emojiWidth;
        CTRunDelegateRef d = CTRunDelegateCreate(&cb, ref);
        made[@(side)] = (__bridge_transfer id)d;
        return d;
    }
}

static UIColor *linkColor(void) {
    return RGColor(0x2481cc, 0x6fb0f0);
}

@interface RGTextView ()
@property (nonatomic, assign) CTFrameRef rgFrame;
@property (nonatomic, assign) BOOL rgDecor;
@property (nonatomic, assign) BOOL rgHasEmoji;
@property (nonatomic, assign) NSRange rgMark;
@end

@implementation RGTextView

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        // Opaque in the bubble's color (set by the row): cheaper to scroll.
        self.opaque = YES;
        // iOS 6: the drawing itself happens on a background thread, so a
        // row coming into view doesn't hold up the scrolling.
        if ([self.layer respondsToSelector:@selector(setDrawsAsynchronously:)]) self.layer.drawsAsynchronously = YES;
        self.contentMode = UIViewContentModeTopLeft;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
        [self addGestureRecognizer:tap];
    }
    return self;
}

- (void)dealloc {
    if (_rgFrame) CFRelease(_rgFrame);
}

#pragma mark - playing custom emoji (1.20.2)

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [RGTextView emojiHostMoved:self];
}

+ (void)emojiHostMoved:(UIView *)view {
    RGEmojiPlay *st = playOf(view, NO);
    if (!view.window) [st releaseAll];
    else {
        for (NSDictionary *o in st.overlays.allValues)
            if ([o[@"on"] boolValue] && ![o[@"view"] isAnimating]) [o[@"view"] startAnimating];
        if (st || [RGTheme animatedEmoji]) [view setNeedsDisplay];
    }
}

+ (void)emojiTextChanged:(UIView *)view {
    [playOf(view, NO) releaseAll];
}

#pragma mark - building

static CTFontRef ctFont(UIFont *font, BOOL bold, BOOL italic, BOOL mono) {
    NSString *name = mono ? @"Courier" : @"Helvetica";
    if (!mono && bold && italic) name = @"Helvetica-BoldOblique";
    else if (!mono && bold) name = @"Helvetica-Bold";
    else if (!mono && italic) name = @"Helvetica-Oblique";
    else if (mono && bold) name = @"Courier-Bold";
    return CTFontCreateWithName((__bridge CFStringRef)name, font.pointSize - (mono ? 1 : 0), NULL);
}

+ (NSAttributedString *)text:(NSString *)text entities:(NSArray *)entities emoji:(NSArray *)emoji font:(UIFont *)font color:(UIColor *)color {
    NSAttributedString *plain = [self text:text entities:entities font:font color:color];
    return [self withEmoji:plain emoji:emoji size:font.pointSize];
}

+ (NSAttributedString *)plain:(NSString *)text emoji:(NSArray *)emoji font:(NSString *)fontName size:(CGFloat)size
                        color:(UIColor *)color spans:(NSArray *)spans {
    text = text ?: @"";
    CTFontRef font = CTFontCreateWithName((__bridge CFStringRef)fontName, size, NULL);
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text attributes:@{
        (NSString *)kCTFontAttributeName: (__bridge id)font,
        (NSString *)kCTForegroundColorAttributeName: (__bridge id)color.CGColor }];
    CFRelease(font);
    for (NSArray *span in spans) {
        if (![span isKindOfClass:[NSArray class]] || span.count < 3) continue;
        NSUInteger o = [span[0] unsignedIntegerValue], l = [span[1] unsignedIntegerValue];
        if (o >= text.length) continue;
        l = MIN(l, text.length - o);
        id v = span[2];
        if ([v isKindOfClass:[UIColor class]]) {
            [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(__bridge id)((UIColor *)v).CGColor range:NSMakeRange(o, l)];
        } else if ([v isEqual:@"rg:underline"]) {
            [s addAttribute:(NSString *)kCTUnderlineStyleAttributeName value:@(kCTUnderlineStyleSingle) range:NSMakeRange(o, l)];
        } else if ([v isEqual:@"rg:strike"]) {
            [s addAttribute:RGStrike value:@YES range:NSMakeRange(o, l)];
        } else if ([v isEqual:@"rg:spoiler"]) {
            [s addAttribute:RGSpoiler value:@(o) range:NSMakeRange(o, l)];
        } else if ([v isKindOfClass:[NSString class]]) {
            CTFontRef f = CTFontCreateWithName((__bridge CFStringRef)v, size, NULL);
            [s addAttribute:(NSString *)kCTFontAttributeName value:(__bridge id)f range:NSMakeRange(o, l)];
            CFRelease(f);
        }
    }
    return [self withEmoji:s emoji:emoji size:size];
}

+ (void)drawDecorIn:(CTLineRef)line origin:(CGPoint)origin {
    CGContextRef c = UIGraphicsGetCurrentContext();
    if (!c) return;
    for (id r in (__bridge NSArray *)CTLineGetGlyphRuns(line)) {
        CTRunRef run = (__bridge CTRunRef)r;
        NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(run);
        BOOL strike = attrs[RGStrike] != nil, spoiler = attrs[RGSpoiler] != nil;
        if (!strike && !spoiler) continue;
        CFRange sr = CTRunGetStringRange(run);
        CGFloat ascent = 0, descent = 0;
        CGFloat w = CTRunGetTypographicBounds(run, CFRangeMake(0, 0), &ascent, &descent, NULL);
        CGFloat x = CTLineGetOffsetForStringIndex(line, sr.location, NULL);
        CGRect box = CGRectMake(origin.x + x, origin.y - ascent, w, ascent + descent);
        if (strike) {
            CGColorRef color = (__bridge CGColorRef)attrs[(NSString *)kCTForegroundColorAttributeName];
            if (color) CGContextSetFillColorWithColor(c, color);
            CGContextFillRect(c, CGRectMake(box.origin.x, roundf(origin.y - ascent * 0.33f), box.size.width, 1));
        }
        if (spoiler) {
            CGContextSetFillColorWithColor(c, RGColor(0xb3bfcc, 0x3a4654).CGColor);
            CGContextFillRect(c, CGRectInset(box, -1, 0));
        }
    }
}

+ (NSArray *)emojiIn:(NSString *)text {
    NSUInteger n = text.length;
    if (!n) return @[];
    // Code points and where each starts (UTF-16).
    NSMutableArray *cps = [NSMutableArray array], *at = [NSMutableArray array];
    BOOL any = NO;
    for (NSUInteger i = 0; i < n; ) {
        unichar u = [text characterAtIndex:i];
        uint32_t cp = u;
        NSUInteger len = 1;
        if (u >= 0xD800 && u < 0xDC00 && i + 1 < n) {
            unichar l = [text characterAtIndex:i + 1];
            if (l >= 0xDC00 && l < 0xE000) { cp = 0x10000 + ((u - 0xD800) << 10) + (l - 0xDC00); len = 2; }
        }
        if (cp >= 0x2000 || cp == 0xA9 || cp == 0xAE) any = YES;
        [cps addObject:@(cp)];
        [at addObject:@(i)];
        i += len;
    }
    if (!any) return @[];
    [at addObject:@(n)];
    NSMutableArray *out = [NSMutableArray array];
    NSUInteger count = cps.count;
    for (NSUInteger i = 0; i < count; ) {
        uint32_t cp = [cps[i] unsignedIntValue];
        BOOL keycap = (cp == '#' || cp == '*' || (cp >= '0' && cp <= '9')) && i + 1 < count &&
            ([cps[i + 1] unsignedIntValue] == 0xFE0F || [cps[i + 1] unsignedIntValue] == 0x20E3);
        if (cp < 0x2000 && cp != 0xA9 && cp != 0xAE && !keycap) { i++; continue; }
        // The longest run of code points the pack has a picture for (its
        // names: Twemoji's, hex joined by "-", with or without VS16).
        NSUInteger found = 0;
        NSString *pic = nil;
        for (NSUInteger len = MIN(count - i, (NSUInteger)10); len >= 1 && !found; len--) {
            NSMutableArray *hex = [NSMutableArray array], *bare = [NSMutableArray array];
            for (NSUInteger k = i; k < i + len; k++) {
                uint32_t c = [cps[k] unsignedIntValue];
                NSString *h = [NSString stringWithFormat:@"%x", c];
                [hex addObject:h];
                if (c != 0xFE0F) [bare addObject:h];
            }
            for (NSArray *parts in @[hex, bare]) {
                if (!parts.count) continue;
                NSString *url = [NSString stringWithFormat:@"/emoji/%@.png?v=tg2", [parts componentsJoinedByString:@"-"]];
                if ([RGImages packHas:url]) { found = len; pic = url; break; }
            }
        }
        if (!found) { i++; continue; }
        NSUInteger o = [at[i] unsignedIntegerValue], end = [at[i + found] unsignedIntegerValue];
        [out addObject:@[@(o), @(end - o), pic, @0]];
        i += found;
    }
    return out;
}

+ (NSAttributedString *)withEmoji:(NSAttributedString *)plain emoji:(NSArray *)emoji size:(CGFloat)pointSize {
    if (![emoji isKindOfClass:[NSArray class]] || !emoji.count) return plain;
    BOOL all = emoji.count > 8;
    NSMutableAttributedString *s = [plain mutableCopy];
    CGFloat side = emojiSide(pointSize);
    CTRunDelegateRef delegate = emojiDelegate(side);
    // From the end, so earlier offsets stay right.
    for (NSArray *e in [emoji reverseObjectEnumerator]) {
        if (![e isKindOfClass:[NSArray class]] || e.count < 4) continue;
        NSUInteger o = [e[0] unsignedIntegerValue], l = [e[1] unsignedIntegerValue];
        NSString *pic = [e[2] isKindOfClass:[NSString class]] ? e[2] : nil;
        if (!pic || !l || o + l > s.length) continue;   // (trimmed off the end)
        // One iOS 6 has: the pack's picture when it has one (1.6.1: Apple's
        // current look, e.g. 🔥 changed since iOS 6); else iOS 6 draws it.
        BOOL native = [e[3] boolValue] && ![RGImages packHas:pic];
        if (native && !all) continue;          // (and there are few)
        NSMutableDictionary *attrs = [[s attributesAtIndex:o effectiveRange:NULL] mutableCopy];
        // (1.20.0) A custom emoji: [.., id, repaint]. A tap opens its pack
        // (unless it's in a link); a text-colored one takes the text's color.
        if (e.count >= 6 && [e[4] isKindOfClass:[NSString class]]) {
            if (!attrs[RGLinkKind]) { attrs[RGLinkKind] = @"emoji"; attrs[RGLinkValue] = e[4]; }
            if (![e[5] boolValue]) attrs[RGEmojiAnim] = e[4];   // (1.20.2: a text-colored one stays still)
            if ([e[5] boolValue] && attrs[(NSString *)kCTForegroundColorAttributeName]) attrs[RGEmojiTint] = attrs[(NSString *)kCTForegroundColorAttributeName];
        }
        attrs[(NSString *)kCTRunDelegateAttributeName] = (__bridge id)delegate;
        // (iOS 6's fonts have no glyph for U+FFFC: CoreText drew its
        // missing-character box under the picture. Clear, it isn't seen.)
        attrs[(NSString *)kCTForegroundColorAttributeName] = (__bridge id)[UIColor clearColor].CGColor;
        // (One iOS 6 has: its own Apple emoji, drawn as a picture.)
        if (native) attrs[RGEmojiNative] = [s.string substringWithRange:NSMakeRange(o, l)];
        else attrs[RGEmojiPic] = pic;
        // (U+FFFC: the object replacement character, room for the picture.)
        [s replaceCharactersInRange:NSMakeRange(o, l) withAttributedString:[[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:attrs]];
    }
    return s;
}

+ (NSCharacterSet *)blankSet {
    static NSCharacterSet *set;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableCharacterSet *s = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
        // (Posts often end with invisible fillers: on a line of their own,
        // the time went beside that empty line, into a quote's block.)
        [s addCharactersInString:@"\u200B\u200C\u200D\u200E\u200F\u2060\u2061\u2062\u2063\u2064\uFEFF\u2800\u3164\u115F\u1160\uFFA0\u00AD\u034F\u180E"];
        set = [s copy];
    });
    return set;
}

+ (NSAttributedString *)text:(NSString *)text entities:(NSArray *)entities font:(UIFont *)font color:(UIColor *)color {
    text = text ?: @"";
    // Trailing spaces and line breaks (common in channel posts) would add
    // an empty line under the text.
    NSUInteger end = text.length;
    NSCharacterSet *blank = [self blankSet];
    while (end > 0 && [blank characterIsMember:[text characterAtIndex:end - 1]]) end--;
    if (end < text.length && end > 0) text = [text substringToIndex:end];
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text];
    NSUInteger len = text.length;
    // (1.19.0) Links: the light blue on light text (a dark bubble, also
    // one of the user's colors), else the dark one.
    CGFloat white = 0, alpha = 0;
    if (![color getWhite:&white alpha:&alpha]) {
        CGFloat r = 0, g = 0, b = 0;
        [color getRed:&r green:&g blue:&b alpha:&alpha];
        white = 0.299f * r + 0.587f * g + 0.114f * b;
    }
    UIColor *links = white > 0.6f ? [UIColor colorWithRed:0x6f / 255.0 green:0xb0 / 255.0 blue:0xf0 / 255.0 alpha:1]
                                  : [UIColor colorWithRed:0x24 / 255.0 green:0x81 / 255.0 blue:0xcc / 255.0 alpha:1];
    // Per character: what applies (so fonts combine: bold + italic).
    NSUInteger n = len;
    char *bold = calloc(n + 1, 1), *italic = calloc(n + 1, 1), *mono = calloc(n + 1, 1);
    for (NSDictionary *e in entities) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (o < 0 || l <= 0 || (NSUInteger)o >= len) continue;
        if ((NSUInteger)(o + l) > len) l = len - o;   // (the text was trimmed)
        NSRange r = NSMakeRange(o, l);
        NSString *t = e[@"t"];
        NSString *piece = [text substringWithRange:r];
        if ([t isEqualToString:@"bold"]) memset(bold + o, 1, l);
        else if ([t isEqualToString:@"italic"]) memset(italic + o, 1, l);
        else if ([t isEqualToString:@"code"] || [t isEqualToString:@"pre"]) memset(mono + o, 1, l);
        else if ([t isEqualToString:@"underline"]) [s addAttribute:(NSString *)kCTUnderlineStyleAttributeName value:@(kCTUnderlineStyleSingle) range:r];
        else if ([t isEqualToString:@"strike"]) [s addAttribute:RGStrike value:@YES range:r];
        else if ([t isEqualToString:@"spoiler"]) [s addAttribute:RGSpoiler value:@(o) range:r];
        else if ([t isEqualToString:@"quote"]) {
            // Room for its bar: the quoted paragraphs start 10 pt in (the
            // block's background reaches the right edge).
            [s addAttribute:RGQuote value:@YES range:r];
            CGFloat indent = 10;
            CTParagraphStyleSetting set[2] = {
                { kCTParagraphStyleSpecifierHeadIndent, sizeof(CGFloat), &indent },
                { kCTParagraphStyleSpecifierFirstLineHeadIndent, sizeof(CGFloat), &indent } };
            CTParagraphStyleRef style = CTParagraphStyleCreate(set, 2);
            [s addAttribute:(NSString *)kCTParagraphStyleAttributeName value:(__bridge id)style range:r];
            CFRelease(style);
        }
        else if ([t isEqualToString:@"tag"]) [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(id)links.CGColor range:r];
        else {
            NSString *kind = nil, *value = nil;
            if ([t isEqualToString:@"url"]) { kind = @"url"; value = [e[@"u"] isKindOfClass:[NSString class]] ? e[@"u"] : piece; }
            else if ([t isEqualToString:@"email"]) { kind = @"email"; value = piece; }
            else if ([t isEqualToString:@"phone"]) { kind = @"phone"; value = piece; }
            else if ([t isEqualToString:@"mention"]) { kind = @"mention"; value = [piece hasPrefix:@"@"] ? [piece substringFromIndex:1] : piece; }
            else if ([t isEqualToString:@"mentionName"]) { kind = @"user"; value = [e[@"user"] description]; }
            else if ([t isEqualToString:@"hashtag"]) { kind = @"hashtag"; value = piece; }   // 1.22.0
            else if ([t isEqualToString:@"command"]) { kind = @"command"; value = piece; }   // 1.22.0: /start
            if (kind && value.length) {
                [s addAttribute:RGLinkKind value:kind range:r];
                [s addAttribute:RGLinkValue value:value range:r];
                [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(id)links.CGColor range:r];
            }
        }
    }
    // Default color first, then fonts in runs of the same style.
    [s enumerateAttribute:(NSString *)kCTForegroundColorAttributeName inRange:NSMakeRange(0, len) options:0
               usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (!value) [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(id)color.CGColor range:range];
    }];
    NSUInteger i = 0;
    while (i < len) {
        NSUInteger j = i + 1;
        while (j < len && bold[j] == bold[i] && italic[j] == italic[i] && mono[j] == mono[i]) j++;
        CTFontRef f = ctFont(font, bold[i], italic[i], mono[i]);
        [s addAttribute:(NSString *)kCTFontAttributeName value:(__bridge id)f range:NSMakeRange(i, j - i)];
        CFRelease(f);
        i = j;
    }
    free(bold); free(italic); free(mono);
    return s;
}

// Everything measured once per row (0.5.5): one framesetter and one frame,
// which the view then draws as it is (no new layout while scrolling).
static const CGFloat kPathH = 30000;   // the frame's path: far taller than any text

+ (NSDictionary *)layout:(NSAttributedString *)text width:(CGFloat)width {
    if (!text.length) return @{ @"size": [NSValue valueWithCGSize:CGSizeZero], @"single": @(-1), @"lastW": @(-1) };
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CGSize size = CTFramesetterSuggestFrameSizeWithConstraints(fs, CFRangeMake(0, 0), NULL, CGSizeMake(width, kPathH), NULL);
    CGPathRef path = CGPathCreateWithRect(CGRectMake(0, 0, width, kPathH), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), path, NULL);
    CGPathRelease(path);
    CFRelease(fs);
    CFArrayRef lines = CTFrameGetLines(frame);
    CFIndex n = CFArrayGetCount(lines);
    CGFloat lastW = -1, single = -1, quoteEnd = -1;
    // The width from the lines themselves, indents included: the suggested
    // size leaves out a quote's indent, which cut its last letters (0.6.2).
    if (n > 0) {
        CGPoint *origins = malloc(sizeof(CGPoint) * n);
        CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
        for (CFIndex i = 0; i < n; i++) {
            CTLineRef line = CFArrayGetValueAtIndex(lines, i);
            CGFloat w = origins[i].x + CTLineGetTypographicBounds(line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth(line);
            size.width = MAX(size.width, MIN(width, w));
        }
        free(origins);
    }
    __block BOOL quoted = NO;
    [text enumerateAttribute:RGQuote inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(id v, NSRange r, BOOL *stop) {
        if (v) { quoted = YES; *stop = YES; }
    }];
    if (quoted) size.width = width;   // (a quote's block is as wide as the text can be)
    if (n > 0) {
        CTLineRef line = CFArrayGetValueAtIndex(lines, n - 1);
        CGPoint origin;   // (x: a quote's indent)
        CTFrameGetLineOrigins(frame, CFRangeMake(n - 1, 1), &origin);
        lastW = ceilf(origin.x + CTLineGetTypographicBounds(line, NULL, NULL, NULL) - CTLineGetTrailingWhitespaceWidth(line));
        if (n == 1) single = lastW;
        // (1.22.4) The last line with something to see quoted: where its
        // block ends (drawQuotes: the line's descent + 2), so the time can
        // go under it. (Lines of only blanks after it don't count.)
        NSCharacterSet *blank = [self blankSet];
        for (CFIndex i = n - 1; i >= 0; i--) {
            CTLineRef ln = CFArrayGetValueAtIndex(lines, i);
            CFRange r = CTLineGetStringRange(ln);
            NSString *piece = r.location + r.length <= (CFIndex)text.length ? [text.string substringWithRange:NSMakeRange(r.location, r.length)] : @"";
            if (![piece stringByTrimmingCharactersInSet:blank].length) continue;
            CGPoint at;
            CTFrameGetLineOrigins(frame, CFRangeMake(i, 1), &at);
            CFArrayRef runs = CTLineGetGlyphRuns(ln);
            for (CFIndex k = 0; k < CFArrayGetCount(runs); k++) {
                NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(CFArrayGetValueAtIndex(runs, k));
                if (!attrs[RGQuote]) continue;
                CGFloat descent = 0;
                CTLineGetTypographicBounds(ln, NULL, &descent, NULL);
                quoteEnd = ceilf(kPathH - at.y + descent + 2);
                break;
            }
            break;
        }
    }
    // Strike, spoiler or quote: drawn over / under the text (else skipped).
    __block BOOL decor = NO;
    [text enumerateAttributesInRange:NSMakeRange(0, text.length) options:0 usingBlock:^(NSDictionary *attrs, NSRange range, BOOL *stop) {
        if (attrs[RGStrike] || attrs[RGSpoiler] || attrs[RGQuote]) { decor = YES; *stop = YES; }
    }];
    return @{ @"size": [NSValue valueWithCGSize:CGSizeMake(ceilf(size.width), ceilf(size.height) + 1)],
              @"single": @(single), @"lastW": @(lastW), @"decor": @(decor), @"quoteEnd": @(quoteEnd),
              @"frame": (__bridge_transfer id)frame };
}

#pragma mark - drawing

- (void)setText:(NSAttributedString *)text layout:(NSDictionary *)layout {
    if (text == _text && layout[@"frame"] == (__bridge id)_rgFrame) return;   // (the same row again)
    _text = text;
    if (_rgFrame) CFRelease(_rgFrame);
    id frame = layout[@"frame"];
    _rgFrame = frame ? (CTFrameRef)CFRetain((__bridge CFTypeRef)frame) : NULL;
    _rgDecor = [layout[@"decor"] boolValue];
    __block BOOL pics = NO;
    if (text.length) [text enumerateAttribute:RGEmojiPic inRange:NSMakeRange(0, text.length) options:0
        usingBlock:^(id value, NSRange range, BOOL *stop) { if (value) { pics = YES; *stop = YES; } }];
    if (!pics && text.length) [text enumerateAttribute:RGEmojiNative inRange:NSMakeRange(0, text.length) options:0
        usingBlock:^(id value, NSRange range, BOOL *stop) { if (value) { pics = YES; *stop = YES; } }];
    _rgHasEmoji = pics;
    // (1.20.2) Custom emoji that may play: the new text's, after the old ones stop.
    __block BOOL anim = NO;
    if (pics) [text enumerateAttribute:RGEmojiAnim inRange:NSMakeRange(0, text.length) options:0
        usingBlock:^(id value, NSRange range, BOOL *stop) { if (value) { anim = YES; *stop = YES; } }];
    (void)anim;
    [RGTextView emojiTextChanged:self];
    [self setNeedsDisplay];
}

- (CTFrameRef)frameRef {
    return _rgFrame;
}

// Lines with their origins in view coordinates (top-left based, y = baseline).
- (void)eachLine:(void (^)(CTLineRef line, CGPoint origin))block {
    CTFrameRef frame = [self frameRef];
    if (!frame) return;
    CFArrayRef lines = CTFrameGetLines(frame);
    CFIndex count = CFArrayGetCount(lines);
    if (!count) return;
    CGPoint *origins = malloc(sizeof(CGPoint) * count);
    CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
    for (CFIndex i = 0; i < count; i++) {
        block(CFArrayGetValueAtIndex(lines, i), CGPointMake(origins[i].x, kPathH - origins[i].y));
    }
    free(origins);
}

- (void)drawRect:(CGRect)rect {
    CTFrameRef frame = [self frameRef];
    if (!frame) return;
    CGContextRef c = UIGraphicsGetCurrentContext();
    BOOL decor = self.rgDecor;
    // Quotes, behind the text: one block per run of quoted lines (0.6.2:
    // the bar used to break between lines), a tinted background with
    // rounded corners and a solid bar on the left, like Telegram's.
    if (decor) [self drawQuotes:c];
    if (self.rgMark.length) [self drawMark:c];
    CGContextSaveGState(c);
    CGContextSetTextMatrix(c, CGAffineTransformIdentity);
    CGContextTranslateCTM(c, 0, kPathH);
    CGContextScaleCTM(c, 1, -1);
    CTFrameDraw(frame, c);
    CGContextRestoreGState(c);
    [self drawEmoji];
    // Strike lines and spoiler blocks over the text.
    if (decor) [self eachRun:^(CTRunRef run, NSDictionary *attrs, CGRect box) {
        if (attrs[RGStrike]) {
            CGColorRef color = (__bridge CGColorRef)attrs[(NSString *)kCTForegroundColorAttributeName];
            if (color) CGContextSetFillColorWithColor(c, color);
            CGContextFillRect(c, CGRectMake(box.origin.x, roundf(CGRectGetMidY(box)) + 1, box.size.width, 1));
        }
        NSNumber *spoiler = attrs[RGSpoiler];
        if (spoiler && ![self.revealed containsObject:spoiler]) {
            CGContextSetFillColorWithColor(c, RGColor(0xb3bfcc, 0x3a4654).CGColor);
            CGContextFillRect(c, CGRectInset(box, -1, 0));
        }
    }];
}

- (void)drawMark:(CGContextRef)c {
    NSRange m = self.rgMark;
    CGContextSetFillColorWithColor(c, [(self.quoteColor ?: linkColor()) colorWithAlphaComponent:0.3].CGColor);
    [self eachLine:^(CTLineRef line, CGPoint origin) {
        CFRange r = CTLineGetStringRange(line);
        NSUInteger from = MAX(m.location, (NSUInteger)r.location), to = MIN(NSMaxRange(m), (NSUInteger)(r.location + r.length));
        if (to <= from) return;
        CGFloat ascent = 0, descent = 0;
        CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
        CGFloat x0 = CTLineGetOffsetForStringIndex(line, from, NULL), x1 = CTLineGetOffsetForStringIndex(line, to, NULL);
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(origin.x + x0 - 1, origin.y - ascent - 1, x1 - x0 + 2, ascent + descent + 2) cornerRadius:3];
        CGContextAddPath(c, p.CGPath);
        CGContextFillPath(c);
    }];
}

- (CGRect)rectOf:(NSRange)m {
    __block CGRect all = CGRectNull;
    [self eachLine:^(CTLineRef line, CGPoint origin) {
        CFRange r = CTLineGetStringRange(line);
        NSUInteger from = MAX(m.location, (NSUInteger)r.location), to = MIN(NSMaxRange(m), (NSUInteger)(r.location + r.length));
        if (to <= from) return;
        CGFloat ascent = 0, descent = 0;
        CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
        CGFloat x0 = CTLineGetOffsetForStringIndex(line, from, NULL), x1 = CTLineGetOffsetForStringIndex(line, to, NULL);
        all = CGRectUnion(all, CGRectMake(origin.x + x0, origin.y - ascent, x1 - x0, ascent + descent));
    }];
    return all;
}

- (void)mark:(NSRange)range {
    if (!range.length || NSMaxRange(range) > self.text.length) return;
    self.rgMark = range;
    [self setNeedsDisplay];
    NSValue *mine = [NSValue valueWithRange:range];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!NSEqualRanges(self.rgMark, [mine rangeValue])) return;
        self.rgMark = NSMakeRange(0, 0);
        CATransition *fade = [CATransition animation];
        fade.type = kCATransitionFade;
        fade.duration = 0.6;
        [self.layer addAnimation:fade forKey:@"rgMark"];
        [self setNeedsDisplay];
    });
}

// Emoji pictures in their rooms (1.4.4); one not loaded yet is asked for,
// and the text is drawn again when it comes.
- (void)drawEmoji {
    if (!self.rgHasEmoji) return;
    [self eachLine:^(CTLineRef line, CGPoint origin) {
        [RGTextView drawEmojiIn:line origin:origin view:self];
    }];
}

// One line's emoji pictures (1.6.2: also the chat list's names and
// previews); origin in view coordinates (y = the baseline). A picture not
// loaded yet is asked for, and the view drawn again when it comes.
+ (void)drawEmojiIn:(CTLineRef)line origin:(CGPoint)origin view:(UIView *)view {
    CFArrayRef runs = CTLineGetGlyphRuns(line);
    for (CFIndex k = 0; k < CFArrayGetCount(runs); k++) {
        CTRunRef run = CFArrayGetValueAtIndex(runs, k);
        NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(run);
        NSString *pic = attrs[RGEmojiPic];
        NSString *native = attrs[RGEmojiNative];
        if (!pic && !native) continue;
        CTFontRef font = (__bridge CTFontRef)attrs[(NSString *)kCTFontAttributeName];
        CGFloat side = emojiSide(font ? CTFontGetSize(font) : 16);
        CFRange r = CTRunGetStringRange(run);
        NSString *cid = [RGTheme animatedEmoji] && view ? attrs[RGEmojiAnim] : nil;
        for (CFIndex i = 0; i < r.length; i++) {
            CGFloat x = CTLineGetOffsetForStringIndex(line, r.location + i, NULL);
            CGRect box = CGRectMake(origin.x + x, origin.y - roundf(side * 0.8f), side, side);
            CGSize size = CGSizeMake(side, side);
            if (cid) {
                // (1.20.2) Noted for the player; one playing isn't drawn still.
                RGEmojiPlay *st = playOf(view, YES);
                if (!st.scheduled) {
                    st.scheduled = YES;
                    st.pending = [NSMutableArray array];
                    __weak RGEmojiPlay *weakSt = st;
                    dispatch_async(dispatch_get_main_queue(), ^{ if (weakSt) commitEmoji(weakSt); });
                }
                NSString *key = [NSString stringWithFormat:@"%@:%ld@%.0f,%.0f", cid, (long)(r.location + i), box.origin.x, box.origin.y];
                [st.pending addObject:@{ @"key": key, @"id": cid, @"box": [NSValue valueWithCGRect:box] }];
                // (Its still is left out only while its player moves.)
                NSDictionary *o = st.overlays[key];
                if ([o[@"on"] boolValue] && [o[@"view"] isAnimating]) continue;
            }
            if (native) {
                [nativeEmoji(native, side) drawInRect:box];
                continue;
            }
            UIImage *image = [RGImages cachedSticker:pic size:size];
            if (image) {
                id tint = attrs[RGEmojiTint];
                if (tint) {
                    // (In the text's color: the picture's shape filled.)
                    CGContextRef c = UIGraphicsGetCurrentContext();
                    CGContextSaveGState(c);
                    CGContextBeginTransparencyLayerWithRect(c, box, NULL);
                    [image drawInRect:box];
                    CGContextSetBlendMode(c, kCGBlendModeSourceIn);
                    CGContextSetFillColorWithColor(c, (__bridge CGColorRef)tint);
                    CGContextFillRect(c, box);
                    CGContextEndTransparencyLayer(c);
                    CGContextRestoreGState(c);
                } else {
                    [image drawInRect:box];
                }
                continue;
            }
            __weak UIView *weakView = view;
            id mine = [view respondsToSelector:@selector(text)] ? [(id)view text] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                [RGImages sticker:pic size:size done:^(UIImage *got) {
                    UIView *me = weakView;
                    if (!got || !me) return;
                    if (mine && [me respondsToSelector:@selector(text)] && (id)[(id)me text] != mine) return;
                    [me setNeedsDisplay];
                }];
            });
        }
    }
}

- (void)setQuoteColor:(UIColor *)color {
    if (color == _quoteColor) return;
    _quoteColor = color;
    if (self.rgDecor) [self setNeedsDisplay];
}

- (void)drawQuotes:(CGContextRef)c {
    UIColor *color = self.quoteColor ?: linkColor();
    __block CGFloat top = -1, bottom = -1;
    CGFloat w = self.bounds.size.width;
    void (^flush)(void) = ^{
        if (top < 0) return;
        CGRect block = CGRectMake(0, top - 2, w, bottom - top + 4);
        CGContextSaveGState(c);
        [[UIBezierPath bezierPathWithRoundedRect:block cornerRadius:4] addClip];
        CGContextSetFillColorWithColor(c, [color colorWithAlphaComponent:[RGTheme dark] ? 0.16f : 0.1f].CGColor);
        CGContextFillRect(c, block);
        CGContextSetFillColorWithColor(c, color.CGColor);
        CGContextFillRect(c, CGRectMake(0, block.origin.y, 3, block.size.height));
        CGContextRestoreGState(c);
        top = bottom = -1;
    };
    [self eachLine:^(CTLineRef line, CGPoint origin) {
        BOOL quoted = NO;
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex k = 0; k < CFArrayGetCount(runs) && !quoted; k++) {
            NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(CFArrayGetValueAtIndex(runs, k));
            if (attrs[RGQuote]) quoted = YES;
        }
        if (!quoted) { flush(); return; }
        CGFloat ascent = 0, descent = 0;
        CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
        if (top < 0) top = origin.y - ascent;
        bottom = origin.y + descent;
    }];
    flush();
}

// Every glyph run with its attributes and box (view coordinates).
- (void)eachRun:(void (^)(CTRunRef run, NSDictionary *attrs, CGRect box))block {
    [self eachLine:^(CTLineRef line, CGPoint origin) {
        CGFloat ascent = 0, descent = 0;
        CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex k = 0; k < CFArrayGetCount(runs); k++) {
            CTRunRef run = CFArrayGetValueAtIndex(runs, k);
            NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(run);
            CFRange r = CTRunGetStringRange(run);
            CGFloat x0 = CTLineGetOffsetForStringIndex(line, r.location, NULL);
            CGFloat x1 = CTLineGetOffsetForStringIndex(line, r.location + r.length, NULL);
            block(run, attrs, CGRectMake(origin.x + x0, origin.y - ascent, x1 - x0, ascent + descent));
        }
    }];
}

#pragma mark - taps

// The string index under a point, or NSNotFound.
- (NSUInteger)indexAt:(CGPoint)p {
    __block NSUInteger found = NSNotFound;
    [self eachLine:^(CTLineRef line, CGPoint origin) {
        if (found != NSNotFound) return;
        CGFloat ascent = 0, descent = 0;
        CGFloat w = CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
        if (p.y < origin.y - ascent - 3 || p.y > origin.y + descent + 3) return;
        if (p.x < origin.x - 4 || p.x > origin.x + w + 4) return;
        CFIndex i = CTLineGetStringIndexForPosition(line, CGPointMake(p.x - origin.x, 0));
        // The index is the nearest caret place: step back when the tap is
        // on the left half of the next character.
        if (i > 0 && CTLineGetOffsetForStringIndex(line, i, NULL) > p.x - origin.x) i--;
        if (i != kCFNotFound && (NSUInteger)i < self.text.length) found = i;
    }];
    return found;
}

- (BOOL)isActiveAt:(CGPoint)point {
    NSUInteger i = [self indexAt:point];
    if (i == NSNotFound) return NO;
    NSDictionary *attrs = [self.text attributesAtIndex:i effectiveRange:NULL];
    if (attrs[RGLinkKind]) return YES;
    NSNumber *spoiler = attrs[RGSpoiler];
    return spoiler && ![self.revealed containsObject:spoiler];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    // UIKit asks the touched view about its parents' gestures too: those
    // (the chat's scrolling, the swipe to reply) are none of ours.
    if (g.view != self) return YES;
    // Our tap only on a link or a hidden spoiler; others go to the row.
    return [self isActiveAt:[g locationInView:self]];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    NSUInteger i = [self indexAt:[tap locationInView:self]];
    if (i == NSNotFound) return;
    NSDictionary *attrs = [self.text attributesAtIndex:i effectiveRange:NULL];
    NSNumber *spoiler = attrs[RGSpoiler];
    if (spoiler && ![self.revealed containsObject:spoiler]) {
        // (1.13.2) All of the message's spoilers at once, like Telegram.
        NSMutableSet *revealed = self.revealed;
        [self.text enumerateAttribute:RGSpoiler inRange:NSMakeRange(0, self.text.length) options:0 usingBlock:^(id value, NSRange range, BOOL *stop) {
            if (value) [revealed addObject:value];
        }];
        [self setNeedsDisplay];
        return;
    }
    if (attrs[RGLinkKind]) [self.delegate textView:self openLink:attrs[RGLinkKind] value:attrs[RGLinkValue]];
}

@end
