#import "RGLang.h"
#import "RGPoll.h"
#import <CoreText/CoreText.h>
#import "RGTheme.h"
#import "RGAPI.h"
#import "RGImages.h"
#import "RGFormat.h"
#import "RGInfoViewController.h"

// ---- measuring (CoreText: rows are measured in the background, and
// UIKit's string measuring isn't safe there on iOS 6) ----

static CTFontRef pollFont(BOOL bold, CGFloat size) {
    static NSMutableDictionary *fonts;
    NSString *key = [NSString stringWithFormat:@"%d|%.1f", bold, size];
    @synchronized ([RGPollView class]) {
        if (!fonts) fonts = [NSMutableDictionary dictionary];
        id have = fonts[key];
        if (have) return (__bridge CTFontRef)have;
        CTFontRef f = CTFontCreateWithName((__bridge CFStringRef)(bold ? @"HelveticaNeue-Bold" : @"HelveticaNeue"), size, NULL);
        fonts[key] = (__bridge_transfer id)f;
        return f;
    }
}

static UIFont *uiFont(BOOL bold, CGFloat size) {
    return [UIFont fontWithName:bold ? @"HelveticaNeue-Bold" : @"HelveticaNeue" size:size];
}

static CGFloat textHeight(NSString *text, BOOL bold, CGFloat size, CGFloat width) {
    if (!text.length) return 0;
    NSDictionary *attrs = @{ (id)kCTFontAttributeName: (__bridge id)pollFont(bold, size) };
    NSAttributedString *s = [[NSAttributedString alloc] initWithString:text attributes:attrs];
    CTFramesetterRef setter = CTFramesetterCreateWithAttributedString((__bridge CFAttributedStringRef)s);
    CGSize got = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRangeMake(0, 0), NULL, CGSizeMake(width - 2, 2000), NULL);
    CFRelease(setter);
    return ceilf(got.height) + 1;
}

static NSString *str(id v) { return [v isKindOfClass:[NSString class]] ? v : @""; }
static NSArray *optionsOf(NSDictionary *poll) { return [poll[@"options"] isKindOfClass:[NSArray class]] ? poll[@"options"] : @[]; }

static const CGFloat kFootH = 22, kFootGap = 8, kRowPad = 12;
static const CGFloat kPct = 40;   // the percentage's column ("100%" fits: 1.9.1), then the text

// The poll's parts at this width, top-down. Each item: { kind, frame,
// text, ... }. kinds: question, description, kind, option (i), result
// (i), add, note (explanation / restriction), foot. Returns the height.
static CGFloat layoutPoll(NSDictionary *poll, CGFloat w, NSMutableArray *items) {
    CGFloat y = 0;
    void (^put)(NSDictionary *) = ^(NSDictionary *item) { [items addObject:item]; };
    NSString *q = str(poll[@"question"]);
    CGFloat h = MAX(19, textHeight(q, YES, 15, w));
    if (items) put(@{ @"kind": @"question", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, h)], @"text": q });
    y += h;
    NSString *d = str(poll[@"description"]);
    if (d.length) {
        h = textHeight(d, NO, 14, w);
        y += 2;
        if (items) put(@{ @"kind": @"description", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, h)], @"text": d });
        y += h;
    }
    if (items) put(@{ @"kind": @"kind", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y + 1, w, 15)] });
    y += 16 + 6;
    BOOL results = [poll[@"results"] boolValue];
    for (NSDictionary *o in optionsOf(poll)) {
        NSString *t = str(o[@"text"]);
        if (results) {
            if ([o[@"chosen"] boolValue] || ([poll[@"quiz"] boolValue] && [o[@"correct"] boolValue]))
                t = [t stringByAppendingString:[poll[@"quiz"] boolValue] && [o[@"chosen"] boolValue] && ![o[@"correct"] boolValue] ? @" ✗" : @" ✓"];
            h = MAX(18, textHeight(t, NO, 14, w - kPct - 4)) + kRowPad + 2;
            if (items) put(@{ @"kind": @"result", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, h)], @"text": t, @"option": o });
        } else {
            h = MAX(18, textHeight(t, NO, 14, w - 30)) + kRowPad;
            if (items) put(@{ @"kind": @"option", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, h)], @"text": t, @"option": o });
        }
        y += h;
    }
    if ([poll[@"canAdd"] boolValue]) {
        if (items) put(@{ @"kind": @"add", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, 30)], @"text": RGL(@"+ Add an option") });
        y += 30;
    }
    for (NSString *key in @[@"explanation", @"restriction"]) {
        NSString *note = str(poll[key]);
        if (!note.length) continue;
        h = textHeight(note, NO, 13, w - 14) + 10;
        y += 4;
        if (items) put(@{ @"kind": @"note", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, h)], @"text": note, @"red": @([key isEqual:@"restriction"]) });
        y += h;
    }
    y += 4;
    if (items) put(@{ @"kind": @"foot", @"frame": [NSValue valueWithCGRect:CGRectMake(0, y, w, kFootH)] });
    // (1.9.1: some room under it, before the bubble's edge and the time)
    return y + kFootH + kFootGap;
}

// ---- what the phone remembers between refreshes ----

static NSMutableDictionary *ticksByMessage(void) {   // message id -> NSMutableSet of option indexes
    static NSMutableDictionary *d;
    if (!d) d = [NSMutableDictionary dictionary];
    return d;
}
static NSMutableDictionary *votingMessages(void) {   // message id -> the poll when the vote went
    static NSMutableDictionary *d;
    if (!d) d = [NSMutableDictionary dictionary];
    return d;
}

// A round (or, with several answers, square) mark: empty, or filled with a tick.
static UIImage *markImage(BOOL square, BOOL ticked, UIColor *color, UIColor *edge) {
    static NSMutableDictionary *cache;
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSString *key = [NSString stringWithFormat:@"%d%d%p%p%d", square, ticked, color, edge, RGThemeIndex];
    if (cache[key]) return cache[key];
    CGFloat s = 18;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(s, s), NO, 0);
    CGRect r = CGRectMake(1, 1, s - 2, s - 2);
    UIBezierPath *p = square ? [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:4] : [UIBezierPath bezierPathWithOvalInRect:r];
    if (ticked) {
        [color setFill];
        [p fill];
        UIBezierPath *tick = [UIBezierPath bezierPath];
        [tick moveToPoint:CGPointMake(5, 9.5)];
        [tick addLineToPoint:CGPointMake(8, 12.5)];
        [tick addLineToPoint:CGPointMake(13.5, 6)];
        tick.lineWidth = 2;
        tick.lineCapStyle = kCGLineCapRound;
        tick.lineJoinStyle = kCGLineJoinRound;
        [[UIColor whiteColor] setStroke];
        [tick stroke];
    } else {
        p.lineWidth = 1.2;
        [edge setStroke];
        [p stroke];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    cache[key] = image;
    return image;
}

@interface RGPollView ()
@property (nonatomic, strong) NSDictionary *rgPoll;
@property (nonatomic, assign) long long rgMessageId;
@property (nonatomic, strong) NSArray *rgItems;
@property (nonatomic, assign) BOOL rgOut;
@end

@implementation RGPollView

+ (CGFloat)heightFor:(NSDictionary *)poll width:(CGFloat)width {
    return layoutPoll(poll, width, nil);
}

+ (void)voteFailed:(long long)messageId {
    [votingMessages() removeObjectForKey:@(messageId)];
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
        tap.delegate = (id<UIGestureRecognizerDelegate>)self;
        [self addGestureRecognizer:tap];
    }
    return self;
}

// (Only taps on its own parts: elsewhere the row's tap opens the menu.)
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g.view != self) return [super gestureRecognizerShouldBegin:g];
    return [self takesTapAt:[g locationInView:self]];
}

- (NSDictionary *)itemAt:(CGPoint)p {
    for (NSDictionary *item in self.rgItems) {
        if (CGRectContainsPoint([item[@"frame"] CGRectValue], p)) return item;
    }
    return nil;
}

- (BOOL)takesTapAt:(CGPoint)p {
    NSDictionary *item = [self itemAt:p];
    NSString *kind = item[@"kind"];
    if ([kind isEqual:@"option"]) return [self.rgPoll[@"canVote"] boolValue];
    if ([kind isEqual:@"add"]) return YES;
    if ([kind isEqual:@"foot"]) return [self footAction] != nil;
    return NO;
}

- (NSMutableSet *)ticks {
    NSMutableSet *t = ticksByMessage()[@(self.rgMessageId)];
    if (!t) { t = [NSMutableSet set]; ticksByMessage()[@(self.rgMessageId)] = t; }
    return t;
}

// What the footer does: "submit" (Vote, several answers), "results", or nil.
- (NSString *)footAction {
    NSDictionary *p = self.rgPoll;
    if ([p[@"multiple"] boolValue] && [p[@"canVote"] boolValue]) return [self ticks].count ? @"submit" : nil;
    if ([p[@"canVoters"] boolValue]) return @"results";
    return nil;
}

- (NSString *)footText {
    NSDictionary *p = self.rgPoll;
    BOOL quiz = [p[@"quiz"] boolValue];
    if ([p[@"multiple"] boolValue] && [p[@"canVote"] boolValue]) return RGL(@"Vote");
    if ([p[@"voted"] boolValue] && ![p[@"results"] boolValue]) return RGL(@"Results when it ends");
    if ([p[@"canVoters"] boolValue]) return RGL(@"View Results");
    NSInteger n = [p[@"total"] integerValue];
    if (!n) return quiz ? RGL(@"No answers") : RGL(@"No votes");
    return quiz ? RGPlural(n, @"%ld answer", @"%ld answers") : RGPlural(n, @"%ld vote", @"%ld votes");
}

- (NSString *)kindText {
    NSDictionary *p = self.rgPoll;
    NSString *kind = str(p[@"kind"]);
    long long close = [p[@"closeDate"] longLongValue];
    if (!close) return kind;
    NSDate *at = [NSDate dateWithTimeIntervalSince1970:close];
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.timeStyle = NSDateFormatterShortStyle;
    f.dateStyle = fabs([at timeIntervalSinceNow]) < 86400 ? NSDateFormatterNoStyle : NSDateFormatterShortStyle;
    return [NSString stringWithFormat:@"%@ · ends %@", kind, [f stringFromDate:at]];
}

- (UILabel *)label:(NSString *)text frame:(CGRect)frame bold:(BOOL)bold size:(CGFloat)size color:(UIColor *)color {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.backgroundColor = [UIColor clearColor];
    l.font = uiFont(bold, size);
    l.textColor = color;
    l.numberOfLines = 0;
    l.text = text;
    [self addSubview:l];
    return l;
}

- (void)showPoll:(NSDictionary *)poll message:(long long)messageId out:(BOOL)out {
    // (A new answer: a vote on its way is done.)
    NSDictionary *was = votingMessages()[@(messageId)];
    if (was && ![was isEqual:poll]) [votingMessages() removeObjectForKey:@(messageId)];
    if ([poll[@"voted"] boolValue] || ![poll[@"canVote"] boolValue]) [ticksByMessage() removeObjectForKey:@(messageId)];
    self.rgPoll = poll;
    self.rgMessageId = messageId;
    self.rgOut = out;
    [self redraw];
}

- (void)redraw {
    for (UIView *v in [self.subviews copy]) [v removeFromSuperview];
    NSDictionary *poll = self.rgPoll;
    if (!poll) return;
    CGFloat w = self.bounds.size.width;
    NSMutableArray *items = [NSMutableArray array];
    layoutPoll(poll, w, items);
    self.rgItems = items;
    BOOL out = self.rgOut;
    UIColor *text = RGColor(0x000000, 0xe8eaed);
    UIColor *accent = out ? RGColor(0x4a9a36, 0x8fd29a) : RGColor(0x2481cc, 0x6fb0f0);
    UIColor *gray = out ? RGColor(0x5c9a4c, 0x8fc29a) : RGColor(0x8e8e93, 0x8b96a2);
    UIColor *edge = out ? RGColor(0x9cc68a, 0x56705c) : RGColor(0xb4bcc4, 0x56616d);
    UIColor *green = RGColor(0x3fa63f, 0x6cc47a), *red = RGColor(0xd9383a, 0xff6b6b);
    BOOL multiple = [poll[@"multiple"] boolValue];
    NSSet *ticks = [self ticks];
    for (NSDictionary *item in items) {
        NSString *kind = item[@"kind"];
        CGRect f = [item[@"frame"] CGRectValue];
        NSDictionary *o = item[@"option"];
        if ([kind isEqual:@"question"]) [self label:item[@"text"] frame:f bold:YES size:15 color:text];
        else if ([kind isEqual:@"description"]) [self label:item[@"text"] frame:f bold:NO size:14 color:text];
        else if ([kind isEqual:@"kind"]) { UILabel *l = [self label:[self kindText] frame:f bold:NO size:12 color:gray]; l.numberOfLines = 1; }
        else if ([kind isEqual:@"option"]) {
            BOOL ticked = [ticks containsObject:o[@"i"]] || [o[@"chosen"] boolValue];
            UIImageView *mark = [[UIImageView alloc] initWithImage:markImage(multiple, ticked, accent, edge)];
            mark.frame = CGRectMake(1, f.origin.y + kRowPad / 2, 18, 18);
            [self addSubview:mark];
            [self label:item[@"text"] frame:CGRectMake(30, f.origin.y + kRowPad / 2, w - 30, f.size.height - kRowPad) bold:NO size:14 color:text];
        } else if ([kind isEqual:@"result"]) {
            NSInteger pct = [o[@"percent"] integerValue];
            UILabel *l = [self label:[NSString stringWithFormat:@"%ld%%", (long)pct] frame:CGRectMake(0, f.origin.y + 5, kPct - 2, 17) bold:YES size:13 color:text];
            l.textAlignment = NSTextAlignmentRight;
            l.numberOfLines = 1;
            [self label:item[@"text"] frame:CGRectMake(kPct + 4, f.origin.y + 5, w - kPct - 4, f.size.height - kRowPad - 2) bold:NO size:14 color:text];
            BOOL quiz = [poll[@"quiz"] boolValue];
            UIColor *barColor = quiz && [o[@"correct"] boolValue] ? green : quiz && [o[@"chosen"] boolValue] ? red : accent;
            UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(kPct + 4, CGRectGetMaxY(f) - 5, MAX(3, roundf((w - kPct - 4) * pct / 100.0)), 3)];
            bar.backgroundColor = barColor;
            bar.layer.cornerRadius = 1.5;
            [self addSubview:bar];
        } else if ([kind isEqual:@"add"]) {
            UILabel *l = [self label:item[@"text"] frame:CGRectInset(f, 0, 6) bold:NO size:14 color:accent];
            l.numberOfLines = 1;
        } else if ([kind isEqual:@"note"]) {
            UIColor *c = [item[@"red"] boolValue] ? red : accent;
            UIView *back = [[UIView alloc] initWithFrame:f];
            back.backgroundColor = [c colorWithAlphaComponent:0.1];
            [self addSubview:back];
            UIView *line = [[UIView alloc] initWithFrame:CGRectMake(f.origin.x, f.origin.y, 2, f.size.height)];
            line.backgroundColor = c;
            [self addSubview:line];
            [self label:item[@"text"] frame:CGRectMake(8, f.origin.y + 5, w - 14, f.size.height - 10) bold:NO size:13 color:text];
        } else if ([kind isEqual:@"foot"]) {
            NSString *action = [self footAction];
            BOOL submit = [poll[@"multiple"] boolValue] && [poll[@"canVote"] boolValue];
            UILabel *l = [self label:[self footText] frame:f bold:submit size:14 color:action || submit ? accent : gray];
            l.numberOfLines = 1;
            l.textAlignment = NSTextAlignmentCenter;
            if (submit && !action) l.alpha = 0.45;
        }
    }
    self.alpha = votingMessages()[@(self.rgMessageId)] ? 0.5 : 1;
}

- (void)tapped:(UITapGestureRecognizer *)g {
    NSDictionary *item = [self itemAt:[g locationInView:self]];
    NSString *kind = item[@"kind"];
    if (votingMessages()[@(self.rgMessageId)]) return;
    if ([kind isEqual:@"option"]) {
        NSNumber *i = item[@"option"][@"i"];
        if ([self.rgPoll[@"multiple"] boolValue]) {
            NSMutableSet *t = [self ticks];
            if ([t containsObject:i]) [t removeObject:i];
            else [t addObject:i];
            [self redraw];
            return;
        }
        [[self ticks] addObject:i];
        [self vote:@[i]];
    } else if ([kind isEqual:@"add"]) {
        if (self.onAction) self.onAction(@"add", nil);
    } else if ([kind isEqual:@"foot"]) {
        NSString *action = [self footAction];
        if ([action isEqual:@"submit"]) {
            NSArray *picked = [[[self ticks] allObjects] sortedArrayUsingSelector:@selector(compare:)];
            [self vote:picked];
        } else if (action && self.onAction) self.onAction(action, nil);
    }
}

- (void)vote:(NSArray *)options {
    if (self.rgPoll) votingMessages()[@(self.rgMessageId)] = self.rgPoll;
    [self redraw];
    if (self.onAction) self.onAction(@"vote", options);
}

@end

#pragma mark - who voted

@interface RGPollVotersViewController ()
@property (nonatomic, assign) long long rgChat, rgMessage;
@property (nonatomic, strong) NSArray *rgOptions;          // the poll's options with votes
@property (nonatomic, strong) NSMutableDictionary *rgVoters;   // option index -> NSMutableArray
@property (nonatomic, strong) NSMutableDictionary *rgNext;     // option index -> next offset (0: none)
@property (nonatomic, strong) NSMutableSet *rgLoading;
@property (nonatomic, assign) BOOL rgQuiz;
@end

@implementation RGPollVotersViewController

- (id)initWithChat:(long long)chatId message:(long long)messageId poll:(NSDictionary *)poll {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.rgChat = chatId;
        self.rgMessage = messageId;
        self.rgQuiz = [poll[@"quiz"] boolValue];
        self.title = self.rgQuiz ? RGL(@"Quiz Results") : RGL(@"Poll Results");
        NSMutableArray *options = [NSMutableArray array];
        for (NSDictionary *o in optionsOf(poll)) if ([o[@"votes"] integerValue] > 0) [options addObject:o];
        self.rgOptions = options;
        self.rgVoters = [NSMutableDictionary dictionary];
        self.rgNext = [NSMutableDictionary dictionary];
        self.rgLoading = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    for (NSDictionary *o in self.rgOptions) [self load:o[@"i"] from:0];
}

- (void)load:(NSNumber *)option from:(NSInteger)offset {
    if ([self.rgLoading containsObject:option]) return;
    [self.rgLoading addObject:option];
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/poll/%lld/voters?option=%@&offset=%ld", self.rgChat, self.rgMessage, option, (long)offset];
    __weak RGPollVotersViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGPollVotersViewController *me = weakSelf;
        if (!me) return;
        [me.rgLoading removeObject:option];
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"voters"] isKindOfClass:[NSArray class]]) return;
        NSMutableArray *list = me.rgVoters[option] ?: [NSMutableArray array];
        [list addObjectsFromArray:json[@"voters"]];
        me.rgVoters[option] = list;
        me.rgNext[option] = @([json[@"next"] integerValue]);
        [me.tableView reloadData];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return MAX(1, (NSInteger)self.rgOptions.count); }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.rgOptions.count) return 0;
    NSNumber *i = self.rgOptions[section][@"i"];
    NSArray *list = self.rgVoters[i];
    if (!list) return 1;   // (Loading...)
    return list.count + ([self.rgNext[i] integerValue] ? 1 : 0);
}

- (NSString *)titleFor:(NSInteger)section {
    if (!self.rgOptions.count) return RGL(@"Nobody has voted yet.");
    NSDictionary *o = self.rgOptions[section];
    NSInteger n = [o[@"votes"] integerValue];
    return [NSString stringWithFormat:@"%@ — %@%% · %@%@", str(o[@"text"]), o[@"percent"],
        self.rgQuiz ? RGPlural(n, @"%ld answer", @"%ld answers") : RGPlural(n, @"%ld vote", @"%ld votes"),
        self.rgQuiz && [o[@"correct"] boolValue] ? @" ✓" : @""];
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self titleFor:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self titleFor:section], YES);
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    NSNumber *i = self.rgOptions[indexPath.section][@"i"];
    NSArray *list = self.rgVoters[i];
    if (!list || (NSUInteger)indexPath.row >= list.count) {
        cell.textLabel.text = list ? RGL(@"Show More") : RGL(@"Loading...");
        cell.textLabel.textColor = list ? RGColor(0x2481cc, 0x6fb0f0) : RGColor(0x8c8c8c, 0x8b96a2);
        cell.selectionStyle = list ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        return cell;
    }
    NSDictionary *v = list[indexPath.row];
    cell.textLabel.text = str(v[@"name"]);
    NSString *url = str(v[@"photo"]);
    UIImage *pic = url.length ? [RGImages cachedCircle:url side:30] : nil;
    cell.imageView.image = pic ?: [RGFormat avatarForTitle:str(v[@"name"]) colorId:(v[@"color"] ? [v[@"color"] integerValue] : -1)
        chatId:[v[@"id"] longLongValue] saved:NO side:30];
    if (url.length && !pic) {
        __weak UITableView *weakTable = tableView;
        [RGImages circle:url side:30 done:^(UIImage *image) { if (image) [weakTable reloadData]; }];
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSNumber *i = self.rgOptions[indexPath.section][@"i"];
    NSArray *list = self.rgVoters[i];
    if (!list) return;
    if ((NSUInteger)indexPath.row >= list.count) {
        [self load:i from:[self.rgNext[i] integerValue]];
        return;
    }
    NSDictionary *v = list[indexPath.row];
    [RGInfoViewController openSender:@{ @"senderId": v[@"id"] ?: @0, @"senderChat": v[@"chat"] ?: @NO } from:self];
}

@end

#pragma mark - making a poll

enum { kQuestion, kDescription, kOptions, kSettings, kQuiz, kDuration, kComposeSections };
static const NSInteger kMaxOptions = 10;

@interface RGPollComposeViewController () <UITextFieldDelegate, UIActionSheetDelegate>
@property (nonatomic, assign) BOOL rgChannel;
@property (nonatomic, strong) NSString *rgQuestion, *rgDescription, *rgExplanation;
@property (nonatomic, strong) NSMutableArray *rgOptionTexts;
@property (nonatomic, strong) NSMutableDictionary *rgSwitches;   // key -> UISwitch
@property (nonatomic, assign) NSInteger rgCorrect, rgPeriod;
@end

static NSArray *settingRows(BOOL channel) {
    NSMutableArray *rows = [NSMutableArray array];
    if (!channel) [rows addObject:@[@"public", RGL(@"Show Who Voted")]];
    [rows addObject:@[@"multiple", RGL(@"Multiple Answers")]];
    if (!channel) [rows addObject:@[@"adding", RGL(@"Allow Adding Options")]];
    [rows addObject:@[@"revote", RGL(@"Allow Changing the Vote")]];
    [rows addObject:@[@"shuffle", RGL(@"Shuffle Options")]];
    [rows addObject:@[@"quiz", RGL(@"Quiz Mode")]];
    return rows;
}

static NSArray *durations(void) {
    return @[@[@0, RGL(@"No Limit")], @[@300, RGL(@"5 Minutes")], @[@3600, RGL(@"1 Hour")], @[@21600, RGL(@"6 Hours")], @[@86400, RGL(@"1 Day")], @[@604800, RGL(@"1 Week")]];
}

@implementation RGPollComposeViewController

- (id)initWithChannel:(BOOL)channel {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.rgChannel = channel;
        self.title = RGL(@"New Poll");
        self.rgQuestion = self.rgDescription = self.rgExplanation = @"";
        self.rgOptionTexts = [NSMutableArray arrayWithObjects:@"", @"", nil];
        self.rgSwitches = [NSMutableDictionary dictionary];
        for (NSArray *r in settingRows(channel)) {
            UISwitch *s = [[UISwitch alloc] init];
            s.on = [r[0] isEqual:@"revote"];
            [s addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
            self.rgSwitches[r[0]] = s;
        }
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Send") style:UIBarButtonItemStyleDone target:self action:@selector(send)];
}

- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (BOOL)isQuiz { return ((UISwitch *)self.rgSwitches[@"quiz"]).on; }

- (void)switched:(UISwitch *)s {
    // A quiz has one answer and no changing it.
    if (s == self.rgSwitches[@"quiz"] && s.on) {
        [self.rgSwitches[@"multiple"] setOn:NO animated:YES];
        [self.rgSwitches[@"revote"] setOn:NO animated:YES];
    }
    if ((s == self.rgSwitches[@"multiple"] || s == self.rgSwitches[@"revote"]) && s.on) [self.rgSwitches[@"quiz"] setOn:NO animated:YES];
    if (s == self.rgSwitches[@"adding"] && s.on) [self.rgSwitches[@"public"] setOn:YES animated:YES];
    if (s == self.rgSwitches[@"public"] && !s.on) [self.rgSwitches[@"adding"] setOn:NO animated:YES];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:kQuiz] withRowAnimation:UITableViewRowAnimationFade];
}

- (NSArray *)filledOptions {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *t in self.rgOptionTexts) {
        NSString *s = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (s.length) [a addObject:s];
    }
    return a;
}

- (void)send {
    [self.view endEditing:YES];
    NSString *q = [self.rgQuestion stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray *options = [self filledOptions];
    NSString *problem = !q.length ? RGL(@"Type a question.") : options.count < 2 ? RGL(@"Add at least two options.") :
        ([self isQuiz] && self.rgCorrect >= (NSInteger)options.count) ? RGL(@"Choose the right answer.") : nil;
    if (problem) {
        [[[UIAlertView alloc] initWithTitle:nil message:problem delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:options options:0 error:NULL];
    NSMutableDictionary *f = [@{ @"question": q, @"description": self.rgDescription ?: @"",
        @"options": [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] ?: @"[]",
        @"correct": [@(self.rgCorrect) description], @"explanation": self.rgExplanation ?: @"",
        @"period": [@(self.rgPeriod) description] } mutableCopy];
    for (NSString *key in self.rgSwitches) f[key] = ((UISwitch *)self.rgSwitches[key]).on ? @"1" : @"0";
    if (self.onSend) self.onSend(f);
}

#pragma mark table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return kComposeSections; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    switch (section) {
        case kOptions: return self.rgOptionTexts.count;
        case kSettings: return settingRows(self.rgChannel).count;
        case kQuiz: return [self isQuiz] ? 2 : 0;
        default: return 1;
    }
}

- (NSString *)titleFor:(NSInteger)section {
    switch (section) {
        case kQuestion: return RGL(@"Question");
        case kDescription: return RGL(@"Description");
        case kOptions: return RGL(@"Options");
        case kSettings: return RGL(@"Settings");
        case kQuiz: return [self isQuiz] ? RGL(@"Right Answer") : nil;
        case kDuration: return RGL(@"Duration");
    }
    return nil;
}

- (NSString *)footFor:(NSInteger)section {
    if (section == kOptions) return [NSString stringWithFormat:RGL(@"Up to %ld options."), (long)kMaxOptions];
    if (section == kSettings) return self.rgChannel ? RGL(@"Polls in channels are anonymous.") : RGL(@"Adding options works only when voters are shown.");
    return nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section { return RGGroupTitleView([self titleFor:section], YES, NULL); }
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return [self titleFor:section] ? RGGroupTitleHeight([self titleFor:section], YES) : 1; }
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section { return RGGroupTitleView([self footFor:section], NO, NULL); }
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section { return [self footFor:section] ? RGGroupTitleHeight([self footFor:section], NO) : 1; }

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (UITextField *)fieldIn:(UITableViewCell *)cell text:(NSString *)text placeholder:(NSString *)placeholder tag:(NSInteger)tag max:(NSInteger)max {
    UITextField *field = [[UITextField alloc] initWithFrame:CGRectInset(cell.contentView.bounds, 10, 0)];
    field.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    field.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    field.text = text;
    field.placeholder = placeholder;
    field.tag = tag;
    field.font = [UIFont systemFontOfSize:16];
    field.returnKeyType = UIReturnKeyNext;
    field.clearButtonMode = UITextFieldViewModeWhileEditing;
    field.delegate = self;
    [field addTarget:self action:@selector(edited:) forControlEvents:UIControlEventEditingChanged];
    RGStyleField(field);
    [cell.contentView addSubview:field];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    (void)max;
    return field;
}

// Tags: 1 question, 2 description, 3 explanation, 100 + n option n.
- (NSInteger)maxFor:(NSInteger)tag { return tag == 1 ? 255 : tag == 2 ? 1024 : tag == 3 ? 200 : 100; }

- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string {
    return field.text.length - range.length + string.length <= (NSUInteger)[self maxFor:field.tag];
}

- (void)edited:(UITextField *)field {
    NSString *t = field.text ?: @"";
    if (field.tag == 1) self.rgQuestion = t;
    else if (field.tag == 2) self.rgDescription = t;
    else if (field.tag == 3) self.rgExplanation = t;
    else if (field.tag >= 100) {
        NSInteger n = field.tag - 100;
        if (n < (NSInteger)self.rgOptionTexts.count) self.rgOptionTexts[n] = t;
        // Typing in the last one makes room for another (up to 10).
        if (n == (NSInteger)self.rgOptionTexts.count - 1 && t.length && self.rgOptionTexts.count < kMaxOptions) {
            [self.rgOptionTexts addObject:@""];
            [self.tableView insertRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:self.rgOptionTexts.count - 1 inSection:kOptions]] withRowAnimation:UITableViewRowAnimationFade];
        }
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    NSInteger next = field.tag == 1 ? 2 : field.tag == 2 ? 100 : field.tag >= 100 ? field.tag + 1 : 0;
    UIView *v = next ? [self.tableView viewWithTag:next] : nil;
    if ([v isKindOfClass:[UITextField class]]) [v becomeFirstResponder];
    else [field resignFirstResponder];
    return NO;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    switch (indexPath.section) {
        case kQuestion:
            [self fieldIn:cell text:self.rgQuestion placeholder:RGL(@"Ask a question") tag:1 max:255];
            break;
        case kDescription:
            [self fieldIn:cell text:self.rgDescription placeholder:RGL(@"Description (optional)") tag:2 max:1024];
            break;
        case kOptions:
            [self fieldIn:cell text:self.rgOptionTexts[indexPath.row]
              placeholder:indexPath.row < 2 ? RGL(@"Option") : RGL(@"Add an option") tag:100 + indexPath.row max:100];
            break;
        case kSettings: {
            NSArray *r = settingRows(self.rgChannel)[indexPath.row];
            cell.textLabel.text = r[1];
            cell.accessoryView = self.rgSwitches[r[0]];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            break;
        }
        case kQuiz:
            if (indexPath.row == 0) {
                NSArray *options = [self filledOptions];
                cell.textLabel.text = RGL(@"Right Answer");
                cell.detailTextLabel.text = self.rgCorrect < (NSInteger)options.count ? options[self.rgCorrect] : RGL(@"Choose");
                cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            } else {
                [self fieldIn:cell text:self.rgExplanation placeholder:RGL(@"Explanation (optional)") tag:3 max:200];
            }
            break;
        case kDuration:
            cell.textLabel.text = RGL(@"Ends After");
            for (NSArray *d in durations()) if ([d[0] integerValue] == self.rgPeriod) cell.detailTextLabel.text = d[1];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            break;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.view endEditing:YES];
    if (indexPath.section == kQuiz && indexPath.row == 0) {
        NSArray *options = [self filledOptions];
        if (!options.count) return;
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"The right answer") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        for (NSString *o in options) [sheet addButtonWithTitle:o];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        sheet.tag = 1;
        [sheet showInView:self.view];
    } else if (indexPath.section == kDuration) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"The poll ends after") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        for (NSArray *d in durations()) [sheet addButtonWithTitle:d[1]];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        sheet.tag = 2;
        [sheet showInView:self.view];
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0) return;
    if (sheet.tag == 1) self.rgCorrect = index;
    else if (sheet.tag == 2 && index < (NSInteger)durations().count) self.rgPeriod = [durations()[index][0] integerValue];
    [self.tableView reloadData];
}

@end
