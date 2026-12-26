#import "RGChatViewController+Private.h"
#import "RGJSON.h"

// the reply / edit / forward strip and its options (0.4.1, 1.13.0).
@implementation RGChatViewController (Strip)

#pragma mark - reply / edit / forward strip (0.4.1)

- (void)setMode:(NSString *)mode {
    BOOL wasEdit = [self.rgMode isEqualToString:@"edit"];
    if (![mode isEqualToString:@"reply"]) self.rgQuote = nil;
    self.rgMode = mode;
    if (!mode) {
        self.rgModeId = 0;
        self.rgFwdFrom = 0;
        self.rgFwdIds = nil;
        self.rgFwdCopy = NO;
        self.rgReplyMsg = nil;
        self.rgReplyChat = 0;
        self.rgReplyQuoteShown = nil;
        self.rgReplyElsewhere = nil;
        self.rgEditMedia = nil;
        self.rgSwapTarget = 0;
        // (Picks meant to replace an edited message's photos go with it.)
        NSUInteger before = self.rgAttachments.count;
        for (NSDictionary *a in [self.rgAttachments copy]) if (a[@"replaces"]) { [self.rgAttachments removeObject:a]; [[RGOutbox shared] drop:(NSMutableDictionary *)a]; }
        if (self.rgAttachments.count != before) [self showAttachments];
        // Cancelling an edit gives the box back as it was.
        if (wasEdit) { [self.rgInput setText:self.rgTextBeforeEdit ?: @"" entities:self.rgFormatBeforeEdit]; self.rgTextBeforeEdit = nil; self.rgFormatBeforeEdit = nil; }
    }
    [self showStrip];
}

// (1.15.0) The photo a reply is to: one of an album's (the one replied
// to), or the message's own; nil without one.
- (NSDictionary *)replyPhoto {
    if (![self.rgMode isEqualToString:@"reply"] || self.rgReplyChat) return nil;
    NSDictionary *m = self.rgReplyMsg;
    for (NSDictionary *p in (RGArr(m[@"albumItems"])))
        if ([p[@"msg"] longLongValue] == self.rgModeId) return p;
    NSDictionary *p = RGDict(m[@"photo"]);
    return [p[@"src"] length] || [p[@"mini"] length] ? p : nil;
}

- (void)showStripPhoto {
    NSDictionary *p = [self replyPhoto];
    self.rgStripThumb.hidden = !p;
    self.rgStripThumbURL = nil;
    CGFloat x = p ? 56 : 20, w = self.rgStrip.bounds.size.width - 50 - x;
    self.rgStripTitle.frame = CGRectMake(x, 5, w, 17);
    self.rgStripText.frame = CGRectMake(x, 21, w, 17);
    if (!p) { self.rgStripThumb.image = nil; return; }
    CGFloat r = [p[@"note"] boolValue] ? 15 : 3;
    UIEdgeInsets corners = UIEdgeInsetsMake(r, r, r, r);
    CGSize size = CGSizeMake(30, 30);
    NSString *src = [p[@"src"] isKindOfClass:[NSString class]] && ![p[@"spoiler"] boolValue] ? p[@"src"] : @"";
    NSString *mini = RGStr(p[@"mini"]);
    UIImage *pic = src.length ? [RGImages cachedPhoto:src size:size corners:corners] : nil;
    self.rgStripThumb.image = pic ?: mini.length ? [RGImages mini:mini size:size corners:corners] : nil;
    if (pic || !src.length) return;
    self.rgStripThumbURL = src;
    __weak RGChatViewController *weakSelf = self;
    [RGImages photo:src size:size corners:corners done:^(UIImage *image) {
        RGChatViewController *me = weakSelf;
        if (image && me && [me.rgStripThumbURL isEqualToString:src]) me.rgStripThumb.image = image;
    }];
}

- (void)showStrip {
    BOOL atBottom = [self isAtBottom];
    self.rgStrip.hidden = !self.rgMode;
    [self showStripPhoto];
    [self layoutForKeyboard];
    if (atBottom) [self scrollToBottom:NO];
    self.rgInput.placeholder = [self.rgMode isEqualToString:@"forward"] ? RGL(@"Add a comment") : RGL(@"Message");
    [self updateSendLook];
}

// 1.12.0: nothing typed or attached (and not editing or forwarding): the
// send button records instead.
- (BOOL)micMode {
    if ([self.rgMode isEqualToString:@"edit"] || [self.rgMode isEqualToString:@"forward"]) return NO;
    if (![self mayRecord]) return NO;   // (1.18.1)
    return ![self typedText].length && !self.rgAttachments.count;
}

- (void)updateSendLook {
    // (1.10.7: a checkmark while editing; 1.12.0: a mic or camera.)
    BOOL edit = [self.rgMode isEqualToString:@"edit"];
    BOOL mic = [self micMode], video = [self recordsVideo];
    NSString *look = edit ? @"check" : mic ? (video ? @"camcorder" : @"mic") : @"send";
    if (![look isEqualToString:self.rgSendLook]) {   // (drawn only when it changes: this runs on every key)
        self.rgSendLook = look;
        [self.rgSend setImage:[look isEqualToString:@"send"] ? [RGFormat sendButtonImage] : [RGFormat roundButtonWith:look] forState:UIControlStateNormal];
    }
    self.rgSend.accessibilityLabel = edit ? RGL(@"Save") : mic ? (video ? RGL(@"Record video message") : RGL(@"Record voice message")) : RGL(@"Send");
}

- (void)recordHeld:(UILongPressGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.view];
    if (g.state == UIGestureRecognizerStateBegan) {
        if (self.rgRecorder) return;
        BOOL video = [self recordsVideo];
        // (1.12.1) The keyboard closes: the 4S's screen is too small for
        // both. (The bar moves down at once; measured after.)
        if ([self.rgInput isFirstResponder]) {
            BOOL was = [UIView areAnimationsEnabled];
            [UIView setAnimationsEnabled:NO];   // (performWithoutAnimation is iOS 7)
            [self.rgInput resignFirstResponder];
            [self.view layoutIfNeeded];
            [UIView setAnimationsEnabled:was];
        }
        CGRect bar = self.rgBar.frame;
        CGRect row = CGRectMake(bar.origin.x, CGRectGetMaxY(bar) - 44, bar.size.width, 44);
        __weak RGChatViewController *weakSelf = self;
        NSMutableDictionary *early = [NSMutableDictionary dictionary];   // (a video message queued as it stopped)
        RGRecorder *r = [[RGRecorder alloc] initVideo:video host:self.view bar:row done:^(NSString *file, NSTimeInterval duration, UIImage *preview) {
            RGChatViewController *me = weakSelf;
            NSMutableDictionary *a = early[@"a"];
            if (a && !file) [[RGOutbox shared] cancel:a[@"_uid"]];
            if (a && file) {
                NSString *zoom = me.rgRecorder.zoomSteps;   // (1.12.1: the server zooms)
                if (zoom) a[@"zoom"] = zoom;
                if (me) [me fillRecording:a file:file preview:preview waveform:nil];
                else [[NSFileManager defaultManager] removeItemAtPath:file error:NULL];
            }
            if (!me) return;
            NSArray *wave = me.rgRecorder.waveform;
            me.rgRecorder = nil;
            me.rgRecordActionAt = 0;
            if (a) return;
            if (file) [me sendRecording:file video:video duration:duration preview:preview waveform:wave];
            else [[RGAPI shared] post:[me path:@"/action"] fields:@{ @"action": @"cancel" } done:^(NSInteger status, id json, NSString *error) {}];
        }];
        // ("recording a voice message..." for the others, every 4 s.)
        r.onTick = ^{
            RGChatViewController *me = weakSelf;
            NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
            if (!me || now - me.rgRecordActionAt < 4) return;
            me.rgRecordActionAt = now;
            [[RGAPI shared] post:[me path:@"/action"] fields:@{ @"action": video ? @"record_note" : @"record_voice" }
                            done:^(NSInteger status, id json, NSString *error) {}];
        };
        r.onStopped = ^(NSTimeInterval duration) {
            RGChatViewController *me = weakSelf;
            if (me) early[@"a"] = [me queueRecording:YES duration:duration];
        };
        r.onPreparing = ^(float progress) {
            NSMutableDictionary *a = early[@"a"];
            int step = (int)(progress * 20);   // (every 5 %)
            if (!a || step == [a[@"_step"] intValue] || a[@"file"]) return;
            a[@"_step"] = @(step);
            a[@"progress"] = @(progress);
            [[RGOutbox shared] upload:a chat:[a[@"chat"] longLongValue]];
        };
        self.rgRecorder = r;
        self.rgRecordStart = p;
        [r start];
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [self.rgRecorder fingerMoved:CGPointMake(p.x - self.rgRecordStart.x, p.y - self.rgRecordStart.y)];
    } else if (g.state == UIGestureRecognizerStateEnded) {
        [self.rgRecorder fingerLifted];
    } else if (g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        [self.rgRecorder cancel];
    }
}

// A recording into the outbox, like a photo: it shows at once, and goes
// when it's up. (1.12.0: a video message is queued as soon as it stops,
// "Preparing" until its file is ready: `fillRecording:`.)
- (NSMutableDictionary *)queueRecording:(BOOL)video duration:(NSTimeInterval)duration {
    NSString *kind = video ? @"note" : @"voice";
    NSMutableDictionary *a = [@{ @"kind": kind, @"record": kind, @"state": @"preparing",
        @"duration": @(MAX(1, (long)lround(duration))) } mutableCopy];
    if (video) a[@"w"] = a[@"h"] = @200;
    [[RGOutbox shared] upload:a chat:self.rgChatId];
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/send",
        @"fields": @{ @"text": @"" }, @"attachments": @[a] } mutableCopy];
    [self queueItem:item];
    a[@"_uid"] = item[@"uid"] ?: @"";
    return a;
}

- (void)fillRecording:(NSMutableDictionary *)a file:(NSString *)file preview:(UIImage *)preview waveform:(NSArray *)wave {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dest = [[RGOutbox folder] stringByAppendingPathComponent:[file lastPathComponent]];
    if ([fm moveItemAtPath:file toPath:dest error:NULL]) file = dest;
    if (wave.count && [a[@"kind"] isEqual:@"voice"]) a[@"waveform"] = wave;   // (shown while it's being sent)
    if (preview) {
        NSString *path = [[file stringByDeletingPathExtension] stringByAppendingString:@"-preview.jpg"];
        if ([UIImageJPEGRepresentation(preview, 0.8) writeToFile:path atomically:YES]) a[@"preview"] = path;
    }
    a[@"file"] = file;
    a[@"state"] = @"uploading";
    a[@"progress"] = @0;
    [[RGOutbox shared] upload:a chat:[a[@"chat"] longLongValue] ?: self.rgChatId];
}

- (void)sendRecording:(NSString *)file video:(BOOL)video duration:(NSTimeInterval)duration preview:(UIImage *)preview waveform:(NSArray *)wave {
    NSMutableDictionary *a = [self queueRecording:video duration:duration];
    [self fillRecording:a file:file preview:preview waveform:wave];
}

- (void)cancelMode {
    [self setMode:nil];
}

// A message's text for the strip and the menu: its text, else what it is.
- (NSString *)lineOf:(NSDictionary *)m {
    NSString *text = RGStr(m[@"text"]);
    NSDictionary *media = RGDict(m[@"media"]);
    NSString *kind = media[@"kind"];
    if (!text.length && media && [m[@"albumItems"] count] <= 1) {
        text = [kind isEqual:@"voice"] ? RGL(@"Voice message") : [kind isEqual:@"note"] ? RGL(@"Video message") : [kind isEqual:@"gif"] ? @"GIF"
            : [kind isEqual:@"video"] ? RGL(@"Video") : [media[@"title"] length] ? media[@"title"] : RGL(@"File");
    }
    NSDictionary *st = RGDict(m[@"sticker"]);
    if (!text.length && st) text = [st[@"emoji"] length] ? [NSString stringWithFormat:@"%@ %@", st[@"emoji"], RGL(@"Sticker")] : RGL(@"Sticker");
    if (!text.length) text = [m[@"albumItems"] count] > 1 ? RGL(@"Album") : [m[@"photo"] isKindOfClass:[NSDictionary class]]
        ? ([m[@"photo"][@"video"] boolValue] ? RGL(@"Video") : RGL(@"Photo")) : RGL(@"Message");
    return [[text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

- (void)startReply:(NSDictionary *)m {
    if ([self.rgMode isEqualToString:@"edit"]) [self setMode:nil];
    self.rgModeId = [m[@"headId"] longLongValue] ?: [m[@"id"] longLongValue];
    self.rgQuote = nil;
    self.rgReplyMsg = m;
    self.rgReplyChat = 0;
    self.rgReplyQuoteShown = nil;
    NSDictionary *props = RGDict(m[@"_props"]);
    self.rgReplyElsewhere = props ? @([props[@"replyElsewhere"] boolValue]) : nil;
    self.rgReplyWho = [m[@"out"] boolValue] ? nil : [m[@"sender"] length] ? m[@"sender"] : @"";
        self.rgStripTitle.text = [self replyTitle:NO];
    self.rgStripText.text = [self lineOf:m];
    self.rgMode = @"reply";
    [self showStrip];
    if (!self.rgInput.hidden) [self.rgInput becomeFirstResponder];
}

#pragma mark - the strip's options (1.13.0)

// The message the reply is to: its full text (for quoting).
- (NSString *)replyText {
    NSDictionary *m = self.rgReplyMsg;
    NSString *t = [m[@"_text"] isKindOfClass:[NSString class]] ? m[@"_text"] : RGStr(m[@"text"]);
    return t;
}

- (void)stripTapped {
    if ([self.rgMode isEqualToString:@"reply"]) {
        if (!self.rgReplyElsewhere && !self.rgReplyChat && self.rgModeId) {
            // (Not known yet, after a swipe: asked first.)
            __weak RGChatViewController *weakSelf = self;
            long long mid = self.rgModeId;
            [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/msg/%lld", mid]] done:^(NSInteger status, id json, NSString *error) {
                RGChatViewController *me = weakSelf;
                if (!me || me.rgModeId != mid || ![me.rgMode isEqualToString:@"reply"]) return;
                me.rgReplyElsewhere = @([json isKindOfClass:[NSDictionary class]] && [json[@"replyElsewhere"] boolValue]);
                if ([json isKindOfClass:[NSDictionary class]] && [json[@"text"] length] && ![me replyText].length) {
                    NSMutableDictionary *m = [me.rgReplyMsg mutableCopy] ?: [NSMutableDictionary dictionary];
                    m[@"_text"] = json[@"text"];
                    me.rgReplyMsg = m;
                }
                [me stripTapped];
            }];
            return;
        }
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kStripSheet;
        if ([self replyText].length) [sheet addButtonWithTitle:self.rgQuote ? RGL(@"Change Quote") : RGL(@"Select Quote")];
        if ([self.rgReplyElsewhere boolValue] || self.rgReplyChat) [sheet addButtonWithTitle:RGL(@"Reply in Another Chat")];
        sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel Reply")];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:self.view];
    } else if ([self.rgMode isEqualToString:@"edit"] && self.rgEditMedia) {
        // (1.13.1) Which photo / video to replace.
        NSArray *items = RGArr(self.rgEditMedia[@"swappable"]);
        if (!items.count) return;
        [self.rgInput resignFirstResponder];
        if (items.count == 1) { self.rgSwapTarget = [items[0][@"id"] longLongValue]; [self attachTapped]; return; }
        // (1.13.2) The pictures to choose from (in the album's order).
        NSMutableArray *shown = [NSMutableArray array];
        for (NSDictionary *it in items) {
            NSDictionary *photo = nil;
            for (NSDictionary *p in self.rgEditPhotos) if ([p[@"msg"] longLongValue] == [it[@"id"] longLongValue]) photo = p;
            [shown addObject:@{ @"id": it[@"id"] ?: @0, @"video": it[@"video"] ?: @NO, @"photo": photo ?: @{} }];
        }
        __weak RGChatViewController *weakSelf = self;
        [RGSwapChooser showIn:(self.navigationController.view ?: self.view) items:shown picked:^(long long mid) {
            RGChatViewController *me = weakSelf;
            if (!me || ![me.rgMode isEqualToString:@"edit"]) return;
            me.rgSwapTarget = mid;
            [me attachTapped];
        }];
    } else if ([self.rgMode isEqualToString:@"forward"]) {
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kStripSheet;
        [sheet addButtonWithTitle:self.rgFwdCopy ? RGL(@"Show Sender's Name") : RGL(@"Hide Sender's Name")];
        [sheet addButtonWithTitle:RGL(@"Change Recipient")];
        sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel Forward")];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:self.view];
    }
}

// "Reply to Name" / "Quote from Name", whole sentences for translations.
- (NSString *)replyTitle:(BOOL)quote {
    NSString *who = self.rgReplyWho;
    if (!who) return quote ? RGL(@"Quote from yourself") : RGL(@"Reply to yourself");
    if (!who.length) return quote ? RGL(@"Quote") : RGL(@"Reply to message");
    return [NSString stringWithFormat:quote ? RGL(@"Quote from %@") : RGL(@"Reply to %@"), who];
}

- (void)stripOption:(NSString *)title {
    if ([title isEqualToString:RGL(@"Cancel Reply")] || [title isEqualToString:RGL(@"Cancel Forward")] || [title isEqualToString:RGL(@"Cancel Edit")]) { [self setMode:nil]; return; }
    if ([title isEqualToString:RGL(@"Select Quote")] || [title isEqualToString:RGL(@"Change Quote")]) {
        __weak RGChatViewController *weakSelf = self;
        RGQuotePicker *picker = [[RGQuotePicker alloc] initWithText:[self replyText] picked:^(NSString *quote, NSUInteger position) {
            RGChatViewController *me = weakSelf;
            if (!me || ![me.rgMode isEqualToString:@"reply"]) return;
            me.rgQuote = @{ @"text": quote, @"pos": @(position) };
            me.rgStripTitle.text = [me replyTitle:YES];
            me.rgStripText.text = [[quote componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
            if (me.rgReplyQuoteShown) {
                NSMutableDictionary *q = [me.rgReplyQuoteShown mutableCopy];
                q[@"text"] = [NSString stringWithFormat:@"\u201c%@\u201d", me.rgStripText.text];
                me.rgReplyQuoteShown = q;
            }
        }];
        [self.rgInput resignFirstResponder];
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
        return;
    }
    if ([title isEqualToString:RGL(@"Hide Sender's Name")] || [title isEqualToString:RGL(@"Show Sender's Name")]) {
        self.rgFwdCopy = [title isEqualToString:RGL(@"Hide Sender's Name")];
        self.rgStripTitle.text = self.rgFwdCopy ? RGL(@"Forward without the sender's name") : RGL(@"Forward message");
        return;
    }
    if ([title isEqualToString:RGL(@"Reply in Another Chat")] || [title isEqualToString:RGL(@"Change Recipient")]) {
        BOOL reply = [title isEqualToString:RGL(@"Reply in Another Chat")];
        // What goes with it to the picked chat.
        long long from = reply ? (self.rgReplyChat ?: self.rgChatId) : self.rgFwdFrom;
        long long mid = self.rgModeId;
        NSString *ids = self.rgFwdIds, *line = self.rgFwdLine ?: self.rgStripText.text;
        BOOL copy = self.rgFwdCopy;
        NSDictionary *quote = self.rgQuote;
        NSString *stripTitle = self.rgStripTitle.text, *stripText = self.rgStripText.text;
        NSString *text = [self replyText];
        NSDictionary *shown = self.rgReplyQuoteShown;
        if (reply && !shown) {
            NSDictionary *q = [self quoteOf:mid];
            NSMutableDictionary *s = [(q ?: @{ @"name": @"", @"text": stripText ?: @"" }) mutableCopy];
            s[@"id"] = @0;   // (another chat's: no jumping to it)
            if (quote) s[@"text"] = [NSString stringWithFormat:@"\u201c%@\u201d", stripText];
            shown = s;
        }
        // (A reply started here: this chat stays under the new one; a
        // forward's or another chat's reply being redirected: this one goes.)
        BOOL keepThis = reply && !self.rgReplyChat;
        NSString *typed = self.rgInput.text;
        NSArray *typedFormat = [self.rgInput entities];
        UINavigationController *nav = self.navigationController;
        __weak UINavigationController *weakNav = nav;
        __weak RGChatViewController *weakSelf = self;
        RGForwardViewController *picker = [[RGForwardViewController alloc] init];
        picker.onPick = ^(NSDictionary *chat) {
            UINavigationController *n = weakNav;
            RGChatViewController *me = weakSelf;
            long long to = [chat[@"id"] longLongValue];
            if (reply && to == from && me && to == me.rgChatId) { [n dismissViewControllerAnimated:YES completion:nil]; return; }
            RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
            if (reply) [target startReplyIn:from message:mid text:text quote:quote shown:shown title:stripTitle line:stripText];
            else { target.rgFwdCopy = copy; [target startForwardFrom:from ids:ids line:line]; }
            // (What was typed goes along; this chat's strip goes.)
            if (typed.length) [target takeText:typed entities:typedFormat];
            if (me) { [me setMode:nil]; [me.rgInput setText:@"" entities:nil]; [me updateSendLook]; }
            [n dismissViewControllerAnimated:YES completion:nil];
            // (1.22.1: Back goes to the chat the forward / reply came from.)
            [n setViewControllers:[RGChatViewController stack:n upTo:me keep:keepThis then:target] animated:YES];
        };
        [self.rgInput resignFirstResponder];
        [self presentViewController:[[UINavigationController alloc] initWithRootViewController:picker] animated:YES completion:nil];
    }
}

// A reply to a message of another chat (Reply in Another Chat).
- (void)startReplyIn:(long long)chatId message:(long long)mid text:(NSString *)text quote:(NSDictionary *)quote
               shown:(NSDictionary *)shown title:(NSString *)title line:(NSString *)line {
    [self view];   // (the strip exists from here on)
    self.rgMode = @"reply";
    self.rgModeId = mid;
    self.rgReplyChat = chatId == self.rgChatId ? 0 : chatId;
    self.rgReplyMsg = @{ @"id": @(mid), @"_text": text ?: @"" };
    self.rgReplyElsewhere = @YES;
    self.rgQuote = quote;
    self.rgReplyQuoteShown = shown;
    self.rgStripTitle.text = title;
    self.rgStripText.text = line;
    [self showStrip];
}

- (void)takeText:(NSString *)text entities:(NSArray *)entities {
    [self view];
    [self.rgInput setText:text entities:entities];
    [self updateSendLook];
}

// 1.13.1: a photo / video message: its caption in the box (an album's on
// the item that has it), and the strip's tap replaces its photos / videos.
- (void)startEditMedia:(NSDictionary *)m info:(NSDictionary *)em {
    NSMutableDictionary *mm = [m mutableCopy];
    mm[@"id"] = em[@"id"] ?: m[@"id"];
    mm[@"_entities"] = RGArr(em[@"entities"]);
    [self startEdit:mm text:RGStr(em[@"text"])];
    self.rgEditMedia = em;
    self.rgEditPhotos = [m[@"albumItems"] isKindOfClass:[NSArray class]] ? m[@"albumItems"]
        : [m[@"photo"] isKindOfClass:[NSDictionary class]] ? @[m[@"photo"]] : @[];
    NSArray *items = RGArr(em[@"swappable"]);
    self.rgStripTitle.text = items.count ? RGL(@"Edit \u00b7 tap here to replace media") : RGL(@"Edit caption");
    [self updateSendLook];
}

- (void)startEdit:(NSDictionary *)m text:(NSString *)text {
    self.rgEditMedia = nil;   // (startEditMedia sets it after)
    self.rgSwapTarget = 0;
    if (![self.rgMode isEqualToString:@"edit"]) { self.rgTextBeforeEdit = self.rgInput.text; self.rgFormatBeforeEdit = [self.rgInput entities]; }
    self.rgModeId = [m[@"id"] longLongValue];
    self.rgStripTitle.text = RGL(@"Edit message");
    self.rgStripText.text = [self lineOf:m];
    self.rgMode = @"edit";
    [self.rgInput setText:text ?: @"" entities:RGArrOrNil(m[@"_entities"])];
    [self showStrip];
    [self.rgInput becomeFirstResponder];
}

@end
