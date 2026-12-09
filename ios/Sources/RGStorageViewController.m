#import "RGOutbox.h"
#import "RGStorageViewController.h"
#import "RGImages.h"
#import "RGMedia.h"
#import "RGStickers.h"
#import "RGTheme.h"

enum { kKindsSection, kClearSection, kSections };

// The ring: one slice per kind, the unticked ones faint.
@interface RGStorageRing : UIView
@property (nonatomic, strong) NSArray *sizes;     // NSNumber per kind (nil: counting)
@property (nonatomic, strong) NSArray *colors;
@property (nonatomic, strong) NSSet *chosen;      // indexes ticked
@property (nonatomic, strong) UILabel *rgTotal, *rgSub;
@end

@implementation RGStorageRing

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.rgTotal = [[UILabel alloc] init];
        self.rgTotal.font = [UIFont boldSystemFontOfSize:20];
        self.rgSub = [[UILabel alloc] init];
        self.rgSub.font = [UIFont systemFontOfSize:12];
        for (UILabel *l in @[self.rgTotal, self.rgSub]) {
            l.backgroundColor = [UIColor clearColor];
            l.textAlignment = NSTextAlignmentCenter;
            [self addSubview:l];
        }
        self.rgTotal.textColor = RGColor(0x000000, 0xe8eaed);
        self.rgSub.textColor = RGColor(0x6d7884, 0x8b96a2);
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    self.rgTotal.frame = CGRectMake(0, roundf(h / 2) - 18, w, 24);
    self.rgSub.frame = CGRectMake(0, roundf(h / 2) + 6, w, 16);
}

- (void)drawRect:(CGRect)rect {
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    CGPoint center = CGPointMake(self.bounds.size.width / 2, self.bounds.size.height / 2);
    CGFloat radius = side / 2 - 12, line = 22;
    unsigned long long total = 0;
    for (NSNumber *n in self.sizes) total += [n unsignedLongLongValue];
    CGContextSetLineWidth(c, line);
    if (!total) {
        [RGColor(0xd5dbe1, 0x2a323c) setStroke];
        CGContextAddArc(c, center.x, center.y, radius, 0, 2 * M_PI, 0);
        CGContextStrokePath(c);
        return;
    }
    CGFloat start = -M_PI_2;
    // (A gap between slices, unless there's only one.)
    NSUInteger shown = 0;
    for (NSNumber *n in self.sizes) if ([n unsignedLongLongValue] * 200 >= total) shown++;
    CGFloat gap = shown > 1 ? 0.04f : 0;
    for (NSUInteger i = 0; i < self.sizes.count; i++) {
        unsigned long long n = [self.sizes[i] unsignedLongLongValue];
        if (!n) continue;
        CGFloat sweep = MAX((CGFloat)(2 * M_PI * n / total), 0.03f);
        UIColor *color = self.colors[i];
        if (![self.chosen containsObject:@(i)]) color = [color colorWithAlphaComponent:0.25];
        [color setStroke];
        CGFloat a = start + gap / 2, b = start + MAX(sweep - gap / 2, gap / 2 + 0.01f);
        CGContextAddArc(c, center.x, center.y, radius, a, b, 0);
        CGContextStrokePath(c);
        start += sweep;
    }
}

@end

@interface RGStorageViewController ()
@property (nonatomic, strong) NSArray *rgSizes;      // per kind, nil while counting
@property (nonatomic, assign) unsigned long long rgKept;   // the kept chats
@property (nonatomic, strong) NSMutableSet *rgChosen;
@property (nonatomic, strong) RGStorageRing *rgRing;
@property (nonatomic, assign) BOOL rgClearing;
@end

@implementation RGStorageViewController

static NSArray *kindNames(void) { return @[@"Images", @"Stickers", @"Video Messages", @"GIFs", @"Other Media"]; }

static NSArray *kindColors(void) {
    return @[RGColor(0x3d8fd8, 0x4a9de6), RGColor(0xf0a030, 0xf2ab45), RGColor(0x9b62c9, 0xaa78d6),
             RGColor(0x4cb05e, 0x5cc06e), RGColor(0x35a7b8, 0x47b5c5)];
}

static NSString *sizeText(unsigned long long n) {
    if (n >= 1024 * 1024 * 1024ULL) return [NSString stringWithFormat:@"%.1f GB", n / 1073741824.0];
    if (n >= 1024 * 1024) return [NSString stringWithFormat:@"%.1f MB", n / 1048576.0];
    if (n == 0) return @"0 KB";
    return [NSString stringWithFormat:@"%llu KB", (n + 1023) / 1024];
}

static unsigned long long folderSize(NSString *dir, NSFileManager *fm) {
    unsigned long long n = 0;
    NSDirectoryEnumerator *e = [fm enumeratorAtPath:dir];
    while ([e nextObject]) n += [[e fileAttributes] fileSize];
    return n;
}

- (id)init {
    if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
        self.title = @"Clear Cache";
        self.rgChosen = [NSMutableSet set];
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    RGStyleGroupedTable(self.tableView);
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 190)];
    head.backgroundColor = [UIColor clearColor];
    RGStorageRing *ring = [[RGStorageRing alloc] initWithFrame:CGRectMake(roundf((head.bounds.size.width - 170) / 2), 14, 170, 170)];
    ring.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    ring.colors = kindColors();
    [head addSubview:ring];
    self.rgRing = ring;
    self.tableView.tableHeaderView = head;
    [self count];
}

// Sizes in the background (a few hundred files to look at).
- (void)count {
    self.rgSizes = nil;
    [self show];
    // (Sent photos and videos still waiting to go into the cache, 1.3.1.)
    NSDictionary *sentFiles = [[RGOutbox shared] sentFilePaths];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSFileManager *fm = [[NSFileManager alloc] init];
        unsigned long long sentPhotos = 0, sentVideos = 0;
        for (NSString *p in sentFiles[@"photo"]) sentPhotos += [[fm attributesOfItemAtPath:p error:NULL] fileSize];
        for (NSString *p in sentFiles[@"video"]) sentVideos += [[fm attributesOfItemAtPath:p error:NULL] fileSize];
        NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES)[0];
        NSDictionary *images = [RGImages usage], *media = [RGMedia usage];
        unsigned long long lists = folderSize([caches stringByAppendingPathComponent:@"stickers"], fm);
        unsigned long long kept = folderSize([caches stringByAppendingPathComponent:@"data"], fm);
        NSArray *sizes = @[@([images[@"images"] unsignedLongLongValue] + sentPhotos), @([images[@"stickers"] unsignedLongLongValue] + lists),
                           media[@"note"], media[@"gif"], @([media[@"other"] unsignedLongLongValue] + sentVideos)];
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL firstCount = self.rgRing.sizes == nil && !self.rgChosen.count;
            self.rgSizes = sizes;
            self.rgKept = kept;
            if (firstCount)   // (everything there ticked to begin with)
                for (NSUInteger i = 0; i < sizes.count; i++) if ([sizes[i] unsignedLongLongValue]) [self.rgChosen addObject:@(i)];
            [self show];
        });
    });
}

- (unsigned long long)chosenBytes {
    unsigned long long n = 0;
    for (NSNumber *i in self.rgChosen) n += [self.rgSizes[[i unsignedIntegerValue]] unsignedLongLongValue];
    return n;
}

- (void)show {
    unsigned long long total = 0;
    for (NSNumber *n in self.rgSizes) total += [n unsignedLongLongValue];
    self.rgRing.sizes = self.rgSizes;
    self.rgRing.chosen = [self.rgChosen copy];
    self.rgRing.rgTotal.text = self.rgSizes ? sizeText(total) : @"Counting...";
    self.rgRing.rgSub.text = self.rgSizes ? @"on this phone" : @"";
    [self.rgRing setNeedsDisplay];
    [self.tableView reloadData];
}

#pragma mark - table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return kSections; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == kKindsSection ? kindNames().count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == kKindsSection) return @"Everything loads from the server again when it's needed.";
    if (!self.rgSizes) return nil;
    return [NSString stringWithFormat:@"The chats you opened lately stay on the phone (%@), so they open at once, also offline.", sizeText(self.rgKept)];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == kClearSection) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        unsigned long long n = [self chosenBytes];
        BOOL can = self.rgSizes && n && !self.rgClearing;
        cell.textLabel.text = self.rgClearing ? @"Clearing..." : n ? [NSString stringWithFormat:@"Clear Selected (%@)", sizeText(n)] : @"Clear Selected";
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.textColor = can ? RGColor(0xd9383a, 0xff6b6b) : RGColor(0x8c8c8c, 0x8b96a2);
        cell.selectionStyle = can ? UITableViewCellSelectionStyleBlue : UITableViewCellSelectionStyleNone;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSUInteger i = indexPath.row;
    cell.textLabel.text = kindNames()[i];
    cell.detailTextLabel.text = self.rgSizes ? sizeText([self.rgSizes[i] unsignedLongLongValue]) : @"...";
    cell.imageView.image = [self dot:kindColors()[i]];
    cell.accessoryType = [self.rgChosen containsObject:@(i)] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (UIImage *)dot:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(14, 14), NO, 0);
    [color setFill];
    CGContextFillEllipseInRect(UIGraphicsGetCurrentContext(), CGRectMake(1, 1, 12, 12));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    RGStyleGroupedCell(cell);
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == kKindsSection) {
        NSNumber *i = @(indexPath.row);
        if ([self.rgChosen containsObject:i]) [self.rgChosen removeObject:i]; else [self.rgChosen addObject:i];
        [self show];
        return;
    }
    if (!self.rgSizes || ![self chosenBytes] || self.rgClearing) return;
    [self clearChosen];
}

- (void)clearChosen {
    unsigned long long freed = [self chosenBytes];
    self.rgClearing = YES;
    [self show];
    BOOL images = [self.rgChosen containsObject:@0], stickers = [self.rgChosen containsObject:@1];
    [RGImages clearImages:images stickers:stickers];
    if (images) [[RGOutbox shared] clearSentFiles:@"photo"];
    if ([self.rgChosen containsObject:@4]) [[RGOutbox shared] clearSentFiles:@"video"];
    if (stickers) [RGStickerPanel forget];
    NSMutableSet *kinds = [NSMutableSet set];
    if ([self.rgChosen containsObject:@2]) [kinds addObject:@"note"];
    if ([self.rgChosen containsObject:@3]) [kinds addObject:@"gif"];
    if ([self.rgChosen containsObject:@4]) [kinds addObject:@"other"];
    [[RGMedia shared] clearKinds:kinds];
    // (Pictures are deleted on RGImages' queue: counted again after it.)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.rgClearing = NO;
        [self.rgChosen removeAllObjects];
        [self count];
        [[[UIAlertView alloc] initWithTitle:@"Cache cleared" message:[NSString stringWithFormat:@"%@ freed.", sizeText(freed)]
            delegate:nil cancelButtonTitle:@"OK" otherButtonTitles:nil] show];
    });
}

#pragma mark - section titles (drawn by the app, like Settings')

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    return RGGroupTitleView(nil, YES, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return section == kKindsSection ? 4 : RGGroupTitleHeight(nil, YES);
}
- (UIView *)tableView:(UITableView *)tableView viewForFooterInSection:(NSInteger)section {
    return RGGroupTitleView([self tableView:tableView titleForFooterInSection:section], NO, NULL);
}
- (CGFloat)tableView:(UITableView *)tableView heightForFooterInSection:(NSInteger)section {
    return RGGroupTitleHeight([self tableView:tableView titleForFooterInSection:section], NO);
}

@end
