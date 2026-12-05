#import "RGChatViewController.h"
#import "RGMessageCell.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGPhotoViewer.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"

extern UIColor *RGChatBackground(void);

static const NSTimeInterval kPoll = 2;      // seconds between refreshes
static const CGFloat kBarHeight = 44;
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
@end

@implementation RGChatViewController

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super init])) {
        _rgChatId = [chat[@"id"] longLongValue];
        _rgTitleText = [chat[@"title"] copy];
        _rgColor = chat[@"color"] && chat[@"color"] != [NSNull null] ? [chat[@"color"] integerValue] : -1;
        _rgSaved = [chat[@"saved"] boolValue];
        _rgPhotoURL = [chat[@"photo"] isKindOfClass:[NSString class]] ? [chat[@"photo"] copy] : nil;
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

    // The send bar: a field and a Send button, iOS 6 style.
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, b.size.height - kBarHeight, b.size.width, kBarHeight)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    UIImageView *barBack = [[UIImageView alloc] initWithFrame:bar.bounds];
    barBack.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    barBack.image = [self barImage];
    [bar addSubview:barBack];

    UITextField *input = [[UITextField alloc] initWithFrame:CGRectMake(6, 7, b.size.width - 6 - 8 - 34 - 6, 30)];
    input.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    input.borderStyle = UITextBorderStyleRoundedRect;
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
    send.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    send.accessibilityLabel = @"Send";
    [send setImage:[RGFormat sendButtonImage] forState:UIControlStateNormal];
    send.showsTouchWhenHighlighted = NO;
    send.adjustsImageWhenHighlighted = YES;
    [send addTarget:self action:@selector(sendTapped) forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:send];
    self.rgSend = send;

    UILabel *block = [[UILabel alloc] initWithFrame:CGRectInset(bar.bounds, 10, 0)];
    block.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    block.backgroundColor = [UIColor clearColor];
    block.textAlignment = NSTextAlignmentCenter;
    block.font = [UIFont systemFontOfSize:14];
    block.textColor = [UIColor colorWithWhite:0.35 alpha:1];
    block.numberOfLines = 2;
    block.hidden = YES;
    [bar addSubview:block];
    self.rgBlock = block;

    [view addSubview:bar];
    self.rgBar = bar;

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
    // The website's compose bar: #f7f7f8 -> #dfe2e6.
    CGFloat comps[] = { 0xf7 / 255.0, 0xf7 / 255.0, 0xf8 / 255.0, 1, 0xdf / 255.0, 0xe2 / 255.0, 0xe6 / 255.0, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, kBarHeight), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    [[UIColor colorWithWhite:0.62 alpha:1] setFill];
    UIRectFill(CGRectMake(0, 0, 1, 1));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [image stretchableImageWithLeftCapWidth:0 topCapHeight:0]; // (no tiling: see RGFormat.h)
}

// A white circle with a thin edge and a gray ↓ chevron.
- (UIImage *)jumpImage {
    CGFloat side = 42;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    [[UIColor colorWithRed:0.62 green:0.68 blue:0.74 alpha:1] setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 2, side - 2, side - 2));
    [[UIColor whiteColor] setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 1, side - 2, side - 2));
    UIBezierPath *chevron = [UIBezierPath bezierPath];
    [chevron moveToPoint:CGPointMake(13, 17)];
    [chevron addLineToPoint:CGPointMake(21, 25)];
    [chevron addLineToPoint:CGPointMake(29, 17)];
    chevron.lineWidth = 2.5;
    chevron.lineCapStyle = kCGLineCapRound;
    chevron.lineJoinStyle = kCGLineJoinRound;
    [[UIColor colorWithRed:0.47 green:0.53 blue:0.60 alpha:1] setStroke];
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
    [self load:YES];
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:kPoll target:self selector:@selector(poll) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [self.rgInput resignFirstResponder];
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

- (void)layoutForKeyboard {
    CGRect b = self.view.bounds;
    self.rgBar.frame = CGRectMake(0, b.size.height - self.rgKeyboard - kBarHeight, b.size.width, kBarHeight);
    self.rgJump.frame = CGRectMake(b.size.width - 50, self.rgBar.frame.origin.y - 50, 42, 42);
    self.rgTable.frame = CGRectMake(0, 0, b.size.width, b.size.height - self.rgKeyboard - kBarHeight);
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
    if (!self.rgOlderLoaded || !self.rgMessages.count) return @"";
    return [NSString stringWithFormat:@"since=%@", self.rgMessages[0][@"id"]];
}

- (void)load:(BOOL)force {
    if (self.rgFetching || self.rgSending || self.rgLoadingOlder) return;
    self.rgFetching = YES;
    NSMutableArray *query = [NSMutableArray array];
    NSString *since = [self sinceQuery];
    if (since.length) [query addObject:since];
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
- (void)apply:(NSDictionary *)json {
    BOOL first = !self.rgLoaded;
    BOOL atBottom = first || [self isAtBottom];
    self.rgLoaded = YES;
    self.rgVersion = [json[@"version"] description];
    if ([json[@"title"] isKindOfClass:[NSString class]]) self.rgTitleLabel.text = json[@"title"];
    if (json[@"saved"]) self.rgSaved = [json[@"saved"] boolValue];
    if ([json[@"color"] isKindOfClass:[NSNumber class]]) self.rgColor = [json[@"color"] integerValue];
    if ([json[@"photo"] isKindOfClass:[NSString class]]) self.rgPhotoURL = json[@"photo"];
    [self showHeaderAvatar];
    self.rgStatusLabel.text = [json[@"status"] isKindOfClass:[NSString class]] ? json[@"status"] : @"";
    [self layoutTitle];
    self.rgGroup = [json[@"group"] boolValue];
    if (!self.rgOlderLoaded) self.rgHasOlder = [json[@"hasOlder"] boolValue];

    NSString *block = [json[@"block"] isKindOfClass:[NSString class]] ? json[@"block"] : nil;
    self.rgBlock.text = block;
    self.rgBlock.hidden = !block;
    self.rgInput.hidden = self.rgSend.hidden = !!block;
    if (block) [self.rgInput resignFirstResponder];

    NSArray *messages = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
    [self showMessages:messages];
    if (atBottom) [self scrollToBottom:NO];
    [self updateJump];
}

- (void)showMessages:(NSArray *)messages {
    self.rgMessages = messages;
    self.rgRows = [self rowsFor:messages];
    [self.rgTable reloadData];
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
    // Near the top while the user scrolls: the next older batch.
    if (!self.rgLoaded || !self.rgHasOlder || self.rgLoadingOlder || (!scrollView.isDragging && !scrollView.isDecelerating)) return;
    if (scrollView.contentOffset.y > 600) return;
    if ([NSDate timeIntervalSinceReferenceDate] - self.rgLastOlder < 1) return;
    [self loadOlder];
}

- (void)loadOlder {
    if (!self.rgMessages.count) return;
    self.rgLoadingOlder = YES;
    self.rgLastOlder = [NSDate timeIntervalSinceReferenceDate];
    NSString *before = [self.rgMessages[0][@"id"] description];
    [[RGAPI shared] get:[self path:[@"/older?before=" stringByAppendingString:before]] done:^(NSInteger status, id json, NSString *error) {
        self.rgLoadingOlder = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) return;
        NSArray *older = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
        self.rgHasOlder = [json[@"hasMore"] boolValue];
        if (!older.count) return;
        self.rgOlderLoaded = YES;
        // Insert above, keeping what's on screen where it is.
        CGFloat heightBefore = self.rgTable.contentSize.height;
        CGFloat offset = self.rgTable.contentOffset.y;
        [self showMessages:[older arrayByAddingObjectsFromArray:self.rgMessages]];
        [self.rgTable layoutIfNeeded];
        self.rgTable.contentOffset = CGPointMake(0, offset + self.rgTable.contentSize.height - heightBefore);
    }];
}

#pragma mark - sending

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [self sendTapped];
    return NO; // the keyboard stays open
}

- (void)sendTapped {
    NSString *text = [self.rgInput.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!text.length || self.rgSending) return;
    self.rgSending = YES;
    self.rgInput.text = @"";
    // Shown at once with a clock (0.1.1); the answer brings the real one.
    NSArray *before = self.rgMessages;
    NSDictionary *pending = @{ @"id": @0, @"date": @([[NSDate date] timeIntervalSince1970]), @"out": @YES,
        @"sender": @"", @"senderId": [self mySenderId], @"text": text, @"service": [NSNull null], @"edited": @NO,
        @"state": @"sending", @"read": @NO };
    [self showMessages:[before arrayByAddingObject:pending]];
    [self scrollToBottom:YES];
    NSMutableDictionary *fields = [@{ @"text": text } mutableCopy];
    NSString *since = [self sinceQuery];
    if (since.length) fields[@"since"] = [since substringFromIndex:6];
    [[RGAPI shared] post:[self path:@"/send"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        self.rgSending = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            // Take the pending one away again and put the text back
            // (unless something new was typed meanwhile).
            [self showMessages:before];
            if (!self.rgInput.text.length) self.rgInput.text = text;
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't send it." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [self apply:json];
        [self scrollToBottom:YES];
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

- (void)messageCell:(RGMessageCell *)cell openPhoto:(NSDictionary *)photo image:(UIImage *)image {
    [self.rgInput resignFirstResponder];
    NSString *full = [photo[@"full"] length] ? photo[@"full"] : photo[@"src"];
    // Photos swipe through the chat's photos; a video's preview stands alone.
    long long msgId = [photo[@"video"] boolValue] ? 0 : [photo[@"msg"] longLongValue];
    RGPhotoViewer *viewer = [[RGPhotoViewer alloc] initWithChat:self.rgChatId msg:msgId full:full placeholder:image];
    [self presentViewController:viewer animated:YES completion:nil];
}

@end
