#import "RGViewers.h"
#import "RGTheme.h"
#import "RGAPI.h"
#import "RGImages.h"
#import "RGFormat.h"
#import "RGInfoViewController.h"

static NSString *str(id v) { return [v isKindOfClass:[NSString class]] ? v : @""; }

@interface RGViewersViewController ()
@property (nonatomic, assign) long long rgChat, rgMessage;
@property (nonatomic, strong) NSArray *rgViewers;   // nil: loading
@property (nonatomic, copy) NSString *rgError;
@end

@implementation RGViewersViewController

- (id)initWithChat:(long long)chatId message:(long long)messageId {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgChat = chatId;
        _rgMessage = messageId;
        self.title = @"Seen By";
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    NSString *path = [NSString stringWithFormat:@"/api/v1/chat/%lld/msg/%lld/viewers", self.rgChat, self.rgMessage];
    __weak RGViewersViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGViewersViewController *me = weakSelf;
        if (!me) return;
        NSArray *list = [json isKindOfClass:[NSDictionary class]] && [json[@"viewers"] isKindOfClass:[NSArray class]] ? json[@"viewers"] : nil;
        me.rgViewers = list ?: @[];
        me.rgError = list ? nil : (error ?: @"Couldn't load who read it.");
        [me.tableView reloadData];
    }];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgViewers.count ?: 1;   // (or a status line)
}

- (NSString *)titleFor:(NSInteger)section {
    NSUInteger n = self.rgViewers.count;
    return n ? [NSString stringWithFormat:@"Read by %lu", (unsigned long)n] : nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self titleFor:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self titleFor:section], YES);
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.rgViewers.count ? 52 : 44;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.rgViewers.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = !self.rgViewers ? @"Loading..." : self.rgError ?: @"Nobody has read it yet.";
        cell.textLabel.font = [UIFont systemFontOfSize:15];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.numberOfLines = 2;
        cell.textLabel.textColor = RGColor(0x8c8c8c, 0x8b96a2);
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *v = self.rgViewers[indexPath.row];
    NSString *name = str(v[@"name"]);
    cell.textLabel.text = name;
    cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
    NSTimeInterval date = [v[@"date"] doubleValue];
    cell.detailTextLabel.text = date > 0 ? [NSString stringWithFormat:@"%@ at %@", [RGFormat dayLabel:date], [RGFormat timeOfDay:date]] : @"";
    cell.detailTextLabel.font = [UIFont systemFontOfSize:13];
    cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
    NSString *url = str(v[@"photo"]);
    UIImage *pic = url.length ? [RGImages cachedCircle:url side:36] : nil;
    cell.imageView.image = pic ?: [RGFormat avatarForTitle:name colorId:(v[@"color"] ? [v[@"color"] integerValue] : -1)
        chatId:[v[@"id"] longLongValue] saved:NO side:36];
    if (url.length && !pic) {
        __weak UITableView *weakTable = tableView;
        [RGImages circle:url side:36 done:^(UIImage *image) { if (image) [weakTable reloadData]; }];
    }
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row >= self.rgViewers.count) return;
    NSDictionary *v = self.rgViewers[indexPath.row];
    [RGInfoViewController openSender:@{ @"senderId": v[@"id"] ?: @0 } from:self];
}

@end
