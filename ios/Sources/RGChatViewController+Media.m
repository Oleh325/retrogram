#import "RGChatViewController+Private.h"
#import "RGAlert.h"
#import "RGJSON.h"

// videos, files, voice, saving (0.8.1).
@implementation RGChatViewController (Media)

#pragma mark - videos, files, voice (0.8.1)

// iOS's preview (PDF, Office, iWork, pictures, text...), else the apps
// that can open it.
- (void)openDocument:(NSString *)file menu:(BOOL)menu {
    UIDocumentInteractionController *doc = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:file]];
    doc.delegate = self;
    self.rgDoc = doc;
    if (!menu && [doc presentPreviewAnimated:YES]) return;
    if ([doc presentOpenInMenuFromRect:self.view.bounds inView:self.view animated:YES]) return;
    self.rgDoc = nil;
    RGAlert(nil, RGL(@"No app on this phone can open this kind of file."));
}

// A voice or video message that played to its end: the next voice or
// video message in the chat plays (the website's nextVoice; 0.8.2: video
// messages too, both ways).
// The voice and video messages after the one playing, if it's one of ours.
- (NSArray *)playablesAfterCurrent {
    NSString *current = [RGMedia keyOf:[RGMedia shared].currentMedia];
    if (!current.length) return nil;
    NSMutableArray *next = nil;
    for (NSDictionary *m in self.rgMessages) {
        NSDictionary *media = RGDict(m[@"media"]);
        if (![media[@"kind"] isEqual:@"voice"] && ![media[@"kind"] isEqual:@"note"]) continue;
        if (next) [next addObject:media];
        else if ([[RGMedia keyOf:media] isEqualToString:current]) next = [NSMutableArray array];
    }
    return next;
}

// (1.16.1) One of ours started: the next voice / video message is
// fetched meanwhile, so it starts at once, also in the background (where
// there's no time to download between them).
- (void)audioStarted:(NSNotification *)note {
    NSDictionary *next = [[self playablesAfterCurrent] firstObject];
    if (next && ![[RGMedia shared] fileFor:next] && ![[RGMedia shared] isLoading:next]) [[RGMedia shared] load:next byHand:NO];
}

- (void)audioFinished:(NSNotification *)note {
    BOOL after = NO;
    long long endedId = 0;
    for (NSDictionary *m in self.rgMessages) {
        NSDictionary *media = RGDict(m[@"media"]);
        if (![media[@"kind"] isEqual:@"voice"] && ![media[@"kind"] isEqual:@"note"]) continue;
        if (after) {
            [[RGMedia shared] play:media];
            // (1.8.0) The list follows video messages: the one that ended
            // was on screen, so the next one comes into view.
            if ([media[@"kind"] isEqual:@"note"] && [self rowOnScreen:endedId]) {
                NSInteger row = [self rowOf:[m[@"id"] longLongValue]];
                if (row != NSNotFound && ![self isMoving])
                    [self.rgTable scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
            }
            return;
        }
        if ([[RGMedia keyOf:media] isEqualToString:note.object]) { after = YES; endedId = [m[@"id"] longLongValue]; }
    }
}

// Is this message's row (at least partly) on screen?
- (BOOL)rowOnScreen:(long long)messageId {
    NSInteger row = messageId ? [self rowOf:messageId] : NSNotFound;
    if (row == NSNotFound) return NO;
    for (NSIndexPath *p in [self.rgTable indexPathsForVisibleRows]) if (p.row == row) return YES;
    return NO;
}

#pragma mark - Save to the Camera Roll (0.8.1)

// (1.10.6: the saving itself is RGSaver's, shared with the media list.)
- (NSArray *)saveItems:(NSDictionary *)m { return [RGSaver itemsOf:m]; }
- (NSString *)saveTitle:(NSArray *)items { return [RGSaver titleFor:items]; }
- (void)saveAll:(NSArray *)items { [RGSaver save:items]; }

- (void)saved:(NSError *)error what:(NSString *)what {
    [[[UIAlertView alloc] initWithTitle:nil message:error ? [NSString stringWithFormat:RGL(@"Couldn't save the photo: %@"), error.localizedDescription]
        : RGL(@"The photo is in your Camera Roll.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
}

- (void)image:(UIImage *)image didFinishSavingWithError:(NSError *)error contextInfo:(void *)info { [self saved:error what:@"photo"]; }

// The photo viewer's hold menu (the website's 0.8.1): Save Image, Go to
// Message, and Reply / Delete when Telegram allows them.
- (void)viewer:(RGPhotoViewer *)viewer held:(NSDictionary *)item image:(UIImage *)image {
    long long mid = [item[@"id"] longLongValue];
    if (!mid) return;
    self.rgViewerItem = item;
    self.rgViewerImage = image;
    self.rgViewerProps = nil;
    [[RGAPI shared] get:[self path:[NSString stringWithFormat:@"/msg/%lld", mid]] done:^(NSInteger status, id json, NSString *error) {
        if (self.rgViewerItem != item || !viewer.view.window) return;
        NSDictionary *p = [json isKindOfClass:[NSDictionary class]] ? json : @{};
        self.rgViewerProps = p;
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kViewerSheet;
        if (image) [sheet addButtonWithTitle:RGL(@"Save Image")];
        [sheet addButtonWithTitle:RGL(@"Go to Message")];
        if ([p[@"reply"] boolValue] && !self.rgInput.hidden) [sheet addButtonWithTitle:RGL(@"Reply")];
        if ([p[@"deleteForMe"] boolValue] || [p[@"deleteForAll"] boolValue]) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete")];
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:viewer.view];
    }];
}

- (void)viewerSheet:(UIActionSheet *)sheet clicked:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    long long mid = [self.rgViewerItem[@"id"] longLongValue];
    RGPhotoViewer *viewer = self.rgViewer;
    if (sheet.tag == kViewerDeleteSheet) {
        NSDictionary *fields = @{ @"ids": [NSString stringWithFormat:@"%lld", mid], @"revoke": [title isEqualToString:RGL(@"Delete for everyone")] ? @"1" : @"0" };
        [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
            if (status >= 300 || status == 0) {
                RGAlert(nil, error ?: RGL(@"Couldn't delete it."));
                return;
            }
            [viewer close];
            [self load:YES];
        }];
        return;
    }
    if ([title isEqualToString:RGL(@"Save Image")] && self.rgViewerImage) {
        // (1.13.1: into the Telegram album too; 1.21.2: the file as it came,
        // a picture sent as a file the original)
        NSDictionary *it = self.rgViewerItem;
        [RGSaver save:@[RGDict(it[@"imageFile"]) ? @{ @"imageFile": it[@"imageFile"] }
            : RGStr(it[@"full"]).length ? @{ @"full": it[@"full"] } : @{ @"image": self.rgViewerImage }]];
    } else if ([title isEqualToString:RGL(@"Go to Message")]) {
        [self dismissViewControllerAnimated:YES completion:^{ [self jumpTo:mid animated:YES]; }];
    } else if ([title isEqualToString:RGL(@"Reply")]) {
        NSDictionary *m = nil;
        for (NSDictionary *one in self.rgMessages) if ([one[@"id"] longLongValue] == mid) m = one;
        if (!m) m = @{ @"id": @(mid), @"photo": @{}, @"sender": @"" };
        [self dismissViewControllerAnimated:YES completion:^{ [self startReply:m]; }];
    } else if ([title isEqualToString:RGL(@"Delete")]) {
        NSDictionary *p = self.rgViewerProps;
        UIActionSheet *next = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        next.tag = kViewerDeleteSheet;
        if ([p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = [next addButtonWithTitle:RGL(@"Delete for everyone")];
        if ([p[@"deleteForMe"] boolValue]) {
            NSInteger i = [next addButtonWithTitle:RGL(@"Delete for me")];
            if (![p[@"deleteForAll"] boolValue]) next.destructiveButtonIndex = i;
        }
        next.cancelButtonIndex = [next addButtonWithTitle:RGL(@"Cancel")];
        dispatch_async(dispatch_get_main_queue(), ^{ if (viewer.view.window) [next showInView:viewer.view]; });
    }
}

@end
