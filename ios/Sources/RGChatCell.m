#import "RGLang.h"
#import "RGPerf.h"
#import "RGJSON.h"
#import "RGChatCell.h"
#import "RGTheme.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGRichLabel.h"
#import "RGTextView.h"

@interface RGChatCell ()
@property (nonatomic, strong) UIImageView *rgAvatar;
@property (nonatomic, copy) NSString *rgAvatarURL;
@property (nonatomic, strong) UIImageView *rgOnlineDot;
@property (nonatomic, strong) RGRichLabel *rgTitle;   // (1.6.2: emoji as pictures)
@property (nonatomic, strong) UILabel *rgTime;
@property (nonatomic, strong) UIImageView *rgTicks;
@property (nonatomic, strong) RGRichLabel *rgPreview;
@property (nonatomic, strong) UIImageView *rgThumb;   // a photo / video's picture before the preview (0.3.3)
@property (nonatomic, copy) NSString *rgThumbURL;
@property (nonatomic, strong) UIImageView *rgThumbPlay;   // 1.8.0: a video message's play mark
@property (nonatomic, strong) UIButton *rgBadge;
@property (nonatomic, strong) UIButton *rgMention;
@property (nonatomic, strong) UIButton *rgHeart;      // new reactions (0.7.5)
@property (nonatomic, assign) BOOL rgNoAvatar;        // a topic row (0.7.5)
@property (nonatomic, assign) BOOL rgCompact;         // 1.13.2: a search row (Telegram's look)
@property (nonatomic, strong) UIImageView *rgMute;   // after the name of a muted chat
@property (nonatomic, strong) UIImageView *rgPin;    // pinned, nothing unread
@property (nonatomic, assign) BOOL rgClear;          // labels see-through (row blue)
@end

static UIColor *gray(CGFloat v) { return [UIColor colorWithWhite:v alpha:1]; }
static UIColor *rowColor(void) { return RGColor(0xffffff, 0x1b2128); }   // (0.6.2: and dark)


// The API's emoji ranges moved by `by` (text put before them).
static NSArray *shifted(NSArray *ranges, NSUInteger by) {
    if (![ranges isKindOfClass:[NSArray class]]) return @[];
    if (!by) return ranges;
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:ranges.count];
    for (NSArray *e in ranges) {
        if (![e isKindOfClass:[NSArray class]] || e.count < 4) continue;
        NSMutableArray *m = [e mutableCopy];
        m[0] = @([e[0] unsignedIntegerValue] + by);
        [out addObject:m];
    }
    return out;
}

// 1.10.4: the server's emoji ranges, or (a row without them: kept from
// before, a waiting message, or none found there) the app's own search.
static NSArray *rangesFor(id given, NSString *text) {
    if ([given isKindOfClass:[NSArray class]] && [given count]) return given;
    return [text isKindOfClass:[NSString class]] ? [RGTextView emojiIn:text] : @[];
}

// 1.20.3: a preview's formatting ({ t, o, l }, the server's) as spans of
// plain:...: fonts for bold / italic / code (combined per character),
// underline, strike and spoiler; offsets moved by `by`.
static NSArray *formatSpans(id given, NSUInteger length, NSUInteger by) {
    if (![given isKindOfClass:[NSArray class]] || ![given count] || !length) return @[];
    NSMutableArray *out = [NSMutableArray array];
    unsigned char *flags = calloc(length, 1);
    for (NSDictionary *e in given) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        NSString *t = RGStr(e[@"t"]);
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (o < 0 || l <= 0 || o >= (NSInteger)length) continue;
        l = MIN(l, (NSInteger)length - o);
        unsigned char f = [t isEqual:@"bold"] ? 1 : [t isEqual:@"italic"] ? 2 : [t isEqual:@"code"] ? 4 : 0;
        if (f) { for (NSInteger i = o; i < o + l; i++) flags[i] |= f; continue; }
        NSString *kind = [t isEqual:@"underline"] ? @"rg:underline" : [t isEqual:@"strike"] ? @"rg:strike" : [t isEqual:@"spoiler"] ? @"rg:spoiler" : nil;
        if (kind) [out addObject:@[@(o + by), @(l), kind]];
    }
    for (NSUInteger i = 0; i < length; ) {
        NSUInteger j = i + 1;
        while (j < length && flags[j] == flags[i]) j++;
        unsigned char f = flags[i];
        NSString *font = (f & 4) ? ((f & 1) ? @"Courier-Bold" : @"Courier") : (f & 3) == 3 ? @"Helvetica-BoldOblique" : (f & 1) ? @"Helvetica-Bold" : (f & 2) ? @"Helvetica-Oblique" : nil;
        if (font) [out insertObject:@[@(i + by), @(j - i), font] atIndex:0];
        i = j;
    }
    free(flags);
    return out;
}

@implementation RGChatCell

+ (UIImage *)clockImage {
    static UIImage *made[RGThemeSlots];
    NSUInteger i = RGThemeIndex;
    if (made[i]) return made[i];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 12), NO, 0);
    UIColor *color = RGColor(0x8e8e93, 0x8b96a2);
    [color setStroke];
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 10, 10)];
    ring.lineWidth = 1.2f;
    [ring stroke];
    UIBezierPath *hands = [UIBezierPath bezierPath];
    [hands moveToPoint:CGPointMake(6, 3.2f)];
    [hands addLineToPoint:CGPointMake(6, 6)];
    [hands addLineToPoint:CGPointMake(8, 7.2f)];
    hands.lineWidth = 1.2f;
    hands.lineCapStyle = kCGLineCapRound;
    [hands stroke];
    made[i] = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return made[i];
}

+ (UIImage *)failedImage {
    static UIImage *made;
    if (made) return made;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(14, 14), NO, 0);
    [[UIColor colorWithRed:0.86 green:0.24 blue:0.24 alpha:1] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 14, 14)] fill];
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6, 2.5f, 2, 6) cornerRadius:1] fill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6, 9.8f, 2, 2)] fill];
    made = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return made;
}

// (1.8.0) A small white play triangle, softly shadowed, for the middle of
// a video message's round picture, like Telegram's list.
+ (UIImage *)playMark {
    static UIImage *mark;
    if (mark) return mark;
    CGSize size = CGSizeMake(10, 10);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetShadowWithColor(c, CGSizeZero, 1.5f, [UIColor colorWithWhite:0 alpha:0.6f].CGColor);
    UIBezierPath *t = [UIBezierPath bezierPath];
    [t moveToPoint:CGPointMake(3.2f, 2)];
    [t addLineToPoint:CGPointMake(8.2f, 5)];
    [t addLineToPoint:CGPointMake(3.2f, 8)];
    [t closePath];
    [[UIColor whiteColor] setFill];
    [t fill];
    mark = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return mark;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        UIView *c = self.contentView;
        UIView *back = [[UIView alloc] init];
        back.backgroundColor = rowColor();
        self.backgroundView = back;
        _rgAvatar = [[UIImageView alloc] initWithFrame:CGRectMake(8, 9, 54, 54)];
        // A picture (0.7.5): a highlighted row clears its views' background
        // colors, which made the dot vanish for a moment on a tap.
        _rgOnlineDot = [[UIImageView alloc] initWithImage:[RGChatCell onlineDot]];
        _rgOnlineDot.frame = CGRectMake(48, 48, 14, 14);
        _rgTitle = [self rich];
        _rgTitle.lineHeight = 20;
        _rgTitle.ascent = 15;
        _rgTime = [self label:[UIFont systemFontOfSize:14] color:RGColor(0x8c8c8c, 0x8b96a2)];
        _rgTime.textAlignment = NSTextAlignmentRight;
        _rgTicks = [[UIImageView alloc] init];
        _rgPreview = [self rich];
        _rgPreview.lines = 2;
        _rgPreview.singleLineOffset = 4;   // (1.6.3: one line, a little lower)
        _rgPreview.lineHeight = 18;
        _rgPreview.ascent = 13;
        _rgBadge = [self pill];

        // ♥ (0.7.5): new reactions to ours, a red badge with a white heart.
        _rgHeart = [self pill];
        [_rgHeart setBackgroundImage:[RGFormat badgeImageWithColor:[RGFormat hex:0xe64d4d]] forState:UIControlStateNormal];
        [_rgHeart setImage:[RGChatCell heartImage] forState:UIControlStateNormal];
        _rgHeart.contentEdgeInsets = UIEdgeInsetsZero;   // (a 20 pt circle: the pill's sides squeezed it)
        _rgMention = [self pill];
        _rgMention.contentEdgeInsets = UIEdgeInsetsMake(1.5, 1, 0, 0);   // (no sides: room for the "@")
        _rgMention.titleLabel.font = [UIFont boldSystemFontOfSize:13];
        [_rgMention setTitle:@"@" forState:UIControlStateNormal];
        [_rgMention setBackgroundImage:[RGFormat badgeImageWithColor:[UIColor colorWithRed:0.24 green:0.56 blue:0.90 alpha:1]] forState:UIControlStateNormal];
        _rgMute = [[UIImageView alloc] initWithImage:[RGFormat icon:@"mute" side:14 color:gray(0.62)]];
        _rgPin = [[UIImageView alloc] initWithImage:[RGFormat icon:@"pin" side:16 color:gray(0.62)]];
        [c addSubview:_rgMute];
        [c addSubview:_rgPin];
        _rgThumb = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 18, 18)];
        _rgThumbPlay = [[UIImageView alloc] initWithImage:[RGChatCell playMark]];
        _rgThumbPlay.center = CGPointMake(9, 9);
        _rgThumbPlay.hidden = YES;
        [_rgThumb addSubview:_rgThumbPlay];
        for (UIView *v in @[_rgAvatar, _rgOnlineDot, _rgTitle, _rgTime, _rgTicks, _rgPreview, _rgThumb, _rgBadge, _rgMention, _rgHeart]) [c addSubview:v];
    }
    return self;
}

- (UILabel *)label:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = font;
    l.textColor = color;
    l.backgroundColor = rowColor(); // opaque: cheaper to scroll
    l.highlightedTextColor = [UIColor whiteColor];
    return l;
}

- (RGRichLabel *)rich {
    RGRichLabel *l = [[RGRichLabel alloc] initWithFrame:CGRectZero];
    l.backgroundColor = rowColor();
    return l;
}

- (UIButton *)pill {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.userInteractionEnabled = NO;
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    // (0.7.5: the text sat a little high: 1 down. 0.8.1: not half a point
    // right after all; a quarter would be half a pixel, drawn blurry.)
    b.contentEdgeInsets = UIEdgeInsetsMake(1, 6, 0, 6);
    return b;
}

// Labels are opaque white (cheaper to scroll) and clear while the row is
// blue. A tap turns the highlight off before it selects the row, and
// deselecting fades the blue out, so going back to white waits: else the
// labels flash as white boxes on the blue.
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    [self updateLabels];
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
    [self updateLabels];
}

- (void)updateLabels {
    // (Only when it changes: rows are set unselected on every reuse.)
    BOOL blue = self.highlighted || self.selected;
    if (blue == self.rgClear && !blue) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(opaqueLabels) object:nil];
    if (blue) {
        self.rgClear = YES;
        self.rgTime.backgroundColor = [UIColor clearColor];
        for (RGRichLabel *l in @[self.rgTitle, self.rgPreview]) { l.highlighted = YES; l.backgroundColor = [UIColor clearColor]; }
    } else {
        [self performSelector:@selector(opaqueLabels) withObject:nil afterDelay:0.5];
    }
}

- (void)opaqueLabels {
    if (self.highlighted || self.selected) return;
    self.rgClear = NO;
    self.rgTime.backgroundColor = rowColor();
    for (RGRichLabel *l in @[self.rgTitle, self.rgPreview]) { l.highlighted = NO; l.backgroundColor = rowColor(); }
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)showChat:(NSDictionary *)chat {
    RGPERF("list.cellShow");
    long long chatId = [chat[@"id"] longLongValue];
    NSString *title = chat[@"title"];
    if (![title isKindOfClass:[NSString class]]) title = @"";
    NSInteger colorId = [chat[@"color"] isKindOfClass:[NSNumber class]] ? [chat[@"color"] integerValue] : -1;
    // Letters, then the chat's photo over them once it's here (0.3.0).
    NSString *url = RGStrOrNil(chat[@"photo"]);
    self.rgAvatarURL = url;
    UIImage *pic = [RGImages cachedCircle:url side:54];
    // (0.7.5: a row may bring its own picture: Archived Chats, topics.)
    UIImage *icon = [chat[@"icon"] isKindOfClass:[UIImage class]] ? chat[@"icon"] : nil;
    if ([chat[@"replies"] boolValue]) [RGFormat noteRepliesChat:chatId];
    self.rgAvatar.image = icon ?: pic ?: [RGFormat avatarForTitle:title colorId:colorId chatId:chatId saved:[chat[@"saved"] boolValue] side:54];
    if (url.length && !pic) {
        __weak RGChatCell *weakSelf = self;
        [RGImages circle:url side:54 done:^(UIImage *image) {
            RGChatCell *me = weakSelf;
            if (image && me && [me.rgAvatarURL isEqualToString:url]) me.rgAvatar.image = image;
        }];
    }
    self.rgOnlineDot.hidden = ![chat[@"online"] boolValue];

    NSDictionary *emoji = RGDict(chat[@"emoji"]);
    self.rgTitle.text = [RGTextView plain:title emoji:rangesFor(emoji[@"title"], title) font:@"Helvetica-Bold" size:16 color:RGColor(0x000000, 0xe8eaed) spans:nil];
    self.rgTime.text = [RGFormat listTime:[chat[@"date"] doubleValue]];
    static UIImage *one, *two;
    if (!one) {
        UIColor *green = [UIColor colorWithRed:0x47 / 255.0 green:0xb0 / 255.0 blue:0x4b / 255.0 alpha:1];
        one = [RGFormat ticksImage:NO color:green];
        two = [RGFormat ticksImage:YES color:green];
    }
    self.rgTicks.image = [chat[@"out"] boolValue] ? ([chat[@"read"] boolValue] ? two : one) : nil;
    // Waiting to be sent (1.3.1): a clock, or a red "!" when refused.
    if ([chat[@"queued"] isEqual:@"sending"]) self.rgTicks.image = [RGChatCell clockImage];
    else if ([chat[@"queued"] isEqual:@"failed"]) self.rgTicks.image = [RGChatCell failedImage];

    // Preview: "Draft: ..." in red, else "Who: text".
    NSString *draft = RGStrOrNil(chat[@"draft"]);
    NSString *who = RGStr(chat[@"who"]);
    NSString *text = RGStr(chat[@"preview"]);
    // A photo or video: its 18 pt picture first (the minithumbnail, then
    // the smallest size), and the text starts after it (spaces as wide as
    // the picture: highlighted rows keep working, unlike attributed text).
    // A forum's last message's topic (1.4.3): its own first line, so the
    // message gets one line (and no picture: it would sit on the topic's).
    NSString *topic = !draft && [chat[@"topic"] isKindOfClass:[NSString class]] && [chat[@"topic"] length] ? chat[@"topic"] : nil;
    NSDictionary *thumb = !draft && !topic && [chat[@"thumb"] isKindOfClass:[NSDictionary class]] ? chat[@"thumb"] : nil;
    self.rgThumb.hidden = !thumb;
    self.rgThumbURL = nil;
    if (thumb) {
        // (1.7.2: a video message's is round.)
        CGFloat r = [thumb[@"round"] boolValue] ? 9 : 3;
        self.rgThumbPlay.hidden = ![thumb[@"round"] boolValue];
        UIEdgeInsets corners = UIEdgeInsetsMake(r, r, r, r);
        CGSize size = CGSizeMake(18, 18);
        NSString *src = RGStr(thumb[@"src"]);
        UIImage *pic = [RGImages cachedPhoto:src size:size corners:corners];
        self.rgThumb.image = pic ?: [RGImages mini:thumb[@"mini"] size:size corners:corners];
        if (!pic && src.length) {
            self.rgThumbURL = src;
            __weak RGChatCell *weakSelf = self;
            [RGImages photo:src size:size corners:corners done:^(UIImage *image) {
                RGChatCell *me = weakSelf;
                if (image && me && [me.rgThumbURL isEqualToString:src]) me.rgThumb.image = image;
            }];
        }
    }
    NSUInteger leadLength = 0;   // (where the thumbnail goes: after "Name: ", 1.6.2)
    UIColor *grayText = RGColor(0x808080, 0x8b96a2);
    // 1.6.2, like Telegram: the sender ("You" / a first name, groups only)
    // white in the dark theme, light blue in the light one; the kind of
    // message ("Photo", "Sticker", a file's name) blue; the text gray.
    UIColor *whoColor = RGColor(0x3d95dd, 0xffffff);
    UIColor *kindColor = RGColor(0x2481cc, 0x6fb0f0);
    NSString *full;
    NSArray *spans;
    NSArray *ranges;
    if (draft) {
        // (The word as long as the language has it: "Чернетка: ".)
        NSString *head = RGL(@"Draft: ");
        NSString *word = [head stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        full = [head stringByAppendingString:draft];
        spans = [@[@[@0, @(word.length), [UIColor colorWithRed:0.86 green:0.24 blue:0.24 alpha:1]]]
            arrayByAddingObjectsFromArray:formatSpans(RGDict(chat[@"format"])[@"draft"], draft.length, head.length)];
        ranges = shifted(rangesFor(emoji[@"draft"], draft), head.length);
    } else {
        NSString *lead = who.length ? [who stringByAppendingString:@": "] : @"";
        full = [lead stringByAppendingString:text];
        leadLength = lead.length;
        for (NSArray *e in shifted(rangesFor(emoji[@"who"], who), 0)) leadLength -= MIN(leadLength, [e[1] unsignedIntegerValue] - 1);
        NSInteger label = [chat[@"label"] isKindOfClass:[NSNumber class]] ? [chat[@"label"] integerValue] : 0;
        NSMutableArray *sp = [NSMutableArray array];
        if (lead.length) [sp addObject:@[@0, @(lead.length), whoColor]];
        if (label > 0) [sp addObject:@[@(lead.length), @(label), kindColor]];
        [sp addObjectsFromArray:formatSpans(RGDict(chat[@"format"])[@"preview"], text.length, lead.length)];
        spans = sp;
        NSMutableArray *r = [NSMutableArray arrayWithArray:shifted(rangesFor(emoji[@"who"], who), 0)];
        [r addObjectsFromArray:shifted(rangesFor(emoji[@"preview"], text), lead.length)];
        ranges = r;
    }
    if (topic) {
        NSString *line = [[topic componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
        NSString *joint = @"\n";
        full = [NSString stringWithFormat:@"%@%@%@", line, joint, full];
        NSUInteger d = line.length + joint.length;
        NSMutableArray *sp = [NSMutableArray arrayWithObject:@[@0, @(line.length), RGColor(0x333333, 0xd0d6dc)]];
        for (NSArray *x in spans) [sp addObject:@[@([x[0] unsignedIntegerValue] + d), x[1], x[2]]];
        spans = sp;
        ranges = [[RGTextView emojiIn:line] arrayByAddingObjectsFromArray:shifted(ranges, d)];   // (1.10.4: the topic's name too)
    }
    // A search result (0.7.5): the words found in bold, like the website.
    NSString *match = RGStrOrNil(chat[@"match"]);
    if (match.length && full.length) {
        NSMutableArray *sp = [spans mutableCopy];
        NSRange r = NSMakeRange(0, full.length);
        while (YES) {
            NSRange found = [full rangeOfString:match options:NSCaseInsensitiveSearch range:r];
            if (found.location == NSNotFound) break;
            [sp addObject:@[@(found.location), @(found.length), @"Helvetica-Bold"]];
            [sp addObject:@[@(found.location), @(found.length), RGColor(0x333333, 0xd0d6dc)]];
            r = NSMakeRange(NSMaxRange(found), full.length - NSMaxRange(found));
        }
        spans = sp;
    }
    NSAttributedString *shown = [RGTextView plain:full emoji:ranges font:@"Helvetica" size:14 color:grayText spans:spans];
    if (thumb) {
        NSMutableAttributedString *withGap = [shown mutableCopy];
        [withGap insertAttributedString:[RGRichLabel gap:22] atIndex:MIN(leadLength, withGap.length)];
        shown = withGap;
    }
    self.rgPreview.text = shown;

    NSInteger unread = [chat[@"unread"] integerValue];
    BOOL muted = [chat[@"muted"] boolValue];
    self.rgBadge.hidden = NO;
    // (1.7.1) Marked unread: the badge without a count.
    BOOL marked = unread <= 0 && [chat[@"marked"] boolValue];
    if (unread > 0 || marked) {
        static UIImage *blue, *grayPill;
        if (!blue) {
            blue = [RGFormat badgeImageWithColor:[UIColor colorWithRed:0.24 green:0.56 blue:0.90 alpha:1]];
            grayPill = [RGFormat badgeImageWithColor:gray(0.72)];
        }
        [self.rgBadge setTitle:marked ? @"" : unread > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)unread] forState:UIControlStateNormal];
        [self.rgBadge setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        [self.rgBadge setBackgroundImage:muted ? grayPill : blue forState:UIControlStateNormal];
    } else {
        self.rgBadge.hidden = YES;
    }
    self.rgMention.hidden = [chat[@"mentions"] integerValue] <= 0;
    self.rgHeart.hidden = [chat[@"reactions"] integerValue] <= 0;
    // Topics have no picture (0.7.5): the text starts at the left.
    self.rgNoAvatar = [chat[@"noAvatar"] boolValue];
    self.rgCompact = [chat[@"compact"] boolValue];
    self.rgAvatar.hidden = self.rgNoAvatar;
    if (self.rgNoAvatar) self.rgOnlineDot.hidden = YES;
    self.rgPin.hidden = !(unread <= 0 && !marked && [chat[@"pinned"] boolValue]);
    self.rgMute.hidden = !muted;
    [self setNeedsLayout];
}

// The website's heart (viewBox 16: M8 14s-5.5-3.4-5.5-7.3C2.5 4.6 4 3
// 5.8 3 6.9 3 7.6 3.6 8 4.3 8.4 3.6 9.1 3 10.2 3 12 3 13.5 4.6 13.5 6.7
// 13.5 10.6 8 14 8 14z), white, 12 pt.
// The blue dot with a ring in the row's color.
+ (UIImage *)onlineDot {
    static UIImage *dots[RGThemeSlots];
    NSInteger t = RGThemeIndex;
    if (dots[t]) return dots[t];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(14, 14), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [rowColor() setFill];
    CGContextFillEllipseInRect(c, CGRectMake(0, 0, 14, 14));
    [[UIColor colorWithRed:0.30 green:0.62 blue:0.95 alpha:1] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(2, 2, 10, 10));
    dots[t] = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return dots[t];
}

+ (UIImage *)heartImage {
    static UIImage *image;
    if (image) return image;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(12, 12), NO, 0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), 12.0f / 16, 12.0f / 16);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(8, 14)];
    [p addCurveToPoint:CGPointMake(2.5, 6.7) controlPoint1:CGPointMake(8, 14) controlPoint2:CGPointMake(2.5, 10.6)];
    [p addCurveToPoint:CGPointMake(5.8, 3) controlPoint1:CGPointMake(2.5, 4.6) controlPoint2:CGPointMake(4, 3)];
    [p addCurveToPoint:CGPointMake(8, 4.3) controlPoint1:CGPointMake(6.9, 3) controlPoint2:CGPointMake(7.6, 3.6)];
    [p addCurveToPoint:CGPointMake(10.2, 3) controlPoint1:CGPointMake(8.4, 3.6) controlPoint2:CGPointMake(9.1, 3)];
    [p addCurveToPoint:CGPointMake(13.5, 6.7) controlPoint1:CGPointMake(12, 3) controlPoint2:CGPointMake(13.5, 4.6)];
    [p addCurveToPoint:CGPointMake(8, 14) controlPoint1:CGPointMake(13.5, 10.6) controlPoint2:CGPointMake(8, 14)];
    [p closePath];
    [[UIColor whiteColor] setFill];
    [p fill];
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    // (1.6.2 tried shorter rows with one line of preview, like Telegram's:
    // they looked worse, so two lines, top-aligned, as before. 1.13.2:
    // search's chats are short rows: a 42 pt picture, one line of status.)
    BOOL compact = self.rgCompact;
    CGFloat left = self.rgNoAvatar ? 14 : compact ? 60 : 72;
    CGFloat dy = 0;
    CGFloat lineY = compact ? 29 : 38;     // the preview's line / the badges
    self.rgAvatar.frame = compact ? CGRectMake(8, 7, 42, 42) : CGRectMake(8, 9, 54, 54);
    self.rgOnlineDot.frame = compact ? CGRectMake(38, 37, 12, 12) : CGRectMake(48, 48, 14, 14);
    CGSize timeSize = [self.rgTime.text sizeWithFont:self.rgTime.font];
    self.rgTime.frame = CGRectMake(w - 8 - timeSize.width, 9 + dy, timeSize.width, 18);
    CGSize tickSize = self.rgTicks.image ? self.rgTicks.image.size : CGSizeZero;
    self.rgTicks.frame = CGRectMake(CGRectGetMinX(self.rgTime.frame) - tickSize.width - (tickSize.width ? 4 : 0), 13 + dy, tickSize.width, tickSize.height);
    CGFloat titleRight = CGRectGetMinX(self.rgTicks.frame) - 6;
    // The name, then the mute icon right after it when muted.
    CGFloat titleW = titleRight - left - (self.rgMute.hidden ? 0 : 18);
    titleW = MIN(titleW, [self.rgTitle naturalWidth]);
    self.rgTitle.frame = CGRectMake(left, 8 + dy, titleW, 20);
    self.rgMute.frame = CGRectMake(CGRectGetMaxX(self.rgTitle.frame) + 4, 11 + dy, 14, 14);

    // Badges on the right of the preview's line(s).
    CGFloat right = w - 8;
    if (!self.rgBadge.hidden) {
        CGSize s = [self.rgBadge sizeThatFits:CGSizeMake(80, 20)];
        CGFloat bw = MAX(20, s.width);
        self.rgBadge.frame = CGRectMake(right - bw, lineY, bw, 20);
        right -= bw + 4;
    }
    if (!self.rgPin.hidden) {
        self.rgPin.frame = CGRectMake(right - 18, lineY + 2, 16, 16);
        right -= 22;
    }
    if (!self.rgMention.hidden) {
        self.rgMention.frame = CGRectMake(right - 20, lineY, 20, 20);
        right -= 24;
    }
    if (!self.rgHeart.hidden) {
        self.rgHeart.frame = CGRectMake(right - 20, lineY, 20, 20);
        right -= 24;
    }
    CGFloat pw = right - left - 4;
    CGFloat py = compact ? lineY : 29;
    self.rgPreview.lines = compact ? 1 : 2;
    // (1.14.1) Search's second line without the list's 4 pt drop for a
    // lone line: it sat far from the name, and in its 18 pt frame the
    // tails of g and y were cut off. 22 pt leaves them room.
    if (self.rgPreview.singleLineOffset != (compact ? 0 : 4)) {
        self.rgPreview.singleLineOffset = compact ? 0 : 4;
        [self.rgPreview setNeedsDisplay];
    }
    self.rgPreview.frame = CGRectMake(left, py, pw, compact ? 22 : 36);
    CGRect gap = self.rgThumb.hidden ? CGRectNull : [self.rgPreview gapRect];
    if (!CGRectIsNull(gap)) self.rgThumb.frame = CGRectMake(left + gap.origin.x, py + gap.origin.y, 18, 18);
    else self.rgThumb.hidden = YES;
}

@end
