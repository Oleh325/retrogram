#import "RGLang.h"
#import "RGChatListViewController.h"
#import "RGAccounts.h"
#import "RGTheme.h"
#import "RGLoader.h"
#import "RGFormat.h"
#import "RGChatCell.h"
#import "RGSnow.h"
#import "RGDrag.h"
#import <QuartzCore/QuartzCore.h>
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

@class RGRecentSearches;

@interface RGChatListViewController () <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSArray *rgChats;
@property (nonatomic, strong) RGRowDrag *rgDrag;      // a pinned chat being moved (1.7.0)
@property (nonatomic, assign) CGPoint rgHoldStart;
@property (nonatomic, strong) UILongPressGestureRecognizer *rgHold;   // the list's (a chat held)
@property (nonatomic, assign) CGPoint rgTouchAt;   // 1.14.1: where the last touch on the list began
@property (nonatomic, assign) BOOL rgTouchKnown;
@property (nonatomic, strong) NSIndexPath *rgLitRow;   // 1.14.1: a row we lit ourselves (the one under the finger)
@property (nonatomic, strong) UIPanGestureRecognizer *rgSwipe;         // 1.7.1: folders, or a chat's action
@property (nonatomic, weak) UITableViewCell *rgSwipeCell;
@property (nonatomic, strong) UIView *rgSwipeBack;
@property (nonatomic, assign) NSInteger rgAllUnread;
@property (nonatomic, assign) NSInteger rgSlideIn;            // rows of the next list come in from: 1 right, -1 left
@property (nonatomic, assign) NSTimeInterval rgSlideAt;
@property (nonatomic, strong) NSMutableArray *rgTabOrder;  // folder tab buttons while one is dragged (1.7.0)
@property (nonatomic, assign) CGFloat rgTabGrab;            // finger to the dragged tab's center
@property (nonatomic, assign) BOOL rgTabDragged;
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) NSInteger rgCount;
@property (nonatomic, assign) BOOL rgHasMore;
@property (nonatomic, assign) BOOL rgLoading;
// 1.10.4: pulled down while a load ran (that one could be a 204): a full
// one after it, and the loader stays until its list shows.
@property (nonatomic, assign) BOOL rgRefreshWanted;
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
@property (nonatomic, strong) RGRecentSearches *rgRecent;   // 1.13.2
@property (nonatomic, strong) NSDictionary *rgRecentHeld;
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
@end

// Results: a status row (Searching... / No results / an error), chats,
// messages, then a "Loading more..." row.
enum { kStatusSection, kChatsSection, kMessagesSection, kMoreSection };

// 1.10.2, Peek, like Telegram's: the chat on a card (its header and
// messages, no send bar, nothing marked read) over the list, which shows
// blurred and dimmed around it. A tap on the card opens the chat; a tap
// beside it closes. iOS 6 has no blur: the screen is drawn at a tenth of
// its size and stretched (smoothly).
@interface RGPeekController : UIViewController
- (id)initWithChat:(NSDictionary *)chat over:(UIWindow *)window;
@property (nonatomic, copy) void (^onOpen)(void);
@property (nonatomic, copy) void (^onDone)(void);   // closed either way (before onOpen)
@end

@interface RGPeekController ()
@property (nonatomic, strong) RGChatViewController *rgChat;
@property (nonatomic, strong) UIImage *rgBlur;
@property (nonatomic, strong) UIView *rgCard;
@end

@implementation RGPeekController

- (id)initWithChat:(NSDictionary *)chat over:(UIWindow *)window {
    if ((self = [super init])) {
        _rgChat = [[RGChatViewController alloc] initWithChat:chat];
        _rgChat.rgPeek = YES;
        CGSize s = window.bounds.size;
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(ceilf(s.width / 10), ceilf(s.height / 10)), YES, 1);
        CGContextRef c = UIGraphicsGetCurrentContext();
        CGContextScaleCTM(c, 0.1f, 0.1f);
        [window.layer renderInContext:c];
        _rgBlur = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    }
    return self;
}

- (void)loadView {
    UIView *view = [[UIView alloc] initWithFrame:[UIScreen mainScreen].applicationFrame];
    view.backgroundColor = [UIColor blackColor];
    self.view = view;
    // The list behind, blurred (placed as it was on the screen: the window
    // starts under the status bar).
    UIImageView *blur = [[UIImageView alloc] initWithImage:self.rgBlur];
    CGRect screen = [UIScreen mainScreen].bounds;
    blur.frame = CGRectOffset(screen, 0, -view.frame.origin.y);
    [view addSubview:blur];
    UIButton *shade = [UIButton buttonWithType:UIButtonTypeCustom];
    shade.frame = view.bounds;
    shade.backgroundColor = [UIColor colorWithWhite:0 alpha:0.3];
    [shade addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:shade];

    // The card: 70% of the screen's height, the chat's header on top.
    CGFloat w = view.bounds.size.width - 24, h = roundf(view.bounds.size.height * 0.7f);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, roundf((view.bounds.size.height - h) / 2), w, h)];
    card.layer.cornerRadius = 8;
    card.layer.masksToBounds = YES;
    card.backgroundColor = [UIColor blackColor];
    [view addSubview:card];
    self.rgCard = card;
    UIImageView *header = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, w, 44)];
    header.image = [RGFormat navBarImage];
    [card addSubview:header];

    [self addChildViewController:self.rgChat];
    self.rgChat.view.frame = CGRectMake(0, 44, w, h - 44);
    self.rgChat.view.autoresizingMask = UIViewAutoresizingNone;
    [card addSubview:self.rgChat.view];
    [self.rgChat didMoveToParentViewController:self];
    // The chat's own title and status (kept current by it).
    UIView *title = self.rgChat.navigationItem.titleView;
    if (title) {
        title.frame = CGRectMake(10, roundf((44 - title.bounds.size.height) / 2), w - 20, title.bounds.size.height);
        [header addSubview:title];
    }
    // A tap on the card opens the chat; a drag scrolls it (still reading
    // nothing).
    title.userInteractionEnabled = NO;
    [card addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(open)]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.rgCard.alpha < 1 || !self.rgCard.layer.animationKeys.count) {
        self.rgCard.transform = CGAffineTransformMakeScale(0.9f, 0.9f);
        self.rgCard.alpha = 0;
        [UIView animateWithDuration:0.18 animations:^{
            self.rgCard.transform = CGAffineTransformIdentity;
            self.rgCard.alpha = 1;
        }];
    }
}

- (void)close {
    [self finish:nil];
}

- (void)open {
    [self finish:self.onOpen];
}

- (void)finish:(void (^)(void))then {
    self.view.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.15 animations:^{
        self.rgCard.alpha = 0;
        self.rgCard.transform = CGAffineTransformMakeScale(0.95f, 0.95f);
    } completion:^(BOOL done) {
        UIViewController *under = self.presentingViewController;
        void (^closed)(void) = self.onDone;
        [under dismissViewControllerAnimated:NO completion:^{
            if (closed) closed();
            if (then) then();
        }];
    }];
}

@end

// 1.13.2: chats opened from search, shown while the search box is
// empty (UISearchDisplayController shows nothing then on iOS 6: this is a
// table of our own over its dimmed part). Kept per account, 20 at most,
// newest first; holding one removes it, Clear removes all.
@interface RGRecentSearches : NSObject <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, strong) UITableView *table;
@property (nonatomic, strong) NSMutableArray *chats;
@property (nonatomic, copy) void (^picked)(NSDictionary *chat);
@property (nonatomic, copy) void (^held)(NSDictionary *chat);
@property (nonatomic, assign) NSInteger seq;
@end

@implementation RGRecentSearches

+ (NSString *)file {
    return [[RGAccounts folder:@"Search" caches:NO] stringByAppendingPathComponent:@"recent.json"];
}

+ (NSMutableArray *)kept {
    NSData *d = [NSData dataWithContentsOfFile:[self file]];
    id list = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
    NSMutableArray *out = [NSMutableArray array];
    if ([list isKindOfClass:[NSArray class]]) for (id c in list) if ([c isKindOfClass:[NSDictionary class]] && [c[@"id"] isKindOfClass:[NSNumber class]]) [out addObject:c];
    return out;
}

+ (void)save:(NSArray *)chats {
    NSData *d = [NSJSONSerialization dataWithJSONObject:chats options:0 error:NULL];
    if (d) [d writeToFile:[self file] atomically:YES];
}

// A chat opened from search goes first.
+ (void)note:(NSDictionary *)chat {
    if (![chat[@"id"] isKindOfClass:[NSNumber class]] || [chat[@"archive"] boolValue]) return;
    NSMutableDictionary *c = [chat mutableCopy];
    if (chat[@"msg"]) {
        // (A message result: its chat, in the search look.)
        NSString *sub = [chat[@"sub"] isKindOfClass:[NSString class]] ? chat[@"sub"] : @"";
        [c addEntriesFromDictionary:@{ @"preview": sub, @"who": @"", @"label": @0, @"date": @0, @"out": @NO, @"unread": @0,
            @"mentions": @0, @"reactions": @0, @"marked": @NO, @"pinned": @NO, @"topic": @"", @"compact": @YES }];
        NSDictionary *emoji = [chat[@"emoji"] isKindOfClass:[NSDictionary class]] ? chat[@"emoji"] : nil;
        c[@"emoji"] = @{ @"title": [emoji[@"title"] isKindOfClass:[NSArray class]] ? emoji[@"title"] : @[] };
        [c removeObjectForKey:@"thumb"];
    }
    [c removeObjectsForKeys:@[@"match", @"msg", @"icon"]];
    for (NSString *k in [c allKeys]) if ([c[k] isKindOfClass:[NSNull class]]) [c removeObjectForKey:k];
    if (![NSJSONSerialization isValidJSONObject:c]) return;
    NSMutableArray *list = [self kept];
    for (NSDictionary *old in [list copy]) if ([old[@"id"] isEqual:c[@"id"]]) [list removeObject:old];
    [list insertObject:c atIndex:0];
    while (list.count > 20) [list removeLastObject];
    [self save:list];
}

// The kept rows at once, then as the server has them now (last seen,
// counts), kept again.
- (void)reload {
    NSMutableArray *list = [RGRecentSearches kept];
    self.chats = list;
    [self.table reloadData];
    if (!list.count) return;
    NSInteger seq = ++self.seq;
    NSString *ids = [[list valueForKey:@"id"] componentsJoinedByString:@","];
    __weak RGRecentSearches *weakSelf = self;
    [[RGAPI shared] get:[@"/api/v1/search/recent?ids=" stringByAppendingString:ids] done:^(NSInteger status, id json, NSString *error) {
        RGRecentSearches *me = weakSelf;
        NSArray *rows = [json isKindOfClass:[NSDictionary class]] && [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : nil;
        if (!me || seq != me.seq || !rows) return;
        NSMutableArray *now = [RGRecentSearches kept];
        for (NSUInteger i = 0; i < now.count; i++) {
            for (NSDictionary *row in rows) {
                if (![row isKindOfClass:[NSDictionary class]] || ![row[@"id"] isEqual:now[i][@"id"]]) continue;
                NSMutableDictionary *c = [row mutableCopy];
                for (NSString *k in [c allKeys]) if ([c[k] isKindOfClass:[NSNull class]]) [c removeObjectForKey:k];
                if ([NSJSONSerialization isValidJSONObject:c]) now[i] = c;
            }
        }
        [RGRecentSearches save:now];
        me.chats = now;
        [me.table reloadData];
    }];
}

- (void)remove:(NSDictionary *)chat {
    NSMutableArray *list = [RGRecentSearches kept];
    for (NSDictionary *old in [list copy]) if ([old[@"id"] isEqual:chat[@"id"]]) [list removeObject:old];
    [RGRecentSearches save:list];
    [self reload];
}

- (void)clear {
    [RGRecentSearches save:@[]];
    [self reload];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.chats.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RGChatCell *cell = [tableView dequeueReusableCellWithIdentifier:@"chat"];
    if (!cell) {
        cell = [[RGChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(rowHeld:)];
        [cell addGestureRecognizer:hold];
    }
    [cell showChat:self.chats[indexPath.row]];
    return cell;
}

- (void)rowHeld:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *p = [self.table indexPathForCell:(UITableViewCell *)g.view];
    if (p && p.row < (NSInteger)self.chats.count && self.held) self.held(self.chats[p.row]);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.row < (NSInteger)self.chats.count && self.picked) self.picked(self.chats[indexPath.row]);
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section { return self.chats.count ? 24 : 0; }

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (!self.chats.count) return nil;
    CGFloat w = tableView.bounds.size.width;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 24)];
    v.backgroundColor = RGColor(0xeef1f4, 0x151b21);
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, w - 90, 24)];
    l.font = [UIFont boldSystemFontOfSize:14];
    l.text = RGL(@"Recent");
    l.textColor = RGColor(0x6d7884, 0x8b96a2);
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    UIButton *clear = [UIButton buttonWithType:UIButtonTypeCustom];
    clear.frame = CGRectMake(w - 70, 0, 64, 24);
    clear.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    clear.titleLabel.font = [UIFont systemFontOfSize:14];
    clear.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    [clear setTitle:RGL(@"Clear") forState:UIControlStateNormal];
    [clear setTitleColor:RGColor(0x2481cc, 0x6fb0f0) forState:UIControlStateNormal];
    [clear addTarget:self action:@selector(clear) forControlEvents:UIControlEventTouchUpInside];
    [v addSubview:clear];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 23, w, 1)];
    line.backgroundColor = RGColor(0xd9d9d9, 0x0b0f14);
    [v addSubview:line];
    return v;
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView {
    [scrollView.window endEditing:YES];
}

@end

@implementation RGChatListViewController


- (id)init {
    return [self initArchive:NO];
}

- (id)initArchive:(BOOL)archive {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        self.title = archive ? RGL(@"Archived Chats") : RGL(@"Chats");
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

- (void)accountGone {
    [self.rgTimer invalidate];
    self.rgTimer = nil;
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // (1.10.0: another account went live: this screen is done.)
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(accountGone) name:RGAccountChanged object:nil];
    self.tableView.rowHeight = kRGChatRowHeight;
    // 1.3.1: a chat's message waiting to be sent shows as its last one.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(outboxChanged) name:RGOutboxChanged object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(chatRead:) name:RGChatRead object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(snowChanged) name:@"RGSnowChanged" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(orderChanged) name:@"RGChatOrderChanged" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:RGOutboxSent object:nil];
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    // Holding a chat (0.7.5): Pin, Archive, Add to folder...
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.minimumPressDuration = 0.45;
    hold.delegate = self;
    self.rgHold = hold;
    [self.tableView addGestureRecognizer:hold];
    // Swiping sideways (1.7.1): to the next / previous folder, or a chat's
    // action (Settings > Chat List). The list's scrolling waits until it
    // isn't a sideways swipe.
    UIPanGestureRecognizer *swipe = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
    swipe.delegate = self;
    self.rgSwipe = swipe;
    [self.tableView addGestureRecognizer:swipe];
    [self.tableView.panGestureRecognizer requireGestureRecognizerToFail:swipe];
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    if (self.rgArchiveScreen) {
        if ([RGChatListViewController archiveHidden]) {
            self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Unhide")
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
    bar.placeholder = RGL(@"Search");
    bar.autocorrectionType = UITextAutocorrectionTypeNo;
    RGStyleSearchBar(bar);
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
    NSDictionary *kept = [RGCache list:self.rgList];   // (1.14.0: the archive's too)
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
    self.rgStatus.text = RGL(@"Loading chats...");
    self.tableView.tableFooterView = self.rgStatus;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(backFromBackground)
        name:UIApplicationWillEnterForegroundNotification object:nil];
    self.rgStale = YES;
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
    if (self.rgRecent) dispatch_async(dispatch_get_main_queue(), ^{ [self showRecent]; });
    [RGImages setFocus:@"list"];   // (1.4.4)
    [[RGMedia shared] setFocus:@"list"];
    [self refresh];
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:kPoll target:self selector:@selector(poll) userInfo:nil repeats:YES];
    if (!self.navigationItem.titleView) [self plainTitle];
    [self placeSnow];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [RGSnow removeFrom:self.navigationController.navigationBar];   // (only over the list)
    self.rgRecent.table.hidden = YES;   // (1.13.2: back when the list shows again)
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
    if (self.rgLoading) { self.rgRefreshWanted = YES; return; }
    [self load:YES];
}

- (void)backFromBackground {
    self.rgStale = YES;
    [self refresh];
}

// "Updating..." / "Waiting for network..." with a spinner in the title's
// place (the title stays "Chats": it's the Back button in a chat).
- (UILabel *)barLabel:(NSString *)text {
    NSDictionary *a = [UINavigationBar appearance].titleTextAttributes;
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.backgroundColor = [UIColor clearColor];
    label.font = [UIFont boldSystemFontOfSize:20];
    label.textColor = a[UITextAttributeTextColor] ?: [UIColor whiteColor];
    label.shadowColor = a[UITextAttributeTextShadowColor] ?: [UIColor colorWithWhite:0 alpha:0.4];
    NSValue *offset = a[UITextAttributeTextShadowOffset];
    label.shadowOffset = offset ? CGSizeMake([offset UIOffsetValue].horizontal, [offset UIOffsetValue].vertical) : CGSizeMake(0, -1);
    [label sizeToFit];
    return label;
}

// The plain title; in winter (1.6.3) a Christmas tree before "Chats" (as the
// title's view: the title itself is the Back button in a chat).
- (void)plainTitle {
    if (![RGTheme snowNow] || ![self.title isEqualToString:RGL(@"Chats")]) { self.navigationItem.titleView = nil; return; }
    if ([self.navigationItem.titleView isKindOfClass:[UILabel class]]) return;
    self.navigationItem.titleView = [self barLabel:[@"\U0001F384 " stringByAppendingString:RGL(@"Chats")]];
}

// 1.14.0: Unread chats first turned on or off: the list asked again.
- (void)orderChanged {
    self.rgVersion = nil;
    [self load:YES];
}

- (void)snowChanged {
    [self plainTitle];
    if (self.isViewLoaded && self.view.window) [self placeSnow];
}

- (void)placeSnow {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if ([RGTheme snowNow] && [self.title isEqualToString:RGL(@"Chats")]) [RGSnow showIn:bar];
    else [RGSnow removeFrom:bar];
}

- (void)showTitle:(NSString *)text {
    if (!text) { [self plainTitle]; return; }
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
    if (self.rgLoading && self.rgStale) [self showTitle:RGL(@"Updating...")];
}

// force: ask for the whole list even if the version didn't change.
- (void)load:(BOOL)force {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chats?n=%ld", (long)self.rgCount];
    if (self.rgList) path = [path stringByAppendingFormat:@"&%@", self.rgList];
    if ([RGTheme unreadFirst]) path = [path stringByAppendingString:@"&unread=1"];   // (1.14.0)
    if (!force && self.rgVersion) path = [path stringByAppendingFormat:@"&v=%@", self.rgVersion];
    NSInteger asked = self.rgCount;
    NSString *list = self.rgList;
    // (Only when it takes a moment: a load failing at once without a
    // connection doesn't flash it.)
    if (self.rgStale) [self performSelector:@selector(showUpdating) withObject:nil afterDelay:0.4];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgLoading = NO;
        if (self.rgRefreshWanted) {
            self.rgRefreshWanted = NO;
            [self load:YES];
            return;
        }
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showUpdating) object:nil];
        if (status == 0) {
            self.rgStale = self.rgOffline = YES;
            [self showTitle:RGL(@"Waiting for network...")];
        } else if (status == 204 || [json isKindOfClass:[NSDictionary class]]) {
            self.rgStale = self.rgOffline = NO;
            [self showTitle:nil];
        } else if (!self.rgOffline) {
            [self showTitle:nil];
        }
        if (![json isKindOfClass:[NSDictionary class]] || status == 401) [self.refreshControl endRefreshing];
        if (list != self.rgList && ![list isEqual:self.rgList]) return;   // (another tab meanwhile: it has its own request)
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate sessionLost];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgChats.count) self.rgStatus.text = error ?: RGL(@"Couldn't load the chats.");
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
    return self.rgScrolling || self.tableView.isDecelerating || self.rgDrag.active;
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
    [self.refreshControl endRefreshing];   // (1.10.4: once the list is new)
    NSArray *chats = [json[@"chats"] isKindOfClass:[NSArray class]] ? json[@"chats"] : @[];
    [self takeLists:json];
    [self swapChats:[self withArchiveRow:chats]];
    if (self.rgSlideIn && chats.count) [self slideRowsIn];   // (1.7.1: a folder swipe's rows)
    // (All is kept with its tabs and archive row; 1.14.0: folders and the
    // archive too, for good.)
    if (self.rgList) {
        NSMutableArray *rows = [NSMutableArray array];
        for (id c in chats) {
            if (![c isKindOfClass:[NSDictionary class]]) continue;
            NSMutableDictionary *row = [c mutableCopy];
            for (NSString *k in [c allKeys]) if (c[k] == [NSNull null]) [row removeObjectForKey:k];
            [rows addObject:row];
        }
        [RGCache saveList:self.rgList answer:@{ @"chats": rows, @"hasMore": @([json[@"hasMore"] boolValue]) }];
    } else {
        NSMutableDictionary *keep = [@{ @"chats": chats, @"hasMore": @([json[@"hasMore"] boolValue]) } mutableCopy];
        if ([json[@"folders"] isKindOfClass:[NSArray class]]) keep[@"folders"] = json[@"folders"];
        if ([json[@"archive"] isKindOfClass:[NSDictionary class]]) keep[@"archive"] = json[@"archive"];
        [RGCache saveChatList:keep];
    }
    self.rgVersion = [json[@"version"] description];
    self.rgHasMore = [json[@"hasMore"] boolValue];
    self.rgStatus.text = self.rgHasMore ? RGL(@"Loading chats...") : (self.rgChats.count ? @"" : RGL(@"No chats yet."));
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
    if (scrollView.isDragging) [self unlightRow];   // (a scroll, not a tap: 1.14.1)
    [self placeHeader];
    // Still for 150 ms (also with a finger resting on it): settled.
    self.rgScrolling = YES;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(scrollQuiet) object:nil];
    [self performSelector:@selector(scrollQuiet) withObject:nil afterDelay:0.15 inModes:@[NSRunLoopCommonModes]];
    // Near the end: ask for the next batch.
    CGFloat left = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if (self.rgHasMore && !self.rgLoading && left < kRGChatRowHeight * 8 && self.rgCount <= (NSInteger)self.rgChats.count) {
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
    if (section == kChatsSection) return self.rgFoundChats.count ? RGL(@"Chats") : nil;
    if (section == kMessagesSection) return self.rgFoundMessages.count ? RGL(@"Messages") : nil;
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isResults:tableView] && (indexPath.section == kStatusSection || indexPath.section == kMoreSection)) return 48;
    if ([self isResults:tableView] && indexPath.section == kChatsSection) return kRGSearchRowHeight;   // (1.13.2)
    return kRGChatRowHeight;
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
        if (self.rgSearchState == 1) return [self statusCell:tableView text:RGL(@"Searching...") spinning:YES];
        if (self.rgSearchState == 3) return [self statusCell:tableView text:self.rgSearchError ?: RGL(@"Search failed. Tap to try again.") spinning:NO];
        return [self statusCell:tableView text:RGL(@"No results") spinning:NO];
    }
    if ([self isResults:tableView] && indexPath.section == kMoreSection) {
        [self searchMore];
        return [self statusCell:tableView text:RGL(@"Loading more...") spinning:YES];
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
    if (tableView == self.tableView) [self unlightRow];
    if ([self isResults:tableView] && indexPath.section == kStatusSection) {
        if (self.rgSearchState == 3) [self startSearch];   // try again
        return;
    }
    // (1.14.1) The row the finger is really on: after a peek (the card
    // came while the finger was still on the held row) iOS 6's table kept
    // that row as touched, and the next tap anywhere selected it, opening
    // the chat just peeked.
    if (tableView == self.tableView && self.rgTouchKnown) {
        NSIndexPath *real = [tableView indexPathForRowAtPoint:self.rgTouchAt];
        if (real && ![real isEqual:indexPath] && real.section == indexPath.section && real.row < (NSInteger)self.rgChats.count) {
            [tableView deselectRowAtIndexPath:real animated:YES];
            indexPath = real;
        }
    }
    NSDictionary *chat = [self chatAt:indexPath in:tableView];
    if (!chat) return;
    if ([chat[@"archive"] boolValue]) {
        [self.navigationController pushViewController:[[RGChatListViewController alloc] initArchive:YES] animated:YES];
        return;
    }
    // (1.13.2) A chat found goes into the recent searches.
    if ([self isResults:tableView] && (indexPath.section == kChatsSection || indexPath.section == kMessagesSection)) [RGRecentSearches note:chat];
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
    if (self.rgArchiveScreen || self.rgTabOrder) return;   // (not while a tab is dragged)
    NSArray *folders = [json[@"folders"] isKindOfClass:[NSArray class]] ? json[@"folders"] : @[];
    self.rgArchive = [json[@"archive"] isKindOfClass:[NSDictionary class]] ? json[@"archive"] : nil;
    NSInteger allUnread = [json[@"allUnread"] integerValue];
    if (![folders isEqual:self.rgFolders] || allUnread != self.rgAllUnread) {
        self.rgAllUnread = allUnread;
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
    // The server's count as it stands (the row it sent), as the base.
    NSInteger base = -1;
    for (NSDictionary *row in self.rgChats) {
        NSDictionary *c = [row[@"server"] isKindOfClass:[NSDictionary class]] ? row[@"server"] : row;
        if ([c[@"id"] isEqual:n.userInfo[@"chat"]]) { base = [c[@"unread"] integerValue]; break; }
    }
    if (base < 0) base = [n.userInfo[@"left"] integerValue];
    [[RGOutbox shared] noteRead:n.userInfo base:base];
    [self outboxChanged];
}

- (NSDictionary *)withRead:(NSDictionary *)c reads:(NSDictionary *)reads {
    return [[RGOutbox shared] shownRow:c thread:nil];   // (1.6.2: the rule lives there)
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
        m[@"who"] = [c[@"group"] boolValue] ? RGL(@"You") : @"";   // (1.6.2: groups only)
        m[@"label"] = @0;
        NSMutableDictionary *emoji = [c[@"emoji"] isKindOfClass:[NSDictionary class]] ? [c[@"emoji"] mutableCopy] : [NSMutableDictionary dictionary];
        emoji[@"preview"] = @[];
        emoji[@"who"] = @[];
        m[@"emoji"] = emoji;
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
    NSDictionary *row = @{ @"id": @"archive", @"archive": @YES, @"title": RGL(@"Archived Chats"),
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
    // (1.9.0) Where the tabs were scrolled: rebuilt (after a reorder, a
    // count change) they stay there instead of snapping to the left.
    CGFloat keptX = self.rgTabs ? self.rgTabs.contentOffset.x : -1;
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
    NSMutableArray *all = [NSMutableArray arrayWithObject:@{ @"id": @0, @"name": RGL(@"All") }];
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
        // (1.7.1) Its unread chats with notifications on, in a pill after
        // the name: blue on the folder shown, gray on the others.
        NSInteger unread = [fo[@"id"] integerValue] ? [fo[@"unread"] integerValue] : self.rgAllUnread;
        UILabel *pill = nil;
        if (unread > 0) {
            pill = [[UILabel alloc] init];
            pill.text = unread > 999 ? @"999+" : [NSString stringWithFormat:@"%ld", (long)unread];
            pill.font = [UIFont boldSystemFontOfSize:11];
            pill.textColor = RGColor(0xffffff, 0x1b2128);
            pill.textAlignment = NSTextAlignmentCenter;
            pill.backgroundColor = [UIColor clearColor];
            pill.layer.backgroundColor = (on ? RGColor(0x2481cc, 0x6fb0f0) : RGColor(0x9aa5b1, 0x6d7884)).CGColor;
            pill.layer.cornerRadius = 8;
            pill.userInteractionEnabled = NO;
            CGFloat pw = MAX(16, ceilf([pill.text sizeWithFont:pill.font].width) + 9);
            pill.frame = CGRectMake(w - 12 + 4, 11, pw, 16);
            w += pw + 4;
            b.titleEdgeInsets = UIEdgeInsetsMake(0, 0, 0, pw + 4);
        }
        b.frame = CGRectMake(x, 0, w, 38);
        if (pill) [b addSubview:pill];
        b.tag = [fo[@"id"] integerValue];
        [b addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        if (b.tag) {
            UILongPressGestureRecognizer *tabHold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(tabHeld:)];
            tabHold.minimumPressDuration = 0.35;
            [b addGestureRecognizer:tabHold];
        }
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
    CGFloat maxX = MAX(0, x + 6 - 320), offX = keptX >= 0 ? MIN(keptX, maxX) : 0;
    // (The folder shown stays in view.)
    if (current && CGRectGetMaxX(current.frame) > offX + 320) offX = MIN(maxX, current.frame.origin.x - 20);
    if (current && current.frame.origin.x < offX) offX = MAX(0, current.frame.origin.x - 20);
    tabs.contentOffset = CGPointMake(offX, 0);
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
    // (1.13.2: with nothing typed the tabs stay, dimmed: hidden, they left
    // an empty line.)
    BOOL searching = self.rgSearch.active && self.rgQuery.length;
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
    if (!self.rgSearch.active) [t bringSubviewToFront:box];   // (1.13.2: under iOS's dimming while searching)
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
    NSArray *kept = [RGCache list:list][@"chats"];   // (1.14.0: folders' too)
    self.rgChats = [self withArchiveRow:[kept isKindOfClass:[NSArray class]] ? kept : @[]];
    self.rgStatus.text = self.rgChats.count ? @"" : RGL(@"Loading chats...");
    [self.tableView reloadData];
    [self.tableView setContentOffset:CGPointMake(0, -self.tableView.contentInset.top) animated:NO];
    self.rgLoading = NO;   // (the answer for the old list is dropped)
    [self load:YES];
}

// Holding a folder tab (1.7.0) lifts it: dragged sideways, it moves
// among the folders (reorderChatFolders; All stays first); let go where
// it was, Edit Folder / New Folder as before.
- (void)tabHeld:(UILongPressGestureRecognizer *)g {
    UIButton *b = (UIButton *)g.view;
    UIScrollView *tabs = self.rgTabs;
    CGFloat x = [g locationInView:tabs].x;
    if (g.state == UIGestureRecognizerStateBegan) {
        self.rgTabOrder = [NSMutableArray array];
        for (UIView *v in tabs.subviews) if ([v isKindOfClass:[UIButton class]] && v.tag) [self.rgTabOrder addObject:v];
        [self.rgTabOrder sortUsingComparator:^NSComparisonResult(UIView *a, UIView *c) { return [@(a.frame.origin.x) compare:@(c.frame.origin.x)]; }];
        self.rgTabGrab = x - b.center.x;
        self.rgTabDragged = NO;
        // (Neither the tabs nor the list scroll meanwhile. Their pans are
        // paused, not scrollEnabled: that cancelled the hold itself.)
        tabs.panGestureRecognizer.enabled = NO;
        self.tableView.panGestureRecognizer.enabled = NO;
        [tabs bringSubviewToFront:b];
        [UIView animateWithDuration:0.15 animations:^{ b.transform = CGAffineTransformMakeScale(1.12f, 1.12f); b.alpha = 0.85f; }];
        return;
    }
    if (!self.rgTabOrder) return;
    if (g.state == UIGestureRecognizerStateChanged) {
        UIView *first = self.rgTabOrder.firstObject, *last = self.rgTabOrder.lastObject;
        CGFloat cx = MAX(CGRectGetMinX(first.frame) + 10, MIN(CGRectGetMaxX(last.frame) - 10, x - self.rgTabGrab));
        if (!self.rgTabDragged && fabsf(x - self.rgTabGrab - b.center.x) > 6) self.rgTabDragged = YES;
        if (!self.rgTabDragged) return;
        b.center = CGPointMake(cx, b.center.y);
        // Its place: after the tabs whose middle it passed.
        NSUInteger place = 0;
        for (UIView *v in self.rgTabOrder) if (v != b && v.center.x < cx) place++;
        if ([self.rgTabOrder indexOfObject:b] != place) {
            [self.rgTabOrder removeObject:b];
            [self.rgTabOrder insertObject:b atIndex:place];
            [UIView animateWithDuration:0.2 animations:^{ [self layTabsExcept:b]; }];
        }
        return;
    }
    // Ended / cancelled.
    NSArray *order = self.rgTabOrder;
    self.rgTabOrder = nil;
    tabs.panGestureRecognizer.enabled = YES;
    self.tableView.panGestureRecognizer.enabled = YES;
    BOOL dragged = self.rgTabDragged;
    [UIView animateWithDuration:0.2 animations:^{
        b.transform = CGAffineTransformIdentity;
        b.alpha = 1;
        [self layTabs:order];
    }];
    if (dragged) { [self saveFolderOrder:order]; return; }
    if (g.state != UIGestureRecognizerStateEnded) return;
    self.rgHeldFolder = b.tag;
    self.rgHeld = nil;
    [self sheet:nil actions:@[@[RGL(@"Edit Folder"), @"editFolder"], @[RGL(@"New Folder"), @"newFolder"]] destructive:nil];
}

// The folder tabs side by side in this order, after All.
- (void)layTabs:(NSArray *)order {
    CGFloat x = CGRectGetMinX([order.firstObject frame]);
    for (UIView *v in order) x = MIN(x, CGRectGetMinX(v.frame));
    for (UIView *v in order) {
        CGPoint c = v.center;
        c.x = x + v.bounds.size.width / 2;
        v.center = c;
        x += v.bounds.size.width;
    }
}

- (void)layTabsExcept:(UIView *)moving {
    // (From where the first folder's tab starts: All's end.)
    UIView *all = nil;
    for (UIView *v in self.rgTabs.subviews) if ([v isKindOfClass:[UIButton class]] && !v.tag) all = v;
    CGFloat x = all ? CGRectGetMaxX(all.frame) : 6;
    for (UIView *v in self.rgTabOrder) {
        if (v != moving) v.center = CGPointMake(x + v.bounds.size.width / 2, v.center.y);
        x += v.bounds.size.width;
    }
}

- (void)saveFolderOrder:(NSArray *)order {
    NSMutableArray *ids = [NSMutableArray array];
    for (UIView *v in order) [ids addObject:[@(v.tag) description]];
    // Shown in the new order at once (the server's comes with the next answer).
    NSMutableArray *folders = [NSMutableArray array];
    for (UIView *v in order) {
        for (NSDictionary *f in self.rgFolders) if ([f[@"id"] integerValue] == v.tag) [folders addObject:f];
    }
    if (folders.count == self.rgFolders.count) self.rgFolders = folders;
    [[RGAPI shared] post:@"/api/v1/folders/order" fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"ok"] boolValue]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't move it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            self.rgVersion = nil;
            [self load:YES];
            return;
        }
        [self buildTabs];
    }];
}

- (void)editFolder {
    [self.navigationController pushViewController:[[RGFolderViewController alloc] initWithFolder:self.rgHeldFolder chat:0] animated:YES];
}

- (void)newFolder {
    [self.navigationController pushViewController:[[RGFolderViewController alloc] initWithFolder:0 chat:[self.rgHeld[@"id"] longLongValue]] animated:YES];
}

#pragma mark - holding a chat (0.7.5)

// Holding a pinned chat (1.7.0) lifts it: dragged, it moves among the
// pins (setPinnedChats with the new order); let go where it was, the
// sheet opens as for any chat.
- (void)held:(UILongPressGestureRecognizer *)g {
    CGPoint point = [g locationInView:self.tableView];
    if (g.state == UIGestureRecognizerStateChanged) {
        if (self.rgDrag.active) [self.rgDrag move:point];
        return;
    }
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (!self.rgDrag.active) return;
        BOOL changed = self.rgDrag.changed;
        [self.rgDrag end];
        self.tableView.scrollEnabled = YES;
        if (changed) [self savePinOrder];
        else if (g.state == UIGestureRecognizerStateEnded) [self openHeld:[self.tableView indexPathForRowAtPoint:self.rgHoldStart]];
        [self performSelector:@selector(showPendingList) withObject:nil afterDelay:0.3];
        return;
    }
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSIndexPath *p = [self.tableView indexPathForRowAtPoint:point];
    if (!p || p.row >= (NSInteger)self.rgChats.count) return;
    // 1.10.2: the picture held: a peek at the chat (nothing marked read).
    NSDictionary *row = self.rgChats[p.row];
    if (point.x < 70 && ![row[@"archive"] boolValue] && ![row[@"forum"] boolValue] && [row[@"id"] longLongValue]) {
        [self peek:row at:p];
        return;
    }
    if ([self pinnedRow:p.row] && [self pinnedCount] > 1) {
        if (!self.rgDrag) {
            self.rgDrag = [[RGRowDrag alloc] initWithTable:self.tableView];
            __weak RGChatListViewController *weakSelf = self;
            self.rgDrag.canMove = ^BOOL(NSIndexPath *path) { return [weakSelf pinnedRow:path.row]; };
            self.rgDrag.moved = ^(NSInteger from, NSInteger to) {
                RGChatListViewController *me = weakSelf;
                NSMutableArray *rows = [me.rgChats mutableCopy];
                id row = rows[from];
                [rows removeObjectAtIndex:from];
                [rows insertObject:row atIndex:to];
                me.rgChats = rows;
            };
        }
        self.rgHoldStart = point;
        // (The finger moves the row, not the list.)
        if ([self.rgDrag begin:point]) { self.tableView.scrollEnabled = NO; return; }
    }
    [self openHeld:p];
}

// (1.7.0) The list's hold never starts over the search bar and folder
// tabs, which float over the rows: once it had, the tab's own hold (a
// drag, Edit Folder) couldn't start any more.
// (1.14.1) Every touch on the list passes the hold's delegate: where it
// began is noted, for didSelectRowAtIndexPath's check.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (g == self.rgHold) {
        self.rgTouchAt = [touch locationInView:self.tableView];
        self.rgTouchKnown = YES;
        [self unlightRow];
    }
    return YES;
}

// (1.14.1) The row under the finger, where the table names another (after
// a peek iOS 6's table kept the held row as touched: it lit and selected
// that one on the next tap).
- (NSIndexPath *)realRow:(NSIndexPath *)indexPath in:(UITableView *)tableView {
    if (tableView != self.tableView || !self.rgTouchKnown) return indexPath;
    NSIndexPath *real = [tableView indexPathForRowAtPoint:self.rgTouchAt];
    if (real && ![real isEqual:indexPath] && real.section == indexPath.section && real.row < (NSInteger)self.rgChats.count) return real;
    return indexPath;
}

- (BOOL)tableView:(UITableView *)tableView shouldHighlightRowAtIndexPath:(NSIndexPath *)indexPath {
    NSIndexPath *real = [self realRow:indexPath in:tableView];
    if ([real isEqual:indexPath]) return YES;
    [self unlightRow];
    [[tableView cellForRowAtIndexPath:real] setHighlighted:YES animated:NO];
    self.rgLitRow = real;
    return NO;
}

- (NSIndexPath *)tableView:(UITableView *)tableView willSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self realRow:indexPath in:tableView];
}

- (void)unlightRow {
    if (!self.rgLitRow) return;
    [[self.tableView cellForRowAtIndexPath:self.rgLitRow] setHighlighted:NO animated:YES];
    self.rgLitRow = nil;
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (g == self.rgSwipe) return [self swipeShouldBegin];
    if (g != self.rgHold) return YES;
    UIView *box = self.rgHeaderBox;
    return !(box && !box.hidden && CGRectContainsPoint(box.frame, [g locationInView:self.tableView]));
}

#pragma mark - swiping (1.7.1)

- (BOOL)folderSwipes {
    return [[RGTheme swipeAction] isEqual:@"folders"];
}

- (BOOL)swipeShouldBegin {
    if (self.rgSearch.active || self.rgDrag.active || self.rgTabOrder) return NO;
    UIPanGestureRecognizer *pan = self.rgSwipe;
    CGPoint v = [pan velocityInView:self.tableView];
    if (fabsf(v.x) < fabsf(v.y) * 1.5f) return NO;   // (a scroll)
    CGPoint p = [pan locationInView:self.tableView];
    UIView *box = self.rgHeaderBox;
    if (box && !box.hidden && CGRectContainsPoint(box.frame, p)) return NO;   // (the tabs scroll sideways)
    if ([self folderSwipes]) return self.rgFolders.count > 0 && !self.rgArchiveScreen;
    if (v.x > 0) return NO;   // (a chat's action: to the left)
    NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:p];
    if (!ip || ip.row >= (NSInteger)self.rgChats.count) return NO;
    NSDictionary *row = self.rgChats[ip.row];
    return [row[@"id"] isKindOfClass:[NSNumber class]] && ![row[@"archive"] boolValue];
}

- (void)swiped:(UIPanGestureRecognizer *)pan {
    CGFloat dx = [pan translationInView:self.tableView].x;
    if ([self folderSwipes]) {
        if (pan.state != UIGestureRecognizerStateEnded || fabsf(dx) < 50) return;
        [self stepFolder:dx < 0 ? 1 : -1];
        return;
    }
    if (pan.state == UIGestureRecognizerStateBegan) {
        NSIndexPath *ip = [self.tableView indexPathForRowAtPoint:[pan locationInView:self.tableView]];
        UITableViewCell *cell = ip ? [self.tableView cellForRowAtIndexPath:ip] : nil;
        if (!cell || ip.row >= (NSInteger)self.rgChats.count) return;
        self.rgHeld = self.rgChats[ip.row];
        self.rgSwipeCell = cell;
        NSArray *look = [self swipeLook:self.rgHeld];
        UIView *back = [[UIView alloc] initWithFrame:cell.bounds];
        back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        back.backgroundColor = look[1];
        UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(cell.bounds.size.width - 100, 0, 88, cell.bounds.size.height)];
        label.text = look[0];
        label.textAlignment = NSTextAlignmentRight;
        label.textColor = [UIColor whiteColor];
        label.font = [UIFont boldSystemFontOfSize:15];
        label.backgroundColor = [UIColor clearColor];
        [back addSubview:label];
        [cell insertSubview:back aboveSubview:cell.backgroundView];
        self.rgSwipeBack = back;
        cell.contentView.backgroundColor = RGColor(0xffffff, 0x1b2128);   // (else the color shows between the labels)
        return;
    }
    UITableViewCell *cell = self.rgSwipeCell;
    if (!cell) return;
    // Up to 100 pt freely, then slower.
    CGFloat x = MIN(0, dx);
    if (x < -100) x = -100 + (x + 100) / 3;
    if (pan.state == UIGestureRecognizerStateChanged) {
        cell.contentView.transform = CGAffineTransformMakeTranslation(x, 0);
        self.rgSwipeBack.alpha = MIN(1, -x / 70);
        return;
    }
    BOOL act = pan.state == UIGestureRecognizerStateEnded && x <= -70;
    UIView *back = self.rgSwipeBack;
    self.rgSwipeBack = nil;
    self.rgSwipeCell = nil;
    [UIView animateWithDuration:0.2 animations:^{
        cell.contentView.transform = CGAffineTransformIdentity;
    } completion:^(BOOL done) {
        [back removeFromSuperview];
        cell.contentView.backgroundColor = [UIColor clearColor];
    }];
    if (act) [self swipeAct:self.rgHeld];
}

// [title, color] of the swipe's action for a chat.
- (NSArray *)swipeLook:(NSDictionary *)row {
    NSString *a = [RGTheme swipeAction];
    if ([a isEqual:@"pin"]) return @[[row[@"pinned"] boolValue] ? RGL(@"Unpin") : RGL(@"Pin"), [RGFormat hex:0x4cae50]];
    if ([a isEqual:@"read"]) return @[[self looksUnread:row] ? RGL(@"Read") : RGL(@"Unread"), [RGFormat hex:0x3d95dd]];
    if ([a isEqual:@"archive"]) return @[self.rgArchiveScreen ? RGL(@"Unarchive") : RGL(@"Archive"), [RGFormat hex:0x8a96a3]];
    if ([a isEqual:@"mute"]) return @[[row[@"muted"] boolValue] ? RGL(@"Unmute") : RGL(@"Mute"), [RGFormat hex:0xef9a2c]];
    return @[RGL(@"Delete"), [RGFormat hex:0xe0453a]];
}

- (BOOL)looksUnread:(NSDictionary *)row {
    return [row[@"unread"] integerValue] > 0 || [row[@"marked"] boolValue];
}

- (void)swipeAct:(NSDictionary *)row {
    NSString *a = [RGTheme swipeAction];
    NSString *base = [NSString stringWithFormat:@"/api/v1/chat/%@/", row[@"id"]];
    void (^post)(NSString *, NSDictionary *) = ^(NSString *what, NSDictionary *fields) {
        [[RGAPI shared] post:[base stringByAppendingString:what] fields:fields done:^(NSInteger status, id json, NSString *error) {
            if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            self.rgVersion = nil;
            [self load:YES];
        }];
    };
    if ([a isEqual:@"pin"]) [self act:@"pin-chat" fields:@{ @"on": [row[@"pinned"] boolValue] ? @"0" : @"1" }];
    else if ([a isEqual:@"read"]) post(@"read-state", @{ @"read": [self looksUnread:row] ? @"1" : @"0" });
    else if ([a isEqual:@"archive"]) post(@"archive", @{ @"on": self.rgArchiveScreen ? @"0" : @"1" });
    else if ([a isEqual:@"mute"]) post(@"mute", @{ @"mute": [row[@"muted"] boolValue] ? @"0" : @"1" });
    else [self sheet:[NSString stringWithFormat:RGL(@"Delete %@? A group or channel is left."), [row[@"title"] description]]
              actions:@[@[RGL(@"Delete"), @"deleteHeld"]] destructive:nil];
}

- (void)deleteHeld {
    NSDictionary *row = self.rgHeld;
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%@/delete-chat", row[@"id"]] fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        self.rgVersion = nil;
        [self load:YES];
    }];
}

// The next (1) or previous (-1) folder tab, sliding in from that side.
- (void)stepFolder:(NSInteger)step {
    NSMutableArray *lists = [NSMutableArray arrayWithObject:[NSNull null]];
    for (NSDictionary *f in self.rgFolders) [lists addObject:[NSString stringWithFormat:@"folder=%@", f[@"id"]]];
    NSUInteger at = 0;
    for (NSUInteger i = 1; i < lists.count; i++) if ([lists[i] isEqual:self.rgList]) at = i;
    NSInteger to = (NSInteger)at + step;
    if (to < 0 || to >= (NSInteger)lists.count) return;
    // Only the rows move (the bar and tabs stay): a picture of the rows
    // shown slides out, and the next list's rows slide in when they come.
    UITableView *t = self.tableView;
    UIImageView *old = [self rowsPicture];
    id list = lists[to];
    [self showList:list == [NSNull null] ? nil : list named:nil];
    [self buildTabs];
    CGFloat w = t.bounds.size.width;
    if (old) {
        old.frame = CGRectMake(0, t.contentOffset.y, old.bounds.size.width, old.bounds.size.height);
        [t insertSubview:old belowSubview:self.rgHeaderBox];
        [UIView animateWithDuration:0.25 animations:^{
            old.frame = CGRectOffset(old.frame, step > 0 ? -w : w, 0);
        } completion:^(BOOL done) { [old removeFromSuperview]; }];
    }
    self.rgSlideIn = step;
    self.rgSlideAt = [NSDate timeIntervalSinceReferenceDate];
    if (self.rgChats.count) [self slideRowsIn];   // (All: its kept rows are here at once)
}

// The visible rows (not the header over them), as one picture.
- (UIImageView *)rowsPicture {
    UITableView *t = self.tableView;
    if (!t.visibleCells.count) return nil;
    CGSize size = t.bounds.size;
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    for (UITableViewCell *cell in t.visibleCells) {
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, cell.frame.origin.x, cell.frame.origin.y - t.contentOffset.y);
        [cell.layer renderInContext:c];
        CGContextRestoreGState(c);
    }
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    UIImageView *v = [[UIImageView alloc] initWithImage:image];
    v.userInteractionEnabled = NO;
    return v;
}

// The rows come in from the side a folder swipe went to (once, soon after).
- (void)slideRowsIn {
    NSInteger step = self.rgSlideIn;
    self.rgSlideIn = 0;
    if (!step || [NSDate timeIntervalSinceReferenceDate] - self.rgSlideAt > 3) return;
    CGFloat w = self.tableView.bounds.size.width;
    NSArray *cells = self.tableView.visibleCells;
    for (UITableViewCell *cell in cells) cell.transform = CGAffineTransformMakeTranslation(step > 0 ? w : -w, 0);
    [UIView animateWithDuration:0.25 animations:^{
        for (UITableViewCell *cell in cells) cell.transform = CGAffineTransformIdentity;
    }];
}

- (BOOL)pinnedRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)self.rgChats.count) return NO;
    NSDictionary *c = self.rgChats[row];
    return [c[@"pinned"] boolValue] && ![c[@"archive"] boolValue];
}

- (NSInteger)pinnedCount {
    NSInteger n = 0;
    for (NSInteger i = 0; i < (NSInteger)self.rgChats.count; i++) if ([self pinnedRow:i]) n++;
    return n;
}

- (void)savePinOrder {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)self.rgChats.count; i++) if ([self pinnedRow:i]) [ids addObject:[self.rgChats[i][@"id"] description]];
    NSMutableDictionary *fields = [@{ @"ids": [ids componentsJoinedByString:@","] } mutableCopy];
    // (The list shown: its own pins. rgList is "list=archive" / "folder=<id>".)
    NSArray *kv = [self.rgList componentsSeparatedByString:@"="];
    if (kv.count == 2) fields[kv[0]] = kv[1];
    [[RGAPI shared] post:@"/api/v1/pins/order" fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"ok"] boolValue])
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: RGL(@"Couldn't move it.") delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        self.rgVersion = nil;   // (the server's order, either way)
        [self load:YES];
    }];
}

- (void)peek:(NSDictionary *)chat at:(NSIndexPath *)path {
    RGPeekController *peek = [[RGPeekController alloc] initWithChat:chat over:self.view.window];
    __weak RGChatListViewController *weakSelf = self;
    // (The held row was still lit when the card came: it stayed lit.)
    peek.onDone = ^{
        UITableView *table = weakSelf.tableView;
        [[table cellForRowAtIndexPath:path] setHighlighted:NO animated:NO];
        [table deselectRowAtIndexPath:path animated:NO];
    };
    peek.onOpen = ^{
        [weakSelf.navigationController pushViewController:[RGChatViewController screenFor:chat] animated:YES];
    };
    [self presentViewController:peek animated:NO completion:nil];
}

- (void)openHeld:(NSIndexPath *)p {
    if (!p || p.row >= (NSInteger)self.rgChats.count) return;
    NSDictionary *chat = self.rgChats[p.row];
    self.rgHeld = chat;
    self.rgHeldFolder = 0;
    if ([chat[@"archive"] boolValue]) {
        [self sheet:RGL(@"Hidden, Archived Chats is in the menu.") actions:@[@[RGL(@"Hide"), @"hideArchive"]] destructive:nil];
        return;
    }
    // What's possible depends on the list shown (pins are per list).
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/lists%@", chat[@"id"], self.rgList ? [@"?" stringByAppendingString:self.rgList] : @""];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || self.rgHeld != chat) {
            if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        self.rgHeldLists = json;
        BOOL pinned = [json[@"pinned"] boolValue], archived = [json[@"archived"] boolValue];
        NSMutableArray *actions = [NSMutableArray array];
        [actions addObject:@[pinned ? RGL(@"Unpin") : RGL(@"Pin"), @"togglePin"]];
        // (1.7.0: no Move Up / Move Down: pinned chats are dragged.)
        [actions addObject:@[archived ? RGL(@"Unarchive") : RGL(@"Archive"), @"toggleArchive"]];
        [actions addObject:@[RGL(@"Add to Folder..."), @"folderSheet"]];
        // 1.10.2
        [actions addObject:@[[self looksUnread:chat] ? RGL(@"Mark as Read") : RGL(@"Mark as Unread"), @"toggleRead"]];
        [self sheet:[chat[@"title"] description] actions:actions destructive:nil];
    }];
}

// An action sheet whose buttons call methods of this screen.
- (void)sheet:(NSString *)title actions:(NSArray *)actions destructive:(NSString *)destructive {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:title delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    for (NSArray *a in actions) [sheet addButtonWithTitle:a[0]];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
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
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
            return;
        }
        [self load:YES];
    }];
}

- (void)togglePin { [self act:@"pin-chat" fields:@{ @"on": [self.rgHeldLists[@"pinned"] boolValue] ? @"0" : @"1" }]; }
- (void)moveUp { [self act:@"pin-move" fields:@{ @"dir": @"up" }]; }
- (void)moveDown { [self act:@"pin-move" fields:@{ @"dir": @"down" }]; }

- (void)toggleRead {
    NSDictionary *chat = self.rgHeld;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/read-state", chat[@"id"]];
    [[RGAPI shared] post:path fields:@{ @"read": [self looksUnread:chat] ? @"1" : @"0" } done:^(NSInteger status, id json, NSString *error) {
        if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        self.rgVersion = nil;
        [self load:YES];
    }];
}

- (void)toggleArchive {
    // (Not with the list's own name: archiving is the same from any list.)
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/archive", self.rgHeld[@"id"]];
    NSDictionary *fields = @{ @"on": [self.rgHeldLists[@"archived"] boolValue] ? @"0" : @"1" };
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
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
    [actions addObject:@[RGL(@"New Folder..."), @"newFolder"]];
    [self sheet:RGL(@"Add to Folder") actions:actions destructive:nil];
}

- (void)toggleFolder:(NSDictionary *)folder {
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/folder", self.rgHeld[@"id"]];
    NSDictionary *fields = @{ @"folder": [folder[@"id"] description], @"on": [folder[@"in"] boolValue] ? @"0" : @"1" };
    [[RGAPI shared] post:path fields:fields done:^(NSInteger status, id json, NSString *error) {
        if (error) [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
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
    tableView.rowHeight = kRGChatRowHeight;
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
    [self showRecent];
    [self placeHeader];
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
    [self showRecent];
}

// Recent searches while the box is empty, under the search bar.
- (void)showRecent {
    BOOL want = self.rgSearch.active && !self.rgQuery.length;
    if (!want) { self.rgRecent.table.hidden = YES; return; }
    UIView *host = self.navigationController.view ?: self.view;
    UISearchBar *bar = self.rgSearch.searchBar;
    CGFloat top = CGRectGetMaxY([bar convertRect:bar.bounds toView:host]);
    if (!self.rgRecent) {
        RGRecentSearches *r = [[RGRecentSearches alloc] init];
        UITableView *t = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
        t.rowHeight = kRGSearchRowHeight;
        t.backgroundColor = RGColor(0xffffff, 0x1b2128);
        t.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
        t.dataSource = r;
        t.delegate = r;
        t.scrollsToTop = NO;
        r.table = t;
        __weak RGChatListViewController *weakSelf = self;
        r.picked = ^(NSDictionary *chat) {
            RGChatListViewController *me = weakSelf;
            if (!me) return;
            [RGRecentSearches note:chat];
            [me.navigationController pushViewController:[RGChatViewController screenFor:chat] animated:YES];
        };
        r.held = ^(NSDictionary *chat) {
            RGChatListViewController *me = weakSelf;
            if (!me) return;
            me.rgRecentHeld = chat;
            [me sheet:nil actions:@[@[RGL(@"Remove from Recent"), @"removeRecent"]] destructive:nil];
        };
        self.rgRecent = r;
    }
    UITableView *t = self.rgRecent.table;
    [self.rgRecent reload];
    t.frame = CGRectMake(0, top, host.bounds.size.width, host.bounds.size.height - top);
    t.contentInset = UIEdgeInsetsMake(0, 0, 216, 0);   // (the keyboard)
    t.scrollIndicatorInsets = t.contentInset;
    t.hidden = !self.rgRecent.chats.count;
    if (t.superview != host) [host addSubview:t];
    [host bringSubviewToFront:t];
}

- (void)removeRecent {
    if (self.rgRecentHeld) [self.rgRecent remove:self.rgRecentHeld];
    self.rgRecentHeld = nil;
    if (!self.rgRecent.chats.count) self.rgRecent.table.hidden = YES;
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
    [self.rgRecent.table removeFromSuperview];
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
            self.rgSearchError = [(error ?: RGL(@"Search failed.")) stringByAppendingString:RGL(@" Tap to try again.")];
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
