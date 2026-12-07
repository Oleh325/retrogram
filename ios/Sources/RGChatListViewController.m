#import "RGChatListViewController.h"
#import "RGTheme.h"
#import "RGLoader.h"
#import "RGFormat.h"
#import "RGChatCell.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGChatViewController.h"
#import "RGSidebar.h"
#import "RGCache.h"

static const NSInteger kFirst = 50;    // chats shown at first
static const NSInteger kMore = 20;     // more per batch while scrolling
static const NSTimeInterval kPoll = 3; // seconds between refreshes

@interface RGChatListViewController ()
@property (nonatomic, strong) NSArray *rgChats;
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) NSInteger rgCount;
@property (nonatomic, assign) BOOL rgHasMore;
@property (nonatomic, assign) BOOL rgLoading;
@property (nonatomic, strong) NSTimer *rgTimer;
@property (nonatomic, strong) UILabel *rgStatus;
// search (0.5.5): chats by name, then messages in all chats
@property (nonatomic, strong) UISearchDisplayController *rgSearch;
@property (nonatomic, copy) NSString *rgQuery;
@property (nonatomic, strong) NSArray *rgFoundChats;
@property (nonatomic, strong) NSMutableArray *rgFoundMessages;
@property (nonatomic, copy) NSString *rgNext;            // offset of more message results
@property (nonatomic, assign) BOOL rgSearching;            // loading more results
@property (nonatomic, assign) NSInteger rgSearchState;      // 0 idle, 1 searching, 2 done, 3 failed
@property (nonatomic, copy) NSString *rgSearchError;
@property (nonatomic, assign) NSInteger rgSearchSeq;        // drops answers to older searches
@property (nonatomic, assign) BOOL rgPreloading;
@property (nonatomic, strong) NSDictionary *rgPendingList;   // came while the list moved (0.5.7)
@property (nonatomic, assign) BOOL rgScrolling;              // moved within the last 150 ms
@property (nonatomic, strong) RGLoader *rgPull;              // pull to refresh (0.6.2)
@property (nonatomic, assign) BOOL rgPullLoading;
@property (nonatomic, strong) NSMutableDictionary *rgPreloadTried;   // chat id -> newest id asked for
@property (nonatomic, assign) NSTimeInterval rgPreloadedAt;
@end

// Results: a status row (Searching... / No results / an error), chats,
// messages, then a "Loading more..." row.
enum { kStatusSection, kChatsSection, kMessagesSection, kMoreSection };

@implementation RGChatListViewController


- (id)init {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = @"Chats";
        _rgChats = @[];
        _rgCount = kFirst;
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 72;
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    // The menu (0.5.5): profile, versions, Log Out.
    // (A plain picture, no button background, like the website's ☰.)
    UIButton *menu = [UIButton buttonWithType:UIButtonTypeCustom];
    menu.frame = CGRectMake(0, 0, 36, 30);
    menu.showsTouchWhenHighlighted = YES;
    [menu setImage:[RGSidebar burgerImage] forState:UIControlStateNormal];
    [menu addTarget:self action:@selector(openMenu) forControlEvents:UIControlEventTouchUpInside];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:menu];

    // Search over the list (0.5.5), the iOS 6 way: the bar scrolls with
    // the list, and results show in the search controller's own table.
    UISearchBar *bar = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    bar.placeholder = @"Search";
    bar.tintColor = [RGTheme dark] ? RGColor(0, 0x2a333d) : [UIColor colorWithRed:0.75 green:0.79 blue:0.84 alpha:1];
    bar.autocorrectionType = UITextAutocorrectionTypeNo;
    if ([RGTheme dark]) [self darkSearchBar:bar];
    [bar setImage:[self magnifier] forSearchBarIcon:UISearchBarIconSearch state:UIControlStateNormal];
    self.tableView.tableHeaderView = bar;
    UISearchDisplayController *search = [[UISearchDisplayController alloc] initWithSearchBar:bar contentsController:self];
    search.delegate = self;
    search.searchResultsDataSource = self;
    search.searchResultsDelegate = self;
    self.rgSearch = search;
    self.rgFoundChats = @[];
    self.rgFoundMessages = [NSMutableArray array];
    // Pull to refresh with the app's loader (0.6.2), not iOS 6's stretching
    // drop: it shows above the list as it's pulled, and turns while loading.
    RGLoader *pull = [[RGLoader alloc] initWithSide:36];
    pull.rgState = RGLoaderBusy;
    pull.center = CGPointMake(160, -32);
    pull.alpha = 0;
    pull.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.tableView addSubview:pull];
    self.rgPull = pull;

    self.rgStatus = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    self.rgStatus.textAlignment = NSTextAlignmentCenter;
    self.rgStatus.textColor = [UIColor grayColor];
    self.rgStatus.backgroundColor = [UIColor clearColor];
    self.rgStatus.font = [UIFont systemFontOfSize:14];
    self.rgStatus.text = @"Loading chats...";
    self.tableView.tableFooterView = self.rgStatus;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh)
        name:UIApplicationWillEnterForegroundNotification object:nil];

    // The list as it was last time (0.5.5), at once and also offline; the
    // first load then replaces it.
    NSDictionary *kept = [RGCache chatList];
    if ([kept[@"chats"] isKindOfClass:[NSArray class]]) {
        self.rgChats = kept[@"chats"];
        self.rgHasMore = [kept[@"hasMore"] boolValue];
        self.rgStatus.text = @"";
    }
}

// The website's magnifier (.search-icon): a 2 pt ring, 12 across, and a
// handle, #8a939c, so it matches the browser's (iOS 6's is darker).
- (UIImage *)magnifier {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(15, 15), NO, 0);
    [[RGFormat hex:0x8a939c] setStroke];
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 10, 10)];
    ring.lineWidth = 2;
    [ring stroke];
    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:CGPointMake(9.6, 9.6)];
    [handle addLineToPoint:CGPointMake(13.5, 13.5)];
    handle.lineWidth = 2;
    handle.lineCapStyle = kCGLineCapRound;
    [handle stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The website's dark search bar (0.6.2): iOS 6 only tints the bar's
// gradient and keeps its field white, so both are drawn, and the field's
// text and keyboard made dark.
- (void)darkSearchBar:(UISearchBar *)bar {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(1, 44), YES, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat comps[] = { 0x2a / 255.0, 0x33 / 255.0, 0x3d / 255.0, 1, 0x1f / 255.0, 0x26 / 255.0, 0x2e / 255.0, 1 };
    CGGradientRef g = CGGradientCreateWithColorComponents(space, comps, NULL, 2);
    CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, 43), 0);
    CGGradientRelease(g);
    CGColorSpaceRelease(space);
    [RGColor(0, 0x0b0f14) setFill];
    UIRectFill(CGRectMake(0, 43, 1, 1));
    UIImage *back = [UIGraphicsGetImageFromCurrentImageContext() stretchableImageWithLeftCapWidth:0 topCapHeight:0];
    UIGraphicsEndImageContext();
    bar.backgroundImage = back;
    [bar setSearchFieldBackgroundImage:RGDarkFieldImage(30) forState:UIControlStateNormal];
    for (UIView *v in bar.subviews) {
        if (![v isKindOfClass:[UITextField class]]) continue;
        UITextField *field = (UITextField *)v;
        field.textColor = RGColor(0, 0xe8eaed);
        field.keyboardAppearance = UIKeyboardAppearanceAlert;
    }
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.tableView.delegate = nil; // (see RGChatViewController's dealloc)
    self.tableView.dataSource = nil;
    self.rgSearch.delegate = nil;
    self.rgSearch.searchResultsDataSource = nil;
    self.rgSearch.searchResultsDelegate = nil;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refresh];
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:kPoll target:self selector:@selector(poll) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.rgTimer invalidate];
    self.rgTimer = nil;
}

#pragma mark - loading

- (void)poll {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    // Not while the list is moving: a reload would interrupt the scroll.
    if (self.tableView.isDragging || self.tableView.isDecelerating) return;
    [self load:NO];
}

- (void)refresh {
    [self load:YES];
}

static const CGFloat kPullDistance = 64, kPullRoom = 60;

- (void)pulled {
    if (self.rgPullLoading) return;
    self.rgPullLoading = YES;
    UITableView *t = self.tableView;
    [UIView animateWithDuration:0.2 animations:^{
        UIEdgeInsets inset = t.contentInset;
        inset.top += kPullRoom;
        t.contentInset = inset;
        self.rgPull.alpha = 1;
    }];
    [self load:YES];
}

- (void)endPull {
    if (!self.rgPullLoading) return;
    self.rgPullLoading = NO;
    UITableView *t = self.tableView;
    [UIView animateWithDuration:0.25 animations:^{
        UIEdgeInsets inset = t.contentInset;
        inset.top -= kPullRoom;
        t.contentInset = inset;
        self.rgPull.alpha = 0;
    }];
}

// force: ask for the whole list even if the version didn't change.
- (void)load:(BOOL)force {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chats?n=%ld", (long)self.rgCount];
    if (!force && self.rgVersion) path = [path stringByAppendingFormat:@"&v=%@", self.rgVersion];
    NSInteger asked = self.rgCount;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgLoading = NO;
        [self endPull];
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate showLogin:nil];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgChats.count) self.rgStatus.text = error ?: @"Couldn't load the chats.";
            return;
        }
        if (asked != self.rgCount) {
            // More were asked for meanwhile: this answer is already short.
            [self load:YES];
            return;
        }
        if ([self isMoving]) { self.rgPendingList = json; return; }
        [self showList:json];
    }];
}

// Moving: moved within the last 150 ms, or coasting (see the chat's).
- (BOOL)isMoving {
    return self.rgScrolling || self.tableView.isDecelerating;
}

- (void)scrollQuiet {
    self.rgScrolling = NO;
    [self scrollStopped];
}

- (void)showPendingList {
    NSDictionary *json = self.rgPendingList;
    if (!json || [self isMoving]) return;
    self.rgPendingList = nil;
    [self showList:json];
}

- (void)showList:(NSDictionary *)json {
    NSArray *chats = json[@"chats"];
    [self swapChats:[chats isKindOfClass:[NSArray class]] ? chats : @[]];
    [RGCache saveChatList:@{ @"chats": self.rgChats, @"hasMore": @([json[@"hasMore"] boolValue]) }];
    self.rgVersion = [json[@"version"] description];
    self.rgHasMore = [json[@"hasMore"] boolValue];
    self.rgStatus.text = self.rgHasMore ? @"Loading chats..." : (self.rgChats.count ? @"" : @"No chats yet.");
    [self preload];
}

// The new list without reloading the table (0.5.7), so a scroll going on
// isn't interrupted: rows with the same chat at the same place stay (at
// the top and at the bottom), the part between is replaced with no
// animation, and kept rows whose chat changed are redrawn in place.
- (void)swapChats:(NSArray *)chats {
    UITableView *t = self.tableView;
    NSArray *old = self.rgChats;
    // (The table must hold exactly the old rows, or an update would throw.)
    if (!old.count || !chats.count || [t numberOfRowsInSection:0] != (NSInteger)old.count) {
        self.rgChats = chats;
        [t reloadData];
        return;
    }
    NSUInteger top = 0, bottom = 0, n = MIN(old.count, chats.count);
    while (top < n && [old[top][@"id"] isEqual:chats[top][@"id"]]) top++;
    while (bottom < n - top && [old[old.count - 1 - bottom][@"id"] isEqual:chats[chats.count - 1 - bottom][@"id"]]) bottom++;
    NSMutableArray *gone = [NSMutableArray array], *added = [NSMutableArray array];
    for (NSUInteger i = top; i < old.count - bottom; i++) [gone addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    for (NSUInteger i = top; i < chats.count - bottom; i++) [added addObject:[NSIndexPath indexPathForRow:i inSection:0]];
    if (gone.count || added.count) {
        [UIView setAnimationsEnabled:NO];
        [t beginUpdates];
        self.rgChats = chats;
        if (gone.count) [t deleteRowsAtIndexPaths:gone withRowAnimation:UITableViewRowAnimationNone];
        if (added.count) [t insertRowsAtIndexPaths:added withRowAnimation:UITableViewRowAnimationNone];
        [t endUpdates];
        [UIView setAnimationsEnabled:YES];
    } else {
        self.rgChats = chats;
    }
    // Kept rows on screen whose chat changed (a new message, a count).
    for (NSIndexPath *p in [t indexPathsForVisibleRows]) {
        NSUInteger i = p.row;
        if (i >= chats.count || (i >= top && i < chats.count - bottom)) continue;
        NSUInteger was = i < top ? i : old.count - (chats.count - i);
        if ([old[was] isEqual:chats[i]]) continue;
        RGChatCell *cell = (RGChatCell *)[t cellForRowAtIndexPath:p];
        if ([cell isKindOfClass:[RGChatCell class]]) [cell showChat:chats[i]];
    }
}


- (void)scrollViewDidEndDragging:(UIScrollView *)scrollView willDecelerate:(BOOL)decelerate {
    if (scrollView == self.tableView && !self.rgPullLoading &&
        -(scrollView.contentOffset.y + scrollView.contentInset.top) > kPullDistance) [self pulled];
    if (scrollView == self.tableView && !decelerate) [self scrollStopped];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scrollView {
    if (scrollView == self.tableView) [self scrollStopped];
}

- (void)scrollStopped {
    [self showPendingList];
    [self preload];   // (the chats now on screen)
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView != self.tableView) return;   // (the search results)
    if (!self.rgPullLoading) {
        CGFloat pulled = -(scrollView.contentOffset.y + scrollView.contentInset.top);
        self.rgPull.alpha = MAX(0, MIN(1, (pulled - 12) / (kPullDistance - 12)));
    }
    // Still for 150 ms (also with a finger resting on it): settled.
    self.rgScrolling = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self performSelector:@selector(scrollQuiet) withObject:nil afterDelay:0.15 inModes:@[NSRunLoopCommonModes]];
    // Near the end: ask for the next batch.
    CGFloat left = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if (self.rgHasMore && !self.rgLoading && left < 72 * 8 && self.rgCount <= (NSInteger)self.rgChats.count) {
        self.rgCount += kMore;
        [self load:YES];
    }
}

#pragma mark - table

- (BOOL)isResults:(UITableView *)tableView {
    return tableView == self.rgSearch.searchResultsTableView;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return [self isResults:tableView] ? 4 : 1;
}

- (BOOL)showStatus {
    if (!self.rgQuery.length) return NO;
    if (self.rgSearchState == 1 || self.rgSearchState == 3) return YES;
    return self.rgSearchState == 2 && !self.rgFoundChats.count && !self.rgFoundMessages.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (![self isResults:tableView]) return self.rgChats.count;
    if (!self.rgQuery.length) return 0;
    switch (section) {
        case kStatusSection: return [self showStatus] ? 1 : 0;
        case kChatsSection: return self.rgFoundChats.count;
        case kMessagesSection: return self.rgFoundMessages.count;
        default: return self.rgNext.length && self.rgFoundMessages.count ? 1 : 0;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (![self isResults:tableView]) return nil;
    if (section == kChatsSection) return self.rgFoundChats.count ? @"Chats" : nil;
    if (section == kMessagesSection) return self.rgFoundMessages.count ? @"Messages" : nil;
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isResults:tableView] && (indexPath.section == kStatusSection || indexPath.section == kMoreSection)) return 48;
    return 72;
}

- (NSDictionary *)chatAt:(NSIndexPath *)indexPath in:(UITableView *)tableView {
    if (![self isResults:tableView]) return self.rgChats[indexPath.row];
    if (indexPath.section == kChatsSection) return self.rgFoundChats[indexPath.row];
    if (indexPath.section == kMessagesSection) return self.rgFoundMessages[indexPath.row];
    return nil;
}

// A gray line with a spinner (while loading).
- (UITableViewCell *)statusCell:(UITableView *)tableView text:(NSString *)text spinning:(BOOL)spinning {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"status"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"status"];
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.textColor = [UIColor grayColor];
        cell.textLabel.backgroundColor = [UIColor clearColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        UIView *back = [[UIView alloc] init];
        back.backgroundColor = RGColor(0xffffff, 0x1b2128);
        cell.backgroundView = back;
        UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleGray];
        spin.tag = 7;
        spin.hidesWhenStopped = YES;
        [cell.contentView addSubview:spin];
    }
    cell.textLabel.text = text;
    UIActivityIndicatorView *spin = (UIActivityIndicatorView *)[cell.contentView viewWithTag:7];
    CGFloat textW = [text sizeWithFont:cell.textLabel.font].width;
    spin.center = CGPointMake(roundf(tableView.bounds.size.width / 2 - textW / 2 - 16), 24);
    if (spinning) [spin startAnimating]; else [spin stopAnimating];
    cell.selectionStyle = self.rgSearchState == 3 ? UITableViewCellSelectionStyleGray : UITableViewCellSelectionStyleNone;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isResults:tableView] && indexPath.section == kStatusSection) {
        if (self.rgSearchState == 1) return [self statusCell:tableView text:@"Searching..." spinning:YES];
        if (self.rgSearchState == 3) return [self statusCell:tableView text:self.rgSearchError ?: @"Search failed. Tap to try again." spinning:NO];
        return [self statusCell:tableView text:@"No results" spinning:NO];
    }
    if ([self isResults:tableView] && indexPath.section == kMoreSection) {
        [self searchMore];
        return [self statusCell:tableView text:@"Loading more..." spinning:YES];
    }
    RGChatCell *cell = [tableView dequeueReusableCellWithIdentifier:@"chat"];
    if (!cell) cell = [[RGChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
    [cell showChat:[self chatAt:indexPath in:tableView]];
    // Near the end of the message results: the next page.
    if ([self isResults:tableView] && indexPath.section == kMessagesSection && indexPath.row >= (NSInteger)self.rgFoundMessages.count - 5) [self searchMore];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ([self isResults:tableView] && indexPath.section == kStatusSection) {
        if (self.rgSearchState == 3) [self startSearch];   // try again
        return;
    }
    NSDictionary *chat = [self chatAt:indexPath in:tableView];
    if (!chat) return;
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat];
    // A message result opens the chat at it.
    if ([chat[@"msg"] longLongValue]) [vc openAt:[chat[@"msg"] longLongValue]];
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - preloading (0.5.6)

// The newest messages of the top chats and the pinned ones, before they're
// opened, so they open on them at once: the chats whose newest message
// isn't the one kept (RGCache), 10 a request, one request at a time, and
// no more often than every 10 s. Nothing is marked read.
- (void)preload {
    if (self.rgPreloading || [NSDate timeIntervalSinceReferenceDate] - self.rgPreloadedAt < 3) return;
    if (self.tableView.isDragging || self.tableView.isDecelerating) return;   // (asked again at the stop)
    // The chats on screen first, then the top 15 and the pinned ones.
    NSMutableArray *order = [NSMutableArray array];
    for (NSIndexPath *p in [self.tableView indexPathsForVisibleRows]) {
        if (p.row < (NSInteger)self.rgChats.count) [order addObject:self.rgChats[p.row]];
    }
    for (NSUInteger i = 0; i < self.rgChats.count; i++) {
        NSDictionary *c = self.rgChats[i];
        if (i < 15 || [c[@"pinned"] boolValue]) [order addObject:c];
    }
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *c in order) {
        if (ids.count >= 15) break;
        if ([ids containsObject:[c[@"id"] description]]) continue;
        long long last = [c[@"lastId"] longLongValue];
        NSString *key = [c[@"id"] description];
        // (Asked once per newest message: one the server can't give isn't
        // asked for again and again.)
        if (last && last != [RGCache newestId:[c[@"id"] longLongValue]] && ![self.rgPreloadTried[key] isEqual:c[@"lastId"]]) {
            [ids addObject:key];
            if (!self.rgPreloadTried) self.rgPreloadTried = [NSMutableDictionary dictionary];
            self.rgPreloadTried[key] = c[@"lastId"];
        }
    }
    if (!ids.count) return;
    self.rgPreloading = YES;
    self.rgPreloadedAt = [NSDate timeIntervalSinceReferenceDate];
    NSString *path = [@"/api/v1/preload?ids=" stringByAppendingString:[ids componentsJoinedByString:@","]];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgPreloading = NO;
        NSDictionary *chats = [json isKindOfClass:[NSDictionary class]] ? json[@"chats"] : nil;
        if (![chats isKindOfClass:[NSDictionary class]]) return;
        for (NSString *key in chats) {
            NSMutableDictionary *answer = [chats[key] isKindOfClass:[NSDictionary class]] ? [chats[key] mutableCopy] : nil;
            if (!answer) continue;
            [answer removeObjectForKey:@"version"];   // (opening loads it fully)
            [RGCache saveChat:[key longLongValue] answer:answer];
        }
        // More than 10 waiting: the next ones a moment later.
        self.rgPreloadedAt = 0;
        [self performSelector:@selector(preload) withObject:nil afterDelay:2];
    }];
}

#pragma mark - menu (0.5.5)

- (void)openMenu {
    // Over the whole screen below the status bar, the header included.
    [RGSidebar showIn:self.navigationController.view nav:self.navigationController];
}

#pragma mark - search (0.5.5)

- (void)searchDisplayController:(UISearchDisplayController *)controller didLoadSearchResultsTableView:(UITableView *)tableView {
    tableView.rowHeight = 72;
    tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
}

// Results come from the server as you type (after a 350 ms pause); the
// old results stay under a "Searching..." row meanwhile.
- (BOOL)searchDisplayController:(UISearchDisplayController *)controller shouldReloadTableForSearchString:(NSString *)text {
    NSString *query = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([query isEqualToString:self.rgQuery ?: @""] && self.rgSearchState != 0) return NO;
    self.rgQuery = query;
    [self startSearch];
    return YES;
}

- (void)startSearch {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runSearch) object:nil];
    self.rgSearchSeq++;
    self.rgSearching = NO;
    if (!self.rgQuery.length) {
        self.rgSearchState = 0;
        self.rgFoundChats = @[];
        [self.rgFoundMessages removeAllObjects];
        self.rgNext = nil;
    } else {
        self.rgSearchState = 1;
        [self performSelector:@selector(runSearch) withObject:nil afterDelay:0.35];
    }
    [self.rgSearch.searchResultsTableView reloadData];
}

- (void)searchDisplayControllerWillEndSearch:(UISearchDisplayController *)controller {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runSearch) object:nil];
    self.rgSearchSeq++;
    self.rgQuery = nil;
    self.rgSearchState = 0;
    self.rgFoundChats = @[];
    [self.rgFoundMessages removeAllObjects];
    self.rgNext = nil;
}

- (NSString *)searchPath:(NSString *)offset {
    NSString *q = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)self.rgQuery,
        NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
    NSString *path = [@"/api/v1/search?q=" stringByAppendingString:q];
    if (offset.length) {
        NSString *o = (__bridge_transfer NSString *)CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)offset,
            NULL, CFSTR("!*'();:@&=+$,/?%#[]"), kCFStringEncodingUTF8);
        path = [path stringByAppendingFormat:@"&offset=%@", o];
    }
    return path;
}

- (void)runSearch {
    if (!self.rgQuery.length) return;
    NSInteger seq = self.rgSearchSeq;
    [[RGAPI shared] get:[self searchPath:nil] done:^(NSInteger status, id json, NSString *error) {
        if (seq != self.rgSearchSeq) return;   // typed on meanwhile
        if (status != 200 || ![json isKindOfClass:[NSDictionary class]]) {
            self.rgSearchState = 3;
            self.rgSearchError = [(error ?: @"Search failed.") stringByAppendingString:@" Tap to try again."];
        } else {
            self.rgSearchState = 2;
            self.rgFoundChats = [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : @[];
            self.rgFoundMessages = [([json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[]) mutableCopy];
            self.rgNext = [json[@"next"] isKindOfClass:[NSString class]] ? json[@"next"] : nil;
        }
        [self.rgSearch.searchResultsTableView reloadData];
    }];
}

- (void)searchMore {
    if (self.rgSearching || self.rgSearchState != 2 || !self.rgNext.length || !self.rgQuery.length) return;
    self.rgSearching = YES;
    NSInteger seq = self.rgSearchSeq;
    [[RGAPI shared] get:[self searchPath:self.rgNext] done:^(NSInteger status, id json, NSString *error) {
        if (seq != self.rgSearchSeq) return;
        self.rgSearching = NO;
        if (status != 200 || ![json isKindOfClass:[NSDictionary class]]) {
            self.rgNext = nil;   // (the row goes; a new search starts over)
        } else {
            NSArray *more = [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : @[];
            [self.rgFoundMessages addObjectsFromArray:more];
            self.rgNext = [json[@"next"] isKindOfClass:[NSString class]] ? json[@"next"] : nil;
        }
        // (after this cell pass: searchMore runs from cellForRow)
        [self.rgSearch.searchResultsTableView performSelector:@selector(reloadData) withObject:nil afterDelay:0];
    }];
}

@end
