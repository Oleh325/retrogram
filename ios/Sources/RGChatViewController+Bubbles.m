#import "RGChatViewController+Private.h"
#import "RGPerf.h"
#import "RGJSON.h"

// info, senders and reactions from the bubbles (0.9.8).
@implementation RGChatViewController (Bubbles)

#pragma mark - info, senders, reactions (0.9.8)

- (void)openInfo {
    NSMutableDictionary *chat = [@{ @"id": @(self.rgChatId), @"title": self.rgTitleLabel.text ?: self.rgTitleText ?: @"",
        @"color": @(self.rgColor), @"saved": @(self.rgSaved) } mutableCopy];
    if (self.rgPhotoURL) chat[@"photo"] = self.rgPhotoURL;
    [self.rgInput resignFirstResponder];
    [self.navigationController pushViewController:[[RGInfoViewController alloc] initWithChat:chat] animated:YES];
}

- (void)serviceTapped:(UITapGestureRecognizer *)tap {
    // (1.10.7: this tap won over the select one, so in Select it picks.)
    if (self.rgSelecting) { [self selectTapped:tap]; return; }
    if (self.rgPeek) return;
    CGPoint p = [tap locationInView:self.rgTable];
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:p];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return;
    NSDictionary *row = self.rgRows[path.row];
    if (![row[@"kind"] isEqual:@"service"]) return;
    CGRect cell = [self.rgTable rectForRowAtIndexPath:path];
    // 1.18.0: the new group photo's circle opens the chat's photos.
    if (row[@"photoFrame"] && CGRectContainsPoint(CGRectInset([row[@"photoFrame"] CGRectValue], -6, -6), CGPointMake(p.x - cell.origin.x, p.y - cell.origin.y))) {
        [self.rgInput resignFirstResponder];
        NSString *src = [row[@"photo"][@"src"] isKindOfClass:[NSString class]] ? row[@"photo"][@"src"] : @"";
        [RGPhotoViewer showPhotosOfChat:self.rgChatId fallback:src.length ? @{ @"full": src, @"src": src } : nil from:self];
        return;
    }
    if (!row[@"links"]) return;
    NSDictionary *link = [RGMessageCell serviceLinkIn:row at:CGPointMake(p.x - cell.origin.x, p.y - cell.origin.y)];
    if (!link) return;
    [self.rgInput resignFirstResponder];
    [RGInfoViewController openSender:@{ @"senderId": link[@"id"] ?: @0, @"senderChat": @([link[@"chat"] boolValue]) } from:self];
}

// Shown at once (ours replaces our other one, like Telegram without
// Premium), then sent; the next answer brings Telegram's counts.
// Reactions just set (1.4.4): message id -> { emoji, pic, on, at }. They're
// laid over every answer until the server's shows them (10 s at most): an
// answer that came while the reaction was still on its way took it off
// for a moment, and it came back with the next one.
// (1.14.1) The same emoji with or without U+FE0F (Telegram sends ❤ bare,
// a picker can have ❤️): compared exactly, ours never matched and stayed
// laid over beside Telegram's.
static BOOL sameEmoji(id a, id b) {
    if (![a isKindOfClass:[NSString class]] || ![b isKindOfClass:[NSString class]]) return NO;
    if ([a isEqualToString:b]) return YES;
    NSString *vs = @"️";
    return [[a stringByReplacingOccurrencesOfString:vs withString:@""] isEqualToString:[b stringByReplacingOccurrencesOfString:vs withString:@""]];
}

// Our face on a pill, as the server would give it (1.14.1): { id, name,
// photo, color } from the account's profile, or nil.
static NSDictionary *ourFace(void) {
    NSDictionary *me = [RGAccounts currentMe];
    if (![me[@"id"] longLongValue]) return nil;
    NSNumber *color = [me[@"color"] isKindOfClass:[NSNumber class]] && [me[@"color"] integerValue] >= 0 && [me[@"color"] integerValue] <= 6 ? me[@"color"] : @(-1);
    return @{ @"id": me[@"id"], @"chat": @NO, @"name": RGStr(me[@"name"]),
        @"photo": RGStr(me[@"photo"]), @"color": color };
}

// A pill changed by us (count and chosen already set): our face put in or
// taken out of its `who`, so it shows at once with ours, like Telegram's
// apps after their answer. faces: the message shows faces at all (it had
// them, or had no reactions). Faces only while they cover the count.
static void putOurFace(NSMutableDictionary *pill, BOOL on, BOOL faces) {
    NSMutableArray *who = [NSMutableArray array];
    NSDictionary *face = ourFace();
    long long myId = [face[@"id"] longLongValue];
    for (NSDictionary *w in (RGArr(pill[@"who"])))
        if (!([w[@"id"] longLongValue] == myId && ![w[@"chat"] boolValue])) [who addObject:w];
    if (on && face) [who insertObject:face atIndex:0];
    if (faces && face && who.count && (long)who.count >= [pill[@"count"] longValue]) pill[@"who"] = who;
    else [pill removeObjectForKey:@"who"];
}

// Does the message show faces on its pills (1.14.1)? Yes when one of them
// has them, or it has no reactions yet, and with the new total under 4
// (the server's rule; private chats always).
- (BOOL)facesFor:(NSDictionary *)message total:(long)total {
    // (Never in channels: they don't say who reacted.)
    if ([message[@"noFaces"] boolValue] || self.rgChannel) return NO;
    NSArray *pills = RGArr(message[@"reactions"]);
    BOOL any = !pills.count;
    for (NSDictionary *r in pills) if ([r[@"who"] isKindOfClass:[NSArray class]] && [r[@"who"] count]) any = YES;
    return any && (total < 4 || self.rgChatId > 0);
}

- (NSArray *)withPendingReactions:(NSArray *)messages {
    RGPERF("chat.pendingReactions");
    if (!self.rgPendingReactions.count) return messages;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    NSMutableDictionary *byMessage = [NSMutableDictionary dictionary];
    for (NSString *key in [self.rgPendingReactions allKeys]) {
        NSDictionary *p = self.rgPendingReactions[key];
        if (now - [p[@"at"] doubleValue] > 30) { [self.rgPendingReactions removeObjectForKey:key]; continue; }
        if (!byMessage[p[@"msg"]]) byMessage[p[@"msg"]] = [NSMutableArray array];
        [byMessage[p[@"msg"]] addObject:key];
    }
    NSMutableArray *out = nil;
    for (NSUInteger i = 0; i < messages.count; i++) {
        NSDictionary *m = messages[i];
        if (![m isKindOfClass:[NSDictionary class]] || ![m[@"id"] isKindOfClass:[NSNumber class]]) continue;
        NSArray *keys = byMessage[m[@"id"]];
        if (!keys) continue;
        NSArray *list = RGArr(m[@"reactions"]);
        BOOL changedAny = NO;
        for (NSString *key in keys) {
            NSDictionary *p = self.rgPendingReactions[key];
            BOOL on = [p[@"on"] boolValue];
            BOOL already = NO;
            for (NSDictionary *r in list) if (sameEmoji(r[@"emoji"], p[@"emoji"]) && [r[@"chosen"] boolValue]) already = YES;
            // (Kept for its 30 s even when an answer shows it: a later
            // answer can come without it again, Telegram's own echo of an
            // older state; 1.14.1: 10 s let it go too early.)
            long total = 0;
            for (NSDictionary *r in list) total += [r[@"count"] longValue];
            BOOL faces = [self facesFor:m total:total + (already == on ? 0 : on ? 1 : -1)];
            if (already == on) {
                // (Shown, but its faces may still lack ours: put it in.)
                NSMutableArray *next = [NSMutableArray array];
                BOOL fixed = NO;
                for (NSDictionary *r in list) {
                    NSMutableDictionary *c = [r mutableCopy];
                    if (sameEmoji(c[@"emoji"], p[@"emoji"]) && [c[@"who"] isKindOfClass:[NSArray class]]) {
                        putOurFace(c, on, faces);
                        if (![c isEqual:r]) fixed = YES;
                    }
                    [next addObject:c];
                }
                if (fixed) { list = next; changedAny = YES; }
                continue;
            }
            NSMutableArray *next = [NSMutableArray array];
            BOOL found = NO;
            for (NSDictionary *r in list) {
                NSMutableDictionary *c = [r mutableCopy];
                if (sameEmoji(c[@"emoji"], p[@"emoji"])) {
                    found = YES;
                    c[@"chosen"] = @(on);
                    c[@"count"] = @(MAX(0, [c[@"count"] longValue] + (on ? 1 : -1)));
                    if ([c[@"count"] longValue] <= 0) continue;
                    putOurFace(c, on, faces);   // (1.14.1: ours, not the count)
                }
                [next addObject:c];
            }
            if (!found && on) {
                NSMutableDictionary *c = [@{ @"emoji": p[@"emoji"], @"pic": p[@"pic"] ?: @"", @"count": @1, @"chosen": @YES } mutableCopy];
                putOurFace(c, YES, faces);
                [next addObject:c];
            }
            list = next;
            changedAny = YES;
        }
        if (!changedAny) continue;
        if (!out) out = [messages mutableCopy];
        NSMutableDictionary *changed = [m mutableCopy];
        changed[@"reactions"] = list;
        out[i] = changed;
    }
    return out ?: messages;
}

// A message as it is right after our tap (1.14.1: shared by the list and
// the post atop comments): ours set or taken back, the count moved, our
// face in or out.
- (NSDictionary *)message:(NSDictionary *)m reacting:(NSString *)emoji pic:(NSString *)pic on:(BOOL)on {
    NSMutableArray *list = [NSMutableArray array];
    NSArray *before = RGArr(m[@"reactions"]);
    // (1.14.1: the new total decides whether faces show, like the server.)
    long total = 0;
    BOOL found = NO;
    for (NSDictionary *r in before) {
        BOOL same = sameEmoji(r[@"emoji"], emoji);
        if (same) found = YES;
        total += [r[@"count"] longValue];
        if ([r[@"chosen"] boolValue] && (same ? !on : !rgPremium)) total--;
        if (same && on && ![r[@"chosen"] boolValue]) total++;
    }
    if (!found && on) total++;
    BOOL faces = [self facesFor:m total:total];
    for (NSDictionary *r in before) {
        NSMutableDictionary *c = [r mutableCopy];
        BOOL same = sameEmoji(c[@"emoji"], emoji);
        // (Without Premium one reaction each: a new one takes ours back.
        // With it, only this one changes, 1.4.4. 1.14.1: our face goes
        // in or out at once, no count in between.)
        if ([c[@"chosen"] boolValue] && (same ? !on : !rgPremium)) { c[@"chosen"] = @NO; c[@"count"] = @([c[@"count"] longValue] - 1); putOurFace(c, NO, faces); }
        if (same && on && ![r[@"chosen"] boolValue]) { c[@"chosen"] = @YES; c[@"count"] = @([c[@"count"] longValue] + 1); putOurFace(c, YES, faces); }
        if ([c[@"count"] longValue] > 0) [list addObject:c];
    }
    if (!found && on) {
        NSMutableDictionary *c = [@{ @"emoji": emoji, @"pic": pic ?: @"", @"count": @1, @"chosen": @YES } mutableCopy];
        putOurFace(c, YES, faces);
        [list addObject:c];
    }
    NSMutableDictionary *changed = [m mutableCopy];
    changed[@"reactions"] = list;
    return changed;
}

// The post atop comments with one item replaced (1.14.1).
- (void)setRootItem:(long long)messageId reactions:(NSArray *)reactions orMessage:(NSDictionary *)message {
    NSMutableArray *r = [self.rgRoot mutableCopy];
    for (NSUInteger i = 0; i < r.count; i++) {
        if ([r[i][@"id"] longLongValue] != messageId) continue;
        if (message) r[i] = message;
        else { NSMutableDictionary *c = [r[i] mutableCopy]; c[@"reactions"] = reactions; r[i] = c; }
    }
    self.rgRoot = r;
}

- (void)react:(NSDictionary *)reaction message:(long long)messageId on:(BOOL)on {
    NSString *emoji = reaction[@"emoji"];
    if (!self.rgPendingReactions) self.rgPendingReactions = [NSMutableDictionary dictionary];
    // (Premium can have several: each is laid over on its own.)
    NSString *pendingKey = [NSString stringWithFormat:@"%lld|%@", messageId, emoji ?: @""];
    self.rgPendingReactions[pendingKey] = @{ @"msg": @(messageId), @"emoji": emoji ?: @"", @"pic": reaction[@"pic"] ?: @"", @"on": @(on),
        @"at": @([NSDate timeIntervalSinceReferenceDate]) };
    // (1.14.1) The post atop comments: changed there, and the reaction goes
    // to the channel's post (reactChat / reactMsg), not the discussion
    // group's copy of it.
    NSDictionary *rootItem = nil;
    if ([self.rgRootIds containsObject:@(messageId)])
        for (NSDictionary *m in self.rgRoot) if ([m[@"id"] longLongValue] == messageId) rootItem = m;
    NSString *path = [self path:@"/react"];
    long long target = messageId;
    if (rootItem) {
        [self setRootItem:messageId reactions:nil orMessage:[self message:rootItem reacting:emoji pic:reaction[@"pic"] on:on]];
        [self showMessages:self.rgMessages];
        if ([rootItem[@"reactChat"] longLongValue] && [rootItem[@"reactMsg"] longLongValue]) {
            path = [NSString stringWithFormat:@"/api/v1/chat/%lld/react", [rootItem[@"reactChat"] longLongValue]];
            target = [rootItem[@"reactMsg"] longLongValue];
        }
    } else {
        NSMutableArray *messages = [self.rgMessages mutableCopy];
        for (NSUInteger i = 0; i < messages.count; i++) {
            if ([messages[i][@"id"] longLongValue] != messageId) continue;
            messages[i] = [self message:messages[i] reacting:emoji pic:reaction[@"pic"] on:on];
            [self showMessages:messages];
            break;
        }
    }
    [[RGAPI shared] post:path fields:@{ @"msg": @(target), @"emoji": emoji, @"on": on ? @"1" : @"0" }
        done:^(NSInteger status, id json, NSString *error) {
        NSMutableDictionary *p = [self.rgPendingReactions[pendingKey] mutableCopy];
        if (p && [p[@"on"] boolValue] == on) {
            if (status >= 300 || status == 0) [self.rgPendingReactions removeObjectForKey:pendingKey];
            else { p[@"sent"] = @YES; self.rgPendingReactions[pendingKey] = p; }
        }
        if (status >= 300 || status == 0) { [self tell:error ?: RGL(@"Couldn't react.")]; [self load:YES]; return; }
        if (!rootItem) [self recheck:messageId];
        // (1.4.4: the answer has the message's reactions as Telegram's
        // library has them now, ours with Premium included; ours still not
        // in them are laid over until an answer has them, or 30 s pass:
        // in topics Telegram can take a while.)
        NSArray *now = [json isKindOfClass:[NSDictionary class]] && [json[@"reactions"] isKindOfClass:[NSArray class]] ? json[@"reactions"] : nil;
        if (now) {
            // Our earlier ones this answer doesn't show were replaced (one
            // reaction without Premium): not laid over any more.
            for (NSString *key in [self.rgPendingReactions allKeys]) {
                NSDictionary *q = self.rgPendingReactions[key];
                if ([key isEqual:pendingKey] || [q[@"msg"] longLongValue] != messageId || ![q[@"sent"] boolValue]) continue;
                BOOL shown = NO;
                for (NSDictionary *r in now) if (sameEmoji(r[@"emoji"], q[@"emoji"]) && [r[@"chosen"] boolValue]) shown = YES;
                if (shown != [q[@"on"] boolValue]) [self.rgPendingReactions removeObjectForKey:key];
            }
            if (rootItem) {
                [self setRootItem:messageId reactions:now orMessage:nil];
                [self showMessages:self.rgMessages];
            } else {
                NSMutableArray *list = [self.rgMessages mutableCopy];
                for (NSUInteger i = 0; i < list.count; i++) {
                    if (![list[i] isKindOfClass:[NSDictionary class]] || [list[i][@"id"] longLongValue] != messageId) continue;
                    NSMutableDictionary *changed = [list[i] mutableCopy];
                    changed[@"reactions"] = now;
                    list[i] = changed;
                    [self showMessages:list];
                    break;
                }
            }
        }
        [self load:YES];
    }];
}

@end
