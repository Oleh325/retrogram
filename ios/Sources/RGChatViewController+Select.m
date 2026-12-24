#import "RGChatViewController+Private.h"

// selecting messages (1.6.0).
@implementation RGChatViewController (Select)

#pragma mark - selecting messages (1.6.0)

// Select (the message menu): circles at the left, this message picked;
// taps pick and unpick (an album's photos one by one too), the bar under
// the list has Delete and Forward. Cancel (the header) ends it.
// Select's buttons (1.15.0): a bottom-bar button with its arrow (Reply's
// before the word, Forward's after it).
- (UIButton *)selectBarButton:(NSString *)title icon:(NSString *)icon right:(BOOL)right {
    return [RGFormat selectBarButton:title icon:icon right:right];
}

- (UIImage *)selectIcon:(NSString *)kind color:(UIColor *)color {
    return [RGFormat selectIcon:kind color:color];
}

- (void)startSelecting:(NSDictionary *)m {
    if (self.rgSelecting) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(openWaitingMenu) object:nil];
    self.rgMenuWaiting = nil;
    [self.rgInput resignFirstResponder];
    [self closeStickers:NO];
    [self showSuggestions:nil];
    self.rgSelecting = YES;
    self.rgSelected = [NSMutableOrderedSet orderedSet];
    NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : (m[@"id"] ? @[m[@"id"]] : @[]);
    for (id n in ids) [self.rgSelected addObject:@([n longLongValue])];
    self.rgSelectTap.enabled = YES;
    self.rgHeaderItem = self.navigationItem.rightBarButtonItem;
    // (1.15.0) The header: ✕ + "N Selected" on the left, Save / Delete
    // on the right (the chat's title hidden meanwhile).
    [self.navigationItem setHidesBackButton:YES animated:NO];
    self.navigationItem.titleView.hidden = YES;
    [self.navigationItem setLeftBarButtonItem:[[UIBarButtonItem alloc] initWithCustomView:self.rgSelectHead] animated:NO];
    [self.navigationItem setRightBarButtonItem:[[UIBarButtonItem alloc] initWithCustomView:self.rgSelectTools] animated:NO];
    self.rgBar.hidden = YES;
    self.rgSelectBar.hidden = NO;
    [self updateSelection:YES];
    [UIView animateWithDuration:0.2 animations:^{ [self layoutForKeyboard]; }];
}

// Holding a message starts selecting with it; while selecting, holding
// and sliding (1.6.1) selects every message slid over (or unselects, when
// the first one was selected), scrolling slowly near the list's edges.
- (void)messageHeld:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        if (self.rgSwipeCell) return;
        NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:[g locationInView:self.rgTable]];
        if (!path || path.row >= (NSInteger)self.rgRows.count) return;
        NSDictionary *row = self.rgRows[path.row];
        // (1.11.0) Over a reaction pill: who reacted, not Select.
        RGMessageCell *held = (RGMessageCell *)[self.rgTable cellForRowAtIndexPath:path];
        if (!self.rgSelecting && [held isKindOfClass:[RGMessageCell class]] && [held holdPillAt:[g locationInView:held]]) {
            g.enabled = NO; g.enabled = YES;   // (no drag-selecting after it)
            return;
        }
        NSArray *ids = [RGMessageCell selectableIds:row];
        if (!ids.count) return;
        // (1.15.0) Held on one photo of an album: that photo only (beside
        // it or on the caption: the whole message).
        long long tile = [held isKindOfClass:[RGMessageCell class]] ? [held tileMessageAt:[g locationInView:held]] : 0;
        self.rgDragTile = tile;
        if (tile) ids = @[@(tile)];
        if (!self.rgSelecting) {
            [self startSelecting:row[@"msg"]];
            if (tile) [self.rgSelected removeAllObjects];
            self.rgDragSelects = YES;
        } else {
            BOOL all = YES;
            for (id n in ids) if (![self.rgSelected containsObject:@([n longLongValue])]) all = NO;
            self.rgDragSelects = !all;
        }
        self.rgDragAnchor = path.row;
        self.rgDragBase = [self.rgSelected copy];
        self.rgDragPoint = [g locationInView:self.view];
        [self dragTo:path.row];
        return;
    }
    if (!self.rgSelecting || !self.rgDragBase) return;
    if (g.state == UIGestureRecognizerStateChanged) {
        self.rgDragPoint = [g locationInView:self.view];
        [self dragMoved];
        if (!self.rgDragTimer) {
            self.rgDragTimer = [NSTimer timerWithTimeInterval:1.0 / 30 target:self selector:@selector(dragScroll) userInfo:nil repeats:YES];
            [[NSRunLoop mainRunLoop] addTimer:self.rgDragTimer forMode:NSRunLoopCommonModes];
        }
        return;
    }
    // Lifted: done.
    [self.rgDragTimer invalidate];
    self.rgDragTimer = nil;
    self.rgDragBase = nil;
}

// The row under the finger (above the list: the top one shown, below:
// the bottom one).
- (void)dragMoved {
    CGPoint p = [self.view convertPoint:self.rgDragPoint toView:self.rgTable];
    CGRect shown = self.rgTable.bounds;
    p.y = MIN(MAX(p.y, CGRectGetMinY(shown) + 1), CGRectGetMaxY(shown) - 1);
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:p];
    if (path) [self dragTo:path.row];
}

// Everything between the first row and this one selected (or unselected),
// on top of what was selected before the slide; 100 at most.
- (void)dragTo:(NSInteger)rowIndex {
    NSInteger from = MIN(self.rgDragAnchor, rowIndex), to = MAX(self.rgDragAnchor, rowIndex);
    NSMutableOrderedSet *next = [self.rgDragBase mutableCopy] ?: [NSMutableOrderedSet orderedSet];
    for (NSInteger i = from; i <= to && i < (NSInteger)self.rgRows.count; i++) {
        // (1.15.0: the photo the hold began on, while the slide stays there.)
        NSArray *ids = from == to && i == self.rgDragAnchor && self.rgDragTile ? @[@(self.rgDragTile)] : [RGMessageCell selectableIds:self.rgRows[i]];
        for (id n in ids) {
            NSNumber *num = @([n longLongValue]);
            if (!self.rgDragSelects) { [next removeObject:num]; continue; }
            if ([next containsObject:num]) continue;
            if (next.count >= 100) break;
            [next addObject:num];
        }
    }
    if ([next isEqual:self.rgSelected]) return;
    self.rgSelected = next;
    [self updateSelection:NO];
}

// The finger near the list's top or bottom edge (or past it): the list
// scrolls that way, faster the closer, and the slide goes on selecting.
- (void)dragScroll {
    CGRect list = self.rgTable.frame;
    CGFloat y = self.rgDragPoint.y, edge = 50, speed = 0;
    if (y < CGRectGetMinY(list) + edge) speed = -MIN(edge, CGRectGetMinY(list) + edge - y) / edge * 12;
    else if (y > CGRectGetMaxY(list) - edge) speed = MIN(edge, y - (CGRectGetMaxY(list) - edge)) / edge * 12;
    if (!speed) return;
    CGFloat most = MAX(self.rgTable.contentSize.height - self.rgTable.bounds.size.height, 0);
    CGPoint o = self.rgTable.contentOffset;
    CGFloat ny = MIN(MAX(o.y + speed, 0), most);
    if (ny == o.y) return;
    self.rgTable.contentOffset = CGPointMake(o.x, ny);
    [self dragMoved];
}

- (void)endSelecting {
    if (!self.rgSelecting) return;
    self.rgSelectEndedAt = [NSDate timeIntervalSinceReferenceDate];
    [self.rgDragTimer invalidate];
    self.rgDragTimer = nil;
    self.rgDragBase = nil;
    self.rgSelecting = NO;
    [self.rgSelected removeAllObjects];
    self.rgSelectTap.enabled = NO;
    [self.navigationItem setRightBarButtonItem:self.rgHeaderItem animated:NO];
    self.rgHeaderItem = nil;
    [self.navigationItem setLeftBarButtonItem:nil animated:NO];
    [self.navigationItem setHidesBackButton:NO animated:NO];
    self.navigationItem.titleView.hidden = NO;
    self.rgBar.hidden = NO;
    self.rgSelectBar.hidden = YES;
    [self updateSelection:YES];
    [UIView animateWithDuration:0.2 animations:^{ [self layoutForKeyboard]; }];
}

- (void)updateSelection:(BOOL)animated {
    NSSet *picked = self.rgSelecting ? [NSSet setWithArray:self.rgSelected.array] : nil;
    for (UITableViewCell *cell in self.rgTable.visibleCells) {
        if ([cell isKindOfClass:[RGMessageCell class]]) [(RGMessageCell *)cell showSelecting:self.rgSelecting selected:picked animated:animated];
    }
    // (1.15.0) Each photo of an album counts: they're selected one by one.
    NSUInteger n = self.rgSelected.count;
    self.rgSelectTitle.text = !n ? RGL(@"Select messages") : RGPlural(n, @"%ld Selected", @"%ld Selected");
    self.rgSelectForward.enabled = self.rgSelectDeleteIcon.enabled = n > 0;
    // Save only when everything selected has photos / videos.
    BOOL save = [self selectedSaveItems].count > 0;
    self.rgSelectSaveIcon.hidden = !save;
    self.rgSelectReply.enabled = [self selectedReplyTarget] != nil;
}

// The message Reply would answer (1.15.0): what's selected is all of one
// row (a message, or photos of one album: one photo is replied to by
// itself, several by the album); nil otherwise, or where there's no box.
- (NSDictionary *)selectedReplyTarget {
    if (!self.rgSelecting || !self.rgSelected.count || self.rgInput.hidden) return nil;
    NSInteger row = NSNotFound;
    for (NSNumber *n in self.rgSelected) {
        NSInteger r = [self rowOf:[n longLongValue]];
        if (r == NSNotFound || (row != NSNotFound && r != row)) return nil;
        row = r;
    }
    NSDictionary *m = self.rgRows[row][@"msg"];
    if ([m[@"service"] isKindOfClass:[NSString class]] || [m[@"uid"] isKindOfClass:[NSString class]]) return nil;
    if (self.rgSelected.count == 1 && [m[@"albumItems"] count] > 1) {
        long long one = [self.rgSelected[0] longLongValue];
        for (NSDictionary *item in self.rgMessages) if ([item[@"id"] longLongValue] == one) return item;
    }
    return m;
}

- (void)selectReply {
    NSDictionary *m = [self selectedReplyTarget];
    if (!m) return;
    [self endSelecting];
    [self startReply:m];
}

// What Save would keep: every selected message's photos / videos, or
// nothing when any of them has none.
- (NSArray *)selectedSaveItems {
    if (!self.rgSelecting || !self.rgSelected.count) return nil;
    NSMutableDictionary *byId = [NSMutableDictionary dictionary];
    for (NSDictionary *m in self.rgMessages) if ([m isKindOfClass:[NSDictionary class]] && m[@"id"]) byId[@([m[@"id"] longLongValue])] = m;
    NSMutableArray *items = [NSMutableArray array];
    for (NSNumber *n in [self.rgSelected.array sortedArrayUsingSelector:@selector(compare:)]) {
        // (1.21.2: files, music and voice too, like Shared Media's Select)
        NSArray *one = byId[n] ? [RGSaver itemsWithFilesOf:byId[n]] : nil;
        if (!one.count) return nil;
        [items addObjectsFromArray:one];
    }
    return items;
}

- (void)selectSave {
    NSArray *items = [self selectedSaveItems];
    if (!items.count) return;
    [RGSaver save:items];
    [self endSelecting];
}

- (void)selectTapped:(UITapGestureRecognizer *)g {
    if (!self.rgSelecting) return;
    // (Two recognizers may both bring the same tap: once only.)
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.rgSelectTapAt < 0.2) return;
    self.rgSelectTapAt = now;
    CGPoint p = [g locationInView:self.rgTable];
    [self selectAt:p path:[self.rgTable indexPathForRowAtPoint:p]];
}

// A tap's row (and the album photo under p, when p is known) picked or
// unpicked.
- (void)selectAt:(CGPoint)p path:(NSIndexPath *)path {
    if (!path || path.row >= (NSInteger)self.rgRows.count) return;
    NSArray *ids = [RGMessageCell selectableIds:self.rgRows[path.row]];
    if (!ids.count) return;
    // A photo of an album: just that one (the circle at the left: all).
    UITableViewCell *cell = [self.rgTable cellForRowAtIndexPath:path];
    long long tile = !isnan(p.x) && [cell isKindOfClass:[RGMessageCell class]] ? [(RGMessageCell *)cell tileMessageAt:[self.rgTable convertPoint:p toView:cell]] : 0;
    NSMutableArray *picked = [NSMutableArray array];
    if (tile) [picked addObject:@(tile)];
    else for (id n in ids) [picked addObject:@([n longLongValue])];
    BOOL all = YES;
    for (NSNumber *n in picked) if (![self.rgSelected containsObject:n]) all = NO;
    if (all) {
        [self.rgSelected removeObjectsInArray:picked];
        // (1.12.0) The last one unticked: Select ends by itself.
        if (!self.rgSelected.count) { [self endSelecting]; return; }
    } else {
        NSMutableArray *add = [NSMutableArray array];
        for (NSNumber *n in picked) if (![self.rgSelected containsObject:n]) [add addObject:n];
        if (self.rgSelected.count + add.count > 100) { [self tell:RGL(@"You can select up to 100 messages.")]; return; }
        [self.rgSelected addObjectsFromArray:add];
    }
    [self updateSelection:NO];
}

// The picked ids, oldest first (Telegram forwards them in that order).
- (NSString *)selectedIds {
    NSArray *sorted = [self.rgSelected.array sortedArrayUsingSelector:@selector(compare:)];
    return [sorted componentsJoinedByString:@","];
}

// What Telegram allows with all of them (/props), then done.
- (void)selectionProps:(void (^)(NSDictionary *props))done {
    if (self.rgSelectBusy || !self.rgSelected.count) return;
    self.rgSelectBusy = YES;
    [[RGAPI shared] get:[self path:[@"/props?ids=" stringByAppendingString:[self selectedIds]]] done:^(NSInteger status, id json, NSString *error) {
        self.rgSelectBusy = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) { [self tell:error ?: RGL(@"Couldn't reach the server. Try again.")]; return; }
        if (self.rgSelecting) done(json);
    }];
}

- (void)selectForward {
    NSUInteger n = self.rgSelected.count;
    [self selectionProps:^(NSDictionary *p) {
        if (![p[@"forward"] boolValue]) { [self tell:n == 1 ? RGL(@"This message can't be forwarded.") : RGL(@"Some of these messages can't be forwarded.")]; return; }
        [self forwardIds:[self selectedIds] line:RGPlural(n, @"%ld message", @"%ld messages")];
    }];
}

- (void)selectDelete {
    NSUInteger n = self.rgSelected.count;
    [self selectionProps:^(NSDictionary *p) {
        BOOL all = [p[@"deleteForAll"] boolValue], me = [p[@"deleteForMe"] boolValue];
        if (!all && !me) { [self tell:n == 1 ? RGL(@"This message can't be deleted.") : RGL(@"Some of these messages can't be deleted.")]; return; }
        NSString *title = RGPlural(n, @"Delete %ld message?", @"Delete %ld messages?");
        UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
        sheet.tag = kSelectDeleteSheet;
        if (all) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete for everyone")];
        if (me) {
            NSInteger i = [sheet addButtonWithTitle:RGL(@"Delete for me")];
            if (!all) sheet.destructiveButtonIndex = i;
        }
        sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
        [sheet showInView:self.view];
    }];
}

- (void)deleteSelected:(BOOL)forAll {
    if (!self.rgSelecting || !self.rgSelected.count) return;
    NSString *ids = [self selectedIds];
    NSDictionary *fields = @{ @"ids": ids, @"revoke": forAll ? @"1" : @"0" };
    [[RGAPI shared] post:[self path:@"/delete"] fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (status >= 300 || status == 0) { [self tell:error ?: RGL(@"Couldn't delete them.")]; return; }
        [self endSelecting];
        [self dropDeleted:ids];
        [self load:YES];
    }];
}

@end
