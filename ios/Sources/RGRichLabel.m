#import "RGRichLabel.h"
#import "RGTextView.h"
#import <CoreText/CoreText.h>

@interface RGRichLabel ()
@property (nonatomic, strong) NSArray *rgLines;     // CTLineRefs, made for rgWidth
@property (nonatomic, strong) NSAttributedString *rgWhite;
@property (nonatomic, assign) CGFloat rgWidth;
@end

static NSString * const RGGap = @"RGGap";

static CGFloat gapAscent(void *ref) { return 13; }
static CGFloat gapDescent(void *ref) { return 4; }
static CGFloat gapWidth(void *ref) { return *(CGFloat *)ref; }

@implementation RGRichLabel

+ (NSAttributedString *)gap:(CGFloat)width {
    static NSMutableDictionary *made;
    if (!made) made = [NSMutableDictionary dictionary];
    id d = made[@(width)];
    if (!d) {
        CGFloat *ref = malloc(sizeof(CGFloat));
        *ref = width;
        CTRunDelegateCallbacks cb;
        memset(&cb, 0, sizeof(cb));
        cb.version = kCTRunDelegateVersion1;
        cb.getAscent = gapAscent;
        cb.getDescent = gapDescent;
        cb.getWidth = gapWidth;
        d = (__bridge_transfer id)CTRunDelegateCreate(&cb, ref);
        made[@(width)] = d;
    }
    return [[NSAttributedString alloc] initWithString:@"\uFFFC" attributes:@{
        (NSString *)kCTRunDelegateAttributeName: d, RGGap: @YES,
        (NSString *)kCTForegroundColorAttributeName: (__bridge id)[UIColor clearColor].CGColor }];
}

- (void)makeIfNeeded {
    if (!self.rgLines || self.rgWidth != self.bounds.size.width) {
        self.rgLines = [self makeLines];
        self.rgWidth = self.bounds.size.width;
    }
}

- (CGFloat)top {
    if (!self.centered) return self.rgLines.count == 1 ? self.singleLineOffset : 0;
    return MAX(0, floorf((self.bounds.size.height - self.rgLines.count * self.lineHeight) / 2));
}

- (CGRect)gapRect {
    [self makeIfNeeded];
    CGFloat y = [self top];
    BOOL first = YES;
    for (id l in self.rgLines) {
        CTLineRef line = (__bridge CTLineRef)l;
        CFArrayRef runs = CTLineGetGlyphRuns(line);
        for (CFIndex k = 0; k < CFArrayGetCount(runs); k++) {
            CTRunRef run = CFArrayGetValueAtIndex(runs, k);
            NSDictionary *attrs = (__bridge NSDictionary *)CTRunGetAttributes(run);
            if (!attrs[RGGap]) continue;
            CGFloat x = CTLineGetOffsetForStringIndex(line, CTRunGetStringRange(run).location, NULL);
            return CGRectMake((first ? self.firstIndent : 0) + x, y, CTRunGetTypographicBounds(run, CFRangeMake(0, 0), NULL, NULL, NULL), self.lineHeight);
        }
        y += self.lineHeight;
        first = NO;
    }
    return CGRectNull;
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _lines = 1;
        _lineHeight = 18;
        _ascent = 14;
        self.opaque = YES;
        self.contentMode = UIViewContentModeRedraw;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)setText:(NSAttributedString *)text {
    if (text == _text || [text isEqualToAttributedString:_text]) return;
    _text = text;
    self.rgLines = nil;
    self.rgWhite = nil;
    [RGTextView emojiTextChanged:self];   // (1.20.2)
    [self setNeedsDisplay];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [RGTextView emojiHostMoved:self];
}

- (void)setLines:(NSInteger)lines {
    if (lines == _lines) return;
    _lines = lines;
    self.rgLines = nil;
    [self setNeedsDisplay];
}

- (void)setFirstIndent:(CGFloat)indent {
    if (indent == _firstIndent) return;
    _firstIndent = indent;
    self.rgLines = nil;
    [self setNeedsDisplay];
}

- (void)setHighlighted:(BOOL)highlighted {
    if (highlighted == _highlighted) return;
    _highlighted = highlighted;
    self.rgLines = nil;
    self.opaque = !highlighted;
    [self setNeedsDisplay];
}

- (void)setFrame:(CGRect)frame {
    BOOL resized = !CGSizeEqualToSize(frame.size, self.frame.size);
    [super setFrame:frame];
    if (resized) { self.rgLines = nil; [self setNeedsDisplay]; }
}

- (CGFloat)naturalWidth {
    if (!self.text.length) return 0;
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)self.text);
    CGFloat w = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFRelease(line);
    return ceilf(w);
}

// The text with every color white but the emoji's (clear placeholders).
- (NSAttributedString *)shownText {
    if (!self.highlighted) return self.text;
    if (self.rgWhite) return self.rgWhite;
    NSMutableAttributedString *s = [self.text mutableCopy];
    CGColorRef white = [UIColor whiteColor].CGColor;
    [self.text enumerateAttributesInRange:NSMakeRange(0, self.text.length) options:0 usingBlock:^(NSDictionary *attrs, NSRange r, BOOL *stop) {
        if (attrs[(NSString *)kCTRunDelegateAttributeName]) return;
        [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(__bridge id)white range:r];
    }];
    self.rgWhite = s;
    return s;
}

- (NSArray *)makeLines {
    NSAttributedString *text = [self shownText];
    CGFloat width = self.bounds.size.width;
    NSMutableArray *out = [NSMutableArray array];
    if (!text.length || width <= 0) return out;
    NSString *str = text.string;
    NSUInteger start = 0;
    while (start <= str.length && (NSInteger)out.count < self.lines) {
        NSRange nl = [str rangeOfString:@"\n" options:0 range:NSMakeRange(start, str.length - start)];
        NSUInteger end = nl.location == NSNotFound ? str.length : nl.location;
        NSAttributedString *para = [text attributedSubstringFromRange:NSMakeRange(start, end - start)];
        CTTypesetterRef ts = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)para);
        CFIndex at = 0, len = (CFIndex)para.length;
        while ((NSInteger)out.count < self.lines) {
            CGFloat w = width - (out.count == 0 ? self.firstIndent : 0);
            CFIndex n = len > at ? CTTypesetterSuggestLineBreak(ts, at, w) : 0;
            BOOL last = (NSInteger)out.count == self.lines - 1;
            BOOL more = at + n < len || (nl.location != NSNotFound);
            CTLineRef line;
            if (last && more) {
                // The rest of everything on one line, cut with "...".
                NSMutableAttributedString *rest = [[text attributedSubstringFromRange:NSMakeRange(start + at, str.length - start - at)] mutableCopy];
                [rest.mutableString replaceOccurrencesOfString:@"\n" withString:@" " options:0 range:NSMakeRange(0, rest.length)];
                CTLineRef whole = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)rest);
                NSDictionary *attrs = rest.length ? [rest attributesAtIndex:0 effectiveRange:NULL] : @{};
                NSMutableDictionary *tokenAttrs = [attrs mutableCopy];
                [tokenAttrs removeObjectForKey:(NSString *)kCTRunDelegateAttributeName];
                if ([tokenAttrs[(NSString *)kCTForegroundColorAttributeName] isEqual:(__bridge id)[UIColor clearColor].CGColor] || !tokenAttrs[(NSString *)kCTForegroundColorAttributeName]) {
                    NSDictionary *tail = [text attributesAtIndex:text.length - 1 effectiveRange:NULL];
                    if (tail[(NSString *)kCTForegroundColorAttributeName] && !tail[(NSString *)kCTRunDelegateAttributeName])
                        tokenAttrs[(NSString *)kCTForegroundColorAttributeName] = tail[(NSString *)kCTForegroundColorAttributeName];
                }
                for (NSString *k in @[@"RGEmojiPic", @"RGEmojiNative", @"RGEmojiAnim", @"RGStrike", @"RGSpoiler", RGGap]) [tokenAttrs removeObjectForKey:k];
                NSAttributedString *dots = [[NSAttributedString alloc] initWithString:@"…" attributes:tokenAttrs];
                CTLineRef token = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)dots);
                line = CTLineCreateTruncatedLine(whole, w, kCTLineTruncationEnd, token);
                if (!line) line = (CTLineRef)CFRetain(whole);
                CFRelease(token);
                CFRelease(whole);
                [out addObject:(__bridge_transfer id)line];
                CFRelease(ts);
                return out;
            }
            line = CTTypesetterCreateLine(ts, CFRangeMake(at, n));
            [out addObject:(__bridge_transfer id)line];
            at += n;
            if (at >= len || n == 0) break;
        }
        CFRelease(ts);
        if (nl.location == NSNotFound) break;
        start = nl.location + 1;
    }
    return out;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    if (!self.highlighted && self.backgroundColor && CGColorGetAlpha(self.backgroundColor.CGColor) > 0) {
        [self.backgroundColor setFill];
        CGContextFillRect(c, rect);
    }
    [self makeIfNeeded];
    CGFloat y = [self top] + self.ascent;
    BOOL first = YES;
    for (id l in self.rgLines) {
        CTLineRef line = (__bridge CTLineRef)l;
        CGFloat x = first ? self.firstIndent : 0;
        CGContextSaveGState(c);
        CGContextSetTextMatrix(c, CGAffineTransformIdentity);
        CGContextTranslateCTM(c, x, y);
        CGContextScaleCTM(c, 1, -1);
        CGContextSetTextPosition(c, 0, 0);
        CTLineDraw(line, c);
        CGContextRestoreGState(c);
        [RGTextView drawEmojiIn:line origin:CGPointMake(x, y) view:self];
        [RGTextView drawDecorIn:line origin:CGPointMake(x, y)];   // (1.20.3)
        y += self.lineHeight;
        first = NO;
    }
}

@end
