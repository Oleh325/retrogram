#import "RGLang.h"
#import "RGEmojiLabel.h"
#import "RGTextView.h"
#import <CoreText/CoreText.h>

@interface RGEmojiLabel ()
@property (nonatomic, strong) NSAttributedString *rgDrawn;   // CoreText's, with the pictures
@property (nonatomic, assign) BOOL rgChecked;
@end

@implementation RGEmojiLabel

- (void)forget {
    self.rgDrawn = nil;
    self.rgChecked = NO;
    [RGTextView emojiTextChanged:self];   // (1.20.2)
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [RGTextView emojiHostMoved:self];
}

- (void)setText:(NSString *)text { [self forget]; [super setText:text]; }
- (void)setAttributedText:(NSAttributedString *)text { [self forget]; [super setAttributedText:text]; }
- (void)setFont:(UIFont *)font { [self forget]; [super setFont:font]; }
- (void)setTextColor:(UIColor *)color { [self forget]; [super setTextColor:color]; }
- (void)setRanges:(NSArray *)ranges { [self forget]; _ranges = ranges; [self setNeedsDisplay]; }

static CTFontRef ctFont(UIFont *font) {
    NSString *name = font.fontName;
    // (CoreText doesn't know iOS 6's private system font names.)
    if ([name hasPrefix:@"."]) name = [name rangeOfString:@"Bold"].location != NSNotFound ? @"Helvetica-Bold" : @"Helvetica";
    return CTFontCreateWithName((__bridge CFStringRef)name, font.pointSize, NULL);
}

// The text in CoreText's terms, with the emoji's pictures; nil when it has
// none (UILabel draws it).
- (NSAttributedString *)drawn {
    if (self.rgChecked) return self.rgDrawn;
    self.rgChecked = YES;
    if (self.numberOfLines != 1) return nil;   // (one line only: others as before)
    NSString *plain = self.text ?: @"";
    NSArray *emoji = self.ranges.count ? self.ranges : plain.length ? [RGTextView emojiIn:plain] : nil;
    if (!emoji.count) return nil;
    NSAttributedString *source = self.attributedText;
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:plain];
    UIFont *baseFont = self.font;
    UIColor *baseColor = self.textColor ?: [UIColor blackColor];
    CGFloat size = baseFont.pointSize;
    [source enumerateAttributesInRange:NSMakeRange(0, source.length) options:0 usingBlock:^(NSDictionary *attrs, NSRange r, BOOL *stop) {
        UIFont *f = attrs[NSFontAttributeName] ?: baseFont;
        UIColor *c = attrs[NSForegroundColorAttributeName] ?: baseColor;
        CTFontRef ct = ctFont(f);
        [s addAttribute:(NSString *)kCTFontAttributeName value:(__bridge id)ct range:r];
        CFRelease(ct);
        [s addAttribute:(NSString *)kCTForegroundColorAttributeName value:(__bridge id)c.CGColor range:r];
    }];
    if (!source.length) {
        CTFontRef ct = ctFont(baseFont);
        [s addAttributes:@{ (NSString *)kCTFontAttributeName: (__bridge id)ct,
                            (NSString *)kCTForegroundColorAttributeName: (__bridge id)baseColor.CGColor } range:NSMakeRange(0, s.length)];
        CFRelease(ct);
    }
    self.rgDrawn = [RGTextView withEmoji:s emoji:emoji size:size];
    return self.rgDrawn;
}

- (void)drawTextInRect:(CGRect)rect {
    NSAttributedString *text = [self drawn];
    if (!text) { [super drawTextInRect:rect]; return; }
    CGContextRef c = UIGraphicsGetCurrentContext();
    CTLineRef whole = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
    CTLineRef line = whole;
    CGFloat w = CTLineGetTypographicBounds(whole, NULL, NULL, NULL);
    if (w > rect.size.width) {
        NSDictionary *attrs = [text attributesAtIndex:0 effectiveRange:NULL];
        NSMutableDictionary *tokenAttrs = [attrs mutableCopy];
        [tokenAttrs removeObjectForKey:(NSString *)kCTRunDelegateAttributeName];
        for (NSString *k in @[@"RGEmojiPic", @"RGEmojiNative"]) [tokenAttrs removeObjectForKey:k];
        NSDictionary *tail = [text attributesAtIndex:text.length - 1 effectiveRange:NULL];
        if (tail[(NSString *)kCTFontAttributeName] && !tail[(NSString *)kCTRunDelegateAttributeName]) tokenAttrs[(NSString *)kCTFontAttributeName] = tail[(NSString *)kCTFontAttributeName];
        if (!tokenAttrs[(NSString *)kCTForegroundColorAttributeName] || tail[(NSString *)kCTRunDelegateAttributeName])
            tokenAttrs[(NSString *)kCTForegroundColorAttributeName] = (__bridge id)(self.textColor ?: [UIColor blackColor]).CGColor;
        CTLineRef token = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)[[NSAttributedString alloc] initWithString:@"…" attributes:tokenAttrs]);
        CTLineRef cut = CTLineCreateTruncatedLine(whole, rect.size.width, kCTLineTruncationEnd, token);
        CFRelease(token);
        if (cut) { line = cut; w = CTLineGetTypographicBounds(cut, NULL, NULL, NULL); }
    }
    CGFloat ascent = 0, descent = 0;
    CTLineGetTypographicBounds(line, &ascent, &descent, NULL);
    CGFloat x = rect.origin.x;
    if (self.textAlignment == NSTextAlignmentCenter) x += roundf((rect.size.width - w) / 2);
    else if (self.textAlignment == NSTextAlignmentRight) x += rect.size.width - w;
    CGFloat y = roundf(rect.origin.y + (rect.size.height + ascent - descent) / 2);
    CGContextSaveGState(c);
    if (self.shadowColor) CGContextSetShadowWithColor(c, self.shadowOffset, 0, self.shadowColor.CGColor);
    CGContextSetTextMatrix(c, CGAffineTransformIdentity);
    CGContextTranslateCTM(c, x, y);
    CGContextScaleCTM(c, 1, -1);
    CGContextSetTextPosition(c, 0, 0);
    CTLineDraw(line, c);
    CGContextRestoreGState(c);
    [RGTextView drawEmojiIn:line origin:CGPointMake(x, y) view:self];
    if (line != whole) CFRelease(line);
    CFRelease(whole);
}

@end
