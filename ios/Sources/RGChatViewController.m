#import "RGChatViewController+Private.h"
#import "RGPerf.h"
#import "RGAlert.h"
#import "RGFiles.h"
#import "RGJSON.h"

BOOL rgPremium;   // the account has Premium (from the chat answers, 1.4.4)

@implementation RGSwapChooser

+ (void)showIn:(UIView *)host items:(NSArray *)items picked:(void (^)(long long messageId))picked {
    RGSwapChooser *c = [[RGSwapChooser alloc] initWithFrame:host.bounds];
    c.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    c.picked = picked;
    c.backgroundColor = [UIColor colorWithWhite:0 alpha:0.4];
    CGFloat w = host.bounds.size.width, side = floorf((w - 20 - 3 * 6) / 4);
    NSInteger rows = (items.count + 3) / 4;
    CGFloat h = 40 + rows * (side + 6) + 6 + 54;
    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(0, host.bounds.size.height - h, w, h)];
    panel.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleWidth;
    panel.backgroundColor = RGColor(0xf4f4f4, 0x1e252d);
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, w - 20, 20)];
    title.text = RGL(@"Tap the one to replace");
    title.textAlignment = NSTextAlignmentCenter;
    title.font = [UIFont boldSystemFontOfSize:15];
    title.textColor = RGColor(0x4d4d4d, 0xaab3bc);
    title.backgroundColor = [UIColor clearColor];
    [panel addSubview:title];
    NSMutableArray *ids = [NSMutableArray array];
    [items enumerateObjectsUsingBlock:^(NSDictionary *it, NSUInteger i, BOOL *stop) {
        CGRect f = CGRectMake(10 + (i % 4) * (side + 6), 40 + (i / 4) * (side + 6), side, side);
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = f;
        b.tag = i;
        b.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.3];
        b.imageView.contentMode = UIViewContentModeScaleAspectFill;
        b.clipsToBounds = YES;
        NSDictionary *photo = it[@"photo"];
        NSString *mini = RGStrOrNil(photo[@"mini"]);
        if (mini.length) [b setImage:[RGImages mini:mini size:f.size corners:UIEdgeInsetsZero] forState:UIControlStateNormal];
        NSString *src = RGStrOrNil(photo[@"src"]);
        if (src.length) {
            __weak UIButton *weakB = b;
            [RGImages photo:src size:f.size corners:UIEdgeInsetsZero done:^(UIImage *image) {
                if (image) [weakB setImage:image forState:UIControlStateNormal];
            }];
        }
        if ([it[@"video"] boolValue]) {
            UILabel *v = [[UILabel alloc] initWithFrame:CGRectMake(4, side - 20, 26, 16)];
            v.text = @"▶";
            v.font = [UIFont systemFontOfSize:11];
            v.textAlignment = NSTextAlignmentCenter;
            v.textColor = [UIColor whiteColor];
            v.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
            v.layer.cornerRadius = 4;
            v.userInteractionEnabled = NO;
            [b addSubview:v];
        }
        [b addTarget:c action:@selector(tilePicked:) forControlEvents:UIControlEventTouchUpInside];
        [panel addSubview:b];
        [ids addObject:it[@"id"] ?: @0];
    }];
    c.rgIds = ids;
    UIButton *cancel = [UIButton buttonWithType:UIButtonTypeRoundedRect];
    cancel.frame = CGRectMake(10, h - 50, w - 20, 42);
    cancel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [cancel setTitle:RGL(@"Cancel") forState:UIControlStateNormal];
    cancel.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [cancel addTarget:c action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:cancel];
    [c addSubview:panel];
    c.rgPanel = panel;
    [host addSubview:c];
    c.alpha = 0;
    panel.transform = CGAffineTransformMakeTranslation(0, h);
    [UIView animateWithDuration:0.25 animations:^{ c.alpha = 1; panel.transform = CGAffineTransformIdentity; }];
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
    // (A tap on the dimmed part: Cancel.)
    if (!CGRectContainsPoint(self.rgPanel.frame, [[touches anyObject] locationInView:self])) [self dismiss];
}

- (void)tilePicked:(UIButton *)b {
    long long mid = b.tag < (NSInteger)self.rgIds.count ? [self.rgIds[b.tag] longLongValue] : 0;
    void (^picked)(long long) = self.picked;
    [self dismiss];
    if (mid && picked) picked(mid);
}

- (void)dismiss {
    self.picked = nil;
    [UIView animateWithDuration:0.2 animations:^{
        self.alpha = 0;
        self.rgPanel.transform = CGAffineTransformMakeTranslation(0, self.rgPanel.bounds.size.height);
    } completion:^(BOOL done) { [self removeFromSuperview]; }];
}

@end

@implementation RGTitleBox
// (1.18.0) iOS 6's bar shrinks a title view to what was free at some
// moment (a longer Back title, Select's items) and never widens it again,
// so "last seen 11 minutes ago" ended in "..." with room on both sides:
// the box takes all the room between the bar's left and right items,
// centered.
- (void)setFrame:(CGRect)frame {
    UIView *bar = self.superview;
    CGFloat W = [bar isKindOfClass:[UINavigationBar class]] ? bar.bounds.size.width : 0;
    if (W > 0) {
        CGFloat left = 0, right = 0;
        for (UIView *v in bar.subviews) {
            if (v == self || v.hidden || v.alpha < 0.05 || v.frame.size.width >= W - 1 || v.frame.size.height < 10) continue;
            if (CGRectGetMidX(v.frame) < W / 2) left = MAX(left, CGRectGetMaxX(v.frame));
            else right = MAX(right, W - v.frame.origin.x);
        }
        CGFloat inset = MAX(left, right) + 6;
        if (W - 2 * inset > frame.size.width) {
            frame.origin.x = inset;
            frame.size.width = W - 2 * inset;
        }
    }
    [super setFrame:frame];
}

- (void)didMoveToSuperview {
    [super didMoveToSuperview];
    self.frame = self.frame;   // (once in the bar: the room there)
}

- (void)layoutSubviews {
    [super layoutSubviews];
    for (UIView *v in self.subviews) {
        CGRect f = v.frame;
        f.origin.x = 0;
        f.size.width = self.bounds.size.width;
        v.frame = f;
    }
}
@end

@implementation RGChatViewController {
    CGPoint _rgTapPoints[2];   // (1.21.2: the double tap's last two taps)
}

// Chats seen before (0.5.5): their last answer (newest messages) is kept on
// disk (RGCache), so a chat opens on it at once, also offline, and then
// refreshes. The last few chats also keep their measured rows in memory,
// so reopening one needs no measuring at all. Memory goes on a memory
// warning; both go at log out.
static NSMutableDictionary *rowsCache;   // chat id (or "id-topic=5") -> rows
static NSMutableArray *rowsCacheOrder;
static const NSUInteger kMemoryChats = 8, kCachedMessages = 100;

+ (void)clearMemory {
    [rowsCache removeAllObjects];
    [rowsCacheOrder removeAllObjects];
}

// 1.10.0: another account went live.
+ (void)accountChanged {
    [self clearMemory];
    rgPremium = NO;
}

+ (void)clearCache {
    [self clearMemory];
    [RGCache clear];
}

+ (void)initialize {
    if (self != [RGChatViewController class]) return;
    rowsCache = [NSMutableDictionary dictionary];
    rowsCacheOrder = [NSMutableArray array];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(clearMemory)
        name:UIApplicationDidReceiveMemoryWarningNotification object:nil];
}

// The answer as it stands now (newest kCachedMessages, nothing unsent).
- (NSDictionary *)answerToKeep {
    if (!self.rgLastAnswer || !self.rgMessages.count) return nil;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSDictionary *m in self.rgMessages) if (![m[@"state"] isEqual:@"sending"] && !m[@"uid"]) [keep addObject:m];
    BOOL cut = keep.count > kCachedMessages;
    if (cut) [keep removeObjectsInRange:NSMakeRange(0, keep.count - kCachedMessages)];
    NSMutableDictionary *answer = [self.rgLastAnswer mutableCopy];
    answer[@"messages"] = keep;
    if (cut || self.rgOlderLoaded) answer[@"hasOlder"] = @YES;
    [answer removeObjectForKey:@"version"];   // (the next load is a full one)
    return answer;
}

// Kept: whole chats and (1.4.3) topics, not comments.
- (BOOL)keepable {
    return !self.rgThread.length || [self.rgThread hasPrefix:@"topic="];
}

- (id)rowsKey {
    return self.rgThread.length ? [NSString stringWithFormat:@"%lld-%@", self.rgChatId, self.rgThread] : @(self.rgChatId);
}

- (void)saveToCache {
    RGPERF("chat.saveToCache");
    if (![self keepable] || self.rgAround) return;   // (only newest messages are kept)
    NSDictionary *answer = [self answerToKeep];
    if (!answer) return;
    [RGCache saveChat:self.rgChatId thread:self.rgThread answer:answer];
    self.rgSavedAt = [NSDate timeIntervalSinceReferenceDate];
    id key = [self rowsKey];
    rowsCache[key] = @{ @"rows": self.rgRows ?: @[], @"look": self.rgRowsLook ?: @"" };   // (1.19.0: rows hold the look's colors)
    [rowsCacheOrder removeObject:key];
    [rowsCacheOrder addObject:key];
    while (rowsCacheOrder.count > kMemoryChats) {
        [rowsCache removeObjectForKey:rowsCacheOrder[0]];
        [rowsCacheOrder removeObjectAtIndex:0];
    }
}

+ (UIViewController *)screenFor:(NSDictionary *)chat {
    if ([chat[@"forum"] boolValue]) return [[RGTopicsViewController alloc] initWithChat:chat];
    return [[RGChatViewController alloc] initWithChat:chat];
}

- (id)initWithChat:(NSDictionary *)chat thread:(NSString *)thread {
    return [self initWithChat:chat thread:thread lastRead:0];
}

- (id)initWithChat:(NSDictionary *)chat thread:(NSString *)thread lastRead:(long long)lastRead {
    if ((self = [self initWithChat:chat])) {
        _rgThread = [thread copy];
        // (The row's line is the whole chat's; a topic's comes from its
        // own row (1.6.2), else it opened at the bottom, then jumped.)
        _rgUnreadAfter = lastRead;
        if ([self isComments]) _rgTitleText = RGL(@"Comments");
    }
    return self;
}

// A post's comments (not a topic).
- (BOOL)isComments {
    return [self.rgThread hasPrefix:@"thread="];
}

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super init])) {
        _rgChatId = [chat[@"id"] longLongValue];
        _rgMeasured = [NSMutableDictionary dictionary];
        _rgTitleText = [chat[@"title"] copy];
        _rgColor = chat[@"color"] && chat[@"color"] != [NSNull null] ? [chat[@"color"] integerValue] : -1;
        _rgSaved = [chat[@"saved"] boolValue];
        _rgPhotoURL = [chat[@"photo"] isKindOfClass:[NSString class]] ? [chat[@"photo"] copy] : nil;
        _rgChatRow = chat;
        // Where the "Unread messages" line goes, from the list (0.7.5), so
        // the chat opens there at once instead of at the bottom first.
        _rgUnreadAfter = [chat[@"lastRead"] longLongValue];
        _rgUnreadAtOpen = [chat[@"unread"] integerValue];
        _rgNetStale = YES;   // (kept data until the first answer: "Updating...")
        _rgMessages = @[];
        _rgRows = [NSMutableArray array];
        _rgTrail = [NSMutableArray array];
        _rgAttachments = [NSMutableArray array];
        _rgDraftSaved = @"|0|";
        self.hidesBottomBarWhenPushed = YES;
        // 1.3.0: sending goes through the outbox.
        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(outboxChanged:) name:RGOutboxChanged object:nil];
        [nc addObserver:self selector:@selector(messageGone:) name:RGMessageGone object:nil];   // (1.22.3)
        [nc addObserver:self selector:@selector(outboxSent:) name:RGOutboxSent object:nil];
        [nc addObserver:self selector:@selector(outboxFailed:) name:RGOutboxFailed object:nil];
        [nc addObserver:self selector:@selector(attachmentChanged:) name:RGAttachmentChanged object:nil];
    }
    return self;
}

// The table and the field don't retain their delegate (iOS 6): an animated
// scroll still running after Back (e.g. the one after sending) called this
// screen after it was gone and crashed the app (0.1.0).
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    // Picked but not sent: their files go.
    for (NSMutableDictionary *a in _rgAttachments) if (![a[@"queued"] boolValue]) [[RGOutbox shared] drop:a];
    self.rgTable.delegate = nil;
    self.rgTable.dataSource = nil;
    self.rgInput.onChange = nil;
    self.rgInput.onHeight = nil;
}

// (In a thread, every request names it.)
- (NSString *)path:(NSString *)sub {
    NSString *p = [NSString stringWithFormat:@"/api/v1/chat/%lld%@", self.rgChatId, sub];
    if (!self.rgThread.length) return p;
    return [p stringByAppendingFormat:@"%@%@", [p rangeOfString:@"?"].location == NSNotFound ? @"?" : @"&", self.rgThread];
}

#pragma mark - view

// (1.10.0: another account went live: this screen is done.)
- (void)accountGone {
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [self.rgDragTimer invalidate];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)loadView {
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountGone) name:RGAccountChanged object:nil];
    // 1.19.0: the chat's own look (as kept) before anything is drawn.
    // (1.22.2: read once here, kept for below: two reads of the same file
    // took 20-100 ms of opening a chat.)
    NSDictionary *kept = [self keepable] ? [RGCache chat:self.rgChatId thread:self.rgThread] : nil;
    if ([self keepable]) self.rgLook = RGDict(kept[@"look"]);
    [RGAppearance useChatLook:self.rgLook];
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    view.backgroundColor = RGChatBackground();
    self.view = view;
    CGRect b = view.bounds;
    // The background, fixed behind the list (the list and its rows are
    // clear over a picture).
    RGBackdrop *backdrop = [[RGBackdrop alloc] initWithFrame:b];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [view addSubview:backdrop];
    self.rgBackdrop = backdrop;

    UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - kBarHeight) style:UITableViewStylePlain];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.backgroundColor = [UIColor clearColor];
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.dataSource = self;
    t.delegate = self;
    t.contentInset = UIEdgeInsetsMake(4, 0, 6, 0);
    [view addSubview:t];
    self.rgTable = t;
    // A tap picks a message while selecting (1.6.0; off otherwise).
    UITapGestureRecognizer *selectTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(selectTapped:)];
    selectTap.enabled = NO;
    [t addGestureRecognizer:selectTap];
    self.rgSelectTap = selectTap;
    // 1.10.4: a tap on a name in a service line ("Bob added Alice") opens
    // that person (rows don't say where they were tapped).
    UITapGestureRecognizer *nameTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(serviceTapped:)];
    nameTap.cancelsTouchesInView = NO;
    [t addGestureRecognizer:nameTap];
    // 1.10.5: a double tap reacts with the quick reaction (Settings); the
    // single tap's menu waits a moment for it.
    UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(doubleTapped:)];
    twice.numberOfTapsRequired = 2;
    twice.cancelsTouchesInView = NO;
    twice.delaysTouchesEnded = NO;   // (else every tap in the list ended late)
    twice.delegate = self;   // (1.21.2: not on buttons, taps close together)
    self.rgDoubleTap = twice;
    [t addGestureRecognizer:twice];
    // Holding a message starts selecting with it (1.6.0, like Telegram).
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(messageHeld:)];
    hold.minimumPressDuration = 0.45;
    [t addGestureRecognizer:hold];

    // Seen before: its kept answer (and rows) instead of the loader.
    self.rgCachedAnswer = kept;
    // Kept messages that end before the unread ones can't show the line:
    // the loader instead, and the chat opens at it with the answer.
    NSArray *keptMessages = self.rgCachedAnswer[@"messages"];
    if (self.rgUnreadAfter && [keptMessages isKindOfClass:[NSArray class]] &&
        [[keptMessages lastObject][@"id"] longLongValue] <= self.rgUnreadAfter) self.rgCachedAnswer = nil;
    // (1.4.4: a kept answer without messages, Telegram's slow moment, isn't
    // something to show: the loader until a real one comes.)
    if (![keptMessages isKindOfClass:[NSArray class]] || !keptMessages.count) self.rgCachedAnswer = nil;
    if (!self.rgCachedAnswer) {
        UIView *skeleton = [self loadingView:t.frame];
        [view addSubview:skeleton];
        self.rgSkeleton = skeleton;
    }

    // The send bar: a field and a Send button, iOS 6 style.
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, b.size.height - kBarHeight, b.size.width, kBarHeight)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    UIImageView *barBack = [[UIImageView alloc] initWithFrame:bar.bounds];
    barBack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    barBack.image = [self barImage];
    [bar addSubview:barBack];

    // The strip over the box (0.4.1): "Reply to Name" / "Edit message" /
    // "Forward message", a line of the message, and an X. The bar grows by
    // its height while it shows; the box and button stay at the bottom.
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kStripHeight)];
    strip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    strip.backgroundColor = [UIColor clearColor];
    strip.hidden = YES;
    UIView *stripBar = [[UIView alloc] initWithFrame:CGRectMake(10, 7, 2, kStripHeight - 10)];
    stripBar.backgroundColor = [RGFormat hex:0x3a84cf];
    [strip addSubview:stripBar];
    UILabel *stripTitle = [[UILabel alloc] initWithFrame:CGRectMake(20, 5, b.size.width - 70, 17)];
    stripTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    stripTitle.font = [UIFont boldSystemFontOfSize:13];
    stripTitle.textColor = [RGFormat hex:0x3a84cf];
    stripTitle.backgroundColor = [UIColor clearColor];
    [strip addSubview:stripTitle];
    UILabel *stripText = [[UILabel alloc] initWithFrame:CGRectMake(20, 21, b.size.width - 70, 17)];
    stripText.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    stripText.font = [UIFont systemFontOfSize:13];
    stripText.textColor = RGColor(0x4d4d4d, 0xaab3bc);
    stripText.backgroundColor = [UIColor clearColor];
    [strip addSubview:stripText];
    UIImageView *stripThumb = [[UIImageView alloc] initWithFrame:CGRectMake(18, 5, 30, 30)];
    stripThumb.hidden = YES;
    [strip addSubview:stripThumb];
    self.rgStripThumb = stripThumb;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(b.size.width - 44, 0, 44, kStripHeight);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close setTitle:@"\u2715" forState:UIControlStateNormal];
    [close setTitleColor:[UIColor colorWithWhite:0.5 alpha:1] forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17];
    close.accessibilityLabel = RGL(@"Cancel");
    [close addTarget:self action:@selector(cancelMode) forControlEvents:UIControlEventTouchUpInside];
    // (1.13.0) A tap on the rest of it: its options.
    UIButton *options = [UIButton buttonWithType:UIButtonTypeCustom];
    options.frame = CGRectMake(0, 0, b.size.width - 44, kStripHeight);
    options.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [options addTarget:self action:@selector(stripTapped) forControlEvents:UIControlEventTouchUpInside];
    [strip addSubview:options];
    [strip addSubview:close];
    [bar addSubview:strip];
    self.rgStrip = strip;
    self.rgStripTitle = stripTitle;
    self.rgStripText = stripText;

    // The paperclip (1.1.17: one button, for room in the box): Take Photo
    // or Video / Choose Existing (several photos and videos at once).
    UIButton *clip = [UIButton buttonWithType:UIButtonTypeCustom];
    clip.frame = CGRectMake(2, 5, 34, 34);
    clip.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    clip.accessibilityLabel = RGL(@"Attach");
    [clip setImage:[self clipImage:RGColor(0x7d8c9b, 0x8b96a2)] forState:UIControlStateNormal];
    [clip setImage:[self clipImage:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateHighlighted];
    [clip addTarget:self action:@selector(attachTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:clip];
    self.rgAttachButton = clip;
    // 1.22.3: a bot's commands: a round button like Send's, with "≡"
    // (Telegram's), at the bar's left.
    UIButton *menu = [UIButton buttonWithType:UIButtonTypeCustom];
    menu.frame = CGRectMake(4, 5, 34, 34);
    menu.autoresizingMask = UIViewAutoresizingFlexibleTopMargin;
    menu.accessibilityLabel = RGL(@"Menu");
    [menu setImage:[RGFormat roundButtonWith:@"menu"] forState:UIControlStateNormal];
    menu.adjustsImageWhenHighlighted = YES;
    menu.hidden = YES;
    [menu addTarget:self action:@selector(menuTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:menu];
    self.rgMenuButton = menu;

    // Picked photos and videos (0.9.8): a row of small pictures over the box.
    UIScrollView *attach = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kAttachHeight)];
    attach.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    attach.showsHorizontalScrollIndicator = NO;
    attach.hidden = YES;
    [bar addSubview:attach];
    self.rgAttach = attach;

    // "N scheduled messages" (0.9.8): opens the list.
    UIButton *sched = [UIButton buttonWithType:UIButtonTypeCustom];
    sched.frame = CGRectMake(0, 0, b.size.width, kSchedHeight);
    sched.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    sched.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [sched setTitleColor:RGColor(0x2a74c4, 0x8fc1f2) forState:UIControlStateNormal];
    [sched setTitleColor:RGColor(0x9aa8bd, 0x3a5878) forState:UIControlStateHighlighted];
    [sched addTarget:self action:@selector(openScheduled) forControlEvents:UIControlEventTouchUpInside];
    // The text sits a little low: the box below has its own 7 pt above it,
    // so the gaps over and under the line come out even. A clock before it.
    sched.contentEdgeInsets = UIEdgeInsetsMake(6, 0, 0, 0);
    sched.titleEdgeInsets = UIEdgeInsetsMake(0, 5, 0, -5);
    sched.adjustsImageWhenHighlighted = NO;
    [sched setImage:[self clockImage:RGColor(0x2a74c4, 0x8fc1f2)] forState:UIControlStateNormal];
    [sched setImage:[self clockImage:RGColor(0x9aa8bd, 0x3a5878)] forState:UIControlStateHighlighted];
    sched.hidden = YES;
    [bar addSubview:sched];

    // A bot's keyboard (1.10.5), over the box.
    UIScrollView *keys = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, 0)];
    keys.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    keys.hidden = YES;
    keys.alwaysBounceVertical = NO;
    [bar addSubview:keys];
    self.rgKeys = keys;
    self.rgSchedLink = sched;

    // The box between the paperclip and the smiley (1.1.17). 1.6.0: it
    // grows with the text (Return adds a line, Send sends) and takes
    // formatting (RGCompose).
    RGComposeBox *input = [[RGComposeBox alloc] initWithFrame:CGRectMake(40, 7, b.size.width - 40 - 4 - 32 - 4 - 34 - 6, [RGComposeBox minHeight])];
    input.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    // The smiley between the box and Send (1.1.17): stickers and GIFs.
    UIButton *smiley = [UIButton buttonWithType:UIButtonTypeCustom];
    smiley.frame = CGRectMake(b.size.width - 6 - 34 - 4 - 32, 6, 32, 32);
    smiley.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    smiley.accessibilityLabel = RGL(@"Stickers");
    smiley.adjustsImageWhenHighlighted = NO;
    [smiley setImage:[RGStickerPanel smileyImage:RGColor(0x7d8c9b, 0x8b96a2)] forState:UIControlStateNormal];
    [smiley setImage:[RGStickerPanel smileyImage:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateHighlighted];
    [smiley setImage:[RGStickerPanel smileyImage:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateSelected];
    [smiley addTarget:self action:@selector(smileyTapped) forControlEvents:UIControlEventTouchUpInside];
    self.rgSmiley = smiley;
    input.placeholder = RGL(@"Message");
    [bar addSubview:input];
    self.rgInput = input;
    [bar addSubview:smiley];

    // The round blue button with the paper plane (0.2.0, like the website).
    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(b.size.width - 6 - 34, 5, 34, 34);
    send.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    send.accessibilityLabel = RGL(@"Send");
    [send setImage:[RGFormat sendButtonImage] forState:UIControlStateNormal];
    send.showsTouchWhenHighlighted = NO;
    send.adjustsImageWhenHighlighted = YES;
    [send addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [send addTarget:self action:@selector(sendTouched) forControlEvents:UIControlEventTouchDown];
    // Holding it (0.9.5 on the website): send later.
    UILongPressGestureRecognizer *later = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(sendHeld:)];
    later.delegate = self;
    [send addGestureRecognizer:later];
    self.rgSendHold = later;
    // 1.12.0: in an empty box, holding it records (voice or video).
    UILongPressGestureRecognizer *record = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(recordHeld:)];
    record.minimumPressDuration = 0.2;
    record.allowableMovement = 10000;
    record.delegate = self;
    [send addGestureRecognizer:record];
    self.rgRecordHold = record;
    [bar addSubview:send];
    self.rgSend = send;
    [self updateSendLook];

    UILabel *block = [[UILabel alloc] initWithFrame:CGRectInset(bar.bounds, 10, 0)];
    block.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    block.backgroundColor = [UIColor clearColor];
    block.textAlignment = NSTextAlignmentCenter;
    block.font = [UIFont systemFontOfSize:14];
    block.textColor = RGColor(0x595959, 0x8b96a2);
    block.numberOfLines = 2;
    block.hidden = YES;
    [bar addSubview:block];
    self.rgBlock = block;

    // Join / Mute / Unmute (0.5.5): a full-width button instead of the box.
    UIButton *barButton = [UIButton buttonWithType:UIButtonTypeCustom];
    barButton.frame = CGRectMake(0, 0, b.size.width, kBarHeight);
    barButton.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    barButton.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    [barButton setTitleColor:[RGFormat hex:0x3a84cf] forState:UIControlStateNormal];
    [barButton setTitleColor:[RGFormat hex:0x1d5c99] forState:UIControlStateHighlighted];
    [barButton addTarget:self action:@selector(barButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    barButton.hidden = YES;
    [bar addSubview:barButton];
    self.rgBarButton = barButton;

    [view addSubview:bar];
    self.rgBar = bar;

    // Select mode's bar (1.6.0): Delete, how many, Forward.
    UIView *selectBar = [[UIView alloc] initWithFrame:bar.frame];
    selectBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    UIImageView *selectBack = [[UIImageView alloc] initWithFrame:selectBar.bounds];
    selectBack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    selectBack.image = [self barImage];
    [selectBar addSubview:selectBack];
    // (1.15.0) Reply on the left, Forward on the right, each with its
    // arrow; ✕, the count, Save and Delete went up into the header.
    UIButton *selReply = [self selectBarButton:RGL(@"Reply") icon:@"reply" right:NO];
    selReply.frame = CGRectMake(0, 0, 130, kBarHeight);
    [selReply addTarget:self action:@selector(selectReply) forControlEvents:UIControlEventTouchUpInside];
    [selectBar addSubview:selReply];
    self.rgSelectReply = selReply;
    UIButton *selForward = [self selectBarButton:RGL(@"Forward") icon:@"forward" right:YES];
    selForward.frame = CGRectMake(b.size.width - 130, 0, 130, kBarHeight);
    selForward.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [selForward addTarget:self action:@selector(selectForward) forControlEvents:UIControlEventTouchUpInside];
    [selectBar addSubview:selForward];
    self.rgSelectForward = selForward;

    // The header while selecting: ✕ and the count, Save and Delete.
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 190, 44)];
    UIButton *selClose = [UIButton buttonWithType:UIButtonTypeCustom];
    selClose.frame = CGRectMake(0, 0, 36, 44);
    selClose.accessibilityLabel = RGL(@"Cancel");
    [selClose setImage:[self selectIcon:@"close" color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [selClose addTarget:self action:@selector(endSelecting) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:selClose];
    UILabel *count = [self navLabel:[UIFont boldSystemFontOfSize:17] frame:CGRectMake(40, 11, 150, 22)];
    count.autoresizingMask = UIViewAutoresizingNone;
    count.textAlignment = NSTextAlignmentLeft;
    count.adjustsFontSizeToFitWidth = YES;
    count.minimumScaleFactor = 0.7;
    [head addSubview:count];
    self.rgSelectHead = head;
    self.rgSelectTitle = count;
    UIView *tools = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 80, 44)];
    UIButton *save = [UIButton buttonWithType:UIButtonTypeCustom];
    save.frame = CGRectMake(0, 0, 40, 44);
    save.accessibilityLabel = RGL(@"Save");
    [save setImage:[self selectIcon:@"save" color:[UIColor whiteColor]] forState:UIControlStateNormal];
    [save addTarget:self action:@selector(selectSave) forControlEvents:UIControlEventTouchUpInside];
    [tools addSubview:save];
    UIButton *trash = [UIButton buttonWithType:UIButtonTypeCustom];
    trash.frame = CGRectMake(40, 0, 40, 44);
    trash.accessibilityLabel = RGL(@"Delete");
    [trash setImage:[self selectIcon:@"delete" color:[RGFormat hex:0xff5c5c]] forState:UIControlStateNormal];
    [trash setImage:[self selectIcon:@"delete" color:[UIColor colorWithWhite:1 alpha:0.35]] forState:UIControlStateDisabled];
    [trash addTarget:self action:@selector(selectDelete) forControlEvents:UIControlEventTouchUpInside];
    [tools addSubview:trash];
    self.rgSelectTools = tools;
    self.rgSelectSaveIcon = save;
    self.rgSelectDeleteIcon = trash;
    selectBar.hidden = YES;
    [view addSubview:selectBar];
    self.rgSelectBar = selectBar;

    // The pinned banner (0.4.1): under the header, a tap shows the message.
    UIView *pinned = [[UIView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kPinnedHeight)];
    pinned.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinned.backgroundColor = RGColor(0xfafafa, 0x1b2128);
    pinned.hidden = YES;
    UIView *pinBar = [[UIView alloc] initWithFrame:CGRectMake(10, 6, 2, kPinnedHeight - 12)];
    pinBar.backgroundColor = [RGFormat hex:0x3a84cf];
    [pinned addSubview:pinBar];
    UILabel *pinTitle = [[UILabel alloc] initWithFrame:CGRectMake(20, 4, b.size.width - 30 - 34, 16)];
    pinTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinTitle.font = [UIFont boldSystemFontOfSize:13];
    pinTitle.textColor = [RGFormat hex:0x3a84cf];
    pinTitle.backgroundColor = [UIColor clearColor];
    pinTitle.text = RGL(@"Pinned message");
    [pinned addSubview:pinTitle];
    UILabel *pinText = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, b.size.width - 30 - 34, 16)];
    pinText.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinText.font = [UIFont systemFontOfSize:13];
    pinText.textColor = RGColor(0x333333, 0xe8eaed);
    pinText.backgroundColor = [UIColor clearColor];
    [pinned addSubview:pinText];
    UIView *pinLine = [[UIView alloc] initWithFrame:CGRectMake(0, kPinnedHeight - 1, b.size.width, 1)];
    pinLine.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinLine.backgroundColor = RGColor(0xc7c7c7, 0x0b0f14);
    [pinned addSubview:pinLine];
    [pinned addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(pinnedTapped)]];
    // The pin icon (1.2.0): all the pinned messages. (A UIButton: its tap
    // doesn't also reach the bar's tap.)
    UIButton *pinAll = [UIButton buttonWithType:UIButtonTypeCustom];
    pinAll.frame = CGRectMake(b.size.width - 44, 0, 44, kPinnedHeight - 1);
    pinAll.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [pinAll setImage:[self pinIcon:RGColor(0x7d8c9b, 0x8b96a2)] forState:UIControlStateNormal];
    [pinAll setImage:[self pinIcon:RGColor(0x3a84cf, 0x6fb0f0)] forState:UIControlStateHighlighted];
    [pinAll addTarget:self action:@selector(openPinnedList) forControlEvents:UIControlEventTouchUpInside];
    [pinned addSubview:pinAll];
    [view addSubview:pinned];
    self.rgPinned = pinned;
    self.rgPinnedText = pinText;
    self.rgPinTitle = pinTitle;
    [self buildSearchStrip:view];
    // 1.10.3: the floating date, the day line's look a little stronger.
    UIButton *floatDate = [UIButton buttonWithType:UIButtonTypeCustom];
    [floatDate setBackgroundImage:[RGFormat badgeImageWithColor:[RGTheme dark] ? [UIColor colorWithRed:60 / 255.0 green:76 / 255.0 blue:92 / 255.0 alpha:0.9]
        : [UIColor colorWithRed:0.45 green:0.55 blue:0.64 alpha:0.8]] forState:UIControlStateNormal];
    floatDate.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [floatDate setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [floatDate setTitleColor:[UIColor colorWithWhite:1 alpha:0.6] forState:UIControlStateHighlighted];
    floatDate.contentEdgeInsets = UIEdgeInsetsMake(3, 8, 3, 8);
    floatDate.alpha = 0;
    floatDate.hidden = YES;
    [floatDate addTarget:self action:@selector(floatDateTapped) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:floatDate];
    self.rgFloatDate = floatDate;

    // Swipe left to reply (0.4.1): only clearly sideways moves take over;
    // the table's scrolling waits until this one gives up.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    pan.delegate = self;
    [t addGestureRecognizer:pan];
    [t.panGestureRecognizer requireGestureRecognizerToFail:pan];
    self.rgPan = pan;
    // Dragging along a playing video message's ring (1.1.18): the same
    // way, so the table doesn't take the drag for scrolling.
    UIPanGestureRecognizer *ringPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ringDragged:)];
    ringPan.delegate = self;
    [t addGestureRecognizer:ringPan];
    [t.panGestureRecognizer requireGestureRecognizerToFail:ringPan];
    [pan requireGestureRecognizerToFail:ringPan];
    self.rgRingPan = ringPan;
    UIImageView *arrow = [[UIImageView alloc] initWithImage:[self replyArrowImage]];
    arrow.hidden = YES;
    [t addSubview:arrow];
    self.rgSwipeArrow = arrow;

    // The round ↓ button (0.1.1): shown when not at the bottom.
    UIButton *jump = [UIButton buttonWithType:UIButtonTypeCustom];
    jump.frame = CGRectMake(b.size.width - 50, bar.frame.origin.y - 50, 42, 42);
    jump.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    [jump setImage:[self jumpImage] forState:UIControlStateNormal];
    [jump addTarget:self action:@selector(jumpTapped) forControlEvents:UIControlEventTouchUpInside];
    jump.hidden = YES;
    // (1.8.0) How many unread messages are below, counting down while
    // reading, like Telegram.
    UIImageView *jumpBadge = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[RGFormat hex:0x3a84cf]]];
    jumpBadge.tag = 8;
    jumpBadge.hidden = YES;
    UILabel *jumpCount = [[UILabel alloc] init];
    jumpCount.tag = 9;
    jumpCount.font = [UIFont boldSystemFontOfSize:12];
    jumpCount.textColor = [UIColor whiteColor];
    jumpCount.backgroundColor = [UIColor clearColor];
    jumpCount.textAlignment = NSTextAlignmentCenter;
    [jumpBadge addSubview:jumpCount];
    [jump addSubview:jumpBadge];
    [view addSubview:jump];
    self.rgJump = jump;
    // @ and ♥ (0.7.5): unread mentions and reactions, above ↓.
    self.rgMentionButton = [self roundButton:@"mention"];
    self.rgReactionButton = [self roundButton:@"reaction"];

    // @ suggestions (0.7.5): a short list over the bar while typing "@..".
    UITableView *suggest = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, 0) style:UITableViewStylePlain];
    suggest.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    suggest.rowHeight = 40;
    suggest.dataSource = self;
    suggest.delegate = self;
    suggest.hidden = YES;
    suggest.backgroundColor = RGColor(0xffffff, 0x1b2128);
    suggest.separatorColor = RGColor(0xe1e6ea, 0x2a323c);
    [view addSubview:suggest];
    self.rgSuggest = suggest;
    // (1.22.3: holding a command puts it in the box instead of sending it.)
    UILongPressGestureRecognizer *suggestHold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(suggestHeld:)];
    [suggest addGestureRecognizer:suggestHold];
    __weak RGChatViewController *weakInputSelf = self;
    input.onChange = ^{ [weakInputSelf inputChanged]; };
    input.onHeight = ^{ [weakInputSelf inputResized]; };

    // Title and the status line ("online", "12 members") in the nav bar.
    UIView *titleView = [[RGTitleBox alloc] initWithFrame:CGRectMake(0, 0, 200, 44)];
    titleView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.rgTitleLabel = [self navLabel:[UIFont boldSystemFontOfSize:17] frame:CGRectMake(0, 4, 200, 22)];
    self.rgStatusLabel = [self navLabel:[UIFont systemFontOfSize:13] frame:CGRectMake(0, 24, 200, 16)];
    self.rgStatusLabel.textColor = [UIColor colorWithRed:0.86 green:0.90 blue:0.95 alpha:1];
    self.rgTitleLabel.text = self.rgTitleText;
    [titleView addSubview:self.rgTitleLabel];
    [titleView addSubview:self.rgStatusLabel];
    // The title and the picture open the chat's info (0.9.8).
    [titleView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openInfo)]];
    self.navigationItem.titleView = titleView;
    [self layoutTitle];

    // The chat's circle on the right of the header, like the website's
    // (letters for now; pictures come in a later release).
    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 32, 32)];
    avatar.userInteractionEnabled = YES;
    [avatar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(openInfo)]];
    self.rgHeaderAvatar = avatar;
    [self showHeaderAvatar];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:avatar];
}

// 1.10.2, Peek: laid out in the card whatever its size.
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    if (self.rgPeek) [self layoutForKeyboard];
}

- (void)showHeaderAvatar {
    NSString *url = self.rgPhotoURL;
    UIImage *pic = [RGImages cachedCircle:url side:32];
    self.rgHeaderAvatar.image = pic ?: [RGFormat avatarForTitle:self.rgTitleLabel.text ?: self.rgTitleText colorId:self.rgColor
        chatId:self.rgChatId saved:self.rgSaved side:32];
    if (url.length && !pic) {
        __weak RGChatViewController *weakSelf = self;
        [RGImages circle:url side:32 done:^(UIImage *image) {
            RGChatViewController *me = weakSelf;
            if (image && me && [me.rgPhotoURL isEqualToString:url]) me.rgHeaderAvatar.image = image;
        }];
    }
}

- (UILabel *)navLabel:(UIFont *)font frame:(CGRect)frame {
    UILabel *l = [[RGEmojiLabel alloc] initWithFrame:frame];   // (1.10.4: Telegram's emoji)
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.font = font;
    l.textColor = [UIColor whiteColor];
    l.shadowColor = [UIColor colorWithWhite:0 alpha:0.4];
    l.shadowOffset = CGSizeMake(0, -1);
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

- (void)showStatus {
    self.rgStatusLabel.text = self.rgNetText ?: self.rgServerStatus ?: @"";
    [self layoutTitle];
}

- (void)setNetText:(NSString *)text {
    if (text == self.rgNetText || [text isEqual:self.rgNetText]) return;
    self.rgNetText = text;
    [self showStatus];
}

- (void)showUpdating {
    if (self.rgFetching && self.rgNetStale && !self.rgNetOffline) [self setNetText:RGL(@"Updating...")];
}

// Without a status line (Saved Messages), the title is centered.
- (void)layoutTitle {
    BOOL two = self.rgStatusLabel.text.length > 0;
    self.rgTitleLabel.frame = CGRectMake(0, two ? 3 : 11, self.navigationItem.titleView.bounds.size.width, 22);
    self.rgStatusLabel.hidden = !two;
}

- (UIImage *)barImage {
    return [RGFormat composeBarImage:kBarHeight];
}

// A white circle with a thin edge and a gray ↓ chevron.
- (UIImage *)jumpImage {
    CGFloat side = 42;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    // The lower rim: gray on light, the dark theme's edge color there
    // (0.6.2: it showed as a light line under the button).
    [([RGTheme dark] ? RGColor(0, 0x0b0f14) : [UIColor colorWithRed:0.62 green:0.68 blue:0.74 alpha:1]) setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 2, side - 2, side - 2));
    [RGColor(0xffffff, 0x232c36) setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 1, side - 2, side - 2));
    UIBezierPath *chevron = [UIBezierPath bezierPath];
    [chevron moveToPoint:CGPointMake(13, 17)];
    [chevron addLineToPoint:CGPointMake(21, 25)];
    [chevron addLineToPoint:CGPointMake(29, 17)];
    chevron.lineWidth = 2.5;
    chevron.lineCapStyle = kCGLineCapRound;
    chevron.lineJoinStyle = kCGLineJoinRound;
    [([RGTheme dark] ? RGColor(0, 0x8b96a2) : [UIColor colorWithRed:0.47 green:0.53 blue:0.60 alpha:1]) setStroke];
    [chevron stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)jumpTapped {
    // (1.10.7: the pinned bar follows the screen again, stepping after a
    // pin's tap is over; going to the latest, it shows the latest pin.)
    self.rgPinLocked = NO;
    // Back along the reply trail first (0.9.4 on the website): 3 → 2 → 1.
    if (self.rgTrail.count) {
        long long back = [[self.rgTrail lastObject] longLongValue];
        [self.rgTrail removeLastObject];
        [self jumpTo:back];
        return;
    }
    if (self.rgPins.count > 1 && self.rgPinShown) [self showPin:0];
    if (self.rgAround) { [self goLatest]; return; }
    [self scrollToBottom:YES];
}

// From a page around a message to the newest messages, live again.
- (void)goLatest {
    self.rgAround = NO;
    self.rgWantBottom = YES;
    self.rgFetching = NO;
    [self load:YES];
}

// Shows the ↓ button when the latest messages are out of view.
- (void)updateJump {
    RGPERF("chat.updateJump");
    BOOL show = self.rgLoaded && (![self isAtBottom] || self.rgAround || self.rgTrail.count);
    if (show == !self.rgJump.hidden) return;
    self.rgJump.hidden = !show;
    [self placeButtons];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [RGAppearance useChatLook:self.rgLook];   // (1.19.0: back from another chat with a look of its own)
    // (1.8.0) What plays is from here: this chat goes on with it again.
    NSString *playing = [[RGMedia shared].currentMedia[@"url"] description];
    if ([playing hasPrefix:[NSString stringWithFormat:@"/media/%lld/", self.rgChatId]]) [RGMedia shared].upNext = nil;
    // (1.4.4: this chat's pictures and media go first.)
    NSString *focus = [NSString stringWithFormat:@"chat:%lld|%@", self.rgChatId, self.rgThread ?: @""];
    [RGImages setFocus:focus];
    [[RGMedia shared] setFocus:focus];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillShowNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(refresh) name:UIApplicationWillEnterForegroundNotification object:nil];
    [nc addObserver:self selector:@selector(audioFinished:) name:RGMediaFinished object:nil];
    [nc addObserver:self selector:@selector(audioStarted:) name:RGMediaStarted object:nil];
    // Seen recently: show it as it was at once (no loader); the load
    // below then brings it up to date.
    [nc addObserver:self selector:@selector(saveToCache) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(saveDraft) name:UIApplicationDidEnterBackgroundNotification object:nil];
    if (!self.rgLoaded && self.rgChatRow) [self showBar:self.rgChatRow];
    // The loader in the middle of the list as it really is (loadView's
    // frame is the whole screen's, before the header takes its part).
    if (self.rgSkeleton) {
        [self.view layoutIfNeeded];
        self.rgSkeleton.frame = self.rgTable.frame;
        UIView *loader = self.rgSkeleton.subviews.firstObject;
        loader.center = CGPointMake(roundf(self.rgTable.frame.size.width / 2), roundf(self.rgTable.frame.size.height / 2));
    }
    NSDictionary *cached = self.rgLoaded ? nil : self.rgCachedAnswer;
    self.rgCachedAnswer = nil;
    // Opening at the unread line or a message: no quick bottom first (it
    // jumped up from there); the loader until the kept ones are placed.
    BOOL placing = self.rgUnreadAfter || self.rgOpenAt;
    if (cached && placing && !self.rgSkeleton) {
        [self.view layoutIfNeeded];
        UIView *skeleton = [self loadingView:self.rgTable.frame];
        [self.view insertSubview:skeleton aboveSubview:self.rgTable];
        self.rgSkeleton = skeleton;
    }
    if (cached && !placing) {
        [self.view layoutIfNeeded];
        NSDictionary *keptRows = rowsCache[[self rowsKey]];
        NSArray *rows = [keptRows[@"look"] isEqual:[RGAppearance ident]] ? keptRows[@"rows"] : nil;
        NSArray *kept = RGArr(cached[@"messages"]);
        if (rows) {
            self.rgRows = [rows mutableCopy];   // (reused: nothing to measure)
            self.rgRowsLook = keptRows[@"look"];
            [self.rgTable reloadData];
        } else if (kept.count > 20) {
            // Only on disk: the newest 20 at once (little to measure), the
            // rest in the background right after.
            self.rgGroup = [cached[@"group"] boolValue];
            NSArray *last = [kept subarrayWithRange:NSMakeRange(kept.count - 20, 20)];
            NSMutableArray *quick = [self rowsFor:last];
            for (NSMutableDictionary *r in quick) [RGMessageCell prepare:r width:self.rgTable.bounds.size.width];
            self.rgMessages = last;
            self.rgRows = quick;
            [self.rgTable reloadData];
            [self scrollToBottom:NO];
        }
    }
    if (cached) [self apply:cached];
    [self load:YES];
    // (1.14.1) Back from a post's comments: the post as it is now (its
    // reactions and comment count changed meanwhile, and refreshes only
    // cover the newest messages).
    if (self.rgCommentsPost) { [self recheck:self.rgCommentsPost]; self.rgCommentsPost = 0; }
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:kPoll target:self selector:@selector(poll) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // (1.13.0) Leaving the chat (not a screen over it): its spoilers cover up again.
    if (self.isMovingFromParentViewController || ![self.navigationController.viewControllers containsObject:self]) {
        [RGPhotoTile coverSpoilers];
        // (1.13.2) Text spoilers too (rows are kept for the next visit).
        for (NSDictionary *row in self.rgRows) [(NSMutableSet *)row[@"revealed"] removeAllObjects];
    }
    // Only what viewWillAppear adds (1.4.3): the outbox's notifications
    // (from init) must stay, else after the photo picker (which makes this
    // screen disappear) an attachment's progress and "ready" never came,
    // and it showed 0% until sent.
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    for (NSString *name in @[UIKeyboardWillShowNotification, UIKeyboardWillHideNotification, UIApplicationWillEnterForegroundNotification,
                             RGMediaFinished, RGMediaStarted, UIApplicationDidEnterBackgroundNotification])
        [nc removeObserver:self name:name object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [self.rgDragTimer invalidate];   // (1.6.1: it keeps this screen)
    self.rgDragTimer = nil;
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    [self saveToCache];
    [self saveDraft];
    // (1.19.0: the next screen draws in the user's own look; a chat shown
    // again, or another one, sets its own in viewWillAppear.)
    [RGAppearance useChatLook:nil];
    // (1.8.0: what plays goes on after leaving: the Now playing strip
    // stops it. The voice and video messages after it play on.)
    // (1.10.4: only the chat it plays from: any other chat left, or a
    // peek closed, emptied the list and the next voice never started.)
    NSArray *next = [self playablesAfterCurrent];
    if (next) [RGMedia shared].upNext = next;
}

#pragma mark - keyboard

- (void)keyboardMoves:(NSNotification *)note {
    BOOL atBottom = [self isAtBottom];
    // The box got the keyboard: the sticker panel goes (its own search box
    // keeps it, short, over the keyboard).
    BOOL showing = [note.name isEqualToString:UIKeyboardWillShowNotification];
    if (showing && self.rgStickersOpen && !self.rgStickers.searching) {
        self.rgStickersOpen = NO;
        self.rgSmiley.selected = NO;
        [self.rgStickers closed];
        [self.rgStickers removeFromSuperview];
    }
    CGRect end = [self.view convertRect:[note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat covered = [note.name isEqualToString:UIKeyboardWillHideNotification] ? 0
        : MAX(0, self.view.bounds.size.height - end.origin.y);
    self.rgKeyboard = covered;
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve = [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    [UIView beginAnimations:nil context:NULL];
    [UIView setAnimationDuration:duration];
    [UIView setAnimationCurve:curve];
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    [UIView commitAnimations];
}

// 1.10.5: a bot's reply keyboard, always open over the box (like
// Telegram's in place of the keyboard): rows of buttons, scrolling past
// 3.5 rows. A tap sends the button's text; a one-time keyboard goes then.
static const CGFloat kKeyRowH = 38, kKeysTop = 8;   // (a row, the room above the first)

static UIImage *keyPressedImage(UIColor *color) {
    UIGraphicsBeginImageContext(CGSizeMake(1, 1));
    [color setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (BOOL)showsKeys {
    NSArray *rows = RGArrOrNil(self.rgBotKeys[@"rows"]);
    if (!rows.count || self.rgInput.hidden || self.rgThread.length) return NO;
    if (self.rgKeyboard > 0) return NO;   // (1.22.3: away while the keyboard is up, back when it closes)
    return !([self.rgBotKeys[@"oneTime"] boolValue] && [self.rgBotKeys[@"msg"] isEqual:self.rgKeysUsed]);
}

- (CGFloat)keysHeight {
    if (![self showsKeys]) return 0;
    return MIN([self.rgBotKeys[@"rows"] count], 3.5f) * kKeyRowH + kKeysTop;
}

- (void)buildBotKeys {
    for (UIView *v in self.rgKeys.subviews) [v removeFromSuperview];
    NSArray *rows = RGArr(self.rgBotKeys[@"rows"]);
    CGFloat w = self.rgKeys.bounds.size.width - 12;
    NSMutableArray *all = [NSMutableArray array];
    for (NSUInteger r = 0; r < rows.count; r++) {
        NSArray *row = [rows[r] isKindOfClass:[NSArray class]] ? rows[r] : @[];
        if (!row.count) continue;
        CGFloat bw = floorf((w - 4 * (row.count - 1)) / row.count);
        for (NSUInteger c = 0; c < row.count; c++) {
            NSDictionary *k = [row[c] isKindOfClass:[NSDictionary class]] ? row[c] : @{};
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(6 + c * (bw + 4), kKeysTop + r * kKeyRowH, c + 1 == row.count ? w - c * (bw + 4) : bw, kKeyRowH - 4);
            b.backgroundColor = RGColor(0xffffff, 0x2c3a48);
            b.layer.cornerRadius = 5;
            [b setBackgroundImage:keyPressedImage(RGColor(0xd5dde6, 0x3a4c5e)) forState:UIControlStateHighlighted];
            b.clipsToBounds = YES;
            RGEmojiLabel *l = [[RGEmojiLabel alloc] initWithFrame:CGRectInset(b.bounds, 6, 0)];
            l.font = [UIFont boldSystemFontOfSize:row.count > 2 ? 13 : 15];
            l.textColor = RGColor(0x1d2733, 0xe8eaed);
            l.backgroundColor = [UIColor clearColor];
            l.textAlignment = NSTextAlignmentCenter;
            l.lineBreakMode = NSLineBreakByTruncatingTail;
            l.text = RGStr(k[@"text"]);
            l.userInteractionEnabled = NO;
            [b addSubview:l];
            b.tag = all.count;
            [all addObject:k];
            [b addTarget:self action:@selector(botKeyTapped:) forControlEvents:UIControlEventTouchUpInside];
            [self.rgKeys addSubview:b];
        }
    }
    self.rgKeyButtons = all;
    self.rgKeys.contentSize = CGSizeMake(self.rgKeys.bounds.size.width, rows.count * kKeyRowH + kKeysTop);
}

- (void)botKeyTapped:(UIButton *)b {
    NSDictionary *k = b.tag < (NSInteger)self.rgKeyButtons.count ? self.rgKeyButtons[b.tag] : nil;
    if (!k) return;
    if (![k[@"kind"] isEqual:@"text"]) { [self tell:RGL(@"Retrogram can't do what this button does yet.")]; return; }
    NSString *text = RGStr(k[@"text"]);
    if (!text.length) return;
    // (Sent like typed text, through the outbox; what's in the box stays.)
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
        @"fields": @{ @"text": text }, @"attachments": @[] } mutableCopy];
    if ([self.rgBotKeys[@"oneTime"] boolValue]) {
        self.rgKeysUsed = self.rgBotKeys[@"msg"];
        [self layoutForKeyboard];
    }
    [self queueItem:item];
}

- (BOOL)showsSchedLink {
    return self.rgScheduledCount > 0 && !self.rgInput.hidden && !self.rgThread.length;
}

- (CGFloat)barHeight {
    return kBarHeight + (self.rgInput.preferredHeight - [RGComposeBox minHeight]) + (self.rgMode ? kStripHeight : 0) + (self.rgAttachments.count ? kAttachHeight : 0) +
        ([self showsSchedLink] ? kSchedHeight : 0) + [self keysHeight];
}

// The parts over the box, top down: scheduled, the strip, attachments.
- (void)layoutBarParts {
    CGFloat w = self.rgBar.bounds.size.width, y = 0;
    BOOL sched = [self showsSchedLink];
    self.rgSchedLink.hidden = !sched;
    if (sched) {
        self.rgSchedLink.frame = CGRectMake(0, y, w, kSchedHeight);
        NSString *t = RGPlural(self.rgScheduledCount, @"%ld scheduled message", @"%ld scheduled messages");
        [self.rgSchedLink setTitle:t forState:UIControlStateNormal];
        y += kSchedHeight;
    }
    CGFloat keys = [self keysHeight];
    self.rgKeys.hidden = !keys;
    if (keys) {
        self.rgKeys.frame = CGRectMake(0, y, w, keys);
        if (self.rgKeys.contentSize.width != w) [self buildBotKeys];
        y += keys;
    }
    if (self.rgMode) {
        self.rgStrip.frame = CGRectMake(0, y, w, kStripHeight);
        y += kStripHeight;
    }
    self.rgAttach.hidden = !self.rgAttachments.count;
    if (self.rgAttachments.count) self.rgAttach.frame = CGRectMake(0, y, w, kAttachHeight);
    // The box (1.6.0): as tall as its text, 7 pt over the bar's bottom.
    CGFloat h = self.rgInput.preferredHeight;
    CGRect f = self.rgInput.frame;
    self.rgInput.frame = CGRectMake(f.origin.x, [self barHeight] - 7 - h, f.size.width, h);
}

// The box grew or shrank (1.6.0): the bar with it, the list keeps its end
// in view.
- (void)inputResized {
    if (!self.rgBar) return;
    BOOL atBottom = [self isAtBottom];
    [UIView animateWithDuration:0.15 animations:^{
        [self layoutForKeyboard];
        if (atBottom) [self scrollToBottom:NO];
    }];
}

// RGNowPlayingHost (1.8.0): the strip goes under the pinned bar / search
// strip, and the messages below it.
- (CGFloat)nowPlayingOffset {
    return self.rgPinned.hidden && self.rgSearchStrip.hidden ? 0 : kPinnedHeight;
}

- (void)nowPlayingResized {
    BOOL atBottom = [self isAtBottom];
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    [RGNowPlaying hostMoved];
}

- (void)layoutForKeyboard {
    CGRect b = self.view.bounds;
    CGFloat bar = self.rgSelecting ? kBarHeight : [self barHeight];
    // (1.8.0: the Now playing strip under the pinned bar.)
    CGFloat top = [self nowPlayingOffset] + [RGNowPlaying height];
    if (self.rgPeek) {
        // (1.10.2) A peek: just the messages, no send bar; it scrolls, and
        // a tap (the card's) opens the chat: nothing in it takes touches.
        bar = 0;
        top = [self nowPlayingOffset];
        self.rgBar.hidden = YES;
        self.rgPinned.userInteractionEnabled = NO;
        self.rgTable.allowsSelection = NO;
        for (UIGestureRecognizer *g in self.rgTable.gestureRecognizers)
            if (g != self.rgTable.panGestureRecognizer && ([g isKindOfClass:[UITapGestureRecognizer class]] ||
                [g isKindOfClass:[UILongPressGestureRecognizer class]] || [g isKindOfClass:[UIPanGestureRecognizer class]])) g.enabled = NO;
    }
    // The sticker panel (1.1.17): in the keyboard's place, or short over
    // the keyboard while its search box is typed in.
    CGFloat panel = self.rgStickersOpen ? (self.rgStickers.searching ? [RGStickerPanel searchHeight] : [RGStickerPanel height]) : 0;
    CGFloat bottom = self.rgSelecting ? 0 : self.rgKeyboard + panel;
    if (self.rgStickersOpen) self.rgStickers.frame = CGRectMake(0, b.size.height - bottom, b.size.width, panel);
    self.rgBar.frame = CGRectMake(0, b.size.height - bottom - bar, b.size.width, bar);
    self.rgSelectBar.frame = self.rgBar.frame;
    if (!self.rgSelecting) [self layoutBarParts];
    [self placeButtons];
    [self layoutSuggestions];
    self.rgTable.frame = CGRectMake(0, top, b.size.width, b.size.height - bottom - bar - top);
    [self holdLine];
}

- (void)messageCell:(RGMessageCell *)cell openPack:(NSString *)set {
    __weak RGChatViewController *weakSelf = self;
    BOOL canSend = !self.rgInput.hidden && ![self.rgMode isEqualToString:@"edit"] && ![self.rgMode isEqualToString:@"forward"];
    [self.rgInput resignFirstResponder];
    [RGStickerPack showSet:set in:self.navigationController.view ?: self.view
        send:canSend ? ^(NSDictionary *fields) { [weakSelf sendPicked:fields]; } : nil];
}

#pragma mark - loading

- (void)poll {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    if (self.rgTable.isDragging || self.rgTable.isDecelerating) return; // a reload would stop the scroll
    [self load:NO];
}

- (void)refresh {
    [self load:YES];
}

- (NSString *)sinceQuery {
    // Once older messages are loaded, ask for everything from the oldest
    // shown, so a refresh keeps them.
    // 0.5.6: only the newest kWindow; older ones stay as loaded (merge:).
    static const NSUInteger kWindow = 100;
    NSArray *ms = self.rgMessages;
    if (ms.count <= kWindow) return @"";
    for (NSUInteger i = ms.count - kWindow; i < ms.count; i++) {
        if ([ms[i][@"id"] longLongValue]) return [NSString stringWithFormat:@"since=%@", ms[i][@"id"]];
    }
    return @"";
}

- (void)load:(BOOL)force {
    if (self.rgFetching || self.rgSending || self.rgLoadingOlder) return;
    // (While the outbox sends here, its answer brings the list: a poll
    // meanwhile showed the message twice, sent and still waiting.)
    if (self.rgLoaded && [[RGOutbox shared] isSendingIn:self.rgChatId]) return;
    if (self.rgAround || self.rgLoadingAround) return;   // (not live there)
    self.rgFetching = YES;
    // (Only when it takes a moment: a load failing at once doesn't flash it.)
    if (self.rgNetStale) [self performSelector:@selector(showUpdating) withObject:nil afterDelay:0.4];
    NSMutableArray *query = [NSMutableArray array];
    NSString *since = [self sinceQuery];
    if (since.length) [query addObject:since]; else [query addObject:@"n=100"];
    // 1.22.4: opened at a message that isn't here yet: the first answer
    // brings the messages around it (then older / newer while scrolling).
    long long aroundAt = !self.rgLoaded && !since.length && self.rgOpenAt && [self rowOf:self.rgOpenAt] == NSNotFound ? self.rgOpenAt : 0;
    if (aroundAt) [query addObject:[NSString stringWithFormat:@"at=%lld", aroundAt]];
    if (!force && self.rgVersion) [query addObject:[@"v=" stringByAppendingString:self.rgVersion]];
    NSString *path = [self path:query.count ? [@"?" stringByAppendingString:[query componentsJoinedByString:@"&"]] : @""];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgFetching = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showUpdating) object:nil];
        if (status == 0) {
            self.rgNetStale = self.rgNetOffline = YES;
            [self setNetText:RGL(@"Waiting for network...")];
        } else if (status == 204 || [json isKindOfClass:[NSDictionary class]]) {
            self.rgNetStale = self.rgNetOffline = NO;
            [self setNetText:nil];
        } else if (!self.rgNetOffline) {
            [self setNetText:nil];
        }
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate sessionLost];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgLoaded && error) {
                RGAlert(nil, error);
            }
            return;
        }
        // (A page around a message came meanwhile: it isn't replaced.)
        if (self.rgAround || self.rgLoadingAround) return;
        if (aroundAt && [json[@"around"] longLongValue] == aroundAt) {
            BOOL there = NO;
            for (NSDictionary *m in RGArr(json[@"messages"])) if ([m[@"id"] longLongValue] == aroundAt) there = YES;
            if (!there) {
                // (Not available: the chat as usual, and a word why.)
                self.rgOpenAt = 0;
                if (self.rgSkeleton) [self dropSkeleton];
                RGAlert(nil, RGL(@"That message isn't available any more."));
                [self load:YES];
                return;
            }
            self.rgAround = [json[@"hasNewer"] boolValue];
            self.rgOlderLoaded = YES;
            [self apply:json];
            return;
        }
        // (1.4.4: no messages and no version: Telegram didn't give them
        // this time. Nothing shown yet: the loader stays, asked again.)
        NSArray *got = RGArr(json[@"messages"]);
        // (1.22.4: 8 times at most, then the chat as it is: a chat Telegram
        // never gave messages for stayed behind the loader for good.)
        if (!got.count && ![json[@"version"] isKindOfClass:[NSString class]] && !self.rgMessages.count && self.rgSkeleton && self.rgEmptyTries++ < 8) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (self.view.window) [self load:YES];
            });
            return;
        }
        [self apply:json];
    }];
}

// A full answer (chat + messages): replaces the list.
// The send bar, or why there's none: a Join / Mute / Unmute button or a
// line of text. From an answer, or the list's row (0.5.6: so a channel
// opens with its Mute bar, not a box that changes).
- (void)showBar:(NSDictionary *)json {
    NSString *block = RGStrOrNil(json[@"block"]);
    self.rgJoin = block && [json[@"join"] boolValue];
    self.rgMuteBar = block && [json[@"mute"] boolValue];
    self.rgMuted = [json[@"muted"] boolValue];
    BOOL button = self.rgJoin || self.rgMuteBar;
    self.rgBlock.text = block;
    self.rgBlock.hidden = !block || button;
    self.rgBarButton.hidden = !button;
    if (button) [self.rgBarButton setTitle:self.rgJoin ? RGL(@"Join") : (self.rgMuted ? RGL(@"Unmute") : RGL(@"Mute")) forState:UIControlStateNormal];
    self.rgLimits = RGArr(json[@"limits"]);
    self.rgInput.hidden = self.rgSend.hidden = self.rgAttachButton.hidden = !!block;
    // (1.18.1: no stickers or GIFs where they can't be sent.)
    self.rgSmiley.hidden = block || ![self may:@"stickers"];
    if (self.rgSmiley.hidden && self.rgStickersOpen) [self closeStickers:YES];
    // (The box takes the smiley's room when it's gone.)
    if (!block) {
        CGRect f = self.rgInput.frame;
        CGFloat right = CGRectGetMinX(self.rgSmiley.hidden ? self.rgSend.frame : self.rgSmiley.frame) - 4;
        if (right - f.origin.x > 40) f.size.width = right - f.origin.x;
        self.rgInput.frame = f;
    }
    if (block) [self.rgInput resignFirstResponder];
    self.rgSendLook = nil;
    [self updateSendLook];
    [self layoutMenuButton];
}

// 1.18.1: what a restricted member (or the group's rules) allows: the
// options for the rest are left out, as in Telegram.
- (BOOL)may:(NSString *)kind { return ![self.rgLimits containsObject:kind]; }
- (BOOL)mayRecord { return [self may:@"voice"] || [self may:@"notes"]; }
- (BOOL)recordsVideo {
    if (![self may:@"notes"]) return NO;
    if (![self may:@"voice"]) return YES;
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"RGRecordVideo"];
}
// Telegram's sentence for what can't go, or nil.
- (NSString *)notAllowed:(NSString *)kind {
    if ([self may:kind]) return nil;
    NSDictionary *words = @{ @"photos": RGL(@"Sending photos is not allowed in this group"), @"videos": RGL(@"Sending videos is not allowed in this group"),
        @"files": RGL(@"Sending files is not allowed in this group"), @"voice": RGL(@"Sending voice messages is not allowed in this group"),
        @"notes": RGL(@"Sending video messages is not allowed in this group") };
    return words[kind];
}

// An answer's messages over what's loaded: from the answer's oldest message
// on, the answer is right (new, edited, deleted); older loaded messages
// stay when they reach it (0.5.6: refreshes only cover the newest ones, so
// older batches aren't cut off again, which kept jumps to old messages
// from ever arriving). With a gap between them, only the answer.
- (NSArray *)merge:(NSArray *)answer hasOlder:(BOOL *)hasOlder {
    RGPERF("chat.merge");
    if (!answer.count || !self.rgMessages.count) return answer;
    long long oldest = [answer[0][@"id"] longLongValue];
    NSMutableArray *keep = [NSMutableArray array];
    BOOL reaches = NO;
    for (NSDictionary *m in self.rgMessages) {
        long long mid = [m[@"id"] longLongValue];
        if (!mid) continue;   // (sending)
        if (mid < oldest) [keep addObject:m]; else { reaches = YES; break; }
    }
    if (!reaches || !keep.count) return answer;
    *hasOlder = self.rgHasOlder;   // (what we knew about the older ones)
    return [keep arrayByAddingObjectsFromArray:answer];
}

- (void)apply:(NSDictionary *)json {
    RGPERF("chat.apply");
    BOOL first = !self.rgLoaded;
    // 1.19.0: the chat's own look changed (or came): rows are made anew.
    if (json[@"look"] && ![RGDict(json[@"look"]) ?: @{} isEqual:self.rgLook ?: @{}]) {
        self.rgLook = RGDict(json[@"look"]);
        if (self.isViewLoaded && self.view.window) [RGAppearance useChatLook:self.rgLook];
        @synchronized (self.rgMeasured) { [self.rgMeasured removeAllObjects]; }
    }
    if (json[@"polls"]) self.rgPolls = [json[@"polls"] boolValue];
    if ([json[@"bots"] boolValue] && !self.rgCommandsAsked) [self loadCommands];   // (1.22.3)
    if (json[@"channel"]) self.rgChannel = [json[@"channel"] boolValue];
    // The server's first answer (kept ones have no version) decides where
    // the chat opens: at the "Unread messages" line, the post atop its
    // comments, or the bottom. The line then stays put while it's open.
    // (0.7.5: the list's row already says where the line is, and a search
    // result which message: then the kept answer is placed at once.)
    BOOL fromServer = json[@"version"] != nil;
    BOOL place = !self.rgPlaced && (fromServer || self.rgUnreadAfter || self.rgOpenAt);
    if (place) {
        // (1.8.0: rgPlaced is taken only when these rows show: a kept
        // answer overtaken by the server's before it showed took it, and
        // the chat opened at the bottom instead of the line / message.)
        if (fromServer && !self.rgUnreadAfter) self.rgUnreadAfter = [json[@"lastRead"] longLongValue];
        // (1.8.0) Nothing unread: what's here now is read (only newer
        // messages count on the ↓ button).
        if (fromServer && !self.rgUnreadAfter) {
            NSArray *ms = RGArr(json[@"messages"]);
            for (NSDictionary *m in ms) self.rgReadFloor = MAX(self.rgReadFloor, [m[@"id"] longLongValue]);
        }
    }
    NSArray *root = RGArrOrNil(json[@"root"]);
    if (root.count) {
        self.rgRoot = root;
        self.rgRootIds = [NSSet setWithArray:[root valueForKey:@"id"]];
    }
    // (1.14.1) The post's reactions (the channel post's) come with every
    // answer, also polls that don't bring the post itself.
    NSArray *rootReactions = RGArrOrNil(json[@"rootReactions"]);
    if (rootReactions && self.rgRoot.count && !root.count) {
        NSMutableArray *r = [self.rgRoot mutableCopy];
        NSMutableDictionary *last = [[r lastObject] mutableCopy];
        last[@"reactions"] = rootReactions;
        r[r.count - 1] = last;
        self.rgRoot = r;
    }
    // (1.14.1) A post with more than a page of comments opens at the post
    // and the first ones (like the website); newer ones load while
    // scrolling down, live once the newest are there.
    if (fromServer && [json[@"hasNewer"] boolValue]) self.rgAround = YES;
    // (1.10.4: for 8 s after we lowered a count here, Telegram's lagging
    // one doesn't bring the button back.)
    BOOL held = [NSDate timeIntervalSinceReferenceDate] < self.rgCountsHeldUntil;
    if (json[@"mentions"]) [self setUnread:held ? MIN([json[@"mentions"] integerValue], self.rgMentionsLeft) : [json[@"mentions"] integerValue] on:self.rgMentionButton];
    if (json[@"reactions"]) [self setUnread:held ? MIN([json[@"reactions"] integerValue], self.rgReactionsLeft) : [json[@"reactions"] integerValue] on:self.rgReactionButton];
    BOOL atBottom = first || [self isAtBottom];
    NSTimeInterval began = [NSDate timeIntervalSinceReferenceDate];
    self.rgLoaded = YES;
    self.rgLastAnswer = json;
    // Kept on disk now and then while open (the app may be closed here).
    if (json[@"version"] && [NSDate timeIntervalSinceReferenceDate] - self.rgSavedAt > 30) {
        self.rgSavedAt = [NSDate timeIntervalSinceReferenceDate];
        [self performSelector:@selector(saveToCache) withObject:nil afterDelay:0];
    }
    self.rgVersion = RGStrOrNil(json[@"version"]);
    if (json[@"premium"]) rgPremium = [json[@"premium"] boolValue];   // (none: asked in full again, 1.4.4)
    if ([json[@"title"] isKindOfClass:[NSString class]]) self.rgTitleLabel.text = json[@"title"];
    if (json[@"saved"]) self.rgSaved = [json[@"saved"] boolValue];
    if ([json[@"color"] isKindOfClass:[NSNumber class]]) self.rgColor = [json[@"color"] integerValue];
    if ([json[@"photo"] isKindOfClass:[NSString class]]) self.rgPhotoURL = json[@"photo"];
    [self showHeaderAvatar];
    self.rgServerStatus = RGStr(json[@"status"]);
    [self showStatus];
    self.rgGroup = [json[@"group"] boolValue];

    [self showBar:json];
    if (json[@"scheduled"] && [json[@"scheduled"] integerValue] != self.rgScheduledCount) {
        BOOL atBottomNow = [self isAtBottom];
        self.rgScheduledCount = [json[@"scheduled"] integerValue];
        [self layoutForKeyboard];
        if (atBottomNow) [self scrollToBottom:NO];
    }
    // 1.10.5: a bot's reply keyboard (its link over the box).
    NSDictionary *keyboard = RGDict(json[@"keyboard"]);
    if (json[@"messages"] && !(keyboard == self.rgBotKeys || [keyboard isEqual:self.rgBotKeys])) {
        BOOL atBottomNow = [self isAtBottom];
        self.rgBotKeys = keyboard;
        [self buildBotKeys];
        [self layoutForKeyboard];
        if (atBottomNow) [self scrollToBottom:NO];
    }
    if (fromServer) [self applyDraft:json];

    NSDictionary *pin = RGDict(json[@"pinned"]);
    BOOL pinChanged = (pin == nil) != self.rgPinned.hidden;
    self.rgPinned.hidden = !pin;
    if (pinChanged && self.navigationController.topViewController == self) [RGNowPlaying hostMoved];
    // 1.2.0: every pin (newest first); the one shown stays shown when
    // it's still pinned.
    NSArray *pins = [json[@"pins"] isKindOfClass:[NSArray class]] && [json[@"pins"] count] ? json[@"pins"] : (pin ? @[pin] : @[]);
    long long shownId = self.rgPinnedId;
    self.rgPins = pins;
    NSInteger keep = 0;
    for (NSUInteger i = 0; i < pins.count; i++) if ([pins[i][@"id"] longLongValue] == shownId) keep = i;
    [self showPin:keep];
    if (pinChanged) {
        // (1.4.2: the banner coming or going changes the list's height; at
        // the bottom it stays there, else the chat opened a little above
        // the last message and snapped down at the next answer.)
        BOOL atBottomNow = [self isAtBottom];
        [self layoutForKeyboard];
        if (atBottomNow) [self scrollToBottom:NO];
    }

    NSArray *answer = RGArr(json[@"messages"]);
    BOOL hasOlder = [json[@"hasOlder"] boolValue];
    NSArray *messages = [self merge:answer hasOlder:&hasOlder];
    self.rgHasOlder = hasOlder;
    [self matchSent:messages];
    [[RGOutbox shared] useSentFiles:messages chat:self.rgChatId];   // (1.3.1)
    [self showMessages:messages anchored:NO quiet:!first then:^(BOOL shown) {
        if (!shown) return;
        BOOL placeNow = place && !self.rgPlaced;
        if (placeNow) self.rgPlaced = YES;
        // (What's on screen now counts as read, 1.4.4, also kept offline.)
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(readVisible) object:nil];
        [self performSelector:@selector(readVisible) withObject:nil afterDelay:0.5];
        // The middle loader goes only now, with the rows there (0.7.5): it
        // went with the answer, while the rows were still being measured,
        // and the empty list's "older messages" loader at the top looked
        // like it jumping up.
        // (Opening at a message older than these: it stays while older
        // batches load, until jumpTo finds it.)
        BOOL waiting = placeNow && self.rgOpenAt && [self rowOf:self.rgOpenAt] == NSNotFound;
        // 1.1.18: the unread line is older than these (100+ unread): the
        // messages around it, behind the loader, then newer ones while
        // scrolling down.
        long long oldestId = 0;
        for (NSDictionary *m in self.rgMessages) if ([m[@"id"] longLongValue]) { oldestId = [m[@"id"] longLongValue]; break; }
        BOOL farUnread = placeNow && !self.rgOpenAt && self.rgUnreadAfter && self.rgHasOlder && ![self isComments] &&
            oldestId > self.rgUnreadAfter && ![self hasUnreadLine];
        if (farUnread) {
            if (!self.rgSkeleton) {
                UIView *skeleton = [self loadingView:self.rgTable.frame];
                [self.view insertSubview:skeleton aboveSubview:self.rgTable];
                self.rgSkeleton = skeleton;
            }
            self.rgAroundUnread = YES;
            [self loadAround:self.rgUnreadAfter];
            return;
        }
        if (self.rgSkeleton && !waiting) [self dropSkeleton];
        [self showOlderLoader];
        if (placeNow && self.rgOpenAt) {
            // A search result / link: at that message, no scrolling there.
            long long at = self.rgOpenAt;
            self.rgOpenAt = 0;
            self.rgPlacedAt = [NSDate timeIntervalSinceReferenceDate];
            [self jumpTo:at animated:NO];
            [self updateJump];
            return;
        }
        if (placeNow && [self openAtPlace]) {
            self.rgPlacedAt = [NSDate timeIntervalSinceReferenceDate];
            [self updateJump];
            return;
        }
        if (self.rgWantBottom) {   // (↓ from a page around a message)
            self.rgWantBottom = NO;
            [self scrollToBottom:NO];
            [self updateJump];
            return;
        }
        // (Not under a finger: following the bottom would fight it.)
        // (1.8.0: not when the chat was placed since this answer came: it
        // was "at the bottom" from before, and pulled the chat down from
        // the unread line or a message, reading everything.)
        if (atBottom && self.rgPlacedAt < began && !self.rgTable.isDragging && !self.rgTable.isDecelerating) [self scrollToBottom:NO];
        [self updateJump];
    }];
}

- (BOOL)hasUnreadLine {
    for (NSDictionary *r in self.rgRows) if ([r[@"unread"] boolValue]) return YES;
    return NO;
}

// Where a chat opens (0.7.5): the "Unread messages" line near the top,
// or a post's comments from the post. NO: at the bottom as usual.
- (BOOL)openAtPlace {
    NSUInteger row = NSNotFound;
    for (NSUInteger i = 0; i < self.rgRows.count; i++) {
        if ([self.rgRows[i][@"unread"] boolValue]) { row = i; break; }
    }
    if (row != NSNotFound) {
        self.rgHoldLine = YES;
        [self holdLine];
        // (Layout settling after the first show moved it too.)
        [self performSelector:@selector(holdLine) withObject:nil afterDelay:0.3];
        [self performSelector:@selector(holdLine) withObject:nil afterDelay:1];
        return YES;
    }
    if (row == NSNotFound && [self isComments] && self.rgRoot.count && !self.rgHasOlder) row = 0;
    if (row == NSNotFound) return NO;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:NO];
    return YES;
}

- (void)showMessages:(NSArray *)messages {
    [self showMessages:messages anchored:NO then:nil];
}

// Rows for the messages. Measuring (CoreText) happens in the background
// when there's more than a little of it (0.5.6: it froze the screen while
// a batch loaded); `then` runs once the table shows them (shown YES). A
// newer call meanwhile wins: this one's rows are dropped (shown NO).
// anchored: what's on screen stays put (rows were added above).
- (void)showMessages:(NSArray *)messages anchored:(BOOL)anchored then:(void (^)(BOOL shown))then {
    [self showMessages:messages anchored:anchored quiet:NO then:then];
}

// quiet (1.22.2): a refresh from the server, nothing the user waits on:
// even a few new rows are measured in the background (CoreText on the
// main thread, every few seconds in a busy group, made scrolling stutter).
// The user's own changes (sending, reacting) still show at once.
- (void)showMessages:(NSArray *)messages anchored:(BOOL)anchored quiet:(BOOL)quiet then:(void (^)(BOOL shown))then {
    RGPERF("chat.showMessages");
    messages = [self withPendingReactions:messages];
    messages = [RGChatViewController withBigEmoji:messages];
    messages = [self withQueued:messages];
    NSInteger seq = ++self.rgPrepSeq;
    NSMutableArray *rows = [self rowsFor:messages];
    CGFloat width = self.rgTable.bounds.size.width;
    NSUInteger todo = 0;
    for (NSDictionary *r in rows) if (!r[@"height"] || [r[@"width"] floatValue] != width) todo++;
    void (^put)(void) = ^{
        // (Nothing shown yet: these go in anyway, the newer list follows.)
        if (seq != self.rgPrepSeq && self.rgRows.count) {
            if (then) then(NO);
            return;
        }
        UITableView *t = self.rgTable;
        CGFloat heightBefore = t.contentSize.height, offset = t.contentOffset.y;
        self.rgMessages = messages;
        BOOL kept = [self swapRows:rows];
        [self countJump];
        if (anchored && !kept && !self.rgBottomAfterSend && [NSDate timeIntervalSinceReferenceDate] >= self.rgStickUntil) {
            [t layoutIfNeeded];
            t.contentOffset = CGPointMake(0, offset + t.contentSize.height - heightBefore);
        }
        // (Upload progress redraws the list at once, and each redraw kept
        // the rows in place, stopping the scroll midway: for 2 s after
        // sending, every list shown stays at the bottom.)
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (self.rgBottomAfterSend) {
            self.rgBottomAfterSend = NO;
            self.rgStickUntil = now + 2;
            [self scrollToBottom:YES];
        } else if (now < self.rgStickUntil && !t.isDragging) {
            [self scrollToBottom:NO];
        }
        if (then) then(YES);
        [self holdLine];
        [self performSelector:@selector(markSeen) withObject:nil afterDelay:0.3];
    };
    // The list moving: after it settles (whenSettled), not in between.
    void (^show)(void) = ^{
        if ([self isMoving]) [self whenSettled:put];
        else put();
    };
    if (todo == 0 || (todo <= 4 && !(quiet && self.rgRows.count))) {
        RGPERF("chat.measureMain");
        for (NSMutableDictionary *r in rows) [RGMessageCell prepare:r width:width];
        show();
        return;
    }
    // (1.4.4) Rows measured by any run go into a pool the next runs take
    // from, and a run that a newer list overtook stops (unless nothing is
    // shown yet): a topic whose list changed every 10 s, with rows slow to
    // measure, threw every finished run away and never showed anything.
    NSMutableDictionary *pool = self.rgMeasured;
    BOOL empty = !self.rgRows.count;
    __weak RGChatViewController *weakSelf = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        RGPERF("chat.measure");
        for (NSUInteger i = 0; i < rows.count; i++) {
            if (!empty && seq != weakSelf.rgPrepSeq) {
                dispatch_async(dispatch_get_main_queue(), ^{ if (then) then(NO); });
                return;
            }
            NSMutableDictionary *r = rows[i];
            if (r[@"height"] && [r[@"width"] floatValue] == width) continue;
            id key = [RGChatViewController poolKey:r];
            NSMutableDictionary *had = nil;
            if (key) @synchronized (pool) { had = pool[key]; }
            if (had && [RGChatViewController row:had sameAs:r] && [had[@"width"] floatValue] == width) {
                rows[i] = had;
                continue;
            }
            [RGMessageCell prepare:r width:width];
            if (key) @synchronized (pool) {
                pool[key] = r;
                if (pool.count > 600) [pool removeAllObjects];
            }
        }
        dispatch_async(dispatch_get_main_queue(), show);
    });
}

// (1.5.0) A message that is one animated emoji shows like a sticker: big,
// playing once (`once`; a tap plays it again), unless Settings say small.
// Its text stays (quotes and the menu say the emoji).
+ (NSArray *)withBigEmoji:(NSArray *)messages {
    if ([RGTheme smallEmoji]) return messages;
    NSMutableArray *out = nil;
    for (NSUInteger i = 0; i < messages.count; i++) {
        NSDictionary *m = messages[i];
        if (![m isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *a = RGDict(m[@"animoji"]);
        if (!a || [m[@"sticker"] isKindOfClass:[NSDictionary class]] || ![a[@"still"] isKindOfClass:[NSString class]]) continue;
        if (!out) out = [messages mutableCopy];
        NSMutableDictionary *c = [m mutableCopy];
        NSMutableDictionary *st = [a mutableCopy];
        // (1.20.0: a custom emoji loops, and a tap opens its pack)
        if (![a[@"loop"] boolValue]) st[@"once"] = @YES;
        c[@"sticker"] = st;
        out[i] = c;
    }
    return out ?: messages;
}

+ (id)poolKey:(NSDictionary *)r {
    if (![r[@"kind"] isEqualToString:@"msg"]) return nil;
    return r[@"msg"][@"uid"] ?: r[@"msg"][@"id"];
}

// The same message in the same place in its group (reuseRows:' test).
+ (BOOL)row:(NSDictionary *)o sameAs:(NSDictionary *)r {
    if (![o[@"kind"] isEqualToString:r[@"kind"]]) return NO;
    if (![o[@"first"] isEqual:r[@"first"]] || ![o[@"last"] isEqual:r[@"last"]] ||
        ![o[@"name"] isEqual:r[@"name"]] || ![o[@"avatar"] isEqual:r[@"avatar"]]) return NO;
    return o[@"msg"] == r[@"msg"] || [o[@"msg"] isEqual:r[@"msg"]];
}

// Row changes held while the list moves run once it settles: when the
// coasting ends, the finger lets go, or a drag slows down.
- (void)whenSettled:(void (^)(void))block {
    if (!self.rgSettled) self.rgSettled = [NSMutableArray array];
    [self.rgSettled addObject:[block copy]];
}

// Moving: the list moved within the last 150 ms, or is coasting. (iOS 6
// says it stopped coasting while the slow end of it is still on screen,
// so the moves themselves are what counts, 0.5.7.)
- (BOOL)isMoving {
    return self.rgScrolling || self.rgTable.isDecelerating;
}

#pragma mark - floating date (1.10.3)

// While the user scrolls: the day of the topmost message, under the
// header (the table starts below the pinned / Now playing strips), unless
// that day's own line is in view. It goes 1.2 s after the scrolling.
- (void)updateFloatDate {
    RGPERF("chat.floatDate");
    UITableView *t = self.rgTable;
    CGFloat top = t.contentOffset.y + t.contentInset.top;
    NSIndexPath *first = nil;
    for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
        if (CGRectGetMaxY([t rectForRowAtIndexPath:p]) > top + 4) { first = p; break; }
    }
    NSInteger dayRow = NSNotFound;
    if (first) {
        for (NSInteger i = MIN(first.row, (NSInteger)self.rgRows.count - 1); i >= 0; i--) {
            if ([self.rgRows[i][@"kind"] isEqual:@"day"]) { dayRow = i; break; }
        }
    }
    BOOL show = dayRow != NSNotFound && [t rectForRowAtIndexPath:[NSIndexPath indexPathForRow:dayRow inSection:0]].origin.y < top - 2;
    if (!show) { [self hideFloatDate:YES]; return; }
    UIButton *b = self.rgFloatDate;
    NSString *text = self.rgRows[dayRow][@"text"];
    if (![[b titleForState:UIControlStateNormal] isEqualToString:text]) {
        [b setTitle:text forState:UIControlStateNormal];
        [b sizeToFit];
    }
    self.rgFloatRow = dayRow;
    CGRect f = b.frame;
    f.origin = CGPointMake(roundf((self.view.bounds.size.width - f.size.width) / 2), t.frame.origin.y + 6);
    b.frame = f;
    b.userInteractionEnabled = !self.rgPeek;
    if (b.hidden || b.alpha < 1) {
        b.hidden = NO;
        [UIView animateWithDuration:0.15 animations:^{ b.alpha = 1; }];
    }
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fadeFloatDate) object:nil];
    [self performSelector:@selector(fadeFloatDate) withObject:nil afterDelay:1.2 inModes:@[NSRunLoopCommonModes]];
}

- (void)fadeFloatDate {
    UITableView *t = self.rgTable;
    if (t.isDragging || t.isDecelerating) {   // (still moving: later)
        [self performSelector:@selector(fadeFloatDate) withObject:nil afterDelay:0.6 inModes:@[NSRunLoopCommonModes]];
        return;
    }
    [self hideFloatDate:NO];
}

- (void)hideFloatDate:(BOOL)now {
    UIButton *b = self.rgFloatDate;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(fadeFloatDate) object:nil];
    if (b.hidden) return;
    if (now) { b.alpha = 0; b.hidden = YES; return; }
    [UIView animateWithDuration:0.3 animations:^{ b.alpha = 0; } completion:^(BOOL done) { if (b.alpha == 0) b.hidden = YES; }];
}

// A tap: to the day's first messages. The loaded day line when it really
// starts the day (a day before it is loaded, or nothing older); else the
// server finds the day's first message (the whole chat only), opened
// around it; else (a thread, or the chat's first day) the oldest loaded.
- (void)floatDateTapped {
    NSInteger row = self.rgFloatRow;
    if (row == NSNotFound || row >= (NSInteger)self.rgRows.count) return;
    NSDictionary *day = self.rgRows[row];
    [self hideFloatDate:NO];
    BOOL starts = !self.rgHasOlder;
    for (NSInteger i = 0; i < row && !starts; i++) if (self.rgRows[i][@"msg"]) starts = YES;
    if (starts || self.rgThread.length || !day[@"date"]) {
        [self scrollToDayRow:row];
        return;
    }
    NSDate *start = nil;
    NSTimeInterval length = 0;
    [[NSCalendar currentCalendar] rangeOfUnit:NSDayCalendarUnit startDate:&start interval:&length
        forDate:[NSDate dateWithTimeIntervalSince1970:[day[@"date"] doubleValue]]];
    long long from = (long long)[start timeIntervalSince1970];
    NSString *sub = [NSString stringWithFormat:@"/day?start=%lld&end=%lld", from, from + (long long)length];
    [[RGAPI shared] get:[self path:sub] done:^(NSInteger status, id json, NSString *error) {
        long long first = [json isKindOfClass:[NSDictionary class]] ? [json[@"id"] longLongValue] : 0;
        NSInteger now = [self.rgRows indexOfObject:day];
        if (!first) {
            if (now != NSNotFound) [self scrollToDayRow:now];
            return;
        }
        self.rgDayTarget = first;
        [self jumpTo:first];
    }];
}

// The day line at the top of the list.
- (void)scrollToDayRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.rgRows.count) return;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
}

- (void)scrollQuiet {
    self.rgScrolling = NO;
    [self runSettled];
    [self markSeen];
    [self readVisible];
    [self checkShown:NO];
}

// Read (1.4.4): up to the newest message on screen, once the list is
// still. The chat list shows it at once (RGChatRead), and the server is
// told through the outbox (also later, when it was read offline).
- (void)readVisible {
    RGPERF("chat.readVisible");
    if (self.rgPeek) return;   // (1.10.2: a peek reads nothing)
    if (!self.rgRows.count || self.rgSkeleton || !self.view.window) return;
    long long top = 0;
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)self.rgRows.count) continue;
        top = MAX(top, [self.rgRows[p.row][@"readId"] longLongValue]);
        NSDictionary *m = self.rgRows[p.row][@"msg"];
        if (![m isKindOfClass:[NSDictionary class]] || m[@"uid"] || [m[@"state"] isEqual:@"sending"]) continue;
        NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
        for (NSNumber *n in ids) top = MAX(top, [n longLongValue]);
    }
    if (top <= MAX(self.rgUnreadAfter, self.rgReadTop)) { [self countJump]; return; }
    self.rgReadTop = top;
    [self countJump];
    long long newest = 0;
    for (NSDictionary *m in self.rgMessages) if (!m[@"uid"]) newest = MAX(newest, [m[@"id"] longLongValue]);
    NSInteger left = [self unreadBelow];
    [[RGOutbox shared] read:self.rgChatId thread:self.rgThread upTo:top];
    [[NSNotificationCenter defaultCenter] postNotificationName:RGChatRead object:nil userInfo:@{
        @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"upTo": @(top), @"left": @(left), @"newest": @(newest) }];
}

// The ↓ button's count (1.8.0): messages from others after the read point
// (what the chat had read, or the newest one seen here since).
// Messages from others in (after, upTo], or after `after` when upTo is 0.
- (NSInteger)incomingAfter:(long long)after upTo:(long long)upTo {
    NSInteger n = 0;
    for (NSDictionary *m in self.rgMessages) {
        long long mid = [m[@"id"] longLongValue];
        if (m[@"uid"] || !mid || [m[@"out"] boolValue]) continue;   // (service messages count: Telegram's count has them)
        // (An album is one row but several messages, as Telegram counts.)
        NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] && [m[@"ids"] count] ? m[@"ids"] : @[@(mid)];
        for (NSNumber *one in ids) {
            long long i = [one longLongValue];
            if (i > after && (!upTo || i <= upTo)) n++;
        }
    }
    return n;
}

// Unread below the read point. A page that doesn't reach the newest
// messages (around the unread line) can't count them: Telegram's count at
// opening, less what was read here since.
- (NSInteger)unreadBelow {
    long long read = MAX(MAX(self.rgUnreadAfter, self.rgReadFloor), self.rgReadTop);
    if (!self.rgUnreadAfter && !self.rgReadFloor) return 0;   // (not known yet)
    if (self.rgAround && self.rgUnreadAfter)
        return MAX(0, self.rgUnreadAtOpen - [self incomingAfter:self.rgUnreadAfter upTo:read]);
    return [self incomingAfter:read upTo:0];
}

- (void)countJump {
    RGPERF("chat.countJump");
    NSInteger n = [self unreadBelow];
    UIView *badge = [self.rgJump viewWithTag:8];
    badge.hidden = n <= 0;
    if (n <= 0) return;
    UILabel *count = (UILabel *)[badge viewWithTag:9];
    count.text = n > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)n];
    CGFloat w = MAX(20, ceilf([count.text sizeWithFont:count.font].width) + 10);
    badge.frame = CGRectMake(roundf((42 - w) / 2), -9, w, 20);
    count.frame = badge.bounds;
}

- (void)runSettled {
    RGPERF("chat.runSettled");
    if (!self.rgSettled.count || [self isMoving]) return;
    NSArray *blocks = self.rgSettled;
    self.rgSettled = nil;
    for (void (^b)(void) in blocks) b();
}

// The table to the new rows without reloading it (0.5.7): rows kept from
// before are the same objects (reuseRows:), so the unchanged ones at the
// top and at the bottom stay, and only the part between is replaced, with
// no animation. A scroll going on carries on (a reloadData interrupted it,
// and waiting for it to stop showed new messages late).
// Returns YES when what's on screen was kept in place (0.7.5): rows
// added or taken away above it move the offset along, so it doesn't slide
// (a chat opened at its unread line from 30 kept messages ended up far
// above it when the answer brought 70 more on top).
// (1.22.1) The navigation stack for a chat opened from this one (a
// forward's target): what's under `me`, `me` too when keep, then `next`.
// Without `me` in it (gone meanwhile): the list, then `next`.
+ (NSArray *)stack:(UINavigationController *)n upTo:(UIViewController *)me keep:(BOOL)keep then:(UIViewController *)next {
    NSArray *vcs = n.viewControllers;
    NSUInteger i = me ? [vcs indexOfObjectIdenticalTo:me] : NSNotFound;
    if (i == NSNotFound) return vcs.count ? @[vcs[0], next] : @[next];
    NSMutableArray *out = [[vcs subarrayWithRange:NSMakeRange(0, keep ? i + 1 : i)] mutableCopy];
    if (!out.count && vcs.count) [out addObject:vcs[0]];
    [out addObject:next];
    return out;
}

- (BOOL)swapRows:(NSMutableArray *)rows {
    RGPERF("chat.swapRows");
    UITableView *t = self.rgTable;
    NSArray *old = self.rgRows;
    // (The table must hold exactly the old rows, or an update would throw.)
    if (!old.count || !rows.count || [t numberOfRowsInSection:0] != (NSInteger)old.count) {
        self.rgRows = rows;
        [t reloadData];
        return NO;
    }
    NSUInteger top = 0, bottom = 0;
    NSUInteger n = MIN(old.count, rows.count);
    while (top < n && old[top] == rows[top]) top++;
    while (bottom < n - top && old[old.count - 1 - bottom] == rows[rows.count - 1 - bottom]) bottom++;
    if (top == old.count && top == rows.count) { self.rgRows = rows; return YES; }   // nothing changed
    // A row on screen that's also in the new rows, and where it is on
    // screen. (1.1.18: only the first was tried; when it was the "Unread
    // messages" line or a date line, which are made anew each time, the
    // chat jumped up as rows came above.)
    id match = nil;
    CGFloat anchorY = 0;
    for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)old.count) continue;
        NSDictionary *r = old[p.row];
        id same = [rows indexOfObjectIdenticalTo:r] != NSNotFound ? r : nil;
        // (1.22.1) A message that changed (seen, read, a reaction) has a
        // new row: the same message by its id. Only identical rows counted,
        // and a chat opened at the unread line (every message on screen
        // just seen) kept its offset while the rows above changed: it
        // jumped up when scrolled.
        if (!same && [r[@"kind"] isEqual:@"msg"]) {
            id key = r[@"msg"][@"uid"] ?: r[@"msg"][@"id"];
            for (NSDictionary *n in rows) {
                if (![n[@"kind"] isEqual:@"msg"]) continue;
                id nk = n[@"msg"][@"uid"] ?: n[@"msg"][@"id"];
                if (key && [nk isEqual:key]) { same = n; break; }
            }
        }
        if (!same && ([r[@"kind"] isEqual:@"divider"] || [r[@"kind"] isEqual:@"day"])) {
            for (NSDictionary *n in rows)
                if ([n[@"kind"] isEqual:r[@"kind"]] && [n[@"text"] isEqual:r[@"text"]]) { same = n; break; }
        }
        if (!same) continue;
        match = same;
        anchorY = [t rectForRowAtIndexPath:p].origin.y - t.contentOffset.y;
        break;
    }
    // 1.22.3: messages on screen that are gone from the new rows (deleted,
    // here or anywhere) fade out where they were, and the rows around them
    // slide into place: their places on screen before, by message.
    NSMutableArray *vanished = [NSMutableArray array];
    NSMutableDictionary *wasAt = [NSMutableDictionary dictionary];
    if (self.view.window && !self.rgSelecting) {
        NSMutableSet *kept = [NSMutableSet set];
        for (NSUInteger i = top; i < rows.count - bottom; i++) {
            NSDictionary *m = rows[i][@"msg"];
            if (![m isKindOfClass:[NSDictionary class]]) continue;
            if (m[@"uid"]) [kept addObject:m[@"uid"]];
            if (m[@"id"]) [kept addObject:m[@"id"]];
            for (id one in RGArr(m[@"ids"])) [kept addObject:one];
        }
        for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
            if (p.row < (NSInteger)top || p.row >= (NSInteger)(old.count - bottom)) continue;
            NSDictionary *m = old[p.row][@"msg"];
            if (![m isKindOfClass:[NSDictionary class]]) continue;
            CGRect r = [t rectForRowAtIndexPath:p];
            r.origin.y -= t.contentOffset.y;
            id key = m[@"uid"] ?: m[@"id"];
            if (key) wasAt[key] = [NSValue valueWithCGRect:r];
            if (m[@"uid"] || [m[@"state"] isEqual:@"sending"]) continue;   // (a sent one comes back with its real id)
            BOOL any = [kept containsObject:m[@"id"] ?: @0];
            for (id one in RGArr(m[@"ids"])) if ([kept containsObject:one]) any = YES;
            if (any) continue;
            UITableViewCell *cell = [t cellForRowAtIndexPath:p];
            if (!cell || r.size.height < 1) continue;
            UIGraphicsBeginImageContextWithOptions(r.size, NO, 0);
            [cell.layer renderInContext:UIGraphicsGetCurrentContext()];
            UIImage *picture = UIGraphicsGetImageFromCurrentImageContext();
            UIGraphicsEndImageContext();
            UIImageView *v = [[UIImageView alloc] initWithImage:picture];
            v.frame = r;
            v.userInteractionEnabled = NO;
            [vanished addObject:v];
        }
    }
    for (UITableViewCell *c in [t visibleCells]) c.transform = CGAffineTransformIdentity;
    NSMutableArray *gone = [NSMutableArray array], *added = [NSMutableArray array];
    for (NSUInteger i = top; i < old.count - bottom; i++) [gone addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    for (NSUInteger i = top; i < rows.count - bottom; i++) [added addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    // 1.10.4: the same messages, changed (a reaction, an edit): redrawn in
    // their own cells, which keep what plays in them (a new cell made a
    // playing video message stand still for a moment).
    BOOL inPlace = gone.count == added.count;
    for (NSUInteger i = top; inPlace && i < old.count - bottom; i++) {
        NSDictionary *o = old[i], *r = rows[i];
        if (![o[@"kind"] isEqual:r[@"kind"]]) inPlace = NO;
        else if ([r[@"kind"] isEqual:@"msg"]) {
            id ok = o[@"msg"][@"uid"] ?: o[@"msg"][@"id"], rk = r[@"msg"][@"uid"] ?: r[@"msg"][@"id"];
            if (!ok || ![ok isEqual:rk]) inPlace = NO;
        } else if (![o[@"text"] isEqual:r[@"text"]]) inPlace = NO;
    }
    [UIView setAnimationsEnabled:NO];
    [t beginUpdates];
    self.rgRows = rows;
    if (inPlace) {
        for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
            if (p.row < (NSInteger)top || p.row >= (NSInteger)(old.count - bottom)) continue;
            RGMessageCell *cell = (RGMessageCell *)[t cellForRowAtIndexPath:p];
            if (![cell isKindOfClass:[RGMessageCell class]]) continue;
            NSMutableDictionary *row = rows[p.row];
            [RGMessageCell prepare:row width:t.bounds.size.width];
            [cell showRow:row];
            [cell showSelecting:self.rgSelecting selected:self.rgSelecting ? [NSSet setWithArray:self.rgSelected.array] : nil animated:NO];
            if (self.rgPeek) cell.contentView.userInteractionEnabled = NO;
        }
    } else {
        if (gone.count) [t deleteRowsAtIndexPaths:gone withRowAnimation:UITableViewRowAnimationNone];
        if (added.count) [t insertRowsAtIndexPaths:added withRowAnimation:UITableViewRowAnimationNone];
    }
    [t endUpdates];
    [UIView setAnimationsEnabled:YES];
    NSUInteger now = match ? [rows indexOfObjectIdenticalTo:match] : NSNotFound;
    if (now != NSNotFound) {
        CGFloat y = [t rectForRowAtIndexPath:[NSIndexPath indexPathForRow:now inSection:0]].origin.y - anchorY;
        y = MAX(-t.contentInset.top, MIN(y, t.contentSize.height + t.contentInset.bottom - t.bounds.size.height));
        if (fabsf(y - t.contentOffset.y) > 0.5f) t.contentOffset = CGPointMake(0, y);
    }
    // (Only when some of the screen stayed: a whole new list, like a jump
    // to the latest page, isn't a deletion.)
    if (vanished.count && vanished.count <= 12 && now != NSNotFound) [self vanish:vanished wasAt:wasAt];
    return now != NSNotFound;
}

// 1.22.3: the pictures of deleted messages fade and shrink where they were;
// the rows still on screen start where they were and slide to their places.
- (void)vanish:(NSArray *)pictures wasAt:(NSDictionary *)wasAt {
    UITableView *t = self.rgTable;
    for (UIImageView *v in pictures) {
        CGRect r = v.frame;
        r.origin.y += t.contentOffset.y;
        v.frame = r;
        [t addSubview:v];
    }
    NSMutableArray *moved = [NSMutableArray array];
    for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)self.rgRows.count) continue;
        NSDictionary *m = self.rgRows[p.row][@"msg"];
        id key = [m isKindOfClass:[NSDictionary class]] ? (m[@"uid"] ?: m[@"id"]) : nil;
        NSValue *was = key ? wasAt[key] : nil;
        UITableViewCell *cell = [t cellForRowAtIndexPath:p];
        if (!was || !cell) continue;
        CGFloat dy = was.CGRectValue.origin.y - ([t rectForRowAtIndexPath:p].origin.y - t.contentOffset.y);
        if (fabsf(dy) < 0.5f || fabsf(dy) > t.bounds.size.height) continue;
        cell.transform = CGAffineTransformMakeTranslation(0, dy);
        [moved addObject:cell];
    }
    [UIView animateWithDuration:0.28 delay:0 options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        for (UIImageView *v in pictures) {
            v.alpha = 0;
            v.transform = CGAffineTransformMakeScale(0.85f, 0.85f);
        }
        for (UITableViewCell *c in moved) c.transform = CGAffineTransformIdentity;
    } completion:^(BOOL done) {
        for (UIImageView *v in pictures) [v removeFromSuperview];
        // (No transform left: each keeps a layer of its own.)
        for (UITableViewCell *c in moved) c.transform = CGAffineTransformIdentity;
    }];
}

// Messages to rows: a date line where the day changes, groups (same sender,
// both normal messages, same day, < 15 min apart), names in groups.
// Albums (0.3.1): consecutive messages with the same `album` become one
// message for the rows: the first's sender, the last's time / ticks /
// state, the caption of whichever item has one, and albumItems = the
// items' photos (each with its message id, for later releases).
+ (NSArray *)mergeAlbums:(NSArray *)messages {
    RGPERF("chat.mergeAlbums");
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:messages.count];
    NSUInteger i = 0;
    while (i < messages.count) {
        NSDictionary *m = messages[i];
        NSString *album = RGStr(m[@"album"]);
        NSUInteger j = i + 1;
        if (album.length) {
            while (j < messages.count && [messages[j][@"album"] isEqual:album]) j++;
        }
        if (j - i < 2) { [out addObject:m]; i = j; continue; }
        NSArray *items = [messages subarrayWithRange:NSMakeRange(i, j - i)];
        NSMutableDictionary *merged = [[items lastObject] mutableCopy];
        merged[@"sender"] = m[@"sender"] ?: @"";
        merged[@"senderId"] = m[@"senderId"] ?: @0;
        if (m[@"senderColor"]) merged[@"senderColor"] = m[@"senderColor"];
        if (m[@"senderPhoto"]) merged[@"senderPhoto"] = m[@"senderPhoto"];
        // (A group of files, or messages still being sent, may have no
        // photo on the first item: setting nil crashed after sending.)
        if (m[@"photo"]) merged[@"photo"] = m[@"photo"]; else [merged removeObjectForKey:@"photo"];
        NSString *caption = @"";
        NSMutableArray *photos = [NSMutableArray array];
        for (NSDictionary *item in items) {
            if (!caption.length && [item[@"text"] length]) caption = item[@"text"];
            if ([item[@"photo"] isKindOfClass:[NSDictionary class]]) [photos addObject:item[@"photo"]];
        }
        merged[@"text"] = caption;
        // (Its caption's formatting and emoji go with it: before 1.20.0
        // only file groups took them, so a photo album whose caption was
        // on another item than the last lost both.)
        for (NSDictionary *item in items) if ([item[@"text"] length]) {
            if (item[@"entities"]) merged[@"entities"] = item[@"entities"]; else [merged removeObjectForKey:@"entities"];
            if (item[@"emoji"]) merged[@"emoji"] = item[@"emoji"]; else [merged removeObjectForKey:@"emoji"];
            break;
        }
        merged[@"albumItems"] = photos;
        if (!photos.count) {
            // (1.12.0) A group of files / music: one bubble of rows.
            NSMutableArray *files = [NSMutableArray array];
            for (NSDictionary *item in items) if ([item[@"media"] isKindOfClass:[NSDictionary class]]) [files addObject:item[@"media"]];
            [merged removeObjectForKey:@"albumItems"];
            if (files.count > 1) merged[@"fileItems"] = files;
        }
        // "N comments": the album's item that has them (0.7.5).
        for (NSDictionary *item in items) {
            if ([item[@"comments"] integerValue] >= 0 && item[@"comments"]) {
                merged[@"comments"] = item[@"comments"];
                merged[@"commentsId"] = item[@"id"];
                break;
            }
        }
        for (NSDictionary *item in items) if ([item[@"unseen"] boolValue]) merged[@"unseen"] = @YES;
        // Reactions (0.9.8): the album's item that has them (like the website).
        merged[@"reactions"] = @[];
        for (NSDictionary *item in items) {
            if ([item[@"reactions"] isKindOfClass:[NSArray class]] && [item[@"reactions"] count]) {
                merged[@"reactions"] = item[@"reactions"];
                merged[@"reactId"] = item[@"id"];
                break;
            }
        }
        merged[@"ids"] = [items valueForKey:@"id"];
        // (1.15.0) The album as a whole: its item with the caption, else
        // the first. A reply to it is to the album (the whole row lights
        // up); a reply to another item is to that photo.
        if (items[0][@"id"]) merged[@"headId"] = items[0][@"id"];
        for (NSDictionary *item in items) if ([item[@"text"] length]) { merged[@"headId"] = item[@"id"]; break; }
        [out addObject:merged];
        i = j;
    }
    return out;
}

- (NSMutableArray *)rowsFor:(NSArray *)messages {
    NSMutableArray *rows = [NSMutableArray array];
    // Comments (0.7.5): the post on top once the first comment is loaded,
    // then a "Comments" line (or "No comments yet").
    if (self.rgRoot.count && !self.rgHasOlder) {
        [rows addObjectsFromArray:[self rowsOf:[self withPendingReactions:self.rgRoot] unread:0]];
        [rows addObject:[@{ @"kind": @"divider", @"text": messages.count ? RGL(@"Comments") : RGL(@"No comments yet") } mutableCopy]];
    }
    // The "Unread messages" line, when the last read one is loaded.
    long long unread = self.rgUnreadAfter;
    if (unread && (!messages.count || [messages[0][@"id"] longLongValue] > unread)) unread = 0;
    [rows addObjectsFromArray:[self rowsOf:messages unread:unread]];
    return [self reuseRows:rows];
}

// 1.10.5: a voice / video message's media (for its transcription).
static NSDictionary *spokenMedia(NSDictionary *m) {
    NSDictionary *media = [m[@"media"] isKindOfClass:[NSDictionary class]] ? m[@"media"]
        : [m[@"photo"] isKindOfClass:[NSDictionary class]] && [m[@"photo"][@"media"] isKindOfClass:[NSDictionary class]] ? m[@"photo"][@"media"] : nil;
    return [media[@"kind"] isEqual:@"voice"] || [media[@"kind"] isEqual:@"note"] ? media : nil;
}

// Moves { o } / [o, ...] ranges along by `by` UTF-16 units.
static NSArray *shiftRanges(id list, NSUInteger by) {
    NSMutableArray *out = [NSMutableArray array];
    for (id r in RGArr(list)) {
        if ([r isKindOfClass:[NSArray class]] && [r count] >= 2) {
            NSMutableArray *c = [r mutableCopy];
            c[0] = @([r[0] longLongValue] + by);
            [out addObject:c];
        } else if ([r isKindOfClass:[NSDictionary class]]) {
            NSMutableDictionary *c = [r mutableCopy];
            c[@"o"] = @([r[@"o"] longLongValue] + by);
            [out addObject:c];
        }
    }
    return out;
}

// The message as shown: with its transcription opened (menu: Transcribe),
// the text goes in the bubble under the voice row (a video message gets a
// bubble around it), before a caption.
- (NSDictionary *)withTranscript:(NSDictionary *)m {
    if (!self.rgTranscripts.count || ![self.rgTranscripts containsObject:@([m[@"id"] longLongValue])]) return m;
    NSDictionary *media = spokenMedia(m);
    if (!media) return m;
    NSDictionary *t = RGDict(media[@"transcript"]);
    NSString *said = RGStr(t[@"text"]);
    if ([t[@"error"] isKindOfClass:[NSString class]]) said = t[@"error"];
    else if (!t || [t[@"pending"] boolValue]) said = said.length ? [said stringByAppendingString:@"\u2026"] : RGL(@"Recognizing speech\u2026");
    NSMutableDictionary *c = [m mutableCopy];
    // (A video message stays a bare circle: its text goes in a bubble of
    // its own under it.)
    if ([media[@"kind"] isEqual:@"note"]) {
        c[@"noteText"] = said;
        NSMutableDictionary *photo = [m[@"photo"] mutableCopy];
        NSMutableDictionary *shown = [media mutableCopy];
        shown[@"textShown"] = @YES;
        photo[@"media"] = shown;
        c[@"photo"] = photo;
        return c;
    }
    NSString *caption = RGStr(m[@"text"]);
    NSUInteger by = said.length + (caption.length ? 2 : 0);
    c[@"text"] = caption.length ? [NSString stringWithFormat:@"%@\n\n%@", said, caption] : said;
    c[@"entities"] = shiftRanges(m[@"entities"], by);
    c[@"emoji"] = [[RGTextView emojiIn:said] arrayByAddingObjectsFromArray:shiftRanges(m[@"emoji"], by)];
    // (→A shows ∧ while the text shows.)
    NSMutableDictionary *shownMedia = [media mutableCopy];
    shownMedia[@"textShown"] = @YES;
    if ([m[@"media"] isKindOfClass:[NSDictionary class]]) c[@"media"] = shownMedia;
    else {
        NSMutableDictionary *photo = [m[@"photo"] mutableCopy];
        photo[@"media"] = shownMedia;
        c[@"photo"] = photo;
    }
    return c;
}

- (void)transcribe:(NSDictionary *)m show:(BOOL)show {
    NSNumber *mid = @([m[@"id"] longLongValue]);
    if (!self.rgTranscripts) self.rgTranscripts = [NSMutableSet set];
    if (!show) {
        [self.rgTranscripts removeObject:mid];
        [self showMessages:self.rgMessages];
        return;
    }
    [self.rgTranscripts addObject:mid];
    [self showMessages:self.rgMessages];
    NSDictionary *t = spokenMedia(m)[@"transcript"];
    if ([t isKindOfClass:[NSDictionary class]] && ![t[@"error"] isKindOfClass:[NSString class]]) return;   // (asked before)
    [[RGAPI shared] post:[self path:@"/transcribe"] fields:@{ @"msg": mid } done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            [self.rgTranscripts removeObject:mid];
            [self showMessages:self.rgMessages];
            [self tell:error ?: RGL(@"Couldn't recognize the speech.")];
            return;
        }
        [self load:YES];
        [self recheck:[mid longLongValue]];
    }];
}

- (NSMutableArray *)rowsOf:(NSArray *)messages unread:(long long)unreadAfter {
    RGPERF("chat.rowsOf");
    messages = [RGChatViewController mergeAlbums:messages];
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:messages.count + 8];
    BOOL unreadPlaced = !unreadAfter;
    NSDictionary *prev = nil;
    NSMutableDictionary *prevRow = nil;
    // The day of the last row (1.2.1): prev is cleared after service
    // messages and the unread line, and every pin notice got a "Today".
    NSInteger lastDay = NSIntegerMin;
    for (__strong NSDictionary *m in messages) {
        NSTimeInterval date = [m[@"date"] doubleValue];
        NSInteger day = [RGFormat dayNumber:date];
        if (day != lastDay) {
            lastDay = day;
            // The day's last message ends its group (its avatar and tail).
            if (prevRow) prevRow[@"last"] = @YES;
            [rows addObject:[@{ @"kind": @"day", @"text": [RGFormat dayLabel:date], @"date": @(date) } mutableCopy]];
            prev = nil;
            prevRow = nil;
        }
        if (!unreadPlaced && ![m[@"out"] boolValue] && [m[@"id"] longLongValue] > unreadAfter) {
            unreadPlaced = YES;
            if (prevRow) prevRow[@"last"] = @YES;
            [rows addObject:[@{ @"kind": @"divider", @"text": RGL(@"Unread messages"), @"unread": @YES } mutableCopy]];
            prev = nil;
            prevRow = nil;
        }
        // Comments don't quote the post they're under (it's on top).
        NSDictionary *reply = RGDict(m[@"reply"]);
        if (reply && [self.rgRootIds containsObject:reply[@"id"]]) {
            NSMutableDictionary *copy = [m mutableCopy];
            [copy removeObjectForKey:@"reply"];
            m = copy;
        }
        m = [self withTranscript:m];
        BOOL service = [m[@"service"] isKindOfClass:[NSString class]];
        if (service) {
            // (1.9.1: its id, so seeing it marks it read: a service message
            // as the newest stayed unread in the list.)
            NSMutableDictionary *srow = [@{ @"kind": @"service", @"text": m[@"service"], @"readId": m[@"id"] ?: @0 } mutableCopy];
            if ([m[@"serviceLinks"] isKindOfClass:[NSArray class]]) srow[@"links"] = m[@"serviceLinks"];   // (1.10.4)
            if ([m[@"servicePhoto"] isKindOfClass:[NSDictionary class]]) srow[@"photo"] = m[@"servicePhoto"];   // (1.18.0)
            [rows addObject:srow];
            if (prevRow) prevRow[@"last"] = @YES;
            prev = nil;
            prevRow = nil;
            continue;
        }
        BOOL attached = prev && [prev[@"senderId"] isEqual:m[@"senderId"]] && [prev[@"out"] isEqual:m[@"out"]] &&
            date - [prev[@"date"] doubleValue] < kGroupGap;
        if (!attached && prevRow) prevRow[@"last"] = @YES;
        NSMutableDictionary *row = [@{ @"kind": @"msg", @"msg": m, @"first": @(!attached), @"last": @NO,
            @"name": @(!attached && self.rgGroup && ![m[@"out"] boolValue]), @"avatar": @(self.rgGroup) } mutableCopy];
        [rows addObject:row];
        prev = m;
        prevRow = row;
    }
    if (prevRow) prevRow[@"last"] = @YES;
    return rows;
}

// Rows of messages that didn't change (same message, same place in its
// group) are the old ones, with their measured layout: a refresh then only
// measures what's new or edited.
- (NSMutableArray *)reuseRows:(NSMutableArray *)rows {
    RGPERF("chat.reuseRows");
    // (1.19.0) Rows made in another look have its colors and sizes.
    NSString *look = [RGAppearance ident];
    BOOL sameLook = [self.rgRowsLook isEqualToString:look];
    self.rgRowsLook = look;
    if (!self.rgRows.count || !sameLook) return rows;
    NSMutableDictionary *old = [NSMutableDictionary dictionaryWithCapacity:self.rgRows.count];
    for (NSDictionary *r in self.rgRows) {
        id key = [r[@"kind"] isEqualToString:@"msg"] ? (r[@"msg"][@"uid"] ?: r[@"msg"][@"id"]) : r[@"text"];
        if (key) old[key] = r;
    }
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *r = rows[i];
        BOOL msg = [r[@"kind"] isEqualToString:@"msg"];
        id key = msg ? (r[@"msg"][@"uid"] ?: r[@"msg"][@"id"]) : r[@"text"];
        NSDictionary *o = key ? old[key] : nil;
        if (!o || ![o[@"kind"] isEqualToString:r[@"kind"]]) continue;
        if (msg) {
            if (![o[@"first"] isEqual:r[@"first"]] || ![o[@"last"] isEqual:r[@"last"]] ||
                ![o[@"name"] isEqual:r[@"name"]] || ![o[@"avatar"] isEqual:r[@"avatar"]]) continue;
            if (o[@"msg"] != r[@"msg"] && ![o[@"msg"] isEqual:r[@"msg"]]) continue;
        } else if (o[@"links"] != r[@"links"] && ![o[@"links"] isEqual:r[@"links"]]) {
            continue;   // (1.10.4: a service line's names came: a row kept from before had none)
        } else if (o[@"photo"] != r[@"photo"] && ![o[@"photo"] isEqual:r[@"photo"]]) {
            continue;   // (1.18.0: two "changed the group photo" lines with different photos)
        }
        rows[i] = o;
    }
    return rows;
}

// Our sender id, from our last message here (so a pending message joins
// the group of ours before it), else 0.
- (NSNumber *)mySenderId {
    for (NSDictionary *m in [self.rgMessages reverseObjectEnumerator]) {
        if ([m[@"out"] boolValue] && [m[@"senderId"] isKindOfClass:[NSNumber class]]) return m[@"senderId"];
    }
    return @0;
}

- (BOOL)isAtBottom {
    UITableView *t = self.rgTable;
    CGFloat bottom = t.contentOffset.y + t.bounds.size.height - t.contentInset.bottom;
    return bottom >= t.contentSize.height - 40;
}

// 1.20.1: the chat opened at the "Unread messages" line keeps it at the
// top of the list (under the pinned bar / strip: the table's top inset)
// until the user scrolls or the chat is moved on purpose. Rows coming
// above it, the older loader, a second answer and bars changing height
// moved it, and the chat sometimes opened above the line.
- (void)holdLine {
    RGPERF("chat.holdLine");
    if (!self.rgHoldLine) return;
    UITableView *t = self.rgTable;
    if (t.isDragging || t.isDecelerating || t.isTracking) { self.rgHoldLine = NO; return; }
    NSUInteger row = NSNotFound;
    for (NSUInteger i = 0; i < self.rgRows.count; i++) if ([self.rgRows[i][@"unread"] boolValue]) { row = i; break; }
    if (row == NSNotFound || (NSInteger)row >= [t numberOfRowsInSection:0]) return;
    [t layoutIfNeeded];
    CGFloat y = [t rectForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]].origin.y - t.contentInset.top;
    CGFloat maxY = MAX(-t.contentInset.top, t.contentSize.height + t.contentInset.bottom - t.bounds.size.height);
    y = MAX(-t.contentInset.top, MIN(y, maxY));
    if (fabsf(y - t.contentOffset.y) > 0.5f) t.contentOffset = CGPointMake(0, y);
}

- (void)scrollToBottom:(BOOL)animated {
    self.rgHoldLine = NO;
    if (!self.rgRows.count) return;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:self.rgRows.count - 1 inSection:0]
                        atScrollPosition:UITableViewScrollPositionBottom animated:animated];
}

#pragma mark - older messages

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    RGPERF("chat.scroll");
    if (scrollView != self.rgTable) return;   // (the @ suggestions)
    // The pinned bar follows where the user scrolls (1.2.0).
    if (scrollView.isDragging) self.rgPinLocked = NO;
    if (scrollView.isDragging) self.rgHoldLine = NO;
    [self updatePin];
    if (scrollView.isDragging || scrollView.isDecelerating) [self updateFloatDate];
    // Scrolled to the latest by hand: the reply trail is done.
    if (self.rgTrail.count && !self.rgAround && (scrollView.isDragging || scrollView.isDecelerating) && [self isAtBottom])
        [self.rgTrail removeAllObjects];
    [self updateJump];
    // Still for 150 ms (also with a finger resting on it): settled.
    self.rgScrolling = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self performSelector:@selector(scrollQuiet) withObject:nil afterDelay:0.15 inModes:@[NSRunLoopCommonModes]];
    // Coasting into the top with older messages waiting: the scroll ends
    // there and they go in now, instead of after the bounce.
    if (self.rgSettled.count && scrollView.isDecelerating && !scrollView.isDragging &&
        scrollView.contentOffset.y <= -scrollView.contentInset.top) {
        [scrollView setContentOffset:CGPointMake(0, -scrollView.contentInset.top) animated:NO];
        self.rgScrolling = NO;
        [self runSettled];
        return;
    }
    // Near the end of a page around a message: newer ones (0.7.5).
    if (self.rgAround && !self.rgLoadingNewer && !self.rgLoadingAround && (scrollView.isDragging || scrollView.isDecelerating) &&
        [NSDate timeIntervalSinceReferenceDate] - self.rgLastNewer > 1) {
        NSIndexPath *bottom = [[self.rgTable indexPathsForVisibleRows] lastObject];
        if (bottom && bottom.row >= (NSInteger)self.rgRows.count - 25) [self loadNewer];
    }
    // Near the top while the user scrolls: the next older batch.
    if (!self.rgLoaded || !self.rgHasOlder || (!scrollView.isDragging && !scrollView.isDecelerating)) return;
    // 25 rows left above the screen (0.5.6, the website's LOAD_WHEN_LEFT).
    NSIndexPath *top = [[self.rgTable indexPathsForVisibleRows] firstObject];
    if (!top || top.row > 25) return;
    // (1.6.1: a batch still being put in, or one a second ago: asked again
    // once that's done. Until then the scroll could stop at the loader
    // with nothing asked for, until the user scrolled away and back.)
    if (self.rgLoadingOlder || [NSDate timeIntervalSinceReferenceDate] - self.rgLastOlder < 1) {
        self.rgOlderWanted = YES;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(olderIfWanted) object:nil];
        [self performSelector:@selector(olderIfWanted) withObject:nil afterDelay:1.05 inModes:@[NSRunLoopCommonModes]];
        return;
    }
    [self loadOlder];
}

// The user reached the top while a batch was busy: once it's done, if
// they're still up there.
- (void)olderIfWanted {
    if (!self.rgOlderWanted || !self.rgLoaded || !self.rgHasOlder) return;
    if (self.rgLoadingOlder || [NSDate timeIntervalSinceReferenceDate] - self.rgLastOlder < 1) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(olderIfWanted) object:nil];
        [self performSelector:@selector(olderIfWanted) withObject:nil afterDelay:0.5 inModes:@[NSRunLoopCommonModes]];
        return;
    }
    self.rgOlderWanted = NO;
    NSIndexPath *top = [[self.rgTable indexPathsForVisibleRows] firstObject];
    if (top && top.row <= 25) [self loadOlder];
}

- (void)loadOlder {
    if (!self.rgMessages.count) return;
    self.rgOlderWanted = NO;
    self.rgLoadingOlder = YES;
    self.rgLastOlder = [NSDate timeIntervalSinceReferenceDate];
    NSString *before = [self.rgMessages[0][@"id"] description];
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/older?n=100&before=%@", before]] done:^(NSInteger status, id json, NSString *error) {
        self.rgLoadingOlder = NO;
        long long jump = self.rgJumpTarget;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            self.rgJumpTarget = 0;
            if (self.rgSkeleton) { [self dropSkeleton]; [self scrollToBottom:NO]; }
            return;
        }
        NSArray *older = RGArr(json[@"messages"]);
        self.rgHasOlder = [json[@"hasMore"] boolValue];
        [self showOlderLoader];
        if (!older.count) { if (jump) [self jumpTo:jump]; return; }
        self.rgOlderLoaded = YES;
        // Insert above, keeping what's on screen where it is (measured
        // first, in the background, so it doesn't freeze the scrolling).
        self.rgLoadingOlder = YES;
        [self showMessages:[older arrayByAddingObjectsFromArray:self.rgMessages] anchored:YES then:^(BOOL shown) {
            self.rgLoadingOlder = NO;
            if (self.rgOlderWanted) [self olderIfWanted];
            if (jump) [self jumpTo:jump];   // looking for a replied / pinned message
        }];
    }];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    [self dismissViewControllerAnimated:YES completion:nil];
    BOOL video = [info[UIImagePickerControllerMediaType] isEqualToString:@"public.movie"];
    NSURL *url = info[UIImagePickerControllerMediaURL];
    UIImage *image = info[UIImagePickerControllerOriginalImage];
    if (video ? !url : !image) return;
    if (self.rgAttachments.count >= kMaxAttachments) return;
    NSMutableDictionary *a = [self newAttachment:video];
    if (self.rgAsFiles) a[@"pendingFile"] = @YES;   // (1.11.0: made a file once it's prepared)
    dispatch_async([RGChatViewController prepQueue], ^{
        UIImage *thumb = nil;
        if (video) {
            NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
            AVURLAsset *asset = [AVURLAsset URLAssetWithURL:url options:nil];
            [self prepared:a data:data thumb:[RGChatViewController frameOf:asset] duration:(long)CMTimeGetSeconds(asset.duration) video:YES temp:nil];
        } else {
            NSData *data = [RGChatViewController jpegOf:image thumb:&thumb];
            [self prepared:a data:data thumb:thumb duration:0 video:NO temp:nil];
        }
    });
}

- (void)messageCell:(RGMessageCell *)cell openSender:(NSDictionary *)message {
    [self.rgInput resignFirstResponder];
    [RGInfoViewController openSender:message from:self];
}

- (void)messageCell:(RGMessageCell *)cell react:(NSString *)emoji message:(long long)messageId on:(BOOL)on {
    // (1.20.1: a custom emoji's pill, 'custom:<id>', with its picture)
    if ([emoji hasPrefix:@"custom:"])
        [self react:@{ @"emoji": emoji, @"pic": [NSString stringWithFormat:@"/api/v1/custom-emoji/%@?s=64", [emoji substringFromIndex:7]] } message:messageId on:on];
    else [self react:@{ @"emoji": emoji } message:messageId on:on];
}

#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (tableView == self.rgSuggest) return self.rgSuggestions.count;
    return self.rgRows.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.rgSuggest) return 40;
    return [RGMessageCell prepare:self.rgRows[indexPath.row] width:tableView.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RGPERF("chat.cell");
    if (tableView == self.rgSuggest && self.rgSuggestions[indexPath.row][@"command"]) {
        // (1.22.3) A bot command: "/name" and what it does.
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"command"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"command"];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
            cell.detailTextLabel.font = [UIFont systemFontOfSize:14];
            cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
            cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
            UIView *back = [[UIView alloc] init];
            back.backgroundColor = RGColor(0xffffff, 0x1b2128);
            cell.backgroundView = back;
            cell.textLabel.backgroundColor = cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        }
        NSDictionary *c = self.rgSuggestions[indexPath.row];
        cell.textLabel.text = [@"/" stringByAppendingString:RGStr(c[@"command"])];
        cell.detailTextLabel.text = RGStr(c[@"description"]);
        return cell;
    }
    if (tableView == self.rgSuggest) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"member"];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"member"];
            cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
            cell.detailTextLabel.font = [UIFont systemFontOfSize:14];
            cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
            cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
            UIView *back = [[UIView alloc] init];
            back.backgroundColor = RGColor(0xffffff, 0x1b2128);
            cell.backgroundView = back;
            cell.textLabel.backgroundColor = cell.detailTextLabel.backgroundColor = [UIColor clearColor];
        }
        NSDictionary *member = self.rgSuggestions[indexPath.row];
        cell.textLabel.text = RGStr(member[@"name"]);
        NSString *username = RGStr(member[@"username"]);
        cell.detailTextLabel.text = username.length ? [@"@" stringByAppendingString:username] : @"";
        return cell;
    }
    RGMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"];
    if (!cell) cell = [[RGMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
    cell.rgDelegate = self;
    cell.transform = CGAffineTransformIdentity;   // (1.22.3: never a slide of vanish: left over)
    NSMutableDictionary *row = self.rgRows[indexPath.row];
    [RGMessageCell prepare:row width:tableView.bounds.size.width];
    [cell showRow:row];
    [cell showSelecting:self.rgSelecting selected:self.rgSelecting ? [NSSet setWithArray:self.rgSelected.array] : nil animated:NO];
    if (self.rgPeek) cell.contentView.userInteractionEnabled = NO;   // (1.10.2: a tap opens the chat)
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.rgSuggest) {
        [tableView deselectRowAtIndexPath:indexPath animated:NO];
        [self pickSuggestion:self.rgSuggestions[indexPath.row]];
        return;
    }
    NSDictionary *row = self.rgRows[indexPath.row];
    if (![row[@"kind"] isEqualToString:@"msg"]) return;
    // (1.10.7: in Select a tap only picks; the table's own selection still
    // came through now and then, and the menu opened.)
    if (self.rgSelecting) {
        [tableView deselectRowAtIndexPath:indexPath animated:NO];
        // (No recognizer took the tap: the row itself is picked.)
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - self.rgSelectTapAt >= 0.2) { self.rgSelectTapAt = now; [self selectAt:CGPointMake(NAN, NAN) path:indexPath]; }
        return;
    }
    // (The second tap of a double one selects the row too: no menu then.)
    if ([NSDate timeIntervalSinceReferenceDate] - self.rgDoubleTapAt < 0.5) return;
    if (![RGTheme quickReaction].length || [row[@"msg"][@"uid"] isKindOfClass:[NSString class]]) { [self openMenu:row[@"msg"]]; return; }
    // (1.10.5) A second tap may come: then it's a quick reaction.
    // (Cancelled by name: cancelling openMenu: with a nil object only
    // matches requests made with nil, so the menu still opened.)
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWaitingMenu) object:nil];
    self.rgMenuWaiting = row[@"msg"];
    [self performSelector:@selector(openWaitingMenu) withObject:nil afterDelay:0.3];
}

- (void)openWaitingMenu {
    NSDictionary *m = self.rgMenuWaiting;
    self.rgMenuWaiting = nil;
    if (m && !self.rgSelecting) [self openMenu:m];
}

- (void)doubleTapped:(UITapGestureRecognizer *)g {
    NSString *emoji = [RGTheme quickReaction];
    if (!emoji.length || self.rgSelecting || self.rgPeek) return;
    // (1.21.2) Both taps in one place: UIKit takes two taps up to ~45 pt
    // apart (quick taps on two files' buttons reacted).
    CGPoint a = _rgTapPoints[0], b = _rgTapPoints[1];
    if (hypotf(a.x - b.x, a.y - b.y) > 12) return;
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[g locationInView:self.rgTable]];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return;
    NSDictionary *m = self.rgRows[path.row][@"msg"];
    if (![m isKindOfClass:[NSDictionary class]] || m[@"uid"] || [m[@"service"] isKindOfClass:[NSString class]] || ![m[@"id"] longLongValue]) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWaitingMenu) object:nil];
    self.rgMenuWaiting = nil;
    self.rgDoubleTapAt = [NSDate timeIntervalSinceReferenceDate];
    BOOL mine = NO;
    for (NSDictionary *r in (RGArr(m[@"reactions"])))
        if ([r isKindOfClass:[NSDictionary class]] && [r[@"emoji"] isEqual:emoji] && [r[@"chosen"] boolValue]) mine = YES;
    NSString *pic = @"";
    for (NSDictionary *c in [RGTheme quickReactionChoices]) if ([c[@"emoji"] isEqual:emoji]) pic = c[@"pic"];
    long long target = [m[@"reactId"] longLongValue] ?: [m[@"id"] longLongValue];
    [self react:@{ @"emoji": emoji, @"pic": pic } message:target on:!mine];
}

- (void)messageCell:(RGMessageCell *)cell openPhoto:(NSDictionary *)photo image:(UIImage *)image {
    if ([photo[@"map"] isKindOfClass:[NSDictionary class]]) { [self openMap:photo[@"map"] message:[photo[@"msg"] longLongValue]]; return; }
    [self.rgInput resignFirstResponder];
    NSString *full = [photo[@"full"] length] ? photo[@"full"] : photo[@"src"];
    // Photos swipe through the chat's photos; a video's preview stands alone.
    long long msgId = [photo[@"video"] boolValue] ? 0 : [photo[@"msg"] longLongValue];
    RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithChat:self.rgChatId msg:msgId full:full placeholder:image];
    if (msgId) {
        __weak RGChatViewController *weakSelf = self;
        viewer.onHold = ^(RGPhotoViewer *v, NSDictionary *item, UIImage *held) { [weakSelf viewer:v held:item image:held]; };
    }
    self.rgViewer = viewer;
    [self presentViewController:viewer animated:YES completion:nil];
}

- (void)messageCell:(RGMessageCell *)cell play:(NSDictionary *)media file:(NSString *)file {
    [self.rgInput resignFirstResponder];
    NSString *kind = media[@"kind"];
    // (1.21.1) A picture sent as a file: the photo viewer (its hold: Save
    // Image / Go to Message... of that message).
    RGPhotoViewer *pictures = [kind isEqual:@"file"] ? [RGPhotoViewer imageFileViewer:media] : nil;
    if (pictures) {
        long long mid = [[RGStr(media[@"url"]) lastPathComponent] longLongValue];
        __weak RGChatViewController *weakSelf = self;
        if (mid) pictures.onHold = ^(RGPhotoViewer *v, NSDictionary *item, UIImage *held) { [weakSelf viewer:v held:@{ @"id": @(mid), @"imageFile": media } image:held]; };
        self.rgViewer = pictures;
        [self presentViewController:pictures animated:YES completion:nil];
        return;
    }
    if (!file) return;
    if ([kind isEqual:@"file"]) { [self openDocument:file menu:NO]; return; }
    if ([kind isEqual:@"gif"]) {   // (bigger, still looping: like the website's viewer)
        [self presentViewController:[[RGGifViewer alloc] initWithFile:file] animated:YES completion:nil];
        return;
    }
    [[RGMedia shared] stopAudio];
    MPMoviePlayerViewController *player = [[MPMoviePlayerViewController alloc] initWithContentURL:[NSURL fileURLWithPath:file]];
    if ([kind isEqual:@"gif"]) player.moviePlayer.repeatMode = MPMovieRepeatModeOne;   // (opened bigger, still looping)
    else [[RGMedia shared] activate];   // (a video's sound takes the audio, given back when it closes)
    [self presentMoviePlayerViewControllerAnimated:player];
}

- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller {
    return self.navigationController ?: self;
}

- (void)startForwardFrom:(long long)chatId ids:(NSString *)ids line:(NSString *)line {
    [self view];   // the strip exists from here on
    self.rgFwdFrom = chatId;
    self.rgFwdIds = ids;
    self.rgFwdLine = line;
    self.rgStripTitle.text = self.rgFwdCopy ? RGL(@"Forward without the sender's name") : RGL(@"Forward message");
    self.rgStripText.text = line;
    self.rgMode = @"forward";
    [self showStrip];
}

// A tap in a poll: a vote, its results, or adding an option.
- (void)messageCell:(RGMessageCell *)cell poll:(NSString *)action options:(NSArray *)options {
    NSDictionary *m = cell.rgMessage;
    long long mid = [m[@"id"] longLongValue];
    if (!mid) return;
    if ([action isEqual:@"vote"]) {
        [self pollRequest:mid action:@"vote" fields:@{ @"options": [options componentsJoinedByString:@","] } failure:RGL(@"Couldn't vote.")];
    } else if ([action isEqual:@"results"]) {
        [self showPollResults:m];
    } else if ([action isEqual:@"add"]) {
        UIAlertView *ask = [[UIAlertView alloc] initWithTitle:RGL(@"Add an option") message:nil delegate:self cancelButtonTitle:RGL(@"Cancel") otherButtonTitles:RGL(@"Add"), nil];
        ask.alertViewStyle = UIAlertViewStylePlainTextInput;
        ask.tag = 870;
        objc_setAssociatedObject(ask, "rgPollMessage", @(mid), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [ask show];
    }
}

- (void)alertView:(UIAlertView *)alert clickedButtonAtIndex:(NSInteger)index {
    if (alert.tag != 870 || index == alert.cancelButtonIndex) return;
    long long mid = [objc_getAssociatedObject(alert, "rgPollMessage") longLongValue];
    NSString *text = [[alert textFieldAtIndex:0].text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (mid && text.length) [self pollRequest:mid action:@"add" fields:@{ @"text": text } failure:RGL(@"Couldn't add it.")];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (sheet.tag == kViewerSheet || sheet.tag == kViewerDeleteSheet) { [self viewerSheet:sheet clicked:index]; return; }
    if (sheet.tag == kStripSheet) { if (index >= 0 && index != sheet.cancelButtonIndex) [self stripOption:[sheet buttonTitleAtIndex:index]]; return; }
    if (sheet.tag == kScheduleSheet) { if (index != sheet.cancelButtonIndex) [self scheduleSheetClicked:index]; return; }
    if (sheet.tag == kSelectDeleteSheet) {
        if (index >= 0 && index != sheet.cancelButtonIndex) [self deleteSelected:[[sheet buttonTitleAtIndex:index] isEqualToString:RGL(@"Delete for everyone")]];
        return;
    }
    if (sheet.tag == kQueuedSheet) {
        NSString *uid = self.rgQueuedUid, *title = index >= 0 ? [sheet buttonTitleAtIndex:index] : @"";
        self.rgQueuedUid = nil;
        if (!uid || index == sheet.cancelButtonIndex) return;
        if ([title isEqualToString:RGL(@"Delete")]) [[RGOutbox shared] cancel:uid];
        else if ([title isEqualToString:RGL(@"Try Again")]) [[RGOutbox shared] retry:uid];
        else if ([title isEqualToString:RGL(@"Try Now")]) [[RGOutbox shared] retry:uid];
        return;
    }
    if (sheet.tag == kAttachMoreSheet || sheet.tag == kAttachItemSheet) {
        NSString *title = index >= 0 && index != sheet.cancelButtonIndex ? [sheet buttonTitleAtIndex:index] : @"";
        NSMutableDictionary *a = self.rgSheetAttachment;
        self.rgSheetAttachment = nil;
        if ([title isEqualToString:RGL(@"Send Separately")] || [title isEqualToString:RGL(@"Send as a Group")]) {
            self.rgFilesApart = [title isEqualToString:RGL(@"Send Separately")];
            [self showAttachments];
        }
        else if ([title isEqualToString:RGL(@"Send as Files")]) [self setAsFiles:YES];
        else if ([title isEqualToString:RGL(@"Send as Photos and Videos")]) [self setAsFiles:NO];
        else if ([title isEqualToString:RGL(@"Hide All with Spoiler")] || [title isEqualToString:RGL(@"Remove All Spoilers")]) {
            BOOL on = [title isEqualToString:RGL(@"Hide All with Spoiler")];
            for (NSMutableDictionary *x in self.rgAttachments) { if (on) x[@"spoiler"] = @YES; else [x removeObjectForKey:@"spoiler"]; }
            [self showAttachments];
        } else if ([title isEqualToString:RGL(@"Hide with Spoiler")] || [title isEqualToString:RGL(@"Remove Spoiler")]) {
            if ([title isEqualToString:RGL(@"Hide with Spoiler")]) a[@"spoiler"] = @YES; else [a removeObjectForKey:@"spoiler"];
            [self showAttachments];
        } else if ([title isEqualToString:RGL(@"Edit Photo")]) {
            [self editAttachment:a];
        }
        return;
    }
    if (sheet.tag == kAttachSheet) {
        NSString *title = index >= 0 && index != sheet.cancelButtonIndex ? [sheet buttonTitleAtIndex:index] : @"";
        if ([title isEqualToString:RGL(@"Take Photo or Video")]) [self pickFrom:UIImagePickerControllerSourceTypeCamera];
        else if ([title isEqualToString:RGL(@"Choose Photo or Video")]) [self chooseExisting];
        else if ([title isEqualToString:RGL(@"Music")]) [self chooseMusic];
        else if ([title isEqualToString:RGL(@"File")]) [self chooseFiles];
        else if ([title isEqualToString:RGL(@"Poll")]) [self newPoll];
        else if ([title isEqualToString:RGL(@"Location")]) [self newLocation];
        else self.rgSwapTarget = 0;
        return;
    }
    if (sheet.tag == kStopPollSheet) {
        long long mid = self.rgStopPoll;
        self.rgStopPoll = 0;
        if (mid && index == sheet.destructiveButtonIndex) [self pollRequest:mid action:@"stop" fields:@{} failure:RGL(@"Couldn't stop it.")];
        return;
    }
    // Delete's second step.
    NSDictionary *m = self.rgSheetMsg;
    self.rgSheetMsg = nil;
    BOOL deleting = self.rgDeleteSheet;
    self.rgDeleteSheet = NO;
    if (!deleting || !m || index == sheet.cancelButtonIndex || index < 0) return;
    [self deleteMessage:m forAll:[[sheet buttonTitleAtIndex:index] isEqualToString:RGL(@"Delete for everyone")]];
}

- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    if (sheet.tag == kViewerSheet || sheet.tag == kViewerDeleteSheet || sheet.tag == kScheduleSheet || sheet.tag == kAttachSheet || sheet.tag == kQueuedSheet || sheet.tag == kSelectDeleteSheet || sheet.tag == kStopPollSheet ||
        sheet.tag == kAttachMoreSheet || sheet.tag == kAttachItemSheet) return;
    if (index == sheet.cancelButtonIndex || index < 0) { self.rgSheetMsg = nil; self.rgDeleteSheet = NO; }
}

- (void)messageCell:(RGMessageCell *)cell jumpTo:(long long)messageId {
    // The reply is kept on the trail, for ↓ to come back to.
    NSIndexPath *p = [self.rgTable indexPathForCell:cell];
    long long from = p && p.row < (NSInteger)self.rgRows.count ? [self.rgRows[p.row][@"msg"][@"id"] longLongValue] : 0;
    if (from && ![[self.rgTrail lastObject] isEqual:@(from)]) [self.rgTrail addObject:@(from)];
    NSDictionary *q = [cell replyQuote];
    self.rgJumpQuote = q ? @{ @"id": @(messageId), @"text": q[@"text"], @"pos": q[@"pos"] } : nil;
    [self jumpTo:messageId];
}

// (1.21.2) The double tap: never from a button (download, play, a link's
// control), and where each tap landed, for doubleTapped:.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g != self.rgDoubleTap) return YES;
    for (UIView *v = touch.view; v && v != self.rgTable; v = v.superview) if ([v isKindOfClass:[UIControl class]]) return NO;
    _rgTapPoints[0] = _rgTapPoints[1];
    _rgTapPoints[1] = [touch locationInView:self.rgTable];
    return YES;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    // (1.12.0: holding Send schedules; holding the mic records.)
    if (g == self.rgRecordHold) return [self micMode] && !self.rgRecorder && !self.rgSending;
    if (g == self.rgSendHold) return ![self micMode];
    if (self.rgSelecting && (g == self.rgPan || g == self.rgRingPan)) return NO;   // (a tap picks: 1.6.0)
    if (g == self.rgRingPan) {
        // Where the finger went down (the pan starts after some moving).
        CGPoint now = [g locationInView:self.rgTable], moved = [self.rgRingPan translationInView:self.rgTable];
        CGPoint start = CGPointMake(now.x - moved.x, now.y - moved.y);
        for (UIView *hit = [self.rgTable hitTest:start withEvent:nil]; hit; hit = hit.superview) {
            if (![hit isKindOfClass:[RGPhotoTile class]]) continue;
            RGPhotoTile *tile = (RGPhotoTile *)hit;
            if (![tile ringContains:[self.rgTable convertPoint:start toView:tile]]) return NO;
            self.rgRingTile = tile;
            return YES;
        }
        return NO;
    }
    if (g != self.rgPan) return YES;
    CGPoint v = [self.rgPan velocityInView:self.rgTable];
    if (v.x >= 0 || fabsf(v.x) < fabsf(v.y) * 1.5f || self.rgInput.hidden) return NO;
    // A voice message's waveform, a playing video message's ring: they
    // take drags themselves (0.8.2).
    for (UIView *hit = [self.rgTable hitTest:[self.rgPan locationInView:self.rgTable] withEvent:nil]; hit; hit = hit.superview) {
        if ([hit respondsToSelector:@selector(rgTakesDrags)] && [hit rgTakesDrags]) return NO;
    }
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[self.rgPan locationInView:self.rgTable]];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return NO;
    NSDictionary *row = self.rgRows[path.row];
    NSDictionary *m = row[@"msg"];
    if (![row[@"kind"] isEqualToString:@"msg"] || ![m[@"id"] longLongValue]) return NO;
    self.rgSwipeCell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
    self.rgSwipeMsg = m;
    // (1.15.0) Started on one photo of an album: a reply to that photo.
    if ([m[@"albumItems"] count] > 1 && [self.rgSwipeCell isKindOfClass:[RGMessageCell class]]) {
        CGPoint now = [self.rgPan locationInView:self.rgTable], moved = [self.rgPan translationInView:self.rgTable];
        CGPoint start = CGPointMake(now.x - moved.x, now.y - moved.y);
        long long tile = [self.rgSwipeCell tileMessageAt:[self.rgTable convertPoint:start toView:self.rgSwipeCell]];
        if (tile && tile != [m[@"headId"] longLongValue])
            for (NSDictionary *one in self.rgMessages) if ([one[@"id"] longLongValue] == tile) { self.rgSwipeMsg = one; break; }
    }
    return self.rgSwipeCell != nil;
}

- (void)openAt:(long long)messageId search:(NSString *)query found:(NSDictionary *)found {
    self.rgSearchQ = query;
    self.rgSearchIds = [NSMutableArray array];
    for (id n in RGArr(found[@"ids"]))
        if ([n isKindOfClass:[NSNumber class]]) [self.rgSearchIds addObject:n];
    self.rgSearchTotal = MAX([found[@"total"] integerValue], (NSInteger)self.rgSearchIds.count);
    self.rgSearchNext = [found[@"next"] longLongValue];
    self.rgSearchAt = messageId;
    self.rgSearchLoading = NO;
    [self showSearch];
    [self openAt:messageId];
}

- (void)openAt:(long long)messageId quote:(NSString *)quote position:(NSInteger)position {
    if (quote.length) self.rgJumpQuote = @{ @"id": @(messageId), @"text": quote, @"pos": @(position) };
    [self openAt:messageId];
}

// A reply's quote of another chat's message (1.13.0): that chat, there.
- (void)messageCell:(RGMessageCell *)cell openReply:(NSDictionary *)reply {
    long long chatId = [reply[@"chat"] longLongValue], mid = [reply[@"msg"] longLongValue];
    if (!chatId || !mid) {
        // (Like Telegram: where it's from, since it can't be opened.)
        [self notice:[reply[@"away"] isEqual:@"private"] ? RGL(@"This reply is from a private chat.") : RGL(@"The original message isn't available here.")];
        return;
    }
    NSString *quote = RGStrOrNil(reply[@"quoteText"]);
    NSInteger pos = [reply[@"quotePos"] integerValue];
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat-row/%lld", chatId] done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] isKindOfClass:[NSNumber class]]) {
            RGAlert(nil, error ?: RGL(@"Couldn't open that chat."));
            return;
        }
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:json];
        [vc openAt:mid quote:quote position:pos];
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

- (void)openAt:(long long)messageId {
    // (Already open, from its info's shared media: there now.)
    if (self.rgLoaded) { [self jumpTo:messageId animated:NO]; return; }
    self.rgOpenAt = messageId;
}

// Web links open in Safari, except t.me ones (like the website's /resolve):
// those, @mentions and mentions by id open the chat here.
// 1.10.5: →A: the speech as text, or hidden again.
// 1.11.0: a reaction pill held: who reacted.
- (void)messageCellReactors:(RGMessageCell *)cell {
    long long mid = [cell.rgMessage[@"reactId"] longLongValue] ?: [cell.rgMessage[@"id"] longLongValue];
    if (!mid || self.rgSelecting) return;
    RGViewersViewController *vc = [[RGViewersViewController alloc] initReactorsInChat:self.rgChatId message:mid];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)messageCell:(RGMessageCell *)cell transcribe:(NSDictionary *)message {
    if (![message[@"id"] longLongValue]) return;
    [self transcribe:message show:![self.rgTranscripts containsObject:@([message[@"id"] longLongValue])]];
}

// 1.10.5: a button under a bot's message. The server presses it (looked
// up on the message there): a callback's answer shows as a note or an
// alert, a link opens like one in a message, Copy copies.
- (void)messageCell:(RGMessageCell *)cell button:(NSDictionary *)button {
    long long mid = [cell.rgMessage[@"id"] longLongValue];
    if (!mid) return;
    NSDictionary *fields = @{ @"msg": @(mid), @"row": button[@"row"] ?: @0, @"col": button[@"col"] ?: @0 };
    [[RGAPI shared] post:[self path:@"/button"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        [self recheck:mid];
        if (error || ![json isKindOfClass:[NSDictionary class]]) { [self tell:error ?: RGL(@"The bot didn't answer.")]; return; }
        NSString *url = RGStr(json[@"url"]);
        NSString *text = RGStr(json[@"text"]);
        if ([button[@"kind"] isEqual:@"copy"] && text.length) {
            [UIPasteboard generalPasteboard].string = text;
            [self tell:RGL(@"Copied.")];
            return;
        }
        if (text.length && [json[@"alert"] boolValue])
            RGAlert(nil, text);
        else if (text.length) [self tell:text];
        if (url.length) [self messageCell:cell openLink:@"url" value:url];
    }];
}

- (void)messageCell:(RGMessageCell *)cell openLink:(NSString *)kind value:(NSString *)value {
    if ([kind isEqualToString:@"url"]) {
        NSString *u = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        // (1.21.0: every Telegram link, read by TDLib: chats, posts,
        // invites, sticker packs.)
        if ([RGLinks isTelegramLink:u]) { [RGLinks open:u in:self.navigationController]; return; }
        if ([u rangeOfString:@"://"].location == NSNotFound) u = [@"http://" stringByAppendingString:u];
        NSURL *url = [NSURL URLWithString:u];
        if (url && ([url.scheme.lowercaseString isEqualToString:@"http"] || [url.scheme.lowercaseString isEqualToString:@"https"]))
            [[UIApplication sharedApplication] openURL:url];
    } else if ([kind isEqualToString:@"email"]) {
        NSURL *url = [NSURL URLWithString:[@"mailto:" stringByAppendingString:[value stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]]];
        if (url) [[UIApplication sharedApplication] openURL:url];
    } else if ([kind isEqualToString:@"phone"]) {
        NSString *digits = [[value componentsSeparatedByCharactersInSet:[[NSCharacterSet characterSetWithCharactersInString:@"+0123456789"] invertedSet]] componentsJoinedByString:@""];
        NSURL *url = [NSURL URLWithString:[@"tel:" stringByAppendingString:digits]];
        if (url) [[UIApplication sharedApplication] openURL:url];
    } else if ([kind isEqualToString:@"mention"]) {
        [self openChatAt:[@"/api/v1/resolve/" stringByAppendingString:[value stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]]];
    } else if ([kind isEqualToString:@"user"]) {
        [self openChatAt:[@"/api/v1/user/" stringByAppendingString:value]];
    } else if ([kind isEqualToString:@"command"]) {
        // (1.22.0) A bot command: sent to the chat, like Telegram (only
        // where we may write; through the outbox, like a bot key).
        if (self.rgInput.hidden || self.rgSelecting) return;
        [self queueItem:[@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
            @"fields": @{ @"text": value }, @"attachments": @[] } mutableCopy]];
    } else if ([kind isEqualToString:@"hashtag"]) {
        // (1.22.0) The chat searched for it, with All Chats / Public Posts.
        NSDictionary *chat = self.rgChatRow ?: @{ @"id": @(self.rgChatId), @"title": self.title ?: @"" };
        [self.navigationController pushViewController:[[RGChatSearchViewController alloc] initWithChat:chat query:value] animated:YES];
    } else if ([kind isEqualToString:@"emoji"]) {
        // (1.20.0) A custom emoji: its pack.
        __weak RGChatViewController *weakSelf = self;
        [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/custom-emoji/%@/set", value] done:^(NSInteger status, id json, NSString *error) {
            NSString *set = RGStrOrNil(RGDict(json)[@"set"]);
            if (set.length) [weakSelf messageCell:cell openPack:set];
            else if (error) RGAlert(nil, error);
        }];
    }
}

// "N comments" (0.7.5): the discussion group's thread for the post.
- (void)messageCell:(RGMessageCell *)cell openComments:(long long)postId {
    // (1.17.0) A reply in the Replies chat: its comments, at it.
    for (NSDictionary *m in self.rgMessages) {
        if (![m isKindOfClass:[NSDictionary class]] || [m[@"id"] longLongValue] != postId || ![m[@"viewReply"] boolValue]) continue;
        [self viewReply:postId];
        return;
    }
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/comments/%lld", self.rgChatId, postId] done:^(NSInteger status, id json, NSString *error) {
        NSDictionary *chat = [json isKindOfClass:[NSDictionary class]] ? json[@"chat"] : nil;
        if (![chat isKindOfClass:[NSDictionary class]] || ![json[@"thread"] isKindOfClass:[NSString class]]) {
            RGAlert(nil, error ?: RGL(@"Comments aren't available for this post."));
            return;
        }
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat thread:json[@"thread"]];
        self.rgCommentsPost = postId;
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

#pragma mark - loading (0.5.7)

// A chat with nothing kept yet: its background with the loader in the
// middle (Telegram's way; 0.5.5's placeholder bubbles are gone).
- (UIView *)loadingView:(CGRect)frame {
    UIView *v = [[UIView alloc] initWithFrame:frame];
    // Its own height, not the table's (0.6.2): the table shrinks when the
    // send bar settles, which carried the loader up before it went.
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    v.userInteractionEnabled = NO;
    v.backgroundColor = [UIColor clearColor];
    RGLoader *loader = [[RGLoader alloc] initWithSide:40];
    loader.rgState = RGLoaderBusy;
    loader.center = CGPointMake(roundf(frame.size.width / 2), roundf(frame.size.height / 2));
    loader.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [v addSubview:loader];
    return v;
}

// Above the first loaded message while there are older ones: the loader,
// which shows when the list is scrolled into the top (they're coming).
- (void)showOlderLoader {
    UITableView *t = self.rgTable;
    if (!self.rgHasOlder) {
        if (t.tableHeaderView) {
            CGFloat h = t.tableHeaderView.frame.size.height, y = t.contentOffset.y;
            t.tableHeaderView = nil;
            t.contentOffset = CGPointMake(0, MAX(-t.contentInset.top, y - h));   // (what's on screen stays put)
        }
        [self holdLine];
        return;
    }
    if (t.tableHeaderView) return;
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, t.bounds.size.width, 56)];
    head.backgroundColor = [UIColor clearColor];
    RGLoader *loader = [[RGLoader alloc] initWithSide:36];
    loader.rgState = RGLoaderBusy;
    loader.center = CGPointMake(roundf(head.bounds.size.width / 2), 28);
    loader.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [head addSubview:loader];
    CGFloat y = t.contentOffset.y;
    t.tableHeaderView = head;
    if (self.rgRows.count) t.contentOffset = CGPointMake(0, y + 56);
    [self holdLine];
}

@end
