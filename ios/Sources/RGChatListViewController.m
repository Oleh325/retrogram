#import "RGChatListViewController.h"
#import "RGChatCell.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGChatViewController.h"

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
@end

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
    self.tableView.separatorColor = [UIColor colorWithWhite:0.85 alpha:1];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Log Out"
        style:UIBarButtonItemStyleBordered target:self action:@selector(askLogOut)];
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(pulled) forControlEvents:UIControlEventValueChanged];

    self.rgStatus = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    self.rgStatus.textAlignment = NSTextAlignmentCenter;
    self.rgStatus.textColor = [UIColor grayColor];
    self.rgStatus.font = [UIFont systemFontOfSize:14];
    self.rgStatus.text = @"Loading chats...";
    self.tableView.tableFooterView = self.rgStatus;

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh)
        name:UIApplicationWillEnterForegroundNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.tableView.delegate = nil; // (see RGChatViewController's dealloc)
    self.tableView.dataSource = nil;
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

- (void)pulled {
    [self load:YES];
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
        [self.refreshControl endRefreshing];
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
        NSArray *chats = json[@"chats"];
        self.rgChats = [chats isKindOfClass:[NSArray class]] ? chats : @[];
        self.rgVersion = [json[@"version"] description];
        self.rgHasMore = [json[@"hasMore"] boolValue];
        self.rgStatus.text = self.rgHasMore ? @"Loading chats..." : (self.rgChats.count ? @"" : @"No chats yet.");
        [self.tableView reloadData];
    }];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    // Near the end: ask for the next batch.
    CGFloat left = scrollView.contentSize.height - scrollView.contentOffset.y - scrollView.bounds.size.height;
    if (self.rgHasMore && !self.rgLoading && left < 72 * 8 && self.rgCount <= (NSInteger)self.rgChats.count) {
        self.rgCount += kMore;
        [self load:YES];
    }
}

#pragma mark - table

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgChats.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RGChatCell *cell = [tableView dequeueReusableCellWithIdentifier:@"chat"];
    if (!cell) cell = [[RGChatCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"chat"];
    [cell showChat:self.rgChats[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *chat = self.rgChats[indexPath.row];
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChatId:[chat[@"id"] longLongValue] title:chat[@"title"]];
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - log out

- (void)askLogOut {
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:@"Log out of Telegram on this phone?"
        delegate:self cancelButtonTitle:@"Cancel" destructiveButtonTitle:@"Log Out" otherButtonTitles:nil];
    [sheet showInView:self.view.window];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    if (index != sheet.destructiveButtonIndex) return;
    [self.rgTimer invalidate];
    [[RGAPI shared] post:@"/api/v1/logout" fields:@{} done:^(NSInteger status, id json, NSString *error) {
        if (error && status != 403) {
            [[[UIAlertView alloc] initWithTitle:nil message:error delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [(RGAppDelegate *)[UIApplication sharedApplication].delegate showLogin:[json isKindOfClass:[NSDictionary class]] ? json : nil];
    }];
}

@end
