#import "RGTopicsViewController.h"
#import "RGChatViewController.h"
#import "RGChatCell.h"
#import "RGAPI.h"
#import "RGAppDelegate.h"
#import "RGFormat.h"
#import "RGImages.h"
#import "RGTheme.h"

@interface RGTopicsViewController ()
@property (nonatomic, strong) NSDictionary *rgChat;
@property (nonatomic, strong) NSArray *rgTopics;   // rows for RGChatCell
@property (nonatomic, copy) NSString *rgVersion;
@property (nonatomic, assign) BOOL rgLoading;
@property (nonatomic, strong) NSTimer *rgTimer;
@property (nonatomic, strong) UILabel *rgStatus;
@end

@implementation RGTopicsViewController

- (id)initWithChat:(NSDictionary *)chat {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChat = chat;
        _rgTopics = @[];
        self.title = [chat[@"title"] isKindOfClass:[NSString class]] ? chat[@"title"] : @"Topics";
        // A topic's Back says "Topics", not the group's (long) name, which
        // pushed the topic's name off center.
        self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Topics"
            style:UIBarButtonItemStyleBordered target:nil action:NULL];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 72;
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.rgStatus = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    self.rgStatus.textAlignment = NSTextAlignmentCenter;
    self.rgStatus.textColor = [UIColor grayColor];
    self.rgStatus.backgroundColor = [UIColor clearColor];
    self.rgStatus.font = [UIFont systemFontOfSize:14];
    self.rgStatus.text = @"Loading topics...";
    self.tableView.tableFooterView = self.rgStatus;
    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
}

- (void)dealloc {
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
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
    [self load:YES];
}

- (void)load:(BOOL)force {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%@/topics", self.rgChat[@"id"]];
    if (!force && self.rgVersion) path = [path stringByAppendingFormat:@"?v=%@", self.rgVersion];
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        self.rgLoading = NO;
        [self.refreshControl endRefreshing];
        if (status == 401) {
            [(RGAppDelegate *)[UIApplication sharedApplication].delegate showLogin:nil];
            return;
        }
        if (status == 204) return;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            if (!self.rgTopics.count) self.rgStatus.text = error ?: @"Couldn't load the topics.";
            return;
        }
        self.rgVersion = [json[@"version"] description];
        if ([json[@"title"] isKindOfClass:[NSString class]]) self.title = json[@"title"];
        NSMutableArray *rows = [NSMutableArray array];
        for (NSDictionary *t in [json[@"topics"] isKindOfClass:[NSArray class]] ? json[@"topics"] : @[]) {
            [rows addObject:[self rowFor:t]];
        }
        self.rgTopics = rows;
        self.rgStatus.text = rows.count ? @"" : @"No topics here.";
        [self.tableView reloadData];
    }];
}

// A topic as a chat row: its name (a lock when closed) and last message.
- (NSDictionary *)rowFor:(NSDictionary *)t {
    NSString *name = [t[@"name"] isKindOfClass:[NSString class]] ? t[@"name"] : @"";
    long long tid = [t[@"id"] longLongValue];
    // No picture, like Telegram's topic rows (their custom emoji come later).
    NSMutableDictionary *row = [t mutableCopy];
    row[@"title"] = [t[@"closed"] boolValue] ? [name stringByAppendingString:@" \U0001F512"] : name;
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
    [cell showChat:self.rgTopics[indexPath.row]];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *t = self.rgTopics[indexPath.row];
    // The group's row (its picture in the header), titled by the topic.
    NSMutableDictionary *chat = [self.rgChat mutableCopy];
    chat[@"title"] = [t[@"name"] isKindOfClass:[NSString class]] ? t[@"name"] : @"";
    [chat removeObjectForKey:@"block"];   // (the topic's own comes with its answer)
    RGChatViewController *vc = [[RGChatViewController alloc] initWithChat:chat thread:[NSString stringWithFormat:@"topic=%@", t[@"topic"]]];
    [self.navigationController pushViewController:vc animated:YES];
}

@end
