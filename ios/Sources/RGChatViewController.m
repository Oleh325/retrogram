#import "RGChatViewController.h"
#import "RGTheme.h"
#import "RGCache.h"
#import "RGLoader.h"
#import <QuartzCore/QuartzCore.h>
#import "RGMessageCell.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGPhotoViewer.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGForwardViewController.h"

extern UIColor *RGChatBackground(void);

static const NSTimeInterval kPoll = 2;      // seconds between refreshes
static const CGFloat kBarHeight = 44;
static const CGFloat kStripHeight = 40;      // reply / edit / forward strip over the box (0.4.1)
static const CGFloat kPinnedHeight = 40;     // the pinned banner under the header (0.4.1)
static const CGFloat kSwipeMax = 80, kSwipeReply = 55;   // swipe left to reply, like the website
static const NSTimeInterval kGroupGap = 900; // like Telegram: same group within 15 min

@interface RGChatViewController ()
@property (nonatomic, assign) long long rgChatId;
@property (nonatomic, copy) NSString *rgTitleText;
@property (nonatomic, assign) NSInteger rgColor;           // the chat's accent (its circle)
@property (nonatomic, assign) BOOL rgSaved;
@property (nonatomic, copy) NSString *rgPhotoURL;           // the chat's photo (0.3.0)
@property (nonatomic, strong) UIImageView *rgHeaderAvatar; // right of the header (0.2.1)
@property (nonatomic, strong) UITableView *rgTable;
@property (nonatomic, strong) UIView *rgBar;
@property (nonatomic, strong) UITextField *rgInput;
@property (nonatomic, strong) UIButton *rgSend;
@property (nonatomic, strong) UILabel *rgBlock;          // why you can't post here
@property (nonatomic, strong) UILabel *rgTitleLabel;
@property (nonatomic, strong) UILabel *rgStatusLabel;
@property (nonatomic, strong) NSArray *rgMessages;      // the API's, oldest first
@property (nonatomic, strong) NSMutableArray *rgRows;
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) BOOL rgGroup;
@property (nonatomic, assign) BOOL rgHasOlder;
@property (nonatomic, assign) BOOL rgLoaded;
@property (nonatomic, assign) BOOL rgFetching;
@property (nonatomic, assign) BOOL rgLoadingOlder;
@property (nonatomic, assign) BOOL rgSending;
@property (nonatomic, assign) BOOL rgOlderLoaded;      // since= from now on
@property (nonatomic, assign) NSTimeInterval rgLastOlder;
@property (nonatomic, assign) CGFloat rgKeyboard;       // keyboard height over the view
@property (nonatomic, strong) NSTimer *rgTimer;
@property (nonatomic, strong) UIButton *rgJump;         // round ↓: back to the latest
// 0.4.1: the strip over the box (reply / edit / forward)
@property (nonatomic, strong) UIView *rgStrip;
@property (nonatomic, strong) UILabel *rgStripTitle, *rgStripText;
@property (nonatomic, copy) NSString *rgMode;           // nil, @"reply", @"edit", @"forward"
@property (nonatomic, assign) long long rgModeId;       // the replied / edited message
@property (nonatomic, assign) long long rgFwdFrom;
@property (nonatomic, copy) NSString *rgFwdIds;         // comma-separated
@property (nonatomic, copy) NSString *rgTextBeforeEdit;
// the pinned banner
@property (nonatomic, strong) UIView *rgPinned;
@property (nonatomic, strong) UILabel *rgPinnedText;
@property (nonatomic, assign) long long rgPinnedId;
// the message menu
@property (nonatomic, strong) NSDictionary *rgSheetMsg;
@property (nonatomic, strong) NSArray *rgSheetActions;
@property (nonatomic, assign) BOOL rgDeleteSheet;
// swipe to reply
@property (nonatomic, strong) UIPanGestureRecognizer *rgPan;
@property (nonatomic, strong) RGMessageCell *rgSwipeCell;
@property (nonatomic, strong) NSDictionary *rgSwipeMsg;
@property (nonatomic, strong) UIImageView *rgSwipeArrow;
// read-only chats (0.5.5): Join, or Mute / Unmute in a channel you read
@property (nonatomic, strong) UIButton *rgBarButton;
@property (nonatomic, assign) BOOL rgJoin, rgMuteBar, rgMuted;
@property (nonatomic, strong) NSDictionary *rgLastAnswer;   // for the cache
@property (nonatomic, strong) NSDictionary *rgCachedAnswer; // from disk, shown on opening
@property (nonatomic, assign) NSTimeInterval rgSavedAt;
@property (nonatomic, strong) NSDictionary *rgChatRow;      // the list's row: the bar before the first answer
@property (nonatomic, assign) NSInteger rgPrepSeq;          // newest rows being measured
@property (nonatomic, strong) NSMutableArray *rgSettled;    // row changes waiting for the list to settle
@property (nonatomic, assign) BOOL rgScrolling;             // moved within the last 150 ms
// placeholder bubbles until the first answer (0.5.5)
@property (nonatomic, strong) UIView *rgSkeleton;
// open at this message once loaded (search results, t.me post links)
@property (nonatomic, assign) long long rgOpenAt;
// jumping to a message that isn't loaded yet: older batches until it is
@property (nonatomic, assign) long long rgJumpTarget;
@property (nonatomic, assign) NSInteger rgJumpTries;
@end

@implementation RGChatViewController


// Chats seen before (0.5.5): their last answer (newest messages) is kept on
// disk (RGCache), so a chat opens on it at once, also offline, and then
// refreshes. The last few chats also keep their measured rows in memory,
// so reopening one needs no measuring at all. Memory goes on a memory
// warning; both go at log out.
static NSMutableDictionary *rowsCache;   // chat id -> rows
static NSMutableArray *rowsCacheOrder;
static const NSUInteger kMemoryChats = 8, kCachedMessages = 100;

+ (void)clearMemory {
    [rowsCache removeAllObjects];
    [rowsCacheOrder removeAllObjects];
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
    for (NSDictionary *m in self.rgMessages) if (![m[@"state"] isEqual:@"sending"]) [keep addObject:m];
    BOOL cut = keep.count > kCachedMessages;
    if (cut) [keep removeObjectsInRange:NSMakeRange(0, keep.count - kCachedMessages)];
    NSMutableDictionary *answer = [self.rgLastAnswer mutableCopy];
    answer[@"messages"] = keep;
    if (cut || self.rgOlderLoaded) answer[@"hasOlder"] = @YES;
    [answer removeObjectForKey:@"version"];   // (the next load is a full one)
    return answer;
}

- (void)saveToCache {
    NSDictionary *answer = [self answerToKeep];
    if (!answer) return;
    [RGCache saveChat:self.rgChatId answer:answer];
    self.rgSavedAt = [NSDate timeIntervalSinceReferenceDate];
    NSNumber *key = @(self.rgChatId);
    rowsCache[key] = self.rgRows;
    [rowsCacheOrder removeObject:key];
    [rowsCacheOrder addObject:key];
    while (rowsCacheOrder.count > kMemoryChats) {
        [rowsCache removeObjectForKey:rowsCacheOrder[0]];
        [rowsCacheOrder removeObjectAtIndex:0];
    }
}

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super init])) {
        _rgChatId = [chat[@"id"] longLongValue];
        _rgTitleText = [chat[@"title"] copy];
        _rgColor = chat[@"color"] && chat[@"color"] != [NSNull null] ? [chat[@"color"] integerValue] : -1;
        _rgSaved = [chat[@"saved"] boolValue];
        _rgPhotoURL = [chat[@"photo"] isKindOfClass:[NSString class]] ? [chat[@"photo"] copy] : nil;
        _rgChatRow = chat;
        _rgMessages = @[];
        _rgRows = [NSMutableArray array];
        self.hidesBottomBarWhenPushed = YES;
    }
    return self;
}

// The table and the field don't retain their delegate (iOS 6): an animated
// scroll still running after Back (e.g. the one after sending) called this
// screen after it was gone and crashed the app (0.1.0).
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.rgTable.delegate = nil;
    self.rgTable.dataSource = nil;
    self.rgInput.delegate = nil;
}

- (NSString *)path:(NSString *)sub {
    return [NSString stringWithFormat:@"/api/v1/chat/%lld%@", self.rgChatId, sub];
}

#pragma mark - view

- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    view.backgroundColor = RGChatBackground();
    self.view = view;
    CGRect b = view.bounds;

    UITableView *t = [[UITableView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, b.size.height - kBarHeight) style:UITableViewStylePlain];
    t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    t.backgroundColor = RGChatBackground();
    t.separatorStyle = UITableViewCellSeparatorStyleNone;
    t.dataSource = self;
    t.delegate = self;
    t.contentInset = UIEdgeInsetsMake(4, 0, 6, 0);
    [view addSubview:t];
    self.rgTable = t;

    // Seen before: its kept answer (and rows) instead of the loader.
    self.rgCachedAnswer = [RGCache chat:self.rgChatId];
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
    UIButton *close = [UIButton buttonWithType:UIButtonTypeCustom];
    close.frame = CGRectMake(b.size.width - 44, 0, 44, kStripHeight);
    close.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [close setTitle:@"\u2715" forState:UIControlStateNormal];
    [close setTitleColor:[UIColor colorWithWhite:0.5 alpha:1] forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17];
    close.accessibilityLabel = @"Cancel";
    [close addTarget:self action:@selector(cancelMode) forControlEvents:UIControlEventTouchUpInside];
    [strip addSubview:close];
    [bar addSubview:strip];
    self.rgStrip = strip;
    self.rgStripTitle = stripTitle;
    self.rgStripText = stripText;

    UITextField *input = [[UITextField alloc] initWithFrame:CGRectMake(6, 7, b.size.width - 6 - 8 - 34 - 6, 30)];
    input.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    if ([RGTheme dark]) {
        // iOS 6 draws a rounded field white whatever its color: the
        // website's dark box as a picture, and the dark keyboard.
        input.borderStyle = UITextBorderStyleNone;
        input.background = RGDarkFieldImage(30);
        input.textColor = RGColor(0, 0xe8eaed);
        input.keyboardAppearance = UIKeyboardAppearanceAlert;
        input.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 30)];
        input.leftViewMode = UITextFieldViewModeAlways;
    } else {
        input.borderStyle = UITextBorderStyleRoundedRect;
    }
    input.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
    input.font = [UIFont systemFontOfSize:16];
    input.placeholder = @"Message";
    input.returnKeyType = UIReturnKeySend;
    input.enablesReturnKeyAutomatically = YES;
    input.delegate = self;
    [bar addSubview:input];
    self.rgInput = input;

    // The round blue button with the paper plane (0.2.0, like the website).
    UIButton *send = [UIButton buttonWithType:UIButtonTypeCustom];
    send.frame = CGRectMake(b.size.width - 6 - 34, 5, 34, 34);
    send.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    send.accessibilityLabel = @"Send";
    [send setImage:[RGFormat sendButtonImage] forState:UIControlStateNormal];
    send.showsTouchWhenHighlighted = NO;
    send.adjustsImageWhenHighlighted = YES;
    [send addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:send];
    self.rgSend = send;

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

    // The pinned banner (0.4.1): under the header, a tap shows the message.
    UIView *pinned = [[UIView alloc] initWithFrame:CGRectMake(0, 0, b.size.width, kPinnedHeight)];
    pinned.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinned.backgroundColor = RGColor(0xfafafa, 0x1b2128);
    pinned.hidden = YES;
    UIView *pinBar = [[UIView alloc] initWithFrame:CGRectMake(10, 6, 2, kPinnedHeight - 12)];
    pinBar.backgroundColor = [RGFormat hex:0x3a84cf];
    [pinned addSubview:pinBar];
    UILabel *pinTitle = [[UILabel alloc] initWithFrame:CGRectMake(20, 4, b.size.width - 30, 16)];
    pinTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    pinTitle.font = [UIFont boldSystemFontOfSize:13];
    pinTitle.textColor = [RGFormat hex:0x3a84cf];
    pinTitle.backgroundColor = [UIColor clearColor];
    pinTitle.text = @"Pinned message";
    [pinned addSubview:pinTitle];
    UILabel *pinText = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, b.size.width - 30, 16)];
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
    [view addSubview:pinned];
    self.rgPinned = pinned;
    self.rgPinnedText = pinText;

    // Swipe left to reply (0.4.1): only clearly sideways moves take over;
    // the table's scrolling waits until this one gives up.
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    pan.delegate = self;
    [t addGestureRecognizer:pan];
    [t.panGestureRecognizer requireGestureRecognizerToFail:pan];
    self.rgPan = pan;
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
    [view addSubview:jump];
    self.rgJump = jump;

    // Title and the status line ("online", "12 members") in the nav bar.
    UIView *titleView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 200, 44)];
    titleView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.rgTitleLabel = [self navLabel:[UIFont boldSystemFontOfSize:17] frame:CGRectMake(0, 4, 200, 22)];
    self.rgStatusLabel = [self navLabel:[UIFont systemFontOfSize:13] frame:CGRectMake(0, 24, 200, 16)];
    self.rgStatusLabel.textColor = [UIColor colorWithRed:0.86 green:0.90 blue:0.95 alpha:1];
    self.rgTitleLabel.text = self.rgTitleText;
    [titleView addSubview:self.rgTitleLabel];
    [titleView addSubview:self.rgStatusLabel];
    self.navigationItem.titleView = titleView;
    [self layoutTitle];

    // The chat's circle on the right of the header, like the website's
    // (letters for now; pictures come in a later release).
    UIImageView *avatar = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 32, 32)];
    self.rgHeaderAvatar = avatar;
    [self showHeaderAvatar];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:avatar];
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
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.font = font;
    l.textColor = [UIColor whiteColor];
    l.shadowColor = [UIColor colorWithWhite:0 alpha:0.4];
    l.shadowOffset = CGSizeMake(0, -1);
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    return l;
}

// Without a status line (Saved Messages), the title is centered.
- (void)layoutTitle {
    BOOL two = self.rgStatusLabel.text.length > 0;
    self.rgTitleLabel.frame = CGRectMake(0, two ? 3 : 11, self.navigationItem.titleView.bounds.size.width, 22);
    self.rgStatusLabel.hidden = !two;
}

- (UIImage *)barImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, kBarHeight), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    // The website's compose bar: #f7f7f8 -> #dfe2e6 (dark: #26303a -> #1b2128).
    BOOL dark = [RGTheme dark];
    CGFloat light[] = { 0xf7 / 255.0, 0xf7 / 255.0, 0xf8 / 255.0, 1, 0xdf / 255.0, 0xe2 / 255.0, 0xe6 / 255.0, 1 };
    CGFloat night[] = { 0x26 / 255.0, 0x30 / 255.0, 0x3a / 255.0, 1, 0x1b / 255.0, 0x21 / 255.0, 0x28 / 255.0, 1 };
    CGFloat *comps = dark ? night : light;
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, kBarHeight), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    [(dark ? RGColor(0, 0x0b0f14) : [UIColor colorWithWhite:0.62 alpha:1]) setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:0 topCapHeight:0]; // (no tiling: see RGFormat.h)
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
    [self scrollToBottom:YES];
}

// Shows the ↓ button when the latest messages are out of view.
- (void)updateJump {
    BOOL show = self.rgLoaded && ![self isAtBottom];
    if (show == !self.rgJump.hidden) return;
    self.rgJump.hidden = !show;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillShowNotification object:nil];
    [nc addObserver:self selector:@selector(keyboardMoves:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(refresh) name:UIApplicationWillEnterForegroundNotification object:nil];
    // Seen recently: show it as it was at once (no loader); the load
    // below then brings it up to date.
    [nc addObserver:self selector:@selector(saveToCache) name:UIApplicationDidEnterBackgroundNotification object:nil];
    if (!self.rgLoaded && self.rgChatRow) [self showBar:self.rgChatRow];
    NSDictionary *cached = self.rgLoaded ? nil : self.rgCachedAnswer;
    self.rgCachedAnswer = nil;
    if (cached) {
        [self.view layoutIfNeeded];
        NSArray *rows = rowsCache[@(self.rgChatId)];
        NSArray *kept = [cached[@"messages"] isKindOfClass:[NSArray class]] ? cached[@"messages"] : @[];
        if (rows) {
            self.rgRows = [rows mutableCopy];   // (reused: nothing to measure)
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
        [self apply:cached];
    }
    [self load:YES];
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:kPoll target:self selector:@selector(poll) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [self.rgInput resignFirstResponder];
    [self saveToCache];
}

#pragma mark - keyboard

- (void)keyboardMoves:(NSNotification *)note {
    BOOL atBottom = [self isAtBottom];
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

- (CGFloat)barHeight {
    return kBarHeight + (self.rgMode ? kStripHeight : 0);
}

- (void)layoutForKeyboard {
    CGRect b = self.view.bounds;
    CGFloat bar = [self barHeight];
    CGFloat top = self.rgPinned.hidden ? 0 : kPinnedHeight;
    self.rgBar.frame = CGRectMake(0, b.size.height - self.rgKeyboard - bar, b.size.width, bar);
    self.rgJump.frame = CGRectMake(b.size.width - 50, self.rgBar.frame.origin.y - 50, 42, 42);
    self.rgTable.frame = CGRectMake(0, top, b.size.width, b.size.height - self.rgKeyboard - bar - top);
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
    self.rgFetching = YES;
    NSMutableArray *query = [NSMutableArray array];
    NSString *since = [self sinceQuery];
    if (since.length) [query addObject:since]; else [query addObject:@"n=100"];
    if (!force && self.rgVersion) [query addObject:[@"v=" stringByAppendingString:self.rgVersion]];
    NSString *path = [self path:query.count ? [@"?" stringByAppendingString:[query componentsJoinedByString:@"&"]] : @""];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgFetching = NO;
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate showLogin:nil];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgLoaded && error) {
                [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            }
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
    NSString *block = [json[@"block"] isKindOfClass:[NSString class]] ? json[@"block"] : nil;
    self.rgJoin = block && [json[@"join"] boolValue];
    self.rgMuteBar = block && [json[@"mute"] boolValue];
    self.rgMuted = [json[@"muted"] boolValue];
    BOOL button = self.rgJoin || self.rgMuteBar;
    self.rgBlock.text = block;
    self.rgBlock.hidden = !block || button;
    self.rgBarButton.hidden = !button;
    if (button) [self.rgBarButton setTitle:self.rgJoin ? @"Join" : (self.rgMuted ? @"Unmute" : @"Mute") forState:UIControlStateNormal];
    self.rgInput.hidden = self.rgSend.hidden = !!block;
    if (block) [self.rgInput resignFirstResponder];
}

// An answer's messages over what's loaded: from the answer's oldest message
// on, the answer is right (new, edited, deleted); older loaded messages
// stay when they reach it (0.5.6: refreshes only cover the newest ones, so
// older batches aren't cut off again, which kept jumps to old messages
// from ever arriving). With a gap between them, only the answer.
- (NSArray *)merge:(NSArray *)answer hasOlder:(BOOL *)hasOlder {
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
    BOOL first = !self.rgLoaded;
    BOOL atBottom = first || [self isAtBottom];
    self.rgLoaded = YES;
    self.rgLastAnswer = json;
    // Kept on disk now and then while open (the app may be closed here).
    if (json[@"version"] && [NSDate timeIntervalSinceReferenceDate] - self.rgSavedAt > 30) {
        self.rgSavedAt = [NSDate timeIntervalSinceReferenceDate];
        [self performSelector:@selector(saveToCache) withObject:nil afterDelay:0];
    }
    if (self.rgSkeleton) {
        // Gone at once (0.6.2): while it faded, the send bar came up and
        // the shrinking view carried the loader up with it.
        [self.rgSkeleton removeFromSuperview];
        self.rgSkeleton = nil;
    }
    self.rgVersion = [json[@"version"] description];
    if ([json[@"title"] isKindOfClass:[NSString class]]) self.rgTitleLabel.text = json[@"title"];
    if (json[@"saved"]) self.rgSaved = [json[@"saved"] boolValue];
    if ([json[@"color"] isKindOfClass:[NSNumber class]]) self.rgColor = [json[@"color"] integerValue];
    if ([json[@"photo"] isKindOfClass:[NSString class]]) self.rgPhotoURL = json[@"photo"];
    [self showHeaderAvatar];
    self.rgStatusLabel.text = [json[@"status"] isKindOfClass:[NSString class]] ? json[@"status"] : @"";
    [self layoutTitle];
    self.rgGroup = [json[@"group"] boolValue];

    [self showBar:json];

    NSDictionary *pin = [json[@"pinned"] isKindOfClass:[NSDictionary class]] ? json[@"pinned"] : nil;
    BOOL pinChanged = (pin == nil) != self.rgPinned.hidden;
    self.rgPinned.hidden = !pin;
    self.rgPinnedId = [pin[@"id"] longLongValue];
    self.rgPinnedText.text = [pin[@"text"] isKindOfClass:[NSString class]] ? pin[@"text"] : @"";
    if (pinChanged) [self layoutForKeyboard];

    NSArray *answer = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
    BOOL hasOlder = [json[@"hasOlder"] boolValue];
    NSArray *messages = [self merge:answer hasOlder:&hasOlder];
    self.rgHasOlder = hasOlder;
    [self showOlderLoader];
    [self showMessages:messages anchored:NO then:^(BOOL shown) {
        if (!shown) return;
        // (Not under a finger: following the bottom would fight it.)
        if (atBottom && !self.rgTable.isDragging && !self.rgTable.isDecelerating) [self scrollToBottom:NO];
        [self updateJump];
        if (first && self.rgOpenAt) {
            long long at = self.rgOpenAt;
            self.rgOpenAt = 0;
            [self jumpTo:at];
        }
    }];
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
    NSInteger seq = ++self.rgPrepSeq;
    NSMutableArray *rows = [self rowsFor:messages];
    CGFloat width = self.rgTable.bounds.size.width;
    NSUInteger todo = 0;
    for (NSDictionary *r in rows) if (!r[@"height"] || [r[@"width"] floatValue] != width) todo++;
    void (^put)(void) = ^{
        if (seq != self.rgPrepSeq) {
            if (then) then(NO);
            return;
        }
        UITableView *t = self.rgTable;
        CGFloat heightBefore = t.contentSize.height, offset = t.contentOffset.y;
        self.rgMessages = messages;
        [self swapRows:rows];
        if (anchored) {
            [t layoutIfNeeded];
            t.contentOffset = CGPointMake(0, offset + t.contentSize.height - heightBefore);
        }
        if (then) then(YES);
    };
    // The list moving: after it settles (whenSettled), not in between.
    void (^show)(void) = ^{
        if ([self isMoving]) [self whenSettled:put];
        else put();
    };
    if (todo <= 4) {
        for (NSMutableDictionary *r in rows) [RGMessageCell prepare:r width:width];
        show();
        return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        for (NSMutableDictionary *r in rows) [RGMessageCell prepare:r width:width];
        dispatch_async(dispatch_get_main_queue(), show);
    });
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

- (void)scrollQuiet {
    self.rgScrolling = NO;
    [self runSettled];
}

- (void)runSettled {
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
- (void)swapRows:(NSMutableArray *)rows {
    UITableView *t = self.rgTable;
    NSArray *old = self.rgRows;
    // (The table must hold exactly the old rows, or an update would throw.)
    if (!old.count || !rows.count || [t numberOfRowsInSection:0] != (NSInteger)old.count) {
        self.rgRows = rows;
        [t reloadData];
        return;
    }
    NSUInteger top = 0, bottom = 0;
    NSUInteger n = MIN(old.count, rows.count);
    while (top < n && old[top] == rows[top]) top++;
    while (bottom < n - top && old[old.count - 1 - bottom] == rows[rows.count - 1 - bottom]) bottom++;
    if (top == old.count && top == rows.count) { self.rgRows = rows; return; }   // nothing changed
    NSMutableArray *gone = [NSMutableArray array], *added = [NSMutableArray array];
    for (NSUInteger i = top; i < old.count - bottom; i++) [gone addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    for (NSUInteger i = top; i < rows.count - bottom; i++) [added addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    [UIView setAnimationsEnabled:NO];
    [t beginUpdates];
    self.rgRows = rows;
    if (gone.count) [t deleteRowsAtIndexPaths:gone withRowAnimation:UITableViewRowAnimationNone];
    if (added.count) [t insertRowsAtIndexPaths:added withRowAnimation:UITableViewRowAnimationNone];
    [t endUpdates];
    [UIView setAnimationsEnabled:YES];
}

// Messages to rows: a date line where the day changes, groups (same sender,
// both normal messages, same day, < 15 min apart), names in groups.
// Albums (0.3.1): consecutive messages with the same `album` become one
// message for the rows: the first's sender, the last's time / ticks /
// state, the caption of whichever item has one, and albumItems = the
// items' photos (each with its message id, for later releases).
- (NSArray *)mergeAlbums:(NSArray *)messages {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:messages.count];
    NSUInteger i = 0;
    while (i < messages.count) {
        NSDictionary *m = messages[i];
        NSString *album = [m[@"album"] isKindOfClass:[NSString class]] ? m[@"album"] : @"";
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
        merged[@"photo"] = m[@"photo"];
        NSString *caption = @"";
        NSMutableArray *photos = [NSMutableArray array];
        for (NSDictionary *item in items) {
            if (!caption.length && [item[@"text"] length]) caption = item[@"text"];
            if ([item[@"photo"] isKindOfClass:[NSDictionary class]]) [photos addObject:item[@"photo"]];
        }
        merged[@"text"] = caption;
        merged[@"albumItems"] = photos;
        merged[@"ids"] = [items valueForKey:@"id"];
        [out addObject:merged];
        i = j;
    }
    return out;
}

- (NSMutableArray *)rowsFor:(NSArray *)messages {
    messages = [self mergeAlbums:messages];
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:messages.count + 8];
    NSDictionary *prev = nil;
    NSMutableDictionary *prevRow = nil;
    for (NSDictionary *m in messages) {
        NSTimeInterval date = [m[@"date"] doubleValue];
        if (!prev || [RGFormat dayNumber:date] != [RGFormat dayNumber:[prev[@"date"] doubleValue]]) {
            // The day's last message ends its group (its avatar and tail).
            if (prevRow) prevRow[@"last"] = @YES;
            [rows addObject:[@{ @"kind": @"day", @"text": [RGFormat dayLabel:date] } mutableCopy]];
            prev = nil;
            prevRow = nil;
        }
        BOOL service = [m[@"service"] isKindOfClass:[NSString class]];
        if (service) {
            [rows addObject:[@{ @"kind": @"service", @"text": m[@"service"] } mutableCopy]];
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
    return [self reuseRows:rows];
}

// Rows of messages that didn't change (same message, same place in its
// group) are the old ones, with their measured layout: a refresh then only
// measures what's new or edited.
- (NSMutableArray *)reuseRows:(NSMutableArray *)rows {
    if (!self.rgRows.count) return rows;
    NSMutableDictionary *old = [NSMutableDictionary dictionaryWithCapacity:self.rgRows.count];
    for (NSDictionary *r in self.rgRows) {
        id key = [r[@"kind"] isEqualToString:@"msg"] ? r[@"msg"][@"id"] : r[@"text"];
        if (key) old[key] = r;
    }
    for (NSUInteger i = 0; i < rows.count; i++) {
        NSDictionary *r = rows[i];
        BOOL msg = [r[@"kind"] isEqualToString:@"msg"];
        id key = msg ? r[@"msg"][@"id"] : r[@"text"];
        NSDictionary *o = key ? old[key] : nil;
        if (!o || ![o[@"kind"] isEqualToString:r[@"kind"]]) continue;
        if (msg) {
            if (![o[@"first"] isEqual:r[@"first"]] || ![o[@"last"] isEqual:r[@"last"]] ||
                ![o[@"name"] isEqual:r[@"name"]] || ![o[@"avatar"] isEqual:r[@"avatar"]]) continue;
            if (o[@"msg"] != r[@"msg"] && ![o[@"msg"] isEqual:r[@"msg"]]) continue;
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

- (void)scrollToBottom:(BOOL)animated {
    if (!self.rgRows.count) return;
    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:self.rgRows.count - 1 inSection:0]
                        atScrollPosition:UITableViewScrollPositionBottom animated:animated];
}

#pragma mark - older messages

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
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
    // Near the top while the user scrolls: the next older batch.
    if (!self.rgLoaded || !self.rgHasOlder || self.rgLoadingOlder || (!scrollView.isDragging && !scrollView.isDecelerating)) return;
    // 25 rows left above the screen (0.5.6, the website's LOAD_WHEN_LEFT).
    NSIndexPath *top = [[self.rgTable indexPathsForVisibleRows] firstObject];
    if (!top || top.row > 25) return;
    if ([NSDate timeIntervalSinceReferenceDate] - self.rgLastOlder < 1) return;
    [self loadOlder];
}

- (void)loadOlder {
    if (!self.rgMessages.count) return;
    self.rgLoadingOlder = YES;
    self.rgLastOlder = [NSDate timeIntervalSinceReferenceDate];
    NSString *before = [self.rgMessages[0][@"id"] description];
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/older?n=100&before=%@", before]] done:^(NSInteger status, id json, NSString *error) {
        self.rgLoadingOlder = NO;
        long long jump = self.rgJumpTarget;
        if (error || ![json isKindOfClass:[NSDictionary class]]) { self.rgJumpTarget = 0; return; }
        NSArray *older = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
        self.rgHasOlder = [json[@"hasMore"] boolValue];
        [self showOlderLoader];
        if (!older.count) { if (jump) [self jumpTo:jump]; return; }
        self.rgOlderLoaded = YES;
        // Insert above, keeping what's on screen where it is (measured
        // first, in the background, so it doesn't freeze the scrolling).
        self.rgLoadingOlder = YES;
        [self showMessages:[older arrayByAddingObjectsFromArray:self.rgMessages] anchored:YES then:^(BOOL shown) {
            self.rgLoadingOlder = NO;
            if (jump) [self jumpTo:jump];   // looking for a replied / pinned message
        }];
    }];
}

#pragma mark - sending

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendTapped];
    return NO; // the keyboard stays open
}

- (void)sendTapped {
    // (An empty box's text is nil: a forward without a comment crashed 0.4.1.)
    NSString *text = [self.rgInput.text ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    NSString *mode = self.rgMode;
    BOOL forward = [mode isEqualToString:@"forward"], edit = [mode isEqualToString:@"edit"];
    if ((!text.length && !forward) || self.rgSending) return;
    self.rgSending = YES;
    self.rgInput.text = @"";
    NSMutableDictionary *fields = [@{ @"text": text } mutableCopy];
    if ([mode isEqualToString:@"reply"]) fields[@"reply_to"] = @(self.rgModeId);
    if (edit) fields[@"edit"] = @(self.rgModeId);
    if (forward) { fields[@"fwd_from"] = @(self.rgFwdFrom); fields[@"fwd_ids"] = self.rgFwdIds ?: @""; }
    NSString *modeBefore = mode;
    long long modeIdBefore = self.rgModeId;
    long long fwdFromBefore = self.rgFwdFrom;
    NSString *fwdIdsBefore = self.rgFwdIds;
    [self setMode:nil];
    // Shown at once with a clock (0.1.1); the answer brings the real one.
    // (Not for edits: the message is already there.)
    NSArray *before = self.rgMessages;
    if (text.length && !edit) {
        NSDictionary *pending = @{ @"id": @0, @"date": @([[NSDate date] timeIntervalSince1970]), @"out": @YES,
            @"sender": @"", @"senderId": [self mySenderId], @"text": text, @"service": [NSNull null], @"edited": @NO,
            @"state": @"sending", @"read": @NO };
        [self showMessages:[before arrayByAddingObject:pending]];
        [self scrollToBottom:YES];
    }
    NSString *since = [self sinceQuery];
    if (since.length) fields[@"since"] = [since substringFromIndex:6];
    [[RGAPI shared] post:[self path:@"/send"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        self.rgSending = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            // Take the pending one away again and put the text back
            // (unless something new was typed meanwhile).
            [self showMessages:before];
            if (!self.rgInput.text.length) self.rgInput.text = text;
            // The reply / edit / forward comes back too.
            if (!self.rgMode && modeBefore) {
                self.rgMode = modeBefore;
                self.rgModeId = modeIdBefore;
                self.rgFwdFrom = fwdFromBefore;
                self.rgFwdIds = fwdIdsBefore;
                [self showStrip];
            }
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't send it." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [self apply:json];
        if (!edit) [self scrollToBottom:YES];
    }];
}

#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgRows.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [RGMessageCell prepare:self.rgRows[indexPath.row] width:tableView.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RGMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"row"];
    if (!cell) cell = [[RGMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
    cell.rgDelegate = self;
    NSMutableDictionary *row = self.rgRows[indexPath.row];
    [RGMessageCell prepare:row width:tableView.bounds.size.width];
    [cell showRow:row];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *row = self.rgRows[indexPath.row];
    if (![row[@"kind"] isEqualToString:@"msg"]) return;
    [self openMenu:row[@"msg"]];
}

- (void)messageCell:(RGMessageCell *)cell openPhoto:(NSDictionary *)photo image:(UIImage *)image {
    [self.rgInput resignFirstResponder];
    NSString *full = [photo[@"full"] length] ? photo[@"full"] : photo[@"src"];
    // Photos swipe through the chat's photos; a video's preview stands alone.
    long long msgId = [photo[@"video"] boolValue] ? 0 : [photo[@"msg"] longLongValue];
    RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithChat:self.rgChatId msg:msgId full:full placeholder:image];
    [self presentViewController:viewer animated:YES completion:nil];
}

#pragma mark - reply / edit / forward strip (0.4.1)

- (void)setMode:(NSString *)mode {
    BOOL wasEdit = [self.rgMode isEqualToString:@"edit"];
    self.rgMode = mode;
    if (!mode) {
        self.rgModeId = 0;
        self.rgFwdFrom = 0;
        self.rgFwdIds = nil;
        // Cancelling an edit gives the box back as it was.
        if (wasEdit) { self.rgInput.text = self.rgTextBeforeEdit ?: @""; self.rgTextBeforeEdit = nil; }
    }
    [self showStrip];
}

- (void)showStrip {
    BOOL atBottom = [self isAtBottom];
    self.rgStrip.hidden = !self.rgMode;
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    self.rgInput.placeholder = [self.rgMode isEqualToString:@"forward"] ? @"Add a comment" : @"Message";
}

- (void)cancelMode {
    [self setMode:nil];
}

// A message's text for the strip and the menu: its text, else what it is.
- (NSString *)lineOf:(NSDictionary *)m {
    NSString *text = [m[@"text"] isKindOfClass:[NSString class]] ? m[@"text"] : @"";
    if (!text.length) text = [m[@"albumItems"] count] > 1 ? @"Album" : [m[@"photo"] isKindOfClass:[NSDictionary class]]
        ? ([m[@"photo"][@"video"] boolValue] ? @"Video" : @"Photo") : @"Message";
    return [[text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

- (void)startReply:(NSDictionary *)m {
    if ([self.rgMode isEqualToString:@"edit"]) [self setMode:nil];
    self.rgModeId = [m[@"id"] longLongValue];
    self.rgStripTitle.text = [@"Reply to " stringByAppendingString:[m[@"out"] boolValue] ? @"yourself" : ([m[@"sender"] length] ? m[@"sender"] : @"message")];
    self.rgStripText.text = [self lineOf:m];
    self.rgMode = @"reply";
    [self showStrip];
    if (!self.rgInput.hidden) [self.rgInput becomeFirstResponder];
}

- (void)startEdit:(NSDictionary *)m text:(NSString *)text {
    if (![self.rgMode isEqualToString:@"edit"]) self.rgTextBeforeEdit = self.rgInput.text;
    self.rgModeId = [m[@"id"] longLongValue];
    self.rgStripTitle.text = @"Edit message";
    self.rgStripText.text = [self lineOf:m];
    self.rgMode = @"edit";
    self.rgInput.text = text ?: @"";
    [self showStrip];
    [self.rgInput becomeFirstResponder];
}

- (void)startForwardFrom:(long long)chatId ids:(NSString *)ids line:(NSString *)line {
    [self view];   // the strip exists from here on
    self.rgFwdFrom = chatId;
    self.rgFwdIds = ids;
    self.rgStripTitle.text = @"Forward message";
    self.rgStripText.text = line;
    self.rgMode = @"forward";
    [self showStrip];
}

#pragma mark - the message menu (0.4.1)

- (NSString *)idsOf:(NSDictionary *)m {
    NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
    return [ids componentsJoinedByString:@","];
}

// A tap on a message (or beside it): Telegram says what may be done
// (/msg/:id), then an action sheet with just that (and Copy for text,
// which the app can do, unlike Safari 6).
- (void)openMenu:(NSDictionary *)m {
    long long mid = [m[@"id"] longLongValue];
    if (!mid || self.rgSheetMsg) return;   // still sending
    self.rgSheetMsg = m;
    NSString *path = [self path:[NSString stringWithFormat:@"/msg/%lld", mid]];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        NSDictionary *p = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        NSMutableArray *actions = [NSMutableArray array];
        NSString *text = [m[@"text"] isKindOfClass:[NSString class]] ? m[@"text"] : @"";
        if ([p[@"reply"] boolValue] && !self.rgInput.hidden) [actions addObject:@"Reply"];
        if (text.length) [actions addObject:@"Copy"];
        if ([p[@"forward"] boolValue]) [actions addObject:@"Forward"];
        if ([p[@"pin"] boolValue]) [actions addObject:@"Pin"];
        if ([p[@"unpin"] boolValue]) [actions addObject:@"Unpin"];
        if ([p[@"edit"] boolValue]) [actions addObject:@"Edit"];
        BOOL canDelete = [p[@"deleteForMe"] boolValue] || [p[@"deleteForAll"] boolValue];
        if (!actions.count && !canDelete) {
            self.rgSheetMsg = nil;
            if (error && status != 404) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        self.rgSheetActions = actions;
        self.rgDeleteSheet = NO;
        // The message plus what the sheet's buttons need: Telegram's answer
        // (for Delete's second step) and the full text (Edit, Copy).
        NSMutableDictionary *keep = [m mutableCopy];
        keep[@"_props"] = p;
        keep[@"_text"] = [p[@"text"] isKindOfClass:[NSString class]] && [p[@"text"] length] ? p[@"text"] : text;
        self.rgSheetMsg = keep;
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        for (NSString *a in actions) [sheet addButtonWithTitle:a];
        if (canDelete) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:@"Delete"];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Cancel"];
        [sheet showInView:self.view];
    }];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    NSDictionary *m = self.rgSheetMsg;
    if (index == sheet.cancelButtonIndex || index < 0) { self.rgSheetMsg = nil; return; }
    NSString *title = [sheet buttonTitleAtIndex:index];
    if (self.rgDeleteSheet) {
        self.rgSheetMsg = nil;
        [self deleteMessage:m forAll:[title isEqualToString:@"Delete for everyone"]];
        return;
    }
    if ([title isEqualToString:@"Delete"]) {
        // The second step, like the website's: for everyone and / or for me.
        NSDictionary *p = m[@"_props"];
        self.rgDeleteSheet = YES;
        UIActionSheet *next = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        if ([p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = [next addButtonWithTitle:@"Delete for everyone"];
        if ([p[@"deleteForMe"] boolValue]) {
            NSInteger i = [next addButtonWithTitle:@"Delete for me"];
            if (![p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = i;
        }
        next.cancelButtonIndex = [next addButtonWithTitle:@"Cancel"];
        // After this sheet has gone (two at once confuse iOS 6).
        dispatch_async(dispatch_get_main_queue(), ^{ [next showInView:self.view]; });
        return;
    }
    self.rgSheetMsg = nil;
    if ([title isEqualToString:@"Reply"]) [self startReply:m];
    else if ([title isEqualToString:@"Copy"]) [UIPasteboard generalPasteboard].string = m[@"_text"] ?: m[@"text"];
    else if ([title isEqualToString:@"Edit"]) [self startEdit:m text:m[@"_text"]];
    else if ([title isEqualToString:@"Pin"] || [title isEqualToString:@"Unpin"]) [self pin:m on:[title isEqualToString:@"Pin"]];
    else if ([title isEqualToString:@"Forward"]) [self forward:m];
}

- (void)actionSheet:(UIActionSheet *)sheet didDismissWithButtonIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0) { self.rgSheetMsg = nil; self.rgDeleteSheet = NO; }
}

- (void)deleteMessage:(NSDictionary *)m forAll:(BOOL)all {
    self.rgDeleteSheet = NO;
    NSDictionary *fields = @{ @"ids": [self idsOf:m], @"revoke": all ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't delete it." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [self load:YES];
    }];
}

- (void)pin:(NSDictionary *)m on:(BOOL)on {
    NSDictionary *fields = @{ @"msg": m[@"id"], @"pin": on ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/pin"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't pin it." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [self load:YES];
    }];
}

// Forward: pick a chat (only those we can post in), which then opens with
// the "Forward message" strip; sending (with or without a comment) forwards.
- (void)forward:(NSDictionary *)m {
    [self.rgInput resignFirstResponder];
    RGForwardViewController *picker = [[RGForwardViewController alloc] init];
    long long from = self.rgChatId;
    NSString *ids = [self idsOf:m];
    NSString *line = [self lineOf:m];
    UINavigationController *nav = self.navigationController;
    __weak UINavigationController *weakNav = nav;
    picker.onPick = ^(NSDictionary *chat) {
        UINavigationController *n = weakNav;
        RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
        [target startForwardFrom:from ids:ids line:line];
        [n dismissViewControllerAnimated:YES completion:nil];
        // The chat list, then the target chat (Back goes to the list).
        NSArray *stack = n.viewControllers.count ? @[n.viewControllers[0], target] : @[target];
        [n setViewControllers:stack animated:YES];
    };
    UINavigationController *modal = [[UINavigationController alloc] initWithRootViewController:picker];
    [self presentViewController:modal animated:YES completion:nil];
}

#pragma mark - pinned banner and jumping (0.4.1)

- (void)pinnedTapped {
    if (self.rgPinnedId) [self jumpTo:self.rgPinnedId];
}

- (void)messageCell:(RGMessageCell *)cell jumpTo:(long long)messageId {
    [self jumpTo:messageId];
}

- (NSInteger)rowOf:(long long)messageId {
    for (NSUInteger i = 0; i < self.rgRows.count; i++) {
        NSDictionary *m = self.rgRows[i][@"msg"];
        if (!m) continue;
        if ([m[@"id"] longLongValue] == messageId) return i;
        for (NSNumber *n in ([m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[])) {
            if ([n longLongValue] == messageId) return i;
        }
    }
    return NSNotFound;
}

// Scrolls to the message and lights it up; if it isn't loaded, older
// batches load until it is (up to 30 of 100: 3,000 messages).
- (void)jumpTo:(long long)messageId {
    NSInteger row = [self rowOf:messageId];
    if (row != NSNotFound) {
        self.rgJumpTarget = 0;
        NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:0];
        [self.rgTable scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            RGMessageCell *cell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
            if ([cell isKindOfClass:[RGMessageCell class]]) [cell flash];
        });
        return;
    }
    if (!self.rgHasOlder || self.rgJumpTries >= 30) {
        self.rgJumpTarget = 0;
        [[[UIAlertView alloc] initWithTitle:nil message:@"That message isn't available any more." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        return;
    }
    if (self.rgJumpTarget != messageId) self.rgJumpTries = 0;
    self.rgJumpTarget = messageId;
    self.rgJumpTries++;
    if (!self.rgLoadingOlder) [self loadOlder];
}

#pragma mark - swipe to reply (0.4.1)

- (UIImage *)replyArrowImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(30, 30), NO, 0);
    [[UIColor colorWithWhite:0 alpha:0.25] setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(0, 0, 30, 30));
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(13, 9)];
    [p addLineToPoint:CGPointMake(8, 14)];
    [p addLineToPoint:CGPointMake(13, 19)];
    [p moveToPoint:CGPointMake(8, 14)];
    [p addCurveToPoint:CGPointMake(22, 21) controlPoint1:CGPointMake(17, 14) controlPoint2:CGPointMake(22, 15)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [[UIColor whiteColor] setStroke];
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g != self.rgPan) return YES;
    CGPoint v = [self.rgPan velocityInView:self.rgTable];
    if (v.x >= 0 || fabsf(v.x) < fabsf(v.y) * 1.5f || self.rgInput.hidden) return NO;
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[self.rgPan locationInView:self.rgTable]];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return NO;
    NSDictionary *row = self.rgRows[path.row];
    NSDictionary *m = row[@"msg"];
    if (![row[@"kind"] isEqualToString:@"msg"] || ![m[@"id"] longLongValue]) return NO;
    self.rgSwipeCell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
    self.rgSwipeMsg = m;
    return self.rgSwipeCell != nil;
}

- (void)swiped:(UIPanGestureRecognizer *)pan {
    RGMessageCell *cell = self.rgSwipeCell;
    if (!cell) return;
    CGFloat dx = MAX(-kSwipeMax, MIN(0, [pan translationInView:self.rgTable].x));
    CGRect cf = cell.frame;
    if (pan.state == UIGestureRecognizerStateBegan || pan.state == UIGestureRecognizerStateChanged) {
        // (The bounds' origin, not a transform: the cell sets its content
        // view's frame on every layout, and a transform didn't show.)
        CGRect bounds = cell.contentView.bounds;
        bounds.origin.x = -dx;
        cell.contentView.bounds = bounds;
        UIImageView *arrow = self.rgSwipeArrow;
        arrow.hidden = NO;
        [self.rgTable bringSubviewToFront:arrow];
        CGFloat k = MIN(1, -dx / kSwipeReply);
        arrow.alpha = k;
        arrow.center = CGPointMake(CGRectGetMaxX(cf) - 22 + (1 - k) * 20, CGRectGetMidY(cf));
        return;
    }
    BOOL reply = pan.state == UIGestureRecognizerStateEnded && -dx >= kSwipeReply;
    NSDictionary *m = self.rgSwipeMsg;
    self.rgSwipeCell = nil;
    self.rgSwipeMsg = nil;
    [UIView animateWithDuration:0.2 animations:^{
        CGRect bounds = cell.contentView.bounds;
        bounds.origin.x = 0;
        cell.contentView.bounds = bounds;
        self.rgSwipeArrow.alpha = 0;
    } completion:^(BOOL done) {
        self.rgSwipeArrow.hidden = YES;
    }];
    if (reply) [self startReply:m];
}

#pragma mark - links, join, mute (0.5.5)

- (void)openAt:(long long)messageId {
    self.rgOpenAt = messageId;
}

// Web links open in Safari, except t.me ones (like the website's /resolve):
// those, @mentions and mentions by id open the chat here.
- (void)messageCell:(RGMessageCell *)cell openLink:(NSString *)kind value:(NSString *)value {
    if ([kind isEqualToString:@"url"]) {
        NSString *u = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRegularExpression *tme = [NSRegularExpression regularExpressionWithPattern:
            @"^(?:https?://)?(?:www\\.)?(?:t\\.me|telegram\\.me)/([A-Za-z0-9_]{3,32})(?:/(\\d+))?/?$"
            options:NSRegularExpressionCaseInsensitive error:NULL];
        NSTextCheckingResult *m = [tme firstMatchInString:u options:0 range:NSMakeRange(0, u.length)];
        if (m) {
            NSString *name = [u substringWithRange:[m rangeAtIndex:1]];
            NSString *post = [m rangeAtIndex:2].location != NSNotFound ? [u substringWithRange:[m rangeAtIndex:2]] : nil;
            [self openChatAt:[NSString stringWithFormat:@"/api/v1/resolve/%@%@", name, post ? [@"?post=" stringByAppendingString:post] : @""]];
            return;
        }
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
    }
}

// Asks the server which chat (a list row, maybe with msg), then opens it.
- (void)openChatAt:(NSString *)path {
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] isKindOfClass:[NSNumber class]]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't open it." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        long long msg = [json[@"msg"] longLongValue];
        if ([json[@"id"] longLongValue] == self.rgChatId) {
            if (msg) [self jumpTo:msg];
            return;
        }
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:json];
        if (msg) [vc openAt:msg];
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

- (void)barButtonTapped {
    self.rgBarButton.enabled = NO;
    if (self.rgJoin) {
        [[RGAPI shared] post:[self path:@"/join"] fields:@{} done:^(NSInteger status, id json, NSString *error) {
            self.rgBarButton.enabled = YES;
            if (error || ![json isKindOfClass:[NSDictionary class]]) {
                [[[UIAlertView alloc] initWithTitle:@"Couldn't join" message:error ?: @"Try again." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
                return;
            }
            [self apply:json];
        }];
        return;
    }
    BOOL mute = !self.rgMuted;
    [[RGAPI shared] post:[self path:@"/mute"] fields:@{ @"mute": mute ? @"1" : @"0" } done:^(NSInteger status, id json, NSString *error) {
        self.rgBarButton.enabled = YES;
        if (status >= 300 || status == 0) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Try again." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        self.rgMuted = mute;
        [self.rgBarButton setTitle:mute ? @"Unmute" : @"Mute" forState:UIControlStateNormal];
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
}

@end
