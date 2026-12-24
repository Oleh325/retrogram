#import "RGLang.h"
#import "RGFiles.h"
#import "RGAppearance.h"
#import "RGAlert.h"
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

// 1.12.1: no buttons under the bubbles any more: a tap on one opens its
// options (like a message in the chat).
@interface RGScheduledViewController () <RGMessageCellDelegate, UIActionSheetDelegate>
@property (nonatomic, assign) long long rgChatId;
@property (nonatomic, strong) NSArray *rgRows;     // day lines, bubbles and their bars
@property (nonatomic, assign) BOOL rgBusy;
@property (nonatomic, assign) BOOL rgPinnedList;   // 1.2.0
@property (nonatomic, copy) NSString *rgPinsThread;  // 1.9.1: a topic's ("topic=<id>")
@property (nonatomic, strong) NSArray *rgSheetIds;   // the tapped message's (an album: all)
@end

@implementation RGScheduledViewController

- (id)initWithChat:(long long)chatId {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgChatId = chatId;
        _rgRows = @[];
        self.title = RGL(@"Scheduled");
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
        self.title = RGL(@"Pinned");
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
    self.tableView.backgroundView = [[RGBackdrop alloc] initWithFrame:self.tableView.bounds];   // (1.19.0)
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
            RGAlert(nil, error ?: RGL(@"Couldn't load them."));
            return;
        }
        [me show:list];
        if (me.onChange) me.onChange(list.count);
        if (!list.count) [me.navigationController popViewControllerAnimated:YES];
    }];
}

// Each message (an album as one) as its bubble, a date line where the day
// changes (scheduled ones dated by when they'll be sent); bubbles of one
// sender in a row make a group, like in the chat.
- (void)show:(NSArray *)list {
    NSMutableArray *rows = [NSMutableArray array];
    NSInteger lastDay = NSIntegerMin;
    CGFloat width = self.tableView.bounds.size.width;
    NSMutableDictionary *prev = nil;
    for (NSDictionary *one in [RGChatViewController mergeAlbums:list]) {
        NSMutableDictionary *m = [one mutableCopy];
        if (!self.rgPinnedList) m[@"state"] = @"scheduled";   // (no ticks: not sent yet)
        NSTimeInterval at = [m[@"date"] doubleValue];
        NSInteger day = [RGFormat dayNumber:at];
        BOOL newDay = day != lastDay;
        if (newDay) {
            lastDay = day;
            NSMutableDictionary *d = [@{ @"kind": @"day", @"text": [RGFormat dayLabel:at] } mutableCopy];
            [rows addObject:d];
        }
        NSDictionary *pm = prev[@"msg"];
        BOOL joins = prev && !newDay && [pm[@"out"] boolValue] == [m[@"out"] boolValue] &&
            [pm[@"senderId"] isEqual:m[@"senderId"]] && ![m[@"service"] isKindOfClass:[NSDictionary class]];
        if (joins) prev[@"last"] = @NO;
        NSMutableDictionary *r = [@{ @"kind": @"msg", @"msg": m, @"first": @(!joins), @"last": @YES, @"name": @NO, @"avatar": @NO } mutableCopy];
        r[@"ids"] = [m[@"ids"] isKindOfClass:[NSArray class]] ? m[@"ids"] : @[m[@"id"] ?: @0];
        [rows addObject:r];
        prev = r;
    }
    for (NSMutableDictionary *r in rows) [RGMessageCell prepare:r width:width];
    self.rgRows = rows;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.rgRows.count; }

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSMutableDictionary *r = self.rgRows[indexPath.row];
    return [RGMessageCell prepare:r width:tableView.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NSDictionary *r = self.rgRows[indexPath.row];
    RGMessageCell *cell = [tableView dequeueReusableCellWithIdentifier:@"m"];
    if (!cell) {
        cell = [[RGMessageCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"m"];
        cell.rgDelegate = self;
    }
    [cell showRow:r];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    NSDictionary *r = indexPath.row < (NSInteger)self.rgRows.count ? self.rgRows[indexPath.row] : nil;
    NSArray *ids = r[@"ids"];
    if (!ids.count || self.rgBusy) return;
    self.rgSheetIds = ids;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    if (self.rgPinnedList) {
        [sheet addButtonWithTitle:RGL(@"Go to Message")];
        sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Unpin")];
    } else {
        [sheet addButtonWithTitle:RGL(@"Send Now")];
        sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Delete")];
    }
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    [sheet showInView:self.view];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    NSArray *ids = self.rgSheetIds;
    self.rgSheetIds = nil;
    if (index < 0 || index == sheet.cancelButtonIndex || !ids.count) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    if ([title isEqualToString:RGL(@"Go to Message")]) {
        void (^go)(long long) = self.onGoTo;
        [self.navigationController popViewControllerAnimated:YES];
        if (go) go([ids.firstObject longLongValue]);
    } else if ([title isEqualToString:RGL(@"Unpin")]) {
        [self unpin:[ids.firstObject longLongValue]];
    } else {
        [self act:[title isEqualToString:RGL(@"Send Now")] ? @"send" : @"delete" ids:ids];
    }
}

- (void)unpin:(long long)mid {
    self.rgBusy = YES;
    __weak RGScheduledViewController *weakSelf = self;
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/pin", self.rgChatId] fields:@{ @"msg": @(mid), @"pin": @"0" }
                    done:^(NSInteger status, id json, NSString *error) {
        RGScheduledViewController *me = weakSelf;
        if (!me) return;
        me.rgBusy = NO;
        if (error) RGAlert(nil, error);
        [me load];
    }];
}

- (void)act:(NSString *)action ids:(NSArray *)ids {
    if (self.rgBusy || !ids.count) return;
    self.rgBusy = YES;
    __weak RGScheduledViewController *weakSelf = self;
    [[RGAPI shared] post:[NSString stringWithFormat:@"/api/v1/chat/%lld/scheduled/%@/%@", self.rgChatId, ids.firstObject, action]
        fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        RGScheduledViewController *me = weakSelf;
        if (!me) return;
        me.rgBusy = NO;
        if (error || ![json isKindOfClass:[NSDictionary class]]) {
            RGAlert(nil, error ?: RGL(@"Try again."));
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
    RGPhotoViewer *pictures = [kind isEqual:@"file"] ? [RGPhotoViewer imageFileViewer:media] : nil;   // (1.21.1)
    if (pictures) { [self presentViewController:pictures animated:YES completion:nil]; return; }
    if (!file || !([kind isEqual:@"video"] || [kind isEqual:@"note"] || [kind isEqual:@"gif"])) return;
    if (![kind isEqual:@"gif"]) [[RGMedia shared] activate];
    [self presentMoviePlayerViewControllerAnimated:[[MPMoviePlayerViewController alloc] initWithContentURL:[NSURL fileURLWithPath:file]]];
}

- (void)messageCell:(RGMessageCell *)cell openLink:(NSString *)kind value:(NSString *)value {
    if (![kind isEqualToString:@"url"]) return;
    if ([RGLinks isTelegramLink:value]) { [RGLinks open:value in:self.navigationController]; return; }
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
