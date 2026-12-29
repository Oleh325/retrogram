#import "RGChatViewController+Private.h"
#import "RGPerf.h"
#import "RGJSON.h"
#import "RGAlert.h"

// the @ and ♥ buttons and @ suggestions (0.7.5).
@implementation RGChatViewController (Mentions)

#pragma mark - @ and ♥ (0.7.5)

// The ↓ button's circle with "@" or a heart, and a count on its corner.
- (UIButton *)roundButton:(NSString *)kind {
    CGFloat side = 42;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [([RGTheme dark] ? RGColor(0, 0x0b0f14) : [UIColor colorWithRed:0.62 green:0.68 blue:0.74 alpha:1]) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(1, 2, side - 2, side - 2));
    [RGColor(0xffffff, 0x232c36) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(1, 1, side - 2, side - 2));
    if ([kind isEqualToString:@"mention"]) {
        UIFont *font = [UIFont boldSystemFontOfSize:21];
        CGSize s = [@"@" sizeWithFont:font];
        [RGColor(0x3a84cf, 0x6fb0f0) set];
        [@"@" drawAtPoint:CGPointMake(roundf((side - s.width) / 2), roundf((side - s.height) / 2) - 1) withFont:font];
    } else {
        UIBezierPath *heart = [UIBezierPath bezierPath];
        [heart moveToPoint:CGPointMake(21, 29)];
        [heart addCurveToPoint:CGPointMake(12, 17.5) controlPoint1:CGPointMake(16, 25) controlPoint2:CGPointMake(12, 22)];
        [heart addCurveToPoint:CGPointMake(21, 15) controlPoint1:CGPointMake(12, 12.5) controlPoint2:CGPointMake(18.5, 11.5)];
        [heart addCurveToPoint:CGPointMake(30, 17.5) controlPoint1:CGPointMake(23.5, 11.5) controlPoint2:CGPointMake(30, 12.5)];
        [heart addCurveToPoint:CGPointMake(21, 29) controlPoint1:CGPointMake(30, 22) controlPoint2:CGPointMake(26, 25)];
        [[RGFormat hex:0xe64d4d] setFill];
        [heart fill];
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(0, 0, side, side);
    [b setImage:image forState:UIControlStateNormal];
    [b addTarget:self action:@selector(unreadTapped:) forControlEvents:UIControlEventTouchUpInside];
    b.hidden = YES;
    UIImageView *badge = [[UIImageView alloc] initWithImage:[RGFormat badgeImageWithColor:[kind isEqualToString:@"mention"] ? [RGFormat hex:0x3a84cf] : [RGFormat hex:0xe64d4d]]];
    badge.tag = 8;
    UILabel *count = [[UILabel alloc] init];
    count.tag = 9;
    count.font = [UIFont boldSystemFontOfSize:12];
    count.textColor = [UIColor whiteColor];
    count.backgroundColor = [UIColor clearColor];
    count.textAlignment = NSTextAlignmentCenter;
    [badge addSubview:count];
    [b addSubview:badge];
    [self.view insertSubview:b belowSubview:self.rgJump];
    return b;
}

- (void)setUnread:(NSInteger)n on:(UIButton *)b {
    if (b == self.rgMentionButton) self.rgMentionsLeft = MAX(n, 0);
    if (b == self.rgReactionButton) self.rgReactionsLeft = MAX(n, 0);
    BOOL show = n > 0;
    if (show) {
        UILabel *count = (UILabel *)[b viewWithTag:9];
        count.text = n > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)n];
        CGFloat w = MAX(20, ceilf([count.text sizeWithFont:count.font].width) + 10);
        UIView *badge = [b viewWithTag:8];
        badge.frame = CGRectMake(roundf((b.bounds.size.width - w) / 2), -9, w, 20);   // (1.19.1: centered, like ↓'s)
        count.frame = badge.bounds;
    }
    if (show == !b.hidden) return;
    b.hidden = !show;
    [self placeButtons];
}

// ↓, then @, then ♥, up from the bar with no gaps (like the website).
- (void)placeButtons {
    CGFloat x = self.view.bounds.size.width - 50, y = self.rgBar.frame.origin.y - 50;
    for (UIButton *b in @[self.rgJump, self.rgMentionButton, self.rgReactionButton]) {
        b.frame = CGRectMake(x, y, 42, 42);
        if (!b.hidden) y -= 54;   // (1.19.1: room for the count, 9 pt above its circle)
    }
}

// The next unread mention / reaction, oldest first: jumps there (the
// server marks it read), and the count goes down.
- (void)unreadTapped:(UIButton *)b {
    BOOL reaction = b == self.rgReactionButton;
    long long after = reaction ? self.rgReactionAfter : self.rgMentionAfter;
    NSString *path = [self path:[NSString stringWithFormat:@"/%@?after=%lld", reaction ? @"reaction" : @"mention", after]];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (status == 204) { [self setUnread:0 on:b]; return; }
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] longLongValue]) return;
        long long mid = [json[@"id"] longLongValue];
        if (reaction) self.rgReactionAfter = mid; else self.rgMentionAfter = mid;
        if (!self.rgSeenSent) self.rgSeenSent = [NSMutableSet set];
        [self.rgSeenSent addObject:@(mid)];   // (read by the server; flashed by the jump)
        self.rgCountsHeldUntil = [NSDate timeIntervalSinceReferenceDate] + 8;
        [self setUnread:[json[@"left"] integerValue] on:b];
        [self jumpTo:mid];
    }];
}

// Unread mentions of us and reactions to ours are read once they're on
// screen (like the website's data-mention), not when the chat opens.
- (void)markSeen {
    RGPERF("chat.markSeen");
    if (self.rgPeek) return;
    if (!self.rgSeenSent) self.rgSeenSent = [NSMutableSet set];
    if (self.rgSkeleton || !self.view.window) return;
    NSMutableArray *ids = [NSMutableArray array];
    NSInteger mentions = 0, reactions = 0;
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)self.rgRows.count) continue;
        NSDictionary *m = self.rgRows[p.row][@"msg"];
        if (![m[@"unseen"] boolValue]) continue;
        NSArray *all = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
        BOOL fresh = NO;
        for (NSNumber *n in all) {
            if ([n longLongValue] && ![self.rgSeenSent containsObject:n]) { [self.rgSeenSent addObject:n]; [ids addObject:n]; fresh = YES; }
        }
        if (!fresh) continue;
        // 1.10.4: seen here: lit up, and its button counts one less.
        if ([m[@"unseenMention"] boolValue]) mentions++;
        if ([m[@"unseenReaction"] boolValue]) reactions++;
        RGMessageCell *cell = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:p];
        if ([cell isKindOfClass:[RGMessageCell class]] && (m[@"unseenMention"] || m[@"unseenReaction"])) [cell flash];
    }
    if (mentions || reactions) self.rgCountsHeldUntil = [NSDate timeIntervalSinceReferenceDate] + 8;
    if (mentions) [self setUnread:self.rgMentionsLeft - mentions on:self.rgMentionButton];
    if (reactions) [self setUnread:self.rgReactionsLeft - reactions on:self.rgReactionButton];
    if (!ids.count) return;
    [[RGAPI shared] post:[self path:@"/seen"] fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {}];
}

#pragma mark - @ suggestions (0.7.5)

// "@" and letters at the end of the box, in a group: members with a
// username whose @name or name starts with them (the server's, up to 10);
// a tap puts "@name " in.
// 1.10.2: "typing..." for the others while we type here (every 4 s at
// most; emptied: cancelled). Not for edits, nor text put in by the app.
- (void)typingAction:(NSString *)text {
    if (![self.rgInput.textView isFirstResponder] || [self.rgMode isEqualToString:@"edit"] || self.rgPeek) return;
    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSString *action = nil;
    if ([text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) {
        if (now - self.rgTypingAt < 4) return;
        self.rgTypingAt = now;
        action = @"typing";
    } else if (self.rgTypingAt) {
        self.rgTypingAt = 0;
        action = @"cancel";
    }
    if (action) [[RGAPI shared] post:[self path:@"/action"] fields:@{ @"action": action } done:^(NSInteger status, id json, NSString *error) {}];
}

- (void)inputChanged {
    [self updateSendLook];   // (1.12.0: mic when empty)
    // The draft is saved 2 s after typing stops (0.9.8).
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveDraft) object:nil];
    [self performSelector:@selector(saveDraft) withObject:nil afterDelay:2];
    NSString *text = self.rgInput.text ?: @"";
    if (!text.length) [self.rgMentionIds removeAllObjects];
    [self typingAction:text];
    // 1.22.3: "/" and the start of a command, alone in the box: the bots'
    // commands that start so (from the chat's list, at once).
    if (self.rgCommands.count && [text hasPrefix:@"/"] && [text rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].location == NSNotFound) {
        self.rgSuggestSeq++;
        NSString *typed = [text substringFromIndex:1];
        NSMutableArray *found = [NSMutableArray array];
        for (NSDictionary *c in self.rgCommands)
            if (!typed.length || [RGStr(c[@"command"]) rangeOfString:typed options:NSCaseInsensitiveSearch | NSAnchoredSearch].location != NSNotFound) [found addObject:c];
        self.rgSuggestRange = NSMakeRange(0, text.length);
        [self showSuggestions:found];
        return;
    }
    // (1.4.0: any letters, so "@Богд" asks too: names match on the server.)
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(?:^|\\s)@([^\\s@]{0,32})$" options:0 error:NULL];
    NSTextCheckingResult *m = self.rgGroup ? [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] : nil;
    NSInteger seq = ++self.rgSuggestSeq;
    if (!m) { [self showSuggestions:nil]; return; }
    NSRange word = [m rangeAtIndex:1];
    self.rgSuggestRange = NSMakeRange(word.location - 1, word.length + 1);
    NSString *q = [[text substringWithRange:word] stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (seq != self.rgSuggestSeq) return;
        [[RGAPI shared] get:[self path:[@"/members?q=" stringByAppendingString:q]] done:^(NSInteger status, id json, NSString *error) {
            if (seq != self.rgSuggestSeq) return;
            [self showSuggestions:RGArrOrNil(json)];
        }];
    });
}

- (void)showSuggestions:(NSArray *)list {
    self.rgSuggestions = list.count ? list : nil;
    self.rgSuggest.hidden = !self.rgSuggestions;
    [self.rgSuggest reloadData];
    [self layoutSuggestions];
}

- (void)layoutSuggestions {
    if (self.rgSuggest.hidden) return;
    // About 3.5 rows at most: the half row shows there's more.
    CGFloat h = MIN(self.rgSuggestions.count, 3.5f) * 40;
    self.rgSuggest.frame = CGRectMake(0, self.rgBar.frame.origin.y - h, self.view.bounds.size.width, h);
}

- (void)pickSuggestion:(NSDictionary *)member {
    // (1.22.3) A command is sent (like Telegram), through the outbox like a
    // bot key; "/..." typed for it goes from the box.
    if (member[@"command"]) {
        NSString *command = [@"/" stringByAppendingString:RGStr(member[@"command"])];
        if ([(self.rgInput.text ?: @"") hasPrefix:@"/"]) [self.rgInput setText:@"" entities:nil];
        self.rgSuggestSeq++;
        [self showSuggestions:nil];
        [self queueItem:[@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
            @"fields": @{ @"text": command }, @"attachments": @[] } mutableCopy]];
        [self inputChanged];
        return;
    }
    NSString *text = self.rgInput.text ?: @"";
    NSRange r = self.rgSuggestRange;
    if (NSMaxRange(r) > text.length) return;
    NSString *username = RGStr(member[@"username"]);
    if (username.length) {
        [self.rgInput replaceRange:r withText:[NSString stringWithFormat:@"@%@ ", username]];
    } else {
        NSString *first = [member[@"first"] isKindOfClass:[NSString class]] && [member[@"first"] length] ? member[@"first"] : [member[@"name"] description];
        if (!first.length || !member[@"id"]) return;
        [self.rgInput replaceRange:r withText:[first stringByAppendingString:@" "]];
        if (!self.rgMentionIds) self.rgMentionIds = [NSMutableArray array];
        [self.rgMentionIds addObject:[member[@"id"] description]];
    }
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
}

#pragma mark - bot menu (1.22.3)

// The chat's bots' commands (once per screen; the server keeps them 10 min).
- (void)loadCommands {
    self.rgCommandsAsked = YES;
    __weak RGChatViewController *weakSelf = self;
    [[RGAPI shared] get:[self path:@"/commands"] done:^(NSInteger status, id json, NSString *error) {
        RGChatViewController *me = weakSelf;
        NSDictionary *d = RGDict(json);
        if (!me || !d) { me.rgCommandsAsked = NO; return; }
        NSMutableArray *list = [NSMutableArray array];
        for (id c in RGArr(d[@"commands"])) if ([c isKindOfClass:[NSDictionary class]] && RGStr(c[@"command"]).length) [list addObject:c];
        me.rgCommands = list;
        me.rgBotMenu = RGDict(d[@"menu"]);
        [me layoutMenuButton];
    }];
}

// Shown when the chat's bots have commands (or a bot has a menu button)
// and there's a box; the paperclip and the box move right for it.
- (void)layoutMenuButton {
    BOOL show = !self.rgInput.hidden && !self.rgPeek && (self.rgCommands.count || self.rgBotMenu);
    self.rgMenuButton.hidden = !show;
    CGFloat shift = show ? 36 : 0;
    CGFloat delta = shift - self.rgMenuShift;
    if (fabsf(delta) < 0.5f) return;
    self.rgMenuShift = shift;
    CGRect cf = self.rgAttachButton.frame;
    cf.origin.x += delta;
    self.rgAttachButton.frame = cf;
    CGRect f = self.rgInput.frame;
    f.origin.x += delta;
    f.size.width -= delta;
    self.rgInput.frame = f;
}

// A bot's web app button can't open here; else the commands (again: away).
- (void)menuTapped {
    if (self.rgBotMenu) {
        RGAlert(RGStr(self.rgBotMenu[@"text"]), RGL(@"This button opens a web app, which Retrogram can't show."));
        return;
    }
    if (!self.rgSuggest.hidden && [self.rgSuggestions.firstObject objectForKey:@"command"]) { [self showSuggestions:nil]; return; }
    self.rgSuggestSeq++;
    self.rgSuggestRange = NSMakeRange(0, 0);
    [self showSuggestions:self.rgCommands];
}

// Holding a command: "/name " in the box, to add to before sending.
- (void)suggestHeld:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *p = [self.rgSuggest indexPathForRowAtPoint:[g locationInView:self.rgSuggest]];
    NSDictionary *c = p && p.row < (NSInteger)self.rgSuggestions.count ? self.rgSuggestions[p.row] : nil;
    if (!c[@"command"]) return;
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
    [self.rgInput setText:[NSString stringWithFormat:@"/%@ ", RGStr(c[@"command"])] entities:nil];
    [self.rgInput becomeFirstResponder];
    [self inputChanged];
}

@end
