#import "RGChatViewController+Private.h"
#import "RGPerf.h"
#import "RGAlert.h"
#import "RGJSON.h"

// sending, the outbox, sending later and drafts.
@implementation RGChatViewController (Sending)

#pragma mark - sending

- (void)sendTouched {
    self.rgHeldSend = NO;
}

- (void)sendTapped {
    if (self.rgHeldSend) { self.rgHeldSend = NO; return; }   // (the end of a hold)
    if ([self micMode]) {
        // (1.12.0) A tap switches between voice and video, like Telegram
        // (1.18.1: when both may be sent).
        if (![self may:@"voice"] || ![self may:@"notes"]) { [self tell:[self notAllowed:@"voice"] ?: [self notAllowed:@"notes"]]; return; }
        BOOL video = ![[NSUserDefaults standardUserDefaults] boolForKey:@"RGRecordVideo"];
        [[NSUserDefaults standardUserDefaults] setBool:video forKey:@"RGRecordVideo"];
        [self updateSendLook];
        return;
    }
    [self sendAt:0];
}

- (NSString *)typedText {
    // (An empty box's text is nil: a forward without a comment crashed 0.4.1.)
    return [self.rgInput trimmedText];
}

// A short note that goes by itself (1.13.0), over the chat's middle.
- (void)notice:(NSString *)text {
    UIView *host = self.navigationController.view ?: self.view;
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont systemFontOfSize:15];
    l.textColor = [UIColor whiteColor];
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 2;
    CGFloat maxW = host.bounds.size.width - 60;
    CGSize s = [text sizeWithFont:l.font constrainedToSize:CGSizeMake(maxW - 30, 60) lineBreakMode:NSLineBreakByWordWrapping];
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, ceilf(s.width) + 30, ceilf(s.height) + 20)];
    box.center = CGPointMake(roundf(host.bounds.size.width / 2), roundf(host.bounds.size.height / 2));
    box.frame = CGRectIntegral(box.frame);
    box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    box.layer.cornerRadius = 10;
    box.userInteractionEnabled = NO;
    l.frame = CGRectInset(box.bounds, 15, 10);
    [box addSubview:l];
    box.alpha = 0;
    [host addSubview:box];
    [UIView animateWithDuration:0.2 animations:^{ box.alpha = 1; } completion:^(BOOL done) {
        [UIView animateWithDuration:0.4 delay:1.8 options:0 animations:^{ box.alpha = 0; } completion:^(BOOL d) { [box removeFromSuperview]; }];
    }];
}

- (void)tell:(NSString *)message {
    RGAlert(nil, message);
}

// when: unix time to send it at (0.9.8, scheduled), or 0 for now.
- (void)sendAt:(NSTimeInterval)when {
    NSString *text = [self typedText];
    NSArray *format = [self.rgInput trimmedEntities];   // (1.6.0: bold, links...)
    NSString *mode = self.rgMode;
    BOOL forward = [mode isEqualToString:@"forward"], edit = [mode isEqualToString:@"edit"];
    NSDictionary *editMedia = edit ? self.rgEditMedia : nil;
    NSArray *attachments = edit && !editMedia ? @[] : [self.rgAttachments copy];
    if ((!text.length && !forward && !attachments.count && !editMedia) || self.rgSending) return;
    // 1.18.1: the group's rules, before anything goes (else Telegram's error
    // after the upload).
    for (NSDictionary *a in attachments) {
        NSString *kind = [a[@"kind"] isEqual:@"audio"] ? @"music" : self.rgAsFiles || [a[@"asFile"] boolValue] ? @"files" : [a[@"kind"] isEqualToString:@"video"] ? @"videos" : @"photos";
        NSString *why = [self notAllowed:kind];
        if (why) { [self tell:why]; return; }
    }
    // 1.3.0: new messages go through the outbox (kept while offline, sent
    // in order); edits, forwards and scheduled ones straight to the
    // server, as before.
    if (!edit && !forward && !when) { [self queueText:text format:format attachments:attachments]; return; }
    NSMutableArray *tokens = [NSMutableArray array];
    for (NSDictionary *a in attachments) {
        if ([a[@"state"] isEqualToString:@"error"]) { [self tell:RGL(@"A photo or video couldn't be uploaded. Remove it (the ✕) and pick it again.")]; return; }
        if (![a[@"state"] isEqualToString:@"ready"]) { [self tell:RGL(@"A photo or video is still being uploaded. Wait until it's ready.")]; return; }
        [tokens addObject:a[@"token"]];
    }
    // (1.13.1) Editing: the picks replace the message's photos / videos.
    NSMutableArray *swaps = [NSMutableArray array];
    if (edit) {
        for (NSDictionary *a in attachments) if (a[@"token"] && a[@"replaces"]) [swaps addObject:[NSString stringWithFormat:@"%@:%@", a[@"replaces"], a[@"token"]]];
        [tokens removeAllObjects];
    }
    if (when && forward) { [self tell:RGL(@"Forwarded messages can't be scheduled.")]; return; }
    if (tokens.count && text.length > 1024) { [self tell:RGL(@"A caption can be at most 1024 characters.")]; return; }
    self.rgSending = YES;
    self.rgAround = NO;   // (the answer is the newest messages)
    self.rgInput.text = @"";
    [self updateSendLook];
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
    NSMutableDictionary *fields = [@{ @"text": text } mutableCopy];
    if (format) fields[@"entities"] = [RGComposeBox json:format];
    if (self.rgMentionIds.count && !edit) fields[@"mentions"] = [self.rgMentionIds componentsJoinedByString:@","];
    [self.rgMentionIds removeAllObjects];
    if (tokens.count) fields[@"media"] = [tokens componentsJoinedByString:@","];
    if (swaps.count) fields[@"swap"] = [swaps componentsJoinedByString:@","];
    NSMutableArray *spoilers = [NSMutableArray array];   // (1.11.0)
    for (NSDictionary *a in attachments) if ([a[@"spoiler"] boolValue] && a[@"token"]) [spoilers addObject:a[@"token"]];
    if (spoilers.count) fields[@"spoilers"] = [spoilers componentsJoinedByString:@","];
    if (self.rgFilesApart && tokens.count > 1) fields[@"apart"] = @"1";   // (1.12.0)
    if (when) fields[@"schedule"] = @((long long)when);
    if (attachments.count) {
        [self.rgAttachments removeAllObjects];
        [self showAttachments];
    }
    NSMutableDictionary *sentLocal = nil;
    if (tokens.count && !when) {
        NSMutableArray *locals = [NSMutableArray array];
        for (NSDictionary *a in attachments) {
            if ([a[@"asFile"] boolValue] || [a[@"kind"] isEqual:@"audio"]) continue;   // (1.11.0: documents, not photos)
            NSMutableDictionary *l = [@{ @"kind": a[@"kind"] ?: @"photo" } mutableCopy];
            if (a[@"local"]) l[@"local"] = a[@"local"];
            if (a[@"preview"]) l[@"preview"] = a[@"preview"];
            [locals addObject:l];
        }
        sentLocal = [@{ @"before": [NSSet setWithArray:[self.rgMessages valueForKey:@"id"] ?: @[]], @"locals": locals,
            @"until": @([NSDate timeIntervalSinceReferenceDate] + 600) } mutableCopy];
    }
    if ([mode isEqualToString:@"reply"]) fields[@"reply_to"] = @(self.rgModeId);
    if ([mode isEqualToString:@"reply"] && self.rgReplyChat) fields[@"reply_chat"] = @(self.rgReplyChat);
    if ([mode isEqualToString:@"reply"] && self.rgQuote) { fields[@"quote"] = self.rgQuote[@"text"]; fields[@"quote_pos"] = self.rgQuote[@"pos"]; }
    if (edit) fields[@"edit"] = @(self.rgModeId);
    if (forward) { fields[@"fwd_from"] = @(self.rgFwdFrom); fields[@"fwd_ids"] = self.rgFwdIds ?: @""; if (self.rgFwdCopy) fields[@"fwd_copy"] = @"1"; }
    NSString *modeBefore = mode;
    long long modeIdBefore = self.rgModeId;
    long long fwdFromBefore = self.rgFwdFrom;
    NSString *fwdIdsBefore = self.rgFwdIds;
    [self setMode:nil];
    // Shown at once with a clock (0.1.1); the answer brings the real one.
    // (Not for edits: the message is already there.)
    NSArray *before = self.rgMessages;
    if (text.length && !edit && !tokens.count && !when) {
        NSDictionary *pending = @{ @"id": @0, @"date": @([[NSDate date] timeIntervalSince1970]), @"out": @YES,
            @"sender": @"", @"senderId": [self mySenderId], @"text": text, @"service": [NSNull null], @"edited": @NO,
            @"state": @"sending", @"read": @NO, @"entities": [RGComposeBox shownEntities:format] };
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
            if (!self.rgInput.text.length) [self.rgInput setText:text entities:format];
            [self updateSendLook];
            // The photos and videos too.
            if (attachments.count && !self.rgAttachments.count) {
                [self.rgAttachments addObjectsFromArray:attachments];
                [self showAttachments];
            }
            // The reply / edit / forward comes back too.
            if (!self.rgMode && modeBefore) {
                self.rgMode = modeBefore;
                self.rgModeId = modeIdBefore;
                self.rgFwdFrom = fwdFromBefore;
                self.rgFwdIds = fwdIdsBefore;
                self.rgEditMedia = editMedia;
                [self showStrip];
            }
            RGAlert(nil, error ?: RGL(@"Couldn't send it."));
            return;
        }
        // (1.22.1) Forwarded: the chat it came from (under this one) isn't
        // selecting any more.
        if (forward) {
            for (UIViewController *vc in self.navigationController.viewControllers)
                if ([vc isKindOfClass:[RGChatViewController class]] && vc != self && ((RGChatViewController *)vc).rgChatId == fwdFromBefore)
                    [(RGChatViewController *)vc endSelecting];
        }
        if (sentLocal) {
            if (!self.rgSentLocal) self.rgSentLocal = [NSMutableArray array];
            [self.rgSentLocal addObject:sentLocal];
        } else {
            for (NSMutableDictionary *a in attachments) [[RGOutbox shared] drop:a];
        }
        [self apply:json];
        if (edit) [self recheck:modeIdBefore];
        // The draft saved while typing goes now (Telegram kept it after
        // sending: the chat list said "Draft:" after leaving an empty box).
        [self saveDraft];
        if (!edit && !when) [self scrollToBottom:YES];
    }];
}

#pragma mark - the outbox (1.3.0)

// A message (text, a reply, photos and videos) into the outbox: the box
// empties at once, and the message shows with a clock until it's sent.
- (void)queueText:(NSString *)text format:(NSArray *)format attachments:(NSArray *)attachments {
    for (NSDictionary *a in attachments) {
        if ([a[@"hard"] boolValue]) {
            [self tell:[NSString stringWithFormat:RGL(@"%@ Remove it (the ✕) and pick it again."), a[@"error"] ?: RGL(@"A photo or video couldn't be uploaded.")]];
            return;
        }
    }
    if (attachments.count && text.length > 1024) { [self tell:RGL(@"A caption can be at most 1024 characters.")]; return; }
    NSMutableDictionary *fields = [@{ @"text": text } mutableCopy];
    if (self.rgMentionIds.count) fields[@"mentions"] = [self.rgMentionIds componentsJoinedByString:@","];
    if (self.rgFilesApart && attachments.count > 1) fields[@"apart"] = @"1";   // (1.12.0)
    if (format) fields[@"entities"] = [RGComposeBox json:format];
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
        @"fields": fields, @"attachments": attachments } mutableCopy];
    if (format) item[@"entities"] = [RGComposeBox shownEntities:format];
    [self.rgMentionIds removeAllObjects];
    self.rgInput.text = @"";
    [self updateSendLook];
    self.rgSuggestSeq++;
    [self showSuggestions:nil];
    if (attachments.count) {
        [self.rgAttachments removeAllObjects];
        [self showAttachments];
    }
    [self queueItem:item];
    // (The draft typed before goes: Telegram kept it after sending.)
    [self saveDraft];
}

// With the reply being written, if any; then into the queue and shown.
- (void)queueItem:(NSMutableDictionary *)item {
    if ([self.rgMode isEqualToString:@"reply"]) {
        NSMutableDictionary *fields = [item[@"fields"] mutableCopy];
        fields[@"reply_to"] = @(self.rgModeId);
        if (self.rgReplyChat) fields[@"reply_chat"] = @(self.rgReplyChat);
        if (self.rgQuote) { fields[@"quote"] = self.rgQuote[@"text"]; fields[@"quote_pos"] = self.rgQuote[@"pos"]; }
        item[@"fields"] = fields;
        NSMutableDictionary *quote = self.rgReplyChat ? [self.rgReplyQuoteShown mutableCopy] : [[self quoteOf:self.rgModeId] mutableCopy];
        if (quote && self.rgQuote) quote[@"text"] = [NSString stringWithFormat:@"\u201c%@\u201d", self.rgStripText.text];
        if (quote) item[@"reply"] = quote;
        [self setMode:nil];
    }
    [[RGOutbox shared] add:item];
    // (1.12.0) Sent while scrolled up: down to it, whichever list shows
    // next (a newer one overtaking this one dropped the scroll); a page
    // around an older message goes to the latest.
    if (self.rgAround) { [self goLatest]; return; }
    self.rgBottomAfterSend = YES;
    [self showMessages:self.rgMessages anchored:NO then:nil];
}

// A reply's quote while it waits (the server's own comes once it's sent).
- (NSDictionary *)quoteOf:(long long)mid {
    for (NSDictionary *m in self.rgMessages) {
        if ([m[@"id"] longLongValue] != mid) continue;
        NSString *name = [m[@"out"] boolValue] ? RGL(@"You") : (RGStr(m[@"sender"]));
        return @{ @"id": @(mid), @"name": name, @"text": [self lineOf:m] ?: @"",
            @"senderId": m[@"senderId"] ?: @0, @"color": m[@"senderColor"] ?: @0 };
    }
    return nil;
}

// The messages with this chat's queued ones at the end (each time: they
// come and go as the outbox sends).
- (NSArray *)withQueued:(NSArray *)messages {
    RGPERF("chat.withQueued");
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:messages.count + 2];
    for (NSDictionary *m in messages) {
        if (m[@"uid"]) continue;
        [out addObject:m];
    }
    NSArray *queued = [[RGOutbox shared] pendingIn:self.rgChatId thread:self.rgThread];
    if (!queued.count) return out;
    // (Ours, so they join the group of our messages before them.)
    NSNumber *me = @0;
    for (NSDictionary *m in [out reverseObjectEnumerator]) {
        if ([m[@"out"] boolValue] && [m[@"senderId"] isKindOfClass:[NSNumber class]]) { me = m[@"senderId"]; break; }
    }
    for (NSDictionary *q in queued) {
        NSMutableDictionary *m = [q mutableCopy];
        m[@"senderId"] = me;
        [out addObject:m];
    }
    return out;
}

- (BOOL)outboxIsMine:(NSNotification *)n {
    return [n.userInfo[@"chat"] longLongValue] == self.rgChatId && [n.userInfo[@"thread"] ?: @"" isEqualToString:self.rgThread ?: @""];
}

// (1.22.2) At most every 0.5 s, measured in the background: an upload's
// progress changes the waiting bubble many times a second, and each time
// rebuilt and measured the whole list on the main thread (~50 ms each).
- (void)outboxChanged:(NSNotification *)n {
    if ([n.userInfo[@"chat"] longLongValue] != self.rgChatId || !self.isViewLoaded) return;
    if (self.rgOutboxShowWaiting) return;
    NSTimeInterval wait = 0.5 - ([NSDate timeIntervalSinceReferenceDate] - self.rgOutboxShownAt);
    if (wait > 0) {
        self.rgOutboxShowWaiting = YES;
        [self performSelector:@selector(showOutboxChange) withObject:nil afterDelay:wait inModes:@[NSRunLoopCommonModes]];
        return;
    }
    [self showOutboxChange];
}

- (void)showOutboxChange {
    self.rgOutboxShowWaiting = NO;
    self.rgOutboxShownAt = [NSDate timeIntervalSinceReferenceDate];
    BOOL atBottom = [self isAtBottom];
    [self showMessages:self.rgMessages anchored:NO quiet:YES then:^(BOOL shown) { if (shown && atBottom) [self scrollToBottom:NO]; }];
}

// Sent: its answer is the chat's newest messages, with it among them.
- (void)outboxSent:(NSNotification *)n {
    if (![self outboxIsMine:n] || !self.isViewLoaded) return;
    // (Its photos show from the phone: the outbox matched them already.)
    // (On a page around an older message: it stays, without the clock.)
    if (self.rgAround) { [self showMessages:self.rgMessages]; return; }
    [self apply:n.userInfo[@"answer"]];
}

- (void)outboxFailed:(NSNotification *)n {
    if (![self outboxIsMine:n] || !self.view.window) return;
    [self tell:[NSString stringWithFormat:RGL(@"A message couldn't be sent: %@\n\nTap it to try again or delete it."), n.userInfo[@"message"]]];
}

- (void)attachmentChanged:(NSNotification *)n {
    if (![self.rgAttachments containsObject:n.object]) return;
    [self showAttachments];
    NSString *error = n.userInfo[@"error"];
    if (error && self.view.window) [self tell:error];
}

// A tap on a waiting message: Delete, and Try Again when it was refused
// (Try Now while it waits for a connection).
- (void)openQueued:(NSString *)uid {
    NSDictionary *item = [[RGOutbox shared] itemWithId:uid];
    if (!item) return;
    [self.rgInput resignFirstResponder];
    self.rgQueuedUid = uid;
    NSString *failed = item[@"failed"];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:failed ? [RGL(@"Not sent: ") stringByAppendingString:failed] : RGL(@"Waiting to be sent.")
        delegate:self cancelButtonTitle:nil destructiveButtonTitle:RGL(@"Delete") otherButtonTitles:nil];
    [sheet addButtonWithTitle:failed ? RGL(@"Try Again") : RGL(@"Try Now")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    sheet.tag = kQueuedSheet;
    [sheet showInView:self.view];
}

#pragma mark - send later (0.9.8, the website's 0.9.5)

- (void)sendHeld:(UILongPressGestureRecognizer *)hold {
    if (hold.state != UIGestureRecognizerStateBegan) return;
    self.rgHeldSend = YES;
    BOOL forward = [self.rgMode isEqualToString:@"forward"], edit = [self.rgMode isEqualToString:@"edit"];
    if (edit || forward || self.rgSending || (![self typedText].length && !self.rgAttachments.count)) return;
    NSDate *now = [NSDate date];
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *day = [cal components:NSYearCalendarUnit | NSMonthCalendarUnit | NSDayCalendarUnit | NSHourCalendarUnit fromDate:now];
    NSInteger hour = day.hour;
    day.hour = 20;
    NSDate *tonight = [cal dateFromComponents:day];
    day.hour = 9;
    day.day += 1;
    NSDate *tomorrow = [cal dateFromComponents:day];
    NSMutableArray *times = [NSMutableArray array];
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Send later") delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    sheet.tag = kScheduleSheet;
    [sheet addButtonWithTitle:RGL(@"In 1 Hour")];
    [times addObject:@([now timeIntervalSince1970] + 3600)];
    if (hour < 19) {
        [sheet addButtonWithTitle:[NSString stringWithFormat:RGL(@"Tonight at %@"), [RGFormat timeOfDay:[tonight timeIntervalSince1970]]]];
        [times addObject:@([tonight timeIntervalSince1970])];
    }
    [sheet addButtonWithTitle:[NSString stringWithFormat:RGL(@"Tomorrow at %@"), [RGFormat timeOfDay:[tomorrow timeIntervalSince1970]]]];
    [times addObject:@([tomorrow timeIntervalSince1970])];
    [sheet addButtonWithTitle:RGL(@"Choose a Time...")];
    [times addObject:@0];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    self.rgScheduleTimes = times;
    [sheet showInView:self.view];
}

- (void)scheduleSheetClicked:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.rgScheduleTimes.count) return;
    NSTimeInterval at = [self.rgScheduleTimes[index] doubleValue];
    if (at) { [self sendAt:at]; return; }
    // The wheels sit where the keyboard was.
    [self.rgInput resignFirstResponder];
    __weak RGChatViewController *weakSelf = self;
    [RGTimePicker showIn:self.view picked:^(NSDate *date) {
        [weakSelf sendAt:[date timeIntervalSince1970]];
    }];
}

- (void)openScheduled {
    RGScheduledViewController *vc = [[RGScheduledViewController alloc] initWithChat:self.rgChatId];
    __weak RGChatViewController *weakSelf = self;
    vc.onChange = ^(NSInteger left) {
        RGChatViewController *me = weakSelf;
        if (!me || me.rgScheduledCount == left) return;
        me.rgScheduledCount = left;
        [me layoutForKeyboard];
    };
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - drafts (0.9.8)

// The server's first answer: the chat's draft goes in the box (unless
// something's typed already), with its reply.
- (void)applyDraft:(NSDictionary *)json {
    if (self.rgDraftDone) return;
    self.rgDraftDone = YES;
    NSDictionary *d = RGDict(json[@"draft"]);
    NSString *text = RGStr(d[@"text"]);
    if (!text.length || self.rgInput.text.length || self.rgMode || self.rgThread.length || self.rgInput.hidden) return;
    // (1.20.2: with its formatting and custom emoji)
    NSArray *ents = RGArrOrNil(d[@"entities"]);
    if (ents.count) [self.rgInput setText:text entities:ents];
    else self.rgInput.text = text;
    [self updateSendLook];
    long long replyTo = [d[@"replyTo"] longLongValue];
    self.rgDraftSaved = [NSString stringWithFormat:@"%@|%lld|%@", text, replyTo, [RGComposeBox json:self.rgInput.entities] ?: @""];
    if (!replyTo) return;
    for (NSDictionary *m in (RGArr(json[@"messages"]))) {
        if ([m[@"id"] longLongValue] != replyTo) continue;
        // The strip without the keyboard (startReply opens it).
        self.rgModeId = replyTo;
        self.rgReplyMsg = m;
        self.rgReplyWho = [m[@"out"] boolValue] ? nil : [m[@"sender"] length] ? m[@"sender"] : @"";
        self.rgStripTitle.text = [self replyTitle:NO];
        self.rgStripText.text = [self lineOf:m];
        self.rgMode = @"reply";
        [self showStrip];
        break;
    }
}

// Saves the box as the chat's draft when it changed (not while editing or
// forwarding, nor in topics and comments, like the website).
- (void)saveDraft {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(saveDraft) object:nil];
    if (!self.rgDraftDone || self.rgThread.length || self.rgInput.hidden) return;
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) return;
    NSString *text = self.rgInput.text ?: @"";
    if (![text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length) text = @"";
    long long replyTo = [self.rgMode isEqualToString:@"reply"] && !self.rgReplyChat ? self.rgModeId : 0;
    // (1.20.2) Its formatting and custom emoji too (offsets into the text).
    NSString *ents = text.length ? [RGComposeBox json:self.rgInput.entities] : nil;
    NSString *key = [NSString stringWithFormat:@"%@|%lld|%@", text, text.length ? replyTo : 0, ents ?: @""];
    if ([key isEqualToString:self.rgDraftSaved ?: @"|0|"]) return;
    self.rgDraftSaved = key;
    NSMutableDictionary *fields = [@{ @"text": text, @"reply_to": @(text.length ? replyTo : 0) } mutableCopy];
    if (ents) fields[@"entities"] = ents;
    [[RGAPI shared] post:[self path:@"/draft"] fields:fields done:^(NSInteger status, id json, NSString *error) {}];
}

@end
