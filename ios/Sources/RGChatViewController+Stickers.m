#import "RGChatViewController+Private.h"
#import "RGJSON.h"

// the sticker panel (1.1.17).
@implementation RGChatViewController (Stickers)

#pragma mark - stickers and GIFs (1.1.17, the website's 1.1.0-1.1.2)

- (void)smileyTapped {
    if (self.rgStickersOpen) {
        // Back to the keyboard.
        [self.rgInput becomeFirstResponder];
        return;
    }
    // (One panel for all chats: it opens with what it showed last.)
    RGStickerPanel *panel = [RGStickerPanel shared];
    panel.chatId = self.rgChatId;
    __weak RGChatViewController *weakSelf = self;
    // (1.20.1: the panel opens while editing / forwarding too, for emoji;
    // stickers and GIFs still can't be sent then.)
    panel.onSend = ^(NSDictionary *fields) {
        RGChatViewController *me = weakSelf;
        if ([me.rgMode isEqualToString:@"edit"] || [me.rgMode isEqualToString:@"forward"]) {
            [me tell:RGL(@"Stickers can't be sent while editing or forwarding.")];
            return;
        }
        [me sendPicked:fields];
    };
    // (1.20.1) The Emoji tab: put in the box at the caret.
    panel.onEmoji = ^(NSDictionary *item) {
        RGChatViewController *me = weakSelf;
        if (!me) return;
        NSString *custom = RGStrOrNil(item[@"id"]);
        NSString *text = custom ? (RGStr(item[@"emoji"]).length ? RGStr(item[@"emoji"]) : @"\u2B50") : RGStr(item[@"e"]);
        [me.rgInput insertEmoji:text custom:custom ? item : nil];
        [me updateSendLook];
    };
    panel.onSearching = ^(BOOL searching) {
        RGChatViewController *me = weakSelf;
        if (!me || !me.rgStickersOpen) return;
        [UIView animateWithDuration:0.25 animations:^{ [me layoutForKeyboard]; }];
        [me scrollToBottom:NO];
    };
    self.rgStickers = panel;
    BOOL atBottom = [self isAtBottom];
    self.rgStickersOpen = YES;
    self.rgSmiley.selected = YES;
    [self.view addSubview:self.rgStickers];
    [self.rgStickers opened];
    if (self.rgInput.isFirstResponder) {
        // The keyboard goes, the panel takes its place (keyboardMoves:
        // lays it out).
        [self.rgInput resignFirstResponder];
    } else {
        CGRect f = self.rgStickers.frame;
        f.origin.y = self.view.bounds.size.height;
        self.rgStickers.frame = f;
        [UIView animateWithDuration:0.25 animations:^{
            [self layoutForKeyboard];
            if (atBottom) [self scrollToBottom:NO];
        }];
    }
}

- (void)closeStickers:(BOOL)animated {
    if (!self.rgStickersOpen) return;
    [self.rgStickers endSearch];
    self.rgStickersOpen = NO;
    self.rgSmiley.selected = NO;
    RGStickerPanel *panel = self.rgStickers;
    [panel closed];
    void (^moves)(void) = ^{
        CGRect f = panel.frame;
        f.origin.y = self.view.bounds.size.height;
        panel.frame = f;
        [self layoutForKeyboard];
    };
    if (!animated) { moves(); [panel removeFromSuperview]; return; }
    [UIView animateWithDuration:0.25 animations:moves completion:^(BOOL done) {
        if (!self.rgStickersOpen) [panel removeFromSuperview];
    }];
}

// Sends what the panel or a pack picked (fields: sticker / gif / inline),
// answered like /send.
// A sticker or GIF (1.3.0: queued like a message). _item: the panel's
// item, so it shows as itself while it waits.
- (void)sendPicked:(NSDictionary *)picked {
    NSMutableDictionary *fields = [picked mutableCopy];
    NSDictionary *shown = RGDict(fields[@"_item"]);
    [fields removeObjectForKey:@"_item"];
    NSMutableDictionary *item = [@{ @"chat": @(self.rgChatId), @"thread": self.rgThread ?: @"", @"path": @"/sticker", @"fields": fields } mutableCopy];
    CGFloat w = [shown[@"w"] floatValue], h = [shown[@"h"] floatValue];
    if (w < 1 || h < 1) w = h = 512;
    if ([shown[@"kind"] isEqual:@"gif"] && [shown[@"preview"] length]) {
        CGFloat scale = MIN(1, 230 / w);
        item[@"show"] = @{ @"photo": @{ @"w": @(roundf(w * scale)), @"h": @(roundf(h * scale)), @"src": shown[@"preview"],
            @"full": shown[@"preview"], @"cached": @YES, @"label": @"GIF" } };
    } else if ([shown[@"src"] length]) {
        CGFloat scale = MIN(150 / w, 150 / h);
        item[@"show"] = @{ @"sticker": @{ @"w": @(roundf(w * scale)), @"h": @(roundf(h * scale)), @"still": shown[@"src"],
            @"anim": @"", @"emoji": shown[@"emoji"] ?: @"" } };
    }
    [self queueItem:item];
}

@end
