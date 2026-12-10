#import "RGChatListViewController.h"
#import "RGTheme.h"
#import "RGLoader.h"
#import "RGFormat.h"
#import "RGChatCell.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGChatViewController.h"
#import "RGTopicsViewController.h"
#import "RGSidebar.h"
#import "RGCache.h"
#import "RGImages.h"
#import "RGMedia.h"
#import "RGFolderViewController.h"
#import "RGOutbox.h"

static const NSInteger kFirst = 50;    // chats shown at first
static const NSInteger kMore = 20;     // more per batch while scrolling
static const NSTimeInterval kPoll = 3; // seconds between refreshes

@interface RGChatListViewController ()
@property (nonatomic, strong) NSArray *rgChats;
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) NSInteger rgCount;
@property (nonatomic, assign) BOOL rgHasMore;
@property (nonatomic, assign) BOOL rgLoading;
// 1.3.1: what's shown may be old (just opened, back from the background,
// or the last load had no connection): the title says "Updating..." while
// it loads, "Waiting for network..." without one, "Chats" once live.
@property (nonatomic, assign) BOOL rgStale, rgOffline;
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
// 0.7.5: which list (nil: All; "list=archive"; "folder=<id>"), the folder
// tabs, the Archived Chats row, and the hold sheet's chat
@property (nonatomic, copy) NSString *rgList;
@property (nonatomic, assign) BOOL rgArchiveScreen;
@property (nonatomic, strong) NSArray *rgFolders;
@property (nonatomic, strong) NSDictionary *rgArchive;
@property (nonatomic, strong) UIScrollView *rgTabs;
// The search bar and tabs float over the list (0.7.5): they hide while
// scrolling down and come back as soon as the list moves up.
@property (nonatomic, strong) UIView *rgHeaderBox;
@property (nonatomic, assign) CGFloat rgReveal, rgLastOffset;
@property (nonatomic, strong) NSDictionary *rgHeld;
@property (nonatomic, strong) NSDictionary *rgHeldLists;
@property (nonatomic, strong) NSArray *rgSheetActions;
@property (nonatomic, assign) NSInteger rgHeldFolder;      // a held folder tab
@property (nonatomic, strong) NSMutableDictionary *rgPreloadTried;   // chat id -> newest id asked for
@property (nonatomic, assign) NSTimeInterval rgPreloadedAt;
@property (nonatomic, strong) NSMutableDictionary *rgPartialReads;   // chat id -> RGChatRead's userInfo (1.4.4)
@end

// Results: a status row (Searching... / No results / an error), chats,
// messages, then a "Loading more..." row.
enum { kStatusSection, kChatsSection, kMessagesSection, kMoreSection };

@implementation RGChatListViewController


- (id)init {
    return [self initArchive:NO];
}

- (id)initArchive:(BOOL)archive {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = archive ? @"Archived Chats" : @"Chats";
        _rgArchiveScreen = archive;
        _rgList = archive ? @"list=archive" : nil;
        _rgChats = @[];
        _rgFolders = @[];
        _rgCount = kFirst;
    }
    return self;
}

// Hidden Archived Chats (0.7.5, per phone like the website's cookie): the
// row goes from the list, and the menu has the archive instead.
+ (BOOL)archiveHidden {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"RGArchiveHidden"];
}

+ (void)setArchiveHidden:(BOOL)hidden {
    [[NSUserDefaults standardUserDefaults] setBool:hidden forKey:@"RGArchiveHidden"];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 72;
    // 1.3.1: a chat's message waiting to be sent shows as its last one.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(outboxChanged) name:RGOutboxChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(chatRead:) name:RGChatRead object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:RGOutboxSent object:nil];
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    // Holding a chat (0.7.5): Pin, Archive, Add to folder...
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.minimumPressDuration = 0.45;
    [self.tableView addGestureRecognizer:hold];
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    if (self.rgArchiveScreen) {
        if ([RGChatListViewController archiveHidden]) {
            self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Unhide"
                style:UIBarButtonItemStyleBordered target:self action:@selector(unhideArchive)];
        }
        [self addStatusLine];
        return;   // (no menu, search or tabs)
    }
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
    UISearchDisplayController *search = [[UISearchDisplayController alloc] initWithSearchBar:bar contentsController:self];
    search.delegate = self;
    search.searchResultsDataSource = self;
    search.searchResultsDelegate = self;
    self.rgSearch = search;
    self.rgFoundChats = @[];
    self.rgFoundMessages = [NSMutableArray array];
    [self buildTabs];
    [self addStatusLine];

    // The list as it was last time (0.5.5), at once and also offline; the
    // first load then replaces it.
    NSDictionary *kept = [RGCache chatList];
    if ([kept[@"chats"] isKindOfClass:[NSArray class]]) {
        [self takeLists:kept];
        self.rgChats = [self withArchiveRow:kept[@"chats"]];
        self.rgHasMore = [kept[@"hasMore"] boolValue];
        self.rgStatus.text = @"";
    }
}

- (void)addStatusLine {
    self.rgStatus = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    self.rgStatus.textAlignment = NSTextAlignmentCenter;
    self.rgStatus.textColor = [UIColor grayColor];
    self.rgStatus.backgroundColor = [UIColor clearColor];
    self.rgStatus.font = [UIFont systemFontOfSize:14];
    self.rgStatus.text = @"Loading chats...";
    self.tableView.tableFooterView = self.rgStatus;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backFromBackground)
        name:UIApplicationWillEnterForegroundNotification object:nil];
    self.rgStale = YES;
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
    [RGImages setFocus:@"list"];   // (1.4.4)
    [[RGMedia shared] setFocus:@"list"];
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

- (void)backFromBackground {
    self.rgStale = YES;
    [self refresh];
}

// "Updating..." / "Waiting for network..." with a spinner in the title's
// place (the title stays "Chats": it's the Back button in a chat).
- (void)showTitle:(NSString *)text {
    if (!text) { self.navigationItem.titleView = nil; return; }
    UILabel *old = [self.navigationItem.titleView.subviews.lastObject isKindOfClass:[UILabel class]] ? self.navigationItem.titleView.subviews.lastObject : nil;
    if ([old.text isEqualToString:text]) return;
    NSDictionary *a = [UINavigationBar appearance].titleTextAttributes;
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont boldSystemFontOfSize:17];
    label.textColor = a[UITextAttributeTextColor] ?: [UIColor whiteColor];
    label.shadowColor = a[UITextAttributeTextShadowColor] ?: [UIColor colorWithWhite:0 alpha:0.4];
    NSValue *offset = a[UITextAttributeTextShadowOffset];
    label.shadowOffset = offset ? CGSizeMake([offset UIOffsetValue].horizontal, [offset UIOffsetValue].vertical) : CGSizeMake(0, -1);
    [label sizeToFit];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleWhite];
    [spin startAnimating];
    CGFloat w = spin.bounds.size.width + 6 + label.bounds.size.width;
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 30)];
    spin.center = CGPointMake(spin.bounds.size.width / 2, 15);
    label.frame = CGRectMake(spin.bounds.size.width + 6, roundf((30 - label.bounds.size.height) / 2), label.bounds.size.width, label.bounds.size.height);
    [box addSubview:spin];
    [box addSubview:label];
    self.navigationItem.titleView = box;
}

- (void)showUpdating {
    if (self.rgLoading && self.rgStale) [self showTitle:@"Updating..."];
}

// force: ask for the whole list even if the version didn't change.
- (void)load:(BOOL)force {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chats?n=%ld", (long)self.rgCount];
    if (self.rgList) path = [path stringByAppendingFormat:@"&%@", self.rgList];
    if (!force && self.rgVersion) path = [path stringByAppendingFormat:@"&v=%@", self.rgVersion];
    NSInteger asked = self.rgCount;
    NSString *list = self.rgList;
    // (Only when it takes a moment: a load failing at once without a
    // connection doesn't flash it.)
    if (self.rgStale) [self performSelector:@selector(showUpdating) withObject:nil afterDelay:0.4];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgLoading = NO;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showUpdating) object:nil];
        if (status == 0) {
            self.rgStale = self.rgOffline = YES;
            [self showTitle:@"Waiting for network..."];
        } else if (status == 204 || [json isKindOfClass:[NSDictionary class]]) {
            self.rgStale = self.rgOffline = NO;
            [self showTitle:nil];
        } else if (!self.rgOffline) {
            [self showTitle:nil];
        }
        [self.refreshControl endRefreshing];
        if (list != self.rgList && ![list isEqual:self.rgList]) return;   // (another tab meanwhile: it has its own request)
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
    NSArray *chats = [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : @[];
    [self takeLists:json];
    [self swapChats:[self withArchiveRow:chats]];
    // (Only All is kept on the phone, with its tabs and archive row.)
    if (!self.rgList) {
        NSMutableDictionary *keep = [@{ @"chats": chats, @"hasMore": @([json[@"hasMore"] boolValue]) } mutableCopy];
        if ([json[@"folders"] isKindOfClass:[NSArray class]]) keep[@"folders"] = json[@"folders"];
        if ([json[@"archive"] isKindOfClass:[NSDictionary class]]) keep[@"archive"] = json[@"archive"];
        [RGCache saveChatList:keep];
    }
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
    [self placeHeader];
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
    NSDictionary *chat = [self chatAt:indexPath in:tableView];
    if ([chat[@"archive"] boolValue]) {
        NSMutableDictionary *row = [chat mutableCopy];
        row[@"icon"] = [self archiveIcon];
        chat = row;
    }
    [cell showChat:chat];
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
    if ([chat[@"archive"] boolValue]) {
        [self.navigationController pushViewController:[[RGChatListViewController alloc] initArchive:YES] animated:YES];
        return;
    }
    // A message result opens the chat at it; a forum, its topics.
    if ([chat[@"msg"] longLongValue]) {
        RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat];
        [vc openAt:[chat[@"msg"] longLongValue]];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    [self.navigationController pushViewController:[RGChatViewController screenFor:chat] animated:YES];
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
    NSMutableArray *ids = [NSMutableArray array], *forums = [NSMutableArray array];
    for (NSDictionary *c in order) {
        if (ids.count >= 15) break;
        if (![c[@"id"] isKindOfClass:[NSNumber class]]) continue;   // (the archive row)
        if ([c[@"forum"] boolValue]) {
            // 1.4.3: a forum's topic list and first topics, when its newest
            // message changed (3 forums a time).
            NSString *key = [c[@"id"] description];
            if (forums.count < 3 && [c[@"lastId"] longLongValue] && ![self.rgPreloadTried[key] isEqual:c[@"lastId"]] && ![forums containsObject:key]) {
                if (!self.rgPreloadTried) self.rgPreloadTried = [NSMutableDictionary dictionary];
                self.rgPreloadTried[key] = c[@"lastId"];
                [forums addObject:key];
            }
            continue;
        }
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
    [RGTopicsViewController preloadForums:forums];
    if (!ids.count) return;
    self.rgPreloading = YES;
    self.rgPreloadedAt = [NSDate timeIntervalSinceReferenceDate];
    NSString *path = [@"/api/v1/preload?ids=" stringByAppendingString:[ids componentsJoinedByString:@","]];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgPreloading = NO;
        // (1.4.4: the server was still busy with another preload: these
        // are asked again in a while.)
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"busy"] boolValue]) {
            for (NSString *key in ids) [self.rgPreloadTried removeObjectForKey:key];
            self.rgPreloadedAt = 0;
            [self performSelector:@selector(preload) withObject:nil afterDelay:10];
            return;
        }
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

#pragma mark - folders and the archive (0.7.5)

// The answer's folders (tabs) and Archived Chats summary.
- (void)takeLists:(NSDictionary *)json {
    if (self.rgArchiveScreen) return;
    NSArray *folders = [json[@"folders"] isKindOfClass:[NSArray class]] ? json[@"folders"] : @[];
    self.rgArchive = [json[@"archive"] isKindOfClass:[NSDictionary class]] ? json[@"archive"] : nil;
    if (![folders isEqual:self.rgFolders]) {
        self.rgFolders = folders;
        // The folder shown is gone: back to All.
        BOOL found = !self.rgList;
        for (NSDictionary *f in folders) if ([self.rgList isEqual:[NSString stringWithFormat:@"folder=%@", f[@"id"]]]) found = YES;
        [self buildTabs];
        if (!found) dispatch_async(dispatch_get_main_queue(), ^{
            [self showList:nil named:nil];
            [self buildTabs];
        });
    }
}

// The rows with each chat's newest waiting message over its last one (a
// clock, or "Not sent"), placed by its time among the unpinned chats
// (1.3.1). The server's row stays in "server", so it comes back once sent.
// Read in the app (1.4.4), maybe not on the server yet (offline): a chat
// read to its newest message shows no unread count, one read partly how
// many are left (when the list's newest is the chat's).
- (void)chatRead:(NSNotification *)n {
    if ([n.userInfo[@"thread"] length]) return;
    if (!self.rgPartialReads) self.rgPartialReads = [NSMutableDictionary dictionary];
    self.rgPartialReads[n.userInfo[@"chat"]] = n.userInfo;
    [self outboxChanged];
}

- (NSDictionary *)withRead:(NSDictionary *)c reads:(NSDictionary *)reads {
    NSInteger unread = [c[@"unread"] integerValue];
    if (unread <= 0 || ![c[@"id"] isKindOfClass:[NSNumber class]]) return c;
    long long last = [c[@"lastId"] longLongValue];
    long long upTo = [reads[c[@"id"]] longLongValue];
    NSDictionary *partial = self.rgPartialReads[c[@"id"]];
    NSInteger shown = unread;
    if (upTo && last && upTo >= last) shown = 0;
    else if (partial && last && [partial[@"newest"] longLongValue] == last) shown = MIN(unread, [partial[@"left"] integerValue]);
    if (shown == unread) return c;
    NSMutableDictionary *m = [c mutableCopy];
    m[@"unread"] = @(shown);
    m[@"server"] = c;
    return m;
}

- (NSArray *)withQueued:(NSArray *)chats {
    NSDictionary *latest = [[RGOutbox shared] latestByChat];
    NSDictionary *reads = [[RGOutbox shared] readUpTo];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:chats.count];
    NSMutableArray *moved = [NSMutableArray array];
    for (NSDictionary *row in chats) {
        NSDictionary *c = [row[@"server"] isKindOfClass:[NSDictionary class]] ? row[@"server"] : row;
        NSDictionary *shownRow = [self withRead:c reads:reads];
        NSDictionary *q = [c[@"id"] isKindOfClass:[NSNumber class]] ? latest[c[@"id"]] : nil;
        if (!q || [q[@"date"] doubleValue] < [c[@"date"] doubleValue]) { [out addObject:shownRow]; continue; }
        NSMutableDictionary *m = [shownRow mutableCopy];
        m[@"server"] = c;
        m[@"preview"] = q[@"text"];
        m[@"who"] = [c[@"saved"] boolValue] ? @"" : @"You";
        m[@"date"] = q[@"date"];
        m[@"out"] = @YES;
        m[@"queued"] = [q[@"failed"] boolValue] ? @"failed" : @"sending";
        [m removeObjectForKey:@"thumb"];
        [m removeObjectForKey:@"draft"];
        if ([c[@"pinned"] boolValue]) [out addObject:m]; else [moved addObject:m];
    }
    for (NSDictionary *m in moved) {
        NSUInteger at = out.count;
        for (NSUInteger i = 0; i < out.count; i++) {
            if ([out[i][@"pinned"] boolValue] || [out[i][@"date"] doubleValue] > [m[@"date"] doubleValue]) continue;
            at = i;
            break;
        }
        [out insertObject:m atIndex:at];
    }
    return out;
}

- (void)outboxChanged {
    if (!self.isViewLoaded) return;
    if ([self isMoving]) { [self performSelector:@selector(outboxChanged) withObject:nil afterDelay:0.3]; return; }
    [self swapChats:[self withArchiveRow:[self chatsWithoutArchive]]];
}

// All's chats with the Archived Chats row on top (unless it's hidden).
- (NSArray *)withArchiveRow:(NSArray *)chats {
    chats = [self withQueued:chats];
    if (self.rgList || !self.rgArchive || [RGChatListViewController archiveHidden]) return chats;
    NSDictionary *a = self.rgArchive;
    NSDictionary *row = @{ @"id": @"archive", @"archive": @YES, @"title": @"Archived Chats",
        @"preview": [a[@"names"] isKindOfClass:[NSString class]] ? a[@"names"] : @"",
        @"unread": a[@"unread"] ?: @0, @"muted": @YES, @"date": @0 };
    return [@[row] arrayByAddingObjectsFromArray:chats];
}

// A gray circle with a box, like the website's archive row.
- (UIImage *)archiveIcon {
    static UIImage *icons[2];
    NSInteger t = RGThemeIndex;
    if (icons[t]) return icons[t];
    CGFloat side = 54;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [RGColor(0x9aa5b0, 0x4a5563) setFill];
    CGContextFillEllipseInRect(c, CGRectMake(0, 0, side, side));
    [[UIColor whiteColor] setStroke];
    UIBezierPath *p = [UIBezierPath bezierPath];
    p.lineWidth = 2;
    p.lineJoinStyle = kCGLineJoinRound;
    p.lineCapStyle = kCGLineCapRound;
    [p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(15, 17, 24, 6) cornerRadius:1.5]];
    [p moveToPoint:CGPointMake(17, 23)];
    [p addLineToPoint:CGPointMake(17, 37)];
    [p addLineToPoint:CGPointMake(37, 37)];
    [p addLineToPoint:CGPointMake(37, 23)];
    [p moveToPoint:CGPointMake(23.5, 28)];
    [p addLineToPoint:CGPointMake(30.5, 28)];
    [p stroke];
    icons[t] = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return icons[t];
}

- (void)unhideArchive {
    [RGChatListViewController setArchiveHidden:NO];
    self.navigationItem.rightBarButtonItem = nil;
}

// The search bar, and under it the tabs: All and the folders, sideways
// when they don't fit (no folders: no tabs). Holding a folder's tab edits
// it. They're one box over the list (placeHeader), with an empty table
// header of its height under it.
- (void)buildTabs {
    UISearchBar *bar = self.rgSearch.searchBar;
    if (!bar) return;
    CGFloat h = self.rgFolders.count ? 44 + 38 : 44;
    UIView *box = self.rgHeaderBox;
    if (!box) {
        box = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, h)];
        box.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        box.backgroundColor = RGColor(0xf4f6f8, 0x1f262e);
        [bar removeFromSuperview];
        bar.frame = CGRectMake(0, 0, 320, 44);
        bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [box addSubview:bar];
        [self.tableView addSubview:box];
        self.rgHeaderBox = box;
        self.rgReveal = h;
    }
    [[box viewWithTag:77] removeFromSuperview];
    [self.rgTabs removeFromSuperview];
    self.rgTabs = nil;
    CGRect f = box.frame;
    f.size.height = h;
    box.frame = f;
    if (self.tableView.tableHeaderView.bounds.size.height != h) {
        self.tableView.tableHeaderView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, h)];
    }
    if (!self.rgFolders.count) { [self placeHeader]; return; }
    UIScrollView *tabs = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 44, 320, 38)];
    tabs.showsHorizontalScrollIndicator = NO;
    tabs.scrollsToTop = NO;
    CGFloat x = 6;
    NSMutableArray *all = [NSMutableArray arrayWithObject:@{ @"id": @0, @"name": @"All" }];
    [all addObjectsFromArray:self.rgFolders];
    UIButton *current = nil;
    for (NSDictionary *fo in all) {
        NSString *list = [fo[@"id"] integerValue] ? [NSString stringWithFormat:@"folder=%@", fo[@"id"]] : nil;
        BOOL on = (!list && !self.rgList) || [list isEqual:self.rgList];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        NSString *name = [fo[@"name"] description];
        [b setTitle:name forState:UIControlStateNormal];
        [b setTitleColor:on ? RGColor(0x2481cc, 0x6fb0f0) : RGColor(0x6d7884, 0x8b96a2) forState:UIControlStateNormal];
        CGFloat w = ceilf([name sizeWithFont:b.titleLabel.font].width) + 24;
        b.frame = CGRectMake(x, 0, w, 38);
        b.tag = [fo[@"id"] integerValue];
        [b addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        if (b.tag) [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(tabHeld:)]];
        if (on) {
            UIView *line = [[UIView alloc] initWithFrame:CGRectMake(8, 35, w - 16, 3)];
            line.backgroundColor = RGColor(0x2481cc, 0x6fb0f0);
            line.userInteractionEnabled = NO;
            [b addSubview:line];
            current = b;
        }
        [tabs addSubview:b];
        x += w;
    }
    tabs.contentSize = CGSizeMake(x + 6, 38);
    if (current && CGRectGetMaxX(current.frame) > 320) tabs.contentOffset = CGPointMake(MIN(x + 6 - 320, current.frame.origin.x - 20), 0);
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 44 + 37, 320, 1)];
    line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    line.backgroundColor = RGColor(0xd9d9d9, 0x0b0f14);
    line.tag = 77;
    [box addSubview:tabs];
    [box addSubview:line];
    self.rgTabs = tabs;
    [self placeHeader];
}

// At the top the box sits in its place; scrolling down takes it along
// out of sight, and any move up brings it down again, over the list.
- (void)placeHeader {
    UIView *box = self.rgHeaderBox;
    if (!box) return;
    UITableView *t = self.tableView;
    // Searching: only the bar (the tabs covered the first result), and the
    // results' table stays on top of the box.
    BOOL searching = self.rgSearch.active;
    self.rgTabs.hidden = searching;
    [box viewWithTag:77].hidden = searching;
    CGFloat h = searching ? 44 : self.tableView.tableHeaderView.bounds.size.height;
    CGFloat offset = t.contentOffset.y + t.contentInset.top;
    CGFloat d = offset - self.rgLastOffset;
    self.rgLastOffset = offset;
    BOOL bouncingAtEnd = t.contentOffset.y + t.bounds.size.height > t.contentSize.height + t.contentInset.bottom;
    if (self.rgSearch.active || offset <= 0) self.rgReveal = h;
    else if (!bouncingAtEnd) self.rgReveal = MAX(0, MIN(h, self.rgReveal - d));
    CGFloat y = self.rgSearch.active ? 0 : MAX(0, offset - h + self.rgReveal);
    if (box.frame.origin.y != y || box.frame.size.height != h) box.frame = CGRectMake(0, y, t.bounds.size.width, h);
    if (!searching) [t bringSubviewToFront:box];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self placeHeader];   // (above rows the table just added)
}

- (void)searchDisplayControllerWillBeginSearch:(UISearchDisplayController *)controller {
    // Searching starts from the top, with the bar in its place.
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:NO];
    [self placeHeader];
}

- (void)tabTapped:(UIButton *)b {
    NSString *list = b.tag ? [NSString stringWithFormat:@"folder=%ld", (long)b.tag] : nil;
    if (list == self.rgList || [list isEqual:self.rgList]) {
        [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:YES];
        return;
    }
    [self showList:list named:nil];
    [self buildTabs];
}

// Another list: from the top, loading.
- (void)showList:(NSString *)list named:(NSString *)name {
    self.rgList = list;
    self.rgVersion = nil;
    self.rgCount = kFirst;
    self.rgPendingList = nil;
    self.rgChats = list ? @[] : [self withArchiveRow:[RGCache chatList][@"chats"] ?: @[]];
    self.rgStatus.text = self.rgChats.count ? @"" : @"Loading chats...";
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:NO];
    self.rgLoading = NO;   // (the answer for the old list is dropped)
    [self load:YES];
}

- (void)tabHeld:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    self.rgHeldFolder = g.view.tag;
    self.rgHeld = nil;
    [self sheet:nil actions:@[@[@"Edit Folder", @"editFolder"], @[@"New Folder", @"newFolder"]] destructive:nil];
}

- (void)editFolder {
    [self.navigationController pushViewController:[[RGFolderViewController alloc] initWithFolder:self.rgHeldFolder chat:0] animated:YES];
}

- (void)newFolder {
    [self.navigationController pushViewController:[[RGFolderViewController alloc] initWithFolder:0 chat:[self.rgHeld[@"id"] longLongValue]] animated:YES];
}

#pragma mark - holding a chat (0.7.5)

- (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *p = [self.tableView indexPathForRowAtPoint:[g locationInView:self.tableView]];
    if (!p || p.row >= (NSInteger)self.rgChats.count) return;
    NSDictionary *chat = self.rgChats[p.row];
    self.rgHeld = chat;
    self.rgHeldFolder = 0;
    if ([chat[@"archive"] boolValue]) {
        [self sheet:@"Hidden, Archived Chats is in the menu." actions:@[@[@"Hide", @"hideArchive"]] destructive:nil];
        return;
    }
    // What's possible depends on the list shown (pins are per list).
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/lists%@", chat[@"id"], self.rgList ? [@"?" stringByAppendingString:self.rgList] : @""];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || self.rgHeld != chat) {
            if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        self.rgHeldLists = json;
        BOOL pinned = [json[@"pinned"] boolValue], archived = [json[@"archived"] boolValue];
        NSMutableArray *actions = [NSMutableArray array];
        [actions addObject:@[pinned ? @"Unpin" : @"Pin", @"togglePin"]];
        if ([json[@"canMoveUp"] boolValue]) [actions addObject:@[@"Move Up", @"moveUp"]];
        if ([json[@"canMoveDown"] boolValue]) [actions addObject:@[@"Move Down", @"moveDown"]];
        [actions addObject:@[archived ? @"Unarchive" : @"Archive", @"toggleArchive"]];
        [actions addObject:@[@"Add to Folder...", @"folderSheet"]];
        [self sheet:[chat[@"title"] description] actions:actions destructive:nil];
    }];
}

// An action sheet whose buttons call methods of this screen.
- (void)sheet:(NSString *)title actions:(NSArray *)actions destructive:(NSString *)destructive {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSArray *a in actions) [sheet addButtonWithTitle:a[0]];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:@"Cancel"];
    self.rgSheetActions = actions;
    [sheet showInView:self.view.window];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index == sheet.cancelButtonIndex || index < 0 || index >= (NSInteger)self.rgSheetActions.count) return;
    NSArray *a = self.rgSheetActions[index];
    SEL action = NSSelectorFromString(a[1]);
    // (After this sheet has gone: the folder sheet is a second one.)
    dispatch_async(dispatch_get_main_queue(), ^{
        if (a.count > 2) [self toggleFolder:a[2]];
        else if ([self respondsToSelector:action]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [self performSelector:action];
#pragma clang diagnostic pop
        }
    });
}

- (void)hideArchive {
    [RGChatListViewController setArchiveHidden:YES];
    [self swapChats:[self withArchiveRow:[self chatsWithoutArchive]]];
}

- (NSArray *)chatsWithoutArchive {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *c in self.rgChats) if (![c[@"archive"] boolValue]) [out addObject:c];
    return out;
}

// POSTs an action on the held chat, then the list again.
- (void)act:(NSString *)action fields:(NSDictionary *)fields {
    NSMutableDictionary *f = [fields mutableCopy];
    if ([self.rgList hasPrefix:@"folder="]) f[@"folder"] = [self.rgList substringFromIndex:7];
    else if (self.rgList) f[@"list"] = @"archive";
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/%@", self.rgHeld[@"id"], action];
    [[RGAPI shared] post:path fields:f done:^(NSInteger status, id json, NSString *error) {
        if (error) {
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [self load:YES];
    }];
}

- (void)togglePin { [self act:@"pin-chat" fields:@{ @"on": [self.rgHeldLists[@"pinned"] boolValue] ? @"0" : @"1" }]; }
- (void)moveUp { [self act:@"pin-move" fields:@{ @"dir": @"up" }]; }
- (void)moveDown { [self act:@"pin-move" fields:@{ @"dir": @"down" }]; }

- (void)toggleArchive {
    // (Not with the list's own name: archiving is the same from any list.)
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/archive", self.rgHeld[@"id"]];
    NSDictionary *fields = @{ @"on": [self.rgHeldLists[@"archived"] boolValue] ? @"0" : @"1" };
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        else [self load:YES];
    }];
}

// The folders, ✓ where the chat is: a tap adds or takes it out.
- (void)folderSheet {
    NSArray *folders = [self.rgHeldLists[@"folders"] isKindOfClass:[NSArray class]] ? self.rgHeldLists[@"folders"] : @[];
    NSMutableArray *actions = [NSMutableArray array];
    for (NSDictionary *f in folders) {
        NSString *title = [f[@"in"] boolValue] ? [NSString stringWithFormat:@"\u2713 %@", f[@"name"]] : [f[@"name"] description];
        [actions addObject:@[title, @"", f]];
    }
    [actions addObject:@[@"New Folder...", @"newFolder"]];
    [self sheet:@"Add to Folder" actions:actions destructive:nil];
}

- (void)toggleFolder:(NSDictionary *)folder {
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/folder", self.rgHeld[@"id"]];
    NSDictionary *fields = @{ @"folder": [folder[@"id"] description], @"on": [folder[@"in"] boolValue] ? @"0" : @"1" };
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        else [self load:YES];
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

- (void)searchDisplayControllerDidBeginSearch:(UISearchDisplayController *)controller {
    [self placeHeader];
}

- (void)searchDisplayControllerDidEndSearch:(UISearchDisplayController *)controller {
    [self placeHeader];   // (the tabs back)
}

// The results' "Chats" / "Messages" titles in the theme's colors (iOS's
// own are light gray, also in the dark theme).
- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    NSString *title = [self tableView:tableView titleForHeaderInSection:section];
    if (!title) return nil;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tableView.bounds.size.width, 24)];
    v.backgroundColor = RGColor(0xeef1f4, 0x151b21);
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, tableView.bounds.size.width - 24, 24)];
    l.font = [UIFont boldSystemFontOfSize:14];
    l.text = title;
    l.textColor = RGColor(0x6d7884, 0x8b96a2);
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 23, tableView.bounds.size.width, 1)];
    line.backgroundColor = RGColor(0xd9d9d9, 0x0b0f14);
    [v addSubview:line];
    return v;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return [self tableView:tableView titleForHeaderInSection:section] ? 24 : 0;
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
