#import "RGTextView.h"
#import "RGTheme.h"
#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>

static NSString * const RGLinkKind = @"RGLinkKind";
static NSString * const RGLinkValue = @"RGLinkValue";
static NSString * const RGSpoiler = @"RGSpoiler";     // its offset, as NSNumber
static NSString * const RGStrike = @"RGStrike";
static NSString * const RGQuote = @"RGQuote";

static UIColor *linkColor(void) {
    return RGColor(0x2481cc, 0x6fb0f0);
}

@interface RGTextView ()
@property (nonatomic, assign) CTFrameRef rgFrame;
@property (nonatomic, assign) BOOL rgDecor;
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

#pragma mark - building

static CTFontRef ctFont(UIFont *font, BOOL bold, BOOL italic, BOOL mono) {
    NSString *name = mono ? @"Courier" : @"Helvetica";
    if (!mono && bold && italic) name = @"Helvetica-BoldOblique";
    else if (!mono && bold) name = @"Helvetica-Bold";
    else if (!mono && italic) name = @"Helvetica-Oblique";
    else if (mono && bold) name = @"Courier-Bold";
    return CTFontCreateWithName((__bridge CFStringRef)name, font.pointSize - (mono ? 1 : 0), NULL);
}

+ (NSAttributedString *)text:(NSString *)text entities:(NSArray *)entities font:(UIFont *)font color:(UIColor *)color {
    text = text ?: @"";
    // Trailing spaces and line breaks (common in channel posts) would add
    // an empty line under the text.
    NSUInteger end = text.length;
    NSCharacterSet *blank = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    while (end > 0 && [blank characterIsMember:[text characterAtIndex:end - 1]]) end--;
    if (end < text.length && end > 0) text = [text substringToIndex:end];
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text];
    NSUInteger len = text.length;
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
        else if ([t isEqualToString:@"tag"]) [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(id)linkColor().CGColor range:r];
        else {
            NSString *kind = nil, *value = nil;
            if ([t isEqualToString:@"url"]) { kind = @"url"; value = [e[@"u"] isKindOfClass:[NSString class]] ? e[@"u"] : piece; }
            else if ([t isEqualToString:@"email"]) { kind = @"email"; value = piece; }
            else if ([t isEqualToString:@"phone"]) { kind = @"phone"; value = piece; }
            else if ([t isEqualToString:@"mention"]) { kind = @"mention"; value = [piece hasPrefix:@"@"] ? [piece substringFromIndex:1] : piece; }
            else if ([t isEqualToString:@"mentionName"]) { kind = @"user"; value = [e[@"user"] description]; }
            if (kind && value.length) {
                [s addAttribute:RGLinkKind value:kind range:r];
                [s addAttribute:RGLinkValue value:value range:r];
                [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(id)linkColor().CGColor range:r];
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
    CGFloat lastW = -1, single = -1;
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
    }
    // Strike, spoiler or quote: drawn over / under the text (else skipped).
    __block BOOL decor = NO;
    [text enumerateAttributesInRange:NSMakeRange(0, text.length) options:0 usingBlock:^(NSDictionary *attrs, NSRange range, BOOL *stop) {
        if (attrs[RGStrike] || attrs[RGSpoiler] || attrs[RGQuote]) { decor = YES; *stop = YES; }
    }];
    return @{ @"size": [NSValue valueWithCGSize:CGSizeMake(ceilf(size.width), ceilf(size.height) + 1)],
              @"single": @(single), @"lastW": @(lastW), @"decor": @(decor),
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
    CGContextSaveGState(c);
    CGContextSetTextMatrix(c, CGAffineTransformIdentity);
    CGContextTranslateCTM(c, 0, kPathH);
    CGContextScaleCTM(c, 1, -1);
    CTFrameDraw(frame, c);
    CGContextRestoreGState(c);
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
        [self.revealed addObject:spoiler];
        [self setNeedsDisplay];
        return;
    }
    if (attrs[RGLinkKind]) [self.delegate textView:self openLink:attrs[RGLinkKind] value:attrs[RGLinkValue]];
}

@end
