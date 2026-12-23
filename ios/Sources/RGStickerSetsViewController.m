#import "RGLang.h"
#import "RGAlert.h"
#import "RGJSON.h"
#import "RGStickerSetsViewController.h"
#import "RGStickers.h"
#import "RGDrag.h"
#import "RGAPI.h"
#import "RGImages.h"
#import "RGTheme.h"


@interface RGStickerSetsViewController ()
@property (nonatomic, strong) NSMutableArray *rgSets;   // { id, title, count, cover }
@property (nonatomic, strong) RGRowDrag *rgDrag;
@property (nonatomic, strong) UILabel *rgStatus;
@property (nonatomic, assign) BOOL rgEmoji;
@end

@implementation RGStickerSetsViewController

- (id)init {
    return [self initEmoji:NO];
}

- (id)initEmoji:(BOOL)emoji {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _rgEmoji = emoji;
        self.title = emoji ? RGL(@"Emoji Packs") : RGL(@"Sticker Packs");
        _rgSets = [NSMutableArray array];
    }
    return self;
}

- (NSString *)typeQuery { return self.rgEmoji ? @"?type=emoji" : @""; }

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    self.tableView.delegate = nil;
    self.tableView.dataSource = nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 56;
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    UILabel *status = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 320, 64)];
    status.numberOfLines = 2;
    status.textAlignment = NSTextAlignmentCenter;
    status.font = [UIFont systemFontOfSize:13];
    status.textColor = RGColor(0x8c8c8c, 0x8b96a2);
    status.backgroundColor = [UIColor clearColor];
    status.text = RGL(@"Loading...");
    self.tableView.tableFooterView = status;
    self.rgStatus = status;
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
    hold.minimumPressDuration = 0.35;
    [self.tableView addGestureRecognizer:hold];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(load) name:@"RGStickerSetsChanged" object:nil];
    [self load];
}

- (void)load {
    if (self.rgDrag.active) return;
    [[RGAPI shared] get:[@"/api/v1/stickers/tabs" stringByAppendingString:[self typeQuery]] done:^(NSInteger status, id json, NSString *error) {
        if (self.rgDrag.active) return;
        NSArray *sets = [json isKindOfClass:[NSDictionary class]] && [json[@"sets"] isKindOfClass:[NSArray class]] ? json[@"sets"] : nil;
        if (!sets) { self.rgStatus.text = error ?: RGL(@"Couldn't load your packs."); return; }
        [self.rgSets removeAllObjects];
        for (NSDictionary *s in sets) if ([s isKindOfClass:[NSDictionary class]]) [self.rgSets addObject:s];
        self.rgStatus.text = self.rgSets.count ? RGL(@"Hold a pack and drag it to move it.") : self.rgEmoji ? RGL(@"No emoji packs yet.") : RGL(@"No sticker packs yet.");
        [self.tableView reloadData];
    }];
}

- (void)held:(UILongPressGestureRecognizer *)g {
    CGPoint p = [g locationInView:self.tableView];
    if (g.state == UIGestureRecognizerStateBegan) {
        if (!self.rgDrag) {
            self.rgDrag = [[RGRowDrag alloc] initWithTable:self.tableView];
            __weak RGStickerSetsViewController *weakSelf = self;
            self.rgDrag.canMove = ^BOOL(NSIndexPath *path) { return path.row < (NSInteger)weakSelf.rgSets.count; };
            self.rgDrag.moved = ^(NSInteger from, NSInteger to) {
                NSMutableArray *sets = weakSelf.rgSets;
                id s = sets[from];
                [sets removeObjectAtIndex:from];
                [sets insertObject:s atIndex:to];
            };
        }
        if ([self.rgDrag begin:p]) self.tableView.scrollEnabled = NO;
    } else if (g.state == UIGestureRecognizerStateChanged) {
        [self.rgDrag move:p];
    } else if (self.rgDrag.active) {
        BOOL changed = self.rgDrag.changed;
        [self.rgDrag end];
        self.tableView.scrollEnabled = YES;
        if (changed) [self save];
    }
}

- (void)save {
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *s in self.rgSets) [ids addObject:RGStr(s[@"id"])];
    [[RGAPI shared] post:[@"/api/v1/stickers/order" stringByAppendingString:[self typeQuery]] fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"ok"] boolValue]) {
            RGAlert(nil, error ?: RGL(@"Couldn't move it."));
            [self load];
            return;
        }
        // (The sticker panel's tabs follow.)
        [[NSNotificationCenter defaultCenter] postNotificationName:@"RGStickerSetsChanged" object:nil];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgSets.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"set"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"set"];
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
        cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
        cell.textLabel.font = [UIFont boldSystemFontOfSize:16];
        cell.detailTextLabel.textColor = RGColor(0x8c8c8c, 0x8b96a2);
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    NSDictionary *s = self.rgSets[indexPath.row];
    cell.textLabel.text = RGStr(s[@"title"]);
    NSInteger n = [s[@"count"] integerValue];
    cell.detailTextLabel.text = !n ? @"" : self.rgEmoji ? RGPlural(n, @"%ld emoji", @"%ld emoji") : RGPlural(n, @"%ld sticker", @"%ld stickers");
    NSString *cover = RGStr(s[@"cover"]);
    CGSize size = CGSizeMake(40, 40);
    UIImage *pic = cover.length ? [RGImages cachedSticker:cover size:size] : nil;
    cell.imageView.image = pic ?: [RGStickerSetsViewController blank];
    if (cover.length && !pic) {
        __weak UITableView *weakTable = tableView;
        [RGImages sticker:cover size:size done:^(UIImage *image) {
            if (!image) return;
            NSUInteger i = [self.rgSets indexOfObject:s];
            if (i == NSNotFound) return;
            UITableViewCell *c = [weakTable cellForRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]];
            if (c && !c.hidden) { c.imageView.image = image; [c setNeedsLayout]; }
        }];
    }
    return cell;
}

// Room for a cover not here yet (the rows' text stays where it'll be).
+ (UIImage *)blank {
    static UIImage *image;
    if (image) return image;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(40, 40), NO, 0);
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *set = RGStr(self.rgSets[indexPath.row][@"id"]);
    if (set.length) [RGStickerPack showSet:set in:self.navigationController.view send:nil];
}

@end
