#import "RGLang.h"
#import "RGJSON.h"
#import "RGTopicsViewController.h"
#import "RGTextView.h"
#import "RGAccounts.h"
#import "RGChatViewController.h"
#import "RGChatCell.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGMedia.h"
#import "RGTheme.h"
#import "RGCache.h"
#import "RGOutbox.h"

@interface RGTopicsViewController ()
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSArray *rgTopics;   // rows for RGChatCell
@property (nonatomic, strong) NSDictionary *rgLastList;   // 1.10.5: the last answer shown
@property (nonatomic, assign) BOOL rgShowHidden;          // pulled down: hidden topics too
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) BOOL rgLoading;
// 1.10.4: pulled down while a load ran (that one could be a 204): a full
// one after it, and the loader stays until its list shows.
@property (nonatomic, assign) BOOL rgRefreshWanted;
@property (nonatomic, strong) NSTimer *rgTimer;
@property (nonatomic, strong) UILabel *rgStatus;
@end

@implementation RGTopicsViewController

#pragma mark - kept and preloaded (1.4.3)

// Topics whose newest message was already asked for (not again and again).
static NSMutableDictionary *topicsTried;
// When each forum's topics were last preloaded: at most every 30 s (a busy
// forum changes all the time, and Telegram slows down many requests).
static NSMutableDictionary *forumsPreloadedAt;
static NSMutableDictionary *forumListsAskedAt;   // chat id -> when its topic list was asked for (1.4.4)
static BOOL forumsAsking;

+ (BOOL)mayPreload:(long long)chatId {
    if (!forumsPreloadedAt) forumsPreloadedAt = [NSMutableDictionary dictionary];
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - [forumsPreloadedAt[@(chatId)] doubleValue] < 30) return NO;
    forumsPreloadedAt[@(chatId)] = @(now);
    return YES;
}

// The newest messages of a forum's first topics (Telegram's order: pinned,
// then the latest), 5 at most, the ones whose newest isn't the one kept.
// (1.4.4) Topics whose newest message isn't the kept one, unread ones
// first: 3 a request, then the next 3 two seconds later, up to 12 a forum
// each time. Only the messages' data (text, previews, reactions): no
// media is loaded ahead. The server waits while the open chat asks.
+ (void)preloadTopicsOf:(long long)chatId list:(NSDictionary *)json {
    if (![self mayPreload:chatId]) return;
    if (!topicsTried) topicsTried = [NSMutableDictionary dictionary];
    NSMutableArray *unread = [NSMutableArray array], *rest = [NSMutableArray array];
    for (NSDictionary *t in RGArr(json[@"topics"])) {
        if (![t isKindOfClass:[NSDictionary class]]) continue;
        long long tid = [t[@"id"] longLongValue], last = [t[@"lastId"] longLongValue];
        NSString *thread = [NSString stringWithFormat:@"topic=%lld", tid];
        NSString *key = [NSString stringWithFormat:@"%lld:%lld", chatId, tid];
        if (!tid || !last || last == [RGCache newestId:chatId thread:thread] || [topicsTried[key] isEqual:t[@"lastId"]]) continue;
        [([t[@"unread"] integerValue] > 0 ? unread : rest) addObject:@{ @"key": key, @"last": t[@"lastId"] }];
    }
    NSArray *all = [unread arrayByAddingObjectsFromArray:rest];
    if (all.count > 12) all = [all subarrayWithRange:NSMakeRange(0, 12)];
    [self preloadTopics:all];
}

+ (void)preloadTopics:(NSArray *)todo {
    if (!todo.count) return;
    NSArray *now = [todo subarrayWithRange:NSMakeRange(0, MIN(3, todo.count))];
    NSArray *later = [todo subarrayWithRange:NSMakeRange(now.count, todo.count - now.count)];
    NSMutableArray *pairs = [NSMutableArray array];
    for (NSDictionary *t in now) {
        topicsTried[t[@"key"]] = t[@"last"];
        [pairs addObject:t[@"key"]];
    }
    [[RGAPI shared] get:[@"/api/v1/preload?topics=" stringByAppendingString:[pairs componentsJoinedByString:@","]] done:^(NSInteger status, id got, NSString *error) {
        // (The server was busy with another preload: these again in a while.)
        if ([got isKindOfClass:[NSDictionary class]] && [got[@"busy"] boolValue]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self preloadTopics:todo]; });
            return;
        }
        NSDictionary *topics = [got isKindOfClass:[NSDictionary class]] ? got[@"topics"] : nil;
        if (![topics isKindOfClass:[NSDictionary class]]) return;
        for (NSString *key in topics) {
            NSMutableDictionary *answer = [topics[key] isKindOfClass:[NSDictionary class]] ? [topics[key] mutableCopy] : nil;
            NSArray *parts = [key componentsSeparatedByString:@":"];
            if (!answer || parts.count != 2) continue;
            [answer removeObjectForKey:@"version"];   // (opening loads it fully)
            [RGCache saveChat:[parts[0] longLongValue] thread:[@"topic=" stringByAppendingString:parts[1]] answer:answer];
        }
        // (One that came back empty is asked again next time.)
        for (NSString *key in pairs) if (!topics[key]) [topicsTried removeObjectForKey:key];
        if (later.count) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self preloadTopics:later]; });
    }];
}

+ (void)keepList:(long long)chatId json:(NSDictionary *)json {
    NSMutableDictionary *keep = [json mutableCopy];
    [keep removeObjectForKey:@"version"];
    [RGCache saveTopics:chatId answer:keep];
}

+ (void)preloadForums:(NSArray *)ids {
    NSMutableArray *chatIds = [NSMutableArray array];
    for (NSString *key in ids) {
        if (!forumsPreloadedAt) forumsPreloadedAt = [NSMutableDictionary dictionary];
        if ([NSDate timeIntervalSinceReferenceDate] - [forumListsAskedAt[@([key longLongValue])] doubleValue] >= 60) [chatIds addObject:key];
    }
    // (1.4.4: noted when asked, one request at a time: it was noted only
    // after the answer, so every list refresh during a slow one asked again.)
    if (!chatIds.count || forumsAsking) return;
    if (!forumListsAskedAt) forumListsAskedAt = [NSMutableDictionary dictionary];
    for (NSString *key in chatIds) forumListsAskedAt[@([key longLongValue])] = @([NSDate timeIntervalSinceReferenceDate]);
    forumsAsking = YES;
    [[RGAPI shared] get:[@"/api/v1/preload?forums=" stringByAppendingString:[chatIds componentsJoinedByString:@","]] done:^(NSInteger status, id got, NSString *error) {
        forumsAsking = NO;
        NSDictionary *forums = [got isKindOfClass:[NSDictionary class]] ? got[@"forums"] : nil;
        if (![forums isKindOfClass:[NSDictionary class]]) return;
        for (NSString *key in forums) {
            NSDictionary *json = forums[key];
            if (![json isKindOfClass:[NSDictionary class]]) continue;
            [self keepList:[key longLongValue] json:json];
            [self preloadTopicsOf:[key longLongValue] list:json];
        }
    }];
}

- (void)showList:(NSDictionary *)json {
    if ([json[@"title"] isKindOfClass:[NSString class]]) self.title = json[@"title"];
    self.rgLastList = json;
    NSMutableArray *rows = [NSMutableArray array];
    // (1.10.5) Hidden topics (a hidden General) go on top once the list
    // was pulled down, like Telegram's.
    NSArray *hidden = self.rgShowHidden && [json[@"hidden"] isKindOfClass:[NSArray class]] ? json[@"hidden"] : @[];
    for (NSDictionary *t in [hidden arrayByAddingObjectsFromArray:RGArr(json[@"topics"])]) {
        if ([t isKindOfClass:[NSDictionary class]]) [rows addObject:[self rowFor:t]];
    }
    self.rgTopics = rows;
    self.rgStatus.text = rows.count ? @"" : RGL(@"No topics here.");
    [self.tableView reloadData];
}

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChat = chat;
        _rgTopics = @[];
        self.title = [chat[@"title"] isKindOfClass:[NSString class]] ? chat[@"title"] : RGL(@"Topics");
        // A topic's Back says "Topics", not the group's (long) name, which
        // pushed the topic's name off center.
        self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:RGL(@"Topics")
            style:UIBarButtonItemStyleBordered target:nil action:NULL];
    }
    return self;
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
    self.tableView.rowHeight = 72;
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.rgStatus = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    self.rgStatus.textAlignment = NSTextAlignmentCenter;
    self.rgStatus.textColor = [UIColor grayColor];
    self.rgStatus.backgroundColor = [UIColor clearColor];
    self.rgStatus.font = [UIFont systemFontOfSize:14];
    self.rgStatus.text = RGL(@"Loading topics...");
    self.tableView.tableFooterView = self.rgStatus;
    // Seen before (1.4.3): the kept list at once, then brought up to date.
    NSDictionary *kept = [RGCache topics:[self.rgChat[@"id"] longLongValue]];
    if (kept) [self showList:kept];
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    // Read counts on the phone first (1.6.2), like the chat list's.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(topicRead:) name:RGChatRead object:nil];
}

- (NSString *)threadOf:(NSDictionary *)row {
    return [NSString stringWithFormat:@"topic=%@", row[@"topic"]];
}

- (NSDictionary *)shownAt:(NSInteger)i {
    NSDictionary *row = self.rgTopics[i];
    return [[RGOutbox shared] shownRow:row thread:[self threadOf:row]];
}

- (void)topicRead:(NSNotification *)n {
    if (![n.userInfo[@"chat"] isEqual:self.rgChat[@"id"]] || ![n.userInfo[@"thread"] hasPrefix:@"topic="]) return;
    NSInteger base = -1;
    for (NSDictionary *row in self.rgTopics) {
        if ([[self threadOf:row] isEqual:n.userInfo[@"thread"]]) { base = [row[@"unread"] integerValue]; break; }
    }
    if (base < 0) return;
    [[RGOutbox shared] noteRead:n.userInfo base:base];
    if (self.isViewLoaded) [self.tableView reloadData];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [RGImages setFocus:@"list"];   // (1.4.4)
    [[RGMedia shared] setFocus:@"list"];
    [self load:YES];
    self.rgTimer = [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(poll) userInfo:nil repeats:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.rgTimer invalidate];
    self.rgTimer = nil;
}

- (void)poll {
    if ([UIApplication sharedApplication].applicationState != UIApplicationStateActive) return;
    if (self.tableView.isDragging || self.tableView.isDecelerating) return;
    [self load:NO];
}

- (void)refresh {
    if (!self.rgShowHidden) {
        self.rgShowHidden = YES;
        if (self.rgLastList) [self showList:self.rgLastList];
    }
    if (self.rgLoading) { self.rgRefreshWanted = YES; return; }
    [self load:YES];
}

- (void)load:(BOOL)force {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/topics", self.rgChat[@"id"]];
    if (!force && self.rgVersion) path = [path stringByAppendingFormat:@"?v=%@", self.rgVersion];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgLoading = NO;
        if (self.rgRefreshWanted) {
            self.rgRefreshWanted = NO;
            [self load:YES];
            return;
        }
        [self.refreshControl endRefreshing];
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate sessionLost];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgTopics.count) self.rgStatus.text = error ?: RGL(@"Couldn't load the topics.");
            return;
        }
        self.rgVersion = [json[@"version"] description];
        [self showList:json];
        long long chatId = [self.rgChat[@"id"] longLongValue];
        [RGTopicsViewController keepList:chatId json:json];
        [RGTopicsViewController preloadTopicsOf:chatId list:json];
    }];
}

// A topic as a chat row: its name (a lock when closed) and last message.
- (NSDictionary *)rowFor:(NSDictionary *)t {
    NSString *name = RGStr(t[@"name"]);
    long long tid = [t[@"id"] longLongValue];
    // No picture, like Telegram's topic rows; 1.20.0: a topic with a
    // custom emoji icon has it before its name (a stand-in character the
    // picture replaces, its range first and the name's after it).
    NSMutableDictionary *row = [t mutableCopy];
    NSString *title = [t[@"closed"] boolValue] ? [name stringByAppendingString:@" \U0001F512"] : name;
    NSString *icon = RGStrOrNil(t[@"iconPic"]);
    if (icon.length) {
        NSMutableDictionary *emoji = [RGDict(t[@"emoji"]) mutableCopy] ?: [NSMutableDictionary dictionary];
        id given = emoji[@"title"];
        NSArray *ranges = [given isKindOfClass:[NSArray class]] && [given count] ? given : [RGTextView emojiIn:title];
        NSMutableArray *moved = [NSMutableArray arrayWithObject:@[@0, @1, icon, @0]];
        for (NSArray *r in ranges) {
            if (![r isKindOfClass:[NSArray class]] || r.count < 4) continue;
            NSMutableArray *m = [r mutableCopy];
            m[0] = @([r[0] integerValue] + 2);
            [moved addObject:m];
        }
        emoji[@"title"] = moved;
        row[@"emoji"] = emoji;
        title = [@"\u25CF " stringByAppendingString:title];
    }
    row[@"title"] = title;
    row[@"noAvatar"] = @YES;
    row[@"topic"] = @(tid);
    row[@"id"] = self.rgChat[@"id"];
    return row;
}

#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgTopics.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RGChatCell *cell = [tableView dequeueReusableCellWithIdentifier:@"topic"];
    if (!cell) cell = [[RGChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"topic"];
    [cell showChat:[self shownAt:indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *t = [self shownAt:indexPath.row];
    // The group's row (its picture in the header), titled by the topic.
    NSMutableDictionary *chat = [self.rgChat mutableCopy];
    chat[@"title"] = RGStr(t[@"name"]);
    [chat removeObjectForKey:@"block"];   // (the topic's own comes with its answer)
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat thread:[NSString stringWithFormat:@"topic=%@", t[@"topic"]]
                                                                 lastRead:[t[@"lastRead"] longLongValue]];
    [self.navigationController pushViewController:vc animated:YES];
}

@end
