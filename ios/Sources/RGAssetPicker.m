#import "RGLang.h"
#import "RGAssetPicker.h"
#import "RGTheme.h"
#import <QuartzCore/QuartzCore.h>

typedef void (^RGAssetsDone)(NSArray *assets);

static void denied(UIViewController *vc) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectInset(vc.view.bounds, 20, 0)];
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    l.numberOfLines = 0;
    l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:16];
    l.textColor = RGColor(0x6d7884, 0x8b96a2);
    l.backgroundColor = [UIColor clearColor];
    l.text = RGL(@"Retrogram can't see your photos.\nAllow it in Settings > Privacy > Photos.");
    [vc.view addSubview:l];
}

// The shared choice: what's ticked, in the order it was ticked.
@interface RGAssetChoice : NSObject
@property (nonatomic, strong) NSMutableArray *picked;   // ALAsset
@property (nonatomic, assign) NSUInteger max;
@property (nonatomic, copy) RGAssetsDone done;
@end
@implementation RGAssetChoice
- (NSInteger)indexOf:(ALAsset *)a {
    NSURL *url = [a valueForProperty:ALAssetPropertyAssetURL];
    for (NSUInteger i = 0; i < self.picked.count; i++)
        if ([[self.picked[i] valueForProperty:ALAssetPropertyAssetURL] isEqual:url]) return i;
    return NSNotFound;
}
@end

#pragma mark - the grid

@interface RGAssetGrid : UITableViewController
@property (nonatomic, strong) ALAssetsGroup *group;
@property (nonatomic, strong) RGAssetChoice *choice;
@property (nonatomic, strong) NSArray *assets;
@property (nonatomic, assign) BOOL scrolled;
@end

@implementation RGAssetGrid

static const NSInteger kCols = 4;
static const CGFloat kGap = 2;

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [self.group valueForProperty:ALAssetsGroupPropertyName];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.contentInset = UIEdgeInsetsMake(kGap, 0, 0, 0);
    [self.group setAssetsFilter:[ALAssetsFilter allAssets]];
    NSMutableArray *list = [NSMutableArray array];
    [self.group enumerateAssetsUsingBlock:^(ALAsset *a, NSUInteger i, BOOL *stop) { if (a) [list addObject:a]; }];
    self.assets = list;
    [self updateDone];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self scrollToNewest];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.tableView reloadData];
    [self updateDone];
    [self scrollToNewest];
}

// Newest at the bottom, like Photos: it opens there.
- (void)scrollToNewest {
    if (self.scrolled || !self.assets.count) return;
    self.scrolled = YES;
    [self.tableView layoutIfNeeded];
    CGFloat bottom = self.tableView.contentSize.height - self.tableView.bounds.size.height + self.tableView.contentInset.bottom;
    if (bottom > 0) self.tableView.contentOffset = CGPointMake(0, bottom);
}

- (void)updateDone {
    NSUInteger n = self.choice.picked.count;
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:n ? [NSString stringWithFormat:RGL(@"Done (%lu)"), (unsigned long)n] : RGL(@"Done")
        style:UIBarButtonItemStyleDone target:self action:@selector(finish)];
    done.enabled = n > 0;
    self.navigationItem.rightBarButtonItem = done;
}

- (void)finish {
    RGAssetsDone done = self.choice.done;
    NSArray *picked = [self.choice.picked copy];
    [self dismissViewControllerAnimated:YES completion:nil];
    if (done) done(picked);
}

- (CGFloat)side {
    return floorf((self.tableView.bounds.size.width - kGap * (kCols - 1)) / kCols);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (self.assets.count + kCols - 1) / kCols;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return [self side] + kGap;
}

// A tick: a blue circle with a white check (iOS's own picker's look).
+ (UIImage *)tick {
    static UIImage *made;
    if (made) return made;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(26, 26), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    [[UIColor whiteColor] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(1, 1, 24, 24));
    [[UIColor colorWithRed:0.2 green:0.48 blue:0.85 alpha:1] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(2.5, 2.5, 21, 21));
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(8, 13.5)];
    [p addLineToPoint:CGPointMake(11.5, 17)];
    [p addLineToPoint:CGPointMake(18.5, 9.5)];
    p.lineWidth = 2.4;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [[UIColor whiteColor] setStroke];
    [p stroke];
    made = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return made;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"g"];
    CGFloat side = [self side];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"g"];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
        for (NSInteger k = 0; k < kCols; k++) {
            UIImageView *tile = [[UIImageView alloc] initWithFrame:CGRectMake(k * (side + kGap), 0, side, side)];
            tile.tag = 10 + k;
            tile.userInteractionEnabled = YES;
            tile.contentMode = UIViewContentModeScaleAspectFill;
            tile.clipsToBounds = YES;
            [tile addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
            UIView *dim = [[UIView alloc] initWithFrame:tile.bounds];
            dim.tag = 4;
            dim.backgroundColor = [UIColor colorWithWhite:1 alpha:0.3];
            [tile addSubview:dim];
            UILabel *len = [[UILabel alloc] initWithFrame:CGRectMake(0, side - 17, side - 4, 16)];
            len.tag = 5;
            len.textAlignment = NSTextAlignmentRight;
            len.font = [UIFont boldSystemFontOfSize:11];
            len.textColor = [UIColor whiteColor];
            len.shadowColor = [UIColor colorWithWhite:0 alpha:0.8];
            len.shadowOffset = CGSizeMake(0, 1);
            len.backgroundColor = [UIColor clearColor];
            [tile addSubview:len];
            UIImageView *tick = [[UIImageView alloc] initWithImage:[RGAssetGrid tick]];
            tick.tag = 6;
            tick.frame = CGRectMake(side - 28, side - 28, 26, 26);
            [tile addSubview:tick];
            [cell.contentView addSubview:tile];
        }
    }
    for (NSInteger k = 0; k < kCols; k++) {
        UIImageView *tile = (UIImageView *)[cell.contentView viewWithTag:10 + k];
        NSInteger index = indexPath.row * kCols + k;
        tile.hidden = index >= (NSInteger)self.assets.count;
        if (tile.hidden) continue;
        ALAsset *a = self.assets[index];
        tile.accessibilityValue = [NSString stringWithFormat:@"%ld", (long)index];
        tile.image = [UIImage imageWithCGImage:a.thumbnail];
        BOOL video = [[a valueForProperty:ALAssetPropertyType] isEqual:ALAssetTypeVideo];
        UILabel *len = (UILabel *)[tile viewWithTag:5];
        long d = video ? (long)[[a valueForProperty:ALAssetPropertyDuration] doubleValue] : 0;
        len.text = video ? [NSString stringWithFormat:@"%ld:%02ld", d / 60, d % 60] : @"";
        BOOL on = [self.choice indexOf:a] != NSNotFound;
        [tile viewWithTag:4].hidden = !on;
        [tile viewWithTag:6].hidden = !on;
    }
    return cell;
}

- (void)tapped:(UITapGestureRecognizer *)tap {
    NSInteger index = [tap.view.accessibilityValue integerValue];
    if (index >= (NSInteger)self.assets.count) return;
    ALAsset *a = self.assets[index];
    NSInteger have = [self.choice indexOf:a];
    if (have != NSNotFound) {
        [self.choice.picked removeObjectAtIndex:have];
    } else if (self.choice.picked.count >= self.choice.max) {
        [[[UIAlertView alloc] initWithTitle:nil message:[NSString stringWithFormat:RGL(@"Up to %lu at a time."), (unsigned long)self.choice.max]
            delegate:nil cancelButtonTitle:RGL(@"OK") otherButtonTitles:nil] show];
        return;
    } else {
        [self.choice.picked addObject:a];
    }
    UIView *tile = tap.view;
    BOOL on = have == NSNotFound;
    [tile viewWithTag:4].hidden = !on;
    [tile viewWithTag:6].hidden = !on;
    [self updateDone];
}

@end

#pragma mark - the albums

@interface RGAssetAlbums : UITableViewController
@property (nonatomic, strong) RGAssetChoice *choice;
@property (nonatomic, strong) NSMutableArray *groups;
@end

@implementation RGAssetAlbums

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = RGL(@"Albums");
    self.tableView.rowHeight = 60;
    self.tableView.backgroundColor = RGColor(0xffffff, 0x1b2128);
    self.tableView.separatorColor = RGColor(0xd9d9d9, 0x2a323c);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
        target:self action:@selector(cancel)];
    self.groups = [NSMutableArray array];
    __weak RGAssetAlbums *weakSelf = self;
    __block BOOL opened = NO;
    [[RGAssetPicker library] enumerateGroupsWithTypes:ALAssetsGroupAll usingBlock:^(ALAssetsGroup *g, BOOL *stop) {
        RGAssetAlbums *me = weakSelf;
        if (!me) { *stop = YES; return; }
        if (!g) { [me.tableView reloadData]; return; }
        [g setAssetsFilter:[ALAssetsFilter allAssets]];
        if (!g.numberOfAssets) return;
        BOOL roll = [[g valueForProperty:ALAssetsGroupPropertyType] integerValue] == ALAssetsGroupSavedPhotos;
        if (roll) [me.groups insertObject:g atIndex:0]; else [me.groups addObject:g];
        // The Camera Roll at once (Back shows the albums).
        if (roll && !opened) {
            opened = YES;
            [me open:g animated:NO];
        }
    } failureBlock:^(NSError *error) {
        RGAssetAlbums *me = weakSelf;
        if (me) denied(me);
    }];
}

- (void)cancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)open:(ALAssetsGroup *)g animated:(BOOL)animated {
    RGAssetGrid *grid = [[RGAssetGrid alloc] initWithStyle:UITableViewStylePlain];
    grid.group = g;
    grid.choice = self.choice;
    [self.navigationController pushViewController:grid animated:animated];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.groups.count; }

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"a"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"a"];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.backgroundColor = RGColor(0xffffff, 0x1b2128);
        cell.textLabel.font = [UIFont boldSystemFontOfSize:17];
    }
    ALAssetsGroup *g = self.groups[indexPath.row];
    cell.textLabel.text = [g valueForProperty:ALAssetsGroupPropertyName];
    cell.textLabel.textColor = RGColor(0x000000, 0xe8eaed);
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld", (long)g.numberOfAssets];
    cell.detailTextLabel.textColor = RGColor(0x6d7884, 0x8b96a2);
    cell.imageView.image = [UIImage imageWithCGImage:g.posterImage];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self open:self.groups[indexPath.row] animated:YES];
}

@end

@implementation RGAssetPicker

+ (ALAssetsLibrary *)library {
    static ALAssetsLibrary *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ library = [[ALAssetsLibrary alloc] init]; });
    return library;
}

+ (UINavigationController *)pickerWithMax:(NSUInteger)max done:(void (^)(NSArray *))done {
    RGAssetChoice *choice = [[RGAssetChoice alloc] init];
    choice.picked = [NSMutableArray array];
    choice.max = MAX(max, (NSUInteger)1);
    choice.done = done;
    RGAssetAlbums *albums = [[RGAssetAlbums alloc] initWithStyle:UITableViewStylePlain];
    albums.choice = choice;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:albums];
    return nav;
}

@end
