#import "RGLang.h"
#import "RGPerf.h"
#import "RGJSON.h"
#import "RGMessageCell.h"
#import "RGAppearance.h"
#import "RGEmojiLabel.h"
#import <CoreText/CoreText.h>
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGPhotoTile.h"
#import "RGTextView.h"
#import "RGMediaRow.h"
#import "RGPoll.h"

static const CGFloat kMaxBubble = 236;  // widest bubble (of 320)
static const CGFloat kPadX = 10;        // text inside the bubble
static const CGFloat kPadY = 6;
static const CGFloat kSide = 12;        // bubble to screen edge (room for the 7 pt tail)
// 0.7.5: a tall photo or video keeps at least 200 of the 230 and is cropped
// to fit (centered, like Telegram's previews); the viewer shows it whole.
static const CGFloat kPhotoW = 230, kPhotoH = 300, kPhotoMinW = 220, kPhotoPad = 3;
static const CGFloat kAvatar = 32;      // a sender's circle in groups (the website's .avatar.small)

// (dispatch_once: rows are also measured in the background, 0.5.6)
// (1.19.0: the size chosen in Appearance; one font per size, kept)
static UIFont *textFont(void) {
    static NSMutableDictionary *fonts;
    CGFloat size = [RGAppearance textSize];
    @synchronized ([RGMessageCell class]) {
        if (!fonts) fonts = [NSMutableDictionary dictionary];
        UIFont *f = fonts[@(size)];
        if (!f) { f = [UIFont systemFontOfSize:size]; fonts[@(size)] = f; }
        return f;
    }
}
static UIFont *nameFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont boldSystemFontOfSize:13]; }); return f; }
// Text widths for measuring rows (1.2.0): rows are measured in the
// background, and on iOS 6 sizeWithFont: goes through WebKit's fonts,
// which aren't safe off the main thread (a chat with topics crashed in
// WebCore::Font). CoreText is.
static CTFontRef ctFontFor(UIFont *font) {
    static NSMutableDictionary *fonts;
    NSString *key = [NSString stringWithFormat:@"%@|%.1f", font.fontName, font.pointSize];
    @synchronized ([RGMessageCell class]) {
        if (!fonts) fonts = [NSMutableDictionary dictionary];
        id have = fonts[key];
        if (have) return (__bridge CTFontRef)have;
        // (The system font's own name, ".HelveticaNeueUI-Bold", isn't one
        // CoreText knows: it measured another, narrower font, and labels
        // ended in "...". On iOS 6 it's Helvetica Neue.)
        NSString *name = font.fontName;
        if ([name hasPrefix:@"."]) {
            name = [name rangeOfString:@"Bold"].location != NSNotFound ? @"HelveticaNeue-Bold"
                 : [name rangeOfString:@"Medium"].location != NSNotFound ? @"HelveticaNeue-Medium"
                 : [name rangeOfString:@"Italic"].location != NSNotFound ? @"HelveticaNeue-Italic" : @"HelveticaNeue";
        }
        CTFontRef f = CTFontCreateWithName((__bridge CFStringRef)name, font.pointSize, NULL);
        fonts[key] = (__bridge_transfer id)f;
        return f;
    }
}

static NSAttributedString *ctString(NSString *text, UIFont *font) {
    return [[NSAttributedString alloc] initWithString:text ?: @"" attributes:@{ (__bridge id)kCTFontAttributeName: (__bridge id)ctFontFor(font) }];
}

static CGFloat widthOf(NSString *text, UIFont *font) {
    if (!text.length) return 0;
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)ctString(text, font));
    CGFloat w = (CGFloat)CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return ceilf(w) + 1;   // (UIKit's labels round up a little more)
}

static CGSize sizeOf(NSString *text, UIFont *font, CGSize box) {
    if (!text.length) return CGSizeZero;
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)ctString(text, font));
    CGSize s = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRangeMake(0, 0), NULL, CGSizeMake(box.width - 2, box.height), NULL);
    CFRelease(setter);
    return CGSizeMake(ceilf(s.width) + 2, ceilf(s.height) + 1);
}

static UIFont *timeFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont systemFontOfSize:11]; }); return f; }
static UIFont *quoteFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont systemFontOfSize:13]; }); return f; }
static UIFont *quoteNameFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont boldSystemFontOfSize:13]; }); return f; }
static const CGFloat kQuoteH = 34, kQuoteGap = 4;   // a reply's quote (0.4.1)
static const CGFloat kQuoteThumb = 34;
static const CGFloat kLiveRing = 30;   // a live location's ring of the time left (1.15.0)   // its photo's picture and the gap after it (1.15.0)
static const CGFloat kCommentsH = 36, kCommentsMinW = 180;   // "N comments" (0.7.5)
static const CGFloat kDividerH = 26;                 // "Unread messages" (0.7.5)
// A channel post's comment count, or -1 (no comments there).
// (1.17.0: a reply in the Replies chat has the bar too: View in Chat.)
static NSInteger commentsOf(NSDictionary *m) {
    if ([m[@"viewReply"] boolValue]) return 0;
    return [m[@"comments"] isKindOfClass:[NSNumber class]] ? [m[@"comments"] integerValue] : -1;
}
static NSString *commentsText(NSInteger n) {
    if (n <= 0) return RGL(@"Leave a comment");
    return RGPlural(n, @"%ld comment", @"%ld comments");
}
// 0.8.1: what shows as a row in the bubble (voice, music, a file; a video
// or GIF without any preview picture too), or nil.
static NSDictionary *rowMediaOf(NSDictionary *m) {
    if ([m[@"photo"] isKindOfClass:[NSDictionary class]]) return nil;
    return RGDict(m[@"media"]);
}
static const CGFloat kMediaRowH = 44, kNoteSide = 200, kMediaRowGap = 6;
// 1.12.0: a link preview under the text: a bar, the site / title / text
// (and a small square at the right, or a big picture under them).
static const CGFloat kLinkThumb = 50, kLinkGap = 6, kLinkBigMaxH = 220;
static NSDictionary *linkOf(NSDictionary *m) {
    NSDictionary *l = RGDict(m[@"link"]);
    return [l[@"url"] length] ? l : nil;
}
static NSDictionary *linkPhotoOf(NSDictionary *link) {
    NSDictionary *p = RGDict(link[@"photo"]);
    return [p[@"src"] length] && [p[@"w"] floatValue] > 0 && [p[@"h"] floatValue] > 0 ? p : nil;
}
// The preview's words, laid out for `width` (kept in the row).
static NSDictionary *linkTextLayout(NSMutableDictionary *row, NSDictionary *link, BOOL out, CGFloat width) {
    if (row[@"linkLayout"] && [row[@"linkLayoutWidth"] floatValue] == width) return row[@"linkLayout"];
    NSString *site = RGStr(link[@"site"]);
    NSString *title = RGStr(link[@"title"]);
    NSString *text = RGStr(link[@"text"]);
    NSMutableArray *parts = [NSMutableArray array], *spans = [NSMutableArray array];
    NSUInteger at = 0;
    UIColor *accent = RGSide(out, RGRoleAccent, 0x3d8b37, 0xa6dc9b, 0x2a74c4, 0x8fc1f2);
    if (site.length) {
        [parts addObject:site];
        [spans addObject:@[@(at), @(site.length), @"HelveticaNeue-Bold"]];
        [spans addObject:@[@(at), @(site.length), accent]];
        at += site.length + 1;
    }
    if (title.length) {
        [parts addObject:title];
        [spans addObject:@[@(at), @(title.length), @"HelveticaNeue-Bold"]];
        at += title.length + 1;
    }
    if (text.length) [parts addObject:text];
    NSString *all = [parts componentsJoinedByString:@"\n"];
    NSAttributedString *rich = [RGTextView plain:all emoji:[RGTextView emojiIn:all] font:@"HelveticaNeue" size:14
                                           color:RGSide(out, RGRoleText, 0x000000, 0xe8eaed, 0x000000, 0xe8eaed) spans:spans];
    NSDictionary *layout = [RGTextView layout:rich width:width];
    row[@"linkRich"] = rich;
    row[@"linkLayout"] = layout;
    row[@"linkLayoutWidth"] = @(width);
    return layout;
}
// 1.12.0: a group of files: its rows, one under another (else the one).
static NSArray *rowMediaList(NSDictionary *m) {
    NSArray *files = RGArrOrNil(m[@"fileItems"]);
    if (files.count > 1) return files;
    NSDictionary *one = rowMediaOf(m);
    return one ? @[one] : nil;
}

// Reaction pills (0.9.8, the website's .reaction): 24 pt tall, the emoji's
// picture (18 pt) and a bold count; 4 pt apart, wrapping into rows.
static const CGFloat kPillH = 24, kPillGap = 4;
// 1.10.4: the time's top over the bubble's bottom (was kPadY + 13, and
// 5 more beside reaction pills: it sat high, most of all by the pills,
// which it now ends level with, like Telegram's).
static const CGFloat kTimeUp = 17;
static UIFont *pillCountFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont boldSystemFontOfSize:13]; }); return f; }
static UIFont *pillOtherFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont systemFontOfSize:14]; }); return f; }
static NSArray *reactionsOf(NSDictionary *m) {
    NSArray *list = RGArrOrNil(m[@"reactions"]);
    return list.count ? list : nil;
}
static NSString *pillCount(NSDictionary *r) {
    long n = [r[@"count"] longValue];
    return n > 999 ? [NSString stringWithFormat:@"%ldK", n / 1000] : [NSString stringWithFormat:@"%ld", n];
}
// 1.11.0: who left it, when the server names them: their pictures
// (20 pt, overlapping) instead of the count.
static const CGFloat kFace = 20, kFaceStep = 14;
static NSArray *pillFaces(NSDictionary *r) {
    NSArray *who = RGArrOrNil(r[@"who"]);
    return who.count ? [who subarrayWithRange:NSMakeRange(0, MIN(who.count, (NSUInteger)3))] : nil;
}
static CGFloat pillWidth(NSDictionary *r) {
    CGFloat icon = [r[@"other"] isKindOfClass:[NSString class]] ? ceilf(widthOf(r[@"other"], pillOtherFont())) : 18;
    NSArray *faces = pillFaces(r);
    if (faces) return 6 + icon + 4 + kFace + (faces.count - 1) * kFaceStep + 3;
    return 6 + icon + 4 + ceilf(widthOf(pillCount(r), pillCountFont())) + 8;
}
static CGFloat pillsWidth(NSArray *rs) {
    CGFloat w = 0;
    for (NSDictionary *r in rs) w += pillWidth(r) + kPillGap;
    return w - kPillGap;
}
// Places the pills from (0, 0) within inner; adds their frames; returns the
// rows' height, and where the last row ends.
static CGFloat placePills(NSArray *rs, CGFloat inner, NSMutableArray *frames, CGFloat *lastEnd) {
    CGFloat x = 0, y = 0;
    for (NSDictionary *r in rs) {
        CGFloat w = MIN(pillWidth(r), inner);
        if (x > 0 && x + w > inner) { x = 0; y += kPillH + kPillGap; }
        [frames addObject:[NSValue valueWithCGRect:CGRectMake(x, y, w, kPillH)]];
        x += w + kPillGap;
    }
    *lastEnd = x - kPillGap;
    return y + kPillH;
}
static NSArray *offsetFrames(NSArray *frames, CGFloat dx, CGFloat dy) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:frames.count];
    for (NSValue *v in frames) [out addObject:[NSValue valueWithCGRect:CGRectOffset([v CGRectValue], dx, dy)]];
    return out;
}
static UIFont *dayFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont boldSystemFontOfSize:13]; }); return f; }

static UIColor *rgb(unsigned c) {
    c = RGTinted(c);
    return [UIColor colorWithRed:((c >> 16) & 255) / 255.0 green:((c >> 8) & 255) / 255.0 blue:(c & 255) / 255.0 alpha:1];
}


// A live location's time left (1.15.0): a ring that empties, the minutes
// (or hours, rounded up) in the middle.
@interface RGLiveRing : UIView
@property (nonatomic, assign) double left, period;
@property (nonatomic, strong) UIColor *color;
@end

@implementation RGLiveRing
- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) { self.opaque = NO; self.backgroundColor = [UIColor clearColor]; self.userInteractionEnabled = NO; }
    return self;
}
- (void)drawRect:(CGRect)rect {
    CGRect b = CGRectInset(self.bounds, 2, 2);
    CGPoint c = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    CGFloat r = b.size.width / 2;
    UIColor *color = self.color ?: [UIColor grayColor];
    [[color colorWithAlphaComponent:0.25] setStroke];
    UIBezierPath *track = [UIBezierPath bezierPathWithArcCenter:c radius:r startAngle:0 endAngle:2 * M_PI clockwise:YES];
    track.lineWidth = 2;
    [track stroke];
    double k = self.period > 0 ? MAX(0, MIN(1, self.left / self.period)) : 1;
    if (k > 0) {
        [color setStroke];
        // (What's left runs from the top the other way round, so it empties
        // clockwise, like a clock.)
        UIBezierPath *arc = [UIBezierPath bezierPathWithArcCenter:c radius:r startAngle:-M_PI_2 endAngle:-M_PI_2 - 2 * M_PI * k clockwise:NO];
        arc.lineWidth = 2;
        arc.lineCapStyle = kCGLineCapRound;
        [arc stroke];
    }
    // (14 for 14 minutes; 8h for 7:01-8:00; ∞ when it never ends.)
    long minutes = (long)ceil(self.left / 60);
    NSString *text = self.period <= 0 ? @"\u221e" : minutes < 60 ? [NSString stringWithFormat:@"%ld", MAX(minutes, 1L)]
        : [NSString stringWithFormat:RGL(@"%ldh"), (long)ceil(self.left / 3600)];
    UIFont *font = [UIFont boldSystemFontOfSize:text.length > 2 ? 9 : 11];
    CGSize size = [text sizeWithFont:font];   // (main thread: drawing)
    [color set];
    [text drawAtPoint:CGPointMake(roundf(c.x - size.width / 2), roundf(c.y - size.height / 2)) withFont:font];
}
@end

@interface RGMessageCell ()
@property (nonatomic, strong) UIImageView *rgBubble;
@property (nonatomic, strong) UIImageView *rgTail;    // on the last bubble of a group
@property (nonatomic, strong) UIImageView *rgAvatar;  // the sender's circle (groups)
@property (nonatomic, copy) NSString *rgAvatarURL;
@property (nonatomic, strong) NSMutableArray *rgTiles;       // RGPhotoTile, reused
@property (nonatomic, strong) UIImageView *rgPhotoPill;   // behind the time on a photo
@property (nonatomic, strong) UILabel *rgName;
@property (nonatomic, strong) UILabel *rgTag;               // (1.18.0)
@property (nonatomic, strong) UIImageView *rgServicePhoto;  // (1.18.0)
@property (nonatomic, copy) NSString *rgServicePhotoURL;
@property (nonatomic, strong) UILabel *rgFwd;          // "Forwarded from X" (1.6.2)
@property (nonatomic, strong) UIView *rgQuote;        // a reply's quote: bar, name, a line of the original
@property (nonatomic, strong) UIView *rgQuoteBar;
@property (nonatomic, strong) UILabel *rgQuoteName, *rgQuoteText;
@property (nonatomic, strong) UIImageView *rgQuoteThumb;   // 1.15.0: the replied photo
@property (nonatomic, strong) UILabel *rgLiveLine;         // 1.15.0: a live location's "updated ..."
@property (nonatomic, strong) RGLiveRing *rgLiveRing;
@property (nonatomic, strong) NSTimer *rgLiveTimer;
@property (nonatomic, copy) NSString *rgQuoteThumbURL;
@property (nonatomic, assign) long long rgQuoteId;
@property (nonatomic, strong) UIView *rgFlash;        // the highlight after a jump
@property (nonatomic, strong) RGTextView *rgText;
@property (nonatomic, strong) UILabel *rgTime;
@property (nonatomic, strong) UIImageView *rgTicks;
@property (nonatomic, strong) UIView *rgSelectTint;  // 1.22.4: a selected row's tint, like Telegram's
@property (nonatomic, strong) UIImageView *rgEye;      // 1.22.4: a channel post's views
@property (nonatomic, strong) UIButton *rgGoTo;        // 1.22.4: Saved Messages: open where a forward came from
@property (nonatomic, strong) UILabel *rgPill;   // date lines and service messages
@property (nonatomic, strong) UIImageView *rgPillBack;
@property (nonatomic, strong) UIButton *rgComments;   // "N comments" (0.7.5)
@property (nonatomic, strong) UIView *rgCommentsLine;
@property (nonatomic, assign) long long rgCommentsId;
@property (nonatomic, strong) UILabel *rgDivider;     // "Unread messages" (0.7.5)
@property (nonatomic, strong) NSArray *rgButtons, *rgButtonFrames;
@property (nonatomic, strong) UIButton *rgNoteText;   // 1.10.5: a video message's →A
@property (nonatomic, strong) UIImageView *rgNoteBubble;   // and its transcript's bubble   // 1.10.5: a bot's buttons
@property (nonatomic, strong) RGMediaRow *rgMediaRow;  // voice, music, a file (0.8.1)
@property (nonatomic, strong) NSMutableArray *rgMoreRows;  // 1.12.0: a group's other files
@property (nonatomic, strong) UIButton *rgLink;            // 1.12.0: a link preview (a tap opens it)
@property (nonatomic, strong) UIView *rgLinkBar;
@property (nonatomic, strong) RGTextView *rgLinkText;
@property (nonatomic, strong) UIImageView *rgLinkPic;
@property (nonatomic, strong) RGPollView *rgPoll;      // a poll or quiz (1.9.0)
@property (nonatomic, strong) NSMutableArray *rgPills;  // reaction pills (0.9.8), reused
@property (nonatomic, strong) NSDictionary *rgMessage;
@property (nonatomic, strong) UIView *rgNameTap;
@property (nonatomic, strong) UIView *rgFwdTap;         // over "Forwarded from"'s name (1.6.2)        // over the sender's name (0.9.8)
@property (nonatomic, strong) UIImageView *rgSticker;   // a sticker, no bubble (1.1.17)
@property (nonatomic, strong) UILabel *rgStickerAlt;    // its emoji, when it can't be shown
@property (nonatomic, copy) NSString *rgStickerURL;
// Select mode (1.6.0): the row shown, its circle, the album photos' circles.
@property (nonatomic, strong) NSDictionary *rgRowShown;
@property (nonatomic, strong) UIImageView *rgCheck;
@property (nonatomic, strong) UIImageView *rgFailed;   // 1.11.0: the red ! beside ours that wasn't sent
@property (nonatomic, strong) NSMutableArray *rgTileChecks;
@end

@implementation RGMessageCell

// A text's background: the bubble's color (opaque: cheaper to scroll),
// or (1.18.3) clear over glossy bubbles, whose shine an opaque box hid.
// Only when it changes: setting a drawn view's color redraws it.
+ (void)setBack:(UIColor *)back of:(UIView *)view {
    BOOL gloss = [RGTheme glossyBubbles];
    UIColor *want = gloss ? [UIColor clearColor] : back;
    if (view.opaque == gloss) view.opaque = !gloss;
    if (view.backgroundColor != want) view.backgroundColor = want;
}

// The time line in a bubble: "14:05", "edited 14:05", plus the clock or
// "!" for ours while sending / failed (sent ones get drawn ticks).
// (1.22.4) Room for a post's eye at the start of its time line: plain
// spaces (iOS 6's labels drew an em space narrower than CoreText measures
// it, and counts of 10 and more ran under the eye). showViews puts the
// eye where the label really draws them.
static NSString * const kEyeRoom = @"      ";

static NSString *timeText(NSDictionary *m) {
    // (1.22.4) In Saved Messages a forward shows when it was first sent,
    // in full like Telegram's: "Dec 14 at 11:01".
    double fwd = [m[@"fwdDate"] doubleValue];
    NSString *t = fwd > 0 ? [RGFormat mediumDate:fwd] : [RGFormat timeOfDay:[m[@"date"] doubleValue]];
    if ([m[@"edited"] boolValue]) t = [@"edited " stringByAppendingString:t];
    // (1.22.4) A post's author, then (before it) its views: the eye's
    // room and the count.
    NSString *sign = RGStrOrNil(m[@"sign"]);
    if (sign.length) t = [NSString stringWithFormat:@"%@, %@", sign, t];
    if ([m[@"views"] longLongValue] > 0) t = [NSString stringWithFormat:@"%@%@  %@", kEyeRoom, [RGFormat viewCount:[m[@"views"] longLongValue]], t];
    if ([m[@"out"] boolValue]) {
        NSString *state = m[@"state"];
        if ([state isEqualToString:@"sending"]) t = [t stringByAppendingString:@" ◷"];
        // (1.11.0: failed ones keep their time; a red ! sits beside them.)
    }
    return t;
}

// The message's text with its formatting and its layout (0.5.5), made
// once per row (rows are kept across refreshes while the message is the
// same: CoreText measuring is the costly part).
// 1.20.1: the server's emoji ranges; a message still being sent has none:
// found in its text, with its custom emoji ({ t: emoji, id, pic }).
static NSArray *shownEmoji(NSDictionary *m, NSString *text) {
    if ([m[@"emoji"] isKindOfClass:[NSArray class]]) return m[@"emoji"];
    if (!text.length) return nil;
    NSMutableArray *custom = [NSMutableArray array];
    for (NSDictionary *e in RGArr(m[@"entities"])) {
        if (![e isKindOfClass:[NSDictionary class]] || ![e[@"t"] isEqual:@"emoji"] || !RGStrOrNil(e[@"pic"])) continue;
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (o < 0 || l <= 0 || o + l > (NSInteger)text.length) continue;
        [custom addObject:@[@(o), @(l), e[@"pic"], @0, RGStr(e[@"id"]), @0]];
    }
    NSMutableArray *out = [NSMutableArray arrayWithArray:custom];
    for (NSArray *r in [RGTextView emojiIn:text]) {
        NSInteger o = [r[0] integerValue], end = o + [r[1] integerValue];
        BOOL under = NO;
        for (NSArray *c in custom) if (o < [c[0] integerValue] + [c[1] integerValue] && [c[0] integerValue] < end) under = YES;
        if (!under) [out addObject:r];
    }
    [out sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) { return [x[0] compare:y[0]]; }];
    return out;
}

static NSDictionary *textLayout(NSMutableDictionary *row, NSString *text, NSDictionary *m, CGFloat width) {
    NSDictionary *have = row[@"layout"];
    if (have && [row[@"layoutWidth"] floatValue] == width) return have;
    NSAttributedString *rich = row[@"rich"];
    if (!rich) {
        NSArray *entities = RGArr(m[@"entities"]);
        rich = [RGTextView text:text entities:entities emoji:shownEmoji(m, text) font:textFont() color:RGSide([m[@"out"] boolValue], RGRoleText, 0x000000, 0xe8eaed, 0x000000, 0xe8eaed)];
        row[@"rich"] = rich;
    }
    NSDictionary *layout = [RGTextView layout:rich width:width];
    row[@"layout"] = layout;
    row[@"layoutWidth"] = @(width);
    return layout;
}

// A reply's quote: the wider of its two lines plus the bar, within inner.
static CGFloat quoteWidth(NSDictionary *reply, CGFloat inner) {
    NSString *name = RGStr(reply[@"name"]);
    NSString *text = RGStr(reply[@"text"]);
    CGFloat w = MAX(widthOf(name, quoteNameFont()), widthOf(text, quoteFont()));
    // (1.15.0: a photo's picture before the lines.)
    if ([reply[@"thumb"] isKindOfClass:[NSDictionary class]]) w += kQuoteThumb;
    return MIN(inner, ceilf(w) + 10);
}

static NSDictionary *replyOf(NSDictionary *m) {
    return RGDict(m[@"reply"]);
}

// "Forwarded from <name>" (1.6.2): the original sender's name, or nil.
static NSString *fwdOf(NSDictionary *m) {
    return [m[@"fwd"] isKindOfClass:[NSString class]] && [m[@"fwd"] length] ? m[@"fwd"] : nil;
}

// 1.18.0: an admin's title (or a member's tag) at the end of the name line.
static const CGFloat kServicePhoto = 128;   // (1.18.1: was 64)

static UIFont *tagFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont systemFontOfSize:11]; }); return f; }
static const CGFloat kTagPad = 6;   // (1.18.1: a pill, Telegram's look: room on each side of the words)
static NSString *tagOf(NSDictionary *m) {
    return [m[@"senderTag"] isKindOfClass:[NSString class]] && [m[@"senderTag"] length] ? m[@"senderTag"] : nil;
}
static const CGFloat kTagGap = 10;

static UIFont *fwdFont(void) { static UIFont *f; static dispatch_once_t once; dispatch_once(&once, ^{ f = [UIFont systemFontOfSize:13]; }); return f; }

// The header's lines over the content: the sender's name (row's `name`)
// and "Forwarded from X", 17 pt each. Sets their frames from (x, y),
// returns the height.
static CGFloat headLines(NSMutableDictionary *row, NSDictionary *m, CGFloat x, CGFloat y, CGFloat w) {
    CGFloat h = 0;
    if ([row[@"name"] boolValue]) {
        row[@"nameFrame"] = [NSValue valueWithCGRect:CGRectMake(x, y, w, 17)];
        h += 17;
    }
    if (fwdOf(m)) {
        row[@"fwdFrame"] = [NSValue valueWithCGRect:CGRectMake(x, y + h, w, 17)];
        h += 17;
    } else {
        [row removeObjectForKey:@"fwdFrame"];
    }
    return h;
}

// Their width (within inner).
static CGFloat headWidth(NSDictionary *row, NSDictionary *m, CGFloat inner) {
    CGFloat w = 0;
    if ([row[@"name"] boolValue]) w = ceilf(widthOf(m[@"sender"], nameFont()));
    if ([row[@"name"] boolValue] && tagOf(m)) w += kTagGap + ceilf(widthOf(tagOf(m), tagFont())) + 2 * kTagPad;
    NSString *fwd = fwdOf(m);
    if (fwd) w = MAX(w, ceilf(widthOf(RGL(@"Forwarded from "), fwdFont()) + widthOf(fwd, nameFont())));
    return MIN(inner, w);
}

// Ours sent: 1 or 2 ticks; else 0.
static NSInteger tickCount(NSDictionary *m) {
    return [m[@"out"] boolValue] && [m[@"state"] isEqualToString:@"sent"] ? ([m[@"read"] boolValue] ? 2 : 1) : 0;
}

// An album's grid (the website's albumBlock): rows of 1-3 tiles, each row
// as tall as it needs to be to fill the width with its tiles' aspect
// ratios (each kept within 1:2 and 2:1), 70-230 pt, 2 pt gaps. Adds
// { photo, frame } to tiles; returns the grid's height.
static CGFloat clampRatio(NSDictionary *p);
static CGFloat albumGrid(NSArray *items, CGFloat width, NSMutableArray *tiles) {
    static const int patterns[11][4] = { {0}, {1}, {2}, {1, 2}, {2, 2}, {2, 3}, {3, 3}, {2, 2, 3}, {2, 3, 3}, {3, 3, 3}, {2, 2, 3, 3} };
    NSUInteger n = items.count;
    NSMutableArray *rows = [NSMutableArray array];
    NSUInteger at = 0;
    const int *pattern = patterns[MIN(n, (NSUInteger)10)];
    for (int r = 0; r < 4 && pattern[r] && at < n; r++) {
        NSUInteger count = MIN((NSUInteger)pattern[r], n - at);
        [rows addObject:[items subarrayWithRange:NSMakeRange(at, count)]];
        at += count;
    }
    while (at < n) {   // more than 10: rows of 3
        NSUInteger count = MIN((NSUInteger)3, n - at);
        [rows addObject:[items subarrayWithRange:NSMakeRange(at, count)]];
        at += count;
    }
    const CGFloat gap = 2;
    CGFloat y = 0;
    for (NSArray *row in rows) {
        CGFloat free = width - gap * (row.count - 1);
        CGFloat ratios = 0;
        for (NSDictionary *p in row) ratios += clampRatio(p);
        CGFloat h = roundf(MIN(230, MAX(70, free / ratios)));
        CGFloat left = free, x = 0;
        for (NSUInteger k = 0; k < row.count; k++) {
            NSDictionary *p = row[k];
            CGFloat w = k == row.count - 1 ? left : roundf(free * clampRatio(p) / ratios);
            left -= w;
            [tiles addObject:@{ @"photo": p, @"frame": [NSValue valueWithCGRect:CGRectMake(x, y, w, h)] }];
            x += w + gap;
        }
        y += h + gap;
    }
    return y - gap;
}

static CGFloat clampRatio(NSDictionary *p) {
    CGFloat r = [p[@"w"] floatValue] / MAX(1.0f, [p[@"h"] floatValue]);
    return MIN(MAX(r, 0.5f), 2);
}

// A photo bubble: [name] photo [caption + time], the bubble 3 pt around the
// photo. Without a caption the time sits on a dark pill on the photo.
// Photo corners follow the bubble's (minus its 3 pt), and are small (5) where
// a name is above or a caption below, like Telegram.
static CGFloat preparePhoto(NSMutableDictionary *row, NSDictionary *m, CGFloat width) {
    NSDictionary *photo = m[@"photo"];
    BOOL out = [m[@"out"] boolValue];
    BOOL first = [row[@"first"] boolValue], last = [row[@"last"] boolValue];
    // Only a photo (no caption): no tail, so its corner is round like the
    // others (showRow draws such a bubble as a group's middle one).
    BOOL hasComments = commentsOf(m) >= 0;
    NSArray *reacts = reactionsOf(m);
    BOOL noTail = [m[@"text"] length] == 0 && !hasComments && !reacts;
    row[@"noTail"] = @(noTail);
    BOOL tailCorner = last && !noTail;
    BOOL withAvatar = [row[@"avatar"] boolValue] && !out;
    CGFloat maxW = width - 2 * kSide - (withAvatar ? kAvatar + 6 : 0) - 2 * kPhotoPad;
    NSArray *items = [m[@"albumItems"] isKindOfClass:[NSArray class]] ? m[@"albumItems"] : @[photo];
    // Tiles: frames inside the photo area (0, 0, pw, ph).
    NSMutableArray *tiles = [NSMutableArray array];
    CGFloat pw, ph;
    BOOL note = items.count == 1 && [photo[@"note"] boolValue];
    if (note) {
        // A video message: a circle (0.8.1).
        pw = ph = MIN(kNoteSide, maxW);
        [tiles addObject:@{ @"photo": photo, @"frame": [NSValue valueWithCGRect:CGRectMake(0, 0, pw, ph)] }];
    } else if (items.count == 1) {
        CGFloat ratio = MAX(0.2f, [photo[@"w"] floatValue] / MAX(1.0f, [photo[@"h"] floatValue]));
        pw = kPhotoW; ph = roundf(pw / ratio);
        // A tall one is cropped to at least 220 wide; with a caption,
        // comments or reactions (a post) to the full 230 (1.1.18: posts
        // came out narrow).
        CGFloat minW = [m[@"text"] length] || hasComments || reacts ? kPhotoW : kPhotoMinW;
        if (ph > kPhotoH) { ph = kPhotoH; pw = MAX(minW, roundf(ph * ratio)); }
        if (pw > maxW) { ph = roundf(ph * maxW / pw); pw = maxW; }
        // Very wide: at least 100 tall (cropped to fill), so the download
        // button fits inside the photo.
        ph = MAX(ph, 100);
        [tiles addObject:@{ @"photo": photo, @"frame": [NSValue valueWithCGRect:CGRectMake(0, 0, pw, ph)] }];
    } else {
        pw = MIN(kPhotoW, maxW);
        ph = albumGrid(items, pw, tiles);
    }
    NSString *caption = m[@"text"];
    BOOL hasCaption = caption.length > 0;
    NSString *time = timeText(m);
    NSInteger ticks = tickCount(m);
    CGFloat ticksW = ticks ? (ticks == 2 ? 15 : 11) + 3 : 0;
    CGFloat timeW = ceilf(widthOf(time, timeFont())) + ticksW;
    row[@"ticks"] = @(ticks);
    row[@"time"] = time;

    CGFloat bw = pw + 2 * kPhotoPad;
    CGFloat x = out ? width - kSide - bw : kSide + (withAvatar ? kAvatar + 6 : 0);
    CGFloat top = first ? 6 : 2;
    CGFloat y = top;
    BOOL name = [row[@"name"] boolValue];
    NSDictionary *reply = replyOf(m);
    // A video message with only a name or a reply's quote over it (1.6.1:
    // in groups and topics it had a bubble around it): the circle stays
    // bare, the name and quote go on a small bubble above, like a sticker's.
    // (1.6.2: no sender name over a bare circle, as over stickers.)
    if (note && !hasCaption && !hasComments && name) {
        name = NO;
        row[@"name"] = @NO;
    }
    BOOL head = name || fwdOf(m);
    if (note && !hasCaption && !hasComments && (head || reply)) {
        CGFloat left = kSide + (withAvatar ? kAvatar + 6 : 0);
        CGFloat inner = MIN(kMaxBubble, maxW + 2 * kPhotoPad) - 2 * kPadX;
        CGFloat w = headWidth(row, m, inner);
        if (reply) w = MAX(w, quoteWidth(reply, inner));
        CGFloat hbw = MAX(w, 60) + 2 * kPadX;
        CGFloat hx = out ? width - kSide - hbw : left;
        CGFloat h = kPadY;
        CGFloat hh = headLines(row, m, hx + kPadX, y + h, hbw - 2 * kPadX);
        if (hh) h += hh + (reply ? 2 : 0);
        if (reply) {
            row[@"quoteFrame"] = [NSValue valueWithCGRect:CGRectMake(hx + kPadX, y + h, hbw - 2 * kPadX, kQuoteH)];
            h += kQuoteH;
        }
        h += kPadY;
        row[@"bubble"] = [NSValue valueWithCGRect:CGRectMake(hx, y, hbw, h)];
        row[@"noTail"] = @YES;
        row[@"looseNote"] = @YES;
        y += h + 4;
        CGRect circle = CGRectMake(out ? width - kSide - pw : left, y, pw, ph);
        row[@"tiles"] = @[@{ @"photo": photo, @"frame": [NSValue valueWithCGRect:circle],
            @"corners": [NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(pw / 2, pw / 2, pw / 2, pw / 2)] }];
        CGRect pill = CGRectMake(CGRectGetMaxX(circle) - 7 - timeW - 7 - 4, CGRectGetMaxY(circle) - 17, timeW + 14, 17);
        row[@"pillFrame"] = [NSValue valueWithCGRect:pill];
        row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(pill.origin.x + 7, pill.origin.y + 2, timeW, 13)];
        y = CGRectGetMaxY(circle);
        if (reacts) {
            CGFloat lastEnd = 0, pin = MIN(kMaxBubble, maxW);
            NSMutableArray *frames = [NSMutableArray array];
            CGFloat rowsH = placePills(reacts, pin, frames, &lastEnd);
            CGFloat px0 = out ? width - kSide - MIN(pin, pillsWidth(reacts)) : left;
            y += 4;
            row[@"pillFrames"] = offsetFrames(frames, px0, y);
            y += rowsH;
        }
        if (withAvatar && last)
            row[@"avatarFrame"] = [NSValue valueWithCGRect:CGRectMake(kSide - 6, CGRectGetMaxY(circle) - kAvatar, kAvatar, kAvatar)];
        return y + (last ? 4 : 0);
    }
    // 1.10.4: a channel's video message with comments: the circle bare too,
    // "N comments" on a small bubble of its own under it (it had the whole
    // bubble around it).
    if (note && !hasCaption && hasComments && !head && !reply) {
        CGFloat left = kSide + (withAvatar ? kAvatar + 6 : 0);
        CGRect circle = CGRectMake(out ? width - kSide - pw : left, y, pw, ph);
        row[@"tiles"] = @[@{ @"photo": photo, @"frame": [NSValue valueWithCGRect:circle],
            @"corners": [NSValue valueWithUIEdgeInsets:UIEdgeInsetsMake(pw / 2, pw / 2, pw / 2, pw / 2)] }];
        CGRect pill = CGRectMake(CGRectGetMaxX(circle) - 7 - timeW - 7 - 4, CGRectGetMaxY(circle) - 17, timeW + 14, 17);
        row[@"pillFrame"] = [NSValue valueWithCGRect:pill];
        row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(pill.origin.x + 7, pill.origin.y + 2, timeW, 13)];
        y = CGRectGetMaxY(circle);
        if (reacts) {
            CGFloat lastEnd = 0, pin = MIN(kMaxBubble, maxW);
            NSMutableArray *frames = [NSMutableArray array];
            CGFloat rowsH = placePills(reacts, pin, frames, &lastEnd);
            CGFloat px0 = out ? width - kSide - MIN(pin, pillsWidth(reacts)) : left;
            y += 4;
            row[@"pillFrames"] = offsetFrames(frames, px0, y);
            y += rowsH;
        }
        y += 4;
        CGFloat cw = MAX(pw, kCommentsMinW);
        CGRect bar = CGRectMake(out ? width - kSide - cw : left, y, cw, kCommentsH);
        row[@"bubble"] = [NSValue valueWithCGRect:bar];
        row[@"commentsFrame"] = [NSValue valueWithCGRect:bar];
        row[@"noTail"] = @YES;
        row[@"looseNote"] = @YES;
        y += kCommentsH;
        return y + (last ? 4 : 0);
    }
    if (head) {
        y += kPadY + headLines(row, m, x + kPadX, y + kPadY, bw - 2 * kPadX) + 2;
    }
    if (reply) {
        if (!head) y += kPadY;
        row[@"quoteFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, y, bw - 2 * kPadX, kQuoteH)];
        y += kQuoteH + kQuoteGap;
    }
    if (!head && !reply) y += kPhotoPad;
    CGRect photoFrame = CGRectMake(x + kPhotoPad, y, pw, ph);
    y += ph;
    // A video message with nothing on it but reactions (1.1.18): no bubble,
    // the pills under the circle like a sticker's.
    BOOL bareNote = note && !head && !reply && !hasCaption && !hasComments;
    // (1.15.0) A running live location: under its title a smaller
    // "updated ..." line, and the ring of the time left on the right.
    NSDictionary *mapInfo = items.count == 1 && [photo[@"map"] isKindOfClass:[NSDictionary class]] ? photo[@"map"] : nil;
    BOOL live = [mapInfo[@"live"] boolValue] && hasCaption;
    if (hasCaption) {
        CGFloat inner = bw - 2 * kPadX;
        NSDictionary *layout = textLayout(row, caption, m, live ? inner - kLiveRing - 8 : inner);
        CGSize textSize = [layout[@"size"] CGSizeValue];
        CGFloat lineW = [layout[@"single"] floatValue];
        CGSize oneLine = CGSizeMake(lineW, 0);
        BOOL single = lineW >= 0;
        CGFloat textH = ceilf(textSize.height);
        row[@"textFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, y + kPadY, ceilf(textSize.width), textH)];
        CGFloat lastW = single ? -1 : [layout[@"lastW"] floatValue];
        BOOL beside = (single && oneLine.width + 8 + timeW <= inner) || (lastW >= 0 && lastW + 8 + timeW <= inner);
        // (1.22.4) A caption whose last line is quoted: the time under the
        // quote's block, as after text (captions are laid out here).
        CGFloat quoteEnd = [layout[@"quoteEnd"] floatValue];
        if (quoteEnd > 0) beside = NO;
        if (live) {
            row[@"liveFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, y + kPadY + textH, inner - kLiveRing - 8, 16)];
            CGFloat blockH = textH + 16;
            row[@"ringFrame"] = [NSValue valueWithCGRect:CGRectMake(x + bw - kPadX - kLiveRing, y + kPadY + roundf((blockH - kLiveRing) / 2), kLiveRing, kLiveRing)];
            textH = blockH;
            beside = NO;
        }
        if (reacts) {
            y += kPadY + (quoteEnd > 0 ? MAX(textH, quoteEnd + 4) : textH);   // (the time goes with the pills)
        } else {
            y += kPadY + (quoteEnd > 0 ? MAX(textH, quoteEnd) + 18 : textH + (beside ? 0 : 14)) + kPadY;
            row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(x + bw - kPadX - timeW, y - kTimeUp, timeW, 13)];
        }
    } else if (reacts && !bareNote) {
        y += kPhotoPad;
    } else {
        y += kPhotoPad;
        // The pill: 7 pt each side, 2 above and below, 10 from the photo's corner.
        // (A video message's sits lower, at the circle's edge: 1.1.18.)
        CGRect pill = CGRectMake(CGRectGetMaxX(photoFrame) - 7 - timeW - 7 - 4, CGRectGetMaxY(photoFrame) - 17 - (note ? 0 : 5), timeW + 14, 17);
        row[@"pillFrame"] = [NSValue valueWithCGRect:pill];
        row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(pill.origin.x + 7, pill.origin.y + 2, timeW, 13)];
    }
    if (reacts && bareNote) {
        CGFloat lastEnd = 0, inner = MIN(kMaxBubble, maxW);
        NSMutableArray *frames = [NSMutableArray array];
        CGFloat rowsH = placePills(reacts, inner, frames, &lastEnd);
        CGFloat px0 = out ? width - kSide - MIN(inner, pillsWidth(reacts)) : photoFrame.origin.x;
        y += 4;
        row[@"pillFrames"] = offsetFrames(frames, px0, y);
        y += rowsH;
    } else if (reacts) {
        // Under the photo / caption, the time at the end of the last row
        // when it fits there.
        CGFloat inner = bw - 2 * kPadX, lastEnd = 0;
        NSMutableArray *frames = [NSMutableArray array];
        y += 4;
        CGFloat rowsH = placePills(reacts, inner, frames, &lastEnd);
        row[@"pillFrames"] = offsetFrames(frames, x + kPadX, y);
        BOOL beside = lastEnd + 8 + timeW <= inner;
        y += rowsH + (beside ? 0 : 14) + kPadY;
        row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(x + bw - kPadX - timeW, y - kTimeUp, timeW, 13)];
    }
    if (hasComments) {
        row[@"commentsFrame"] = [NSValue valueWithCGRect:CGRectMake(x, y, bw, kCommentsH)];
        y += kCommentsH;
    }
    CGRect bubble = CGRectMake(x, top, bw, y - top);
    row[@"bubble"] = [NSValue valueWithCGRect:bubble];

    // Corners (the bubble's: 16 outside, 6 beside its group, 0 at the tail).
    CGFloat in0 = [RGAppearance radius] - kPhotoPad, near = [RGAppearance nearRadius] - kPhotoPad;   // (1.19.0: the chosen corners)
    CGFloat tl, tr, br, bl;
    if (out) { tl = in0; tr = first ? in0 : near; br = tailCorner ? 0 : (last ? in0 : near); bl = in0; }
    else     { tl = first ? in0 : near; tr = in0; br = in0; bl = tailCorner ? 0 : (last ? in0 : near); }
    if (head || reply) tl = tr = 5;
    if (hasCaption || hasComments || reacts) br = bl = 5;
    tl = MAX(tl, 2); tr = MAX(tr, 2); br = MAX(br, 2); bl = MAX(bl, 2);
    if (note) tl = tr = br = bl = pw / 2;
    // Nothing else on it: no bubble at all, like Telegram's.
    row[@"bare"] = @(bareNote);
    // Each tile gets the area's corners where it touches them (else square).
    NSMutableArray *placed = [NSMutableArray array];
    for (NSDictionary *t in tiles) {
        CGRect f = [t[@"frame"] CGRectValue];
        BOOL left = f.origin.x < 1, right = CGRectGetMaxX(f) > pw - 1, topEdge = f.origin.y < 1, bottom = CGRectGetMaxY(f) > ph - 1;
        UIEdgeInsets k = UIEdgeInsetsMake(topEdge && left ? tl : 0, topEdge && right ? tr : 0, bottom && right ? br : 0, bottom && left ? bl : 0);
        [placed addObject:@{ @"photo": t[@"photo"],
            @"frame": [NSValue valueWithCGRect:CGRectOffset(f, photoFrame.origin.x, photoFrame.origin.y)],
            @"corners": [NSValue valueWithUIEdgeInsets:k] }];
    }
    row[@"tiles"] = placed;

    CGFloat height = CGRectGetMaxY(bubble) + (last ? 4 : 0);
    if (withAvatar && last)
        row[@"avatarFrame"] = [NSValue valueWithCGRect:CGRectMake(kSide - 6, CGRectGetMaxY(bubble) - kAvatar, kAvatar, kAvatar)];
    return height;
}

// A sticker (1.1.17, the website's .sticker-bubble): the picture alone,
// fit in 150 x 150 by the server (w, h); the sender's name and a reply's
// quote on a small bubble of their own above it; the time on a dark pill
// on the picture; reactions under it.
static CGFloat prepareSticker(NSMutableDictionary *row, NSDictionary *m, CGFloat width) {
    NSDictionary *st = m[@"sticker"];
    BOOL out = [m[@"out"] boolValue];
    BOOL withAvatar = [row[@"avatar"] boolValue] && !out;
    CGFloat sw = MAX(20, MIN(150, [st[@"w"] floatValue])), sh = MAX(20, MIN(150, [st[@"h"] floatValue]));
    CGFloat left = kSide + (withAvatar ? kAvatar + 6 : 0);
    CGFloat maxW = width - left - kSide;
    NSString *time = timeText(m);
    NSInteger ticks = tickCount(m);
    CGFloat ticksW = ticks ? (ticks == 2 ? 15 : 11) + 3 : 0;
    CGFloat timeW = ceilf(widthOf(time, timeFont())) + ticksW;
    row[@"ticks"] = @(ticks);
    row[@"time"] = time;
    row[@"noTail"] = @YES;
    CGFloat top = [row[@"first"] boolValue] ? 6 : 2, y = top;
    // (1.6.2: no sender name over a sticker, like Telegram: alone it was a
    // small bubble floating above it. A reply's quote still goes there.)
    BOOL name = NO;
    row[@"name"] = @NO;
    NSDictionary *reply = replyOf(m);
    if (name || reply || fwdOf(m)) {
        CGFloat inner = MIN(kMaxBubble, maxW) - 2 * kPadX;
        CGFloat w = headWidth(row, m, inner);
        if (reply) w = MAX(w, quoteWidth(reply, inner));
        CGFloat bw = MAX(w, 60) + 2 * kPadX;
        CGFloat bx = out ? width - kSide - bw : left;
        CGFloat h = kPadY;
        CGFloat hh = headLines(row, m, bx + kPadX, y + h, bw - 2 * kPadX);
        if (hh) h += hh + (reply ? 2 : 0);
        if (reply) {
            row[@"quoteFrame"] = [NSValue valueWithCGRect:CGRectMake(bx + kPadX, y + h, bw - 2 * kPadX, kQuoteH)];
            h += kQuoteH;
        }
        h += kPadY;
        row[@"bubble"] = [NSValue valueWithCGRect:CGRectMake(bx, y, bw, h)];
        y += h + 4;
    } else {
        row[@"bare"] = @YES;
        row[@"bubble"] = [NSValue valueWithCGRect:CGRectZero];
    }
    CGFloat sx = out ? width - kSide - sw : left;
    CGRect sf = CGRectMake(sx, y, sw, sh);
    row[@"stickerFrame"] = [NSValue valueWithCGRect:sf];
    y += sh;
    // The time's pill: at the picture's bottom right (beside it when the
    // sticker is too narrow for it).
    CGFloat pw = timeW + 14;
    CGFloat px = sw >= pw + 8 ? CGRectGetMaxX(sf) - pw - 4 : (out ? sx - pw - 4 : CGRectGetMaxX(sf) + 4);
    CGRect pill = CGRectMake(px, CGRectGetMaxY(sf) - 17 - 4, pw, 17);
    row[@"pillFrame"] = [NSValue valueWithCGRect:pill];
    row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(pill.origin.x + 7, pill.origin.y + 2, timeW, 13)];
    NSArray *reacts = reactionsOf(m);
    if (reacts) {
        CGFloat lastEnd = 0, inner = MIN(kMaxBubble, maxW);
        NSMutableArray *frames = [NSMutableArray array];
        CGFloat rowsH = placePills(reacts, inner, frames, &lastEnd);
        // Our own sit at the right, like the sticker.
        CGFloat px0 = out ? width - kSide - MIN(inner, pillsWidth(reacts)) : left;
        y += 4;
        row[@"pillFrames"] = offsetFrames(frames, px0, y);
        y += rowsH;
    }
    BOOL last = [row[@"last"] boolValue];
    if (withAvatar && last)
        row[@"avatarFrame"] = [NSValue valueWithCGRect:CGRectMake(kSide - 6, CGRectGetMaxY(sf) - kAvatar, kAvatar, kAvatar)];
    return y + (last ? 4 : 0);
}

// 1.10.5: a bot message's buttons, rows of them under the message, as wide
// as the bubble (at least 200 pt): [{ frame, row, col, text, kind }].
static const CGFloat kButtonH = 34, kButtonGap = 3;

+ (CGFloat)prepare:(NSMutableDictionary *)row width:(CGFloat)width {
    if (row[@"height"] && [row[@"width"] floatValue] == width) return [row[@"height"] floatValue];
    RGPERF("row.measure");
    CGFloat height = [self prepareBody:row width:width];
    NSDictionary *m = [row[@"kind"] isEqualToString:@"msg"] ? row[@"msg"] : nil;
    // 1.10.5: a video message's transcript, in a bubble of its own under
    // the circle (on the circle's side).
    NSString *said = RGStrOrNil(m[@"noteText"]);
    NSArray *tiles = RGArrOrNil(row[@"tiles"]);
    if (said.length && tiles.count == 1) {
        CGRect circle = [tiles[0][@"frame"] CGRectValue];
        CGFloat inner = MIN(kMaxBubble, width - circle.origin.x - kSide) - 2 * kPadX;
        NSDictionary *fake = @{ @"emoji": [RGTextView emojiIn:said] };
        NSDictionary *layout = textLayout(row, said, fake, inner);
        CGSize size = [layout[@"size"] CGSizeValue];
        CGFloat bw = ceilf(size.width) + 2 * kPadX, bh = ceilf(size.height) + 2 * kPadY;
        CGFloat x = [m[@"out"] boolValue] ? CGRectGetMaxX(circle) - bw : circle.origin.x;
        CGFloat y = height - ([row[@"last"] boolValue] ? 4 : 0) + 4;
        row[@"noteBubble"] = [NSValue valueWithCGRect:CGRectMake(x, y, bw, bh)];
        row[@"textFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, y + kPadY, ceilf(size.width), ceilf(size.height))];
        height = y + bh + ([row[@"last"] boolValue] ? 4 : 0);
        row[@"height"] = @(height);
    }
    NSArray *rows = RGArrOrNil(m[@"buttons"]);
    if (!rows.count) return height;
    // Where the message is across: its bubble, else its picture / sticker.
    CGRect content = CGRectNull;
    if (row[@"bubble"]) content = [row[@"bubble"] CGRectValue];
    for (NSDictionary *t in RGArr(row[@"tiles"]))
        content = CGRectUnion(content, [t[@"frame"] CGRectValue]);
    if (row[@"stickerFrame"]) content = CGRectUnion(content, [row[@"stickerFrame"] CGRectValue]);
    if (CGRectIsNull(content)) content = CGRectMake(kSide, 0, 200, 0);
    BOOL out = [m[@"out"] boolValue];
    CGFloat w = MIN(MAX(content.size.width, 200), width - 2 * kSide);
    CGFloat x = out ? CGRectGetMaxX(content) - w : content.origin.x;
    x = MAX(kSide, MIN(x, width - kSide - w));
    CGFloat y = height - ([row[@"last"] boolValue] ? 4 : 0) + kButtonGap;
    NSMutableArray *frames = [NSMutableArray array];
    for (NSUInteger r = 0; r < rows.count; r++) {
        NSArray *line = [rows[r] isKindOfClass:[NSArray class]] ? rows[r] : @[];
        if (!line.count) continue;
        CGFloat bw = floorf((w - kButtonGap * (line.count - 1)) / line.count);
        for (NSUInteger c = 0; c < line.count; c++) {
            NSDictionary *b = [line[c] isKindOfClass:[NSDictionary class]] ? line[c] : @{};
            [frames addObject:@{ @"frame": [NSValue valueWithCGRect:CGRectMake(x + c * (bw + kButtonGap), y, c + 1 == line.count ? w - c * (bw + kButtonGap) : bw, kButtonH)],
                @"row": @(r), @"col": @(c), @"text": RGStr(b[@"text"]), @"kind": b[@"kind"] ?: @"other" }];
        }
        y += kButtonH + kButtonGap;
    }
    row[@"buttonFrames"] = frames;
    height = y - kButtonGap + ([row[@"last"] boolValue] ? 4 : 0);
    row[@"height"] = @(height);
    return height;
}

+ (CGFloat)prepareBody:(NSMutableDictionary *)row width:(CGFloat)width {
    if (row[@"height"] && [row[@"width"] floatValue] == width) return [row[@"height"] floatValue];
    NSString *kind = row[@"kind"];
    CGFloat height;
    if ([kind isEqualToString:@"divider"]) {
        height = kDividerH + 8;
    } else if ([kind isEqualToString:@"day"] || [kind isEqualToString:@"service"]) {
        NSString *text = row[@"text"];
        CGSize s = sizeOf(text, dayFont(), CGSizeMake(width - 60, 200));
        CGFloat w = ceilf(s.width) + 16, h = ceilf(s.height) + 6;
        row[@"pill"] = [NSValue valueWithCGRect:CGRectMake(floorf((width - w) / 2), 6, w, h)];
        height = h + 12;
        // 1.18.0: a new group photo, a circle under the line.
        if ([row[@"photo"] isKindOfClass:[NSDictionary class]]) {
            row[@"photoFrame"] = [NSValue valueWithCGRect:CGRectMake(floorf((width - kServicePhoto) / 2), height, kServicePhoto, kServicePhoto)];
            height += kServicePhoto + 8;
        }
    } else {
        NSDictionary *m = row[@"msg"];
        if ([m[@"sticker"] isKindOfClass:[NSDictionary class]]) {
            height = prepareSticker(row, m, width);
            row[@"height"] = @(height);
            row[@"width"] = @(width);
            return height;
        }
        if ([m[@"photo"] isKindOfClass:[NSDictionary class]]) {
            height = preparePhoto(row, m, width);
            row[@"height"] = @(height);
            row[@"width"] = @(width);
            return height;
        }
        NSString *text = [m[@"text"] length] ? m[@"text"] : @" ";
        NSString *time = timeText(m);
        // Beside a sender's picture (groups) the bubble has less room: the
        // text is measured for that width, or its opaque box stuck out of
        // the bubble on the right (0.5.7).
        BOOL besidePicture = [row[@"avatar"] boolValue] && ![m[@"out"] boolValue];
        CGFloat maxBubble = besidePicture ? MIN(kMaxBubble, width - (kSide + kAvatar + 6) - kSide - 30) : kMaxBubble;
        CGFloat inner = maxBubble - 2 * kPadX;
        // Sent messages of ours: ticks after the time (11 or 15 pt + 3).
        NSInteger ticks = [m[@"out"] boolValue] && [m[@"state"] isEqualToString:@"sent"] ? ([m[@"read"] boolValue] ? 2 : 1) : 0;
        CGFloat ticksW = ticks ? (ticks == 2 ? 15 : 11) + 3 : 0;
        CGSize timeSize = CGSizeMake(ceilf(widthOf(time, timeFont())) + ticksW, 13);
        row[@"ticks"] = @(ticks);
        NSDictionary *layout = textLayout(row, text, m, inner);
        CGSize textSize = [layout[@"size"] CGSizeValue];
        CGFloat lineW = [layout[@"single"] floatValue];
        CGSize oneLine = CGSizeMake(lineW, 0);
        BOOL single = lineW >= 0;
        CGFloat nameH = ([row[@"name"] boolValue] ? 17 : 0) + (fwdOf(m) ? 17 : 0);
        CGFloat nameW = nameH ? headWidth(row, m, inner) : 0;
        NSDictionary *reply = replyOf(m);
        CGFloat quoteH = reply ? kQuoteH + kQuoteGap : 0;
        if (reply) nameW = MAX(nameW, quoteWidth(reply, inner));
        CGFloat bw, bh, textW = ceilf(textSize.width), textH = ceilf(textSize.height);
        CGFloat lastW = single ? -1 : [layout[@"lastW"] floatValue];
        NSArray *reacts = reactionsOf(m);
        // (1.22.4) Text whose last line is in a quote (an empty line after
        // it counts: Telegram's often end so): the time on a line of its
        // own, under the quote's block (beside, its bar and tint ran behind
        // the time).
        CGFloat quoteEnd = [layout[@"quoteEnd"] floatValue];
        if (quoteEnd <= 0) {
            // (Also from the entities: a quote reaching the text's end.)
            NSUInteger textEnd = [text stringByTrimmingCharactersInSet:[RGTextView blankSet]].length;
            for (NSDictionary *e in RGArr(m[@"entities"]))
                if ([e isKindOfClass:[NSDictionary class]] && [e[@"t"] isEqual:@"quote"] && [e[@"o"] integerValue] + [e[@"l"] integerValue] >= (NSInteger)textEnd) quoteEnd = textH + 3;
        }
        BOOL endsInQuote = quoteEnd > 0;
        if (reacts) {
            // Reactions (0.9.8): the time goes with the pills below (under
            // a quote's block when the text ends with one).
            bw = textW;
            bh = endsInQuote ? MAX(textH, quoteEnd) + 4 : textH;
        } else if (endsInQuote) {
            bw = MAX(textW, ceilf(timeSize.width));
            bh = MAX(textH, quoteEnd) + 18;
        } else if (single && oneLine.width + 8 + timeSize.width <= inner) {
            // The time fits beside the text, on the same line.
            bw = ceilf(oneLine.width) + 8 + ceilf(timeSize.width);
            bh = textH;
        } else if (lastW >= 0 && lastW + 8 + timeSize.width <= inner) {
            // Several lines, and the last one has room for the time (like
            // the website's .meta-space): no line of its own.
            bw = MAX(textW, ceilf(lastW) + 8 + ceilf(timeSize.width));
            bh = textH;
        } else {
            // The time on a line of its own, at the bottom right.
            bw = MAX(textW, ceilf(timeSize.width));
            bh = textH + 14;
        }
        bw = MAX(bw, nameW) + 2 * kPadX;
        bh += nameH + quoteH + 2 * kPadY;
        // (1.12.0) A link preview under the text, the time under it.
        NSDictionary *link = rowMediaOf(m) || [m[@"poll"] isKindOfClass:[NSDictionary class]] ? nil : linkOf(m);
        CGFloat linkW = 0, linkH = 0, linkTextH = 0, linkTop = textH + kLinkGap, bigH = 0;
        BOOL linkThumb = NO;
        if (link) {
            linkW = MIN(inner, MAX(textW, 250));
            NSDictionary *lp = linkPhotoOf(link);
            BOOL big = lp && [lp[@"big"] boolValue];
            linkThumb = lp && !big;
            CGFloat wordsW = linkW - 10 - (linkThumb ? kLinkThumb + 8 : 0);
            NSDictionary *ll = linkTextLayout(row, link, [m[@"out"] boolValue], wordsW);
            linkTextH = ceilf([ll[@"size"] CGSizeValue].height);
            linkH = MAX(linkTextH, linkThumb ? kLinkThumb : 0);
            if (big) {
                bigH = MIN(kLinkBigMaxH, roundf((linkW - 10) * [lp[@"h"] floatValue] / [lp[@"w"] floatValue]));
                linkH += (linkTextH > 0 ? 6 : 0) + bigH;
            }
            bw = MAX(bw, linkW + 2 * kPadX);
            bh = nameH + quoteH + 2 * kPadY + textH + kLinkGap + linkH + (reacts ? 0 : 14);
        }
        // Voice, music, a file (0.8.1): their row above the caption; with
        // no caption the time goes on the row's second line.
        NSDictionary *media = rowMediaOf(m);
        BOOL bareMedia = media && ![m[@"text"] length];
        CGFloat mediaH = 0;
        NSUInteger mediaCount = rowMediaList(m).count;
        CGFloat rowsH = mediaCount * kMediaRowH + (mediaCount > 1 ? (mediaCount - 1) * kMediaRowGap : 0);
        if (media) {
            mediaH = rowsH + (bareMedia ? 0 : 4);
            bw = MAX(bw, MIN(maxBubble, [media[@"kind"] isEqual:@"voice"] ? 210 : kMaxBubble));
            if (bareMedia) bh = nameH + quoteH + 2 * kPadY + rowsH;
            else bh += mediaH;
        }
        // A poll (1.9.0): the whole bubble wide, instead of text; its footer
        // line shares the bottom with the time.
        NSDictionary *poll = RGDict(m[@"poll"]);
        CGFloat pollW = maxBubble - 2 * kPadX, pollH = 0;
        if (poll) {
            pollH = [RGPollView heightFor:poll width:pollW];
            bw = maxBubble;
            bh = nameH + quoteH + 2 * kPadY + pollH;
        }
        NSArray *pillFrames = nil;
        BOOL pillsBeside = NO;
        if (reacts) {
            // As wide as the pills and the time want (within the bubble's
            // most), rows of pills under the content, the time at the end
            // of the last row when there's room.
            CGFloat want = pillsWidth(reacts) + 8 + ceilf(timeSize.width);
            CGFloat pin = MAX(bw - 2 * kPadX, MIN(inner, want)), lastEnd = 0;
            NSMutableArray *frames = [NSMutableArray array];
            CGFloat rowsH = placePills(reacts, pin, frames, &lastEnd);
            pillsBeside = lastEnd + 8 + timeSize.width <= pin;
            if (!frames.count) pillsBeside = NO;   // (1.22.4: no pills drawn: the time on its own line)
            pillFrames = frames;
            bw = pin + 2 * kPadX;
            row[@"pillsTop"] = @(bh - kPadY + 4);   // (from the bubble's top)
            bh += 4 + rowsH + (pillsBeside ? 0 : 14);
        }
        BOOL hasComments = commentsOf(m) >= 0;
        if (hasComments) bw = MAX(bw, MIN(kCommentsMinW, maxBubble));
        BOOL out = [m[@"out"] boolValue];
        // Groups: others' bubbles move right of the sender's circle, which
        // sits beside the last bubble of a group (like the website's 40 px).
        BOOL withAvatar = [row[@"avatar"] boolValue] && !out;
        CGFloat x = out ? width - kSide - bw : kSide + (withAvatar ? kAvatar + 6 : 0);
        if (withAvatar) bw = MIN(bw, width - x - kSide - 30);   // (already so: inner)
        // The text's box never wider than the bubble's inside.
        textW = MIN(textW, bw - 2 * kPadX);
        CGFloat top = [row[@"first"] boolValue] ? 6 : 2;
        CGRect bubble = CGRectMake(x, top, bw, bh);
        row[@"bubble"] = [NSValue valueWithCGRect:bubble];
        headLines(row, m, x + kPadX, top + kPadY, bw - 2 * kPadX);
        row[@"textFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, top + kPadY + nameH + quoteH + mediaH, textW, textH)];
        if (media) {
            NSMutableArray *frames = [NSMutableArray array];
            for (NSUInteger k = 0; k < mediaCount; k++)
                [frames addObject:[NSValue valueWithCGRect:CGRectMake(x + kPadX - 3, top + kPadY + nameH + quoteH + k * (kMediaRowH + kMediaRowGap), bw - 2 * kPadX + 3, kMediaRowH)]];
            row[@"mediaFrame"] = frames[0];
            if (frames.count > 1) row[@"mediaFrames"] = frames;
            row[@"mediaRoom"] = @(bareMedia && !reacts ? ceilf(timeSize.width) + 8 : 0);
            if (bareMedia) [row removeObjectForKey:@"textFrame"];
        }
        if (poll) {
            row[@"pollFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, top + kPadY + nameH + quoteH, pollW, pollH)];
            [row removeObjectForKey:@"textFrame"];
        }
        if (pillFrames) row[@"pillFrames"] = offsetFrames(pillFrames, x + kPadX, top + [row[@"pillsTop"] floatValue]);
        if (link) {
            row[@"linkFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, top + kPadY + nameH + quoteH + linkTop, linkW, linkH)];
            row[@"linkTextH"] = @(linkTextH);
            row[@"linkThumb"] = @(linkThumb);
            row[@"linkBigH"] = @(bigH);
        } else [row removeObjectForKey:@"linkFrame"];
        if (reply) row[@"quoteFrame"] = [NSValue valueWithCGRect:CGRectMake(x + kPadX, top + kPadY + nameH, bw - 2 * kPadX, kQuoteH)];
        row[@"timeFrame"] = [NSValue valueWithCGRect:CGRectMake(x + bw - kPadX - ceilf(timeSize.width), top + bh - kTimeUp, ceilf(timeSize.width), 13)];
        row[@"time"] = time;
        if (hasComments) {
            // The bar is the bubble's bottom part, under the time.
            row[@"commentsFrame"] = [NSValue valueWithCGRect:CGRectMake(x, top + bh, bw, kCommentsH)];
            bh += kCommentsH;
            row[@"bubble"] = [NSValue valueWithCGRect:CGRectMake(x, top, bw, bh)];
        }
        height = top + bh + ([row[@"last"] boolValue] ? 4 : 0);
        if (withAvatar && [row[@"last"] boolValue])
            row[@"avatarFrame"] = [NSValue valueWithCGRect:CGRectMake(kSide - 6, top + bh - kAvatar, kAvatar, kAvatar)];
    }
    row[@"height"] = @(height);
    row[@"width"] = @(width);
    return height;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = RGChatBackground();
        self.contentView.backgroundColor = RGChatBackground();
        _rgBubble = [[UIImageView alloc] init];
        _rgTail = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 7, 12)];
        _rgAvatar = [[UIImageView alloc] init];
        _rgQuote = [[UIView alloc] init];
        _rgQuote.backgroundColor = [UIColor clearColor];
        _rgQuoteBar = [[UIView alloc] initWithFrame:CGRectMake(0, 1, 2, kQuoteH - 2)];
        _rgQuoteName = [self label:quoteNameFont()];
        _rgQuoteText = [self label:quoteFont()];
        _rgQuoteName.frame = CGRectMake(8, 0, 100, 17);
        _rgQuoteText.frame = CGRectMake(8, 17, 100, 17);
        _rgQuoteText.textColor = RGColor(0x262626, 0xaab3bc);
        _rgLiveLine = [self label:[UIFont systemFontOfSize:12]];
        _rgLiveLine.hidden = YES;

        _rgLiveRing = [[RGLiveRing alloc] initWithFrame:CGRectMake(0, 0, kLiveRing, kLiveRing)];
        _rgLiveRing.hidden = YES;

        _rgQuoteThumb = [[UIImageView alloc] initWithFrame:CGRectMake(7, 2, 30, 30)];
        _rgQuoteThumb.hidden = YES;
        for (UIView *v in @[_rgQuoteBar, _rgQuoteThumb, _rgQuoteName, _rgQuoteText]) [_rgQuote addSubview:v];
        [_rgQuote addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(quoteTapped)]];
        _rgFlash = [[UIView alloc] init];
        _rgFlash.backgroundColor = [UIColor colorWithRed:58 / 255.0 green:132 / 255.0 blue:207 / 255.0 alpha:0.25];
        _rgFlash.userInteractionEnabled = NO;
        _rgFlash.alpha = 0;
        _rgTiles = [NSMutableArray array];
        _rgPhotoPill = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[UIColor colorWithWhite:0 alpha:0.4]]];
        _rgPillBack = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[RGTheme dark] ? [UIColor colorWithRed:60 / 255.0 green:76 / 255.0 blue:92 / 255.0 alpha:0.75]
            : [UIColor colorWithRed:0.45 green:0.55 blue:0.64 alpha:0.55]]];
        _rgName = [self label:nameFont()];
        _rgTag = [self label:tagFont()];
        _rgTag.textAlignment = NSTextAlignmentCenter;
        _rgTag.layer.cornerRadius = 8;
        _rgTag.hidden = YES;
        _rgServicePhoto = [[UIImageView alloc] init];
        _rgServicePhoto.hidden = YES;
        [self.contentView addSubview:_rgServicePhoto];
        _rgFwd = [self label:fwdFont()];
        _rgText = [[RGTextView alloc] initWithFrame:CGRectZero];
        _rgText.delegate = self;
        _rgTime = [self label:timeFont()];
        _rgTicks = [[UIImageView alloc] init];
        _rgPill = [self label:dayFont()];
        _rgPill.textColor = [UIColor whiteColor];
        _rgPill.textAlignment = NSTextAlignmentCenter;
        _rgPill.numberOfLines = 0;
        _rgPill.backgroundColor = [UIColor clearColor];
        _rgComments = [UIButton buttonWithType:UIButtonTypeCustom];
        // The website's .comments-bar: a speech bubble, bold 14 pt, a
        // chevron on the right (#2a74c4, dark #8fc1f2).
        UIColor *blue = RGColor(0x2a74c4, 0x8fc1f2);
        _rgComments.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        _rgComments.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        _rgComments.contentEdgeInsets = UIEdgeInsetsMake(0, kPadX, 0, 30);
        _rgComments.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
        _rgComments.adjustsImageWhenHighlighted = NO;
        [_rgComments setImage:[RGMessageCell commentIcon:blue] forState:UIControlStateNormal];
        [_rgComments setTitleColor:blue forState:UIControlStateNormal];
        [_rgComments setTitleColor:[blue colorWithAlphaComponent:0.6] forState:UIControlStateHighlighted];
        [_rgComments addTarget:self action:@selector(commentsTapped) forControlEvents:UIControlEventTouchUpInside];
        UIImageView *chevron = [[UIImageView alloc] initWithImage:[RGMessageCell chevron:blue]];
        chevron.tag = 5;
        [_rgComments addSubview:chevron];
        _rgCommentsLine = [[UIView alloc] init];
        _rgCommentsLine.backgroundColor = RGColor(0xe1e6ea, 0x2f3a45);
        [_rgComments addSubview:_rgCommentsLine];
        _rgMediaRow = [[RGMediaRow alloc] initWithFrame:CGRectZero];
        __weak RGMessageCell *weakCell = self;
        _rgMediaRow.onOpen = ^(NSDictionary *media, NSString *file) {
            RGMessageCell *me = weakCell;
            if (me) [me.rgDelegate messageCell:me play:media file:file];
        };
        _rgMediaRow.onTranscribe = ^(NSDictionary *media) {
            RGMessageCell *me = weakCell;
            if (me && [me.rgDelegate respondsToSelector:@selector(messageCell:transcribe:)]) [me.rgDelegate messageCell:me transcribe:me.rgMessage];
        };
        _rgDivider = [self label:[UIFont boldSystemFontOfSize:13]];
        _rgDivider.textAlignment = NSTextAlignmentCenter;
        _rgDivider.textColor = RGColor(0x5f7a92, 0x9fb0c0);
        _rgDivider.backgroundColor = RGColor(0xeef2f5, 0x1b2128);
        for (UIView *v in @[_rgFlash, _rgAvatar, _rgBubble, _rgTail, _rgQuote, _rgName, _rgFwd, _rgText, _rgPhotoPill, _rgTime, _rgTicks, _rgPillBack, _rgPill, _rgComments, _rgDivider]) [self.contentView addSubview:v];
        [self.contentView insertSubview:_rgTag aboveSubview:_rgName];   // (1.18.1: added before the bubble, the bubble hid it)
        // (1.15.0: over the bubble picture, which would hide them.)
        [self.contentView addSubview:_rgLiveLine];
        [self.contentView addSubview:_rgLiveRing];
        // Over the bubble (added before it, the bubble hid it: 0.8.1's first build).
        [self.contentView insertSubview:_rgMediaRow aboveSubview:_rgText];
        _rgPoll = [[RGPollView alloc] initWithFrame:CGRectZero];
        _rgPoll.hidden = YES;
        _rgPoll.onAction = ^(NSString *action, NSArray *options) {
            RGMessageCell *me = weakCell;
            if (me && [me.rgDelegate respondsToSelector:@selector(messageCell:poll:options:)])
                [me.rgDelegate messageCell:me poll:action options:options];
        };
        [self.contentView insertSubview:_rgPoll aboveSubview:_rgText];
        _rgPills = [NSMutableArray array];
        // A sender's name or picture opens their info (0.9.8).
        _rgAvatar.userInteractionEnabled = YES;
        [_rgAvatar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(senderTapped)]];
        _rgNameTap = [[UIView alloc] init];
        _rgNameTap.backgroundColor = [UIColor clearColor];
        [_rgNameTap addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(senderTapped)]];
        [self.contentView addSubview:_rgNameTap];
        _rgFwdTap = [[UIView alloc] init];
        _rgFwdTap.backgroundColor = [UIColor clearColor];
        [_rgFwdTap addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(fwdTapped)]];
        [self.contentView addSubview:_rgFwdTap];
        _rgSticker = [[UIImageView alloc] init];
        _rgSticker.userInteractionEnabled = YES;
        _rgSticker.hidden = YES;
        [_rgSticker addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(stickerTapped)]];
        _rgStickerAlt = [self label:[UIFont systemFontOfSize:64]];
        _rgStickerAlt.textAlignment = NSTextAlignmentCenter;
        _rgStickerAlt.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [_rgSticker addSubview:_rgStickerAlt];
        // Under the time's pill.
        [self.contentView insertSubview:_rgSticker belowSubview:_rgPhotoPill];
    }
    return self;
}

// A sticker: its pack (when it has one); else the message's menu.
- (void)stickerTapped {
    NSDictionary *st = self.rgMessage[@"sticker"];
    // (1.5.0) A big animated emoji plays again.
    if ([st isKindOfClass:[NSDictionary class]] && [st[@"once"] boolValue]) {
        if (self.rgSticker.animationImages.count) {
            [self.rgSticker stopAnimating];
            [self.rgSticker startAnimating];
        }
        return;
    }
    NSString *set = RGStr(st[@"set"]);
    if (set.length && [self.rgDelegate respondsToSelector:@selector(messageCell:openPack:)]) {
        [self.rgDelegate messageCell:self openPack:set];
        return;
    }
    UITableView *table = (UITableView *)self.superview;
    while (table && ![table isKindOfClass:[UITableView class]]) table = (UITableView *)table.superview;
    NSIndexPath *path = [table indexPathForCell:self];
    if (path && [table.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)])
        [table.delegate tableView:table didSelectRowAtIndexPath:path];
}

// The still picture, then (a video sticker) its animation once loaded.
- (void)showSticker:(NSDictionary *)st frame:(CGRect)f {
    self.rgSticker.frame = f;
    self.rgSticker.hidden = NO;
    NSString *still = RGStr(st[@"still"]);
    NSString *anim = RGStr(st[@"anim"]);
    if ([self.rgStickerURL isEqualToString:still] && self.rgSticker.image) return;
    self.rgStickerURL = still;
    self.rgStickerAlt.text = @"";
    [self.rgSticker stopAnimating];
    self.rgSticker.animationImages = nil;
    BOOL once = [st[@"once"] boolValue];
    UIImage *have = [RGImages cachedSticker:still size:f.size];
    self.rgSticker.image = have;
    __weak RGMessageCell *weakSelf = self;
    void (^animate)(void) = ^{
        if (!anim.length) return;
        [RGImages animation:anim size:f.size done:^(UIImage *image) {
            RGMessageCell *me = weakSelf;
            if (!image || !me || ![me.rgStickerURL isEqualToString:still]) return;
            if (once && image.images.count > 1) {
                // (Plays once, then stays on its last frame; a tap plays
                // it again: stickerTapped.)
                me.rgSticker.image = image.images.lastObject;
                me.rgSticker.animationImages = image.images;
                me.rgSticker.animationDuration = image.duration;
                me.rgSticker.animationRepeatCount = 1;
                [me.rgSticker startAnimating];
            } else {
                me.rgSticker.image = image;
            }
        }];
    };
    if (have) { animate(); return; }
    [RGImages sticker:still size:f.size done:^(UIImage *image) {
        RGMessageCell *me = weakSelf;
        if (!me || ![me.rgStickerURL isEqualToString:still]) return;
        if (image) { me.rgSticker.image = image; animate(); }
        else me.rgStickerAlt.text = [st[@"emoji"] length] ? st[@"emoji"] : RGL(@"Sticker");
    }];
}

- (UILabel *)label:(UIFont *)font {
    UILabel *l = [[RGEmojiLabel alloc] init];   // (1.10.4: Telegram's emoji in names)
    l.font = font;
    l.backgroundColor = [UIColor clearColor];
    return l;
}

// 1.10.5: a video message's →A, beside its circle (left of ours, right of
// others') at the bottom.
- (void)showNoteText:(NSDictionary *)row {
    // (Its transcript's own bubble, under the text view.)
    if (row[@"noteBubble"] && !self.rgNoteBubble) {
        self.rgNoteBubble = [[UIImageView alloc] init];
        [self.contentView insertSubview:self.rgNoteBubble belowSubview:self.rgText];
    }
    self.rgNoteBubble.hidden = !row[@"noteBubble"];
    if (row[@"noteBubble"]) {
        BOOL out = [row[@"msg"][@"out"] boolValue];
        self.rgNoteBubble.image = [RGFormat bubbleImageOut:out first:YES last:NO round:YES];
        self.rgNoteBubble.frame = [row[@"noteBubble"] CGRectValue];
    }
    [self.rgNoteText removeFromSuperview];
    self.rgNoteText = nil;
    NSDictionary *m = [row[@"kind"] isEqualToString:@"msg"] ? row[@"msg"] : nil;
    NSDictionary *photo = RGDict(m[@"photo"]);
    NSDictionary *media = RGDict(photo[@"media"]);
    NSArray *tiles = RGArrOrNil(row[@"tiles"]);
    if (![media[@"kind"] isEqual:@"note"] || ![media[@"transcribe"] boolValue] || tiles.count != 1) return;
    CGRect circle = [tiles[0][@"frame"] CGRectValue], around = circle;
    if (row[@"bubble"] && ![row[@"looseNote"] boolValue] && ![row[@"bare"] boolValue]) around = CGRectUnion(around, [row[@"bubble"] CGRectValue]);
    UIButton *b = [RGMediaRow transcribeButton:[media[@"textShown"] boolValue] tint:[UIColor whiteColor] back:[UIColor colorWithWhite:0 alpha:0.35f]];
    BOOL out = [m[@"out"] boolValue];
    b.frame = CGRectMake(out ? around.origin.x - 36 : CGRectGetMaxX(around) + 6, CGRectGetMaxY(circle) - 30, 30, 26);
    [b addTarget:self action:@selector(noteTextTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:b];
    self.rgNoteText = b;
}

// 1.11.0: a message of ours that wasn't sent: a red circle with "!" to
// the left of it (a tap on the message says why, as before).
- (void)showFailed:(NSDictionary *)row {
    NSDictionary *m = [row[@"kind"] isEqualToString:@"msg"] ? row[@"msg"] : nil;
    BOOL failed = [m[@"out"] boolValue] && [m[@"state"] isEqual:@"failed"];
    if (!failed) { self.rgFailed.hidden = YES; return; }
    if (!self.rgFailed) {
        static UIImage *mark;
        if (!mark) {
            UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
            [[UIColor colorWithRed:0.85 green:0.22 blue:0.23 alpha:1] setFill];
            CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, 22, 22));
            UIFont *font = [UIFont boldSystemFontOfSize:15];
            CGSize t = [@"!" sizeWithFont:font];   // (main thread: drawing)
            [[UIColor whiteColor] set];
            [@"!" drawAtPoint:CGPointMake(roundf((22 - t.width) / 2), roundf((22 - t.height) / 2)) withFont:font];
            mark = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
        }
        self.rgFailed = [[UIImageView alloc] initWithImage:mark];
        [self.contentView addSubview:self.rgFailed];
    }
    CGRect content = CGRectNull;
    if (row[@"bubble"] && !CGRectIsEmpty([row[@"bubble"] CGRectValue])) content = [row[@"bubble"] CGRectValue];
    for (NSDictionary *t in RGArr(row[@"tiles"]))
        content = CGRectUnion(content, [t[@"frame"] CGRectValue]);
    if (row[@"stickerFrame"]) content = CGRectUnion(content, [row[@"stickerFrame"] CGRectValue]);
    if (CGRectIsNull(content)) { self.rgFailed.hidden = YES; return; }
    self.rgFailed.hidden = NO;
    self.rgFailed.frame = CGRectMake(content.origin.x - 28, CGRectGetMaxY(content) - 24, 22, 22);
    [self.contentView bringSubviewToFront:self.rgFailed];
}

// 1.22.4: the eye before a channel post's view count (its room is the
// time text's first spaces: timeText).
static UIImage *eyeImage(UIColor *color) {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(13, 9), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [color setStroke];
    [color setFill];
    CGContextSetLineWidth(c, 1.2f);
    CGContextMoveToPoint(c, 0.8f, 4.5f);
    CGContextAddQuadCurveToPoint(c, 6.5f, -1.8f, 12.2f, 4.5f);
    CGContextAddQuadCurveToPoint(c, 6.5f, 10.8f, 0.8f, 4.5f);
    CGContextClosePath(c);
    CGContextStrokePath(c);
    CGContextFillEllipseInRect(c, CGRectMake(4.6f, 2.6f, 3.8f, 3.8f));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)showViews:(NSDictionary *)m color:(UIColor *)color {
    if ([m[@"views"] longLongValue] <= 0) return;
    static NSMutableDictionary *eyes;
    if (!eyes) eyes = [NSMutableDictionary dictionary];
    UIImage *eye = eyes[color];
    if (!eye) { eye = eyeImage(color); eyes[color] = eye; }
    if (!self.rgEye) {
        self.rgEye = [[UIImageView alloc] init];
        [self.contentView addSubview:self.rgEye];
    }
    [self.contentView bringSubviewToFront:self.rgEye];
    self.rgEye.image = eye;
    // Where the label really draws: its text as UIKit measures it, kept
    // right-aligned to the frame's end (the frame came from CoreText).
    CGRect tf = self.rgTime.frame;
    CGFloat full = ceilf([self.rgTime.text sizeWithFont:self.rgTime.font].width);   // (main thread: shown)
    if (full > tf.size.width) {
        tf = CGRectMake(CGRectGetMaxX(tf) - full, tf.origin.y, full, tf.size.height);
        self.rgTime.frame = tf;
    }
    CGFloat room = [kEyeRoom sizeWithFont:self.rgTime.font].width;   // (main thread: shown)
    self.rgEye.frame = CGRectMake(tf.origin.x + MAX(0, roundf(room - 13 - 5)), tf.origin.y + roundf((tf.size.height - 9) / 2), 13, 9);
    self.rgEye.hidden = NO;
}

// 1.22.4: a round button beside a forward in Saved Messages (a white chat
// bubble with an arrow in it, like Telegram's) opening the chat it came
// from at the message; under a video message's →A, which moves up.
static UIImage *goToImage(void) {
    static UIImage *image;
    if (image) return image;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor colorWithWhite:0 alpha:0.3f] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(0, 0, 30, 30));
    CGContextBeginTransparencyLayer(c, NULL);
    [[UIColor whiteColor] setFill];
    UIBezierPath *b = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(7, 8, 16, 12) cornerRadius:4];
    [b fill];
    UIBezierPath *tail = [UIBezierPath bezierPath];
    [tail moveToPoint:CGPointMake(10, 19)];
    [tail addLineToPoint:CGPointMake(9, 23.5f)];
    [tail addLineToPoint:CGPointMake(14.5f, 19)];
    [tail closePath];
    [tail fill];
    // (The arrow is cut out: the circle shows through it.)
    CGContextSetBlendMode(c, kCGBlendModeClear);
    CGContextSetLineWidth(c, 1.6f);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextMoveToPoint(c, 10.5f, 14); CGContextAddLineToPoint(c, 19, 14);
    CGContextMoveToPoint(c, 16, 11); CGContextAddLineToPoint(c, 19, 14); CGContextAddLineToPoint(c, 16, 17);
    CGContextStrokePath(c);
    CGContextEndTransparencyLayer(c);
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)showGoTo:(NSDictionary *)row {
    NSDictionary *m = [row[@"kind"] isEqualToString:@"msg"] ? row[@"msg"] : nil;
    NSDictionary *go = RGDict(m[@"goTo"]);
    if (![go[@"chat"] longLongValue] || ![go[@"msg"] longLongValue]) { self.rgGoTo.hidden = YES; return; }
    CGRect around = CGRectNull;
    CGRect bubble = row[@"bubble"] ? [row[@"bubble"] CGRectValue] : CGRectZero;
    if (bubble.size.width > 0) around = bubble;
    for (NSDictionary *t in RGArr(row[@"tiles"])) around = CGRectUnion(around, [t[@"frame"] CGRectValue]);
    if (row[@"stickerFrame"]) around = CGRectUnion(around, [row[@"stickerFrame"] CGRectValue]);
    if (CGRectIsNull(around)) { self.rgGoTo.hidden = YES; return; }
    if (!self.rgGoTo) {
        self.rgGoTo = [UIButton buttonWithType:UIButtonTypeCustom];
        [self.rgGoTo setImage:goToImage() forState:UIControlStateNormal];
        self.rgGoTo.accessibilityLabel = RGL(@"Go to Message");
        [self.rgGoTo addTarget:self action:@selector(goToTapped) forControlEvents:UIControlEventTouchUpInside];
    }
    [self.contentView addSubview:self.rgGoTo];
    BOOL out = [m[@"out"] boolValue];
    CGFloat x = out ? around.origin.x - 38 : CGRectGetMaxX(around) + 8;
    CGFloat y = CGRectGetMaxY(around) - 30;
    if (self.rgNoteText) {
        // (A video message's →A goes above it, as in Telegram.)
        CGRect nf = self.rgNoteText.frame;
        x = nf.origin.x;
        y = CGRectGetMaxY(nf) - 30;
        self.rgNoteText.frame = CGRectMake(nf.origin.x, y - 6 - nf.size.height, nf.size.width, nf.size.height);
    }
    self.rgGoTo.frame = CGRectMake(x, y, 30, 30);
    self.rgGoTo.hidden = NO;
}

- (void)goToTapped {
    NSDictionary *go = RGDict(self.rgMessage[@"goTo"]);
    if (go && [self.rgDelegate respondsToSelector:@selector(messageCell:openReply:)])
        [self.rgDelegate messageCell:self openReply:@{ @"chat": go[@"chat"] ?: @0, @"msg": go[@"msg"] ?: @0 }];
}

- (void)noteTextTapped {
    if ([self.rgDelegate respondsToSelector:@selector(messageCell:transcribe:)]) [self.rgDelegate messageCell:self transcribe:self.rgMessage];
}

// 1.10.5: the buttons under a bot's message (made again per row: few).
- (void)showButtons:(NSArray *)frames {
    for (UIView *v in self.rgButtons) [v removeFromSuperview];
    if (![frames isKindOfClass:[NSArray class]] || !frames.count) { self.rgButtons = nil; return; }
    NSMutableArray *made = [NSMutableArray array];
    for (NSUInteger i = 0; i < frames.count; i++) {
        NSDictionary *f = frames[i];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = [f[@"frame"] CGRectValue];
        b.backgroundColor = RGColor(0x6a8aa8, 0x2c3a48);
        b.alpha = 0.92f;
        b.layer.cornerRadius = 6;
        b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.7;
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, [f[@"kind"] isEqual:@"url"] ? 14 : 6);
        [b setTitle:f[@"text"] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor colorWithWhite:1 alpha:0.5] forState:UIControlStateHighlighted];
        if ([f[@"kind"] isEqual:@"url"]) {
            UILabel *arrow = [[UILabel alloc] initWithFrame:CGRectMake(b.bounds.size.width - 14, 2, 12, 12)];
            arrow.text = @"\u2197";
            arrow.font = [UIFont boldSystemFontOfSize:10];
            arrow.textColor = [UIColor whiteColor];
            arrow.backgroundColor = [UIColor clearColor];
            arrow.userInteractionEnabled = NO;
            [b addSubview:arrow];
        }
        b.tag = i;
        [b addTarget:self action:@selector(buttonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:b];
        [made addObject:b];
    }
    self.rgButtons = made;
    self.rgButtonFrames = frames;
}

- (void)buttonTapped:(UIButton *)b {
    NSDictionary *f = b.tag < (NSInteger)self.rgButtonFrames.count ? self.rgButtonFrames[b.tag] : nil;
    if (f && [self.rgDelegate respondsToSelector:@selector(messageCell:button:)]) [self.rgDelegate messageCell:self button:f];
}

- (void)showRow:(NSDictionary *)row {
    RGPERF("chat.cellShow");
    self.rgRowShown = row;
    // (1.19.0) Opaque in a plain background's color (cheaper to scroll),
    // clear over a picture.
    UIColor *behind = [RGAppearance flatBackground] ? RGChatBackground() : [UIColor clearColor];
    if (self.backgroundColor != behind) {
        self.backgroundColor = behind;
        self.contentView.backgroundColor = behind;
    }
    BOOL divider = [row[@"kind"] isEqualToString:@"divider"];
    BOOL pill = ![row[@"kind"] isEqualToString:@"msg"];
    self.rgDivider.hidden = !divider;
    self.rgMediaRow.hidden = YES;
    for (UIView *v in self.rgMoreRows) v.hidden = YES;
    self.rgPoll.hidden = YES;
    self.rgComments.hidden = YES;
    { RGPERF("cell.extras"); [self showButtons:row[@"buttonFrames"]]; [self showNoteText:row]; [self showGoTo:row]; [self showFailed:row]; [self showLink:row]; }
    self.rgEye.hidden = YES;
    self.rgNameTap.hidden = YES;
    self.rgFwdTap.hidden = YES;
    self.rgSticker.hidden = YES;
    for (UIView *p in self.rgPills) p.hidden = YES;
    self.rgMessage = row[@"msg"];
    if (divider) {
        self.rgDivider.text = row[@"text"];
        self.rgDivider.frame = CGRectMake(0, 4, self.contentView.bounds.size.width, kDividerH);
        self.rgDivider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        pill = NO;
        for (UIView *v in @[self.rgPill, self.rgPillBack, self.rgBubble, self.rgText, self.rgTime, self.rgName, self.rgFwd, self.rgTicks,
                            self.rgTail, self.rgAvatar, self.rgPhotoPill, self.rgQuote, self.rgTag, self.rgServicePhoto]) v.hidden = YES;
        for (RGPhotoTile *t in self.rgTiles) t.hidden = YES;
        return;
    }
    self.rgPill.hidden = self.rgPillBack.hidden = !pill;
    self.rgBubble.hidden = self.rgText.hidden = self.rgTime.hidden = self.rgName.hidden = self.rgFwd.hidden = pill;
    self.rgTicks.hidden = YES;
    self.rgTail.hidden = YES;
    self.rgAvatar.hidden = YES;
    self.rgPhotoPill.hidden = YES;
    self.rgQuote.hidden = YES;
    CGRect cb = self.contentView.bounds;   // (a swipe to reply shifts it)
    if (cb.origin.x) { cb.origin.x = 0; self.contentView.bounds = cb; }
    [self.rgFlash.layer removeAllAnimations];
    self.rgFlash.alpha = 0;
    for (RGPhotoTile *t in self.rgTiles) t.hidden = YES;
    self.rgTag.hidden = YES;
    self.rgServicePhoto.hidden = YES;
    if (pill) {
        CGRect r = [row[@"pill"] CGRectValue];
        self.rgPillBack.frame = r;
        self.rgPill.frame = CGRectInset(r, 8, 3);
        self.rgPill.text = row[@"text"];
        NSDictionary *photo = RGDict(row[@"photo"]);
        NSString *url = RGStrOrNil(photo[@"src"]);
        if (url.length && row[@"photoFrame"]) {
            self.rgServicePhoto.hidden = NO;
            self.rgServicePhoto.frame = [row[@"photoFrame"] CGRectValue];
            self.rgServicePhotoURL = url;
            UIImage *pic = [RGImages cachedCircle:url side:kServicePhoto];
            self.rgServicePhoto.image = pic ?: [RGFormat avatarForTitle:@"" colorId:-1 chatId:0 saved:NO side:kServicePhoto];
            if (!pic) {
                __weak RGMessageCell *weakSelf = self;
                [RGImages circle:url side:kServicePhoto done:^(UIImage *image) {
                    RGMessageCell *me = weakSelf;
                    if (image && [me.rgServicePhotoURL isEqualToString:url]) me.rgServicePhoto.image = image;
                }];
            }
        }
        return;
    }
    NSDictionary *m = row[@"msg"];
    BOOL out = [m[@"out"] boolValue];
    BOOL first = [row[@"first"] boolValue], last = [row[@"last"] boolValue];
    CGRect bubble = [row[@"bubble"] CGRectValue];
    BOOL noTail = [row[@"noTail"] boolValue];
    // A photo without a caption has no tail: the group's last bubble then
    // gets a round corner where the tail would be.
    self.rgBubble.image = noTail && last ? [RGFormat bubbleImageOut:out first:first last:NO round:YES]
                                         : [RGFormat bubbleImageOut:out first:first last:last];
    self.rgBubble.frame = bubble;
    if ([row[@"bare"] boolValue]) self.rgBubble.hidden = YES;   // (a video message alone)
    if (row[@"pollFrame"]) {
        self.rgPoll.frame = [row[@"pollFrame"] CGRectValue];
        self.rgPoll.hidden = NO;
        [self.rgPoll showPoll:m[@"poll"] message:[m[@"id"] longLongValue] out:out];
    }
    if (row[@"mediaFrame"]) {
        RGPERF("cell.media");
        NSArray *frames = row[@"mediaFrames"] ?: @[row[@"mediaFrame"]];
        NSArray *list = rowMediaList(m);
        for (NSUInteger k = 0; k < frames.count && k < list.count; k++) {
            RGMediaRow *r = k ? [self moreRow:k - 1] : self.rgMediaRow;
            r.frame = [frames[k] CGRectValue];
            r.hidden = NO;
            // (The time beside the last one.)
            [r showMedia:list[k] out:out room:k + 1 == frames.count ? [row[@"mediaRoom"] floatValue] : 0];
        }
    }
    if (last && !noTail) {
        // The tail at the bubble's square bottom corner (above its 1 px edge).
        self.rgTail.image = [RGFormat tailImageOut:out];
        self.rgTail.frame = CGRectMake(out ? CGRectGetMaxX(bubble) : bubble.origin.x - 7, CGRectGetMaxY(bubble) - 13, 7, 12);
        self.rgTail.hidden = NO;
    }
    if (row[@"avatarFrame"]) {
        RGPERF("cell.avatar");
        self.rgAvatar.frame = [row[@"avatarFrame"] CGRectValue];
        self.rgAvatar.hidden = NO;
        // Letters, then the profile photo over them once it's here.
        NSString *url = RGStrOrNil(m[@"senderPhoto"]);
        self.rgAvatarURL = url;
        UIImage *pic = [RGImages cachedCircle:url side:kAvatar];
        self.rgAvatar.image = pic ?: [RGFormat avatarForTitle:m[@"sender"] colorId:(m[@"senderColor"] ? [m[@"senderColor"] integerValue] : -1)
            chatId:[m[@"senderId"] longLongValue] saved:NO side:kAvatar];
        if (url.length && !pic) {
            __weak RGMessageCell *weakSelf = self;
            [RGImages circle:url side:kAvatar done:^(UIImage *image) {
                RGMessageCell *me = weakSelf;
                if (image && me && [me.rgAvatarURL isEqualToString:url]) me.rgAvatar.image = image;
            }];
        }
    }
    // (What's around them, for a playing video's corners: 1.1.18.)
    if (row[@"tiles"]) { RGPERF("cell.tiles"); [self showTiles:row[@"tiles"] around:[row[@"bare"] boolValue] || [row[@"looseNote"] boolValue] ? RGChatBackground()
        : RGSide(out, RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36)]; }
    if (row[@"stickerFrame"]) { RGPERF("cell.sticker"); [self showSticker:m[@"sticker"] frame:[row[@"stickerFrame"] CGRectValue]]; }
    else if (self.rgStickerURL) {
        self.rgStickerURL = nil;
        [self.rgSticker stopAnimating];
        self.rgSticker.animationImages = nil;
        self.rgSticker.image = nil;
    }
    NSDictionary *reply = replyOf(m);
    if (reply && row[@"quoteFrame"]) {
        RGPERF("cell.quote");
        CGRect qf = [row[@"quoteFrame"] CGRectValue];
        self.rgQuote.frame = qf;
        self.rgQuote.hidden = NO;
        BOOL deleted = [reply[@"deleted"] boolValue];
        UIColor *accent = deleted ? rgb(0x95a3b0) : out ? RGSide(YES, RGRoleAccent, 0x4fae4e, 0x8fc58a, 0, 0)
            : [RGFormat accentColor:[reply[@"color"] integerValue] chatId:[reply[@"senderId"] longLongValue]];
        self.rgQuoteBar.backgroundColor = accent;
        self.rgQuoteName.textColor = accent;
        self.rgQuoteName.text = RGStr(reply[@"name"]);
        self.rgQuoteText.text = RGStr(reply[@"text"]);
        self.rgQuoteText.textColor = deleted ? rgb(0x95a3b0) : RGSide(out, RGRoleQuote, 0x262626, 0xaab3bc, 0x262626, 0xaab3bc);
        BOOL twoLines = self.rgQuoteName.text.length > 0;
        self.rgQuoteName.hidden = !twoLines;
        // (1.15.0) The replied photo / video's picture.
        NSDictionary *thumb = RGDict(reply[@"thumb"]);
        CGFloat tx = thumb ? 8 + kQuoteThumb : 8;
        [self showQuoteThumb:thumb];
        self.rgQuoteName.frame = CGRectMake(tx, 0, qf.size.width - tx, 17);
        self.rgQuoteText.frame = CGRectMake(tx, twoLines ? 17 : 8, qf.size.width - tx, 17);
        self.rgQuoteId = deleted ? 0 : [reply[@"id"] longLongValue];
    }
    self.rgText.hidden = !row[@"textFrame"];
    if (row[@"textFrame"]) {
        // Revealed spoilers are kept in the row, so they stay revealed.
        NSMutableSet *revealed = row[@"revealed"];
        if (!revealed) { revealed = [NSMutableSet set]; ((NSMutableDictionary *)row)[@"revealed"] = revealed; }
        self.rgText.revealed = revealed;
        self.rgText.frame = [row[@"textFrame"] CGRectValue];
        // Only when it changes: setting a drawn view's color redraws it,
        // which redrew every visible message's text on every update.
        UIColor *back = RGSide([m[@"out"] boolValue], RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36);
        [RGMessageCell setBack:back of:self.rgText];
        self.rgText.quoteColor = RGSide([m[@"out"] boolValue], RGRoleAccent, 0x4fae4e, 0x8fc58a, 0x2481cc, 0x6fb0f0);
        RGPERF("cell.text");
        [self.rgText setText:row[@"rich"] layout:row[@"layout"]];
    }
    [self showLive:row];
    BOOL onPhoto = row[@"pillFrame"] != nil;
    UIColor *timeColor = onPhoto ? [UIColor whiteColor] : RGSide(out, RGRoleMeta, 0x5aa64b, 0x8fc58a, 0x95a3b0, 0x8b96a2);
    if (onPhoto) {
        self.rgPhotoPill.frame = [row[@"pillFrame"] CGRectValue];
        self.rgPhotoPill.hidden = NO;
    }
    self.rgTime.text = row[@"time"];
    self.rgTime.textColor = timeColor;
    CGRect tf = [row[@"timeFrame"] CGRectValue];
    NSInteger ticks = [row[@"ticks"] integerValue];
    if (ticks) {
        CGFloat tw = ticks == 2 ? 15 : 11;
        self.rgTime.frame = CGRectMake(tf.origin.x, tf.origin.y, tf.size.width - tw - 3, tf.size.height);
        // (Made for each theme; ticksImage keeps them by color.)
        UIImage *one = [RGFormat ticksImage:NO color:RGSide(YES, RGRoleMeta, 0x5fa958, 0x8fc58a, 0, 0)];
        UIImage *two = [RGFormat ticksImage:YES color:RGSide(YES, RGRoleMeta, 0x5fa958, 0x8fc58a, 0, 0)];
        static UIImage *oneWhite, *twoWhite;
        if (!oneWhite) {
            oneWhite = [RGFormat ticksImage:NO color:[UIColor whiteColor]];
            twoWhite = [RGFormat ticksImage:YES color:[UIColor whiteColor]];
        }
        self.rgTicks.image = onPhoto ? (ticks == 2 ? twoWhite : oneWhite) : (ticks == 2 ? two : one);
        self.rgTicks.frame = CGRectMake(CGRectGetMaxX(tf) - tw, tf.origin.y + 2, tw, 10);
        self.rgTicks.hidden = NO;
    } else {
        self.rgTime.frame = tf;
    }
    [self showViews:m color:timeColor];
    if (row[@"commentsFrame"]) {
        CGRect cf = [row[@"commentsFrame"] CGRectValue];
        self.rgComments.frame = cf;
        self.rgComments.hidden = NO;
        [self.rgComments setTitle:[m[@"viewReply"] boolValue] ? RGL(@"View in Chat") : commentsText(commentsOf(m)) forState:UIControlStateNormal];
        UIView *chevron = [self.rgComments viewWithTag:5];
        chevron.frame = CGRectMake(cf.size.width - 13 - chevron.bounds.size.width, roundf((kCommentsH - chevron.bounds.size.height) / 2), chevron.bounds.size.width, chevron.bounds.size.height);
        self.rgCommentsLine.frame = CGRectMake(kPadX, 0, cf.size.width - 2 * kPadX, 1);
        self.rgCommentsLine.hidden = [row[@"looseNote"] boolValue];   // (1.10.4: its own bubble)
        self.rgCommentsId = [m[@"commentsId"] longLongValue] ?: [m[@"id"] longLongValue];
    }
    self.rgName.hidden = ![row[@"name"] boolValue];
    if (!self.rgName.hidden) {
        self.rgName.text = m[@"sender"];
        self.rgName.textColor = [RGFormat accentColor:(m[@"senderColor"] ? [m[@"senderColor"] integerValue] : -1) chatId:[m[@"senderId"] longLongValue]];
        self.rgName.frame = [row[@"nameFrame"] CGRectValue];
        NSString *tag = tagOf(m);
        if (tag) {
            // (At the line's end; the name gets the rest.)
            CGRect line = self.rgName.frame;
            CGFloat tw = MIN(ceilf(widthOf(tag, tagFont())) + 2 * kTagPad, line.size.width / 2);
            self.rgTag.text = tag;
            // (An admin's in their name's color on a tint of it; others gray.)
            UIColor *c = [m[@"senderAdmin"] boolValue] ? self.rgName.textColor : RGColor(0x8e9aa6, 0x8b96a2);
            self.rgTag.textColor = c;
            self.rgTag.backgroundColor = [c colorWithAlphaComponent:0.14];
            self.rgTag.frame = CGRectMake(CGRectGetMaxX(line) - tw, roundf(line.origin.y + (line.size.height - 16) / 2), tw, 16);
            self.rgTag.hidden = NO;
            line.size.width -= tw + kTagGap;
            self.rgName.frame = line;
        }
        // Tappable as wide as the name is (the rest of the line opens the menu).
        CGRect nf = self.rgName.frame;
        nf.size.width = MIN(nf.size.width, ceilf(widthOf(self.rgName.text, nameFont())) + 6);
        self.rgNameTap.frame = CGRectInset(nf, -4, -4);
        self.rgNameTap.hidden = NO;
    }
    NSString *fwd = fwdOf(m);
    self.rgFwd.hidden = !fwd || !row[@"fwdFrame"];
    if (!self.rgFwd.hidden) {
        UIColor *color = RGSide([m[@"out"] boolValue], RGRoleAccent, 0x4fae4e, 0x8fc58a, 0x2481cc, 0x6fb0f0);
        // (The name starts where the language's words end: never a fixed
        // length, Japanese's is shorter than English's.)
        NSString *head = RGL(@"Forwarded from ");
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:[head stringByAppendingString:fwd]
            attributes:@{ NSFontAttributeName: fwdFont(), NSForegroundColorAttributeName: color }];
        [a addAttribute:NSFontAttributeName value:nameFont() range:NSMakeRange(head.length, fwd.length)];
        self.rgFwd.attributedText = a;
        self.rgFwd.frame = [row[@"fwdFrame"] CGRectValue];
        // The name is tappable (as wide as it is); with no id (hidden by
        // its owner, or a message kept from before 1.6.2) a tap does
        // nothing rather than opening the menu.
        {
            CGRect ff = self.rgFwd.frame;
            CGFloat lead = ceilf(widthOf(RGL(@"Forwarded from "), fwdFont()));
            CGFloat w = MIN(ff.size.width - lead, ceilf(widthOf(fwd, nameFont())) + 6);
            self.rgFwdTap.frame = CGRectInset(CGRectMake(ff.origin.x + lead, ff.origin.y, MAX(w, 0), ff.size.height), -4, -4);
            self.rgFwdTap.hidden = NO;
            [self.contentView bringSubviewToFront:self.rgFwdTap];
        }
    }
    if (row[@"pillFrames"]) { RGPERF("cell.pills"); [self showPills:reactionsOf(m) frames:row[@"pillFrames"] out:out]; }
}

#pragma mark - select mode (1.6.0)

// A check circle: empty (a gray ring) or ticked (blue with a white tick).
// small: on an album photo (a white ring over the picture).
+ (UIImage *)checkImage:(BOOL)on small:(BOOL)small {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%d%d%d", on, small, (int)RGThemeIndex];
    if (cache[key]) return cache[key];
    CGFloat side = small ? 20 : 22;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGRect r = CGRectMake(1, 1, side - 2, side - 2);
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:r];
    ring.lineWidth = 1.5f;
    if (on) {
        [rgb(0x3a84cf) setFill];
        [ring fill];
        if (small) { [[UIColor whiteColor] setStroke]; [ring stroke]; }
        UIBezierPath *tick = [UIBezierPath bezierPath];
        [tick moveToPoint:CGPointMake(side * 0.28f, side * 0.52f)];
        [tick addLineToPoint:CGPointMake(side * 0.44f, side * 0.68f)];
        [tick addLineToPoint:CGPointMake(side * 0.73f, side * 0.36f)];
        tick.lineWidth = 2;
        tick.lineCapStyle = kCGLineCapRound;
        tick.lineJoinStyle = kCGLineJoinRound;
        [[UIColor whiteColor] setStroke];
        [tick stroke];
    } else if (small) {
        [[UIColor colorWithWhite:0 alpha:0.25f] setFill];
        [ring fill];
        [[UIColor whiteColor] setStroke];
        [ring stroke];
    } else {
        [RGColor(0xffffff, 0x232c36) setFill];
        [ring fill];
        [RGColor(0xa9b3bd, 0x5b6672) setStroke];
        [ring stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    cache[key] = image;
    return image;
}

static NSArray *idsOfMessage(NSDictionary *m) {
    if ([m[@"ids"] isKindOfClass:[NSArray class]] && [m[@"ids"] count]) return m[@"ids"];
    return m[@"id"] ? @[m[@"id"]] : @[];
}

+ (NSArray *)selectableIds:(NSDictionary *)row {
    if (![row[@"kind"] isEqualToString:@"msg"]) return @[];
    NSDictionary *m = row[@"msg"];
    if (![m[@"id"] longLongValue] || [m[@"uid"] isKindOfClass:[NSString class]]) return @[];   // (still being sent)
    return idsOfMessage(m);
}

+ (BOOL)selectShifts:(NSDictionary *)row {
    CGFloat left = CGFLOAT_MAX;
    for (NSString *key in @[@"bubble", @"avatarFrame", @"stickerFrame"]) {
        if (row[key]) left = MIN(left, [row[key] CGRectValue].origin.x);
    }
    return left < 44;
}

- (void)showSelecting:(BOOL)on selected:(NSSet *)selected animated:(BOOL)animated {
    NSDictionary *row = self.rgRowShown;
    NSArray *ids = on ? [RGMessageCell selectableIds:row] : @[];
    BOOL can = ids.count > 0;
    self.contentView.userInteractionEnabled = !on;
    if (can && !self.rgCheck) {
        self.rgCheck = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 22, 22)];
        [self addSubview:self.rgCheck];
    }
    BOOL all = can;
    for (NSNumber *n in ids) if (![selected containsObject:n]) all = NO;
    self.rgCheck.hidden = !can;
    // (1.22.4) The whole row tinted while it's selected.
    if (all && !self.rgSelectTint) {
        self.rgSelectTint = [[UIView alloc] initWithFrame:self.bounds];
        self.rgSelectTint.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.rgSelectTint.userInteractionEnabled = NO;
        [self insertSubview:self.rgSelectTint aboveSubview:self.contentView];
    }
    if (self.rgSelectTint) {
        self.rgSelectTint.frame = self.bounds;
        self.rgSelectTint.backgroundColor = [RGColor(0x3a84cf, 0x6fb0f0) colorWithAlphaComponent:[RGTheme dark] ? 0.16f : 0.12f];
        self.rgSelectTint.hidden = !all;
    }
    if (can) {
        [self bringSubviewToFront:self.rgCheck];
        self.rgCheck.image = [RGMessageCell checkImage:all small:NO];
        CGRect around = row[@"bubble"] ? [row[@"bubble"] CGRectValue] : row[@"stickerFrame"] ? [row[@"stickerFrame"] CGRectValue] : self.contentView.bounds;
        CGFloat y = MIN(MAX(roundf(CGRectGetMidY(around) - 11), 2), MAX(self.contentView.bounds.size.height - 24, 2));
        self.rgCheck.frame = CGRectMake(8, y, 22, 22);
    }
    // Bubbles on the left move over for the circles.
    CGFloat shift = can && [RGMessageCell selectShifts:row] ? 34 : 0;
    CGRect cb = self.contentView.bounds;
    if (cb.origin.x != -shift) {
        cb.origin.x = -shift;
        if (animated) [UIView animateWithDuration:0.2 animations:^{ self.contentView.bounds = cb; }];
        else self.contentView.bounds = cb;
    }
    // An album: each photo can be picked on its own too (1.21.2: and each
    // file of a group, its check at the row's right).
    NSArray *tiles = can && ids.count > 1 ? pickableParts(row) : @[];
    BOOL fileRows = tiles.count && ![row[@"tiles"] isKindOfClass:[NSArray class]];
    if (!self.rgTileChecks) self.rgTileChecks = [NSMutableArray array];
    while (self.rgTileChecks.count < tiles.count) {
        UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 20, 20)];
        [self.contentView addSubview:v];
        [self.rgTileChecks addObject:v];
    }
    for (NSUInteger i = 0; i < self.rgTileChecks.count; i++) {
        UIImageView *v = self.rgTileChecks[i];
        NSDictionary *t = i < tiles.count ? tiles[i] : nil;
        id msg = t[@"msg"];
        v.hidden = !msg;
        if (!msg) continue;
        CGRect f = [t[@"frame"] CGRectValue];
        v.frame = fileRows ? CGRectMake(f.origin.x + 26, f.origin.y - 3, 20, 20)   // (on the preview's top-right corner)
            : CGRectMake(CGRectGetMaxX(f) - 24, f.origin.y + 4, 20, 20);
        v.image = [RGMessageCell checkImage:[selected containsObject:@([msg longLongValue])] small:YES];
        [self.contentView bringSubviewToFront:v];
    }
}

// The parts of a row that can be picked on their own: an album's photos,
// and (1.21.2) a group's files: [{ frame, msg }].
static NSArray *pickableParts(NSDictionary *row) {
    NSMutableArray *parts = [NSMutableArray array];
    if ([row[@"tiles"] isKindOfClass:[NSArray class]] && [row[@"tiles"] count] > 1) {
        for (NSDictionary *t in row[@"tiles"]) {
            id msg = [t[@"photo"] isKindOfClass:[NSDictionary class]] ? t[@"photo"][@"msg"] : nil;
            if (msg) [parts addObject:@{ @"frame": t[@"frame"], @"msg": @([msg longLongValue]) }];
        }
        return parts;
    }
    NSArray *frames = RGArrOrNil(row[@"mediaFrames"]);
    NSArray *files = RGArrOrNil(RGDict(row[@"msg"])[@"fileItems"]);
    if (frames.count < 2 || frames.count != files.count) return parts;
    for (NSUInteger k = 0; k < files.count; k++) {
        // (/media/<chat>/<msg>: the file's own message)
        long long msg = [[RGStr(RGDict(files[k])[@"url"]) lastPathComponent] longLongValue];
        if (msg) [parts addObject:@{ @"frame": frames[k], @"msg": @(msg) }];
    }
    return parts;
}

// Which album photo or grouped file (its message id) is at this point of
// the cell, or 0.
- (long long)tileMessageAt:(CGPoint)point {
    CGPoint p = [self.contentView convertPoint:point fromView:self];
    for (NSDictionary *t in pickableParts(self.rgRowShown))
        if (CGRectContainsPoint([t[@"frame"] CGRectValue], p)) return [t[@"msg"] longLongValue];
    return 0;
}

#pragma mark - service lines' names (1.10.4)

+ (NSDictionary *)serviceLinkIn:(NSDictionary *)row at:(CGPoint)point {
    NSArray *links = RGArrOrNil(row[@"links"]);
    NSString *text = row[@"text"];
    if (!links.count || !row[@"pill"] || ![text isKindOfClass:[NSString class]]) return nil;
    CGRect pill = [row[@"pill"] CGRectValue];
    if (!CGRectContainsPoint(CGRectInset(pill, -4, -4), point)) return nil;
    // Laid out as the label draws it: its box, lines centered.
    CGRect box = CGRectInset(pill, 8, 3);
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)ctString(text, dayFont()));
    CGFloat pathH = 1000;
    CGPathRef shape = CGPathCreateWithRect(CGRectMake(0, 0, box.size.width, pathH), NULL);
    CTFrameRef frame = CTFramesetterCreateFrame(setter, CFRangeMake(0, 0), shape, NULL);
    CGPathRelease(shape);
    CFRelease(setter);
    CFArrayRef lines = CTFrameGetLines(frame);
    CFIndex n = CFArrayGetCount(lines);
    NSInteger hit = NSNotFound;
    CGPoint *origins = n ? malloc(sizeof(CGPoint) * n) : NULL;
    if (n) CTFrameGetLineOrigins(frame, CFRangeMake(0, 0), origins);
    for (CFIndex i = 0; i < n && hit == NSNotFound; i++) {
        CTLineRef line = CFArrayGetValueAtIndex(lines, i);
        CGFloat ascent = 0, descent = 0;
        CGFloat w = CTLineGetTypographicBounds(line, &ascent, &descent, NULL) - CTLineGetTrailingWhitespaceWidth(line);
        CGFloat baseline = box.origin.y + (pathH - origins[i].y);
        if (point.y < baseline - ascent - 3 || point.y > baseline + descent + 3) continue;
        CGFloat x0 = box.origin.x + roundf((box.size.width - w) / 2);
        CFIndex at = CTLineGetStringIndexForPosition(line, CGPointMake(point.x - x0, 0));
        if (at > 0 && CTLineGetOffsetForStringIndex(line, at, NULL) > point.x - x0) at--;
        if (at != kCFNotFound) hit = at;
    }
    free(origins);
    CFRelease(frame);
    for (NSDictionary *link in links) {
        NSInteger o = [link[@"o"] integerValue], l = [link[@"l"] integerValue];
        if (hit != NSNotFound && hit >= o && hit < o + l) return link;
    }
    return links.count == 1 ? links[0] : nil;
}

#pragma mark - reactions (0.9.8)

+ (UIImage *)pillImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(kPillH, kPillH), NO, 0);
    [color setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, kPillH, kPillH));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:kPillH / 2 topCapHeight:kPillH / 2]; // (no tiling: see RGFormat.h)
}

// The website's colors: blue in others' bubbles, green in ours, filled
// when it's ours. Kept per theme.
+ (UIImage *)pillFor:(BOOL)out chosen:(BOOL)chosen {
    static NSMutableDictionary *made;
    if (!made) made = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%d%d%d%@", (int)RGThemeIndex, out, chosen, [RGAppearance ident]];
    UIImage *have = made[key];
    if (have) return have;
    UIColor *c = chosen ? RGSide(out, RGRoleAccent, 0x5fa958, 0x3a84cf, 0x4a9ae4, 0x3a84cf)
                        : RGSide(out, RGRolePill, 0xcdeeb6, 0x2f4a2b, 0xe1edf9, 0x26394d);
    have = [self pillImage:c];
    made[key] = have;
    return have;
}

static const NSInteger kPillIconTag = 90007, kPillCountTag = 90008, kPillFaceTag = 90010;   // (faces: +0, +1, +2)

- (void)showPills:(NSArray *)reacts frames:(NSArray *)frames out:(BOOL)out {
    while (self.rgPills.count < reacts.count) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.adjustsImageWhenHighlighted = NO;
        UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(6, 3, 18, 18)];
        // (Tags far from the pill's own: its tag is its index, and
        // viewWithTag: checks the view itself first, so the 8th pill found
        // itself as its icon and crashed, 1.4.2.)
        icon.tag = kPillIconTag;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        [b addSubview:icon];
        UILabel *count = [self label:pillCountFont()];
        count.tag = kPillCountTag;
        [b addSubview:count];
        for (NSInteger k = 0; k < 3; k++) {
            UIImageView *face = [[UIImageView alloc] initWithFrame:CGRectMake(0, (kPillH - kFace) / 2, kFace, kFace)];
            face.tag = kPillFaceTag + k;
            face.hidden = YES;
            [b addSubview:face];
        }
        [b addTarget:self action:@selector(pillTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:b];
        [self.rgPills addObject:b];
    }
    for (NSUInteger i = 0; i < reacts.count && i < frames.count; i++) {
        NSDictionary *r = reacts[i];
        UIButton *b = self.rgPills[i];
        [self.contentView bringSubviewToFront:b];
        b.hidden = NO;
        b.frame = [frames[i] CGRectValue];
        b.tag = i;
        BOOL chosen = [r[@"chosen"] boolValue];
        BOOL other = [r[@"other"] isKindOfClass:[NSString class]];
        [b setBackgroundImage:[RGMessageCell pillFor:out chosen:chosen] forState:UIControlStateNormal];
        UIImageView *icon = (UIImageView *)[b viewWithTag:kPillIconTag];
        UILabel *count = (UILabel *)[b viewWithTag:kPillCountTag];
        CGFloat x = 6;
        icon.image = nil;
        icon.hidden = other;
        if (other) {
            count.font = pillOtherFont();
            count.text = [NSString stringWithFormat:@"%@ %@", r[@"other"], pillCount(r)];
            count.textColor = RGColor(0x6d7680, 0x8b96a2);
        } else {
            count.font = pillCountFont();
            count.text = pillCount(r);
            count.textColor = chosen ? [UIColor whiteColor] : RGSide(out, RGRoleAccent, 0x3d8b37, 0xa6dc9b, 0x2a74c4, 0x8fc1f2);
            x += 18 + 4;
            NSString *url = RGStrOrNil(r[@"pic"]);
            __weak UIImageView *weakIcon = icon;
            NSDictionary *mine = self.rgMessage;
            [RGImages full:url done:^(UIImage *image) {
                UIImageView *v = weakIcon;
                if (v && image && self.rgMessage == mine) v.image = image;
            }];
        }
        count.frame = CGRectMake(x, 0, b.bounds.size.width - x - 4, kPillH);
        // (1.11.0) The faces of who left it, instead of the count.
        NSArray *faces = other ? nil : pillFaces(r);
        count.hidden = faces != nil;
        for (NSInteger k = 0; k < 3; k++) {
            UIImageView *face = (UIImageView *)[b viewWithTag:kPillFaceTag + k];
            face.hidden = k >= (NSInteger)faces.count;
            if (face.hidden) continue;
            NSDictionary *f = faces[k];
            face.frame = CGRectMake(x + k * kFaceStep, (kPillH - kFace) / 2, kFace, kFace);
            NSString *name = RGStr(f[@"name"]);
            NSString *url = RGStr(f[@"photo"]);
            UIImage *pic = url.length ? [RGImages cachedCircle:url side:kFace] : nil;
            face.image = pic ?: [RGFormat avatarForTitle:name colorId:[f[@"color"] integerValue] chatId:[f[@"id"] longLongValue] saved:NO side:kFace];
            if (url.length && !pic) {
                __weak UIImageView *weakFace = face;
                NSDictionary *mine = self.rgMessage;
                [RGImages circle:url side:kFace done:^(UIImage *image) {
                    if (image && self.rgMessage == mine) weakFace.image = image;
                }];
            }
        }
        // (The first on top, as Telegram stacks them.)
        for (NSInteger k = (NSInteger)faces.count - 1; k >= 0; k--) [b bringSubviewToFront:[b viewWithTag:kPillFaceTag + k]];
        b.userInteractionEnabled = !other;
    }
}

// 1.12.0: the link preview under the text.
- (void)showLink:(NSDictionary *)row {
    NSDictionary *m = row[@"msg"];
    NSDictionary *link = row[@"linkFrame"] ? linkOf(m) : nil;
    if (!link) { self.rgLink.hidden = YES; return; }
    if (!self.rgLink) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b addTarget:self action:@selector(linkTapped) forControlEvents:UIControlEventTouchUpInside];
        self.rgLinkBar = [[UIView alloc] init];
        self.rgLinkBar.userInteractionEnabled = NO;
        [b addSubview:self.rgLinkBar];
        self.rgLinkText = [[RGTextView alloc] initWithFrame:CGRectZero];
        self.rgLinkText.userInteractionEnabled = NO;
        [b addSubview:self.rgLinkText];
        self.rgLinkPic = [[UIImageView alloc] init];
        self.rgLinkPic.userInteractionEnabled = NO;
        [b addSubview:self.rgLinkPic];
        [self.contentView insertSubview:b aboveSubview:self.rgText];
        self.rgLink = b;
    }
    BOOL out = [m[@"out"] boolValue];
    CGRect f = [row[@"linkFrame"] CGRectValue];
    self.rgLink.frame = f;
    self.rgLink.hidden = NO;
    self.rgLinkBar.frame = CGRectMake(0, 0, 2, f.size.height);
    self.rgLinkBar.backgroundColor = RGSide(out, RGRoleAccent, 0x5aa64b, 0x8fc58a, 0x3a84cf, 0x6aa9e9);
    BOOL thumb = [row[@"linkThumb"] boolValue];
    CGFloat textH = [row[@"linkTextH"] floatValue], bigH = [row[@"linkBigH"] floatValue];
    CGFloat wordsW = f.size.width - 10 - (thumb ? kLinkThumb + 8 : 0);
    self.rgLinkText.hidden = textH <= 0;
    if (textH > 0) {
        self.rgLinkText.frame = CGRectMake(10, 0, wordsW, textH);
        UIColor *back = RGSide(out, RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36);
        [RGMessageCell setBack:back of:self.rgLinkText];
        [self.rgLinkText setText:row[@"linkRich"] layout:row[@"linkLayout"]];
    }
    NSDictionary *lp = linkPhotoOf(link);
    self.rgLinkPic.hidden = !lp;
    if (!lp) return;
    CGRect pf = thumb ? CGRectMake(f.size.width - kLinkThumb, 0, kLinkThumb, kLinkThumb)
                      : CGRectMake(10, f.size.height - bigH, f.size.width - 10, bigH);
    self.rgLinkPic.frame = pf;
    NSString *src = lp[@"src"];
    CGFloat r = thumb ? 4 : 5;
    UIEdgeInsets corners = UIEdgeInsetsMake(r, r, r, r);
    UIImage *have = [RGImages cachedPhoto:src size:pf.size corners:corners];
    self.rgLinkPic.image = have;
    self.rgLinkPic.backgroundColor = have ? [UIColor clearColor] : RGColor(0xdfe4ea, 0x2a323c);
    if (!have) {
        __weak RGMessageCell *weakSelf = self;
        NSDictionary *mine = m;
        [RGImages photo:src size:pf.size corners:corners done:^(UIImage *image) {
            RGMessageCell *me = weakSelf;
            if (me && image && me.rgMessage == mine) { me.rgLinkPic.image = image; me.rgLinkPic.backgroundColor = [UIColor clearColor]; }
        }];
    }
}

- (void)linkTapped {
    NSDictionary *link = linkOf(self.rgMessage);
    if (link) [self.rgDelegate messageCell:self openLink:@"url" value:link[@"url"]];
}

// 1.12.0: the rows of a group's other files, made as needed.
- (RGMediaRow *)moreRow:(NSUInteger)k {
    if (!self.rgMoreRows) self.rgMoreRows = [NSMutableArray array];
    while (self.rgMoreRows.count <= k) {
        RGMediaRow *r = [[RGMediaRow alloc] initWithFrame:CGRectZero];
        __weak RGMessageCell *weakCell = self;
        r.onOpen = ^(NSDictionary *media, NSString *file) {
            RGMessageCell *me = weakCell;
            if (me) [me.rgDelegate messageCell:me play:media file:file];
        };
        [self.contentView insertSubview:r aboveSubview:self.rgMediaRow];
        [self.rgMoreRows addObject:r];
    }
    return self.rgMoreRows[k];
}

// 1.11.0: the chat's hold over a reaction pill: who reacted (YES = taken).
- (BOOL)holdPillAt:(CGPoint)point {
    if (![self.rgMessage[@"whoReacted"] boolValue]) return NO;
    for (UIButton *b in self.rgPills) {
        if (b.hidden || !CGRectContainsPoint(CGRectInset(b.frame, -4, -4), [self.contentView convertPoint:point fromView:self])) continue;
        if ([self.rgDelegate respondsToSelector:@selector(messageCellReactors:)]) [self.rgDelegate messageCellReactors:self];
        return YES;
    }
    return NO;
}

- (void)pillTapped:(UIButton *)b {
    NSArray *reacts = reactionsOf(self.rgMessage);
    if (b.tag >= (NSInteger)reacts.count) return;
    NSDictionary *r = reacts[b.tag];
    if (![r[@"emoji"] isKindOfClass:[NSString class]]) return;
    long long mid = [self.rgMessage[@"reactId"] longLongValue] ?: [self.rgMessage[@"id"] longLongValue];
    if (mid) [self.rgDelegate messageCell:self react:r[@"emoji"] message:mid on:![r[@"chosen"] boolValue]];
}

// The original sender's info: the same opening as a sender's.
- (void)fwdTapped {
    NSDictionary *m = self.rgMessage;
    if (![m[@"fwdId"] longLongValue]) return;
    [self.rgDelegate messageCell:self openSender:@{ @"senderId": m[@"fwdId"], @"senderChat": @([m[@"fwdChat"] boolValue]),
                                                    @"sender": m[@"fwd"] ?: @"" }];
}

- (void)senderTapped {
    if (self.rgMessage) [self.rgDelegate messageCell:self openSender:self.rgMessage];
}

#pragma mark - photos

- (void)showTiles:(NSArray *)tiles around:(UIColor *)around {
    while (self.rgTiles.count < tiles.count) {
        RGPhotoTile *tile = [[RGPhotoTile alloc] initWithFrame:CGRectZero];
        __weak RGMessageCell *weakSelf = self;
        tile.onOpen = ^(RGPhotoTile *t) {
            RGMessageCell *me = weakSelf;
            if (me) [me.rgDelegate messageCell:me openPhoto:t.photo image:t.image];
        };
        tile.onPlay = ^(RGPhotoTile *t, NSDictionary *media, NSString *file) {
            RGMessageCell *me = weakSelf;
            if (me) [me.rgDelegate messageCell:me play:media file:file];
        };
        // Above the bubble, under the time and its pill.
        [self.contentView insertSubview:tile aboveSubview:self.rgTail];
        [self.rgTiles addObject:tile];
    }
    for (NSUInteger i = 0; i < tiles.count; i++) {
        NSDictionary *t = tiles[i];
        RGPhotoTile *tile = self.rgTiles[i];
        tile.hidden = NO;
        tile.aroundColor = around;
        tile.backColor = around == RGChatBackground() ? nil : RGChatBackground();
        [tile showPhoto:t[@"photo"] frame:[t[@"frame"] CGRectValue] corners:[t[@"corners"] UIEdgeInsetsValue]];
    }
}

// The website's comment icon (viewBox 16: M2.5 3.5h11v7h-6l-3 2.5v-2.5h-2z), 15 pt.
+ (UIImage *)commentIcon:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(15, 15), NO, 0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), 15.0f / 16, 15.0f / 16);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(2.5, 3.5)];
    [p addLineToPoint:CGPointMake(13.5, 3.5)];
    [p addLineToPoint:CGPointMake(13.5, 10.5)];
    [p addLineToPoint:CGPointMake(7.5, 10.5)];
    [p addLineToPoint:CGPointMake(4.5, 13)];
    [p addLineToPoint:CGPointMake(4.5, 10.5)];
    [p addLineToPoint:CGPointMake(2.5, 10.5)];
    [p closePath];
    p.lineWidth = 1.5;
    p.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The website's .chevron-right: an 8 pt corner, 2 pt thick, turned 45°.
+ (UIImage *)chevron:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(9, 14), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(1.5, 1.5)];
    [p addLineToPoint:CGPointMake(7, 7)];
    [p addLineToPoint:CGPointMake(1.5, 12.5)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapSquare;
    [color setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)commentsTapped {
    if (self.rgCommentsId) [self.rgDelegate messageCell:self openComments:self.rgCommentsId];
}

- (void)quoteTapped {
    if (self.rgQuoteId) { [self.rgDelegate messageCell:self jumpTo:self.rgQuoteId]; return; }
    NSDictionary *reply = replyOf(self.rgMessage);
    if ((([reply[@"chat"] longLongValue] && [reply[@"msg"] longLongValue]) || [reply[@"away"] isKindOfClass:[NSString class]])
        && [self.rgDelegate respondsToSelector:@selector(messageCell:openReply:)])
        [self.rgDelegate messageCell:self openReply:reply];
}

// A live location's line and ring (1.15.0), kept current while shown.
- (void)showLive:(NSDictionary *)row {
    BOOL live = row[@"liveFrame"] != nil;
    self.rgLiveLine.hidden = self.rgLiveRing.hidden = !live;
    if (!live) { [self.rgLiveTimer invalidate]; self.rgLiveTimer = nil; return; }
    BOOL out = [row[@"msg"][@"out"] boolValue];
    self.rgLiveLine.frame = [row[@"liveFrame"] CGRectValue];
    self.rgLiveLine.textColor = RGSide(out, RGRoleMeta, 0x5aa64b, 0x8fc58a, 0x8a96a3, 0x8b96a2);
    [RGMessageCell setBack:RGSide(out, RGRoleFill, 0xe3fbcd, 0x2c4a33, 0xffffff, 0x232c36) of:self.rgLiveLine];
    self.rgLiveRing.frame = [row[@"ringFrame"] CGRectValue];
    self.rgLiveRing.color = RGSide(out, RGRoleAccent, 0x4fae4e, 0x8fc58a, 0x3a84cf, 0x6fb0f0);
    [self tickLive];
    if (!self.rgLiveTimer && self.window) [self startLiveTimer];
}

- (void)startLiveTimer {
    [self.rgLiveTimer invalidate];
    self.rgLiveTimer = [NSTimer timerWithTimeInterval:10 target:self selector:@selector(tickLive) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.rgLiveTimer forMode:NSRunLoopCommonModes];
}

// (The timer holds the cell: only while it's on screen.)
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) { [self.rgLiveTimer invalidate]; self.rgLiveTimer = nil; }
    else if (!self.rgLiveRing.hidden && !self.rgLiveTimer) [self startLiveTimer];
}

- (void)tickLive {
    NSDictionary *map = nil;
    for (NSDictionary *t in (RGArr(self.rgRowShown[@"tiles"])))
        if ([t[@"photo"][@"map"] isKindOfClass:[NSDictionary class]]) map = t[@"photo"][@"map"];
    if (!map || self.rgLiveRing.hidden) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSTimeInterval updated = [map[@"updated"] doubleValue], until = [map[@"until"] doubleValue];
    // Telegram's words: just now, N minutes ago, then the time (and day).
    NSTimeInterval ago = MAX(0, now - updated);
    NSString *line;
    if (ago < 60) line = RGL(@"updated just now");
    else if (ago < 3600) line = RGPlural((long)(ago / 60), @"updated %ld minute ago", @"updated %ld minutes ago");
    else {
        static NSDateFormatter *today, *other;
        if (!today) {
            today = [[NSDateFormatter alloc] init];
            other = [[NSDateFormatter alloc] init];
        }
        today.locale = other.locale = [RGLang locale];
        today.timeStyle = NSDateFormatterShortStyle; today.dateStyle = NSDateFormatterNoStyle;
        other.timeStyle = NSDateFormatterShortStyle; other.dateStyle = NSDateFormatterShortStyle;
        NSDate *d = [NSDate dateWithTimeIntervalSince1970:updated];
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSUInteger units = NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit;
        BOOL sameDay = [[cal components:units fromDate:d] isEqual:[cal components:units fromDate:[NSDate date]]];
        line = [NSString stringWithFormat:RGL(@"updated at %@"), [(sameDay ? today : other) stringFromDate:d]];
    }
    self.rgLiveLine.text = line;
    double left = until > 0 ? MAX(0, until - now) : 0, period = until > 0 ? [map[@"period"] doubleValue] : 0;
    self.rgLiveRing.hidden = until > 0 && left <= 0;   // (ended: the next answer shows it as a place)
    if (self.rgLiveRing.left != left || self.rgLiveRing.period != period) {
        self.rgLiveRing.left = left;
        self.rgLiveRing.period = period;
        [self.rgLiveRing setNeedsDisplay];
    }
}

// A reply's photo in its quote (1.15.0): the minithumbnail, then the
// smallest size.
- (void)showQuoteThumb:(NSDictionary *)thumb {
    self.rgQuoteThumb.hidden = !thumb;
    self.rgQuoteThumbURL = nil;
    if (!thumb) { self.rgQuoteThumb.image = nil; return; }
    CGFloat r = [thumb[@"round"] boolValue] ? 15 : 3;
    UIEdgeInsets corners = UIEdgeInsetsMake(r, r, r, r);
    CGSize size = CGSizeMake(30, 30);
    NSString *src = [thumb[@"src"] isKindOfClass:[NSString class]] && ![thumb[@"spoiler"] boolValue] ? thumb[@"src"] : @"";
    UIImage *pic = src.length ? [RGImages cachedPhoto:src size:size corners:corners] : nil;
    NSString *mini = RGStr(thumb[@"mini"]);
    self.rgQuoteThumb.image = pic ?: mini.length ? [RGImages mini:mini size:size corners:corners] : nil;
    if (pic || !src.length) return;
    self.rgQuoteThumbURL = src;
    __weak RGMessageCell *weakSelf = self;
    [RGImages photo:src size:size corners:corners done:^(UIImage *image) {
        RGMessageCell *me = weakSelf;
        if (image && me && [me.rgQuoteThumbURL isEqualToString:src]) me.rgQuoteThumb.image = image;
    }];
}

// The row lights up blue and fades (after jumping to it), like the website.
- (void)flash {
    self.rgFlash.frame = self.contentView.bounds;
    self.rgFlash.alpha = 1;
    // (1.8.0) A playing circle's corners are painted over the highlight.
    for (RGPhotoTile *t in self.rgTiles) if (!t.hidden) [t flash:self.rgFlash.backgroundColor delay:0.4 duration:1.4];
    [UIView animateWithDuration:1.4 delay:0.4 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self.rgFlash.alpha = 0;
    } completion:nil];
}

// (1.15.0) One photo of an album lights up (a reply to it was jumped
// from); NO: not one of this row's tiles (the whole row flashes then).
- (BOOL)flashTile:(long long)messageId {
    NSDictionary *row = self.rgRowShown;
    if (![row[@"tiles"] isKindOfClass:[NSArray class]] || [row[@"tiles"] count] < 2) return NO;
    if ([self.rgMessage[@"headId"] longLongValue] == messageId) return NO;   // (the album itself)
    for (NSDictionary *t in row[@"tiles"]) {
        if (![t[@"photo"] isKindOfClass:[NSDictionary class]] || [t[@"photo"][@"msg"] longLongValue] != messageId) continue;
        UIView *light = [[UIView alloc] initWithFrame:[t[@"frame"] CGRectValue]];
        light.backgroundColor = [UIColor colorWithRed:58 / 255.0 green:132 / 255.0 blue:207 / 255.0 alpha:0.45];
        light.userInteractionEnabled = NO;
        [self.contentView addSubview:light];
        [UIView animateWithDuration:1.4 delay:0.6 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            light.alpha = 0;
        } completion:^(BOOL done) { [light removeFromSuperview]; }];
        return YES;
    }
    return NO;
}

- (CGRect)flashQuote:(NSString *)quote at:(NSInteger)position {
    [self flash];
    NSString *s = self.rgText.text.string;
    if (!quote.length || !s.length) return CGRectNull;
    NSRange r = NSMakeRange(NSNotFound, 0);
    if (position >= 0 && position + quote.length <= s.length && [[s substringWithRange:NSMakeRange(position, quote.length)] isEqualToString:quote])
        r = NSMakeRange(position, quote.length);
    else r = [s rangeOfString:quote];
    if (r.location == NSNotFound) return CGRectNull;
    [self.rgText mark:r];
    CGRect box = [self.rgText rectOf:r];
    return CGRectIsNull(box) ? box : [self.rgText convertRect:box toView:self];
}

- (NSDictionary *)replyQuote {
    NSDictionary *r = RGDict(self.rgMessage[@"reply"]);
    if (![r[@"quoteText"] isKindOfClass:[NSString class]] || ![r[@"quoteText"] length]) return nil;
    return @{ @"text": r[@"quoteText"], @"pos": r[@"quotePos"] ?: @0 };
}

- (UIView *)rgBubbleView { return self.rgBubble.hidden && !self.rgSticker.hidden ? self.rgSticker : self.rgBubble; }

- (void)textView:(RGTextView *)view openLink:(NSString *)kind value:(NSString *)value {
    [self.rgDelegate messageCell:self openLink:kind value:value];
}

@end
