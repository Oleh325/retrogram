#import "RGStickers.h"
#import "RGChatViewController+Private.h"
#import "RGAlert.h"
#import "RGJSON.h"

// the message menu and polls (0.4.1, 1.9.0).
// 1.20.1: a chat taking any custom emoji (anyCustom, with Premium): the
// account's custom emoji (the picker's packs, as kept) after the chat's
// list, for the reaction grid.
static NSArray *withAnyCustom(NSArray *got, NSDictionary *json) {
    if (!got || ![json[@"anyCustom"] boolValue]) return got;
    NSMutableArray *out = [got mutableCopy];
    NSMutableSet *have = [NSMutableSet set];
    for (NSDictionary *r in got) if ([r isKindOfClass:[NSDictionary class]] && RGStrOrNil(r[@"emoji"])) [have addObject:r[@"emoji"]];
    for (NSDictionary *item in [RGStickerPanel keptCustomEmoji]) {
        NSString *key = [@"custom:" stringByAppendingString:RGStr(item[@"id"])];
        if ([have containsObject:key]) continue;
        [have addObject:key];
        [out addObject:@{ @"emoji": key, @"custom": RGStr(item[@"id"]), @"pic": RGStr(item[@"pic"]) }];
        if (out.count >= 150) break;
    }
    return out;
}

@implementation RGChatViewController (Menu)

#pragma mark - the message menu (0.4.1)

- (NSString *)idsOf:(NSDictionary *)m {
    NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
    return [ids componentsJoinedByString:@","];
}

// A tap on a message (or beside it): Telegram says what may be done
// (/msg/:id), then an action sheet with just that (and Copy for text,
// which the app can do, unlike Safari 6).
#pragma mark - polls (1.9.0)

// 1.10.7: after we changed a message (a vote, an edit, a transcript, a
// bot button...), it and two messages on each side are asked for again
// (`/messages?ids=`) and replaced where they are: refreshes only cover the
// newest 100, so an older one stayed as it was. Again 1.5 s later, for
// what Telegram finishes a moment after answering.
- (void)recheck:(long long)mid {
    if (!mid) return;
    [self recheckNow:@(mid)];
    [self performSelector:@selector(recheckNow:) withObject:@(mid) afterDelay:1.5];
}

- (void)recheckNow:(NSNumber *)target {
    long long mid = [target longLongValue];
    NSArray *ms = self.rgMessages;
    NSUInteger at = NSNotFound;
    for (NSUInteger i = 0; i < ms.count; i++) {
        if ([ms[i] isKindOfClass:[NSDictionary class]] && [ms[i][@"id"] longLongValue] == mid) { at = i; break; }
    }
    NSMutableArray *ids = [NSMutableArray arrayWithObject:@(mid)];
    if (at != NSNotFound) {
        NSUInteger from = at >= 2 ? at - 2 : 0, to = MIN(ms.count, at + 3);
        for (NSUInteger i = from; i < to; i++) {
            long long other = [ms[i] isKindOfClass:[NSDictionary class]] ? [ms[i][@"id"] longLongValue] : 0;
            if (other && other != mid) [ids addObject:@(other)];
        }
    }
    [self refreshIds:ids];
}

// 1.22.3: the messages on screen, asked again when the list settles (at
// most every 20 s; at once after an answer said one is gone): a message
// deleted elsewhere (Telegram's servers told us, or TDLib learned it
// after this list came) goes from the screen.
- (void)checkShown:(BOOL)now {
    if (self.rgPeek || !self.view.window) return;
    NSTimeInterval t = [NSDate timeIntervalSinceReferenceDate];
    if (!now && t - self.rgShownCheckedAt < 20) return;
    NSMutableArray *ids = [NSMutableArray array];
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) {
        if (p.row >= (NSInteger)self.rgRows.count) continue;
        NSDictionary *m = self.rgRows[p.row][@"msg"];
        if (![m isKindOfClass:[NSDictionary class]] || m[@"uid"] || [m[@"state"] isEqual:@"sending"]) continue;
        NSArray *all = RGArr(m[@"ids"]).count ? RGArr(m[@"ids"]) : (m[@"id"] ? @[m[@"id"]] : @[]);
        for (id one in all) if ([one longLongValue] > 0 && ids.count < 60) [ids addObject:@([one longLongValue])];
    }
    if (!ids.count) return;
    self.rgShownCheckedAt = t;
    [self refreshIds:ids];
}

- (void)messageGone:(NSNotification *)note {
    NSString *path = RGStr(note.userInfo[@"path"]);
    NSString *mine = [NSString stringWithFormat:@"/api/v1/chat/%lld/", self.rgChatId];
    if (![path hasPrefix:mine]) return;
    [self checkShown:YES];
    [self load:YES];
}

// Asks for these messages again: changed ones are replaced, gone ones go.
- (void)refreshIds:(NSArray *)ids {
    NSString *path = [self path:[@"/messages?ids=" stringByAppendingString:[ids componentsJoinedByString:@","]]];
    __weak RGChatViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGChatViewController *me = weakSelf;
        if (!me || status != 200 || ![json isKindOfClass:[NSDictionary class]]) return;
        NSMutableDictionary *fresh = [NSMutableDictionary dictionary];
        for (NSDictionary *m in RGArr(json[@"messages"]))
            if ([m isKindOfClass:[NSDictionary class]] && [m[@"id"] longLongValue]) fresh[@([m[@"id"] longLongValue])] = m;
        NSSet *gone = [NSSet setWithArray:RGArr(json[@"gone"])];
        NSMutableArray *list = [NSMutableArray arrayWithCapacity:me.rgMessages.count];
        BOOL changed = NO;
        for (NSDictionary *m in me.rgMessages) {
            NSNumber *key = [m isKindOfClass:[NSDictionary class]] ? @([m[@"id"] longLongValue]) : nil;
            if (key && [gone containsObject:key]) { changed = YES; continue; }
            NSDictionary *now = key ? fresh[key] : nil;
            if (now && ![now isEqual:m]) { [list addObject:now]; changed = YES; }
            else [list addObject:m];
        }
        if (changed) [me showMessages:list];
    }];
}

// POST /api/v1/chat/:id/poll/:mid/<action>; the chat refreshes after it.
- (void)pollRequest:(long long)mid action:(NSString *)action fields:(NSDictionary *)fields failure:(NSString *)failure {
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/poll/%lld/%@", self.rgChatId, mid, action];
    __weak RGChatViewController *weakSelf = self;
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        if (status >= 300 || status == 0 || ![json isKindOfClass:[NSDictionary class]]) {
            [RGPollView voteFailed:mid];
            [me tell:error ?: failure];
        }
        [me load:YES];
        [me recheck:mid];
    }];
}

- (void)showPollResults:(NSDictionary *)m {
    NSDictionary *poll = RGDict(m[@"poll"]);
    if (!poll) return;
    RGPollVotersViewController *vc = [[RGPollVotersViewController alloc] initWithChat:self.rgChatId message:[m[@"id"] longLongValue] poll:poll];
    [self.navigationController pushViewController:vc animated:YES];
}

// 1.15.0: the paperclip's Location: the map, then sent like a message (a
// reply when one is set up); a live one goes on moving (RGLiveLocation).
- (void)newLocation {
    long long chatId = self.rgChatId;
    RGLocationViewController *picker = [[RGLocationViewController alloc] initSharing:[[RGLiveLocation shared] isSharingIn:chatId]];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    __weak RGChatViewController *weakSelf = self;
    __weak RGLocationViewController *weakPicker = picker;
    picker.onSend = ^(double lat, double lon, double accuracy, NSInteger live) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        NSMutableDictionary *fields = [@{ @"lat": [NSString stringWithFormat:@"%.6f", lat], @"lon": [NSString stringWithFormat:@"%.6f", lon],
            @"accuracy": @(lround(MAX(0, accuracy))), @"client_id": [[NSUUID UUID] UUIDString] } mutableCopy];
        if (live) fields[@"live"] = @(live);
        if ([me.rgMode isEqualToString:@"reply"]) fields[@"reply_to"] = @(me.rgModeId);
        weakPicker.view.userInteractionEnabled = NO;
        [[RGAPI shared] post:[me path:@"/location"] fields:fields done:^(NSInteger status, id json, NSString *error) {
            weakPicker.view.userInteractionEnabled = YES;
            if (status >= 300 || status == 0 || ![json isKindOfClass:[NSDictionary class]]) {
                RGAlert(nil, error ?: RGL(@"Couldn't send the location."));
                return;
            }
            NSArray *sent = RGArrOrNil(json[@"sent"]);
            if (live && sent.count) [[RGLiveLocation shared] start:chatId message:[sent[0] longLongValue] until:[[NSDate date] timeIntervalSince1970] + live];
            if ([me.rgMode isEqualToString:@"reply"]) [me cancelMode];
            [me dismissViewControllerAnimated:YES completion:nil];
            [me apply:json];
            [me scrollToBottom:YES];
        }];
    };
    picker.onStop = ^{
        RGChatViewController *me = weakSelf;
        [[RGLiveLocation shared] stopChat:chatId];
        // (Ours that were running show as ended at once.)
        for (NSDictionary *m in [me.rgMessages copy]) {
            NSDictionary *map = [m isKindOfClass:[NSDictionary class]] && [m[@"photo"] isKindOfClass:[NSDictionary class]] ? m[@"photo"][@"map"] : nil;
            if ([map isKindOfClass:[NSDictionary class]] && [map[@"mine"] boolValue]) [me showLiveEnded:[m[@"id"] longLongValue]];
        }
        [me dismissViewControllerAnimated:YES completion:nil];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [me load:YES]; });
    };
    [self.rgInput resignFirstResponder];
    [self presentViewController:nav animated:YES completion:nil];
}

// Our live location stopped (1.15.0): the message as Telegram will
// have it, a plain place (the server's answer follows).
- (void)showLiveEnded:(long long)messageId {
    NSMutableArray *list = [self.rgMessages mutableCopy];
    for (NSUInteger i = 0; i < list.count; i++) {
        NSDictionary *m = list[i];
        if (![m isKindOfClass:[NSDictionary class]] || [m[@"id"] longLongValue] != messageId) continue;
        NSMutableDictionary *photo = [m[@"photo"] mutableCopy];
        NSMutableDictionary *map = [photo[@"map"] mutableCopy];
        if (!map) return;
        for (NSString *k in @[@"live", @"mine", @"until", @"period", @"updated"]) [map removeObjectForKey:k];
        photo[@"map"] = map;
        photo[@"src"] = [photo[@"src"] stringByReplacingOccurrencesOfString:@"&live=1" withString:@""];
        NSMutableDictionary *changed = [m mutableCopy];
        changed[@"photo"] = photo;
        changed[@"text"] = @"";
        changed[@"entities"] = @[];
        changed[@"emoji"] = @[];
        list[i] = changed;
        [self showMessages:list];
        return;
    }
}

// A tap on a location's map (1.15.0): the place on a map (Open in Maps;
// our running live location can be stopped there).
- (void)openMap:(NSDictionary *)map message:(long long)messageId {
    [self.rgInput resignFirstResponder];
    RGMapViewController *viewer = [[RGMapViewController alloc] initWithPlace:map];
    if ([map[@"mine"] boolValue]) {
        long long chatId = self.rgChatId;
        __weak RGChatViewController *weakSelf = self;
        viewer.onStop = ^{
            [[RGLiveLocation shared] stop:chatId message:messageId];
            // (Shown as ended at once: a place with its pin, no live line.)
            [weakSelf showLiveEnded:messageId];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                RGChatViewController *me = weakSelf;
                [me recheck:messageId];
                [me load:YES];
            });
        };
    }
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:viewer] animated:YES completion:nil];
}

// The paperclip's Poll: the form, then sent like a message (a reply when
// one is set up).
- (void)newPoll {
    RGPollComposeViewController *form = [[RGPollComposeViewController alloc] initWithChannel:self.rgChannel];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:form];
    __weak RGChatViewController *weakSelf = self;
    __weak RGPollComposeViewController *weakForm = form;
    form.onSend = ^(NSDictionary *f) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        NSMutableDictionary *fields = [f mutableCopy];
        if ([me.rgMode isEqualToString:@"reply"]) fields[@"reply_to"] = @(me.rgModeId);
        fields[@"client_id"] = [[NSUUID UUID] UUIDString];
        weakForm.navigationItem.rightBarButtonItem.enabled = NO;
        [[RGAPI shared] post:[me path:@"/poll"] fields:fields done:^(NSInteger status, id json, NSString *error) {
            weakForm.navigationItem.rightBarButtonItem.enabled = YES;
            if (status >= 300 || status == 0 || ![json isKindOfClass:[NSDictionary class]]) {
                RGAlert(nil, error ?: RGL(@"Couldn't send the poll."));
                return;
            }
            if ([me.rgMode isEqualToString:@"reply"]) [me cancelMode];
            [me dismissViewControllerAnimated:YES completion:nil];
            [me apply:json];
            [me scrollToBottom:YES];
        }];
    };
    [self.rgInput resignFirstResponder];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)openMenu:(NSDictionary *)m {
    if (self.rgSelecting) return;   // (1.10.7: taps only pick then)
    // (1.15.0: the tap that unpicked the last one, ending Select, comes
    // here too: no menu for it.)
    if ([NSDate timeIntervalSinceReferenceDate] - self.rgSelectEndedAt < 0.8) return;
    if ([m[@"uid"] isKindOfClass:[NSString class]]) { [self openQueued:m[@"uid"]]; return; }
    long long mid = [m[@"id"] longLongValue];
    if (!mid || self.rgMenuLoading) return;   // (still sending)
    // 1.18.3: the message says what Telegram allows (`can`): the menu opens
    // at once, with the chat's kept reactions (else the usual ones, and the
    // chat's are fetched for next time).
    NSDictionary *quick = [self quickProps:m];
    if (quick) {
        BOOL reacts = ![m[@"service"] isKindOfClass:[NSString class]];
        long long chatId = self.rgChatId;
        NSArray *kept = reacts ? [RGCache reactions:chatId] : nil;
        [self showMenu:m props:quick reactions:reacts ? (kept ?: [RGTheme quickReactionChoices]) : @[] error:nil status:200];
        // (1.22.1: asked every time, kept for next time when it differs: a
        // kept list was never asked again, and a short one stayed short.)
        if (reacts) {
            long long reactId = [m[@"reactId"] longLongValue] ?: mid;
            [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/msg/%lld/reactions", chatId, reactId] done:^(NSInteger status, id json, NSString *error) {
                NSArray *got = withAnyCustom(RGArrOrNil(RGDict(json)[@"reactions"]), RGDict(json));
                if (got.count && ![got isEqual:kept]) [RGCache saveReactions:chatId list:got];
                if (got.count) [RGMessageMenu updateReactions:got];
            }];
        }
        return;
    }
    self.rgMenuLoading = YES;
    // What Telegram allows with it, and (0.9.8) the reactions it may get,
    // asked together; the menu opens when both have answered.
    __block NSDictionary *props = nil;
    __block NSArray *reactions = nil;
    __block NSString *propsError = nil;
    __block NSInteger propsStatus = 0;
    __block int left = 2;
    __block BOOL shown = NO;
    long long reactId = [m[@"reactId"] longLongValue] ?: mid;
    BOOL canReact = ![m[@"service"] isKindOfClass:[NSString class]];
    void (^show)(void) = ^{
        if (shown || !props) return;
        shown = YES;
        self.rgMenuLoading = NO;
        if (self.rgSelecting) return;   // (Select started meanwhile)
        // (1.12.0) The chat's list hasn't come in time (a busy forum): the
        // usual ones, rather than none; the answer is kept for next time.
        NSArray *list = reactions;
        if (!list.count && canReact) list = [RGTheme quickReactionChoices];
        [self showMenu:m props:props reactions:list error:propsError status:propsStatus];
    };
    void (^ready)(void) = ^{
        if (--left) return;
        show();
    };
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/msg/%lld", mid]] done:^(NSInteger status, id json, NSString *error) {
        props = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        propsError = error;
        propsStatus = status;
        ready();
        // (1.4.4: the reactions get 0.8 s more at most; the menu doesn't
        // wait on them: in topics they took up to half a minute.)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), show);
    }];
    if (!canReact) { ready(); return; }
    // 1.10.4: the chat's kept list at once; the server's answer replaces it
    // for next time when it differs.
    long long chatId = self.rgChatId;
    NSArray *kept = [RGCache reactions:chatId];
    if (kept) { reactions = kept; ready(); }
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/msg/%lld/reactions", chatId, reactId] done:^(NSInteger status, id json, NSString *error) {
        NSArray *got = [json isKindOfClass:[NSDictionary class]] && [json[@"reactions"] isKindOfClass:[NSArray class]] ? json[@"reactions"] : nil;
        got = withAnyCustom(got, RGDict(json));
        if (got.count && ![got isEqual:kept]) [RGCache saveReactions:chatId list:got];
        if (kept) { if (got.count) [RGMessageMenu updateReactions:got]; return; }
        reactions = got;
        if (shown && got.count) [RGMessageMenu updateReactions:got];   // (1.22.1: the menu didn't wait)
        ready();
    }];
}

// (1.18.3) /msg/:mid's answer made from the message's `can` (canFlags in
// api.js), or nil when the server has to be asked: no `can` (an older
// server, or not known yet), a caption or photo to edit (`M`), a sticker
// or GIF (whether it's a favorite / in My GIFs).
- (NSDictionary *)quickProps:(NSDictionary *)m {
    NSString *can = RGStrOrNil(m[@"can"]);
    if (!can || [can rangeOfString:@"M"].location != NSNotFound) return nil;
    if (RGDict(m[@"sticker"]) || [RGDict(m[@"photo"])[@"gif"] boolValue]) return nil;
    BOOL (^has)(NSString *) = ^BOOL(NSString *flag) { return [can rangeOfString:flag].location != NSNotFound; };
    BOOL pinned = [m[@"isPinned"] boolValue];
    NSMutableDictionary *p = [@{ @"reply": @(has(@"r")), @"replyElsewhere": @(has(@"x")), @"forward": @(has(@"f")),
        @"pin": @(has(@"p") && !pinned), @"unpin": @(has(@"p") && pinned), @"edit": @(has(@"e")),
        @"deleteForMe": @(has(@"d")), @"deleteForAll": @(has(@"D")), @"viewers": @(has(@"v")),
        @"text": has(@"e") ? RGStr(m[@"text"]) : @"" } mutableCopy];
    // (the message's entities as /msg/:mid's formatOf gives them: only what
    // the box can format; pre = code, a link only when not the text itself)
    NSString *text = RGStr(m[@"text"]);
    NSMutableArray *format = [NSMutableArray array];
    NSSet *kinds = [NSSet setWithObjects:@"bold", @"italic", @"underline", @"strike", @"spoiler", @"code", nil];
    for (NSDictionary *e in RGArr(m[@"entities"])) {
        if (![e isKindOfClass:[NSDictionary class]]) continue;
        NSString *t = RGStr(e[@"t"]);
        NSInteger o = [e[@"o"] integerValue], l = [e[@"l"] integerValue];
        if (l <= 0 || o < 0 || o + l > (NSInteger)text.length) continue;
        if ([kinds containsObject:t]) [format addObject:@{ @"t": t, @"o": @(o), @"l": @(l) }];
        else if ([t isEqualToString:@"pre"]) [format addObject:@{ @"t": @"code", @"o": @(o), @"l": @(l) }];
        else if ([t isEqualToString:@"url"] && RGStr(e[@"u"]).length && ![RGStr(e[@"u"]) isEqualToString:[text substringWithRange:NSMakeRange(o, l)]])
            [format addObject:@{ @"t": @"link", @"o": @(o), @"l": @(l), @"u": RGStr(e[@"u"]) }];
    }
    // (1.20.1: its custom emoji, so editing keeps them)
    for (NSArray *r in RGArr(m[@"emoji"])) {
        if (![r isKindOfClass:[NSArray class]] || r.count < 6 || !RGStrOrNil(r[4])) continue;
        NSInteger o = [r[0] integerValue], l = [r[1] integerValue];
        if (l <= 0 || o < 0 || o + l > (NSInteger)text.length) continue;
        [format addObject:@{ @"t": @"emoji", @"o": @(o), @"l": @(l), @"id": r[4], @"pic": RGStr(r[2]) }];
    }
    if (has(@"e")) p[@"entities"] = format;
    NSDictionary *poll = RGDict(m[@"poll"]);
    if (poll) p[@"poll"] = @{ @"retract": @([poll[@"canRetract"] boolValue]), @"stop": @(has(@"s")), @"quiz": @([poll[@"quiz"] boolValue]) };
    return p;
}

- (void)showMenu:(NSDictionary *)m props:(NSDictionary *)p reactions:(NSArray *)reactions error:(NSString *)error status:(NSInteger)status {
    NSMutableArray *actions = [NSMutableArray array];
    NSString *text = RGStr(m[@"text"]);
    if ([p[@"reply"] boolValue] && !self.rgInput.hidden) [actions addObject:RGL(@"Reply")];
    if (text.length) [actions addObject:RGL(@"Copy")];
    // 1.11.0: a reply quoting a piece.
    // (1.13.0: quoting is in the reply strip's options.)

    // 0.8.1: what's on the phone can be kept (an album's items: from the viewer)
    NSDictionary *media = RGDict(m[@"media"]);
    NSString *file = media ? [[RGMedia shared] fileFor:media] : nil;
    NSString *save = [self saveTitle:[self saveItems:m]];
    if (save) [actions addObject:save];
    if (file && ([media[@"kind"] isEqual:@"file"] || [media[@"kind"] isEqual:@"audio"])) [actions addObject:RGL(@"Open In...")];
    if ([p[@"forward"] boolValue]) [actions addObject:RGL(@"Forward")];
    if ([p[@"pin"] boolValue]) [actions addObject:RGL(@"Pin")];
    if ([p[@"unpin"] boolValue]) [actions addObject:RGL(@"Unpin")];
    if ([p[@"edit"] boolValue] || [p[@"editMedia"] isKindOfClass:[NSDictionary class]]) [actions addObject:RGL(@"Edit")];
    // 1.9.0: a poll's results (who voted), taking our vote back, stopping it.
    NSDictionary *pollProps = RGDict(p[@"poll"]);
    NSDictionary *pollData = RGDict(m[@"poll"]);
    if (pollData && [pollData[@"canVoters"] boolValue]) [actions addObject:[pollData[@"quiz"] boolValue] ? RGL(@"Quiz Results") : RGL(@"Poll Results")];
    if ([pollProps[@"retract"] boolValue]) [actions addObject:RGL(@"Retract Vote")];
    if ([pollProps[@"stop"] boolValue]) [actions addObject:[pollProps[@"quiz"] boolValue] ? RGL(@"Stop Quiz") : RGL(@"Stop Poll")];
    if ([p[@"viewers"] boolValue]) [actions addObject:RGL(@"Seen By")];   // (1.10.7)
    // (1.12.0: no Select here: holding a message starts it.)
    // 1.1.17: a sticker's favorite, a GIF's place in My GIFs.
    if ([p[@"sticker"] isKindOfClass:[NSDictionary class]])
        [actions addObject:[p[@"sticker"][@"fav"] boolValue] ? RGL(@"Remove from Favorites") : RGL(@"Add to Favorites")];
    if ([p[@"gif"] isKindOfClass:[NSDictionary class]])
        [actions addObject:[p[@"gif"][@"saved"] boolValue] ? RGL(@"Remove from My GIFs") : RGL(@"Add to My GIFs")];
    BOOL canDelete = [p[@"deleteForMe"] boolValue] || [p[@"deleteForAll"] boolValue];
    if (!actions.count && !canDelete && !reactions.count) {
        if (error && status != 404) [self tell:error];
        return;
    }
    // The message plus what the buttons need: Telegram's answer (for
    // Delete's second step) and the full text (Edit, Copy).
    NSMutableDictionary *keep = [m mutableCopy];
    keep[@"_props"] = p;
    keep[@"_text"] = [p[@"text"] isKindOfClass:[NSString class]] && [p[@"text"] length] ? p[@"text"] : text;
    if ([p[@"entities"] isKindOfClass:[NSArray class]]) keep[@"_entities"] = p[@"entities"];   // (1.6.0: editing keeps them)
    NSMutableSet *chosen = [NSMutableSet set];
    for (NSDictionary *r in (RGArr(m[@"reactions"])))
        if ([r[@"chosen"] boolValue] && r[@"emoji"]) [chosen addObject:r[@"emoji"]];
    long long reactId = [m[@"reactId"] longLongValue] ?: [m[@"id"] longLongValue];
    __weak RGChatViewController *weakSelf = self;
    [self.rgInput resignFirstResponder];
    [RGMessageMenu showIn:(self.navigationController.view ?: self.view) reactions:reactions chosen:chosen actions:actions destructive:canDelete ? RGL(@"Delete") : nil
        picked:^(NSString *action) { [weakSelf runMenu:action message:keep]; }
        reacted:^(NSDictionary *r) {
            if ([r[@"emoji"] isKindOfClass:[NSString class]]) [weakSelf react:r message:reactId on:![chosen containsObject:r[@"emoji"]]];
        }];
}

- (void)runMenu:(NSString *)title message:(NSDictionary *)m {
    if ([title isEqualToString:RGL(@"Delete")]) {
        // The second step, like the website's: for everyone and / or for me.
        NSDictionary *p = m[@"_props"];
        self.rgSheetMsg = m;
        self.rgDeleteSheet = YES;
        UIActionSheet *next = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        if ([p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = [next addButtonWithTitle:RGL(@"Delete for everyone")];
        if ([p[@"deleteForMe"] boolValue]) {
            NSInteger i = [next addButtonWithTitle:RGL(@"Delete for me")];
            if (![p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = i;
        }
        next.cancelButtonIndex = [next addButtonWithTitle:RGL(@"Cancel")];
        [next showInView:self.view];
        return;
    }
    if (([title isEqualToString:RGL(@"Quiz Results")] || [title isEqualToString:RGL(@"Poll Results")])) { [self showPollResults:m]; return; }
    if ([title isEqualToString:RGL(@"Retract Vote")]) {
        [self pollRequest:[m[@"id"] longLongValue] action:@"retract" fields:@{} failure:RGL(@"Couldn't take the vote back.")];
        return;
    }
    if (([title isEqualToString:RGL(@"Stop Quiz")] || [title isEqualToString:RGL(@"Stop Poll")])) {
        self.rgStopPoll = [m[@"id"] longLongValue];
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:RGL(@"Nobody can vote after it's stopped.") delegate:self cancelButtonTitle:RGL(@"Cancel")
            destructiveButtonTitle:title otherButtonTitles:nil];
        sheet.tag = kStopPollSheet;
        [sheet showInView:self.view];
        return;
    }
    if ([title isEqualToString:RGL(@"Who Reacted")]) {
        RGViewersViewController *vc = [[RGViewersViewController alloc] initReactorsInChat:self.rgChatId message:[m[@"id"] longLongValue]];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if ([title isEqualToString:RGL(@"Seen By")]) {
        RGViewersViewController *vc = [[RGViewersViewController alloc] initWithChat:self.rgChatId message:[m[@"id"] longLongValue]];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if ([title isEqualToString:RGL(@"Select")]) [self startSelecting:m];
    else if ([title isEqualToString:RGL(@"Reply")]) [self startReply:m];
    else if ([title isEqualToString:RGL(@"Copy")]) [UIPasteboard generalPasteboard].string = m[@"_text"] ?: m[@"text"];
    else if ([title isEqualToString:RGL(@"Edit")]) {
        NSDictionary *em = [m[@"_props"] isKindOfClass:[NSDictionary class]] && [m[@"_props"][@"editMedia"] isKindOfClass:[NSDictionary class]] ? m[@"_props"][@"editMedia"] : nil;
        if (em) [self startEditMedia:m info:em];
        else [self startEdit:m text:m[@"_text"]];
    }
    else if ([title isEqualToString:RGL(@"Pin")] || [title isEqualToString:RGL(@"Unpin")]) [self pin:m on:[title isEqualToString:RGL(@"Pin")]];
    else if ([title isEqualToString:RGL(@"Forward")]) [self forward:m];
    else if ([@[RGL(@"Add to Favorites"), RGL(@"Remove from Favorites"), RGL(@"Add to My GIFs"), RGL(@"Remove from My GIFs")] containsObject:title]) {
        BOOL fav = [title isEqualToString:RGL(@"Add to Favorites")] || [title isEqualToString:RGL(@"Remove from Favorites")];
        BOOL on = [title isEqualToString:RGL(@"Add to Favorites")] || [title isEqualToString:RGL(@"Add to My GIFs")];
        NSDictionary *fields = @{ @"chat": @(self.rgChatId), @"msg": m[@"id"] ?: @0, @"on": on ? @"1" : @"0" };
        [[RGAPI shared] post:fav ? @"/api/v1/stickers/favorite" : @"/api/v1/stickers/gif" fields:fields done:^(NSInteger status, id json, NSString *error) {
            if (error) [self tell:error];
        }];
    }
    else if ([title isEqualToString:[self saveTitle:[self saveItems:m]]]) [self saveAll:[self saveItems:m]];
    else if ([title isEqualToString:RGL(@"Open In...")]) {
        NSString *file = [[RGMedia shared] fileFor:m[@"media"]];
        if (file) [self openDocument:file menu:YES];
    }
}

- (void)deleteMessage:(NSDictionary *)m forAll:(BOOL)all {
    self.rgDeleteSheet = NO;
    NSString *ids = [self idsOf:m];
    NSDictionary *fields = @{ @"ids": ids, @"revoke": all ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            RGAlert(nil, error ?: RGL(@"Couldn't delete it."));
            return;
        }
        [self dropDeleted:ids];
        [self load:YES];
    }];
}

- (void)pin:(NSDictionary *)m on:(BOOL)on {
    NSDictionary *fields = @{ @"msg": m[@"id"], @"pin": on ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/pin"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) {
            RGAlert(nil, error ?: RGL(@"Couldn't pin it."));
            return;
        }
        [self load:YES];
        [self recheck:[m[@"id"] longLongValue]];
    }];
}

// Forward: pick a chat (only those we can post in), which then opens with
// the "Forward message" strip; sending (with or without a comment) forwards.
- (void)forward:(NSDictionary *)m {
    [self forwardIds:[self idsOf:m] line:[self lineOf:m]];
}

// ids: comma-separated, oldest first (1.6.0: also the selected ones).
- (void)forwardIds:(NSString *)ids line:(NSString *)line {
    [self.rgInput resignFirstResponder];
    RGForwardViewController *picker = [[RGForwardViewController alloc] init];
    long long from = self.rgChatId;
    UINavigationController *nav = self.navigationController;
    __weak UINavigationController *weakNav = nav;
    __weak RGChatViewController *weakSelf = self;
    picker.onPick = ^(NSDictionary *chat) {
        UINavigationController *n = weakNav;
        RGChatViewController *target = [[RGChatViewController alloc] initWithChat:chat];
        [target startForwardFrom:from ids:ids line:line];
        [n dismissViewControllerAnimated:YES completion:nil];
        // (1.22.1) The target chat over this one: Back comes back here, at
        // the message (it went to the chat list).
        [n setViewControllers:[RGChatViewController stack:n upTo:weakSelf keep:YES then:target] animated:YES];
    };
    UINavigationController *modal = [[UINavigationController alloc] initWithRootViewController:picker];
    [self presentViewController:modal animated:YES completion:nil];
}

// Deleted messages go from the list at once (1.6.0): a refresh only
// brings the newest ones again, so an older one stayed until reopening.
- (void)dropDeleted:(NSString *)ids {
    NSMutableSet *gone = [NSMutableSet set];
    for (NSString *v in [ids componentsSeparatedByString:@","]) if ([v longLongValue]) [gone addObject:@([v longLongValue])];
    NSMutableArray *left = [NSMutableArray array];
    for (NSDictionary *m in self.rgMessages) if (![gone containsObject:@([m[@"id"] longLongValue])]) [left addObject:m];
    if (left.count != self.rgMessages.count) [self showMessages:left];
}

@end
