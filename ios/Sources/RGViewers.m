#import "RGLang.h"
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
@property (nonatomic, assign) BOOL rgReactors;   // (1.11.0) who reacted, not who read
@property (nonatomic, copy) NSString *rgNext;    // more of them from here ('' / nil: no more)
@property (nonatomic, assign) BOOL rgLoading;
@end

@implementation RGViewersViewController

- (id)initWithChat:(long long)chatId message:(long long)messageId {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        _rgChat = chatId;
        _rgMessage = messageId;
        self.title = RGL(@"Seen By");
    }
    return self;
}

- (id)initReactorsInChat:(long long)chatId message:(long long)messageId {
    if ((self = [self initWithChat:chatId message:messageId])) {
        _rgReactors = YES;
        self.title = RGL(@"Reactions");
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    [self loadMore];
}

- (void)loadMore {
    if (self.rgLoading) return;
    self.rgLoading = YES;
    NSString *path = self.rgReactors
        ? [NSString stringWithFormat:@"/api/v1/chat/%lld/msg/%lld/reactors?offset=%@", self.rgChat, self.rgMessage,
            [self.rgNext ?: @"" stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: @""]
        : [NSString stringWithFormat:@"/api/v1/chat/%lld/msg/%lld/viewers", self.rgChat, self.rgMessage];
    __weak RGViewersViewController *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGViewersViewController *me = weakSelf;
        if (!me) return;
        me.rgLoading = NO;
        NSString *key = me.rgReactors ? @"people" : @"viewers";
        NSArray *list = [json isKindOfClass:[NSDictionary class]] && [json[key] isKindOfClass:[NSArray class]] ? json[key] : nil;
        if (list) {
            me.rgViewers = [(me.rgViewers ?: @[]) arrayByAddingObjectsFromArray:list];
            me.rgNext = [json[@"next"] isKindOfClass:[NSString class]] ? json[@"next"] : nil;
        } else if (!me.rgViewers) {
            me.rgViewers = @[];
            me.rgError = error ?: (me.rgReactors ? RGL(@"Couldn't load who reacted.") : RGL(@"Couldn't load who read it."));
        }
        [me.tableView reloadData];
    }];
}

// (More near the end of who reacted.)
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
    if (self.rgNext.length && indexPath.row + 10 >= (NSInteger)self.rgViewers.count) [self loadMore];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgViewers.count ?: 1;   // (or a status line)
}

- (NSString *)titleFor:(NSInteger)section {
    NSUInteger n = self.rgViewers.count;
    if (self.rgReactors) return n && !self.rgNext.length ? RGPlural(n, @"%ld reaction", @"%ld reactions") : nil;
    return n ? [NSString stringWithFormat:RGL(@"Read by %lu"), (unsigned long)n] : nil;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView([self titleFor:section], YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return RGGroupTitleHeight([self titleFor:section], YES);
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.rgViewers.count ? 52 : 44;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (!self.rgViewers.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.text = !self.rgViewers ? RGL(@"Loading...") : self.rgError ?: (self.rgReactors ? RGL(@"No reactions.") : RGL(@"Nobody has read it yet."));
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
    cell.detailTextLabel.text = date > 0 ? [NSString stringWithFormat:RGL(@"%@ at %@"), [RGFormat dayLabel:date], [RGFormat timeOfDay:date]] : @"";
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
    if (self.rgReactors) {
        // The reaction at the right: its picture (else the emoji itself).
        UIImageView *emoji = [[UIImageView alloc] initWithFrame:CGRectMake(0, 0, 24, 24)];
        NSString *pic = str(v[@"pic"]);
        UIImage *got = pic.length ? [RGImages cachedSticker:pic size:CGSizeMake(24, 24)] : nil;
        if (got) emoji.image = got;
        else if (pic.length) {
            __weak UIImageView *weakEmoji = emoji;
            [RGImages sticker:pic size:CGSizeMake(24, 24) done:^(UIImage *image) { weakEmoji.image = image; }];
        } else {
            UILabel *l = [[UILabel alloc] initWithFrame:emoji.bounds];
            l.text = str(v[@"emoji"]);
            l.textAlignment = NSTextAlignmentCenter;
            l.backgroundColor = [UIColor clearColor];
            l.textColor = RGColor(0x6d7884, 0x8b96a2);
            [emoji addSubview:l];
        }
        cell.accessoryView = emoji;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if ((NSUInteger)indexPath.row >= self.rgViewers.count) return;
    NSDictionary *v = self.rgViewers[indexPath.row];
    [RGInfoViewController openSender:@{ @"senderId": v[@"id"] ?: @0, @"senderChat": @([v[@"chat"] boolValue]) } from:self];
}

@end
