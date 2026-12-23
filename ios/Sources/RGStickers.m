#import "RGLang.h"
#import "RGAlert.h"
#import "RGJSON.h"
#import "RGStickers.h"
#import "RGAccounts.h"
#import "RGAPI.h"
#import "RGImages.h"
#import "RGTheme.h"
#import "RGMedia.h"
#import "RGEmojiLabel.h"
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>

// A GIF looping in its grid cell (1.1.17): the MP4 RGMedia got (?as=video,
// like the chat's), silent.
@interface RGLoopView : UIView
@property (nonatomic, copy) NSString *file;
- (void)playFile:(NSString *)file;
- (void)stop;
@end

@implementation RGLoopView
+ (Class)layerClass { return [AVPlayerLayer class]; }
- (void)playFile:(NSString *)file {
    if ([self.file isEqualToString:file]) return;
    [self stop];
    self.file = file;
    AVPlayerItem *item = [AVPlayerItem playerItemWithURL:[NSURL fileURLWithPath:file]];
    AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
    player.actionAtItemEnd = AVPlayerActionAtItemEndNone;
    AVPlayerLayer *l = (AVPlayerLayer *)self.layer;
    l.videoGravity = AVLayerVideoGravityResizeAspectFill;
    l.player = player;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(ended:) name:AVPlayerItemDidPlayToEndTimeNotification object:item];
    [player play];
}
- (void)ended:(NSNotification *)note {
    AVPlayer *p = ((AVPlayerLayer *)self.layer).player;
    [p seekToTime:kCMTimeZero];
    [p play];
}
- (void)stop {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    AVPlayerLayer *l = (AVPlayerLayer *)self.layer;
    [l.player pause];
    l.player = nil;
    self.file = nil;
}
- (void)dealloc { [self stop]; }
@end

// Lists kept (1.1.17): in memory, and on disk for those without a search
// (tabs, Recent, My GIFs, packs), so the panel shows them at once and
// refreshes them quietly.
static NSMutableDictionary *keptLists;

static NSString *keptPath(NSString *key) {
    NSString *dir = [RGAccounts folder:@"stickers" caches:YES];   // (1.10.0: the live account's)
    NSString *name = [NSString stringWithFormat:@"%lu-%lu.json", (unsigned long)[[RGAPI shared].server hash], (unsigned long)[key hash]];
    return [dir stringByAppendingPathComponent:name];
}

static id keptList(NSString *key) {
    if (!keptLists) keptLists = [NSMutableDictionary dictionary];
    id have = keptLists[key];
    if (have) return have;
    NSData *data = [NSData dataWithContentsOfFile:keptPath(key)];
    have = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (have) keptLists[key] = have;
    return have;
}

static void keepList(NSString *key, id json, BOOL disk) {
    if (!keptLists) keptLists = [NSMutableDictionary dictionary];
    keptLists[key] = json;
    if (!disk) return;
    NSData *data = [NSJSONSerialization dataWithJSONObject:json options:0 error:NULL];
    if (data) [data writeToFile:keptPath(key) atomically:YES];
}

static const CGFloat kPanelH = 216, kSearchPanelH = 150;
static const CGFloat kSearchRowH = 38, kTabsH = 40;
static const CGFloat kPicture = 52;      // a sticker in a grid cell
static const CGFloat kGifH = 80;

#pragma mark - shared bits

// A sticker's shape fitted in box x box.
static CGSize fitIn(NSDictionary *item, CGFloat box) {
    CGFloat w = MAX(1, [item[@"w"] floatValue] ?: 512), h = MAX(1, [item[@"h"] floatValue] ?: 512);
    CGFloat k = MIN(box / w, box / h);
    return CGSizeMake(MAX(1, roundf(w * k)), MAX(1, roundf(h * k)));
}


// A grid cell: a sticker picture, or a GIF's preview with "GIF".
static UIButton *itemButton(NSDictionary *item, CGRect frame) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.showsTouchWhenHighlighted = YES;
    UIImageView *pic = [[UIImageView alloc] init];
    pic.tag = 1;
    pic.userInteractionEnabled = NO;
    [b addSubview:pic];
    if ([item[@"kind"] isEqual:@"gif"]) {
        CGRect r = CGRectInset(b.bounds, 1, 1);
        pic.frame = r;
        UIEdgeInsets k = UIEdgeInsetsMake(4, 4, 4, 4);
        NSString *mini = RGStr(item[@"mini"]);
        if (mini.length) pic.image = [RGImages mini:mini size:r.size corners:k];
        else pic.backgroundColor = RGColor(0xdfe4e8, 0x2a323c);
        NSString *url = RGStr(item[@"preview"]);
        UIImage *have = [RGImages cachedPhoto:url size:r.size corners:k];
        if (have) pic.image = have;
        else if (url.length) {
            __weak UIImageView *weakPic = pic;
            [RGImages photo:url size:r.size corners:k done:^(UIImage *image) { if (image) { weakPic.image = image; weakPic.backgroundColor = nil; } }];
        }
        UILabel *tag = [[UILabel alloc] initWithFrame:CGRectMake(r.origin.x + 4, CGRectGetMaxY(r) - 18, 28, 14)];
        tag.text = @"GIF";
        tag.font = [UIFont boldSystemFontOfSize:10];
        tag.textAlignment = NSTextAlignmentCenter;
        tag.textColor = [UIColor whiteColor];
        tag.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
        tag.layer.cornerRadius = 3;
        tag.userInteractionEnabled = NO;
        [b addSubview:tag];
        return b;
    }
    CGSize s = fitIn(item, kPicture);
    pic.frame = CGRectMake(roundf((frame.size.width - s.width) / 2), roundf((frame.size.height - s.height) / 2), s.width, s.height);
    NSString *url = RGStr(item[@"src"]);
    UIImage *have = [RGImages cachedSticker:url size:s];
    if (have) pic.image = have;
    else if (url.length) {
        __weak UIImageView *weakPic = pic;
        [RGImages sticker:url size:s done:^(UIImage *image) { if (image) weakPic.image = image; }];
    }
    if (!url.length) {
        [b setTitle:RGStr(item[@"emoji"]).length ? item[@"emoji"] : @"?" forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:32];
    }
    return b;
}

// Holding a sticker: it big over a grayed screen until the finger lifts.
static UIView *showPeek(NSDictionary *item, UIView *host) {
    UIView *peek = [[UIView alloc] initWithFrame:host.bounds];
    peek.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    peek.backgroundColor = [RGTheme dark] ? [UIColor colorWithWhite:0 alpha:0.7] : [UIColor colorWithWhite:1 alpha:0.85];
    peek.userInteractionEnabled = NO;
    CGFloat side = MIN(260, host.bounds.size.width - 60);
    CGSize s = fitIn(item, side);
    UIImageView *big = [[UIImageView alloc] initWithFrame:CGRectMake(roundf((host.bounds.size.width - s.width) / 2),
        roundf((host.bounds.size.height - s.height) / 2), s.width, s.height)];
    big.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin |
        UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    // The small picture at once, then the big one, then its animation.
    big.image = [RGImages cachedSticker:RGStr(item[@"src"]) size:fitIn(item, kPicture)];
    [peek addSubview:big];
    __weak UIImageView *weakBig = big;
    NSString *anim = RGStr(item[@"bigAnim"]);
    [RGImages sticker:RGStr(item[@"big"]) size:s done:^(UIImage *image) {
        if (image) weakBig.image = image;
        if (anim.length) [RGImages animation:anim size:s done:^(UIImage *a) { if (a) weakBig.image = a; }];
    }];
    UILabel *emoji = [[UILabel alloc] initWithFrame:CGRectMake(0, CGRectGetMinY(big.frame) - 50, host.bounds.size.width, 40)];
    emoji.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    emoji.backgroundColor = [UIColor clearColor];
    emoji.textAlignment = NSTextAlignmentCenter;
    emoji.font = [UIFont systemFontOfSize:30];
    emoji.text = RGStr(item[@"emoji"]);
    [peek addSubview:emoji];
    peek.alpha = 0;
    [host addSubview:peek];
    [UIView animateWithDuration:0.15 animations:^{ peek.alpha = 1; }];
    return peek;
}

static void hidePeek(UIView *peek) {
    if (!peek) return;
    [UIView animateWithDuration:0.15 animations:^{ peek.alpha = 0; } completion:^(BOOL done) { [peek removeFromSuperview]; }];
}

// The topmost view to cover (the navigation controller's, so the bar
// grays too).
static UIView *hostOf(UIView *v) {
    UIView *top = v.window.rootViewController.view;
    return top ?: v.window ?: v;
}

static void say(NSString *message) {
    RGAlert(nil, message);
}

// Lays items out in rows (stickers: as many 64 pt cells as fit; GIFs: 3
// a row), adding their buttons to `into` from y. Returns the new y.
// (cols: 0 = as many as fit; 1.20.0: custom emoji packs give 8)
static CGFloat layItemsIn(NSArray *items, UIView *into, CGFloat width, CGFloat y, NSInteger wanted, id target, SEL action, NSInteger firstTag, NSMutableArray *all) {
    if (!items.count) return y;
    BOOL gifs = [items[0][@"kind"] isEqual:@"gif"];
    NSInteger cols = gifs ? 3 : wanted > 0 ? wanted : MAX(4, (NSInteger)floorf(width / 64));
    CGFloat cw = floorf(width / cols), ch = gifs ? kGifH : cw;
    CGFloat left = floorf((width - cw * cols) / 2);
    for (NSUInteger i = 0; i < items.count; i++) {
        CGRect f = CGRectMake(left + (i % cols) * cw, y + (i / cols) * ch, cw, ch);
        UIButton *b = itemButton(items[i], gifs ? CGRectInset(f, 1, 1) : f);
        if (wanted > 0 && !gifs) {
            // (Custom emoji, smaller: room around each.)
            UIView *pic = [b viewWithTag:1];
            CGSize ps = pic.frame.size;
            CGFloat room = cw - 14, k = MIN(1, MIN(room / MAX(1, ps.width), room / MAX(1, ps.height)));
            ps = CGSizeMake(roundf(ps.width * k), roundf(ps.height * k));
            pic.frame = CGRectMake(roundf((cw - ps.width) / 2), roundf((ch - ps.height) / 2), ps.width, ps.height);
        }
        b.tag = firstTag + (NSInteger)i;
        [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
        [into addSubview:b];
        [all addObject:items[i]];
    }
    return y + ((items.count + cols - 1) / cols) * ch;
}

static CGFloat layItems(NSArray *items, UIView *into, CGFloat width, CGFloat y, id target, SEL action, NSInteger firstTag, NSMutableArray *all) {
    return layItemsIn(items, into, width, y, 0, target, action, firstTag, all);
}

static UILabel *sectionLabel(NSString *text, CGFloat width, CGFloat y) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(10, y, width - 20, 24)];
    l.backgroundColor = [UIColor clearColor];
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = RGColor(0x6d7884, 0x8b96a2);
    l.text = text;
    return l;
}

#pragma mark - the emoji tab (1.20.1)

// A row of the emoji tab: up to 8 emoji (regular ones drawn by an
// RGEmojiLabel: iOS 6's own, or the emoji pack's picture; custom ones as
// their pictures), or a section's title.
@interface RGEmojiRowCell : UITableViewCell
@property (nonatomic, strong) NSMutableArray *rgLabels, *rgPics;
@property (nonatomic, strong) UILabel *rgTitle;
@property (nonatomic, strong) NSArray *rgItems;
@end

static const NSInteger kEmojiCols = 8;
static const CGFloat kEmojiRowH = 40, kEmojiTitleH = 26, kEmojiPic = 28;

@implementation RGEmojiRowCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuse {
    if ((self = [super initWithStyle:style reuseIdentifier:reuse])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        self.backgroundView = nil;
        self.contentView.backgroundColor = [UIColor clearColor];
        _rgLabels = [NSMutableArray array];
        _rgPics = [NSMutableArray array];
        for (NSInteger i = 0; i < kEmojiCols; i++) {
            RGEmojiLabel *l = [[RGEmojiLabel alloc] init];
            l.backgroundColor = [UIColor clearColor];
            l.font = [UIFont systemFontOfSize:24];
            l.textAlignment = NSTextAlignmentCenter;
            l.userInteractionEnabled = NO;
            [self.contentView addSubview:l];
            [_rgLabels addObject:l];
            UIImageView *v = [[UIImageView alloc] init];
            v.contentMode = UIViewContentModeScaleAspectFit;
            v.userInteractionEnabled = NO;
            [self.contentView addSubview:v];
            [_rgPics addObject:v];
        }
        _rgTitle = sectionLabel(@"", 320, 2);
        _rgTitle.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [self.contentView addSubview:_rgTitle];
    }
    return self;
}

- (void)showRow:(NSDictionary *)row width:(CGFloat)width {
    NSString *title = RGStrOrNil(row[@"title"]);
    self.rgTitle.hidden = !title;
    self.rgTitle.text = title ?: @"";
    self.rgTitle.frame = CGRectMake(10, 2, width - 20, 24);
    NSArray *items = title ? @[] : RGArr(row[@"items"]);
    self.rgItems = items;
    CGFloat cw = floorf(width / kEmojiCols), left = floorf((width - cw * kEmojiCols) / 2);
    for (NSInteger i = 0; i < kEmojiCols; i++) {
        RGEmojiLabel *l = self.rgLabels[i];
        UIImageView *v = self.rgPics[i];
        NSDictionary *item = i < (NSInteger)items.count ? items[i] : nil;
        CGRect cell = CGRectMake(left + i * cw, 0, cw, kEmojiRowH);
        NSString *pic = RGStrOrNil(item[@"pic"]);
        l.hidden = !item || pic != nil;
        v.hidden = !pic;
        if (!item) continue;
        if (!pic) {
            l.frame = cell;
            l.text = RGStr(item[@"e"]);
            continue;
        }
        v.frame = CGRectMake(roundf(cell.origin.x + (cw - kEmojiPic) / 2), roundf((kEmojiRowH - kEmojiPic) / 2), kEmojiPic, kEmojiPic);
        CGSize size = CGSizeMake(kEmojiPic, kEmojiPic);
        v.image = [RGImages cachedSticker:pic size:size];
        if (!v.image) {
            __weak RGEmojiRowCell *weakSelf = self;
            __weak UIImageView *weakPic = v;
            [RGImages sticker:pic size:size done:^(UIImage *image) {
                RGEmojiRowCell *me = weakSelf;
                if (!image || !me || i >= (NSInteger)me.rgItems.count || ![RGStr(me.rgItems[i][@"pic"]) isEqual:pic]) return;
                weakPic.image = image;
            }];
        }
    }
}

@end

@interface RGEmojiPicker ()
@property (nonatomic, strong) UITableView *rgTable;
@property (nonatomic, strong) NSArray *rgRows;
@property (nonatomic, strong) id rgAnswer;
@property (nonatomic, assign) BOOL rgShownAnswer;
@property (nonatomic, copy) NSString *rgPart;
@property (nonatomic, copy) NSString *rgQuery;      // (a search: its answer's rows instead)
@property (nonatomic, strong) NSDictionary *rgFound;
@property (nonatomic, assign) NSInteger rgSearchSeq;
@property (nonatomic, strong) UIView *rgPeek;
@end

@implementation RGEmojiPicker

static NSString * const kEmojiRecentKey = @"RGEmojiRecent";

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        UITableView *t = [[UITableView alloc] initWithFrame:self.bounds style:UITableViewStylePlain];
        t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        t.backgroundColor = [UIColor clearColor];
        t.backgroundView = nil;
        t.separatorStyle = UITableViewCellSeparatorStyleNone;
        t.allowsSelection = NO;
        t.scrollsToTop = NO;
        t.dataSource = self;
        t.delegate = self;
        [self addSubview:t];
        self.rgTable = t;
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)];
        [t addGestureRecognizer:tap];
        // (1.20.2) Holding a custom emoji: it big, like a sticker.
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
        hold.minimumPressDuration = 0.45;
        [t addGestureRecognizer:hold];
        [tap requireGestureRecognizerToFail:hold];
    }
    return self;
}

- (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        NSDictionary *item = [self itemAt:[g locationInView:self.rgTable]];
        NSString *cid = RGStrOrNil(item[@"id"]);
        if (!cid) return;
        NSString *base = [@"/api/v1/custom-emoji/" stringByAppendingString:cid];
        NSDictionary *peekItem = @{ @"src": RGStr(item[@"pic"]), @"big": [base stringByAppendingString:@"?s=300"],
            @"bigAnim": [base stringByAppendingString:@"?s=300&m=anim"], @"emoji": RGStr(item[@"emoji"]), @"w": @512, @"h": @512 };
        self.rgPeek = showPeek(peekItem, hostOf(self));
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        hidePeek(self.rgPeek);
        self.rgPeek = nil;
    }
}

- (NSDictionary *)itemAt:(CGPoint)at {
    NSIndexPath *path = [self.rgTable indexPathForRowAtPoint:at];
    if (!path || path.row >= (NSInteger)self.rgRows.count) return nil;
    NSArray *items = RGArr(self.rgRows[path.row][@"items"]);
    CGFloat width = self.rgTable.bounds.size.width, cw = floorf(width / kEmojiCols), left = floorf((width - cw * kEmojiCols) / 2);
    NSInteger col = (NSInteger)floorf((at.x - left) / cw);
    if (col < 0 || col >= (NSInteger)items.count) return nil;
    return items[col];
}

+ (NSArray *)recent {
    NSArray *kept = [[NSUserDefaults standardUserDefaults] arrayForKey:kEmojiRecentKey];
    return [kept isKindOfClass:[NSArray class]] ? kept : @[];
}

+ (void)noteRecent:(NSDictionary *)item {
    NSMutableDictionary *keep = [NSMutableDictionary dictionary];
    for (NSString *k in @[@"e", @"id", @"pic", @"emoji"]) if ([item[k] isKindOfClass:[NSString class]]) keep[k] = item[k];
    if (!keep.count) return;
    NSMutableArray *list = [NSMutableArray arrayWithObject:keep];
    for (NSDictionary *was in [self recent]) {
        if (![was isKindOfClass:[NSDictionary class]]) continue;
        BOOL same = keep[@"id"] ? [was[@"id"] isEqual:keep[@"id"]] : (!was[@"id"] && [was[@"e"] isEqual:keep[@"e"]]);
        if (!same) [list addObject:was];
        if (list.count >= 24) break;
    }
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:kEmojiRecentKey];
}

// The account's custom emoji as the picker last had them (for the
// reaction grid): [{ id, pic, emoji }].
+ (NSArray *)keptPacks {
    NSDictionary *kept = keptList(@"emoji-picker");
    if (![kept isKindOfClass:[NSDictionary class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *p in RGArr(kept[@"packs"]))
        if ([p isKindOfClass:[NSDictionary class]] && RGStrOrNil(p[@"id"]) && RGArr(p[@"items"]).count) [out addObject:p];
    return out;
}

// 1.20.2: the packs in a new order (dragged), kept at once.
- (void)orderPacks:(NSArray *)ids {
    NSMutableDictionary *a = [RGDict(keptList(@"emoji-picker")) mutableCopy];
    if (!a) return;
    NSArray *packs = RGArr(a[@"packs"]);
    NSMutableArray *sorted = [NSMutableArray array];
    for (NSString *pid in ids) for (NSDictionary *p in packs) if ([p isKindOfClass:[NSDictionary class]] && [RGStr(p[@"id"]) isEqualToString:pid]) [sorted addObject:p];
    for (NSDictionary *p in packs) if (![sorted containsObject:p]) [sorted addObject:p];
    a[@"packs"] = sorted;
    keepList(@"emoji-picker", a, YES);
    self.rgAnswer = a;
}

// What the picker shows (a tab of the panel's Emoji part): recent,
// regular, or a custom pack's id.
- (void)showPart:(NSString *)part {
    if ([part isEqualToString:self.rgPart] && self.rgRows) return;
    self.rgPart = part;
    [self build];
    [self.rgTable setContentOffset:CGPointZero animated:NO];
}

// A search (empty: the part again): /api/v1/emoji/search's regular and
// custom emoji.
- (void)search:(NSString *)q {
    q = q ?: @"";
    if ([q isEqualToString:self.rgQuery ?: @""]) return;
    self.rgQuery = q.length ? q : nil;
    NSInteger seq = ++self.rgSearchSeq;
    if (!q.length) {
        self.rgFound = nil;
        [self build];
        [self.rgTable setContentOffset:CGPointZero animated:NO];
        return;
    }
    NSString *enc = CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)q, NULL, CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8));
    __weak RGEmojiPicker *weakSelf = self;
    [[RGAPI shared] get:[@"/api/v1/emoji/search?q=" stringByAppendingString:enc] done:^(NSInteger status, id json, NSString *error) {
        RGEmojiPicker *me = weakSelf;
        if (!me || seq != me.rgSearchSeq) return;
        me.rgFound = [json isKindOfClass:[NSDictionary class]] ? json : @{ @"error": error ?: RGL(@"Search failed.") };
        [me build];
        [me.rgTable setContentOffset:CGPointZero animated:NO];
    }];
}

+ (NSArray *)keptCustom {
    NSDictionary *kept = keptList(@"emoji-picker");
    NSMutableArray *out = [NSMutableArray array];
    if (![kept isKindOfClass:[NSDictionary class]]) return out;
    for (NSDictionary *pack in RGArr(kept[@"packs"])) {
        if (![pack isKindOfClass:[NSDictionary class]]) continue;
        for (NSDictionary *item in RGArr(pack[@"items"])) if ([item isKindOfClass:[NSDictionary class]] && RGStrOrNil(item[@"id"])) [out addObject:item];
    }
    return out;
}

- (void)load {
    id kept = keptList(@"emoji-picker");
    if ([kept isKindOfClass:[NSDictionary class]] && ![kept isEqual:self.rgAnswer]) { self.rgAnswer = kept; [self build]; }
    else if (!self.rgRows) [self build];
    __weak RGEmojiPicker *weakSelf = self;
    [[RGAPI shared] get:@"/api/v1/emoji/picker" done:^(NSInteger status, id json, NSString *error) {
        RGEmojiPicker *me = weakSelf;
        if (!me || ![json isKindOfClass:[NSDictionary class]] || ![json[@"categories"] isKindOfClass:[NSArray class]]) return;
        keepList(@"emoji-picker", json, YES);
        if ([json isEqual:me.rgAnswer]) return;
        me.rgAnswer = json;
        [me build];
        if (me.onLoaded) me.onLoaded();
    }];
}

// Rows: a title row, then rows of up to 8: Recently Used, or each group
// of the regular emoji, or one custom emoji pack (Premium).
- (void)build {
    NSString *part = self.rgPart ?: @"regular";
    NSMutableArray *rows = [NSMutableArray array];
    void (^section)(NSString *, NSArray *) = ^(NSString *title, NSArray *items) {
        if (!items.count) return;
        if (title) [rows addObject:@{ @"title": title }];
        for (NSUInteger i = 0; i < items.count; i += kEmojiCols)
            [rows addObject:@{ @"items": [items subarrayWithRange:NSMakeRange(i, MIN((NSUInteger)kEmojiCols, items.count - i))] }];
    };
    if (self.rgQuery) {
        // (Searched: the answer, or the old rows until it comes.)
        NSDictionary *f = self.rgFound;
        if (!f) return;
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *e in RGArr(f[@"emoji"])) if ([e isKindOfClass:[NSString class]]) [items addObject:@{ @"e": e }];
        section(nil, items);
        NSMutableArray *custom = [NSMutableArray array];
        for (NSDictionary *item in RGArr(f[@"custom"])) if ([item isKindOfClass:[NSDictionary class]] && RGStrOrNil(item[@"id"])) [custom addObject:item];
        section(items.count ? @"" : nil, custom);
        if (!rows.count) [rows addObject:@{ @"title": RGStrOrNil(f[@"error"]) ?: [NSString stringWithFormat:RGL(@"Nothing found for “%@”."), self.rgQuery] }];
        self.rgRows = rows;
        [self.rgTable reloadData];
        return;
    }
    if ([part isEqualToString:@"recent"]) section(RGL(@"Recently Used"), [RGEmojiPicker recent]);
    NSDictionary *a = RGDict(self.rgAnswer);
    for (NSDictionary *c in RGArr(a[@"categories"])) {
        if (![c isKindOfClass:[NSDictionary class]] || ![part isEqualToString:@"regular"]) continue;
        NSMutableArray *items = [NSMutableArray array];
        for (NSString *e in RGArr(c[@"emoji"])) if ([e isKindOfClass:[NSString class]]) [items addObject:@{ @"e": e }];
        section(RGStr(c[@"title"]), items);
    }
    for (NSDictionary *p in RGArr(a[@"packs"])) {
        if (![p isKindOfClass:[NSDictionary class]] || ![RGStr(p[@"id"]) isEqualToString:part]) continue;
        NSMutableArray *items = [NSMutableArray array];
        for (NSDictionary *item in RGArr(p[@"items"])) if ([item isKindOfClass:[NSDictionary class]] && RGStrOrNil(item[@"id"])) [items addObject:item];
        section(RGStr(p[@"title"]), items);
    }
    self.rgRows = rows;
    [self.rgTable reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.rgRows.count;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)path {
    return self.rgRows[path.row][@"title"] ? kEmojiTitleH : kEmojiRowH;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    RGEmojiRowCell *cell = [tableView dequeueReusableCellWithIdentifier:@"e"];
    if (!cell) cell = [[RGEmojiRowCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"e"];
    [cell showRow:self.rgRows[path.row] width:tableView.bounds.size.width];
    return cell;
}

- (void)tapped:(UITapGestureRecognizer *)g {
    NSDictionary *item = [self itemAt:[g locationInView:self.rgTable]];
    if (!item) return;
    [RGEmojiPicker noteRecent:item];
    if (self.onPick) self.onPick(item);
}

// Shown again: Recently Used as it is now.
- (void)refreshRecent {
    if (self.rgRows && !self.rgQuery && [self.rgPart isEqualToString:@"recent"]) [self build];
}

@end

#pragma mark - the panel

@interface RGStickerPanel ()
@property (nonatomic, strong) UITextField *rgSearch;
@property (nonatomic, strong) UIScrollView *rgGrid;
@property (nonatomic, strong) UIScrollView *rgTabs;
@property (nonatomic, strong) NSArray *rgSets;          // installed packs
@property (nonatomic, strong) NSMutableArray *rgTabOrder; // pack tabs while one is dragged (1.7.0)
@property (nonatomic, weak) UIButton *rgTabMoving;
@property (nonatomic, assign) CGFloat rgTabGrab, rgTabFinger;
@property (nonatomic, assign) BOOL rgTabDragged;
@property (nonatomic, strong) NSTimer *rgTabTimer;
@property (nonatomic, copy) NSString *rgTab;            // recent / gifs / a set's id / emoji-recent / emoji / emoji:<pack>
@property (nonatomic, strong) NSArray *rgTabKeys;       // (1.20.1) the shown part's tabs, by tag - 100
@property (nonatomic, strong) UIView *rgParts;          // (1.20.1) Emoji / Stickers / GIFs
@property (nonatomic, strong) NSMutableArray *rgItems;  // by button tag
@property (nonatomic, strong) NSArray *rgSections;
@property (nonatomic, copy) NSString *rgNext, *rgQuery, *rgEmpty;
@property (nonatomic, assign) NSInteger rgSeq;          // the latest request
@property (nonatomic, assign) BOOL rgLoadingMore, rgEditing, rgSearching;
@property (nonatomic, strong) UIView *rgPeek;
@property (nonatomic, strong) NSDictionary *rgHeldGif;
@property (nonatomic, strong) id rgShownList;           // the answer on screen
@property (nonatomic, assign) BOOL rgOpen;
@property (nonatomic, strong) RGEmojiPicker *rgEmoji;   // (1.20.1) the emoji tab
@end

@implementation RGStickerPanel

static RGStickerPanel *sharedPanel;
static int sharedTheme = -1;

+ (void)forget {
    [keptLists removeAllObjects];
    NSString *dir = [RGAccounts folder:@"stickers" caches:YES];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:NULL])
        [[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingPathComponent:name] error:NULL];
    if (!sharedPanel.superview) sharedPanel = nil;
}

// 1.10.0: another account (its packs, its recent ones): a new panel.
+ (void)accountChanged {
    [keptLists removeAllObjects];
    sharedPanel = nil;
}

+ (RGStickerPanel *)shared {
    if (!sharedPanel || sharedTheme != (int)RGThemeIndex) {
        sharedPanel = [[RGStickerPanel alloc] initWithFrame:CGRectMake(0, 0, [UIScreen mainScreen].bounds.size.width, kPanelH)];
        sharedTheme = (int)RGThemeIndex;
    }
    return sharedPanel;
}

+ (CGFloat)height { return kPanelH; }
+ (NSArray *)keptCustomEmoji { return [RGEmojiPicker keptCustom]; }
+ (CGFloat)searchHeight { return kSearchPanelH; }

// The website's smiley (icons.js): a circle, two eyes, a smile.
+ (UIImage *)smileyImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(22, 22), NO, 0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(c, 22.0f / 24, 22.0f / 24);
    [color set];
    UIBezierPath *face = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 18, 18)];
    face.lineWidth = 2;
    [face stroke];
    CGContextFillEllipseInRect(c, CGRectMake(8.2, 8.5, 2.6, 2.6));
    CGContextFillEllipseInRect(c, CGRectMake(13.2, 8.5, 2.6, 2.6));
    UIBezierPath *smile = [UIBezierPath bezierPath];
    [smile moveToPoint:CGPointMake(8, 14)];
    [smile addQuadCurveToPoint:CGPointMake(16, 14) controlPoint:CGPointMake(12, 18.5)];
    smile.lineWidth = 2;
    smile.lineCapStyle = kCGLineCapRound;
    [smile stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// The Stickers part's button (1.20.1): a sticker with a peeled corner.
+ (UIImage *)stickerImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0);
    [color setStroke];
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(14, 21)];
    [p addLineToPoint:CGPointMake(7, 21)];
    [p addArcWithCenter:CGPointMake(7, 17) radius:4 startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [p addLineToPoint:CGPointMake(3, 7)];
    [p addArcWithCenter:CGPointMake(7, 7) radius:4 startAngle:M_PI endAngle:3 * M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(17, 3)];
    [p addArcWithCenter:CGPointMake(17, 7) radius:4 startAngle:3 * M_PI_2 endAngle:0 clockwise:YES];
    [p addLineToPoint:CGPointMake(21, 14)];
    [p addLineToPoint:CGPointMake(14, 21)];
    [p moveToPoint:CGPointMake(14, 21)];
    [p addLineToPoint:CGPointMake(14, 17)];
    [p addArcWithCenter:CGPointMake(17, 17) radius:3 startAngle:M_PI endAngle:3 * M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(21, 14)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

// Recent's clock, like the website's tab.
+ (UIImage *)clockImage:(UIColor *)color {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0);
    [color setStroke];
    UIBezierPath *p = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 18, 18)];
    [p moveToPoint:CGPointMake(12, 7)];
    [p addLineToPoint:CGPointMake(12, 12)];
    [p addLineToPoint:CGPointMake(15.5, 14)];
    p.lineWidth = 2;
    p.lineCapStyle = kCGLineCapRound;
    p.lineJoinStyle = kCGLineJoinRound;
    [p stroke];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = RGColor(0xf4f5f7, 0x1b2128);
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        CGFloat w = frame.size.width;
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 1)];
        line.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        line.backgroundColor = RGColor(0xc8ced4, 0x0b0f14);
        [self addSubview:line];
        UITextField *search = [[UITextField alloc] initWithFrame:CGRectMake(8, 6, w - 16, 28)];
        search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        search.borderStyle = UITextBorderStyleRoundedRect;
        if ([RGTheme dark]) {
            search.borderStyle = UITextBorderStyleNone;
            search.background = RGDarkFieldImage(28);
            search.textColor = RGColor(0, 0xe8eaed);
            search.keyboardAppearance = UIKeyboardAppearanceAlert;
            search.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 28)];
            search.leftViewMode = UITextFieldViewModeAlways;
        }
        search.font = [UIFont systemFontOfSize:15];
        search.contentVerticalAlignment = UIControlContentVerticalAlignmentCenter;
        search.clearButtonMode = UITextFieldViewModeWhileEditing;
        RGDarkClear(search);   // (1.18.3)
        search.returnKeyType = UIReturnKeySearch;
        search.autocorrectionType = UITextAutocorrectionTypeNo;
        search.delegate = self;
        [search addTarget:self action:@selector(searchChanged) forControlEvents:UIControlEventEditingChanged];
        [self addSubview:search];
        self.rgSearch = search;
        UIScrollView *grid = [[UIScrollView alloc] init];
        grid.alwaysBounceVertical = YES;
        grid.delegate = self;
        [self addSubview:grid];
        self.rgGrid = grid;
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
        hold.minimumPressDuration = 0.45;
        [grid addGestureRecognizer:hold];
        UIScrollView *tabs = [[UIScrollView alloc] init];
        tabs.showsHorizontalScrollIndicator = NO;
        tabs.backgroundColor = RGColor(0xe9ecef, 0x161b21);
        [self addSubview:tabs];
        self.rgTabs = tabs;
        // (1.20.1) The panel's parts, left of the tabs: Emoji, Stickers, GIFs.
        UIView *parts = [[UIView alloc] init];
        parts.backgroundColor = tabs.backgroundColor;
        [self addSubview:parts];
        self.rgParts = parts;
        for (NSInteger i = 0; i < 3; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(4 + i * 40, 2, 38, kTabsH - 4);
            b.tag = 10 + i;
            b.layer.cornerRadius = 6;
            UIColor *ink = RGColor(0x7d8c9b, 0x8b96a2);
            if (i == 0) [b setImage:[RGStickerPanel smileyImage:ink] forState:UIControlStateNormal];
            else if (i == 1) [b setImage:[RGStickerPanel stickerImage:ink] forState:UIControlStateNormal];
            else {
                [b setTitle:@"GIF" forState:UIControlStateNormal];
                b.titleLabel.font = [UIFont boldSystemFontOfSize:13];
                [b setTitleColor:ink forState:UIControlStateNormal];
            }
            [b addTarget:self action:@selector(partTapped:) forControlEvents:UIControlEventTouchUpInside];
            [parts addSubview:b];
        }
        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(125, 8, 1, kTabsH - 16)];
        bar.backgroundColor = RGColor(0xc8ced4, 0x2a323c);
        [parts addSubview:bar];
        self.rgItems = [NSMutableArray array];
        NSString *kept = [[NSUserDefaults standardUserDefaults] stringForKey:@"RGStickerTab"];
        self.rgTab = kept.length ? kept : @"recent";
        [self placeholder];
        // A pack added or removed (from a pack's view): new tabs.
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(loadTabs) name:@"RGStickerSetsChanged" object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(mediaChanged:) name:RGMediaChanged object:nil];
    }
    return self;
}

// (Set as editing starts: the keyboard's notice can come before the box
// is first responder, and the chat would close the panel.)
- (BOOL)searching { return self.rgSearching; }

- (BOOL)textFieldShouldBeginEditing:(UITextField *)field {
    self.rgSearching = YES;
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.bounds;
    BOOL tabs = !self.searching;
    self.rgTabs.hidden = !tabs;
    self.rgParts.hidden = !tabs;
    self.rgParts.frame = CGRectMake(0, b.size.height - kTabsH, 126, kTabsH);
    self.rgTabs.frame = CGRectMake(126, b.size.height - kTabsH, b.size.width - 126, kTabsH);
    self.rgGrid.frame = CGRectMake(0, kSearchRowH, b.size.width, b.size.height - kSearchRowH - (tabs ? kTabsH : 0));
    self.rgEmoji.frame = self.rgGrid.frame;
}

// 1.20.1: the panel's part a tab belongs to: emoji, gifs or stickers.
static NSString *partOf(NSString *tab) {
    if ([tab hasPrefix:@"emoji"]) return @"emoji";
    if ([tab isEqualToString:@"gifs"]) return @"gifs";
    return @"stickers";
}

// The picker's part for an emoji tab.
static NSString *emojiPartOf(NSString *tab) {
    if ([tab isEqualToString:@"emoji-recent"]) return @"recent";
    if ([tab hasPrefix:@"emoji:"]) return [tab substringFromIndex:6];
    return @"regular";
}

// An Emoji tab, without a search: the picker in the grid's place.
- (BOOL)showsEmoji {
    return [partOf(self.rgTab) isEqualToString:@"emoji"];
}

- (void)partTapped:(UIButton *)b {
    NSString *part = b.tag == 10 ? @"emoji" : b.tag == 12 ? @"gifs" : @"stickers";
    if ([partOf(self.rgTab) isEqualToString:part]) return;
    NSString *tab = [[NSUserDefaults standardUserDefaults] stringForKey:[@"RGStickerTab-" stringByAppendingString:part]];
    if (![partOf(tab) isEqualToString:part])
        tab = [part isEqualToString:@"gifs"] ? @"gifs" : [part isEqualToString:@"stickers"] ? @"recent" : ([RGEmojiPicker recent].count ? @"emoji-recent" : @"emoji");
    [self chooseTab:tab];
}

- (void)showEmojiPicker {
    BOOL on = [self showsEmoji];
    if (on && !self.rgEmoji) {
        self.rgEmoji = [[RGEmojiPicker alloc] initWithFrame:self.rgGrid.frame];
        __weak RGStickerPanel *weakSelf = self;
        self.rgEmoji.onPick = ^(NSDictionary *item) {
            RGStickerPanel *me = weakSelf;
            if (me.onEmoji) me.onEmoji(item);
        };
        // (New custom packs: new tabs.)
        self.rgEmoji.onLoaded = ^{ [weakSelf showTabs]; };
        [self addSubview:self.rgEmoji];
    }
    self.rgEmoji.hidden = !on;
    self.rgGrid.hidden = on;
    if (on) { [self.rgEmoji showPart:emojiPartOf(self.rgTab)]; [self.rgEmoji load]; [self.rgEmoji search:[self query]]; }
}

- (void)placeholder {
    NSString *part = partOf(self.rgTab);
    self.rgSearch.placeholder = [part isEqualToString:@"gifs"] ? RGL(@"Search GIFs") : [part isEqualToString:@"emoji"] ? RGL(@"Search emoji") : RGL(@"Search stickers");
}

- (void)opened {
    self.rgOpen = YES;
    [self.rgEmoji refreshRecent];
    [self loadTabs];
    [self loadGrid];
}

- (void)closed {
    self.rgOpen = NO;
    [self stopGifs];
    [RGImages prioritize:@[]];   // (the chat's pictures come first again)
}

- (void)endSearch {
    if (self.searching) [self.rgSearch resignFirstResponder];
}

#pragma mark tabs

- (void)loadTabs {
    if (self.rgEmoji && !self.rgEmoji.hidden) [self.rgEmoji load];   // (1.20.2: emoji packs changed too)
    __weak RGStickerPanel *weakSelf = self;
    NSDictionary *kept = keptList(@"tabs");
    if (!self.rgSets && [kept[@"sets"] isKindOfClass:[NSArray class]]) self.rgSets = kept[@"sets"];
    [[RGAPI shared] get:@"/api/v1/stickers/tabs" done:^(NSInteger status, id json, NSString *error) {
        RGStickerPanel *me = weakSelf;
        if (!me || ![json isKindOfClass:[NSDictionary class]] || ![json[@"sets"] isKindOfClass:[NSArray class]]) return;
        keepList(@"tabs", json, YES);
        if ([me.rgSets isEqual:json[@"sets"]]) return;
        me.rgSets = json[@"sets"];
        [me showTabs];
    }];
    [self showTabs];
}

// The grid's pictures from the top (Favorites and Recent first), then the
// pack covers from the first tab (the latest added) to the last (1.4.3:
// the covers went first, and with many packs the grid waited on them).
- (void)loadFirst {
    NSMutableArray *urls = [NSMutableArray array];
    for (NSDictionary *item in self.rgItems) {
        NSString *u = [item[@"kind"] isEqual:@"gif"] ? RGStr(item[@"preview"]) : RGStr(item[@"src"]);
        if (u.length) [urls addObject:u];
    }
    for (NSDictionary *set in self.rgSets) if (RGStr(set[@"cover"]).length) [urls addObject:set[@"cover"]];
    [RGImages prioritize:urls];
}

// The shown part's tabs (1.20.1): Stickers = Recent + the packs, Emoji =
// Recently Used + the regular emoji + the custom packs, GIFs = none.
- (void)showTabs {
    if (self.rgTabOrder) return;   // (not while a pack's tab is dragged)
    for (UIView *v in self.rgTabs.subviews) if (v.tag >= 99) [v removeFromSuperview];
    NSString *part = partOf(self.rgTab);
    for (UIButton *p in self.rgParts.subviews) {
        if (![p isKindOfClass:[UIButton class]]) continue;
        BOOL on = (p.tag == 10 && [part isEqualToString:@"emoji"]) || (p.tag == 11 && [part isEqualToString:@"stickers"]) || (p.tag == 12 && [part isEqualToString:@"gifs"]);
        p.backgroundColor = on ? RGColor(0xd2d8de, 0x2a323c) : [UIColor clearColor];
    }
    NSMutableArray *keys = [NSMutableArray array], *covers = [NSMutableArray array];
    NSArray *emojiPacks = @[];
    if ([part isEqualToString:@"stickers"]) {
        [keys addObject:@"recent"]; [covers addObject:@""];
        for (NSDictionary *set in self.rgSets) { [keys addObject:RGStr(set[@"id"])]; [covers addObject:RGStr(set[@"cover"])]; }
    } else if ([part isEqualToString:@"emoji"]) {
        [keys addObjectsFromArray:@[@"emoji-recent", @"emoji"]]; [covers addObjectsFromArray:@[@"", @""]];
        emojiPacks = [RGEmojiPicker keptPacks];
        for (NSDictionary *p in emojiPacks) {
            [keys addObject:[@"emoji:" stringByAppendingString:RGStr(p[@"id"])]];
            NSDictionary *first = RGArr(p[@"items"]).firstObject;
            [covers addObject:RGStr([first isKindOfClass:[NSDictionary class]] ? first[@"pic"] : nil)];
        }
    }
    self.rgTabKeys = keys;
    CGFloat x = 4, cw = 44;
    UIButton *shown = nil;
    UIColor *ink = RGColor(0x7d8c9b, 0x8b96a2);
    for (NSUInteger i = 0; i < keys.count; i++) {
        NSString *key = keys[i];
        UIButton *t = [UIButton buttonWithType:UIButtonTypeCustom];
        t.frame = CGRectMake(x, 2, cw, kTabsH - 4);
        t.tag = 100 + (NSInteger)i;
        t.layer.cornerRadius = 6;
        if ([key isEqualToString:self.rgTab]) { t.backgroundColor = RGColor(0xd2d8de, 0x2a323c); shown = t; }
        [t addTarget:self action:@selector(tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        NSString *cover = covers[i];
        if ([key isEqualToString:@"recent"] || [key isEqualToString:@"emoji-recent"]) {
            [t setImage:[RGStickerPanel clockImage:ink] forState:UIControlStateNormal];
        } else if ([key isEqualToString:@"emoji"]) {
            [t setImage:[RGStickerPanel smileyImage:ink] forState:UIControlStateNormal];
        } else {
            // Holding a pack's tab moves it (1.7.0; 1.20.2 custom emoji packs too).
            {
                UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(packTabHeld:)];
                hold.minimumPressDuration = 0.35;
                [t addGestureRecognizer:hold];
            }
            if (cover.length) {
                UIImageView *pic = [[UIImageView alloc] initWithFrame:CGRectMake(8, 4, 28, 28)];
                pic.contentMode = UIViewContentModeScaleAspectFit;
                pic.userInteractionEnabled = NO;
                pic.image = [RGImages cachedSticker:cover size:pic.bounds.size];
                if (!pic.image) {
                    __weak UIImageView *weakPic = pic;
                    [RGImages sticker:cover size:pic.bounds.size done:^(UIImage *image) { if (image) weakPic.image = image; }];
                }
                [t addSubview:pic];
            } else {
                NSString *title = [part isEqualToString:@"stickers"] ? RGStr(self.rgSets[i - 1][@"title"]) : RGStr(emojiPacks[i - 2][@"title"]);
                [t setTitle:title.length ? [title substringToIndex:1] : @"?" forState:UIControlStateNormal];
                [t setTitleColor:ink forState:UIControlStateNormal];
            }
        }
        [self.rgTabs addSubview:t];
        x += cw + 2;
    }
    self.rgTabs.contentSize = CGSizeMake(x + 4, kTabsH);
    [self loadFirst];
    if (shown) [self.rgTabs scrollRectToVisible:CGRectInset(shown.frame, -20, 0) animated:NO];
    // A remembered pack that's gone: back to the part's first tab.
    if ([part isEqualToString:@"stickers"] && self.rgSets && ![keys containsObject:self.rgTab]) [self chooseTab:@"recent"];
    else if ([self.rgTab hasPrefix:@"emoji:"] && keptList(@"emoji-picker") && ![keys containsObject:self.rgTab]) [self chooseTab:@"emoji"];
}

// A pack's tab, held and dragged sideways (1.7.0): the packs' order
// (reorderInstalledStickerSets), like the chat list's folder tabs. Recent
// and GIFs stay first; near the strip's edges it scrolls along.
static const CGFloat kTabStep = 46;   // (a tab and its gap)
// (The tabs before the packs: Recent; 1.20.2: in the Emoji part, Recently
// Used and the regular emoji.)
#define kFixedTabs ([partOf(self.rgTab) isEqualToString:@"emoji"] ? 2 : 1)

- (void)packTabHeld:(UILongPressGestureRecognizer *)g {
    UIButton *b = (UIButton *)g.view;
    UIScrollView *tabs = self.rgTabs;
    CGFloat x = [g locationInView:tabs].x;
    if (g.state == UIGestureRecognizerStateBegan) {
        self.rgTabOrder = [NSMutableArray array];
        for (UIView *v in tabs.subviews) if ([v isKindOfClass:[UIButton class]] && v.tag >= 100 + kFixedTabs) [self.rgTabOrder addObject:v];
        [self.rgTabOrder sortUsingComparator:^NSComparisonResult(UIView *a, UIView *c) { return [@(a.frame.origin.x) compare:@(c.frame.origin.x)]; }];
        self.rgTabMoving = b;
        self.rgTabGrab = x - b.center.x;
        self.rgTabFinger = [g locationInView:self].x;
        self.rgTabDragged = NO;
        tabs.panGestureRecognizer.enabled = NO;   // (paused, not scrollEnabled: that cancels the hold)
        [tabs bringSubviewToFront:b];
        [UIView animateWithDuration:0.15 animations:^{ b.transform = CGAffineTransformMakeScale(1.2f, 1.2f); b.alpha = 0.85f; }];
        self.rgTabTimer = [NSTimer timerWithTimeInterval:1.0 / 30 target:self selector:@selector(tabEdgeScroll) userInfo:nil repeats:YES];
        [[NSRunLoop mainRunLoop] addTimer:self.rgTabTimer forMode:NSRunLoopCommonModes];
        return;
    }
    if (!self.rgTabOrder) return;
    if (g.state == UIGestureRecognizerStateChanged) {
        self.rgTabFinger = [g locationInView:self].x;
        [self dragTabTo:x];
        return;
    }
    [self.rgTabTimer invalidate];
    self.rgTabTimer = nil;
    NSArray *order = self.rgTabOrder;
    tabs.panGestureRecognizer.enabled = YES;
    BOOL dragged = self.rgTabDragged;
    [UIView animateWithDuration:0.2 animations:^{
        b.transform = CGAffineTransformIdentity;
        b.alpha = 1;
        [self layPackTabs:nil];
    } completion:^(BOOL done) {
        self.rgTabOrder = nil;
        if (dragged) [self savePackOrder:order];
    }];
}

- (void)dragTabTo:(CGFloat)x {
    UIButton *b = self.rgTabMoving;
    if (!b) return;
    CGFloat first = 4 + kFixedTabs * kTabStep + 22;   // (the first pack slot's middle, after Recent)
    CGFloat last = first + (self.rgTabOrder.count - 1) * kTabStep;
    CGFloat cx = MAX(first, MIN(last, x - self.rgTabGrab));
    if (!self.rgTabDragged && fabsf(cx - b.center.x) > 6) self.rgTabDragged = YES;
    if (!self.rgTabDragged) return;
    b.center = CGPointMake(cx, b.center.y);
    NSUInteger place = (NSUInteger)MAX(0, MIN((NSInteger)self.rgTabOrder.count - 1, (NSInteger)roundf((cx - first) / kTabStep)));
    if ([self.rgTabOrder indexOfObject:b] != place) {
        [self.rgTabOrder removeObject:b];
        [self.rgTabOrder insertObject:b atIndex:place];
        [UIView animateWithDuration:0.2 animations:^{ [self layPackTabs:b]; }];
    }
}

// The pack tabs in their slots, after Recent and GIFs (except the one
// following the finger).
- (void)layPackTabs:(UIView *)moving {
    for (NSUInteger i = 0; i < self.rgTabOrder.count; i++) {
        UIView *v = self.rgTabOrder[i];
        if (v == moving) continue;
        v.center = CGPointMake(4 + (kFixedTabs + i) * kTabStep + 22, v.center.y);
    }
}

- (void)tabEdgeScroll {
    UIScrollView *tabs = self.rgTabs;
    if (!self.rgTabOrder || !tabs.window) return;
    CGFloat w = self.bounds.size.width, fx = self.rgTabFinger, dx = 0;
    if (fx < 36) dx = -MIN(8, (36 - fx) / 3);
    else if (fx > w - 36) dx = MIN(8, (fx - w + 36) / 3);
    if (!dx) return;
    CGFloat maxX = MAX(0, tabs.contentSize.width - tabs.bounds.size.width);
    CGFloat nx = MAX(0, MIN(maxX, tabs.contentOffset.x + dx));
    if (nx == tabs.contentOffset.x) return;
    CGFloat moved = nx - tabs.contentOffset.x;
    tabs.contentOffset = CGPointMake(nx, 0);
    // (The finger stays put on the screen: the tab goes along in the strip.)
    [self dragTabTo:self.rgTabMoving.center.x + self.rgTabGrab + moved];
}

- (void)savePackOrder:(NSArray *)order {
    if ([partOf(self.rgTab) isEqualToString:@"emoji"]) { [self saveEmojiPackOrder:order]; return; }
    NSMutableArray *sets = [NSMutableArray array];
    for (UIView *v in order) {
        NSInteger i = v.tag - 100 - kFixedTabs;
        if (i >= 0 && i < (NSInteger)self.rgSets.count) [sets addObject:self.rgSets[i]];
    }
    if (sets.count != self.rgSets.count) { [self showTabs]; return; }
    self.rgSets = sets;
    [self showTabs];
    NSMutableArray *ids = [NSMutableArray array];
    for (NSDictionary *set in sets) [ids addObject:RGStr(set[@"id"])];
    [[RGAPI shared] post:@"/api/v1/stickers/order" fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"ok"] boolValue])
            RGAlert(nil, error ?: RGL(@"Couldn't move it."));
        // (Both ways: the server's order, here and on Sticker Packs.)
        [[NSNotificationCenter defaultCenter] postNotificationName:@"RGStickerSetsChanged" object:nil];
    }];
}

// 1.20.2: the custom emoji packs' new order (reorderInstalledStickerSets
// with stickerTypeCustomEmoji): at once in the kept picker answer.
- (void)saveEmojiPackOrder:(NSArray *)order {
    NSArray *packs = [RGEmojiPicker keptPacks];
    NSMutableArray *ids = [NSMutableArray array];
    for (UIView *v in order) {
        NSInteger i = v.tag - 100 - kFixedTabs;
        if (i >= 0 && i < (NSInteger)packs.count) [ids addObject:RGStr(packs[i][@"id"])];
    }
    if (ids.count != packs.count) { [self showTabs]; return; }
    [self.rgEmoji orderPacks:ids];
    [self showTabs];
    [[RGAPI shared] post:@"/api/v1/stickers/order?type=emoji" fields:@{ @"ids": [ids componentsJoinedByString:@","] } done:^(NSInteger status, id json, NSString *error) {
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"ok"] boolValue])
            RGAlert(nil, error ?: RGL(@"Couldn't move it."));
        [[NSNotificationCenter defaultCenter] postNotificationName:@"RGStickerSetsChanged" object:nil];
    }];
}

- (void)tabTapped:(UIButton *)t {
    NSInteger i = t.tag - 100;
    if (i < 0 || i >= (NSInteger)self.rgTabKeys.count) return;
    [self chooseTab:self.rgTabKeys[i]];
}

- (void)chooseTab:(NSString *)key {
    BOOL samePart = [partOf(self.rgTab) isEqualToString:partOf(key)];
    self.rgTab = key;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setObject:key forKey:@"RGStickerTab"];
    [d setObject:key forKey:[@"RGStickerTab-" stringByAppendingString:partOf(key)]];
    self.rgEditing = NO;
    // A search goes with another part (they search different things).
    if (!samePart) self.rgSearch.text = @"";
    [self placeholder];
    [self stopGifs];
    [self showTabs];
    [self loadGrid];
}

#pragma mark grid

- (NSString *)query { return [self.rgSearch.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]; }

- (NSString *)listPath:(NSString *)offset {
    NSString *q = [self query];
    NSString *tab = q.length && ![self.rgTab isEqualToString:@"gifs"] ? @"search" : self.rgTab;
    NSString *path = [NSString stringWithFormat:@"/api/v1/stickers/list?tab=%@&chat=%lld", tab, self.chatId];
    NSString *(^enc)(NSString *) = ^NSString *(NSString *v) {
        return CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)v, NULL, CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8));
    };
    if (q.length) path = [path stringByAppendingFormat:@"&q=%@", enc(q)];
    if (offset.length) path = [path stringByAppendingFormat:@"&offset=%@", enc(offset)];
    return path;
}

- (void)showList:(NSDictionary *)json toTop:(BOOL)toTop {
    self.rgShownList = json;
    self.rgSections = json[@"sections"];
    self.rgNext = RGStr(json[@"next"]);
    self.rgEmpty = RGStr(json[@"empty"]);
    [self showGrid:toTop];
}

- (void)loadGrid {
    [self showEmojiPicker];
    if ([self showsEmoji]) { ++self.rgSeq; [self stopGifs]; return; }
    NSInteger seq = ++self.rgSeq;
    self.rgLoadingMore = NO;
    NSString *path = [self listPath:nil];
    BOOL searched = [self query].length > 0;
    // Shown before: at once (unchanged answers then change nothing).
    NSDictionary *kept = keptList(path);
    BOOL showingKept = NO;
    if ([kept isKindOfClass:[NSDictionary class]] && [kept[@"sections"] isKindOfClass:[NSArray class]]) {
        if (![kept isEqual:self.rgShownList]) [self showList:kept toTop:YES];
        else [self playGifs];
        showingKept = YES;
    } else {
        self.rgShownList = nil;
        [self showMessage:RGL(@"Loading...")];
    }
    __weak RGStickerPanel *weakSelf = self;
    [[RGAPI shared] get:path done:^(NSInteger status, id json, NSString *error) {
        RGStickerPanel *me = weakSelf;
        if (!me || seq != me.rgSeq) return;
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"sections"] isKindOfClass:[NSArray class]]) {
            if (showingKept) return;   // (the kept one stays)
            me.rgSections = nil;
            [me showMessage:error ?: RGL(@"Couldn't load them.")];
            return;
        }
        // GIF search results aren't kept (their ids last only a while).
        if (!searched) keepList(path, json, YES);
        if ([json isEqual:me.rgShownList]) return;
        [me showList:json toTop:!showingKept];
    }];
}

// More GIF search results near the end.
- (void)loadMore {
    if (self.rgLoadingMore || !self.rgNext.length || !self.rgSections.count) return;
    self.rgLoadingMore = YES;
    NSInteger seq = self.rgSeq;
    __weak RGStickerPanel *weakSelf = self;
    [[RGAPI shared] get:[self listPath:self.rgNext] done:^(NSInteger status, id json, NSString *error) {
        RGStickerPanel *me = weakSelf;
        if (!me || seq != me.rgSeq) return;
        me.rgLoadingMore = NO;
        NSArray *more = [json isKindOfClass:[NSDictionary class]] && [json[@"sections"] isKindOfClass:[NSArray class]] ? json[@"sections"] : nil;
        if (!more.count) { me.rgNext = @""; return; }
        NSMutableDictionary *first = [me.rgSections[0] mutableCopy];
        first[@"items"] = [first[@"items"] arrayByAddingObjectsFromArray:more[0][@"items"] ?: @[]];
        me.rgSections = @[first];
        me.rgNext = RGStr(json[@"next"]);
        [me showGrid:NO];
    }];
}

- (void)showMessage:(NSString *)text {
    [self stopGifs];
    for (UIView *v in [self.rgGrid.subviews copy]) if (![v isKindOfClass:[UIImageView class]] || v.tag) [v removeFromSuperview];
    [self.rgItems removeAllObjects];
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 10, self.rgGrid.bounds.size.width - 40, 60)];
    l.tag = 1;
    l.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    l.backgroundColor = [UIColor clearColor];
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:14];
    l.textColor = RGColor(0x7d8c9b, 0x8b96a2);
    l.text = text;
    [self.rgGrid addSubview:l];
    self.rgGrid.contentSize = CGSizeMake(self.rgGrid.bounds.size.width, 80);
}

- (void)showGrid:(BOOL)toTop {
    // (The scroll view's own indicators are UIImageViews without a tag.)
    for (UIView *v in [self.rgGrid.subviews copy]) if (![v isKindOfClass:[UIImageView class]] || v.tag) [v removeFromSuperview];
    [self.rgItems removeAllObjects];
    CGFloat width = self.rgGrid.bounds.size.width, y = 0;
    BOOL any = NO;
    for (NSDictionary *section in self.rgSections) {
        NSArray *items = RGArr(section[@"items"]);
        if (!items.count) continue;
        any = YES;
        NSString *title = RGStr(section[@"title"]);
        if (title.length) {
            [self.rgGrid addSubview:sectionLabel(title, width, y + 2)];
            if ([section[@"edit"] boolValue]) {
                UIButton *edit = [UIButton buttonWithType:UIButtonTypeCustom];
                edit.frame = CGRectMake(width - 70, y, 64, 28);
                edit.titleLabel.font = [UIFont boldSystemFontOfSize:13];
                edit.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
                [edit setTitle:self.rgEditing ? RGL(@"Done") : RGL(@"Edit") forState:UIControlStateNormal];
                [edit setTitleColor:RGColor(0x2a74c4, 0x8fc1f2) forState:UIControlStateNormal];
                [edit addTarget:self action:@selector(editTapped) forControlEvents:UIControlEventTouchUpInside];
                [self.rgGrid addSubview:edit];
            }
            y += 28;
        }
        NSUInteger first = self.rgItems.count;
        y = layItems(items, self.rgGrid, width, y, self, @selector(itemTapped:), 1000 + (NSInteger)first, self.rgItems);
        // Editing Favorites: a ✕ on each (a tap removes it).
        if (self.rgEditing && [section[@"edit"] boolValue]) {
            for (UIView *v in self.rgGrid.subviews) {
                if (v.tag < 1000 + (NSInteger)first || v.tag >= 1000 + (NSInteger)self.rgItems.count) continue;
                UILabel *x = [[UILabel alloc] initWithFrame:CGRectMake(v.bounds.size.width - 20, 2, 18, 18)];
                x.text = @"✕";
                x.font = [UIFont boldSystemFontOfSize:11];
                x.textAlignment = NSTextAlignmentCenter;
                x.textColor = [UIColor whiteColor];
                x.backgroundColor = RGColor(0x8a96a3, 0x5a6672);
                x.layer.cornerRadius = 9;
                x.userInteractionEnabled = NO;
                [v addSubview:x];
            }
        }
        y += 4;
    }
    if (!any) { [self showMessage:self.rgEmpty.length ? self.rgEmpty : RGL(@"Nothing here.")]; return; }
    self.rgGrid.contentSize = CGSizeMake(width, y + 4);
    if (toTop) self.rgGrid.contentOffset = CGPointZero;
    [self loadFirst];
    [self playGifs];
}

#pragma mark GIFs playing (1.1.17)

// The GIFs in view play once they're on the phone (at most 4 at a time:
// each is a video decoder); those in view are fetched, the rest stop.
- (void)playGifs {
    if (!self.rgOpen) return;
    CGRect seen = self.rgGrid.bounds;
    NSInteger playing = 0;
    for (UIView *v in self.rgGrid.subviews) {
        NSDictionary *item = v.tag >= 1000 ? [self itemFor:v.tag] : nil;
        NSDictionary *media = RGDict(item[@"media"]);
        if (!media) continue;
        RGLoopView *loop = (RGLoopView *)[v viewWithTag:2];
        BOOL inView = CGRectIntersectsRect(CGRectInset(v.frame, 0, 10), seen);
        NSString *file = inView ? [[RGMedia shared] fileFor:media] : nil;
        if (file && playing < 4) {
            if (!loop) {
                loop = [[RGLoopView alloc] initWithFrame:[v viewWithTag:1].frame];
                loop.tag = 2;
                loop.userInteractionEnabled = NO;
                [v insertSubview:loop aboveSubview:[v viewWithTag:1]];
            }
            [loop playFile:file];
            playing++;
        } else {
            if (loop) { [loop stop]; [loop removeFromSuperview]; }
            if (inView && !file && ![[RGMedia shared] isLoading:media]) [[RGMedia shared] load:media byHand:NO];
        }
    }
}

- (void)stopGifs {
    for (UIView *v in self.rgGrid.subviews) {
        RGLoopView *loop = (RGLoopView *)[v viewWithTag:2];
        if ([loop isKindOfClass:[RGLoopView class]]) { [loop stop]; [loop removeFromSuperview]; }
    }
}

- (void)mediaChanged:(NSNotification *)note {
    if (!self.rgOpen || ![self.rgTab isEqualToString:@"gifs"]) return;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(playGifs) object:nil];
    [self performSelector:@selector(playGifs) withObject:nil afterDelay:0.1];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)decelerate {
    if (s == self.rgGrid && !decelerate) [self playGifs];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
    if (s == self.rgGrid) [self playGifs];
}

- (void)editTapped {
    self.rgEditing = !self.rgEditing;
    [self showGrid:NO];
}

- (NSDictionary *)itemFor:(NSInteger)tag {
    NSInteger i = tag - 1000;
    return i >= 0 && i < (NSInteger)self.rgItems.count ? self.rgItems[i] : nil;
}

- (void)itemTapped:(UIButton *)b {
    NSDictionary *item = [self itemFor:b.tag];
    if (!item) return;
    if (self.rgEditing && [item[@"fav"] boolValue]) {
        // Edit: a tap on a favorite removes it.
        __weak RGStickerPanel *weakSelf = self;
        [[RGAPI shared] post:@"/api/v1/stickers/favorite" fields:@{ @"file": item[@"file"], @"on": @"0" } done:^(NSInteger status, id json, NSString *error) {
            if (error) say(error);
            [weakSelf loadGrid];
        }];
        return;
    }
    NSDictionary *fields;
    // (_item: how it looks while it waits to be sent, 1.3.0.)
    if ([item[@"kind"] isEqual:@"gif"]) fields = RGStr(item[@"inline"]).length ? @{ @"inline": item[@"inline"], @"_item": item } : @{ @"gif": item[@"file"], @"_item": item };
    else fields = @{ @"sticker": item[@"file"], @"_item": item };
    if (self.onSend) self.onSend(fields);
}

- (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        UIView *hit = [self.rgGrid hitTest:[g locationInView:self.rgGrid] withEvent:nil];
        while (hit && hit != self.rgGrid && hit.tag < 1000) hit = hit.superview;
        NSDictionary *item = hit && hit != self.rgGrid ? [self itemFor:hit.tag] : nil;
        if (!item) return;
        if ([item[@"kind"] isEqual:@"gif"]) {
            self.rgHeldGif = item;
            UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
            if ([item[@"saved"] boolValue]) sheet.destructiveButtonIndex = [sheet addButtonWithTitle:RGL(@"Remove from My GIFs")];
            else [sheet addButtonWithTitle:RGL(@"Add to My GIFs")];
            sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
            [sheet showInView:hostOf(self)];
            return;
        }
        self.rgPeek = showPeek(item, hostOf(self));
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        hidePeek(self.rgPeek);
        self.rgPeek = nil;
    }
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    NSDictionary *gif = self.rgHeldGif;
    self.rgHeldGif = nil;
    if (!gif || index == sheet.cancelButtonIndex || index < 0) return;
    BOOL on = ![gif[@"saved"] boolValue];
    __weak RGStickerPanel *weakSelf = self;
    [[RGAPI shared] post:@"/api/v1/stickers/gif" fields:@{ @"file": gif[@"file"], @"on": on ? @"1" : @"0" } done:^(NSInteger status, id json, NSString *error) {
        RGStickerPanel *me = weakSelf;
        if (error) { say(error); return; }
        // My GIFs changed: the list shows it (a search keeps its results,
        // marked anew).
        if (me && [me.rgTab isEqualToString:@"gifs"]) [me loadGrid];
    }];
}

- (void)scrollViewDidScroll:(UIScrollView *)s {
    if (s != self.rgGrid) return;
    if (s.contentOffset.y + s.bounds.size.height > s.contentSize.height - 2 * kGifH) [self loadMore];
}

#pragma mark search

- (void)searchChanged {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadGrid) object:nil];
    [self performSelector:@selector(loadGrid) withObject:nil afterDelay:0.5];
}

- (BOOL)textFieldShouldReturn:(UITextField *)field {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(loadGrid) object:nil];
    [self loadGrid];
    [field resignFirstResponder];
    return NO;
}

- (void)textFieldDidBeginEditing:(UITextField *)field {
    [self setNeedsLayout];
    if (self.onSearching) self.onSearching(YES);
}

- (void)textFieldDidEndEditing:(UITextField *)field {
    self.rgSearching = NO;
    [self setNeedsLayout];
    if (self.onSearching) self.onSearching(NO);
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

#pragma mark - a pack

@interface RGStickerPack ()
@property (nonatomic, strong) UIView *rgBox;
@property (nonatomic, strong) UIScrollView *rgGrid;
@property (nonatomic, strong) UILabel *rgTitle;
@property (nonatomic, strong) UIButton *rgToggle;
@property (nonatomic, strong) NSDictionary *rgPack;
@property (nonatomic, strong) NSMutableArray *rgItems;
@property (nonatomic, strong) NSDictionary *rgPicked;
@property (nonatomic, copy) RGStickerSend rgSend;
@property (nonatomic, copy) NSString *rgSet;
@property (nonatomic, strong) UIView *rgPeek;
@end

@implementation RGStickerPack

+ (void)showSet:(NSString *)set in:(UIView *)view send:(RGStickerSend)send {
    RGStickerPack *p = [[RGStickerPack alloc] initWithFrame:view.bounds];
    p.rgSet = set;
    p.rgSend = send;
    [view addSubview:p];
    [p load];
    p.alpha = 0;
    [UIView animateWithDuration:0.2 animations:^{ p.alpha = 1; }];
}

- (id)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
        UIControl *back = [[UIControl alloc] initWithFrame:self.bounds];
        back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [back addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:back];
        CGFloat h = MIN(400, frame.size.height - 40);
        UIView *box = [[UIView alloc] initWithFrame:CGRectMake(10, roundf((frame.size.height - h) / 2), frame.size.width - 20, h)];
        box.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        box.backgroundColor = RGColor(0xffffff, 0x232c36);
        box.layer.cornerRadius = 10;
        box.clipsToBounds = YES;
        [self addSubview:box];
        self.rgBox = box;
        CGFloat w = box.bounds.size.width;
        UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(44, 0, w - 88, 44)];
        title.backgroundColor = [UIColor clearColor];
        title.textAlignment = NSTextAlignmentCenter;
        title.font = [UIFont boldSystemFontOfSize:17];
        title.textColor = RGColor(0x000000, 0xe8eaed);
        title.text = RGL(@"Loading...");
        [box addSubview:title];
        self.rgTitle = title;
        UIButton *x = [UIButton buttonWithType:UIButtonTypeCustom];
        x.frame = CGRectMake(0, 0, 44, 44);
        x.accessibilityLabel = RGL(@"Close");
        [x setTitle:@"✕" forState:UIControlStateNormal];
        x.titleLabel.font = [UIFont systemFontOfSize:20];
        [x setTitleColor:RGColor(0x8a96a3, 0x8b96a2) forState:UIControlStateNormal];
        [x addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:x];
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 44, w, 1)];
        line.backgroundColor = RGColor(0xe1e6ea, 0x2f3a45);
        [box addSubview:line];
        UIScrollView *grid = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 45, w, h - 45 - 50)];
        grid.alwaysBounceVertical = YES;
        [box addSubview:grid];
        self.rgGrid = grid;
        UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(held:)];
        hold.minimumPressDuration = 0.45;
        [grid addGestureRecognizer:hold];
        UIView *line2 = [[UIView alloc] initWithFrame:CGRectMake(0, h - 50, w, 1)];
        line2.backgroundColor = line.backgroundColor;
        [box addSubview:line2];
        UIButton *toggle = [UIButton buttonWithType:UIButtonTypeCustom];
        toggle.frame = CGRectMake(0, h - 49, w, 49);
        toggle.titleLabel.font = [UIFont boldSystemFontOfSize:17];
        toggle.hidden = YES;
        [toggle addTarget:self action:@selector(toggleTapped) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:toggle];
        self.rgToggle = toggle;
        self.rgItems = [NSMutableArray array];
    }
    return self;
}

- (void)load {
    __weak RGStickerPack *weakSelf = self;
    NSString *set = [self.rgSet stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    [[RGAPI shared] get:[@"/api/v1/stickers/pack?set=" stringByAppendingString:set] done:^(NSInteger status, id json, NSString *error) {
        RGStickerPack *me = weakSelf;
        if (!me) return;
        if (![json isKindOfClass:[NSDictionary class]] || ![json[@"items"] isKindOfClass:[NSArray class]]) {
            me.rgTitle.text = RGL(@"Sticker pack");
            [me close];
            say(error ?: RGL(@"This sticker pack isn't available."));
            return;
        }
        me.rgPack = json;
        [me show];
    }];
}

- (void)show {
    NSDictionary *p = self.rgPack;
    self.rgTitle.text = RGStr(p[@"title"]);
    for (UIView *v in [self.rgGrid.subviews copy]) if (v.tag >= 1000) [v removeFromSuperview];
    [self.rgItems removeAllObjects];
    // (1.20.0) A custom emoji pack: smaller, more to a row; added or
    // removed, not sent.
    BOOL emoji = [p[@"emoji"] boolValue];
    CGFloat y = layItemsIn(p[@"items"], self.rgGrid, self.rgGrid.bounds.size.width, 4, emoji ? 6 : 0, self, @selector(itemTapped:), 1000, self.rgItems);
    self.rgGrid.contentSize = CGSizeMake(self.rgGrid.bounds.size.width, y + 4);
    NSUInteger n = [p[@"items"] count];
    BOOL installed = [p[@"installed"] boolValue];
    NSString *toggle = emoji ? (installed ? RGPlural(n, @"Remove %ld Emoji", @"Remove %ld Emoji") : RGPlural(n, @"Add %ld Emoji", @"Add %ld Emoji"))
        : installed ? RGPlural(n, @"Remove %ld Sticker", @"Remove %ld Stickers") : RGPlural(n, @"Add %ld Sticker", @"Add %ld Stickers");
    [self.rgToggle setTitle:toggle forState:UIControlStateNormal];
    UIColor *c = installed ? RGColor(0xd9383a, 0xff6b6b) : RGColor(0x2a74c4, 0x8fc1f2);
    [self.rgToggle setTitleColor:c forState:UIControlStateNormal];
    [self.rgToggle setTitleColor:[c colorWithAlphaComponent:0.5] forState:UIControlStateHighlighted];
    self.rgToggle.hidden = NO;
}

- (void)toggleTapped {
    BOOL on = ![self.rgPack[@"installed"] boolValue];
    __weak RGStickerPack *weakSelf = self;
    self.rgToggle.enabled = NO;
    [[RGAPI shared] post:@"/api/v1/stickers/pack" fields:@{ @"set": RGStr(self.rgPack[@"id"]), @"on": on ? @"1" : @"0" } done:^(NSInteger status, id json, NSString *error) {
        RGStickerPack *me = weakSelf;
        me.rgToggle.enabled = YES;
        if (error) { say(error); return; }
        [[NSNotificationCenter defaultCenter] postNotificationName:@"RGStickerSetsChanged" object:nil];
        [me close];
    }];
}

- (void)itemTapped:(UIButton *)b {
    NSInteger i = b.tag - 1000;
    if (i < 0 || i >= (NSInteger)self.rgItems.count) return;
    NSDictionary *item = self.rgItems[i];
    if ([self.rgPack[@"emoji"] boolValue]) return;   // (custom emoji: nothing to send or keep one by one)
    self.rgPicked = item;
    UIActionSheet *sheet = [[UIActionSheet alloc] initWithTitle:nil delegate:self cancelButtonTitle:nil destructiveButtonTitle:nil otherButtonTitles:nil];
    if (self.rgSend) [sheet addButtonWithTitle:RGL(@"Send Sticker")];
    [sheet addButtonWithTitle:[item[@"fav"] boolValue] ? RGL(@"Remove from Favorites") : RGL(@"Add to Favorites")];
    sheet.cancelButtonIndex = [sheet addButtonWithTitle:RGL(@"Cancel")];
    [sheet showInView:self];
}

- (void)actionSheet:(UIActionSheet *)sheet clickedButtonAtIndex:(NSInteger)index {
    NSDictionary *item = self.rgPicked;
    self.rgPicked = nil;
    if (!item || index == sheet.cancelButtonIndex || index < 0) return;
    NSString *title = [sheet buttonTitleAtIndex:index];
    if ([title isEqualToString:RGL(@"Send Sticker")]) {
        RGStickerSend send = self.rgSend;
        [self close];
        if (send) send(@{ @"sticker": item[@"file"], @"_item": item });
        return;
    }
    BOOL on = ![item[@"fav"] boolValue];
    __weak RGStickerPack *weakSelf = self;
    [[RGAPI shared] post:@"/api/v1/stickers/favorite" fields:@{ @"file": item[@"file"], @"on": on ? @"1" : @"0" } done:^(NSInteger status, id json, NSString *error) {
        if (error) { say(error); return; }
        RGStickerPack *me = weakSelf;
        // Marked anew (the next tap offers the other way).
        NSMutableArray *items = [me.rgPack[@"items"] mutableCopy];
        for (NSUInteger k = 0; k < items.count; k++) {
            if ([items[k][@"file"] isEqual:item[@"file"]]) {
                NSMutableDictionary *it = [items[k] mutableCopy];
                it[@"fav"] = @(on);
                items[k] = it;
            }
        }
        NSMutableDictionary *pack = [me.rgPack mutableCopy];
        pack[@"items"] = items;
        me.rgPack = pack;
        [me.rgItems setArray:items];
    }];
}

- (void)held:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) {
        UIView *hit = [self.rgGrid hitTest:[g locationInView:self.rgGrid] withEvent:nil];
        while (hit && hit != self.rgGrid && hit.tag < 1000) hit = hit.superview;
        NSInteger i = hit && hit != self.rgGrid ? hit.tag - 1000 : -1;
        if (i >= 0 && i < (NSInteger)self.rgItems.count) self.rgPeek = showPeek(self.rgItems[i], self);
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled || g.state == UIGestureRecognizerStateFailed) {
        hidePeek(self.rgPeek);
        self.rgPeek = nil;
    }
}

- (void)close {
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.2 animations:^{ self.alpha = 0; } completion:^(BOOL done) { [self removeFromSuperview]; }];
}

@end
