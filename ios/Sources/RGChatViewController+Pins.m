#import "RGChatViewController+Private.h"
#import "RGPerf.h"
#import "RGAlert.h"
#import "RGJSON.h"

// the pinned bar and jumping to messages (0.4.1).
@implementation RGChatViewController (Pins)

#pragma mark - pinned banner and jumping (0.4.1)

// The pin shown on the bar (1.2.0): "Pinned message #N" (N from the
// oldest, like the website), its line, and where a tap goes.
- (void)showPin:(NSInteger)i {
    NSArray *pins = self.rgPins;
    if (i < 0 || i >= (NSInteger)pins.count) { self.rgPinnedId = 0; return; }
    self.rgPinShown = i;
    NSDictionary *p = pins[i];
    self.rgPinnedId = [p[@"id"] longLongValue];
    self.rgPinnedText.text = RGStr(p[@"text"]);
    self.rgPinTitle.text = pins.count > 1 ? [NSString stringWithFormat:RGL(@"Pinned message #%lu"), (unsigned long)(pins.count - i)] : RGL(@"Pinned message");
}

// The closest pin above the middle of the screen (where a jump puts a
// message), the latest at the bottom of a live chat; not while stepping
// after a tap.
- (void)updatePin {
    RGPERF("chat.updatePin");
    if (self.rgPins.count < 2 || self.rgPinLocked || self.rgPinned.hidden) return;
    if (!self.rgAround && [self isAtBottom]) { if (self.rgPinShown) [self showPin:0]; return; }
    UITableView *t = self.rgTable;
    CGFloat top = t.contentOffset.y + t.contentInset.top;
    CGFloat visible = t.bounds.size.height - t.contentInset.top - t.contentInset.bottom;
    NSIndexPath *path = [t indexPathForRowAtPoint:CGPointMake(10, top + visible / 2)];
    long long at = 0;
    // (A date line or divider there: the next message under it.)
    for (NSInteger r = path ? path.row : (NSInteger)self.rgRows.count; r < (NSInteger)self.rgRows.count && !at; r++)
        at = [self.rgRows[r][@"msg"][@"id"] longLongValue];
    NSInteger shown = 0;
    if (at) {
        for (NSUInteger i = 0; i < self.rgPins.count; i++)
            if ([self.rgPins[i][@"id"] longLongValue] < at) { shown = i; break; }
        // (Above every pin: the latest again.)
        if ([[self.rgPins lastObject][@"id"] longLongValue] >= at) shown = 0;
    }
    if (shown != self.rgPinShown) [self showPin:shown];
}

// A tap goes to the pin shown, and the one before it shows next.
- (void)pinnedTapped {
    if (!self.rgPinnedId) return;
    long long go = self.rgPinnedId;
    if (self.rgPins.count > 1) {
        [self showPin:self.rgPinShown + 1 < (NSInteger)self.rgPins.count ? self.rgPinShown + 1 : 0];
        self.rgPinLocked = YES;
    }
    [self jumpTo:go];
}

- (void)openPinnedList {
    RGScheduledViewController *vc = [[RGScheduledViewController alloc] initPinnedInChat:self.rgChatId thread:self.rgThread];
    __weak RGChatViewController *weakSelf = self;
    vc.onGoTo = ^(long long messageId) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        // (Its pin shows next on the bar's step: the one before it.)
        for (NSUInteger i = 0; i < me.rgPins.count; i++) {
            if ([me.rgPins[i][@"id"] longLongValue] != messageId || me.rgPins.count < 2) continue;
            [me showPin:i + 1 < me.rgPins.count ? i + 1 : 0];
            me.rgPinLocked = YES;
        }
        [me jumpTo:messageId];
    };
    [self.navigationController pushViewController:vc animated:YES];
}

// A pin with a list beside it (1.2.0, Telegram's "pinned messages"),
// in the paperclip's gray: the website's pin (icons.js) full size, its
// corners rounded by a round-joined outline, and three lines to its
// right: it leans right, so the top line is the shortest and the bottom
// one the longest, with a small gap to the pin.
- (UIImage *)pinIcon:(UIColor *)color {
    static const CGFloat pts[][2] = { {10.6, 1.4}, {14.6, 5.4}, {13.2, 6.1}, {10.9, 8.4}, {11.3, 11.6}, {10.3, 12.6},
        {7.5, 9.8}, {3.2, 14.1}, {1.9, 14.1}, {1.9, 12.8}, {6.2, 8.5}, {3.4, 5.7}, {4.4, 4.7}, {7.6, 5.1}, {9.9, 2.8} };
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), 22.0f / 24, 22.0f / 24);
    UIBezierPath *pin = [UIBezierPath bezierPath];
    for (NSUInteger i = 0; i < sizeof(pts) / sizeof(pts[0]); i++) {
        CGPoint q = CGPointMake(pts[i][0] * 0.9f, 3 + pts[i][1] * 0.9f);
        if (i) [pin addLineToPoint:q]; else [pin moveToPoint:q];
    }
    [pin closePath];
    pin.lineWidth = 1.1f;
    pin.lineJoinStyle = kCGLineJoinRound;
    [color setFill];
    [color setStroke];
    [pin fill];
    [pin stroke];
    UIBezierPath *lines = [UIBezierPath bezierPath];
    [lines moveToPoint:CGPointMake(15, 7)];   [lines addLineToPoint:CGPointMake(22, 7)];
    [lines moveToPoint:CGPointMake(12.5, 12)]; [lines addLineToPoint:CGPointMake(22, 12)];
    [lines moveToPoint:CGPointMake(9, 17)];   [lines addLineToPoint:CGPointMake(22, 17)];
    lines.lineWidth = 2;
    lines.lineCapStyle = kCGLineCapRound;
    [lines stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (NSInteger)rowOf:(long long)messageId {
    for (NSUInteger i = 0; i < self.rgRows.count; i++) {
        NSDictionary *m = self.rgRows[i][@"msg"];
        if (!m) continue;
        if ([m[@"id"] longLongValue] == messageId) return i;
        for (NSNumber *n in (RGArr(m[@"ids"]))) {
            if ([n longLongValue] == messageId) return i;
        }
    }
    return NSNotFound;
}

// Scrolls to the message and lights it up; if it isn't loaded, older
// batches load until it is (up to 30 of 100: 3,000 messages).
- (void)jumpTo:(long long)messageId {
    [self jumpTo:messageId animated:YES];
}

- (void)dropSkeleton {
    [self.rgSkeleton removeFromSuperview];
    self.rgSkeleton = nil;
}

- (void)jumpTo:(long long)messageId animated:(BOOL)animated {
    self.rgHoldLine = NO;   // (1.20.1)
    NSInteger row = [self rowOf:messageId];
    if (row != NSNotFound && self.rgDayTarget == messageId) {
        // (1.10.3) A day's first message: its day line at the top.
        self.rgDayTarget = 0;
        self.rgJumpTarget = 0;
        if (self.rgSkeleton) [self dropSkeleton];
        NSInteger dayRow = row > 0 && [self.rgRows[row - 1][@"kind"] isEqual:@"day"] ? row - 1 : row;
        [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:dayRow inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:animated];
        return;
    }
    if (row != NSNotFound) {
        self.rgJumpTarget = 0;
        // Found behind the opening loader: shown right there.
        if (self.rgSkeleton) { [self dropSkeleton]; animated = NO; }
        NSIndexPath *path = [NSIndexPath indexPathForRow:row inSection:0];
        [self.rgTable scrollToRowAtIndexPath:path atScrollPosition:UITableViewScrollPositionMiddle animated:animated];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            RGMessageCell *cell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
            NSDictionary *q = [self.rgJumpQuote[@"id"] longLongValue] == messageId ? self.rgJumpQuote : nil;
            if (q) self.rgJumpQuote = nil;
            if (![cell isKindOfClass:[RGMessageCell class]]) return;
            if (!q) { if (![cell flashTile:messageId]) [cell flash]; return; }
            CGRect box = [cell flashQuote:q[@"text"] at:[q[@"pos"] integerValue]];
            if (CGRectIsNull(box)) return;
            // (A message taller than the screen: on to the quoted words.)
            UITableView *t = self.rgTable;
            box = [cell convertRect:box toView:t];
            CGFloat top = t.contentOffset.y + t.contentInset.top, h = t.bounds.size.height - t.contentInset.top - t.contentInset.bottom;
            if (box.origin.y >= top + 10 && CGRectGetMaxY(box) <= top + h - 10) return;
            CGFloat y = CGRectGetMidY(box) - h / 2 - t.contentInset.top;
            y = MAX(-t.contentInset.top, MIN(y, t.contentSize.height + t.contentInset.bottom - t.bounds.size.height));
            [t setContentOffset:CGPointMake(0, y) animated:YES];
        });
        return;
    }
    // Not loaded: the messages around it (0.7.5; paging back to it 100 at
    // a time took long enough to time out).
    [self loadAround:messageId];
}

- (void)loadAround:(long long)messageId {
    if (self.rgLoadingAround) return;
    self.rgLoadingAround = YES;
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/around?at=%lld", messageId]] done:^(NSInteger status, id json, NSString *error) {
        NSArray *page = [json isKindOfClass:[NSDictionary class]] && [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : nil;
        BOOL there = NO;
        for (NSDictionary *m in page) if ([m[@"id"] longLongValue] == messageId) there = YES;
        BOOL unread = self.rgAroundUnread;
        self.rgAroundUnread = NO;
        if (!there && unread) {   // (the last read one is gone: the newest page as it was)
            self.rgLoadingAround = NO;
            if (self.rgSkeleton) { [self dropSkeleton]; [self scrollToBottom:NO]; }
            return;
        }
        if (!there) {
            self.rgLoadingAround = NO;
            if (self.rgSkeleton) { [self dropSkeleton]; [self scrollToBottom:NO]; }
            RGAlert(nil, error ?: RGL(@"That message isn't available any more."));
            return;
        }
        self.rgAround = [json[@"hasNewer"] boolValue];
        self.rgHasOlder = [json[@"hasOlder"] boolValue];
        self.rgOlderLoaded = YES;
        [self showMessages:page anchored:NO then:^(BOOL shown) {
            self.rgLoadingAround = NO;
            if (!shown) return;
            [self showOlderLoader];
            if (self.rgSkeleton) [self dropSkeleton];
            if (!unread || ![self openAtPlace]) [self jumpTo:messageId animated:NO];
            [self updateJump];
        }];
    }];
}

// Near the end of a page around a message: the next newer batch; at the
// newest the chat is live again.
- (void)loadNewer {
    long long newest = 0;
    for (NSDictionary *m in self.rgMessages) newest = MAX(newest, [m[@"id"] longLongValue]);
    if (!newest) return;
    self.rgLoadingNewer = YES;
    self.rgLastNewer = [NSDate timeIntervalSinceReferenceDate];
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/newer?after=%lld", newest]] done:^(NSInteger status, id json, NSString *error) {
        NSArray *newer = [json isKindOfClass:[NSDictionary class]] && [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : nil;
        if (!newer) { self.rgLoadingNewer = NO; return; }
        BOOL more = [json[@"hasMore"] boolValue];
        [self showMessages:[self.rgMessages arrayByAddingObjectsFromArray:newer] anchored:NO then:^(BOOL shown) {
            self.rgLoadingNewer = NO;
            if (!more && self.rgAround) {
                self.rgAround = NO;   // live from here
                [self load:YES];
            }
            [self updateJump];
        }];
    }];
}

@end
