#import "RGLang.h"
#import "RGCompose.h"
#import "RGImages.h"
#import "RGTextView.h"
#import "RGTheme.h"

static const CGFloat kMinH = 30;    // one line (the box as it always was)
static const CGFloat kMaxH = 106;   // about 5 lines, then it scrolls

@class RGComposeBox;

// The text view itself: its menu gets Format, and then the formats.
@interface RGComposeTextView : UITextView
@property (nonatomic, weak) RGComposeBox *box;
@property (nonatomic, assign) BOOL rgFormatting;   // the menu shows the formats
- (void)rgFormat:(id)sender;
- (void)rgBold:(id)sender;
- (void)rgItalic:(id)sender;
- (void)rgUnderline:(id)sender;
- (void)rgStrike:(id)sender;
- (void)rgSpoiler:(id)sender;
- (void)rgMono:(id)sender;
- (void)rgLink:(id)sender;
- (void)rgPlain:(id)sender;
@end

@interface RGComposeBox ()
@property (nonatomic, strong) RGComposeTextView *tv;
@property (nonatomic, strong) UIImageView *back;
@property (nonatomic, strong) UILabel *hint;
@property (nonatomic, strong) NSMutableArray *ents;
@property (nonatomic, copy) NSString *lastText;
@property (nonatomic, assign) BOOL styled;            // the text has attributes on
@property (nonatomic, assign, readwrite) CGFloat preferredHeight;
@property (nonatomic, assign) NSRange linkRange;      // Create Link... is asking
@property (nonatomic, assign) NSRange changeRange;    // the change iOS announced
@property (nonatomic, copy) NSString *changeText;
@property (nonatomic, strong) NSArray *pics;               // (1.20.1) { r, pic }: pictures over the text
@property (nonatomic, strong) NSMutableArray *picViews, *picURLs, *picFull;
- (void)toggle:(NSString *)kind;
- (void)plain;
- (void)askLink;
- (void)showFormats;
@end

static BOOL isFormatAction(SEL a) {
    return a == @selector(rgBold:) || a == @selector(rgItalic:) || a == @selector(rgUnderline:) || a == @selector(rgStrike:) ||
        a == @selector(rgSpoiler:) || a == @selector(rgMono:) || a == @selector(rgLink:) || a == @selector(rgPlain:);
}

static NSArray *formatItem(void) {
    static NSArray *items;
    if (!items) items = @[[[UIMenuItem alloc] initWithTitle:RGL(@"Format") action:@selector(rgFormat:)]];
    return items;
}

static NSArray *formatItems(void) {
    static NSArray *items;
    if (!items) items = @[
        [[UIMenuItem alloc] initWithTitle:RGL(@"Bold") action:@selector(rgBold:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Italic") action:@selector(rgItalic:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Underline") action:@selector(rgUnderline:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Strikethrough") action:@selector(rgStrike:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Spoiler") action:@selector(rgSpoiler:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Monospace") action:@selector(rgMono:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Create Link...") action:@selector(rgLink:)],
        [[UIMenuItem alloc] initWithTitle:RGL(@"Regular") action:@selector(rgPlain:)]];
    return items;
}

@implementation RGComposeTextView

- (BOOL)canPerformAction:(SEL)action withSender:(id)sender {
    BOOL selected = self.selectedRange.length > 0;
    if (self.rgFormatting) return selected && isFormatAction(action);
    if (action == @selector(rgFormat:)) return selected;
    if (isFormatAction(action)) return NO;
    return [super canPerformAction:action withSender:sender];
}

- (void)rgFormat:(id)sender { [self.box showFormats]; }
- (void)rgBold:(id)sender { [self.box toggle:@"bold"]; }
- (void)rgItalic:(id)sender { [self.box toggle:@"italic"]; }
- (void)rgUnderline:(id)sender { [self.box toggle:@"underline"]; }
- (void)rgStrike:(id)sender { [self.box toggle:@"strike"]; }
- (void)rgSpoiler:(id)sender { [self.box toggle:@"spoiler"]; }
- (void)rgMono:(id)sender { [self.box toggle:@"code"]; }
- (void)rgLink:(id)sender { [self.box askLink]; }
- (void)rgPlain:(id)sender { [self.box plain]; }

@end

@implementation RGComposeBox

+ (CGFloat)minHeight { return kMinH; }

static UIFont *boxFont(void) { return [UIFont systemFontOfSize:16]; }

// The rounded box: iOS 6's white field (light), the website's dark one.
static UIImage *fieldImage(void) {
    if ([RGTheme dark]) return RGDarkFieldImage(kMinH);
    CGFloat r = floorf(kMinH / 2);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(2 * r + 1, kMinH), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    UIBezierPath *edge = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, 2 * r, kMinH - 1) cornerRadius:r - 0.5f];
    [[UIColor whiteColor] setFill];
    [edge fill];
    // A faint shadow inside the top edge, like iOS 6's fields.
    CGContextSaveGState(c);
    [edge addClip];
    [[UIColor colorWithWhite:0 alpha:0.07f] setFill];
    UIRectFill(CGRectMake(0, 0, 2 * r + 1, 2));
    CGContextRestoreGState(c);
    [[UIColor colorWithWhite:0.64f alpha:1] setStroke];
    [edge stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:(NSInteger)r topCapHeight:(NSInteger)r];   // (no tiling: see RGFormat.h)
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.clipsToBounds = YES;
        self.backgroundColor = [UIColor clearColor];
        _ents = [NSMutableArray array];
        _preferredHeight = kMinH;
        _back = [[UIImageView alloc] initWithFrame:self.bounds];
        _back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _back.image = fieldImage();
        [self addSubview:_back];
        _hint = [[UILabel alloc] initWithFrame:CGRectMake(10, 5, frame.size.width - 20, 20)];
        _hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _hint.backgroundColor = [UIColor clearColor];
        _hint.font = boxFont();
        _hint.textColor = RGColor(0xb3b3b3, 0x6b7580);
        [self addSubview:_hint];
        _tv = [[RGComposeTextView alloc] initWithFrame:CGRectZero];
        _tv.box = self;
        _tv.delegate = self;
        _tv.backgroundColor = [UIColor clearColor];
        _tv.font = boxFont();
        _tv.textColor = RGColor(0x000000, 0xe8eaed);
        _tv.scrollsToTop = NO;   // (the chat scrolls up on a status bar tap)
        _tv.showsHorizontalScrollIndicator = NO;
        _tv.dataDetectorTypes = UIDataDetectorTypeNone;
        if ([RGTheme dark]) _tv.keyboardAppearance = UIKeyboardAppearanceAlert;
        [self addSubview:_tv];
        [self layoutText];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(menuHidden) name:UIMenuControllerDidHideMenuNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    _tv.delegate = nil;
}

- (UITextView *)textView { return self.tv; }

// iOS 6's text view has 8 pt around its text: the box shows 5 of them
// above and below the first line (a 30 pt box for one line).
// At its biggest (scrolling) the view ends at the box's bottom, so the
// last line keeps its 8 pt under it.
- (void)layoutText {
    CGRect b = self.bounds;
    BOOL scrolls = self.preferredHeight >= kMaxH;
    self.tv.frame = CGRectMake(2, -3, b.size.width - 4, b.size.height + (scrolls ? 3 : 6));
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect was = self.tv.frame;
    [self layoutText];
    if (!CGRectEqualToRect(was, self.tv.frame)) {
        [self placeContent];
        [self placeLater];
    }
}

// (1.20.2) The pictures placed again once the text is laid out (a draft
// set before the box was on screen got none: the stand-ins showed).
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) [self placeLater];
}

- (void)placeLater {
    if (!self.pics.count) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(placePictures) object:nil];
    [self performSelector:@selector(placePictures) withObject:nil afterDelay:0.05];
    [self performSelector:@selector(placePictures) withObject:nil afterDelay:0.4];
}

// While it all fits, the text stays at the top (iOS 6 scrolls a line up
// as a new line starts, before the box has grown: the top line was cut
// and a gap left under the last); at its biggest, the caret in view.
- (void)placeContent {
    BOOL scrolls = self.preferredHeight >= kMaxH;
    self.tv.scrollEnabled = scrolls;
    if (!scrolls) { if (self.tv.contentOffset.y != 0) self.tv.contentOffset = CGPointZero; return; }
    [self.tv scrollRangeToVisible:self.tv.selectedRange];
    [self clampOffset];
    // (Reaching the biggest size, the box grows over 0.15 s: placed once
    // more after that, else the first time there was a gap under the text.)
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settleContent) object:nil];
    [self performSelector:@selector(settleContent) withObject:nil afterDelay:0.2];
}

- (void)settleContent {
    if (self.preferredHeight < kMaxH) return;
    [self.tv scrollRangeToVisible:self.tv.selectedRange];
    [self clampOffset];
}

// (1.20.3) The text's height with the view's 8 + 8 around it. With
// formatting, iOS 6's text view (web content: attributed lines become
// blocks) gave a content size taller than its text after the first new
// line, and the box grew and scrolled into empty space: then it's taken
// from the caret at the text's end.
- (CGFloat)contentHeight {
    CGFloat size = self.tv.contentSize.height;
    if (!self.styled || !self.text.length) return size;
    CGRect end = [self.tv caretRectForPosition:self.tv.endOfDocument];
    if (CGRectIsNull(end) || CGRectIsInfinite(end) || end.size.height <= 0) return size;
    CGFloat byCaret = ceilf(CGRectGetMaxY(end) + 8);
    return byCaret > 20 ? MIN(size, byCaret) : size;
}

// Never scrolled past the end of the text.
- (void)clampOffset {
    CGFloat most = MAX([self contentHeight] - self.tv.bounds.size.height, 0);
    if (self.tv.contentOffset.y > most) self.tv.contentOffset = CGPointMake(0, most);
}

#pragma mark - first responder: the text view's

- (BOOL)becomeFirstResponder { return [self.tv becomeFirstResponder]; }
- (BOOL)resignFirstResponder { return [self.tv resignFirstResponder]; }
- (BOOL)isFirstResponder { return [self.tv isFirstResponder]; }

#pragma mark - text

- (NSString *)text { return self.tv.text ?: @""; }

- (void)setText:(NSString *)text { [self setText:text entities:nil]; }

- (void)setPlaceholder:(NSString *)placeholder {
    _placeholder = [placeholder copy];
    self.hint.text = placeholder;
}

- (void)setText:(NSString *)text entities:(NSArray *)entities {
    text = text ?: @"";
    [self.ents removeAllObjects];
    for (NSDictionary *e in entities ?: @[]) {
        if (![e isKindOfClass:[NSDictionary class]] || ![e[@"t"] isKindOfClass:[NSString class]]) continue;
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (o < 0 || l <= 0 || o + l > (NSInteger)text.length) continue;
        NSMutableDictionary *m = [@{ @"t": e[@"t"], @"o": @(o), @"l": @(l) } mutableCopy];
        if ([e[@"u"] isKindOfClass:[NSString class]]) m[@"u"] = e[@"u"];
        if ([e[@"t"] isEqual:@"emoji"]) {
            // (1.20.1: a custom emoji, with its id and picture)
            if (![e[@"id"] isKindOfClass:[NSString class]]) continue;
            m[@"id"] = e[@"id"];
            m[@"pic"] = [e[@"pic"] isKindOfClass:[NSString class]] ? e[@"pic"] : @"";
        }
        [self.ents addObject:m];
    }
    if (self.styled || [self hasFormat]) {
        self.tv.attributedText = [[NSAttributedString alloc] initWithString:text attributes:[self baseAttributes]];
    } else {
        self.tv.text = text;
    }
    // (1.20.2: after the text is in: normalize clips to the box's text, and
    // against the old (empty) one a draft's or an edit's emoji all went)
    [self normalize];
    self.lastText = text;
    [self render];
    [self measure];
}

// (1.20.2) A range never inside an emoji's two halves. A caret stays a
// caret (the composed range of an empty one is the character after it:
// an emoji put in before a line break replaced the break).
static NSRange wholeCharacters(NSString *text, NSRange r) {
    if (r.location >= text.length) return r;
    if (r.length) return [text rangeOfComposedCharacterSequencesForRange:r];
    NSRange c = [text rangeOfComposedCharacterSequenceAtIndex:r.location];
    return c.location < r.location ? NSMakeRange(NSMaxRange(c), 0) : r;
}

// Formatting other than custom emoji (those are pictures over the text).
- (BOOL)hasFormat {
    for (NSDictionary *e in self.ents) if (![e[@"t"] isEqual:@"emoji"]) return YES;
    return NO;
}

- (void)replaceRange:(NSRange)range withText:(NSString *)piece {
    NSString *was = self.text;
    if (NSMaxRange(range) > was.length) return;
    // (Never inside an emoji's two halves.)
    range = wholeCharacters(was, range);
    NSString *now = [was stringByReplacingCharactersInRange:range withString:piece];
    if (self.styled || [self hasFormat]) {
        self.tv.attributedText = [[NSAttributedString alloc] initWithString:now attributes:[self baseAttributes]];
    } else {
        self.tv.text = now;
    }
    // (1.20.2: shifted after the text is in: normalize clips the formats to
    // the box's text, and against the old one an emoji pushed past its end
    // was cut to half (sent as two "?") or dropped (sent as a plain emoji))
    [self shiftFrom:range.location to:NSMaxRange(range) length:piece.length];
    self.lastText = now;
    self.tv.selectedRange = NSMakeRange(range.location + piece.length, 0);
    [self render];
    [self measure];
}

- (NSArray *)entities {
    return [[NSArray alloc] initWithArray:self.ents copyItems:YES];
}

- (NSString *)trimmedText {
    return [self.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

- (NSArray *)trimmedEntities {
    if (!self.ents.count) return nil;
    NSString *t = self.text;
    NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    NSUInteger lead = 0;
    while (lead < t.length && [ws characterIsMember:[t characterAtIndex:lead]]) lead++;
    NSInteger len = (NSInteger)[self trimmedText].length;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in self.ents) {
        NSInteger o = [e[@"o"] integerValue] - (NSInteger)lead, l = [e[@"l"] integerValue];
        if (o < 0) { l += o; o = 0; }
        if (o + l > len) l = len - o;
        if (l <= 0) continue;
        NSMutableDictionary *m = [e mutableCopy];
        m[@"o"] = @(o);
        m[@"l"] = @(l);
        [out addObject:m];
    }
    return out.count ? out : nil;
}

+ (NSString *)json:(NSArray *)entities {
    if (!entities.count) return nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:entities options:0 error:NULL];
    return data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

+ (NSArray *)shownEntities:(NSArray *)entities {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in entities ?: @[]) {
        if (![e[@"t"] isEqual:@"link"]) { [out addObject:e]; continue; }
        NSMutableDictionary *m = [e mutableCopy];
        m[@"t"] = @"url";
        [out addObject:m];
    }
    return out;
}

#pragma mark - typing

- (BOOL)textView:(UITextView *)textView shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)text {
    // (1.20.1) Deleting part of a custom emoji (its emoji's selector, or
    // one half of it) deletes all of it.
    if (!text.length && range.length) {
        NSRange whole = range;
        for (NSDictionary *e in self.ents) {
            if (![e[@"t"] isEqual:@"emoji"]) continue;
            NSRange er = NSMakeRange([e[@"o"] integerValue], [e[@"l"] integerValue]);
            if (NSIntersectionRange(er, range).length && !NSEqualRanges(NSIntersectionRange(er, range), er)) whole = NSUnionRange(whole, er);
        }
        if (!NSEqualRanges(whole, range) && NSMaxRange(whole) <= self.text.length) {
            [self replaceRange:whole withText:@""];
            if (self.onChange) self.onChange();
            return NO;
        }
    }
    self.changeRange = range;
    self.changeText = text;
    return YES;
}

- (void)textViewDidChange:(UITextView *)textView {
    NSString *now = self.text, *was = self.lastText ?: @"";
    if (self.ents.count) {
        // Where the text changed: what iOS announced when it fits (typing
        // "a" before a bold "a" is told apart that way), else the part
        // between what stayed the same at both ends.
        NSRange r = self.changeRange;
        NSString *piece = self.changeText;
        BOOL known = piece && NSMaxRange(r) <= was.length && was.length - r.length + piece.length == now.length &&
            [[was stringByReplacingCharactersInRange:r withString:piece] isEqualToString:now];
        if (known) {
            // (1.20.2) Only where it differs: iOS replaces whole words
            // (autocorrect, the suggestions), a custom emoji glued to the
            // word included, often by the same text, and the emoji went.
            NSString *old = [was substringWithRange:r];
            NSUInteger p = 0, q = 0;
            while (p < old.length && p < piece.length && [old characterAtIndex:p] == [piece characterAtIndex:p]) p++;
            while (q < old.length - p && q < piece.length - p && [old characterAtIndex:old.length - 1 - q] == [piece characterAtIndex:piece.length - 1 - q]) q++;
            [self shiftFrom:r.location + p to:NSMaxRange(r) - q length:piece.length - p - q];
        } else {
            NSUInteger p = 0, s = 0, wl = was.length, nl = now.length;
            while (p < wl && p < nl && [was characterAtIndex:p] == [now characterAtIndex:p]) p++;
            while (s < wl - p && s < nl - p && [was characterAtIndex:wl - 1 - s] == [now characterAtIndex:nl - 1 - s]) s++;
            [self shiftFrom:p to:wl - s length:nl - s - p];
        }
    }
    self.changeText = nil;
    self.lastText = now;
    // (Not while a word is being put together: Chinese, Japanese.)
    if (!textView.markedTextRange) [self render];
    [self measure];
    if (self.onChange) self.onChange();
}

- (void)textViewDidBeginEditing:(UITextView *)textView {
    self.tv.rgFormatting = NO;
    [self placeLater];
    [UIMenuController sharedMenuController].menuItems = formatItem();
}

- (void)textViewDidEndEditing:(UITextView *)textView {
    self.tv.rgFormatting = NO;
    [UIMenuController sharedMenuController].menuItems = nil;
}

// The text [from, to) became `length` characters: the formatting moves
// along. Typed at a format's end (or start) stays outside it; typed inside,
// it's inside; what replaced a format's start or end is outside it.
- (void)shiftFrom:(NSUInteger)a to:(NSUInteger)b length:(NSUInteger)n {
    NSInteger delta = (NSInteger)n - (NSInteger)(b - a);
    for (NSMutableDictionary *e in self.ents) {
        NSInteger s0 = [e[@"o"] integerValue], e0 = s0 + [e[@"l"] integerValue];
        NSInteger ns = s0 < (NSInteger)a ? s0 : s0 >= (NSInteger)b ? s0 + delta : (NSInteger)(a + n);
        NSInteger ne = e0 <= (NSInteger)a ? e0 : e0 >= (NSInteger)b ? e0 + delta : (NSInteger)a;
        // (1.20.1: a custom emoji changed inside isn't one any more)
        if ([e[@"t"] isEqual:@"emoji"] && ne - ns != e0 - s0) ne = ns;
        e[@"o"] = @(ns);
        e[@"l"] = @(ne - ns);
    }
    [self normalize];
}

// Sorted, nothing empty, and overlapping or touching pieces of one kind
// (a link: to one address) made one.
- (void)normalize {
    NSInteger len = (NSInteger)self.text.length;
    NSMutableArray *list = [NSMutableArray array];
    for (NSMutableDictionary *e in self.ents) {
        NSInteger o = MAX([e[@"o"] integerValue], 0), end = MIN([e[@"o"] integerValue] + [e[@"l"] integerValue], len);
        if (end <= o) continue;
        e[@"o"] = @(o);
        e[@"l"] = @(end - o);
        [list addObject:e];
    }
    [list sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        NSComparisonResult k = [x[@"t"] compare:y[@"t"]];
        if (k != NSOrderedSame) return k;
        return [x[@"o"] compare:y[@"o"]];
    }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSMutableDictionary *e in list) {
        NSMutableDictionary *prev = out.lastObject;
        BOOL same = prev && [prev[@"t"] isEqual:e[@"t"]] && ![e[@"t"] isEqual:@"emoji"] && (![e[@"t"] isEqual:@"link"] || [prev[@"u"] isEqual:e[@"u"]]);
        NSInteger prevEnd = [prev[@"o"] integerValue] + [prev[@"l"] integerValue];
        if (same && [e[@"o"] integerValue] <= prevEnd) {
            NSInteger end = MAX(prevEnd, [e[@"o"] integerValue] + [e[@"l"] integerValue]);
            prev[@"l"] = @(end - [prev[@"o"] integerValue]);
        } else {
            [out addObject:e];
        }
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [x[@"o"] compare:y[@"o"]]; }];
    self.ents = out;
}

#pragma mark - formatting

- (void)menuHidden {
    if (!self.tv.rgFormatting || [UIMenuController sharedMenuController].menuVisible) return;
    self.tv.rgFormatting = NO;
    if (self.tv.isFirstResponder) [UIMenuController sharedMenuController].menuItems = formatItem();
}

// Format: the same menu again, with the formats (like Telegram's apps).
- (void)showFormats {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!self.tv.isFirstResponder || !self.tv.selectedRange.length) return;
        self.tv.rgFormatting = YES;
        UIMenuController *menu = [UIMenuController sharedMenuController];
        menu.menuItems = formatItems();
        CGRect r = self.tv.selectedTextRange ? [self.tv firstRectForRange:self.tv.selectedTextRange] : CGRectNull;
        if (CGRectIsNull(r) || CGRectIsInfinite(r) || CGRectIsEmpty(r)) r = CGRectMake(0, self.tv.contentOffset.y, self.tv.bounds.size.width, 20);
        [menu setTargetRect:r inView:self.tv];
        [menu setMenuVisible:YES animated:YES];
    });
}

// Every character of the range has this kind already?
- (BOOL)covered:(NSString *)kind range:(NSRange)r {
    NSInteger pos = r.location, end = NSMaxRange(r);
    BOOL moved = YES;
    while (pos < end && moved) {
        moved = NO;
        for (NSDictionary *e in self.ents) {
            if (![e[@"t"] isEqual:kind]) continue;
            NSInteger o = [e[@"o"] integerValue], eEnd = o + [e[@"l"] integerValue];
            if (o <= pos && eEnd > pos) { pos = eEnd; moved = YES; }
        }
    }
    return pos >= end;
}

// Takes a kind (nil: all) off the range, keeping the parts outside it.
- (void)remove:(NSString *)kind range:(NSRange)r {
    NSInteger a = r.location, b = NSMaxRange(r);
    NSMutableArray *out = [NSMutableArray array];
    for (NSMutableDictionary *e in self.ents) {
        NSInteger o = [e[@"o"] integerValue], end = o + [e[@"l"] integerValue];
        // (Regular keeps custom emoji: they're not formatting.)
        if ((kind && ![e[@"t"] isEqual:kind]) || (!kind && [e[@"t"] isEqual:@"emoji"]) || end <= a || o >= b) { [out addObject:e]; continue; }
        if (o < a) {
            NSMutableDictionary *left = [e mutableCopy];
            left[@"l"] = @(a - o);
            [out addObject:left];
        }
        if (end > b) {
            NSMutableDictionary *right = [e mutableCopy];
            right[@"o"] = @(b);
            right[@"l"] = @(end - b);
            [out addObject:right];
        }
    }
    self.ents = out;
}

- (void)toggle:(NSString *)kind {
    NSRange r = self.tv.selectedRange;
    if (!r.length) return;
    if ([self covered:kind range:r]) {
        [self remove:kind range:r];
    } else {
        [self.ents addObject:[@{ @"t": kind, @"o": @(r.location), @"l": @(r.length) } mutableCopy]];
    }
    [self normalize];
    [self render];
    self.tv.selectedRange = r;
}

- (void)plain {
    NSRange r = self.tv.selectedRange;
    if (!r.length) return;
    [self remove:nil range:r];
    [self normalize];
    [self render];
    self.tv.selectedRange = r;
}

- (void)askLink {
    NSRange r = self.tv.selectedRange;
    if (!r.length) return;
    self.linkRange = r;
    NSString *url = nil;
    for (NSDictionary *e in self.ents) {
        NSInteger o = [e[@"o"] integerValue];
        if ([e[@"t"] isEqual:@"link"] && o <= (NSInteger)r.location && o + [e[@"l"] integerValue] > (NSInteger)r.location) url = e[@"u"];
    }
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:RGL(@"Create Link") message:[self.text substringWithRange:r] delegate:self
        cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Done"), nil];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *field = [alert textFieldAtIndex:0];
    field.placeholder = @"https://";
    field.text = url ?: @"";
    field.keyboardType = UIKeyboardTypeURL;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    if ([RGTheme dark]) field.keyboardAppearance = UIKeyboardAppearanceAlert;
    [alert show];
}

- (void)alertView:(UIAlertView *)alert didDismissWithButtonIndex:(NSInteger)index {
    NSRange r = self.linkRange;
    if (NSMaxRange(r) > self.text.length) return;
    if (index != alert.cancelButtonIndex) {
        NSString *url = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
        [self remove:@"link" range:r];
        if (url.length) [self.ents addObject:[@{ @"t": @"link", @"o": @(r.location), @"l": @(r.length), @"u": url } mutableCopy]];
        [self normalize];
        [self render];
    }
    [self.tv becomeFirstResponder];
    self.tv.selectedRange = r;
}

#pragma mark - showing it

// (1.20.2: no paragraph spacing: iOS 6's text view makes attributed lines
// blocks, with a gap under them otherwise)
- (NSDictionary *)baseAttributes {
    static NSParagraphStyle *para;
    if (!para) {
        NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
        p.paragraphSpacing = 0;
        p.paragraphSpacingBefore = 0;
        p.lineSpacing = 0;
        para = [p copy];
    }
    return @{ NSFontAttributeName: boxFont(), NSForegroundColorAttributeName: RGColor(0x000000, 0xe8eaed), NSParagraphStyleAttributeName: para };
}

// The text again with its formatting (also once more after the last
// format went, to take the attributes off).
- (void)render {
    NSString *text = self.text;
    NSUInteger n = text.length;
    NSArray *pics = [self picturesIn:text];
    self.pics = pics;
    // (1.20.2) Only formatting makes the text attributed: pictures are views
    // over it, and iOS 6's text view turned attributed lines into blocks
    // (an empty space under the text after the first new line).
    if (![self hasFormat]) {
        if (self.styled) {
            NSRange sel = self.tv.selectedRange;
            CGPoint offset = self.tv.contentOffset;
            self.tv.text = text;
            if (NSMaxRange(sel) <= n) self.tv.selectedRange = sel;
            self.tv.contentOffset = offset;
            self.styled = NO;
        }
        return;
    }
    NSRange sel = self.tv.selectedRange;
    CGPoint offset = self.tv.contentOffset;
    NSDictionary *base = [self baseAttributes];
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:text attributes:base];
    unsigned char *flags = calloc(n + 1, 1);   // 1 bold, 2 italic, 4 monospace
    UIColor *link = RGColor(0x2481cc, 0x6fb0f0);
    for (NSDictionary *e in self.ents) {
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (o < 0 || l <= 0 || o + l > (NSInteger)n) continue;
        NSRange r = NSMakeRange(o, l);
        NSString *t = e[@"t"];
        if ([t isEqual:@"bold"]) for (NSInteger i = o; i < o + l; i++) flags[i] |= 1;
        else if ([t isEqual:@"italic"]) for (NSInteger i = o; i < o + l; i++) flags[i] |= 2;
        else if ([t isEqual:@"code"]) for (NSInteger i = o; i < o + l; i++) flags[i] |= 4;
        else if ([t isEqual:@"underline"]) [s addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:r];
        else if ([t isEqual:@"strike"]) [s addAttribute:NSStrikethroughStyleAttributeName value:@(NSUnderlineStyleSingle) range:r];
        else if ([t isEqual:@"spoiler"]) [s addAttribute:NSBackgroundColorAttributeName value:RGColor(0xd3d7dc, 0x4a5561) range:r];
        else if ([t isEqual:@"link"]) {
            [s addAttribute:NSForegroundColorAttributeName value:link range:r];
            [s addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:r];
        }
    }
    NSUInteger i = 0;
    while (i < n) {
        NSUInteger j = i + 1;
        while (j < n && flags[j] == flags[i]) j++;
        unsigned char f = flags[i];
        UIFont *font = nil;
        if (f & 4) font = [UIFont fontWithName:(f & 1) ? @"Courier-Bold" : @"Courier" size:16];
        else if ((f & 3) == 3) font = [UIFont fontWithName:@"Helvetica-BoldOblique" size:16];
        else if (f & 1) font = [UIFont boldSystemFontOfSize:16];
        else if (f & 2) font = [UIFont italicSystemFontOfSize:16];
        if (font) [s addAttribute:NSFontAttributeName value:font range:NSMakeRange(i, j - i)];
        i = j;
    }
    free(flags);
    self.tv.attributedText = s;
    if (NSMaxRange(sel) <= n) self.tv.selectedRange = sel;
    self.tv.contentOffset = offset;
    // What's typed next is plain until the next redraw puts its format on.
    if ([self.tv respondsToSelector:@selector(setTypingAttributes:)]) self.tv.typingAttributes = base;
    self.styled = YES;
}

// 1.20.1: what's shown as a picture: custom emoji, and emoji iOS 6 can't
// draw (from the emoji pack, as in messages): [{ r, pic }].
- (NSArray *)picturesIn:(NSString *)text {
    if (!text.length) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in self.ents) {
        if (![e[@"t"] isEqual:@"emoji"] || ![e[@"pic"] length]) continue;
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (o < 0 || l <= 0 || o + l > (NSInteger)text.length) continue;
        [out addObject:@{ @"r": [NSValue valueWithRange:NSMakeRange(o, l)], @"pic": e[@"pic"] }];
    }
    NSArray *custom = [out copy];
    for (NSArray *r in [RGTextView emojiIn:text]) {
        if (r.count < 4 || ![r[2] isKindOfClass:[NSString class]]) continue;
        if ([r[3] boolValue] && ![RGImages packHas:r[2]]) continue;   // (one iOS 6 has)
        NSInteger o = [r[0] integerValue], end = o + [r[1] integerValue];
        BOOL under = NO;
        for (NSDictionary *c in custom) {
            NSRange cr = [c[@"r"] rangeValue];
            if (o < (NSInteger)NSMaxRange(cr) && (NSInteger)cr.location < end) under = YES;
        }
        if (!under) [out addObject:@{ @"r": [NSValue valueWithRange:NSMakeRange(o, end - o)], @"pic": r[2] }];
    }
    return out;
}

// The pictures over their characters (image views in the text view, so
// they scroll with it), after the text is laid out.
// 1.20.1: the text view's positions by UTF-16 offset. iOS 6's (web)
// text view steps over whole characters (an emoji is one step, though its
// length is counted in UTF-16 units), so offsets can't be converted: the
// text is walked one position at a time, each step's text measured.
// (1.20.2) A line that wraps has two positions at one offset (its end, and
// the next line's start), with no text between: counting that step as a
// character put every picture after a wrap one character early. `first`
// keeps an offset's first position (where a picture ends: on its line),
// `last` its last (where one starts: the next line's start).
- (NSDictionary *)positionsByOffset {
    NSMutableDictionary *first = [NSMutableDictionary dictionary], *last = [NSMutableDictionary dictionary];
    UITextPosition *p = self.tv.beginningOfDocument, *end = self.tv.endOfDocument;
    NSUInteger at = 0;
    first[@0] = last[@0] = p;
    for (NSUInteger guard = 0; p && guard < 8000 && [self.tv comparePosition:p toPosition:end] == NSOrderedAscending; guard++) {
        UITextPosition *next = [self.tv positionFromPosition:p offset:1];
        if (!next || [self.tv comparePosition:next toPosition:p] != NSOrderedDescending) break;
        UITextRange *r = [self.tv textRangeFromPosition:p toPosition:next];
        at += r ? [self.tv textInRange:r].length : 1;
        if (!first[@(at)]) first[@(at)] = next;
        last[@(at)] = next;
        p = next;
    }
    return @{ @"first": first, @"last": last };
}

// The box's emoji glyph width (iOS 6's Apple Color Emoji at the box's size).
static CGFloat emojiGlyphWidth(void) {
    static CGFloat w;
    if (!w) w = roundf([@"\U0001F600" sizeWithFont:boxFont()].width) ?: 20;
    return w;
}

// How many glyphs a picture's range is (one emoji, normally).
- (NSUInteger)glyphsIn:(NSRange)r {
    __block NSUInteger n = 0;
    [self.text enumerateSubstringsInRange:r options:NSStringEnumerationByComposedCharacterSequences | NSStringEnumerationSubstringNotRequired
        usingBlock:^(NSString *sub, NSRange sr, NSRange er, BOOL *stop) { n++; }];
    return n;
}

- (void)placePictures {
    if (!self.picViews) { self.picViews = [NSMutableArray array]; self.picURLs = [NSMutableArray array]; }
    NSUInteger used = 0, n = self.text.length;
    NSDictionary *positions = self.pics.count ? [self positionsByOffset] : nil;
    self.picFull = [NSMutableArray array];
    CGFloat side = 20;
    for (NSDictionary *p in self.pics) {
        NSRange r = [p[@"r"] rangeValue];
        if (NSMaxRange(r) > n) continue;
        UITextPosition *a = positions[@"last"][@(r.location)], *b = positions[@"first"][@(NSMaxRange(r))];
        UITextRange *range = a && b ? [self.tv textRangeFromPosition:a toPosition:b] : nil;
        if (!range) continue;
        // (The carets on both sides first: iOS 6 gave no first rect for
        // the text's last characters, so an emoji at the end showed only
        // once something followed it.)
        // (1.20.2) Every emoji's room is an emoji glyph's width: placed by
        // the caret after it (the one before sits at the previous line's end
        // when the emoji starts a line, and then the room came out narrow),
        // else the one before, else the first rect.
        CGRect ca = [self.tv caretRectForPosition:a], cb = [self.tv caretRectForPosition:b];
        BOOL okA = !CGRectIsNull(ca) && !CGRectIsInfinite(ca) && ca.size.height > 0;
        BOOL okB = !CGRectIsNull(cb) && !CGRectIsInfinite(cb) && cb.size.height > 0;
        CGFloat gw = emojiGlyphWidth() * (CGFloat)MAX((NSUInteger)1, [self glyphsIn:r]);
        CGRect f = CGRectNull;
        if (okA && okB && fabsf(ca.origin.y - cb.origin.y) < 2 && cb.origin.x > ca.origin.x)
            f = CGRectMake(ca.origin.x, ca.origin.y, MIN(cb.origin.x - ca.origin.x, gw + 2), ca.size.height);
        else if (okB && cb.origin.x >= gw - 1)
            f = CGRectMake(cb.origin.x - gw, cb.origin.y, gw, cb.size.height);
        else if (okA)
            f = CGRectMake(ca.origin.x, ca.origin.y, gw, ca.size.height);
        else {
            f = [self.tv firstRectForRange:range];
            if (!CGRectIsNull(f) && !CGRectIsInfinite(f)) f.size.width = gw;
        }
        if (CGRectIsNull(f) || CGRectIsInfinite(f) || f.size.height <= 0) continue;
        // (1.20.1) A cover in the box's color under the picture: iOS 6 draws
        // emoji in their own colors, so the clear text color didn't hide
        // the custom emoji's stand-in, and both showed.
        UIView *cover;
        if (used < self.picViews.count) cover = self.picViews[used];
        else {
            cover = [[UIView alloc] init];
            cover.userInteractionEnabled = NO;
            UIImageView *pic = [[UIImageView alloc] init];
            pic.contentMode = UIViewContentModeScaleAspectFit;
            [cover addSubview:pic];
            [self.picViews addObject:cover];
            [self.picURLs addObject:@""];
        }
        UIImageView *v = cover.subviews.firstObject;
        if (cover.superview != self.tv) [self.tv addSubview:cover];
        cover.hidden = NO;
        cover.backgroundColor = RGColor(0xffffff, 0x12171d);
        // (1.20.2) Exactly the stand-in's room: a 20 pt picture is wider
        // than iOS 6's emoji glyph and covered what came next.
        CGFloat k = MIN(side, MIN(f.size.width, f.size.height));
        CGRect cf = CGRectMake(roundf(f.origin.x), roundf(f.origin.y), roundf(f.size.width), roundf(f.size.height));
        CGRect pf = CGRectMake(roundf((cf.size.width - k) / 2), roundf((cf.size.height - k) / 2), k, k);
        cover.clipsToBounds = YES;
        [self.picFull addObject:@[[NSValue valueWithCGRect:cf], [NSValue valueWithCGRect:pf]]];
        cover.frame = cf;
        v.frame = pf;
        NSString *url = p[@"pic"];
        if (![self.picURLs[used] isEqual:url]) {
            self.picURLs[used] = url;
            CGSize size = CGSizeMake(side, side);
            v.image = [RGImages cachedSticker:url size:size];
            if (!v.image) {
                __weak UIImageView *weakView = v;
                __weak RGComposeBox *weakSelf = self;
                NSUInteger slot = used;
                [RGImages sticker:url size:size done:^(UIImage *image) {
                    RGComposeBox *me = weakSelf;
                    if (!image || !me || slot >= me.picURLs.count || ![me.picURLs[slot] isEqual:url]) return;
                    weakView.image = image;
                }];
            }
        }
        used++;
    }
    for (NSUInteger i = used; i < self.picViews.count; i++) [self.picViews[i] setHidden:YES];
    [self clipPictures];
}

// (1.20.2) Only inside the rounded box: the text view reaches 3 pt past
// it, and a picture at the edge stuck out while the text scrolled.
- (void)clipPictures {
    CGRect inside = [self convertRect:CGRectInset(self.bounds, 0, 2) toView:self.tv];
    for (NSUInteger i = 0; i < self.picFull.count && i < self.picViews.count; i++) {
        UIView *cover = self.picViews[i];
        CGRect cf = [self.picFull[i][0] CGRectValue], pf = [self.picFull[i][1] CGRectValue];
        CGRect shown = CGRectIntersection(cf, inside);
        if (CGRectIsNull(shown) || shown.size.height < 1) { cover.hidden = YES; continue; }
        cover.hidden = NO;
        cover.frame = shown;
        [cover.subviews.firstObject setFrame:CGRectOffset(pf, cf.origin.x - shown.origin.x, cf.origin.y - shown.origin.y)];
    }
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (self.styled && !decelerate) [self settleOffset];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (self.styled) [self settleOffset];
}

// (Back from the empty space under formatted text, gently.)
- (void)settleOffset {
    CGFloat most = MAX([self contentHeight] - self.tv.bounds.size.height, 0);
    if (self.tv.contentOffset.y > most) [self.tv setContentOffset:CGPointMake(0, most) animated:YES];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (self.picFull.count) [self clipPictures];
    if (self.styled && !scrollView.isDragging && !scrollView.isDecelerating) [self clampOffset];
}

- (void)insertEmoji:(NSString *)emoji custom:(NSDictionary *)item {
    if (!emoji.length) return;
    NSString *text = self.text;
    NSRange r = self.tv.selectedRange;
    if (r.location == NSNotFound || NSMaxRange(r) > text.length) r = NSMakeRange(text.length, 0);
    r = wholeCharacters(text, r);
    [self replaceRange:r withText:emoji];
    if (item && [item[@"id"] isKindOfClass:[NSString class]]) {
        [self.ents addObject:[@{ @"t": @"emoji", @"o": @(r.location), @"l": @(emoji.length), @"id": item[@"id"],
            @"pic": [item[@"pic"] isKindOfClass:[NSString class]] ? item[@"pic"] : @"" } mutableCopy]];
        [self normalize];
        [self render];
        [self measure];
    }
    if (self.onChange) self.onChange();
}

// The height for the text: one line is 30 pt, at most about 5 lines.
// From the view's own content size (its lines, as drawn: measuring the
// text with sizeWithFont: came out a few points off every other line),
// and once more after the view has laid the change out.
- (void)measure {
    [self measureNow];
    dispatch_async(dispatch_get_main_queue(), ^{ [self measureNow]; });
    // (1.20.1: the text view lays a change out a moment later.)
    if (self.pics.count) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (self.pics.count || self.picViews.count) [self placePictures];
    });
}

- (void)measureNow {
    self.hint.hidden = self.text.length > 0;
    CGFloat content = self.text.length ? roundf([self contentHeight]) : 0;
    CGFloat h = MIN(MAX(content - 6, kMinH), kMaxH);   // (the view's 8 + 8 around the text, 3 + 3 of them outside the box)
    if (h != self.preferredHeight) {
        self.preferredHeight = h;
        [self layoutText];
        if (self.onHeight) self.onHeight();
    }
    [self placeContent];
    if (self.pics.count || self.picViews.count) [self placePictures];
}

@end
