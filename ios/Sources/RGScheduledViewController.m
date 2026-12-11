#import "RGScheduledViewController.h"
#import "RGChatViewController.h"
#import "RGMessageCell.h"
#import "RGPhotoViewer.h"
#import "RGMedia.h"
#import "RGAPI.h"
#import "RGFormat.h"
#import "RGTheme.h"
#import <MediaPlayer/MediaPlayer.h>
#import <QuartzCore/QuartzCore.h>

extern UIColor *RGChatBackground(void);

static const CGFloat kActionsH = 40;

// The bar under a bubble: Send Now and Delete, on the bubble's side.
@interface RGScheduledActionsCell : UITableViewCell
@property (nonatomic, strong) UIButton *rgSend, *rgDelete;
@end

@implementation RGScheduledActionsCell

- (UIButton *)button:(NSString *)title color:(UIColor *)color {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    b.backgroundColor = RGColor(0xffffff, 0x232c36);
    b.layer.cornerRadius = 14;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:color forState:UIControlStateNormal];
    [b setTitleColor:[color colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    [self.contentView addSubview:b];
    return b;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = self.contentView.backgroundColor = RGChatBackground();
        _rgSend = [self button:@"Send Now" color:RGColor(0x2a74c4, 0x8fc1f2)];
        _rgDelete = [self button:@"Delete" color:RGColor(0xd9383a, 0xff6b6b)];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat right = self.contentView.bounds.size.width - 12;
    CGFloat sw = MAX(92, ceilf([[self.rgSend titleForState:UIControlStateNormal] sizeWithFont:self.rgSend.titleLabel.font].width) + 28);
    self.rgSend.frame = CGRectMake(right - sw, 4, sw, 28);
    self.rgDelete.frame = CGRectMake(right - 92 - 8 - 72, 4, 72, 28);
}

@end

@interface RGScheduledViewController () <RGMessageCellDelegate>
@property (nonatomic, assign) long long rgChatId;
@property (nonatomic, strong) NSArray *rgRows;     // day lines, bubbles and their bars
@property (nonatomic, assign) BOOL rgBusy;
@property (nonatomic, assign) BOOL rgPinnedList;   // 1.2.0
@property (nonatomic, copy) NSString *rgPinsThread;  // 1.9.1: a topic's ("topic=<id>")
@end

@implementation RGScheduledViewController

- (id)initWithChat:(long long)chatId {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChatId = chatId;
        _rgRows = @[];
        self.title = @"Scheduled";
    }
    return self;
}

- (id)initPinnedInChat:(long long)chatId {
    return [self initPinnedInChat:chatId thread:nil];
}

- (id)initPinnedInChat:(long long)chatId thread:(NSString *)thread {
    if ((self = [self initWithChat:chatId])) {
        _rgPinnedList = YES;
        _rgPinsThread = [thread hasPrefix:@"topic="] ? [thread copy] : nil;
        self.title = @"Pinned";
    }
    return self;
}

- (void)dealloc {
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.backgroundColor = RGChatBackground();
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.contentInset = UIEdgeInsetsMake(4, 0, 8, 0);
    self.tableView.tableFooterView = [[UIView alloc] init];
    [self load];
}

- (void)load {
    __weak RGScheduledViewController *weakSelf = self;
    [[RGAPI shared] get:[NSString stringWithFormat:@"/api/v1/chat/%lld/%@%@", self.rgChatId, self.rgPinnedList ? @"pinned" : @"scheduled",
        self.rgPinnedList && self.rgPinsThread ? [@"?" stringByAppendingString:self.rgPinsThread] : @""] done:^(NSInteger status, id json, NSString *error) {
        RGScheduledViewController *me = weakSelf;
        if (!me) return;
        NSArray *list = [json isKindOfClass:[NSDictionary class]] && [json[@"messages"] isKindOfClass:[NSArray class]] ? json[@"messages"] : nil;
        if (!list) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Couldn't load them." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
            return;
        }
        [me show:list];
        if (me.onChange) me.onChange(list.count);
        if (!list.count) [me.navigationController popViewControllerAnimated:YES];
    }];
}

// Each message (an album as one) as its bubble, a date line where the day
// changes (dated by when it will be sent), and its Send Now / Delete.
- (void)show:(NSArray *)list {
    NSMutableArray *rows = [NSMutableArray array];
    NSInteger lastDay = NSIntegerMin;
    CGFloat width = self.tableView.bounds.size.width;
    for (NSDictionary *one in [RGChatViewController mergeAlbums:list]) {
        NSMutableDictionary *m = [one mutableCopy];
        if (!self.rgPinnedList) m[@"state"] = @"scheduled";   // (no ticks: not sent yet)
        NSTimeInterval at = [m[@"date"] doubleValue];
        NSInteger day = [RGFormat dayNumber:at];
        if (day != lastDay) {
            lastDay = day;
            NSMutableDictionary *d = [@{ @"kind": @"day", @"text": [RGFormat dayLabel:at] } mutableCopy];
            [RGMessageCell prepare:d width:width];
            [rows addObject:d];
        }
        NSMutableDictionary *r = [@{ @"kind": @"msg", @"msg": m, @"first": @YES, @"last": @YES, @"name": @NO, @"avatar": @NO } mutableCopy];
        [RGMessageCell prepare:r width:width];
        [rows addObject:r];
        NSArray *ids = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
        [rows addObject:@{ @"kind": @"actions", @"ids": ids }];
    }
    self.rgRows = rows;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.rgRows.count; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSMutableDictionary *r = self.rgRows[indexPath.row];
    if ([r[@"kind"] isEqual:@"actions"]) return kActionsH;
    return [RGMessageCell prepare:r width:tableView.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = self.rgRows[indexPath.row];
    if ([r[@"kind"] isEqual:@"actions"]) {
        RGScheduledActionsCell *cell = [tableView dequeueReusableCellWithIdentifier:@"a"];
        if (!cell) {
            cell = [[RGScheduledActionsCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"a"];
            if (self.rgPinnedList) {
                [cell.rgSend setTitle:@"Go to Message" forState:UIControlStateNormal];
                [cell.rgSend addTarget:self action:@selector(goTo:) forControlEvents:UIControlEventTouchUpInside];
                cell.rgDelete.hidden = YES;
            } else {
                [cell.rgSend addTarget:self action:@selector(sendNow:) forControlEvents:UIControlEventTouchUpInside];
                [cell.rgDelete addTarget:self action:@selector(remove:) forControlEvents:UIControlEventTouchUpInside];
            }
        }
        cell.rgSend.tag = cell.rgDelete.tag = indexPath.row;
        return cell;
    }
    RGMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"m"];
    if (!cell) {
        cell = [[RGMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"m"];
        cell.rgDelegate = self;
    }
    [cell showRow:r];
    return cell;
}

- (void)sendNow:(UIButton *)b { [self act:@"send" row:b.tag]; }

- (void)goTo:(UIButton *)b {
    if (b.tag >= (NSInteger)self.rgRows.count) return;
    NSArray *ids = self.rgRows[b.tag][@"ids"];
    long long mid = [ids.firstObject longLongValue];
    void (^go)(long long) = self.onGoTo;
    [self.navigationController popViewControllerAnimated:YES];
    if (go && mid) go(mid);
}
- (void)remove:(UIButton *)b { [self act:@"delete" row:b.tag]; }

- (void)act:(NSString *)action row:(NSInteger)row {
    if (self.rgBusy || row >= (NSInteger)self.rgRows.count) return;
    NSArray *ids = self.rgRows[row][@"ids"];
    if (!ids.count) return;
    self.rgBusy = YES;
    __weak RGScheduledViewController *weakSelf = self;
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/scheduled/%@/%@", self.rgChatId, ids.firstObject, action]
        fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        RGScheduledViewController *me = weakSelf;
        if (!me) return;
        me.rgBusy = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            [[[UIAlertView alloc] initWithTitle:nil message:error ?: @"Try again." delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
        }
        [me load];
    }];
}

#pragma mark - the bubbles' taps

- (void)messageCell:(RGMessageCell *)cell openPhoto:(NSDictionary *)photo image:(UIImage *)image {
    NSString *full = [photo[@"full"] length] ? photo[@"full"] : photo[@"src"];
    [self presentViewController:[[RGPhotoViewer alloc] initWithChat:self.rgChatId msg:0 full:full placeholder:image] animated:YES completion:nil];
}

- (void)messageCell:(RGMessageCell *)cell play:(NSDictionary *)media file:(NSString *)file {
    NSString *kind = media[@"kind"];
    if (!file || !([kind isEqual:@"video"] || [kind isEqual:@"note"] || [kind isEqual:@"gif"])) return;
    if (![kind isEqual:@"gif"]) [[RGMedia shared] activate];
    [self presentMoviePlayerViewControllerAnimated:[[MPMoviePlayerViewController alloc] initWithContentURL:[NSURL fileURLWithPath:file]]];
}

- (void)messageCell:(RGMessageCell *)cell openLink:(NSString *)kind value:(NSString *)value {
    if (![kind isEqualToString:@"url"]) return;
    NSString *u = [value rangeOfString:@"://"].location == NSNotFound ? [@"http://" stringByAppendingString:value] : value;
    NSURL *url = [NSURL URLWithString:u];
    NSString *scheme = url.scheme.lowercaseString;
    if (url && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) [[UIApplication sharedApplication] openURL:url];
}

- (void)messageCell:(RGMessageCell *)cell jumpTo:(long long)messageId {}
- (void)messageCell:(RGMessageCell *)cell openComments:(long long)postId {}
- (void)messageCell:(RGMessageCell *)cell react:(NSString *)emoji message:(long long)messageId on:(BOOL)on {}
- (void)messageCell:(RGMessageCell *)cell openSender:(NSDictionary *)message {}

@end
