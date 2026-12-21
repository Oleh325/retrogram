#import "RGChatViewController+Private.h"
#import "RGAlert.h"
#import "RGJSON.h"

// links, join, mute and search in the chat (0.5.5, 1.4.0).
@implementation RGChatViewController (Search)

#pragma mark - search in the chat (1.4.0)

// The strip over the pinned banner (same place and look): query and
// "N of M" on the left, ▲ ▼ ✕ on the right.
- (UIImage *)chevron:(BOOL)up color:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    UIBezierPath *p = [UIBezierPath bezierPath];
    p.lineWidth = 2.4;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [p moveToPoint:CGPointMake(5.5, up ? 14.5 : 8)];
    [p addLineToPoint:CGPointMake(11, up ? 9 : 13.5)];
    [p addLineToPoint:CGPointMake(16.5, up ? 14.5 : 8)];
    [color setStroke];
    [p stroke];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (UIButton *)stripButton:(CGFloat)right action:(SEL)action {
    CGFloat w = self.view.bounds.size.width;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(w - right - 44, 0, 44, kPinnedHeight - 1);
    b.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [self.rgSearchStrip addSubview:b];
    return b;
}

- (void)buildSearchStrip:(UIView *)view {
    CGFloat w = view.bounds.size.width;
    UIView *strip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, kPinnedHeight)];
    strip.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    strip.backgroundColor = RGColor(0xfafafa, 0x1b2128);
    strip.hidden = YES;
    UIView *mark = [[UIView alloc] initWithFrame:CGRectMake(10, 6, 2, kPinnedHeight - 12)];
    mark.backgroundColor = [RGFormat hex:0x3a84cf];
    [strip addSubview:mark];
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, 4, w - 20 - 136, 16)];
    title.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    title.font = [UIFont boldSystemFontOfSize:13];
    title.textColor = [RGFormat hex:0x3a84cf];
    title.backgroundColor = [UIColor clearColor];
    [strip addSubview:title];
    UILabel *count = [[UILabel alloc] initWithFrame:CGRectMake(20, 20, w - 20 - 136, 16)];
    count.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    count.font = [UIFont systemFontOfSize:13];
    count.textColor = RGColor(0x333333, 0xe8eaed);
    count.backgroundColor = [UIColor clearColor];
    [strip addSubview:count];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, kPinnedHeight - 1, w, 1)];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.backgroundColor = RGColor(0xc7c7c7, 0x0b0f14);
    [strip addSubview:line];
    [view addSubview:strip];
    self.rgSearchStrip = strip;
    self.rgSearchTitle = title;
    self.rgSearchCount = count;

    UIColor *blue = RGColor(0x3a84cf, 0x6fb0f0), *off = RGColor(0xc3cbd3, 0x3a4450);
    self.rgSearchOlder = [self stripButton:88 action:@selector(searchOlder)];
    self.rgSearchNewer = [self stripButton:44 action:@selector(searchNewer)];
    [self.rgSearchOlder setImage:[self chevron:YES color:blue] forState:UIControlStateNormal];
    [self.rgSearchOlder setImage:[self chevron:YES color:off] forState:UIControlStateDisabled];
    [self.rgSearchNewer setImage:[self chevron:NO color:blue] forState:UIControlStateNormal];
    [self.rgSearchNewer setImage:[self chevron:NO color:off] forState:UIControlStateDisabled];
    self.rgSearchOlder.showsTouchWhenHighlighted = self.rgSearchNewer.showsTouchWhenHighlighted = YES;
    UIButton *close = [self stripButton:0 action:@selector(searchClose)];
    close.titleLabel.font = [UIFont systemFontOfSize:26];
    [close setTitle:@"\u00d7" forState:UIControlStateNormal];
    [close setTitleColor:RGColor(0x7d8c9b, 0x8b96a2) forState:UIControlStateNormal];
    [close setTitleColor:blue forState:UIControlStateHighlighted];
    [self showSearch];
}

- (NSInteger)searchIndex {
    return [self.rgSearchIds indexOfObject:@(self.rgSearchAt)];
}

- (void)showSearch {
    if (!self.rgSearchStrip) return;
    BOOL on = self.rgSearchQ.length > 0;
    if (on == self.rgSearchStrip.hidden) {
        self.rgSearchStrip.hidden = !on;
        [self layoutForKeyboard];
        [RGNowPlaying hostMoved];
    }
    if (!on) return;
    [self.rgSearchStrip.superview bringSubviewToFront:self.rgSearchStrip];
    NSInteger i = [self searchIndex];
    self.rgSearchTitle.text = self.rgSearchQ;
    self.rgSearchCount.text = i == NSNotFound
        ? RGPlural(self.rgSearchTotal, @"%ld match", @"%ld matches")
        : [NSString stringWithFormat:RGL(@"%ld of %ld"), (long)i + 1, (long)self.rgSearchTotal];
    self.rgSearchOlder.enabled = i != NSNotFound && (i + 1 < (NSInteger)self.rgSearchIds.count || self.rgSearchNext);
    self.rgSearchNewer.enabled = i != NSNotFound && i > 0;
}

- (void)searchGo:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)self.rgSearchIds.count) return;
    self.rgSearchAt = [self.rgSearchIds[i] longLongValue];
    [self showSearch];
    [self jumpTo:self.rgSearchAt];
}

- (void)searchOlder {
    NSInteger i = [self searchIndex];
    if (i == NSNotFound) return;
    if (i + 1 < (NSInteger)self.rgSearchIds.count) { [self searchGo:i + 1]; return; }
    if (!self.rgSearchNext || self.rgSearchLoading) return;
    // The next 50 matches first.
    self.rgSearchLoading = YES;
    NSString *q = [self.rgSearchQ stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSString *query = self.rgSearchQ;
    __weak RGChatViewController *me = self;
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/search?q=%@&after=%lld", q, self.rgSearchNext]] done:^(NSInteger status, id json, NSString *error) {
        if (!me || ![me.rgSearchQ isEqualToString:query]) return;
        me.rgSearchLoading = NO;
        if (![json isKindOfClass:[NSDictionary class]]) {
            RGAlert(nil, error ?: RGL(@"Couldn't load more matches."));
            return;
        }
        for (NSDictionary *r in RGArr(json[@"results"]))
            if ([r isKindOfClass:[NSDictionary class]] && r[@"id"] && ![me.rgSearchIds containsObject:r[@"id"]]) [me.rgSearchIds addObject:r[@"id"]];
        me.rgSearchNext = [json[@"next"] longLongValue];
        me.rgSearchTotal = MAX([json[@"total"] integerValue], (NSInteger)me.rgSearchIds.count);
        NSInteger at = [me searchIndex];
        if (at != NSNotFound && at + 1 < (NSInteger)me.rgSearchIds.count) [me searchGo:at + 1];
        else [me showSearch];
    }];
}

- (void)searchNewer {
    NSInteger i = [self searchIndex];
    if (i != NSNotFound && i > 0) [self searchGo:i - 1];
}

- (void)searchClose {
    self.rgSearchQ = nil;
    self.rgSearchIds = nil;
    [self showSearch];
}

// (1.17.0) View in Chat: the comments (or the group) the reply was made
// in, opened at it.
- (void)viewReply:(long long)messageId {
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/view/%lld", self.rgChatId, messageId] done:^(NSInteger status, id json, NSString *error) {
        NSDictionary *chat = [json isKindOfClass:[NSDictionary class]] ? json[@"chat"] : nil;
        long long at = [json isKindOfClass:[NSDictionary class]] ? [json[@"at"] longLongValue] : 0;
        if (![chat isKindOfClass:[NSDictionary class]]) {
            [self tell:error ?: RGL(@"Couldn't open it.")];
            return;
        }
        NSString *thread = [json[@"thread"] isKindOfClass:[NSString class]] && [json[@"thread"] length] ? json[@"thread"] : nil;
        RGChatViewController *vc = thread ? [[RGChatViewController alloc] initWithChat:chat thread:thread] : [[RGChatViewController alloc] initWithChat:chat];
        if (at) [vc openAt:at];
        [self.navigationController pushViewController:vc animated:YES];
    }];
}

// Asks the server which chat (a list row, maybe with msg), then opens it.
- (void)openChatAt:(NSString *)path {
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"id"] isKindOfClass:[NSNumber class]]) {
            RGAlert(nil, error ?: RGL(@"Couldn't open it."));
            return;
        }
        long long msg = [json[@"msg"] longLongValue];
        if ([json[@"id"] longLongValue] == self.rgChatId) {
            if (msg) [self jumpTo:msg];
            return;
        }
        if ([json[@"forum"] boolValue] && !msg) {
            [self.navigationController pushViewController:[RGChatViewController screenFor:json] animated:YES];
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
                RGAlert(RGL(@"Couldn't join"), error ?: RGL(@"Try again."));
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
            RGAlert(nil, error ?: RGL(@"Try again."));
            return;
        }
        self.rgMuted = mute;
        [self.rgBarButton setTitle:mute ? RGL(@"Unmute") : RGL(@"Mute") forState:UIControlStateNormal];
    }];
}

@end
